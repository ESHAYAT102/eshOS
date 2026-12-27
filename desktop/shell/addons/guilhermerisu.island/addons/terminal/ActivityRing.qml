import QtQuick
import "../../components"
import qs.Ui as Ui

// How a command is doing: three rising dots while it works; once it has ended,
// a ring closed around a tick, or a cross in red.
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

  Ui.WaveDots {
    anchors.centerIn: parent
    visible: ring.working
    running: visible
    color: ring.tint
    dot: ring.size * 4.5 / 24
  }
  Rectangle {
    anchors.fill: parent
    visible: !ring.working
    radius: width / 2
    color: "transparent"
    border.width: ring.line
    border.color: ring.tint
  }
  Text {
    anchors.centerIn: parent
    visible: !ring.working
    text: ring.failed ? "󰅖" : "󰄬"
    color: ring.tint
    font.family: ring.theme.fontFamily
    font.pixelSize: Math.round(ring.theme.px(13) * ring.size / 24)
    font.weight: Font.Bold
  }
}
