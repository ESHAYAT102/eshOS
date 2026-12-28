import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland

// What Pilot draws to show the person something. Clicks go straight through:
// they can click what is circled. Answers are in the island.
PanelWindow {
  id: window
  required property var modelData
  required property var pilot
  readonly property var theme: pilot.theme
  readonly property var inks: ({ red: "#ff4d5e", orange: "#ff9633", yellow: "#ffd43b", green: "#3ecf7a", blue: "#3d9bff", purple: "#b07cff", white: "#ffffff" })

  screen: modelData
  visible: pilot.host.view !== "polkit"
  color: "transparent"
  surfaceFormat.opaque: false
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}
  WlrLayershell.namespace: "eshos-pilot-marks"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  Repeater {
    model: window.pilot.marks
    delegate: Item {
      id: mark
      required property var modelData
      readonly property color ink: window.inks[modelData.color] || window.theme.accent
      readonly property real gap: modelData.shape === "circle" ? Math.max(10, modelData.h * 0.35) : 5
      x: modelData.x - window.modelData.x - gap
      y: modelData.y - window.modelData.y - gap
      width: modelData.w + 2 * gap
      height: modelData.h + 2 * gap

      // A hand-drawn loop: it runs a little past where it began.
      Shape {
        anchors.fill: parent
        visible: mark.modelData.shape === "circle"
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: mark.ink
          strokeWidth: 3.5
          capStyle: ShapePath.RoundCap
          PathAngleArc {
            centerX: mark.width / 2; centerY: mark.height / 2
            radiusX: mark.width / 2 * 1.08; radiusY: mark.height / 2 * 1.08
            startAngle: -150; sweepAngle: 385
          }
        }
      }
      Rectangle {
        anchors.fill: parent
        visible: mark.modelData.shape === "box"
        color: "transparent"
        radius: 8
        border.width: 3
        border.color: mark.ink
      }
      // From below right, its tip on the element's edge.
      Shape {
        visible: mark.modelData.shape === "arrow"
        x: mark.width - mark.gap
        y: mark.height - mark.gap
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: mark.ink
          strokeWidth: 4
          capStyle: ShapePath.RoundCap
          joinStyle: ShapePath.RoundJoin
          PathSvg { path: "M 52 52 L 4 4 M 4 24 L 4 4 L 24 4" }
        }
      }
      Rectangle {
        visible: mark.modelData.note !== ""
        x: mark.modelData.shape === "arrow" ? mark.width - mark.gap + 44 : 0
        y: mark.modelData.shape === "arrow" ? mark.height - mark.gap + 52 : mark.height + 8
        width: note.implicitWidth + 20
        height: note.implicitHeight + 10
        radius: 8
        color: window.theme.background
        border.width: 1.5
        border.color: mark.ink
        Text {
          id: note
          anchors.centerIn: parent
          text: mark.modelData.note
          textFormat: Text.PlainText
          color: window.theme.text
          font.family: window.theme.textFontFamily
          font.pixelSize: window.theme.size.body
        }
      }
    }
  }
}
