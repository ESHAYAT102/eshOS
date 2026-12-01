import QtQuick

// A one-line text field. `secret` hides what is typed.
Rectangle {
  id: field
  required property var view_
  readonly property var theme: view_ ? view_.theme : null
  property string placeholder: ""
  property bool secret: false
  property alias text: input.text
  signal submitted()

  function take() { input.forceActiveFocus() }
  function clear() { input.text = "" }

  anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
  width: 320
  height: 36
  radius: 18
  color: theme ? theme.fill("raised") : "transparent"
  border.width: input.activeFocus ? 2 : 0
  border.color: theme ? theme.accent : "transparent"

  TextInput {
    id: input
    anchors.fill: parent
    anchors.leftMargin: 16
    anchors.rightMargin: 16
    verticalAlignment: TextInput.AlignVCenter
    clip: true
    echoMode: field.secret ? TextInput.Password : TextInput.Normal
    inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
    color: field.theme ? field.theme.text : "white"
    selectionColor: field.theme ? field.theme.accent : "gray"
    selectedTextColor: field.theme ? field.theme.accentText : "black"
    font.family: field.theme ? field.theme.textFontFamily : "sans"
    font.pixelSize: field.theme ? field.theme.size.body : 13
    Keys.onReturnPressed: field.submitted()
    Keys.onEnterPressed: field.submitted()
    Keys.onEscapePressed: field.view_.setup.collapse()
  }
  Text {
    anchors.fill: input
    verticalAlignment: Text.AlignVCenter
    visible: input.text === ""
    text: field.placeholder
    color: field.theme ? field.theme.placeholder : "gray"
    font: input.font
  }
  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.IBeamCursor
    onPressed: function(mouse) { input.forceActiveFocus(); mouse.accepted = false }
  }
}
