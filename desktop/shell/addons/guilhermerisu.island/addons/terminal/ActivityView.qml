import QtQuick
import "../../components"

// A command at work, and how it ended: what it's doing and how far along, and
// nothing else. Its output is only offered when it fails; the terminal itself
// comes out only when something has to be answered there.
Item {
  id: activity
  required property var view_
  readonly property var theme: view_.theme
  readonly property var terminal: view_.terminal
  readonly property bool done: terminal.finished
  readonly property bool failed: done && terminal.exitCode !== 0
  readonly property bool raw: terminal.showTerminal
  property bool details: false
  onFailedChanged: details = false

  implicitHeight: raw ? view_.roomy : status.height + (output.visible ? 12 + output.height : 0) + 12 + 32

  function takeFocus() { keys.forceActiveFocus() }
  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier)) { activity.terminal.stop(); event.accepted = true }
      else if (activity.done && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Escape)) {
        activity.terminal.close(); event.accepted = true
      } else if (event.key === Qt.Key_Escape) { activity.view_.host.view = "rest"; event.accepted = true }
    }
  }

  function sentence(text) { return text.charAt(0).toUpperCase() + text.slice(1) }

  Item {
    id: status
    visible: !activity.raw
    width: parent.width
    height: 52

    ActivityRing {
      id: badge
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      size: 44
      host: activity.view_.host
      working: !activity.done
      failed: activity.failed
    }
    Column {
      anchors.left: badge.right
      anchors.leftMargin: 14
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: 4
      Text {
        width: parent.width
        text: activity.failed ? "Something went wrong" : activity.done ? "All done"
          : activity.sentence(activity.terminal.step || "Working…")
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: activity.theme.text
        font.family: activity.theme.textFontFamily
        font.pixelSize: activity.theme.size.title3
        font.weight: Font.DemiBold
      }
      Text {
        width: parent.width
        visible: activity.done && !activity.failed && activity.terminal.title === "Update"
        text: "View changelog ↗"
        color: activity.theme.accent
        font.family: activity.theme.textFontFamily
        font.pixelSize: activity.theme.size.callout
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: Qt.openUrlExternally("https://eshos.eshayat.com/changelog")
        }
      }
      Text {
        width: parent.width
        visible: activity.failed
        text: "It ended with code " + activity.terminal.exitCode + "."
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: activity.theme.muted
        font.family: activity.theme.textFontFamily
        font.pixelSize: activity.theme.size.callout
      }
      // How far along; a band sweeping across while nothing says.
      Rectangle {
        id: track
        width: parent.width
        height: 6
        radius: 3
        visible: !activity.done
        color: activity.theme.fill("raised")
        clip: true
        readonly property bool known: activity.terminal.progress >= 0
        Rectangle {
          id: fill
          height: parent.height
          radius: 3
          color: badge.tint
          width: track.known ? track.width * activity.terminal.progress : track.width * 0.25
          x: track.known ? 0 : sweep.at * (track.width + width) - width
          Behavior on width { enabled: track.known; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        }
        QtObject { id: sweep; property real at: 0 }
        NumberAnimation {
          target: sweep; property: "at"; from: 0; to: 1; duration: 1300
          loops: Animation.Infinite; running: track.visible && !track.known
        }
      }
    }
  }

  Rectangle {
    id: output
    visible: !activity.raw && activity.failed && activity.details
    anchors.top: status.bottom
    anchors.topMargin: 12
    width: parent.width
    height: Math.min(230, Math.max(40, text.implicitHeight + 24))
    radius: activity.theme.radii.card
    color: activity.theme.fill("quiet")
    border.width: 1
    border.color: activity.theme.hairline
    Flickable {
      id: scroll
      anchors.fill: parent
      anchors.margins: 12
      clip: true
      contentWidth: width
      contentHeight: text.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      // Follows the newest line.
      onContentHeightChanged: contentY = Math.max(0, contentHeight - height)
      onHeightChanged: contentY = Math.max(0, contentHeight - height)
      Text {
        id: text
        width: scroll.width
        text: activity.terminal.lines.length ? activity.terminal.lines.slice(-80).join("\n") : "Starting…"
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        color: activity.theme.muted
        font.family: "JetBrainsMono Nerd Font"
        font.pixelSize: activity.theme.size.subheadline
      }
    }
    OverlayScrollbar { flickable: scroll; parent: scroll; theme: activity.theme }
  }

  Row {
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    spacing: 8
    PanelButton {
      theme: activity.theme
      visible: activity.failed
      label: activity.details ? "Hide details" : "Details"
      onClicked: activity.details = !activity.details
    }
    PanelButton {
      theme: activity.theme
      visible: !activity.done
      label: "Stop"
      onClicked: activity.terminal.stop()
    }
    PanelButton {
      theme: activity.theme
      visible: activity.done
      primary: true
      label: "Done"
      onClicked: activity.terminal.close()
    }
  }
}
