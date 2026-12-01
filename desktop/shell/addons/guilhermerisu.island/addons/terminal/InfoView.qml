import QtQuick
import "../../components"

// A card of facts (About): [label, value] rows, with a bar where a row says how
// full something is. Enter or Esc closes it.
Item {
  id: info
  required property var view_
  readonly property var theme: view_.theme
  readonly property var terminal: view_.terminal
  readonly property var request: view_.request || ({})

  implicitHeight: column.implicitHeight

  function takeFocus() { keys.forceActiveFocus() }
  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
        info.terminal.reply("ok", [])
        event.accepted = true
      }
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: 12

    Text {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      visible: text !== ""
      text: info.request.heading || ""
      textFormat: Text.PlainText
      color: info.theme.text
      font.family: info.theme.textFontFamily
      font.pixelSize: info.theme.size.title3 + 6
      font.weight: Font.Bold
    }

    Rectangle {
      width: parent.width
      height: rows.implicitHeight + 16
      radius: info.theme.radii.card
      color: info.theme.fill("quiet")
      border.width: 1
      border.color: info.theme.hairline
      Column {
        id: rows
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 8
        Repeater {
          model: info.request.rows || []
          delegate: Item {
            id: row
            required property var modelData
            required property int index
            width: rows.width
            height: Math.max(30, value.implicitHeight + 12)
            Text {
              x: 10
              anchors.verticalCenter: parent.verticalCenter
              text: row.modelData[0]
              color: info.theme.muted
              font.family: info.theme.textFontFamily
              font.pixelSize: info.theme.size.body
            }
            Text {
              id: value
              anchors.left: parent.left
              anchors.leftMargin: 150
              anchors.right: bar.visible ? bar.left : parent.right
              anchors.rightMargin: 12
              anchors.verticalCenter: parent.verticalCenter
              text: row.modelData[1]
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: info.theme.text
              font.family: info.theme.textFontFamily
              font.pixelSize: info.theme.size.body
            }
            Rectangle {
              id: bar
              visible: row.modelData.length > 2
              anchors.right: parent.right
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              width: 120; height: 6; radius: 3
              color: info.theme.fill("raised")
              Rectangle {
                width: parent.width * Math.max(0, Math.min(1, row.modelData[2] || 0))
                height: parent.height
                radius: 3
                color: (row.modelData[2] || 0) > 0.85 ? info.theme.system.red : info.theme.accent
              }
            }
            Rectangle {
              visible: row.index > 0
              x: 10
              width: parent.width - 20
              height: 1
              color: info.theme.hairline
            }
          }
        }
      }
    }

    PanelButton {
      anchors.right: parent.right
      theme: info.theme
      primary: true
      label: "Close"
      onClicked: info.terminal.reply("ok", [])
    }
  }
}
