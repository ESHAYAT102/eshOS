import QtQuick
import Quickshell
import "../OnboardingLogic.js" as Logic

// The end: confetti, what was left for later (click one to go back to it), and
// a restart when the update needs one.
Step {
  id: step
  readonly property var remaining: setup ? Logic.unfinished(setup.info, setup.results) : []
  readonly property bool installing: !!setup && setup.appsState === "running"
  readonly property bool updating: !!setup && setup.updateState === "running"
  readonly property bool restart: !!setup && !!setup.info.update && !!setup.info.update.reboot

  primary: installing ? "Installing apps…" : updating ? "Updating…" : restart ? "Restart" : "Finish"
  ready: !updating && !installing
  function activate() {
    var again = restart
    setup.finish()
    if (again) Quickshell.execDetached(["eshos-system", "reboot"])
  }
  Component.onCompleted: Quickshell.execDetached(["eshos-confetti"])

  Flow {
    anchors.horizontalCenter: parent.horizontalCenter
    width: Math.min(520, parent.width)
    spacing: 8
    visible: step.remaining.length > 0
    Repeater {
      model: step.remaining
      delegate: Rectangle {
        required property var modelData
        width: text.implicitWidth + 24
        height: 28
        radius: 14
        color: !step.theme ? "transparent" : mouse.containsMouse ? step.theme.fill("strong") : step.theme.fill("raised")
        Text {
          id: text
          anchors.centerIn: parent
          text: parent.modelData.title + (parent.modelData.reason === "Skipped" ? "" : " · " + parent.modelData.reason)
          color: step.theme ? step.theme.text : "white"
          font.family: step.theme ? step.theme.textFontFamily : "sans"
          font.pixelSize: step.theme ? step.theme.size.callout : 12
        }
        MouseArea {
          id: mouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: step.setup.goTo(Logic.indexOf(parent.modelData.id))
        }
      }
    }
  }

  Note {
    theme: step.theme
    text: step.installing ? "Your apps are still installing." : step.updating ? "The update is still running." : step.restart ? "Restart to finish the update."
      : step.remaining.length ? "Left for later, under Setup > Onboarding in the menu." : "Everything is set up."
  }
}
