import QtQuick
import Quickshell

// Claude Code, Codex, GitHub, GitLab and ZapFast: start the sign-in, wait for
// it, and answer what it asks for (a code to paste, or one to type at GitHub).
Step {
  id: step
  readonly property string id_: setup ? setup.currentId : ""
  readonly property bool mine: !!setup && setup.taskStep === id_
  readonly property bool running: mine && setup.taskState === "running"
  readonly property bool failed: mine && setup.taskState === "error"
  readonly property bool done: !!setup && setup.isDone(id_)
  readonly property bool gitlab: id_ === "gitlab"
  readonly property bool zapfast: id_ === "zapfast"
  readonly property string code: running ? setup.taskCode : ""
  readonly property bool pasting: running && setup.taskPaste

  primary: done ? "Continue"
    : code !== "" ? "Open GitHub"
    : pasting ? "Send code"
    : running ? (zapfast ? "Show ZapFast" : "Waiting…")
    : failed ? "Try again" : zapfast ? "Open ZapFast" : gitlab ? "Connect" : "Sign in"
  ready: done || (code !== "" && setup.taskUrl !== "") || (pasting && paste.text !== "") || (running && zapfast)
    || (!running && (!gitlab || (host.text !== "" && token.text !== "")))
  function activate() {
    if (done) { setup.forward(); return }
    if (code !== "") { Quickshell.execDetached(["xdg-open", setup.taskUrl]); setup.collapse(); return }
    if (pasting) { setup.answer(paste.text); paste.clear(); return }
    if (gitlab) { setup.runTask(id_, ["gitlab", host.text], token.text); return }
    if (zapfast) { setup.runTask(id_, ["zapfast"], ""); return }
    setup.runTask(id_, ["signin", id_], "")
  }
  function takeFocus() {
    if (pasting) { paste.take(); return true }
    if (gitlab && !done && !running) { host.take(); return true }
    return false
  }

  Field {
    id: host
    view_: step.view_
    visible: step.gitlab && !step.done && !step.running
    placeholder: "Server address, such as git.example.com"
    onSubmitted: token.take()
  }
  Field {
    id: token
    view_: step.view_
    visible: host.visible
    secret: true
    placeholder: "Access token with the api scope"
    onSubmitted: if (step.ready) step.activate()
  }

  Text {
    visible: step.code !== ""
    anchors.horizontalCenter: parent.horizontalCenter
    text: step.code
    color: step.theme ? step.theme.text : "white"
    font.family: "JetBrainsMono Nerd Font"
    font.pixelSize: step.theme ? step.theme.px(34) : 34
    font.weight: Font.Bold
    font.letterSpacing: 4
  }

  Field {
    id: paste
    view_: step.view_
    visible: step.pasting
    placeholder: "Paste the code from the browser, if it shows one"
    onSubmitted: if (step.ready) step.activate()
  }

  Note {
    theme: step.theme
    bad: step.failed
    text: !step.setup ? ""
      : step.failed ? step.setup.taskMessage
      : step.done ? (step.zapfast ? "WhatsApp is linked." : "Signed in.")
      : step.code !== "" ? "The code is copied. Paste it on GitHub's page."
      : step.running && step.zapfast ? "On your phone: WhatsApp, Linked devices, Link a device, then scan the code in ZapFast."
      : step.running && step.gitlab ? "Checking…"
      : step.running ? "Finish signing in, in your browser."
      : step.gitlab ? "Create the token on your server under Preferences, Access tokens." : ""
  }
}
