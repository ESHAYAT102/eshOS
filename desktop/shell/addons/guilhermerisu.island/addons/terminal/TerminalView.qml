import QtQuick
import QtQuick.Window
import "../../components"

// The island's activity view (see TerminalAddon): a title and a close button
// over whatever the command needs now: a list to pick from, a question, a
// card of facts, or its progress and result.
Item {
  id: view
  required property var host
  required property var terminal
  property bool active: false
  readonly property var theme: host.theme
  // Every screen has a copy of this view; only the shown one holds the terminal.
  readonly property bool onScreen: active && Screen.name === host.outputName
  readonly property var request: terminal.request
  readonly property string mode: !request ? "activity" : request.type === "pick" ? "pick"
    : request.type === "info" ? "info" : "prompt"
  readonly property int roomy: Math.round(Math.min(500, Screen.height * 0.66))

  implicitHeight: header.height + 12 + (body.item ? body.item.implicitHeight : 0)

  function claim() {
    var widget = terminal.widget
    if (!onScreen || !widget) return
    widget.parent = terminalSlot
    widget.anchors.fill = terminalSlot
    focusLater.restart()
  }
  function takeFocus() {
    if (!onScreen) return
    if (terminal.showTerminal && terminal.widget) terminal.widget.forceActiveFocus()
    else if (body.item) body.item.takeFocus()
  }
  onOnScreenChanged: claim()
  Component.onCompleted: claim()
  onModeChanged: focusLater.restart()
  onRequestChanged: focusLater.restart()
  Connections {
    target: view.terminal
    function onWidgetChanged() { view.claim() }
    function onShowTerminalChanged() { focusLater.restart() }
    function onFinishedChanged() { focusLater.restart() }
  }
  // The island takes the keyboard a moment after the view opens.
  Timer { id: focusLater; interval: 120; onTriggered: view.takeFocus() }

  Item {
    id: header
    width: parent.width
    height: 28
    Text {
      anchors.left: parent.left
      anchors.leftMargin: 4
      anchors.right: close.left
      anchors.rightMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      text: view.terminal.title
      elide: Text.ElideRight
      color: view.theme.text
      font.family: view.theme.textFontFamily
      font.pixelSize: view.theme.size.title3
      font.weight: Font.DemiBold
    }
    Rectangle {
      id: close
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: 24; height: 24; radius: 12
      color: closeMouse.containsMouse ? view.theme.fill("stronger") : view.theme.fill("raised")
      Text {
        anchors.centerIn: parent
        text: "×"
        color: view.theme.text
        font.pixelSize: 15
        font.weight: Font.Bold
      }
      MouseArea {
        id: closeMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: view.terminal.stop()
      }
    }
  }

  Loader {
    id: body
    anchors.top: header.bottom
    anchors.topMargin: 12
    anchors.left: parent.left
    anchors.right: parent.right
    sourceComponent: view.mode === "pick" ? pick : view.mode === "info" ? info : view.mode === "prompt" ? prompt : activity
    onLoaded: focusLater.restart()
  }
  Component { id: pick; PickView { view_: view } }
  Component { id: prompt; PromptView { view_: view } }
  Component { id: info; InfoView { view_: view } }
  Component { id: activity; ActivityView { view_: view } }

  // The terminal lives here whether or not it is looked at; on top of the
  // activity screen's output box when shown.
  Item {
    id: terminalSlot
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: header.bottom
    anchors.topMargin: 12
    height: view.roomy - 56
    visible: view.terminal.showTerminal && view.mode === "activity"
    clip: true
  }
}
