import QtQuick
import Quickshell

Item {
  id: drop
  required property var addon
  readonly property var host: addon.host
  readonly property bool active: host.view === "taildrop"
  onActiveChanged: if (active && !addon.receiving) addon.result = ""
  implicitHeight: devices.implicitHeight + 62

  TailscaleView {
    id: devices
    host: drop.host
    active: drop.active
    taildrop: true
    width: parent.width
    height: implicitHeight
    visibleRows: 6
  }
  Rectangle {
    anchors.top: devices.bottom
    anchors.topMargin: 10
    width: parent.width
    height: 1
    color: drop.host.theme.fill("strong")
  }
  component Action: Rectangle {
    id: action
    required property string label
    signal clicked()
    width: caption.implicitWidth + 24
    height: 36
    radius: 10
    color: drop.host.theme.fill(mouse.containsMouse ? "strong" : "raised")
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: clicked()
    Text {
      id: caption
      anchors.centerIn: parent
      text: action.label
      color: drop.host.theme.text
      font.family: drop.host.theme.textFontFamily
      font.pixelSize: drop.host.theme.size.callout
      font.weight: Font.Medium
    }
    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: action.clicked()
    }
  }
  Action {
    id: receive
    anchors.bottom: parent.bottom
    label: "Receive files"
    enabled: !drop.addon.receiving && devices.sharing && !devices.statusError
    opacity: enabled || drop.addon.receiving ? 1 : 0.45
    onClicked: drop.addon.receiveFiles()
  }
  Action {
    id: folder
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    label: "Downloads"
    onClicked: {
      Quickshell.execDetached(["xdg-open", drop.host.downloads.folder])
      drop.host.view = "rest"
    }
  }
  Item {
    anchors.left: receive.right
    anchors.right: folder.left
    anchors.margins: 10
    anchors.verticalCenter: receive.verticalCenter
    height: receive.height
    readonly property bool busy: drop.addon.receiving || drop.host.downloads.sending
    Rectangle {
      anchors.centerIn: parent
      visible: parent.busy
      height: drop.host.theme.size.footnote
      width: Math.min(parent.width, height * 9)
      radius: height / 3
      color: drop.host.theme.fill("strong")
      Accessible.role: Accessible.StaticText
      Accessible.name: drop.addon.receiving ? "Receiving files" : "Sending files"
    }
    Text {
      anchors.centerIn: parent
      width: parent.width
      visible: !parent.busy
      text: drop.addon.result
      wrapMode: Text.WordWrap
      horizontalAlignment: Text.AlignHCenter
      color: drop.host.theme.muted
      font.family: drop.host.theme.textFontFamily
      font.pixelSize: drop.host.theme.size.footnote
    }
  }
}
