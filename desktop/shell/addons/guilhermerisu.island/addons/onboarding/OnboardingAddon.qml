import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "../terminal/TerminalLogic.js" as TerminalLogic
import "OnboardingLogic.js" as Logic

// First-login setup on the island: one step at a time, in a card, with Skip on
// every step. Closed early, a pill shows how far it got and reopens it. The
// work itself (checks, sign-ins, the update, the face scan) is done by
// `eshos-onboarding`.
Addon {
  id: onboarding

  views: [
    { name: "onboarding", width: 640, padding: 24, component: onboardingView },
    { name: "face-unlock", width: 540, padding: 24, component: faceUnlockView }
  ]
  pill: Component { OnboardingPill { setup: onboarding } }
  ongoing: started && !finished && host.view !== "onboarding"
  pillWidth: 280
  readonly property bool revealIsland: true
  function pillClicked() { host.view = "onboarding" }

  // ---------- where setup is ----------

  property bool started: false      // shown at least once since login
  property bool finished: false
  property int index: 0
  readonly property var step: Logic.STEPS[index]
  readonly property string currentId: step.id
  // id -> "done" | "skipped"
  property var results: ({})
  // id -> what `eshos-onboarding checks` found
  property var info: ({})

  function isDone(id) { return results[id] === "done" || !!(info[id] && info[id].done) }
  function mark(id, result) {
    var next = Object.assign({}, results)
    next[id] = result
    results = next
    save()
  }
  function note(id, found) {
    if (id === "apps") found = Object.assign({ failed: appsFailed }, found)
    var next = Object.assign({}, info)
    next[id] = found
    info = next
    if (found.done && results[id] !== "done") {
      mark(id, "done")
      if (id === currentId && id === "zapfast") reopen()
    }
  }

  function save() {
    Quickshell.execDetached(["eshos-onboarding", "state",
      JSON.stringify({ index: index, results: results, finished: finished })])
  }

  function goTo(i) {
    if (i === index) return
    cancel()
    passwordError = ""
    index = i
    save()
    checkCurrent()
  }
  function forward() {
    if (currentId !== "welcome" && !isDone(currentId) && results[currentId] === undefined) mark(currentId, "skipped")
    goTo(Logic.neighbour(index, 1, info, results))
  }
  function skip() {
    if (!isDone(currentId)) mark(currentId, "skipped")
    goTo(Logic.neighbour(index, 1, info, results))
  }
  function back() { goTo(Logic.neighbour(index, -1, info, results)) }

  function openAt(id) {
    started = true
    if (finished) { finished = false; if (!id) index = 0 }
    var i = id ? Logic.indexOf(id) : -1
    if (i >= 0) goTo(i)
    host.view = "onboarding"
    checkAll()
  }
  function finish() {
    cancel()
    finished = true
    password = ""
    if (host.view === "onboarding") host.view = "rest"
    save()
  }
  function collapse() { if (host.view === "onboarding") host.view = "rest" }
  function closeFaceUnlock() {
    if (host.view === "face-unlock") host.view = "rest"
  }
  function reopen() { if (!finished && started && host.view === "rest") host.view = "onboarding" }

  // ---------- startup and checks ----------

  Process {
    id: loader
    command: ["eshos-onboarding", "state"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var state = {}
        try { state = JSON.parse(text) } catch (e) {}
        onboarding.finished = !!state.finished
        onboarding.index = Math.max(0, Math.min(Logic.STEPS.length - 1, state.index || 0))
        onboarding.results = state.results || {}
        if (!onboarding.finished) firstShow.start()
      }
    }
  }
  // Once the desktop has appeared.
  Timer { id: firstShow; interval: 2500; onTriggered: if (!onboarding.started) onboarding.openAt("") }

  function checkAll() { if (!allChecks.running) allChecks.running = true }
  Process {
    id: allChecks
    command: ["eshos-onboarding", "checks"]
    stdout: StdioCollector {
      onStreamFinished: {
        var found
        try { found = JSON.parse(text) } catch (e) { return }
        for (var id in found) onboarding.note(id, found[id])
      }
    }
  }
  function checkCurrent() {
    if (oneCheck.running || ["welcome", "shortcuts", "done"].indexOf(currentId) !== -1) return
    oneCheck.command = ["eshos-onboarding", "check", currentId]
    oneCheck.running = true
  }
  Process {
    id: oneCheck
    stdout: StdioCollector {
      onStreamFinished: {
        var found
        try { found = JSON.parse(text) } catch (e) { return }
        onboarding.note(found.step, found)
      }
    }
  }
  // A cable plugged in, a sign-in finished in the browser, a phone linked.
  Timer {
    interval: 3000
    repeat: true
    running: onboarding.started && !onboarding.finished && ["internet", "tailscale", "claude", "codex", "github", "zapfast"]
      .indexOf(onboarding.currentId) !== -1 && !onboarding.isDone(onboarding.currentId)
    onTriggered: onboarding.checkCurrent()
  }

  // ---------- the password, kept in memory until setup ends ----------

  property string password: ""
  property string passwordError: ""
  property var afterPassword: null
  property string typedPassword: ""
  readonly property bool verifying: verifier.running
  // Runs `then` once a password is known, asking Linux whether it is right.
  function withPassword(typed, then) {
    if (password) { then(); return }
    if (!typed || verifier.running) return
    passwordError = ""
    typedPassword = typed
    afterPassword = then
    verifier.running = true
  }
  Process {
    id: verifier
    command: ["eshos-onboarding", "password"]
    stdinEnabled: true
    onStarted: write(onboarding.typedPassword + "\n")
    onExited: function(code) {
      var then = onboarding.afterPassword
      onboarding.afterPassword = null
      if (code === 0) {
        onboarding.password = onboarding.typedPassword
        if (then) then()
      } else onboarding.passwordError = "That is not your password."
      onboarding.typedPassword = ""
    }
  }

  // ---------- the running task ----------

  property string taskStep: ""
  property string taskState: ""     // "" | "running" | "done" | "error"
  property string taskMessage: ""
  property string taskUrl: ""
  property string taskCode: ""
  property string taskQr: ""
  property bool taskPaste: false
  property var face: null           // the scan's latest progress
  property var pending: null
  property string taskInput: ""

  function runTask(stepId, args, input) {
    pending = { step: stepId, args: args, input: input }
    if (task.running) task.running = false
    else startPending()
  }
  function startPending() {
    var next = pending
    if (!next) return
    pending = null
    taskStep = next.step
    taskState = "running"
    taskMessage = ""
    taskUrl = ""
    taskCode = ""
    taskQr = ""
    taskPaste = false
    face = null
    taskInput = next.input || ""
    task.command = ["eshos-onboarding"].concat(next.args)
    task.running = true
  }
  function answer(text) { if (task.running) task.write(text + "\n") }
  function cancel() {
    pending = null
    if (task.running) { taskState = ""; task.running = false }
    taskStep = ""
    taskState = ""
    face = null
  }

  function take(line) {
    var event
    try { event = JSON.parse(line) } catch (e) { return }
    if (event.event === "progress") face = event
    else if (event.event === "url") {
      taskUrl = event.url
      taskQr = event.qr || ""
      // These open the browser by themselves: get out of its way.
      if (taskStep === "claude" || taskStep === "codex") collapse()
    } else if (event.event === "code") taskCode = event.code
    else if (event.event === "paste") taskPaste = true
    else if (event.event === "opened") collapse()
    else if (event.event === "done") {
      taskState = "done"
      if (taskStep === "face-unlock") return
      mark(taskStep, "done")
      reopen()
      checkCurrent()
    } else if (event.event === "error") {
      taskState = "error"
      taskMessage = event.message || "That did not work."
      reopen()
    }
  }

  Process {
    id: task
    stdinEnabled: true
    onStarted: if (onboarding.taskInput) { write(onboarding.taskInput + "\n"); onboarding.taskInput = "" }
    stdout: SplitParser { onRead: function(line) { onboarding.take(line) } }
    onExited: function(code) {
      if (onboarding.pending) { Qt.callLater(onboarding.startPending); return }
      // ZapFast is only opened here; the checks see it being linked.
      if (onboarding.taskState === "running" && onboarding.taskStep !== "zapfast") {
        onboarding.taskState = "error"
        onboarding.taskMessage = "It stopped before finishing."
      }
    }
  }

  // ---------- chosen apps, which install while the next steps go on ----------

  property string appsState: ""     // "" | "running" | "done" | "error"
  property string appsMessage: ""
  property var appsChosen: []       // the ids being installed
  property var appsStatus: ({})     // id -> "installing" | "done" | "failed"
  property var appsFailed: []
  readonly property int appsFinished: appsChosen.filter(function(id) {
    return appsStatus[id] === "done" || appsStatus[id] === "failed"
  }).length

  function installApps(ids) {
    if (appsInstaller.running) return
    appsChosen = ids
    appsStatus = {}
    appsFailed = []
    appsState = "running"
    appsMessage = ""
    note("apps", Object.assign({}, info.apps, { selected: ids, done: false, failed: [] }))
    appsInstaller.command = ["eshos-onboarding", "apps"].concat(ids)
    appsInstaller.running = true
  }
  Process {
    id: appsInstaller
    stdinEnabled: true
    onStarted: write(onboarding.password + "\n")
    stdout: SplitParser {
      onRead: function(line) {
        var event
        try { event = JSON.parse(line) } catch (e) { return }
        if (event.event === "app") {
          var next = Object.assign({}, onboarding.appsStatus)
          next[event.id] = event.state
          onboarding.appsStatus = next
        } else if (event.event === "done") {
          onboarding.appsState = "done"
          onboarding.mark("apps", "done")
          onboarding.checkAll()
        } else if (event.event === "error") {
          onboarding.appsState = "error"
          onboarding.appsFailed = event.failed || []
          onboarding.appsMessage = event.message
          onboarding.checkAll()
        }
      }
    }
    onExited: function() {
      if (onboarding.appsState === "running") { onboarding.appsState = "error"; onboarding.appsMessage = "The installation stopped before finishing." }
    }
  }

  // ---------- the update, which carries on while the next steps go on ----------

  property string updateState: ""   // "" | "running" | "done" | "error"
  property string updateMessage: ""
  property var updateLines: []
  readonly property var updateNow: TerminalLogic.progressOf(updateLines)

  function update() {
    if (updater.running) return
    updateState = "running"
    updateMessage = ""
    updateLines = []
    updater.running = true
  }
  Process {
    id: updater
    command: ["eshos-onboarding", "update"]
    stdinEnabled: true
    onStarted: write(onboarding.password + "\n")
    stdout: SplitParser {
      onRead: function(line) {
        var event
        try { event = JSON.parse(line) } catch (e) { return }
        if (event.event === "line") onboarding.updateLines = onboarding.updateLines.concat(TerminalLogic.cleanLog(event.text)).slice(-120)
        else if (event.event === "done") {
          onboarding.updateState = "done"
          onboarding.mark("update", "done")
          onboarding.note("update", { done: true, reboot: !!event.reboot })
        } else if (event.event === "error") {
          onboarding.updateState = "error"
          onboarding.updateMessage = event.message
        }
      }
    }
    onExited: function() {
      if (onboarding.updateState === "running") { onboarding.updateState = "error"; onboarding.updateMessage = "The update stopped before finishing." }
    }
  }

  // ---------- shortcuts, noticed by what they do ----------

  // id -> true once pressed
  property var pressed: ({})
  function hit(id) {
    var next = Object.assign({}, pressed)
    next[id] = true
    pressed = next
    if (next.menu && next.apps && next.terminal && next.screenshot) mark("shortcuts", "done")
  }
  readonly property bool trying: started && !finished && currentId === "shortcuts"
  Connections {
    target: Hyprland
    enabled: onboarding.trying
    function onRawEvent(event) {
      var name = String(event.name || ""), data = String(event.data || "")
      if (name === "openwindow" && /ghostty/i.test(data)) { onboarding.hit("terminal"); onboarding.collapse(); comeBack.restart() }
      else if (name === "openlayer" && data === "vicinae") { onboarding.hit("apps"); onboarding.collapse() }
      else if (name === "openlayer" && data === "omasnap") { onboarding.hit("screenshot"); onboarding.collapse() }
      else if (name === "closelayer" && (data === "vicinae" || data === "omasnap")) comeBack.restart()
    }
  }
  Timer { id: comeBack; interval: 2200; onTriggered: onboarding.reopen() }

  // A password prompt takes the island over for a moment, and the menu does
  // when its shortcut is tried: come back when it lets go.
  property string lastView: "rest"
  property bool interrupted: false
  Connections {
    target: onboarding.host
    function onViewChanged() {
      var view = onboarding.host.view
      if (onboarding.lastView === "face-unlock" && view !== "face-unlock" && onboarding.taskStep === "face-unlock")
        onboarding.cancel()
      if (onboarding.trying && view === "menu") { onboarding.hit("menu"); onboarding.interrupted = true }
      else if (onboarding.lastView === "onboarding" && view === "polkit") onboarding.interrupted = true
      else if (view === "rest" && onboarding.interrupted) { onboarding.interrupted = false; comeBack.interval = 600; comeBack.restart() }
      onboarding.lastView = view
    }
  }

  IpcHandler {
    target: "eshos.onboarding"
    function open(step: string): string { onboarding.openAt(step); return "ok" }
    function openFaceUnlock(): string { onboarding.host.view = "face-unlock"; return "ok" }
    function finish(): void { onboarding.finish() }
    function status(): string {
      return JSON.stringify({ step: onboarding.currentId, finished: onboarding.finished, started: onboarding.started,
        view: onboarding.host.view, results: onboarding.results })
    }
  }

  Component {
    id: onboardingView
    OnboardingView {
      host: onboarding.host
      setup: onboarding
      active: onboarding.host.view === "onboarding"
    }
  }
  Component {
    id: faceUnlockView
    OnboardingView {
      host: onboarding.host
      setup: onboarding
      standaloneFace: true
      active: onboarding.host.view === "face-unlock"
    }
  }
}
