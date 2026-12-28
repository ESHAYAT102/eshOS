import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."

// Pilot, eshOS's computer use, on the island. The daemon (eshos-pilot) decides
// everything; this draws the state it sends over its socket and sends back
// what was typed, clicked and pressed (see pilot/DESIGN.md). The view is the
// field, a confirmation, a shortcut being recorded or a long answer (PilotView);
// closed, its work and result are a pill (PilotPill); and the element being
// worked on is outlined on the screen (PilotTarget).
Addon {
  id: pilotAddon
  views: [{ name: "pilot", component: pilotView }]
  pill: Component { PilotPill { pilot: pilotAddon } }

  Component {
    id: pilotView
    PilotView { host: pilotAddon.host; pilot: pilotAddon; active: pilotAddon.host.view === "pilot" }
  }

  readonly property var theme: host.theme
  readonly property bool open: host.view === "pilot"

  // ---------- What the daemon says ----------

  property string phase: "idle"
  property bool continuous: false
  property bool compact: false
  property bool stopping: false
  onContinuousChanged: if (!continuous) stopping = false
  property string by: ""
  property string voiceState: "off"
  property string transcript: ""
  property string step: ""
  property string request: ""
  property string answer: ""
  property string error: ""
  property var confirm: null
  property var target: null
  property var marks: []
  property real level: 0

  readonly property bool working: phase === "thinking" || phase === "acting"
  readonly property bool finished: phase === "done" || phase === "error"

  // ---------- The field ----------

  // What has been typed or pasted. The words heard are shown in its place
  // while it is empty.
  property string draft: ""
  // The person took over from their voice: what was heard is not wanted.
  property bool dropped: false
  // A key was pressed and the daemon has not answered yet.
  property bool opening: false
  // The long answer was asked for from the pill.
  property bool reading: false
  // The person opened the field over a running task.
  property bool steeringOpen: false
  property bool editing: false
  property bool editRequested: false
  property bool openingEdit: false
  property var keyboardWindow: null
  readonly property bool keyboardActive: !!keyboardWindow && keyboardWindow.active
  property var afterHandoff: null
  property bool showAfterHandoff: false

  function openSteering() {
    if (stopping || editRequested || editing || afterHandoff || host.view !== "rest") return
    keyboardWindow = host.pilotKeyboardWindow()
    if (!keyboardWindow) return
    openingEdit = true
    editRequested = true
    editTimeout.restart()
    send({ op: "edit", open: true })
  }
  Timer {
    id: editTimeout
    interval: 2000
    onTriggered: {
      pilotAddon.openingEdit = false
      pilotAddon.finishHandoff()
      if (pilotAddon.waiting && pilotAddon.host.view === "rest") pilotAddon.show()
    }
  }

  // Hold the daemon's edit gate until the compositor returns the keyboard.
  // A submitted correction must cancel the old task before releasing that gate.
  function handoff(window, action) {
    if (!open || afterHandoff) return
    keyboardWindow = window
    afterHandoff = action
    handoffTimeout.restart()
    closeQuietly()
    Qt.callLater(finishHandoff)
  }
  function finishHandoff() {
    if (keyboardActive || open || openingEdit) return
    var action = afterHandoff
    afterHandoff = null
    handoffTimeout.stop()
    if (action && host.view === "rest") action()
    if (editRequested) {
      editRequested = false
      send({ op: "edit", open: false })
    }
    keyboardWindow = null
    if (showAfterHandoff && waiting && host.view === "rest") show()
    showAfterHandoff = false
  }
  onKeyboardActiveChanged: if (!keyboardActive) Qt.callLater(finishHandoff)
  Timer {
    id: handoffTimeout
    interval: 1500
    onTriggered: {
      pilotAddon.afterHandoff = null
      pilotAddon.finishHandoff()
    }
  }

  readonly property string mode: !link.connected ? "offline"
    : phase === "confirm" && confirm ? "confirm"
    : phase === "keys" ? "keys"
    : reading && finished ? "answer"
    : "field"

  function openField() {
    draft = ""
    dropped = false
    reading = false
    startFailed = false
    host.view = "pilot"
  }

  // The person typed, pasted or clicked in the field.
  function edited(text, how) {
    draft = text
    if (working || waiting) return
    if (how !== "paste") {
      dropped = true
      transcript = ""
    }
    send({ op: "field", text: text, how: how })
  }

  function submit(window) {
    var steering = working || waiting
    var questionId = waiting ? confirm.id : -1
    var text = steering || draft !== "" ? draft : transcript
    if (text.trim() === "") {
      if (!steering) send({ op: "submit", text: text })
      return
    }
    handoff(window, function() {
      if (questionId !== -1 && (!waiting || confirm.id !== questionId)) return
      if (steering ? !(working || waiting) : phase !== "input") return
      if (!steering) {
        sent.restart()
        step = ""
        by = ""
        phase = "thinking"
      }
      send({ op: "submit", text: text })
    })
  }
  // A state sent before the daemon read the request must not reopen the field.
  Timer { id: sent; interval: 500 }

  function listen() {
    dropped = false
    draft = ""
    send({ op: "listen" })
  }

  property int answeredId: -1
  function reply(allow, window) {
    if (!confirm || confirm.id === answeredId) return
    var id = confirm.id
    handoff(window, function() {
      if (!confirm || confirm.id !== id) return
      answeredId = id
      send({ op: "answer", id: id, allow: allow })
    })
  }

  // ---------- Keys and clicks ----------

  function trigger() {
    if (host.view === "polkit" || afterHandoff) return
    if (!link.connected) {
      if (open) { closeQuietly(); return }
      wantTrigger = true
      openField()
      probe()
      return
    }
    // Working, asking or recording: the daemon decides what the key means.
    if (continuous || working || phase === "confirm" || phase === "keys") {
      send({ op: "trigger" })
      return
    }
    if (open && mode === "field") {
      opening = false
      send({ op: "trigger" })
      closeQuietly()
      return
    }
    // The field opens in this frame; the daemon catches up.
    opening = true
    openingTimeout.restart()
    showing = false
    openField()
    send({ op: "trigger" })
  }
  Timer { id: openingTimeout; interval: 1500; onTriggered: pilotAddon.opening = false }

  function stop() {
    wantTrigger = false
    if (continuous) {
      if (stopping) return
      stopping = true
    }
    send({ op: "stop" })
  }

  // Escape. With another view open it is for that view, not for Pilot. While
  // Pilot listens, Wispr Flow takes the key for itself and the view never
  // gets it, so it is closed from here.
  // Escape ends a conversation only when pressed twice: once is often meant for
  // the app. One press can arrive both here and in the view, hence the 80 ms.
  property double escaped: 0
  function escapePressed() {
    var now = Date.now(), since = now - escaped
    if (continuous && !(host.surfaceOpen && host.view !== "pilot")) {
      if (since < 80) return
      if (since > 800) { escaped = now; return }
    }
    escaped = 0
    endSession()
  }
  function endSession() {
    if (host.surfaceOpen && host.view !== "pilot") {
      // A password prompt is only answered by the prompt itself.
      if (voiceState === "listening" && host.view !== "polkit") host.view = "rest"
      return
    }
    if (!continuous) return
    stop()
    closeQuietly()
  }

  function settings() { host.openSettings("Pilot") }

  GlobalShortcut {
    appid: "eshos"
    name: "pilot.trigger"
    description: "Tell Pilot what to do"
    onPressed: pilotAddon.trigger()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.stop"
    description: "Stop Pilot"
    onPressed: pilotAddon.stop()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.escape"
    description: "End the ongoing Pilot session"
    onPressed: pilotAddon.escapePressed()
  }
  IpcHandler {
    target: "eshos.pilot"
    function settings(): void { pilotAddon.settings() }
    function trigger(): void { pilotAddon.trigger() }
    function stop(): void { pilotAddon.stop() }
    function state(): string {
      return JSON.stringify({ connected: link.connected, phase: pilotAddon.phase, view: pilotAddon.host.view, mode: pilotAddon.mode })
    }
  }

  // ---------- Closing ----------

  // Every way out of the view reaches the daemon, as that stops the
  // microphone. closeQuietly() is for when it already knows.
  property bool quiet: false
  property string shownMode: ""
  onModeChanged: if (open) shownMode = mode
  function closeQuietly() {
    if (!open) return
    quiet = true
    host.view = "rest"
    quiet = false
  }
  Connections {
    target: pilotAddon.host
    function onViewChanged() {
      if (pilotAddon.host.view !== "rest") {
        pilotAddon.afterHandoff = null
        if (pilotAddon.openingEdit) {
          pilotAddon.openingEdit = false
          editTimeout.stop()
          Qt.callLater(pilotAddon.finishHandoff)
        }
      }
      if (pilotAddon.host.view === "pilot") {
        pilotAddon.shownMode = pilotAddon.mode
        pilotAddon.wasOpen = true
        return
      }
      if (!pilotAddon.wasOpen) return
      var steering = pilotAddon.steeringOpen
      pilotAddon.steeringOpen = false
      pilotAddon.wasOpen = false
      pilotAddon.reading = false
      pilotAddon.wantTrigger = false
      if (steering) Qt.callLater(pilotAddon.finishHandoff)
      if (pilotAddon.quiet) return
      var to = pilotAddon.host.view
      var mode = pilotAddon.shownMode
      pilotAddon.opening = false
      if (mode === "field" && !steering) pilotAddon.send({ op: "close" })
      else if (mode === "keys") pilotAddon.send({ op: "keys", keys: "" })
      else if (mode === "answer" && !pilotAddon.continuous) pilotAddon.send({ op: "dismiss" })
      // A question another view covers (a password prompt) stays asked, and
      // waits on the pill.
      else if (mode === "confirm" && to === "polkit") pilotAddon.covered = true
      else if (mode === "confirm" && to === "rest") pilotAddon.send({ op: "close" })
    }
  }
  property bool wasOpen: false

  // A question waiting behind a password prompt comes back after it.
  readonly property string hostView: host.view
  onHostViewChanged: if (hostView === "rest" && covered) Qt.callLater(reask)
  property bool covered: false
  function reask() {
    if (host.view !== "rest") return
    if (covered && (waiting || phase === "keys")) host.view = "pilot"
    covered = false
  }

  // ---------- Following the daemon ----------

  function take(s) {
    var was = phase
    var wasCompact = compact
    var wasContinuous = continuous
    var voiceWas = voiceState
    var asked = confirm ? confirm.id : -1
    var said = answer + error
    var next = String(s.phase || "idle")
    var nextCompact = next === "input" && s.compact === true
    var nextContinuous = s.continuous === true
    var ended = wasContinuous && !nextContinuous
    editing = s.editing === true
    if (ended || next === "thinking" || next === "acting" || next === "confirm") kept = ""
    if (sent.running && next === "input" && !nextCompact && nextContinuous === wasContinuous) return
    if (next !== "input") sent.stop()

    continuous = nextContinuous
    compact = nextCompact
    if (compact && !wasCompact) {
      draft = ""
      dropped = false
    }
    by = String(s.by || "")
    voiceState = String(s.voice_state || "off")
    if (voiceState === "starting" && voiceWas !== "starting") dropped = false
    if (voiceState !== "listening") level = 0
    transcript = dropped ? "" : String(s.transcript || "")
    step = String(s.step || "")
    request = String(s.request || "")
    answer = String(s.answer || "")
    error = String(s.error || "")
    confirm = s.confirm || null
    if (!confirm) answeredId = -1
    target = s.target || null
    marks = s.marks || []
    phase = next
    if (openingEdit && editing) {
      openingEdit = false
      editTimeout.stop()
      if ((working || waiting) && host.view === "rest" && !stopping) {
        steeringOpen = true
        openField()
      } else {
        Qt.callLater(finishHandoff)
      }
    } else if (steeringOpen && !editing) {
      closeQuietly()
    }
    if (continuous && (next === "done" || next === "error") && (next !== was || answer + error !== said)) keep()

    // Listening is over and nothing was sent by itself: what was heard is
    // now ordinary text to fix and send.
    if (voiceState === "off" && voiceWas !== "off" && next === "input" && !compact && draft === "" && transcript !== "")
      draft = transcript

    if (next !== "idle" && next !== "done" && next !== "error") opening = false
    if (next !== was || compact !== wasCompact || (ended && next === "input")) moved(next, ended)
    else if (next === "confirm" && confirm && confirm.id !== asked) show()
    else if (finished && !open && answer + error !== said) announce()
  }

  function moved(next, ended) {
    if (next === "confirm") {
      show()
    } else if (next === "keys") {
      show()
    } else if (next === "input") {
      showing = false
      if (compact || ended) closeQuietly()
      else if (host.view === "polkit") send({ op: "close" })
      else if (!open) openField()
    } else if (next === "idle") {
      showing = false
      // A key just opened the field, and the daemon is still putting the
      // last result away.
      if (!opening) closeQuietly()
    } else if (next === "thinking" || next === "acting") {
      showing = false
      if (!steeringOpen) closeQuietly()
    } else if (next === "done" || next === "error") {
      if (!opening) {
        closeQuietly()
        announce()
      }
    }
  }

  function show() {
    reading = false
    covered = host.view === "polkit"
    if (openingEdit) return
    if (afterHandoff) {
      showAfterHandoff = true
      return
    }
    if (!covered && !open) openField()
  }

  // ---------- The result on the pill ----------

  // Lines as the daemon made them: a headline, then rows.
  readonly property string message: {
    var text = phase === "error" ? error : answer
    text = String(text).replace(/[ \t]+/g, " ").trim()
    return text !== "" ? text : phase === "error" ? "Something went wrong" : "Done"
  }
  onMessageChanged: if (showing) stay.restart()

  // While it listens for a follow-up, the last reply stays under the pill.
  property string kept: ""
  Timer {
    id: forget
    interval: pilotAddon.readingTime(pilotAddon.kept)
    onTriggered: if (pilotAddon.hovered) restart(); else pilotAddon.kept = ""
  }
  function keep() {
    kept = message
    forget.restart()
  }
  // Long enough to read: longer for rows and for a question.
  function readingTime(text) {
    return /\?\s*$/.test(text) ? 25000 : Math.max(6000, Math.min(30000, 4000 + text.length * 100))
  }

  // Sized here, once for every screen's copy of the pill. Past replyHeight
  // the reply scrolls.
  readonly property real messageLimit: 360
  readonly property real replyHeight: 320
  readonly property alias messageWidth: measure.contentWidth
  readonly property alias messageHeight: measure.implicitHeight
  readonly property bool more: messageHeight > replyHeight
  PilotReply {
    id: measure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.message
  }
  PilotReply {
    id: keptMeasure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.kept
  }

  property bool showing: false
  property bool hovered: false
  function announce() {
    showing = true
    stay.restart()
  }
  Timer {
    id: stay
    interval: pilotAddon.readingTime(pilotAddon.message)
    onTriggered: {
      if (pilotAddon.continuous) return
      if (pilotAddon.hovered) { restart(); return }
      pilotAddon.showing = false
      pilotAddon.send({ op: "dismiss" })
    }
  }

  readonly property bool waiting: phase === "confirm" && !!confirm
  // Words are on their way from Wispr Flow, which types them, and the field is
  // not there to take them: the island holds the keyboard for that moment (see
  // PilotSink).
  readonly property bool receiving: voiceState === "pasting" && !(phase === "input" && !compact)
    && (host.view === "pilot" || host.view === "rest")
  readonly property string hearing: voiceState === "failed" ? "Can’t listen: " + transcript
    : voiceState === "listening" && transcript.trim() !== "" ? transcript.replace(/\s+/g, " ").trim()
    : voiceState === "pasting" || voiceState === "transcribing" ? "Transcribing…"
    : voiceState === "listening" ? "Listening… say “stop”" : "Starting the microphone…"
  readonly property bool pillCanStop: working || continuous
  ongoing: !open && link.connected && (compact || working || waiting || (finished && (continuous || showing)))
  // Ahead of the other addons' pills, and in the clock's place: the middle
  // is where it says what it is doing.
  pillAsks: ongoing
  readonly property bool revealIsland: true
  pillWidth: compact ? (kept === "" ? 248 : Math.max(248, keptMeasure.contentWidth + 60)) : working ? (continuous ? 360 : 320) : waiting ? 280
    : Math.max(200, messageWidth + (pillCanStop ? 92 : 76))
  pillHeight: compact ? (kept === "" ? restHeight : restHeight + Math.min(replyHeight, keptMeasure.implicitHeight) + 14)
    : working && continuous ? restHeight + 20
    : working || waiting ? restHeight : Math.max(restHeight, Math.min(replyHeight, messageHeight) + 26)
  pillRadius: pillHeight > restHeight ? 24 : 0
  function pillClicked() {
    if (compact) { send({ op: "expand" }); return }
    if (working) { openSteering(); return }
    if (waiting) { show(); return }
    showing = false
    if (more) {
      reading = true
      host.view = "pilot"
    } else if (!continuous) {
      send({ op: "dismiss" })
    }
  }

  // ---------- The outline on screen ----------

  readonly property bool marking: !!target && phase !== "idle" && link.connected
  onMarkingChanged: if (marking) { marked = true; unmark.stop() } else unmark.restart()
  // The windows last just long enough to fade out, then go.
  property bool marked: false
  Timer { id: unmark; interval: 140; onTriggered: pilotAddon.marked = false }
  Variants {
    model: pilotAddon.marked ? Quickshell.screens : []
    delegate: Component { PilotTarget { pilot: pilotAddon } }
  }

  // ---------- What Pilot drew: circles, boxes and arrows ----------

  Variants {
    model: link.connected && pilotAddon.marks.length > 0 ? Quickshell.screens : []
    delegate: Component { PilotMarks { pilot: pilotAddon } }
  }

  // ---------- The socket ----------

  readonly property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/eshos-pilot.sock"
  readonly property bool connected: link.connected
  // A key pressed while the daemon was away, to send once it is back.
  property bool wantTrigger: false

  function send(line) {
    if (!link.connected) return
    link.write(JSON.stringify(line) + "\n")
    link.flush()
  }

  Socket {
    id: link
    path: pilotAddon.socketPath
    parser: SplitParser {
      onRead: function(line) {
        var message
        try { message = JSON.parse(line) } catch (e) { return }
        if (message.type === "level") pilotAddon.level = Math.max(0, Math.min(1, Number(message.level) || 0))
        else if (message.type === "state") pilotAddon.take(message)
      }
    }
    onConnectionStateChanged: {
      if (connected) {
        starting = false
        pilotAddon.startFailed = false
        pilotAddon.send({ op: "watch" })
        if (pilotAddon.wantTrigger || pilotAddon.open) {
          pilotAddon.wantTrigger = false
          pilotAddon.opening = true
          openingTimeout.restart()
          pilotAddon.send({ op: "trigger" })
        }
      } else {
        pilotAddon.lost()
      }
    }
  }
  function lost() {
    editTimeout.stop()
    handoffTimeout.stop()
    afterHandoff = null
    showAfterHandoff = false
    openingEdit = false
    editRequested = false
    editing = false
    keyboardWindow = null
    if (steeringOpen) closeQuietly()
    phase = "idle"
    kept = ""
    continuous = false
    compact = false
    voiceState = "off"
    transcript = ""
    confirm = null
    target = null
    marks = []
    showing = false
    opening = false
    level = 0
  }

  // Connecting to a socket that isn't there logs a warning each time, so it
  // is looked for first (a FileView takes a socket for a missing file).
  Process {
    id: seek
    command: ["test", "-S", pilotAddon.socketPath]
    onExited: function(code) { if (code === 0 && !link.connected) pilotAddon.dial() }
  }
  function probe() { if (!link.connected) seek.running = true }
  function dial() {
    link.connected = false
    link.connected = true
  }
  property bool starting: false
  property bool startFailed: false
  Timer {
    interval: pilotAddon.starting ? 200 : 2000
    repeat: true
    running: !link.connected
    triggeredOnStart: true
    onTriggered: pilotAddon.probe()
  }

  function start() {
    if (starting) return
    starting = true
    startFailed = false
    wantTrigger = true
    starter.running = true
    giveUp.restart()
  }
  Process {
    id: starter
    command: ["systemctl", "--user", "start", "eshos-pilot"]
    onExited: function(code) {
      if (code !== 0) { pilotAddon.starting = false; pilotAddon.startFailed = true }
    }
  }
  Timer {
    id: giveUp
    interval: 6000
    onTriggered: if (!link.connected && pilotAddon.starting) { pilotAddon.starting = false; pilotAddon.startFailed = true }
  }
}
