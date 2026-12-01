import QtQuick

// The first update. Once it runs, the next steps can be done meanwhile.
Step {
  id: step
  readonly property string state_: setup ? setup.updateState : ""
  readonly property bool done: !!setup && (state_ === "done" || (state_ === "" && setup.isDone("update")))
  readonly property bool needsPassword: !!setup && !setup.password && !done && state_ !== "running"

  primary: done || state_ === "running" ? "Continue" : state_ === "error" ? "Try again" : "Update now"
  ready: done || state_ === "running" || (!!setup && (!!setup.password || password.text !== "") && !setup.verifying)
  function activate() {
    if (done || state_ === "running") { setup.forward(); return }
    setup.withPassword(password.text, function() { setup.update() })
  }
  function takeFocus() { if (!needsPassword) return false; password.take(); return true }

  Field {
    id: password
    view_: step.view_
    visible: step.needsPassword
    secret: true
    placeholder: "Your login password"
    onSubmitted: step.activate()
  }

  Column {
    anchors.horizontalCenter: parent.horizontalCenter
    width: 420
    spacing: 8
    visible: step.state_ === "running"
    Note {
      theme: step.theme
      text: !step.setup ? "" : (step.setup.updateNow.step || "Working…")
      color: step.theme ? step.theme.text : "white"
    }
    Rectangle {
      id: track
      width: parent.width
      height: 6
      radius: 3
      color: step.theme ? step.theme.fill("raised") : "transparent"
      clip: true
      readonly property real at: step.setup ? step.setup.updateNow.progress : -1
      Rectangle {
        height: parent.height
        radius: 3
        color: step.theme ? step.theme.system.green : "green"
        width: track.at >= 0 ? track.width * track.at : track.width * 0.25
        x: track.at >= 0 ? 0 : sweep.at * (track.width + width) - width
      }
      QtObject { id: sweep; property real at: 0 }
      NumberAnimation {
        target: sweep; property: "at"; from: 0; to: 1; duration: 1300
        loops: Animation.Infinite; running: track.visible && track.at < 0
      }
    }
  }

  Note {
    theme: step.theme
    bad: !!step.setup && (step.setup.passwordError !== "" || step.state_ === "error")
    text: !step.setup ? "" : step.setup.passwordError ? step.setup.passwordError
      : step.state_ === "error" ? step.setup.updateMessage
      : step.state_ === "running" && step.setup.appsState === "running" ? "It starts when your apps have installed."
      : step.state_ === "running" ? "It carries on while you do the next steps."
      : step.done ? (step.setup.info.update && step.setup.info.update.reboot ? "Updated. A restart is offered at the end." : "Up to date.")
      : "A snapshot is taken first, so it can be undone."
  }
}
