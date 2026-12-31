#!/usr/bin/bash
# eshOS 9.0
# - Volume and brightness now show two straight rows of evenly sized dots.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/shell/addons/guilhermerisu.island/components/DotField.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/DotField.qml <<'ESHOS_FILE'
import QtQuick

// The island's live dot field: two braided traces, as Hex's HUD. "fill" draws
// them left to right up to `value` (below 0, all the way: size unknown);
// "wave" swells them with `level`.
Canvas {
  id: field
  property string mode: "fill"
  property real value: -1
  property real level: 0
  property color ink: "white"
  property bool running: true
  // Ranges to dim, as [centre, half width], so text over them stays readable.
  property var calm: []
  // How bright lit dots get, 0 to 1.
  property real strength: 1
  property real time: 0
  property real shown: 0
  readonly property bool countdown: mode === "countdown"
  readonly property int lastColumn: Math.max(1, Math.floor(width / 4) - 1)
  readonly property real fraction: Math.max(0, Math.min(1, value))
  property real end: countdown ? fraction : Math.ceil(fraction * lastColumn - 0.001) / lastColumn
  // Ease toward each countdown sample without snapping to a whole column.
  Behavior on end {
    enabled: field.mode !== "level"
    NumberAnimation {
      duration: field.countdown ? 750 : 300
      easing.type: field.countdown ? Easing.OutCubic : Easing.InOutQuad
    }
  }
  onEndChanged: requestPaint()

  renderStrategy: Canvas.Cooperative
  onVisibleChanged: requestPaint()
  onAvailableChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()
  onValueChanged: requestPaint()
  onModeChanged: requestPaint()
  onInkChanged: requestPaint()
  Component.onCompleted: requestPaint()

  FrameAnimation {
    running: field.countdown && field.running && field.visible
    onTriggered: {
      field.time += Math.min(frameTime, 0.05) * 0.4
      field.requestPaint()
    }
  }

  Timer {
    interval: field.mode === "fill" ? 50 : 33
    repeat: true
    running: !field.countdown && field.running && field.visible
    onTriggered: {
      field.time += interval / 1000
      // Quick to rise, slower to fall, as a voice meter.
      field.shown += (field.level - field.shown) * (field.level > field.shown ? 0.6 : 0.18)
      field.requestPaint()
    }
  }

  onPaint: {
    var c = getContext("2d")
    c.reset()
    var pitch = 4, cols = Math.floor(width / pitch), rows = Math.floor(height / pitch)
    if (cols < 2 || rows < 1) return
    var x0 = (width - (cols - 1) * pitch) / 2, mid = (rows - 1) / 2
    var y0 = height / 2 - mid * pitch, half = height / 2
    var voice = Math.sqrt(Math.max(0, Math.min(1, shown)))
    var head = (time * 0.55) % 1.4 - 0.2
    var stream = mode === "incoming" || mode === "outgoing"
    c.fillStyle = ink
    // Volume and brightness: two equal dots per column, right to the ends.
    if (mode === "level") {
      for (var col = 0; col < cols; col++) {
        c.globalAlpha = 0.2 + 0.8 * Math.max(0, Math.min(1, fraction * cols - col))
        for (var rowIndex = 0; rowIndex < 2; rowIndex++) {
          c.beginPath()
          c.arc(x0 + col * pitch, half + (rowIndex - 0.5) * pitch, 1.4, 0, Math.PI * 2)
          c.fill()
        }
      }
      return
    }
    for (var i = 0; i < cols; i++) {
      var x = x0 + i * pitch, xn = i / (cols - 1)
      var quiet = 0
      for (var k = 0; k < calm.length; k++)
        quiet = Math.max(quiet, Math.exp(-Math.pow((x - calm[k][0]) / calm[k][1], 4)))
      var dim = 1 - 0.55 * quiet
      // Waves follow the voice; progress swells on its own.
      var wave = mode === "wave"
      var swell = 0.6 + 0.4 * Math.sin(xn * 5 - time * 0.9)
      var a = mid + mid * (wave ? 0.12 + 0.88 * voice : 0.85 * swell) * Math.sin(xn * 11 - time * (wave ? 5 : 3))
      var b = mid - mid * (wave ? 0.1 + 0.7 * voice : 0.75 * (1 - 0.4 * swell)) * Math.sin(xn * 15 - time * (wave ? 3.4 : 2))
      var flow = running ? Math.exp(-Math.pow((xn - head) / 0.09, 2)) : 0
      // Feather the countdown across three columns, including the end dots.
      var cover = wave || value < 0 ? 1 : Math.max(0, Math.min(1, end * (cols - 1) - i + 1))
      if (countdown) {
        var t = Math.max(0, Math.min(1, (end * (cols + 2) - i) / 3))
        cover = t * t * (3 - 2 * t)
      }
      for (var j = 0; j < rows; j++) {
        var y = y0 + j * pitch
        // Dots dissolve before rounded ends.
        var qx = Math.max(Math.abs(x - width / 2) - width / 2 + half, 0), qy = y - half
        var edge = Math.min(Math.max((half - Math.sqrt(qx * qx + qy * qy) - 0.5) / 4, 0), 1)
        if (edge <= 0) continue
        var row = 1 - 0.35 * Math.abs(j - mid) / Math.max(mid, 1)
        // Braided traces, as Hex's. Too few rows for them make a plain bar.
        var bolt = Math.max(Math.exp(-(j - a) * (j - a) / 0.5), 0.65 * Math.exp(-(j - b) * (j - b) / 0.5))
        var light
        if (stream) {
          // Stagger short trails on three lanes. The bright end leads.
          var lane = Math.abs(j - Math.round(mid))
          var along = mode === "incoming" ? xn : 1 - xn
          var tail = (along + time * (0.46 + 0.04 * lane) + j * 0.21) % 0.64
          var trail = lane === 0 || lane === 2 ? Math.exp(-tail * 13) : 0
          light = Math.max(trail, value >= 0 ? cover * row * 0.38 : 0)
        } else if (mode === "wave")
          light = bolt
        else if (rows < 5)
          light = cover * (value >= 0 ? row * (0.7 + 0.3 * flow) : row * flow)
        else
          light = cover * bolt * (0.8 + 0.2 * flow)
        // Above 1 the canvas would ignore it and keep the last dot's.
        c.globalAlpha = Math.min(1, 0.14 * (0.5 + 0.5 * dim) + strength * light * dim) * edge
        c.beginPath()
        c.arc(x, y, pitch * (0.24 + 0.16 * light), 0, Math.PI * 2)
        c.fill()
      }
    }
  }
}
ESHOS_FILE
