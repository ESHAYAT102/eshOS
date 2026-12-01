import QtQuick
import "../../components"

// A capsule button for the activity views: quiet, or filled with the accent
// (`primary`) or red (`destructive`).
Rectangle {
  id: button
  required property var theme
  property string label: ""
  property bool primary: false
  property bool destructive: false
  property bool focused: false
  signal clicked()

  readonly property color tint: destructive ? theme.system.red : theme.accent
  readonly property bool filled: primary || destructive

  implicitWidth: Math.max(76, text.implicitWidth + 30)
  implicitHeight: 32
  radius: height / 2
  opacity: enabled ? 1 : 0.45
  color: filled ? (mouse.containsMouse ? Qt.lighter(tint, 1.08) : tint)
    : mouse.containsMouse ? theme.fill("stronger") : theme.fill("raised")
  border.width: focused ? 2 : 0
  border.color: filled ? theme.text : theme.accent
  Behavior on color { MotionColorAnimation { theme: button.theme } }

  Text {
    id: text
    anchors.centerIn: parent
    text: button.label
    color: !button.filled ? button.theme.text : button.theme.luminance(button.tint) > 0.45 ? "#111111" : "#ffffff"
    font.family: button.theme.textFontFamily
    font.pixelSize: button.theme.size.body
    font.weight: Font.DemiBold
  }
  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: button.clicked()
  }
}
