import QtQuick
import "../../components"

// The island's own loading mark, the one it shows while eshOS updates (see
// DownloadPill's package mode): a faint ring, an arc going round it and a
// package in the middle. Once the command has ended the ring closes around a
// tick, or a cross in red.
Item {
  id: ring
  required property var host
  property bool working: true
  property bool failed: false
  property real size: 24
  readonly property var theme: host.theme
  readonly property real line: size * 2.5 / 24
  readonly property color tint: failed ? theme.system.red
    : host.settings.colorfulLiveActivities ? theme.system.green : theme.accent

  width: size
  height: size

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: "transparent"
    border.width: ring.line
    border.color: Qt.rgba(ring.tint.r, ring.tint.g, ring.tint.b, 0.25)
  }
  Canvas {
    id: arc
    anchors.fill: parent
    readonly property real sweep: ring.working ? 0.7 : 1
    readonly property color ink: ring.tint
    onSweepChanged: requestPaint()
    onInkChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      ctx.strokeStyle = ink
      ctx.lineWidth = ring.line
      ctx.lineCap = "round"
      ctx.beginPath()
      ctx.arc(width / 2, height / 2, width / 2 - ring.line / 2, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * sweep)
      ctx.stroke()
    }
  }
  AmbientRotation {
    target: arc
    running: ring.working && ring.visible
    onRunningChanged: if (!running) arc.rotation = 0
  }
  Text {
    anchors.centerIn: parent
    text: ring.working ? "󰏗" : ring.failed ? "󰅖" : "󰄬"
    color: ring.tint
    font.family: ring.theme.fontFamily
    font.pixelSize: Math.round(ring.theme.px(13) * ring.size / 24)
    font.weight: Font.Bold
  }
}
