import QtQuick
import Quickshell.Io
import ".."

// Tailscale devices as an island view (see TailscaleView): `show tailscale`.
Addon {
  id: tsAddon
  views: [{ name: "tailscale", width: 480, component: tsView },
          { name: "taildrop", width: 480, component: dropView }]
  Component {
    id: dropView
    TaildropView { addon: tsAddon }
  }
  // Keep receiving even if the island closes.
  readonly property bool receiving: receive.running
  property string result: ""
  function receiveFiles() {
    if (receive.running) return
    result = ""
    receive.running = true
  }
  Process {
    id: receive
    command: ["bash", "/usr/share/eshos/default/taildrop.sh", "get", "--verbose", "--conflict=rename", tsAddon.host.downloads.folder]
    stdout: StdioCollector { id: output; waitForEnd: true }
    stderr: StdioCollector { id: errors; waitForEnd: true }
    onExited: function(code) {
      var empty = /moved 0\/0 files/.test(output.text + errors.text)
      tsAddon.result = errors.text.includes("Taildrop authorization cancelled or denied.") ? "Authorization cancelled or denied"
        : code !== 0 ? "Couldn’t receive files. Check Tailscale."
        : empty ? "No files waiting" : "Saved to Downloads"
      if (tsAddon.host.view === "rest") tsAddon.host.showFeedback(tsAddon.result, 2600, "system")
    }
  }
  Component {
    id: tsView
    TailscaleView { host: tsAddon.host; active: tsAddon.host.view === "tailscale" }
  }
}
