import QtQuick
import Quickshell.Io
import ".."

// Hex (push-to-talk dictation) on the island: while it listens the island
// holds a pill with a red recording dot, a live-looking level and the length;
// while it transcribes, the same pill with a spinner. Clicking it while
// recording stops and transcribes.
Addon {
  id: dictationAddon
  pill: Component { HexPill { dictation: dictationAddon } }
  ongoing: phase !== "idle"
  pillWidth: 310
  // Recording must show even where the island hides itself (see patch-island.py).
  readonly property bool revealIsland: true
  function pillClicked() { if (phase === "recording") control("stop") }

  // idle | recording | transcribing
  property string phase: "idle"
  property double startedAt: 0
  property double now: Date.now()
  readonly property double elapsed: startedAt > 0 ? Math.max(0, now - startedAt) : 0

  Timer {
    interval: 250
    repeat: true
    running: dictationAddon.phase === "recording"
    onTriggered: dictationAddon.now = Date.now()
  }

  function timeText(ms) {
    var s = Math.floor(ms / 1000), m = Math.floor(s / 60)
    s = s % 60
    return m + ":" + (s < 10 ? "0" + s : s)
  }

  function update(text) {
    var next = "idle"
    try {
      var capture = JSON.parse(text).capture
      if (capture.recording === "dictation") next = "recording"
      else if (capture.pending_jobs > 0 || capture.state === "transcribing") next = "transcribing"
    } catch (e) {}
    if (next === "recording" && phase !== next) { startedAt = Date.now(); now = startedAt }
    if (next === "idle") startedAt = 0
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
  Process { id: controller }
  function control(action) {
    controller.command = ["hex", "dictation", action]
    controller.running = true
  }
}
