// The island's field, for the Wispr Flow test: it takes the keyboard as the island does.
import QtQuick
import Quickshell
import Quickshell.Wayland

ShellRoot {
  PanelWindow {
    implicitWidth: 400
    implicitHeight: 60
    anchors.top: true
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    TextInput {
      anchors.fill: parent
      focus: true
      onActiveFocusChanged: if (activeFocus) console.log("READY")
      onTextChanged: console.log("FIELD:" + text)
    }
  }
}
