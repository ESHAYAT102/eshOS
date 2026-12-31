import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

// "Now playing" as columns of dots that move with what the speakers play.
// Shared by the media pill and the player view. ~30 redraws a second.
Canvas {
  id: wave
  property color color: "white"
  property bool playing: false
  property int bars: 5
  property real barWidth: 3
  property real maxHeight: 18

  width: (bars * 2 - 1) * barWidth + barWidth
  height: maxHeight
  implicitWidth: width
  implicitHeight: height
  Layout.preferredWidth: width
  Layout.preferredHeight: maxHeight

  property var levels: []
  property var targets: []
  property real time: 0
  property bool settling: true
  onPlayingChanged: settling = true
  onColorChanged: requestPaint()
  onAvailableChanged: requestPaint()

  PwNodePeakMonitor {
    id: meter
    node: Pipewire.defaultAudioSink
    enabled: wave.playing && wave.visible
  }

  Timer {
    interval: 33
    repeat: true
    running: wave.visible && (wave.playing || wave.settling)
    onTriggered: {
      wave.time += interval / 1000
      var loud = wave.playing ? Math.sqrt(Math.max(0, Math.min(1, meter.peak))) : 0
      var moving = false, next = []
      for (var i = 0; i < wave.bars; i++) {
        var old = wave.levels[i] || 0
        // Each column takes its own share of the loudness; the middle ones more.
        var middle = (wave.bars - 1) / 2
        var reach = 1 - Math.abs(i - middle) / (middle + 1) * 0.45
        var share = 0.55 + 0.45 * Math.sin(wave.time * (7 + i * 1.9) + i * 2.3)
        var target = loud * reach * share
        var level = old + (target - old) * (target > old ? 0.6 : 0.2)
        if (level > 0.005) moving = true
        next.push(level)
      }
      wave.levels = next
      wave.settling = moving
      wave.requestPaint()
    }
  }

  onPaint: {
    var c = getContext("2d")
    c.reset()
    c.fillStyle = color
    var pitch = barWidth * 1.25, rows = Math.max(3, Math.floor(height / pitch))
    if (rows % 2 === 0) rows -= 1
    var mid = (rows - 1) / 2, y0 = height / 2 - mid * pitch
    for (var i = 0; i < bars; i++) {
      var reach = (levels[i] || 0) * mid
      for (var j = 0; j < rows; j++) {
        var away = Math.abs(j - mid)
        var lit = Math.max(0, Math.min(1, reach - away + 1))
        c.globalAlpha = 0.16 + 0.84 * lit
        c.beginPath()
        c.arc(barWidth / 2 + i * barWidth * 2, y0 + j * pitch, barWidth * (0.42 + 0.12 * lit), 0, Math.PI * 2)
        c.fill()
      }
    }
  }
}
