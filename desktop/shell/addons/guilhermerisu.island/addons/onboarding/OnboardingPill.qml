import QtQuick
import "../../components"
import "../terminal"
import "OnboardingLogic.js" as Logic

// Setup while the island shows something else: how far it got, or what it is
// waiting for. Click to go back. The clock keeps the middle.
Item {
  id: pill
  required property var setup
  readonly property var theme: setup.host.theme
  readonly property bool updating: setup.updateState === "running"
  readonly property bool waiting: setup.taskState === "running"
  readonly property bool installing: setup.appsState === "running"

  readonly property string word: waiting && setup.taskCode ? setup.taskCode
    : waiting ? "Waiting"
    : installing ? "Installing " + Math.min(setup.appsChosen.length, setup.appsFinished + 1) + " of " + setup.appsChosen.length
    : updating ? (setup.updateNow.progress >= 0 ? Math.round(setup.updateNow.progress * 100) + "%" : "Updating")
    : "Setup " + setup.index + "/" + (Logic.STEPS.length - 1)

  opacity: pillShownNow ? 1 : 0
  readonly property bool pillShownNow: setup.pillShown
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  ActivityRing {
    anchors.left: parent.left
    anchors.leftMargin: (pill.setup.host.pillHeight - height) / 2
    anchors.verticalCenter: parent.verticalCenter
    host: pill.setup.host
    working: (pill.waiting || pill.installing || pill.updating) && pill.visible
  }
  Text {
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    text: pill.word
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.DemiBold
    font.features: { "tnum": 1 }
  }
}
