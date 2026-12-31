import QtQuick
import Quickshell.Io
import ".."

// Only supply status to Control Center. Hex draws its own recording indicator.
Addon {
  id: dictationAddon
  property string phase: "idle"

  function update(text) {
    var next = "idle"
    try {
      var capture = JSON.parse(text).capture
      if (capture.recording === "dictation") next = "recording"
      else if (capture.pending_jobs > 0 || capture.state === "transcribing") next = "transcribing"
    } catch (e) {}
    phase = next
  }

  // Hex exposes one snapshot per request. Never overlap probes.
  Timer {
    interval: dictationAddon.phase === "idle" ? 800 : 250
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: if (!probe.running) probe.running = true
  }
  Process {
    id: probe
    command: ["hex", "status", "--json"]
    stdout: StdioCollector { onStreamFinished: dictationAddon.update(text) }
  }
}
