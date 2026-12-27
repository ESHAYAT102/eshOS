import QtQuick

// A reply from Pilot: its first line as the headline, the rest as rows. Long
// lines wrap; nothing is cut off. Plain text, as it can quote the screen.
// Sized from the text alone, so a hidden copy can measure it.
Item {
  id: reply
  required property var theme
  property string text: ""
  property int size: theme.size.body
  property color color: theme.text
  readonly property int split: text.indexOf("\n")
  readonly property real contentWidth: Math.ceil(Math.max(head.contentWidth, split < 0 ? 0 : rows.contentWidth))
  implicitHeight: head.implicitHeight + (split < 0 ? 0 : 4 + rows.implicitHeight)
  height: implicitHeight

  Text {
    id: head
    width: reply.width
    text: reply.split < 0 ? reply.text : reply.text.slice(0, reply.split)
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    color: reply.color
    font.family: reply.theme.textFontFamily
    font.pixelSize: reply.size
    font.weight: reply.split < 0 ? Font.Medium : Font.DemiBold
    font.letterSpacing: reply.theme.tracking(reply.theme.textFontFamily, reply.size)
  }
  Text {
    id: rows
    y: head.implicitHeight + 4
    width: reply.width
    visible: reply.split >= 0
    text: reply.split < 0 ? "" : reply.text.slice(reply.split + 1)
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    lineHeight: 1.25
    color: reply.theme.secondary
    font.family: reply.theme.textFontFamily
    font.pixelSize: reply.size
    font.letterSpacing: reply.theme.tracking(reply.theme.textFontFamily, reply.size)
  }
}
