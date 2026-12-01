import QtQuick
import "../../components"

// One question, in place of gum: confirm (two buttons), input (a text or
// password field) or choose (a short list). Esc cancels.
Item {
  id: prompt
  required property var view_
  readonly property var theme: view_.theme
  readonly property var terminal: view_.terminal
  readonly property var request: view_.request || ({})
  readonly property string kind: request.type || ""
  readonly property var options: request.options || []
  readonly property bool multi: !!request.multi

  property bool yes: request["default"] !== false
  property int index: Math.max(0, options.indexOf((request.selected || [])[0]))
  property var ticked: multi ? (request.selected || []) : []

  implicitHeight: column.implicitHeight

  onRequestChanged: {
    yes = request["default"] !== false
    index = Math.max(0, options.indexOf((request.selected || [])[0]))
    ticked = multi ? (request.selected || []) : []
    input.text = request.value || ""
  }
  function takeFocus() {
    if (kind === "input") input.forceActiveFocus()
    else keys.forceActiveFocus()
  }
  function submit() {
    if (kind === "confirm") terminal.reply("ok", [yes ? "yes" : "no"])
    else if (kind === "input") terminal.reply("ok", [input.text])
    else if (multi) terminal.reply("ok", ticked)
    else if (options.length) terminal.reply("ok", [options[index]])
  }
  function tick(item) {
    var next = ticked.slice(), at = next.indexOf(item)
    if (at === -1) next.push(item)
    else next.splice(at, 1)
    ticked = next
  }

  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      event.accepted = true
      if (event.key === Qt.Key_Escape) prompt.terminal.reply("cancel")
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) prompt.submit()
      else if (prompt.kind === "confirm") {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Tab) prompt.yes = !prompt.yes
        else if (event.key === Qt.Key_Y) { prompt.yes = true; prompt.submit() }
        else if (event.key === Qt.Key_N) { prompt.yes = false; prompt.submit() }
      } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab && !prompt.multi) {
        prompt.index = Math.min(prompt.options.length - 1, prompt.index + 1)
      } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
        prompt.index = Math.max(0, prompt.index - 1)
      } else if (prompt.multi && (event.key === Qt.Key_Space || event.key === Qt.Key_Tab)) {
        prompt.tick(prompt.options[prompt.index])
      } else event.accepted = false
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: 14

    Text {
      width: parent.width
      visible: text !== ""
      text: prompt.kind === "confirm" ? (prompt.request.prompt || "Are you sure?")
        : (prompt.request.header || prompt.request.prompt || "").replace(/\s*[>:]\s*$/, "")
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      color: prompt.theme.text
      font.family: prompt.theme.textFontFamily
      font.pixelSize: prompt.theme.size.title3
      font.weight: Font.Medium
    }

    Rectangle {
      width: parent.width
      height: 40
      radius: 20
      visible: prompt.kind === "input"
      color: prompt.theme.fill("subtle")
      border.width: 1
      border.color: input.activeFocus ? prompt.theme.accentFill("ring") : "transparent"
      TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        verticalAlignment: Text.AlignVCenter
        clip: true
        text: prompt.request.value || ""
        echoMode: prompt.request.password ? TextInput.Password : TextInput.Normal
        maximumLength: prompt.request.limit > 0 ? prompt.request.limit : 32767
        color: prompt.theme.text
        selectionColor: prompt.theme.accentFill("ring")
        selectedTextColor: prompt.theme.text
        font.family: prompt.theme.textFontFamily
        font.pixelSize: prompt.theme.size.body + 1
        onAccepted: prompt.submit()
        Keys.onEscapePressed: prompt.terminal.reply("cancel")
        Text {
          anchors.fill: parent
          anchors.leftMargin: 2
          verticalAlignment: Text.AlignVCenter
          visible: input.text === ""
          text: prompt.request.placeholder || (prompt.request.password ? "Password" : "")
          color: prompt.theme.placeholder
          font: input.font
          elide: Text.ElideRight
        }
      }
    }

    ListView {
      id: list
      width: parent.width
      height: Math.min(prompt.options.length, 9) * 38
      visible: prompt.kind === "choose"
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      model: prompt.kind === "choose" ? prompt.options : []
      currentIndex: prompt.index
      highlightMoveDuration: 0
      onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
      delegate: Rectangle {
        id: option
        required property string modelData
        required property int index
        readonly property bool selected: prompt.index === index
        width: list.width
        height: 36
        radius: prompt.theme.radii.large
        color: selected ? prompt.theme.fill("raised") : optionMouse.containsMouse ? prompt.theme.fill("quiet") : "transparent"
        Text {
          anchors.left: parent.left
          anchors.leftMargin: 14
          anchors.right: mark.left
          anchors.rightMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          text: option.modelData.replace(/\t+/g, "  ·  ")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: prompt.theme.text
          font.family: prompt.theme.textFontFamily
          font.pixelSize: prompt.theme.size.body + 1
        }
        Text {
          id: mark
          anchors.right: parent.right
          anchors.rightMargin: 14
          anchors.verticalCenter: parent.verticalCenter
          text: prompt.multi && prompt.ticked.indexOf(option.modelData) !== -1 ? "󰄬" : ""
          color: prompt.theme.accent
          font.family: prompt.theme.fontFamily
          font.pixelSize: 15
        }
        MouseArea {
          id: optionMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            prompt.index = option.index
            if (prompt.multi) prompt.tick(option.modelData)
            else prompt.submit()
          }
        }
      }
    }

    Row {
      anchors.right: parent.right
      spacing: 8
      PanelButton {
        theme: prompt.theme
        label: prompt.kind === "confirm" ? (prompt.request.negative || "No") : "Cancel"
        focused: prompt.kind === "confirm" && !prompt.yes
        onClicked: {
          if (prompt.kind === "confirm") { prompt.yes = false; prompt.submit() }
          else prompt.terminal.reply("cancel")
        }
      }
      PanelButton {
        theme: prompt.theme
        primary: true
        visible: prompt.kind !== "choose" || prompt.multi
        label: prompt.kind === "confirm" ? (prompt.request.affirmative || "Yes") : "Continue"
        focused: prompt.kind === "confirm" && prompt.yes
        onClicked: { prompt.yes = true; prompt.submit() }
      }
    }
  }
}
