pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
  id: root
  property var data: ({ alarms: [], ringing: 0 })
  readonly property bool ringing: !!data.ringing
  readonly property var alarms: data.alarms
  property string error: ""
  property bool ready: false
  signal saved()
  FileView {
    id: state
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/eshos-alarm.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: root.ready = false
    onLoaded: {
      try {
        root.data = JSON.parse(text())
        root.ready = true
      } catch (_) { root.ready = false }
    }
  }
  Timer { interval: 5000; repeat: true; running: !root.ready; onTriggered: state.reload() }
  function send(args) {
    if (command.running) return
    error = ""
    command.command = ["eshos-alarm"].concat(args)
    command.running = true
  }
  Process {
    id: command
    onExited: function(code) {
      if (code !== 0) root.error = "Couldn’t update alarms. Check the alarm service."
      else if (command.command[1] === "set") root.saved()
      state.reload()
    }
  }
}
