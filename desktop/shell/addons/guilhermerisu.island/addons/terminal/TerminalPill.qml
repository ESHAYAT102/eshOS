import QtQuick
import "../../components"

// A command at work while the island shows something else (see
// TerminalAddon). The island keeps the clock in the middle, so this only draws
// the two ends, as its update pill does: the loading ring leading, and one
// short word or the percentage trailing. Click to go back.
Item {
  id: pill
  required property var terminal
  readonly property var theme: terminal.host.theme
  readonly property string title: terminal.title

  readonly property string word: terminal.finished ? (terminal.exitCode === 0 ? "Done" : "Failed")
    : terminal.request ? "Waiting"
    : terminal.progress >= 0 ? Math.round(terminal.progress * 100) + "%"
    : /remov|uninstall/i.test(title) ? "Removing"
    : /install/i.test(title) ? "Installing"
    : /updat/i.test(title) ? "Updating"
    : "Working"

  opacity: terminal.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  DotBackdrop {
    anchors.fill: parent
    host: pill.terminal.host
    ink: pill.theme.accent
    value: pill.terminal.finished ? 1 : pill.terminal.progress >= 0 ? pill.terminal.progress : -1
    running: pill.terminal.pillShown
    strength: 0.95
    trailing: 40
  }

  ActivityRing {
    anchors.left: parent.left
    anchors.leftMargin: (pill.terminal.host.pillHeight - height) / 2
    anchors.verticalCenter: parent.verticalCenter
    host: pill.terminal.host
    working: !pill.terminal.finished
    failed: pill.terminal.finished && pill.terminal.exitCode !== 0
    visible: pill.visible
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
