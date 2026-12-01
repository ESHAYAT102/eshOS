import QtQuick
import Quickshell

// Tailscale sign-in: a code to scan with a phone, or the page in the browser.
Step {
  id: step
  readonly property bool mine: !!setup && setup.taskStep === "tailscale"
  readonly property bool running: mine && setup.taskState === "running"
  readonly property bool done: !!setup && setup.isDone("tailscale")
  readonly property string link: running ? setup.taskUrl : ""
  readonly property bool needsPassword: !!setup && !setup.password && !done && !running

  ownsPicture: link !== "" && setup.taskQr !== ""
  primary: done ? "Continue" : link !== "" ? "Open in browser" : running ? "Connecting…"
    : mine && setup.taskState === "error" ? "Try again" : "Sign in"
  ready: done || link !== "" || (!running && !!setup && (!!setup.password || password.text !== "") && !setup.verifying)
  function activate() {
    if (done) { setup.forward(); return }
    if (link !== "") { Quickshell.execDetached(["xdg-open", link]); setup.collapse(); return }
    setup.withPassword(password.text, function() { setup.runTask("tailscale", ["tailscale"], setup.password) })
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

  Rectangle {
    anchors.horizontalCenter: parent.horizontalCenter
    visible: step.ownsPicture
    width: 192
    height: 192
    radius: 14
    color: "white"
    Image {
      anchors.fill: parent
      anchors.margins: 8
      cache: false
      smooth: false
      source: step.ownsPicture ? "file://" + step.setup.taskQr : ""
    }
  }

  Note {
    theme: step.theme
    bad: !!step.setup && (step.setup.passwordError !== "" || (step.mine && step.setup.taskState === "error"))
    text: {
      if (!step.setup) return ""
      if (step.setup.passwordError) return step.setup.passwordError
      if (step.mine && step.setup.taskState === "error") return step.setup.taskMessage
      if (step.done) {
        var machines = step.setup.info.tailscale ? step.setup.info.tailscale.machines || [] : []
        return machines.length ? "Connected: " + machines.join(", ") : "Connected."
      }
      if (step.link !== "") return "Scan the code with your phone, or open the page here."
      return ""
    }
  }
}
