import QtQuick
import Quickshell

// The face scan: the login password (face data is encrypted with it), then the
// camera as Glance shows it (FaceRing), with what to do next under it.
Step {
  id: step
  readonly property bool standalone: !!view_ && view_.standaloneFace
  readonly property bool mine: !!setup && setup.taskStep === (standalone ? "face-unlock" : "face")
  readonly property bool scanning: mine && setup.taskState === "running"
  readonly property bool done: !!setup && (standalone ? mine && setup.taskState === "done" : setup.isDone("face"))
  readonly property var scan: setup ? setup.face : null
  readonly property bool needsPassword: !!setup && (standalone || !setup.password) && !done && !scanning

  // Every pose is in; the face data is being saved, or has been.
  readonly property bool captured: mine && !!scan && scan.pose === "done"
  ownsPicture: scanning || (!standalone && captured && setup.taskState === "done")
  primary: scanning ? (captured ? "Saving…" : "Scanning…") : done ? (standalone ? "Done" : "Continue")
    : mine && setup.taskState === "error" ? "Try again" : "Scan my face"
  ready: !scanning && (done || (!!setup && ((!standalone && !!setup.password) || password.text !== "") && !setup.verifying))
  function activate() {
    if (!ready) return
    if (standalone) {
      if (done) setup.closeFaceUnlock()
      else {
        setup.runTask("face-unlock", ["face"], password.text)
        password.clear()
      }
      return
    }
    setup.withPassword(password.text, function() { setup.runTask("face", ["face"], setup.password) })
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

  FaceRing {
    visible: step.ownsPicture
    anchors.horizontalCenter: parent.horizontalCenter
    source: step.ownsPicture && step.scan
      ? "file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/eshos-onboarding/face.jpg?" + step.scan.frame : ""
    captured: step.ownsPicture && step.scan ? step.scan.captured : []
    holding: !!step.scan && step.scan.holding === true
    complete: step.ownsPicture && step.captured
    backdrop: step.theme ? step.theme.background : "black"
  }

  Text {
    visible: step.ownsPicture
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.WordWrap
    text: !step.scan ? "Starting the camera…" : step.captured ? "Done"
      : !step.scan.face ? "Looking for your face" : step.scan.tooFar ? "Move a little closer" : step.scan.instruction
    color: step.theme ? step.theme.text : "white"
    font.family: step.theme ? step.theme.textFontFamily : "sans"
    font.pixelSize: step.theme ? step.theme.size.title2 : 17
    font.weight: Font.Medium
  }

  Note {
    theme: step.theme
    text: !step.setup ? "" : !step.standalone && step.setup.passwordError ? step.setup.passwordError
      : step.mine && step.setup.taskState === "error" ? step.setup.taskMessage
      : step.ownsPicture ? (!step.scan ? "" : step.captured
          ? step.scan.samples + " samples across " + step.scan.poseCount + " poses"
          : Math.min(step.scan.poseIndex + 1, step.scan.poseCount) + " of " + step.scan.poseCount
            + (step.scan.widened ? " — hold whatever angle you can, this one is being lenient" : ""))
      : step.done ? "Face unlock is on for the lock screen and sudo."
      : "The password is never saved. Your face data stays on this computer."
    bad: !!step.setup && ((!step.standalone && step.setup.passwordError !== "") || (step.mine && step.setup.taskState === "error"))
  }
}
