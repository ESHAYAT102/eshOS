import QtQuick

// The input and send button that take the place of a notification's buttons
// while you reply. Enter or the button sends; Esc goes back to the buttons.
Item {
  id: field
  required property var theme
  property color ink: theme.text
  property color faint: theme.muted
  property color well: Qt.rgba(1, 1, 1, 0.14)
  property string placeholder: "Reply"
  signal sent(string text)
  signal cancelled()
  signal edited()

  function begin() { input.clear(); Qt.callLater(function() { input.forceActiveFocus() }) }
  function submit() { if (input.text.trim()) field.sent(input.text) }

  implicitHeight: 30

  Rectangle {
    anchors.left: parent.left
    anchors.right: send.left
    anchors.rightMargin: 8
    height: parent.height
    radius: height / 2
    color: field.well
    border.width: 1
    border.color: input.activeFocus ? field.theme.accent : "transparent"
    TextInput {
      id: input
      anchors.fill: parent
      anchors.leftMargin: 12
      anchors.rightMargin: 12
      verticalAlignment: TextInput.AlignVCenter
      clip: true
      maximumLength: 4096
      color: field.ink
      selectionColor: field.theme.accent
      selectedTextColor: field.theme.accentText
      font.family: field.theme.textFontFamily
      font.pixelSize: field.theme.size.body
      onTextEdited: field.edited()
      onAccepted: field.submit()
      Keys.onEscapePressed: field.cancelled()
      Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: !input.text
        text: field.placeholder
        color: field.faint
        font: input.font
      }
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.IBeamCursor
      onPressed: function(mouse) { input.forceActiveFocus(); mouse.accepted = false }
    }
  }

  Rectangle {
    id: send
    anchors.right: parent.right
    width: parent.height
    height: width
    radius: height / 2
    color: field.theme.accent
    opacity: input.text.trim() ? 1 : 0.4
    Text {
      anchors.centerIn: parent
      text: "󰁝"
      color: field.theme.accentText
      font.family: field.theme.fontFamily
      font.pixelSize: Math.round(parent.height * 0.55)
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: field.submit()
    }
  }
}
