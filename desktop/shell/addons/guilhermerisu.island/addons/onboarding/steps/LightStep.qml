import QtQuick
import Quickshell.Io

Step {
  id: step
  ownsPicture: true
  readonly property bool waiting: !!setup && setup.currentId === "light-waiting"
  readonly property bool showing: !!view_ && view_.onScreen && !!setup && (waiting || setup.currentId === "light-working")
  primary: waiting ? "Got it" : "Show me the pulse"

  // Only the visible screen drives the keyboard. Renew a short lease so a
  // shell crash or a monitor disconnect can't leave a demo running.
  Process { id: demo }
  function refresh() {
    if (demo.running) return
    demo.command = ["eshos-agent-light", "demo", showing ? (waiting ? "waiting" : "working") : "off"]
    demo.running = true
  }
  onShowingChanged: refresh()
  onWaitingChanged: if (showing) refresh()
  Timer { running: step.showing; repeat: true; interval: 1000; onTriggered: step.refresh() }

  Rectangle {
    anchors.horizontalCenter: parent.horizontalCenter
    width: 156; height: 82; radius: 16
    color: "#242426"
    Rectangle {
      x: 2; y: 1; width: parent.width - 4; height: parent.height - 7; radius: 14
      color: "#38383b"; border.color: "#505054"
      Rectangle {
        id: lamp
        x: 15; y: 13; width: 9; height: 9; radius: 5
        property bool lit: true
        color: lit ? "#afff94" : "#19191b"
        Behavior on color { ColorAnimation { duration: 90 } }
        Rectangle {
          anchors.centerIn: parent
          width: 17; height: 17; radius: 9
          color: "#304bff62"; visible: lamp.lit
        }
        Timer {
          running: step.showing && step.waiting
          triggeredOnStart: true; repeat: true; interval: 50
          onTriggered: lamp.lit = Date.now() % 1000 < 500
          onRunningChanged: if (!running) lamp.lit = true
        }
      }
      Text {
        x: 14; anchors.bottom: parent.bottom; anchors.bottomMargin: 11
        text: "caps lock"; color: "white"
        font.family: step.theme ? step.theme.textFontFamily : ""
        font.pixelSize: 16
      }
    }
  }
}
