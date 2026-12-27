import QtQuick

// Where Wispr Flow's words land when the field is not on screen, out of sight.
// Keys the person presses in that moment are not words from it.
TextInput {
  id: sink
  required property var pilot
  property bool wanted: false
  property bool reported: false
  readonly property bool ready: enabled && activeFocus && Window.active
  signal released()

  width: 1
  height: 1
  opacity: 0
  enabled: wanted
  function take() {
    reported = false
    clear()
    if (enabled) forceActiveFocus()
    else released()
  }
  onEnabledChanged: take()
  Component.onCompleted: if (enabled) take()
  onReadyChanged: if (ready && !reported) { reported = true; pilot.send({ op: "focused" }) }
  onTextChanged: if (enabled && text !== "") pilot.send({ op: "field", text: text, how: "paste" })
  Keys.onPressed: function(event) {
    // Escape still means what it means around it.
    if (event.key === Qt.Key_Escape) return
    if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) paste()
    event.accepted = true
  }
}
