import QtQuick

// A centred line under a step's controls; red for what went wrong.
Text {
  property var theme: null
  property bool bad: false
  width: parent ? parent.width : 0
  visible: text !== ""
  horizontalAlignment: Text.AlignHCenter
  wrapMode: Text.WordWrap
  textFormat: Text.PlainText
  color: !theme ? "gray" : bad ? theme.system.red : theme.muted
  font.family: theme ? theme.textFontFamily : "sans"
  font.pixelSize: theme ? theme.size.callout : 12
}
