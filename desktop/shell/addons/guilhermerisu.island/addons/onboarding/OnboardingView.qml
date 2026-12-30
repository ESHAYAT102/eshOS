import QtQuick
import QtQuick.Window
import Quickshell
import "../../components"
import "../terminal"
import "OnboardingLogic.js" as Logic
import "steps"

// The setup card: progress dots, the step's icon, title and one line, the
// step's own controls, and Back, Skip and the main button.
//
// A step's controls (steps/*.qml) say what the main button reads (`primary`),
// whether it can be pressed (`ready`), what it does (`activate()`), and take
// the keyboard when they have a field for it (`takeFocus()`).
Item {
  id: view
  required property var host
  required property var setup
  property bool active: false
  property bool standaloneFace: false
  readonly property var theme: host.theme
  // Every screen has a copy of this view; only the shown one takes the keys.
  readonly property bool onScreen: active && Screen.name === host.outputName
  readonly property var step: standaloneFace ? Logic.STEPS[Logic.indexOf("face")] : setup.step
  readonly property var body: loader.item
  readonly property bool first: !standaloneFace && step.id === "welcome"
  readonly property bool last: !standaloneFace && step.id === "done"
  readonly property bool settled: standaloneFace ? !!body && body.done : !last && !first && setup.isDone(step.id)

  implicitHeight: column.implicitHeight

  function takeFocus() {
    if (!onScreen) return
    if (!body || !body.takeFocus()) keys.forceActiveFocus()
  }
  function primaryPressed() { if (body && body.ready) body.activate() }
  function close() {
    if (standaloneFace) setup.closeFaceUnlock()
    else setup.collapse()
  }
  onOnScreenChanged: focusLater.restart()
  Component.onCompleted: focusLater.restart()
  Connections {
    target: view.setup
    function onIndexChanged() { focusLater.restart() }
    function onTaskStateChanged() { focusLater.restart() }
    function onTaskPasteChanged() { focusLater.restart() }
    function onPasswordChanged() { focusLater.restart() }
  }
  // The island takes the keyboard a moment after the view opens.
  Timer { id: focusLater; interval: 150; onTriggered: view.takeFocus() }

  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { view.primaryPressed(); event.accepted = true }
      else if (event.key === Qt.Key_Escape) { view.close(); event.accepted = true }
      else if (view.body && view.body.key) event.accepted = view.body.key(event)
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: 18

    Item {
      width: parent.width
      height: 20
      Row {
        anchors.centerIn: parent
        visible: !view.standaloneFace
        spacing: 6
        Repeater {
          model: Logic.STEPS.length
          delegate: Rectangle {
            required property int index
            readonly property bool current: index === view.setup.index
            width: current ? 18 : 6
            height: 6
            radius: 3
            color: current ? view.theme.accent
              : view.setup.isDone(Logic.STEPS[index].id) ? view.theme.accentFill("ring") : view.theme.fill("stronger")
            Behavior on width { MotionAnimation { theme: view.theme; pace: "standard" } }
          }
        }
      }
      Rectangle {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 24; height: 24; radius: 12
        color: closeMouse.containsMouse ? view.theme.fill("stronger") : view.theme.fill("raised")
        Text { anchors.centerIn: parent; text: "×"; color: view.theme.text; font.pixelSize: 15; font.weight: Font.Bold }
        MouseArea {
          id: closeMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: view.close()
        }
      }
    }

    Rectangle {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: !view.first && !(view.body && view.body.ownsPicture === true)
      width: 64; height: 64; radius: 32
      readonly property color good: view.theme.system.green
      color: view.settled ? Qt.rgba(good.r, good.g, good.b, 0.18) : view.theme.accentFill("soft")
      Text {
        anchors.centerIn: parent
        text: view.settled ? "󰄬" : view.step.glyph
        color: view.settled ? view.theme.system.green : view.theme.accent
        font.family: view.theme.fontFamily
        font.pixelSize: view.theme.px(28)
      }
    }
    // The ESH wordmark the boot splash draws, in the accent colour.
    Loader {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: view.first
      active: view.first
      width: 196
      height: 98
      source: "file://" + (Quickshell.env("ESHOS_PATH") || "/usr/share/eshos") + "/default/splash/ui/Logo.qml"
      onLoaded: item.color = Qt.binding(function() { return view.theme.accent })
    }

    Column {
      width: parent.width
      spacing: 6
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: view.step.title
        color: view.theme.text
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.title1
        font.weight: Font.DemiBold
      }
      Text {
        width: parent.width
        visible: text !== ""
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: view.step.line
        color: view.theme.muted
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body
      }
    }

    Loader {
      id: loader
      width: parent.width
      source: {
        var id = view.step.id
        var file = id === "welcome" ? "WelcomeStep" : id === "face" ? "FaceStep" : id === "internet" ? "WifiStep"
          : id === "apps" ? "AppsStep" : id === "update" ? "UpdateStep" : id === "tailscale" ? "TailscaleStep" : id === "shortcuts" ? "ShortcutsStep"
          : id === "pilot" ? "PilotStep"
          : view.step.tutorial ? "LightStep" : id === "done" ? "DoneStep" : "SigninStep"
        return Qt.resolvedUrl("steps/" + file + ".qml")
      }
      onLoaded: {
        item.view_ = view
        focusLater.restart()
      }
    }

    Item {
      width: parent.width
      height: 32
      PanelButton {
        anchors.left: parent.left
        theme: view.theme
        visible: !view.standaloneFace && !view.first
        label: "Back"
        onClicked: view.setup.back()
      }
      Row {
        anchors.right: parent.right
        spacing: 8
        PanelButton {
          theme: view.theme
          visible: !view.standaloneFace && !view.first && !view.last && !view.settled
          label: "Skip"
          onClicked: view.setup.skip()
        }
        PanelButton {
          theme: view.theme
          primary: true
          enabled: !!view.body && view.body.ready
          label: view.body ? view.body.primary : "Continue"
          onClicked: view.primaryPressed()
        }
      }
    }
  }
}
