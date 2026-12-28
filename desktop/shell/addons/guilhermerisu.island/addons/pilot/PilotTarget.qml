import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import "../../components"

// The element Pilot is about to work on, outlined on its monitor. Nothing
// else is drawn and nothing can be clicked: it is only there to be seen.
PanelWindow {
  id: window
  required property var modelData
  required property var pilot
  readonly property var theme: pilot.theme

  // The last target, kept while the outline fades out.
  property var spot: null
  readonly property var target: pilot.target
  onTargetChanged: follow()
  Component.onCompleted: follow()
  function follow() { if (target) spot = target }
  readonly property bool asking: !!spot && !!spot.asking
  readonly property bool here: {
    if (!spot) return false
    var x = spot.x + spot.w / 2 - modelData.x, y = spot.y + spot.h / 2 - modelData.y
    return x >= 0 && y >= 0 && x < modelData.width && y < modelData.height
  }

  screen: modelData
  visible: pilot.host.view !== "polkit" && (here || outline.opacity > 0.01 || cursor.opacity > 0.01)
  color: "transparent"
  surfaceFormat.opaque: false
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}
  WlrLayershell.namespace: "eshos-pilot-target"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  Rectangle {
    id: outline
    readonly property real gap: 3
    x: window.spot ? window.spot.x - window.modelData.x - gap : 0
    y: window.spot ? window.spot.y - window.modelData.y - gap : 0
    width: window.spot ? window.spot.w + 2 * gap : 0
    height: window.spot ? window.spot.h + 2 * gap : 0
    radius: window.theme.radii.medium
    color: "transparent"
    border.width: 2
    border.color: window.asking ? window.theme.urgent : window.theme.accent
    opacity: window.here && window.pilot.marking ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: window.theme; pace: "quick"; curve: "fade" } }
    // Gliding from one element to the next; asking, it stays put.
    readonly property bool glides: opacity > 0.5 && !window.asking
    Behavior on x { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on y { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on width { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on height { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
  }

  // Pilot's own cursor, apart from the person's: it travels to what is about
  // to be used. It only shows where; it does not move their pointer.
  Item {
    id: cursor
    readonly property int glide: window.spot ? window.spot.glide || 0 : 0
    x: window.spot ? window.spot.x - window.modelData.x + window.spot.w / 2 : window.width / 2
    y: window.spot ? window.spot.y - window.modelData.y + window.spot.h / 2 : window.height / 2
    opacity: window.here && window.pilot.marking && glide > 0 ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: window.theme; pace: "quick"; curve: "fade" } }
    Behavior on x { NumberAnimation { duration: cursor.glide; easing.type: Easing.InOutCubic } }
    Behavior on y { NumberAnimation { duration: cursor.glide; easing.type: Easing.InOutCubic } }

    Shape {
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        fillColor: window.theme.accent
        strokeColor: "white"
        strokeWidth: 1.5
        joinStyle: ShapePath.RoundJoin
        PathSvg { path: "M 0 0 L 17 7 L 9.5 9.5 L 7 17 Z" }
      }
    }
  }
}
