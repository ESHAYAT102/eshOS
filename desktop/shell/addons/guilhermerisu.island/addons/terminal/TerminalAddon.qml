import QtQuick
import Quickshell
import Quickshell.Io
import QMLTermWidget
import ".."
import "TerminalLogic.js" as Logic

// Menu commands (package search, installs, updates, setup questions) on the
// island, as the island's own screens instead of a floating terminal window.
//
// `eshos-notch <command>` writes the command to a folder and hands
// it over through IPC. It runs in a terminal nobody has to see: the wrappers in
// notch-bin turn its fzf lists and gum questions into requests this addon draws
// (a list with details, a confirm, a text field), and its output becomes a
// progress screen. The terminal itself can be shown for anything else.
// One command at a time; it keeps running while the island shows something
// else, with a pill to come back to it.
Addon {
  id: terminalAddon

  views: [{ name: "terminal", width: 820, padding: 16, component: terminalView }]
  pill: Component { TerminalPill { terminal: terminalAddon } }
  ongoing: open && host.view !== "terminal"
  pillWidth: 280
  // A running command must show even where the island hides itself.
  readonly property bool revealIsland: true
  function pillClicked() { host.view = "terminal" }

  readonly property bool open: running || finished
  property bool running: false
  property bool finished: false     // done, its result still on screen
  property int exitCode: 0
  property string title: "Terminal"
  property string dir: ""
  // The question waiting for an answer, as notch-bin wrote it, or null.
  property var request: null
  property var lines: []
  property string step: ""
  property real progress: -1
  property bool showTerminal: false
  property string logText: ""
  property double changedAt: 0
  // The hidden terminal the command runs in; the view on screen holds it.
  property Item widget: null

  function start(folder, name) {
    if (running) return "busy"
    reset()
    var created = widgetComponent.createObject(null, { script: folder + "/run.sh" })
    if (!created) return "unavailable"
    dir = folder
    title = name || "Terminal"
    widget = created
    running = true
    host.view = "terminal"
    return "ok"
  }

  function ask(folder) {
    if (!running || folder !== dir) return "busy"
    reader.command = ["cat", "--", dir + "/request.json"]
    reader.running = true
    return "ok"
  }

  Process {
    id: reader
    stdout: StdioCollector {
      onStreamFinished: {
        try { terminalAddon.request = JSON.parse(text) } catch (e) { console.warn("terminal addon: bad request: " + e); return }
        terminalAddon.showTerminal = false
        terminalAddon.host.view = "terminal"
      }
    }
  }

  // status: "ok" or "cancel".
  function reply(status, values) {
    if (!request) return
    request = null
    changedAt = Date.now()
    Quickshell.execDetached(["bash", "-c", "printf %s \"$1\" >\"$2.tmp\" && mv \"$2.tmp\" \"$2\"", "reply",
      JSON.stringify({ status: status, values: values || [] }), dir + "/reply.json"])
  }

  // Ctrl+C first, so pacman and friends can stop cleanly; if the program is
  // still there a moment later, it goes with its terminal.
  function stop() {
    if (!running) { close(); return }
    if (request) { reply("cancel"); return }
    if (stopTimer.running) { close(); return }
    widget.session.sendText("\u0003")
    stopTimer.restart()
  }
  Timer { id: stopTimer; interval: 1500; onTriggered: terminalAddon.close() }

  // The command ended: keep its result on screen if there is one to see.
  function ended() {
    if (!running || result.running) return
    stopTimer.stop()
    result.command = ["bash", "-c", "cat \"$1/done\" 2>/dev/null || cat \"$1/status\" 2>/dev/null; echo; tail -c 30000 \"$1/log\" 2>/dev/null", "result", dir]
    result.running = true
  }
  Process {
    id: result
    stdout: StdioCollector {
      onStreamFinished: {
        var cut = text.indexOf("\n")
        var code = parseInt(text.slice(0, cut), 10)
        terminalAddon.take(text.slice(cut + 1))
        terminalAddon.exitCode = isNaN(code) ? 1 : code
        terminalAddon.running = false
        // Cancelled, or only asked and did nothing: nothing to report.
        if (terminalAddon.exitCode === 130 || (terminalAddon.exitCode === 0 && !terminalAddon.lines.length)) {
          terminalAddon.close()
          return
        }
        terminalAddon.finished = true
        terminalAddon.request = null
      }
    }
  }

  function close() {
    if (host.view === "terminal") host.view = "rest"
    reset()
  }

  function reset() {
    stopTimer.stop()
    var done = widget, folder = dir
    widget = null
    running = false
    finished = false
    request = null
    lines = []
    logText = ""
    step = ""
    progress = -1
    exitCode = 0
    showTerminal = false
    dir = ""
    if (done) {
      done.visible = false
      done.parent = null
      done.destroy()
    }
    if (folder.indexOf("/eshos-notch/") !== -1) Quickshell.execDetached(["rm", "-rf", "--", folder])
  }

  function take(text) {
    if (text === logText) return
    logText = text
    changedAt = Date.now()
    var cleaned = Logic.cleanLog(text)
    lines = cleaned.slice(-200)
    var now = Logic.progressOf(cleaned)
    step = now.step
    progress = now.progress
  }

  Process {
    id: tail
    command: ["tail", "-c", "30000", terminalAddon.dir + "/log"]
    stdout: StdioCollector { onStreamFinished: if (terminalAddon.running) terminalAddon.take(text) }
  }
  Timer {
    interval: 300
    repeat: true
    running: terminalAddon.running && !terminalAddon.request
    onTriggered: {
      if (!tail.running) tail.running = true
      // Something is asking in the terminal itself: bring it out to answer.
      if (!terminalAddon.showTerminal && Date.now() - terminalAddon.changedAt > 2500
          && Logic.looksLikeQuestion(terminalAddon.lines)) terminalAddon.showTerminal = true
    }
  }

  // A password or face scan takes the island over for a moment: come back
  // when it lets go.
  property string lastView: "rest"
  property bool interrupted: false
  Connections {
    target: terminalAddon.host
    function onViewChanged() {
      var view = terminalAddon.host.view
      if (terminalAddon.running && terminalAddon.lastView === "terminal" && (view === "polkit" || view === "feedback"))
        terminalAddon.interrupted = true
      else if (view === "rest" && terminalAddon.interrupted)
        Qt.callLater(function() { if (terminalAddon.open && terminalAddon.host.view === "rest") terminalAddon.host.view = "terminal" })
      if (view === "rest" || view === "terminal") terminalAddon.interrupted = false
      terminalAddon.lastView = view
    }
  }

  IpcHandler {
    target: "eshos.terminal"
    function run(folder: string, title: string): string { return terminalAddon.start(folder, title) }
    function ask(folder: string): string { return terminalAddon.ask(folder) }
    function stop(): void { terminalAddon.stop() }
    function status(): string { return terminalAddon.running ? "running" : "idle" }
  }

  Component {
    id: widgetComponent
    QMLTermWidget {
      id: term
      property string script: ""
      property bool started: false

      font.family: "JetBrainsMono Nerd Font"
      font.pixelSize: terminalAddon.host.theme.px(13)
      colorScheme: "Island"
      // The island's own fill, which can follow the theme.
      function paint() { setBackgroundColor(terminalAddon.host.theme.background); setForegroundColor(terminalAddon.host.theme.text) }
      Component.onCompleted: paint()
      enableBold: true
      antialiasText: true
      blinkingCursor: true

      session: QMLTermSession {
        shellProgram: "/usr/bin/bash"
        shellProgramArgs: [term.script]
        initialWorkingDirectory: Quickshell.env("HOME")
        onFinished: Qt.callLater(terminalAddon.ended)
      }

      // Started once it has a place and a size, so the program sees the real
      // number of columns from its first line.
      function startWhenReady() {
        if (started || !parent || width < 100 || height < 100) return
        started = true
        session.startShellProgram()
      }
      onWidthChanged: Qt.callLater(startWhenReady)
      onHeightChanged: Qt.callLater(startWhenReady)
      onParentChanged: Qt.callLater(startWhenReady)

      Keys.onPressed: function(event) {
        if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)) {
          if (event.key === Qt.Key_C) { term.copyClipboard(); event.accepted = true }
          else if (event.key === Qt.Key_V) { term.pasteClipboard(); event.accepted = true }
        }
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        cursorShape: Qt.IBeamCursor
        onPressed: function(mouse) {
          term.forceActiveFocus()
          if (mouse.button === Qt.MiddleButton) term.pasteSelection()
          else term.simulateMousePress(mouse.x, mouse.y, mouse.button, mouse.buttons, mouse.modifiers)
        }
        onReleased: function(mouse) { term.simulateMouseRelease(mouse.x, mouse.y, mouse.button, mouse.buttons, mouse.modifiers) }
        onPositionChanged: function(mouse) { term.simulateMouseMove(mouse.x, mouse.y, mouse.button, mouse.buttons, mouse.modifiers) }
        onDoubleClicked: function(mouse) { term.simulateMouseDoubleClick(mouse.x, mouse.y, mouse.button, mouse.buttons, mouse.modifiers) }
        onWheel: function(wheel) { term.simulateWheel(wheel.x, wheel.y, wheel.buttons, wheel.modifiers, wheel.angleDelta) }
      }
    }
  }

  Component {
    id: terminalView
    TerminalView {
      host: terminalAddon.host
      terminal: terminalAddon
      active: terminalAddon.host.view === "terminal"
    }
  }
}
