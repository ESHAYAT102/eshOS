import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// Pending system updates (pacman, AUR, flatpak, mise), found with
// eshos-check-updates a minute after the shell starts and then every two
// hours. The Control Center's update button is greyed out when there are none,
// and an eshOS release marked important is announced in a notification.
// Installed into Island's addons/updates by caelestia-mode island.
Addon {
  id: updatesAddon

  property int count: 0
  property var rows: []
  readonly property bool checking: checker.running
  property bool releaseError: false
  property bool checked: false
  // The newest pending eshOS release marked as important, or "".
  readonly property string important: {
    var found = ""
    for (var i = 0; i < rows.length; i++) if (rows[i].source === "eshOS" && rows[i].important) found = rows[i].new
    return found
  }
  property string announced: ""
  onImportantChanged: {
    if (!important || important === announced) return
    announced = important
    Quickshell.execDetached(["notify-send", "-u", "critical", "-a", "eshOS", "Important eshOS update",
      "eshOS " + important + " fixes an important problem. Open the Control Center and press Update."])
  }

  function refresh() { if (!checker.running) checker.running = true }

  Timer { interval: 60 * 1000; running: true; onTriggered: updatesAddon.refresh() }
  Timer { interval: 2 * 60 * 60 * 1000; running: true; repeat: true; onTriggered: updatesAddon.refresh() }
  // After the update button: look again for a while, so the button greys out.
  Timer { id: afterUpdate; interval: 4 * 60 * 1000; repeat: true; property int left: 0
    onTriggered: { updatesAddon.refresh(); if (--left <= 0) stop() } }
  function updateStarted() { afterUpdate.left = 6; afterUpdate.restart() }

  // Any update, however it was started (the button, SUPER + U, a terminal),
  // writes to the pacman log, so look again shortly after it goes quiet.
  FileView {
    path: "/var/log/pacman.log"
    watchChanges: true
    printErrors: false
    onFileChanged: logQuiet.restart()
  }
  Timer { id: logQuiet; interval: 20 * 1000; onTriggered: updatesAddon.refresh() }

  Process {
    id: checker
    command: ["eshos-check-updates", "--status"]
    stdout: StdioCollector {
      onStreamFinished: {
        var list = []
        try {
          const result = JSON.parse(text)
          list = result.rows
          updatesAddon.releaseError = result.releaseError
        } catch (e) { return }
        updatesAddon.rows = list
        updatesAddon.count = list.length
        updatesAddon.checked = true
      }
    }
  }
}
