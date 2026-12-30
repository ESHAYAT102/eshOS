#!/usr/bin/bash
# eshOS 7.9
# - Onboarding introduces Pilot, demonstrates both Caps Lock light patterns and finishes with the menu and screenshot shortcuts. The light stays on while Pilot works and pulses for approval. Sign out and back in to activate the changes.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() {
  case "$2" in
    */steps/LightStep.qml|*/steps/PilotStep.qml)
      if [[ -e "$2" || -L "$2" ]]; then
        echo "Keeping existing $2"
        return 0
      fi ;;
  esac
  install -Dm"$1" /dev/stdin "$2"
}

# source: desktop/bin/eshos-agent-light
put 755 /usr/share/eshos/bin/eshos-agent-light <<'ESHOS_FILE'
#!/usr/bin/python3

# eshos:summary=Show on the Caps Lock light whether an AI agent is working or waiting for you
# eshos:args=run | report <host> | receive <name> | set <working|waiting|off> [name] | status
# eshos:hidden=true

"""Light on: an agent is working. Blinking: one is waiting for your answer.
Otherwise the light is left to Caps Lock.

  run              drive the light (the computer with the keyboard)
  report <host>    send this computer's agents to <host> over SSH
  receive <name>   the other end of `report`
  set ...          for agents that are not followed by themselves
  status           what the agents are doing now

Claude Code, Codex and OpenCode are followed by live.py from the island's
Agents addon.
"""
import glob
import json
import os
import socket
import subprocess
import sys
import threading
import time

sys.dont_write_bytecode = True

BLINK = 0.5   # seconds on, then off, while an agent waits
TICK = 0.1
STALE = 10    # seconds after which a silent computer no longer counts
RUNTIME = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/run/user/%d" % os.getuid(), "eshos-agent-light")
HERE = os.path.dirname(os.path.realpath(__file__))


def strongest(states):
    states = set(states)
    return "waiting" if "waiting" in states else "working" if "working" in states else "off"


def scanner():
    """Claude Code, Codex and OpenCode, read the way the island reads them."""
    for folder in (HERE, os.path.join(os.environ.get("ESHOS_PATH", "/usr/share/eshos"),
                                      "shell/addons/guilhermerisu.island/addons/agents")):
        if os.path.isfile(os.path.join(folder, "live.py")):
            sys.path.insert(0, folder)
            break
    import live
    return live, live.Scanner()


def summary(sessions):
    return strongest("waiting" if s["state"] == "asking" else "working" for s in sessions if s["state"] != "done")


def pilot_states(timeout=None):
    """Follow the same local state stream as the island. Ignore voice levels."""
    with socket.socket(socket.AF_UNIX) as link:
        link.settimeout(timeout)
        link.connect(os.path.join(os.path.dirname(RUNTIME), "eshos-pilot.sock"))
        link.sendall(b'{"op":"watch"}\n')
        with link.makefile("rb") as stream:
            for line in stream:
                event = json.loads(line)
                if event.get("type") != "state":
                    continue
                phase = event.get("phase")
                yield ("working" if phase in ("thinking", "acting") else
                       "waiting" if phase == "confirm" else "off")


def files():
    """What was set by hand or sent by another computer."""
    found = []
    now = time.time()
    for path in glob.glob(os.path.join(RUNTIME, "*")):
        name = os.path.basename(path)
        if "." in name:
            continue
        try:
            # Another computer repeats itself; a hand-set state stays for a day at most.
            limit = STALE if name.startswith("from-") else 24 * 3600
            if now - os.path.getmtime(path) < limit:
                with open(path) as handle:
                    text = handle.read().strip()
                found.append(json.loads(text)["state"] if name.startswith("from-") else text)
        except (OSError, ValueError, KeyError, TypeError):
            pass
    return found


def save(name, state):
    os.makedirs(RUNTIME, mode=0o700, exist_ok=True)
    path = os.path.join(RUNTIME, os.path.basename(name).replace(".", "-"))
    with open(path + ".tmp", "w") as handle:
        handle.write(state)
    os.replace(path + ".tmp", path)


def caps_lock_is_on():
    env = dict(os.environ)
    if "HYPRLAND_INSTANCE_SIGNATURE" not in env:
        found = sorted(glob.glob(os.path.join(os.path.dirname(RUNTIME), "hypr", "*")), key=os.path.getmtime)
        if found:
            env["HYPRLAND_INSTANCE_SIGNATURE"] = os.path.basename(found[-1])
    try:
        out = subprocess.run(["hyprctl", "devices", "-j"], env=env, capture_output=True, text=True, timeout=3).stdout
        return any(k.get("capsLock") for k in json.loads(out)["keyboards"])
    except (OSError, ValueError, KeyError, subprocess.TimeoutExpired):
        return False


def run():
    from gi.repository import Gio, GLib

    lights = [os.path.basename(p) for p in glob.glob("/sys/class/leds/*::capslock")]
    if not lights:
        sys.exit("eshos-agent-light: this computer has no Caps Lock light")
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)

    handles = {}
    os.makedirs(RUNTIME, mode=0o700, exist_ok=True)
    override = os.path.join(RUNTIME, "caps.override")
    last_write = 0
    requested = None

    def publish(value):
        nonlocal requested, last_write
        now = time.monotonic()
        if value == requested and now - last_write < 1:
            return
        if value is None:
            try:
                os.unlink(override)
            except FileNotFoundError:
                pass
        else:
            save_override = override + ".tmp"
            with open(save_override, "w") as handle:
                handle.write("1" if value else "0")
            os.replace(save_override, override)
        requested, last_write = value, now

    def show(on):
        for light in lights:
            try:
                # Keep the descriptor open. Only read the LED, never key events.
                if light not in handles:
                    handles[light] = open("/sys/class/leds/%s/brightness" % light, "rb", buffering=0)
                if (os.pread(handles[light].fileno(), 16, 0).strip() != b"0") == on:
                    continue
                # logind lets the signed-in person set a light without root.
                bus.call_sync("org.freedesktop.login1", "/org/freedesktop/login1/session/auto",
                              "org.freedesktop.login1.Session", "SetBrightness",
                              GLib.Variant("(ssu)", ("leds", light, int(on))), None,
                              Gio.DBusCallFlags.NONE, 2000, None)
            except (OSError, GLib.Error) as error:
                if light in handles:
                    handles.pop(light).close()
                print("eshos-agent-light:", error, file=sys.stderr, flush=True)
                time.sleep(5)

    now_state = ["off"]

    def follow():
        _, look = scanner()
        while True:
            try:
                now_state[0] = strongest([summary(look.look())] + files())
            except Exception as error:  # a broken transcript must not stop the light
                print("eshos-agent-light:", error, file=sys.stderr, flush=True)
            time.sleep(1)

    pilot = "off"

    def follow_pilot():
        nonlocal pilot
        while True:
            try:
                for state in pilot_states():
                    pilot = state
            except (OSError, ValueError, AttributeError):
                pass
            pilot = "off"
            time.sleep(2)

    threading.Thread(target=follow_pilot, daemon=True).start()
    threading.Thread(target=follow, daemon=True).start()
    shown = "off"
    publish(None)
    try:
        while True:
            state = strongest([now_state[0], pilot])
            demo = os.path.join(RUNTIME, "tutorial.state")
            try:
                if time.time() - os.stat(demo).st_mtime < 2.5:
                    with open(demo) as handle:
                        mode = handle.read()
                    if mode in ("working", "waiting"):
                        state = mode
            except OSError:
                pass
            if state != "off":
                on = state == "working" or int(time.time() / BLINK) % 2 == 0
                publish(on)
                show(on)
            elif shown != "off":
                publish(None)
                show(caps_lock_is_on())
            shown = state
            time.sleep(TICK)
    finally:
        if shown != "off":
            publish(None)
            show(caps_lock_is_on())


def report(host):
    name = os.uname().nodename.split(".")[0]
    live, look = scanner()
    link = subprocess.Popen(
        ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
         host, "PATH=\"$HOME/.local/bin:$PATH\" eshos-agent-light receive " + "".join(c for c in name if c.isalnum() or c == "-")],
        stdin=subprocess.PIPE, text=True)
    sent, at = None, 0
    while link.poll() is None:
        sessions = look.look()
        state = json.dumps({"state": summary(sessions),
                            "sessions": [live.public(s) for s in sessions[:live.MAX_SESSIONS]]}, separators=(",", ":"))
        if state != sent or time.monotonic() - at > STALE / 3:
            try:
                link.stdin.write(state + "\n")
                link.stdin.flush()
            except BrokenPipeError:
                break
            sent, at = state, time.monotonic()
        time.sleep(1)
    sys.exit(1)


def receive(name):
    try:
        for line in sys.stdin:
            save("from-" + name, line.strip())
    finally:
        save("from-" + name, '{"state":"off","sessions":[]}')


def main(args):
    if len(args) == 2 and args[0] == "demo" and args[1] in ("working", "waiting", "off"):
        os.makedirs(RUNTIME, mode=0o700, exist_ok=True)
        path = os.path.join(RUNTIME, "tutorial.state")
        if args[1] == "off":
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass
        else:
            with open(path + ".tmp", "w") as handle:
                handle.write(args[1])
            os.replace(path + ".tmp", path)
        return
    if args == ["run"]:
        import signal
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        run()
    elif len(args) == 2 and args[0] == "report":
        report(args[1])
    elif len(args) == 2 and args[0] == "receive":
        receive(args[1])
    elif len(args) in (2, 3) and args[0] == "set" and args[1] in ("working", "waiting", "off"):
        save("set-" + (args[2] if len(args) == 3 else "agent"), args[1])
    elif args == ["status"]:
        try:
            pilot = next(pilot_states(timeout=0.5), "off")
        except (OSError, ValueError, AttributeError):
            pilot = "off"
        here = strongest([summary(scanner()[1].look()), pilot])
        print("pilot:", pilot)
        print("here:", here)
        print("light:", strongest([here] + files()))
    else:
        sys.exit("Usage: eshos-agent-light run | report <host> | receive <name> | set <working|waiting|off> [name] | status")


if __name__ == "__main__":
    main(sys.argv[1:])
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingAddon.qml <<'ESHOS_FILE'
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
    if (step.tutorial) mark(currentId, "done")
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
    if (step.tutorial) return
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
    if (next.menu && next.screenshot) mark("shortcuts", "done")
  }
  readonly property bool trying: started && !finished && currentId === "shortcuts"
  Connections {
    target: Hyprland
    enabled: onboarding.trying
    function onRawEvent(event) {
      var name = String(event.name || ""), data = String(event.data || "")
      if (name === "openlayer" && data === "omasnap") { onboarding.hit("screenshot"); onboarding.collapse() }
      else if (name === "closelayer" && data === "omasnap") comeBack.restart()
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
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingLogic.js
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingLogic.js <<'ESHOS_FILE'
.pragma library

// The setup steps and the order they are walked in, kept apart from the screens
// so tests can run them.

var STEPS = [
  { id: "welcome", title: "Welcome to eshOS", line: "Let's set things up. Skip anything you like.", glyph: "" },
  { id: "face", title: "Face unlock", line: "Unlock the screen and approve sudo with your face.", glyph: "󰱻" },
  { id: "internet", title: "Connect to the internet", line: "Pick a Wi-Fi network, or plug in a cable.", glyph: "󰖩" },
  { id: "apps", title: "Choose your apps", line: "Recommended apps are already selected.", glyph: "󰀻" },
  { id: "update", title: "Update", line: "Bring the system and your apps up to date.", glyph: "󰚰" },
  { id: "tailscale", title: "Tailscale", line: "Reach your machines from anywhere.", glyph: "󰖂" },
  { id: "claude", title: "Claude Code", line: "Sign in to your Anthropic account.", glyph: "󰚩" },
  { id: "codex", title: "Codex", line: "Sign in with your ChatGPT account.", glyph: "" },
  { id: "github", title: "GitHub", line: "Sign in the GitHub command line and git.", glyph: "" },
  { id: "gitlab", title: "GitLab", line: "Your own server and an access token.", glyph: "" },
  { id: "zapfast", title: "ZapFast", line: "Link WhatsApp from your phone.", glyph: "󰖣" },
  { id: "pilot", tutorial: true, title: "Meet Pilot", line: "Pilot can click, type, and navigate apps for you. Say or type a request like:", glyph: "󰍬" },
  { id: "light-working", tutorial: true, title: "Your agent is working", line: "The Caps Lock light stays on while Pilot or another AI agent is working.\nYou can keep typing as usual.", glyph: "" },
  { id: "light-waiting", tutorial: true, title: "Your agent needs you", line: "The light pulses when Pilot needs your approval or another agent has a question.\nIt turns steady again when work resumes.", glyph: "" },
  { id: "shortcuts", title: "Shortcuts", line: "Press each one to try it.", glyph: "󰌌" },
  { id: "done", title: "You're all set", line: "", glyph: "󰄬" }
]

// Steps that need a network.
var ONLINE = ["apps", "update", "tailscale", "claude", "codex", "github", "gitlab", "zapfast"]

function indexOf(id) {
  for (var i = 0; i < STEPS.length; i++) if (STEPS[i].id === id) return i
  return -1
}

// The app each sign-in needs, by the app list's name for it.
var APP_FOR_STEP = { claude: "claude-code", codex: "codex" }

// Why a step cannot be done now, or "".
function skipReason(id, info, results) {
  if (id === "face" && info.face && info.face.camera === false && !info.face.done) return "No camera"
  if (ONLINE.indexOf(id) !== -1 && results.internet === "skipped" && !(info.internet && info.internet.done))
    return "Needs the internet"
  var app = APP_FOR_STEP[id]
  // A sign-in for an app that is neither here nor on its way.
  if (app && info[id] && info[id].installed === false
      && ((info.apps && info.apps.selected) || []).indexOf(app) === -1)
    return "Not installed"
  return ""
}

// The step after (direction 1) or before (-1) `from`, passing over those that
// cannot be done.
function neighbour(from, direction, info, results) {
  var i = from + direction
  while (i > 0 && i < STEPS.length - 1 && skipReason(STEPS[i].id, info, results) !== "") i += direction
  return Math.max(0, Math.min(STEPS.length - 1, i))
}

// What is left to do, for the last screen.
function unfinished(info, results) {
  return STEPS.slice(1, -1).filter(function(step) {
    return !step.tutorial && results[step.id] !== "done" && !(info[step.id] && info[step.id].done)
  }).map(function(step) {
    var failed = step.id === "apps" && info.apps && info.apps.failed && info.apps.failed.length
    return { id: step.id, title: step.title, reason: skipReason(step.id, info, results) || (failed ? "Some failed" : "Skipped") }
  })
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Window
import Quickshell
import "../../components"
import "../terminal"
import "OnboardingLogic.js" as Logic
import "steps"

// The setup card: progress dots, the step's icon, title and one line, the
// step's own controls, and Back, Skip and the main button.
//
// A step's controls (steps/*.qml) say what the main button reads (`primary`),
// whether it can be pressed (`ready`), what it does (`activate()`), and take
// the keyboard when they have a field for it (`takeFocus()`).
Item {
  id: view
  required property var host
  required property var setup
  property bool active: false
  property bool standaloneFace: false
  readonly property var theme: host.theme
  // Every screen has a copy of this view; only the shown one takes the keys.
  readonly property bool onScreen: active && Screen.name === host.outputName
  readonly property var step: standaloneFace ? Logic.STEPS[Logic.indexOf("face")] : setup.step
  readonly property var body: loader.item
  readonly property bool first: !standaloneFace && step.id === "welcome"
  readonly property bool last: !standaloneFace && step.id === "done"
  readonly property bool settled: standaloneFace ? !!body && body.done : !last && !first && setup.isDone(step.id)

  implicitHeight: column.implicitHeight

  function takeFocus() {
    if (!onScreen) return
    if (!body || !body.takeFocus()) keys.forceActiveFocus()
  }
  function primaryPressed() { if (body && body.ready) body.activate() }
  function close() {
    if (standaloneFace) setup.closeFaceUnlock()
    else setup.collapse()
  }
  onOnScreenChanged: focusLater.restart()
  Component.onCompleted: focusLater.restart()
  Connections {
    target: view.setup
    function onIndexChanged() { focusLater.restart() }
    function onTaskStateChanged() { focusLater.restart() }
    function onTaskPasteChanged() { focusLater.restart() }
    function onPasswordChanged() { focusLater.restart() }
  }
  // The island takes the keyboard a moment after the view opens.
  Timer { id: focusLater; interval: 150; onTriggered: view.takeFocus() }

  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { view.primaryPressed(); event.accepted = true }
      else if (event.key === Qt.Key_Escape) { view.close(); event.accepted = true }
      else if (view.body && view.body.key) event.accepted = view.body.key(event)
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: 18

    Item {
      width: parent.width
      height: 20
      Row {
        anchors.centerIn: parent
        visible: !view.standaloneFace
        spacing: 6
        Repeater {
          model: Logic.STEPS.length
          delegate: Rectangle {
            required property int index
            readonly property bool current: index === view.setup.index
            width: current ? 18 : 6
            height: 6
            radius: 3
            color: current ? view.theme.accent
              : view.setup.isDone(Logic.STEPS[index].id) ? view.theme.accentFill("ring") : view.theme.fill("stronger")
            Behavior on width { MotionAnimation { theme: view.theme; pace: "standard" } }
          }
        }
      }
      Rectangle {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 24; height: 24; radius: 12
        color: closeMouse.containsMouse ? view.theme.fill("stronger") : view.theme.fill("raised")
        Text { anchors.centerIn: parent; text: "×"; color: view.theme.text; font.pixelSize: 15; font.weight: Font.Bold }
        MouseArea {
          id: closeMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: view.close()
        }
      }
    }

    Rectangle {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: !view.first && !(view.body && view.body.ownsPicture === true)
      width: 64; height: 64; radius: 32
      readonly property color good: view.theme.system.green
      color: view.settled ? Qt.rgba(good.r, good.g, good.b, 0.18) : view.theme.accentFill("soft")
      Text {
        anchors.centerIn: parent
        text: view.settled ? "󰄬" : view.step.glyph
        color: view.settled ? view.theme.system.green : view.theme.accent
        font.family: view.theme.fontFamily
        font.pixelSize: view.theme.px(28)
      }
    }
    // The ESH wordmark the boot splash draws, in the accent colour.
    Loader {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: view.first
      active: view.first
      width: 196
      height: 98
      source: "file://" + (Quickshell.env("ESHOS_PATH") || "/usr/share/eshos") + "/default/splash/ui/Logo.qml"
      onLoaded: item.color = Qt.binding(function() { return view.theme.accent })
    }

    Column {
      width: parent.width
      spacing: 6
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: view.step.title
        color: view.theme.text
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.title1
        font.weight: Font.DemiBold
      }
      Text {
        width: parent.width
        visible: text !== ""
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: view.step.line
        color: view.theme.muted
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body
      }
    }

    Loader {
      id: loader
      width: parent.width
      source: {
        var id = view.step.id
        var file = id === "welcome" ? "WelcomeStep" : id === "face" ? "FaceStep" : id === "internet" ? "WifiStep"
          : id === "apps" ? "AppsStep" : id === "update" ? "UpdateStep" : id === "tailscale" ? "TailscaleStep" : id === "shortcuts" ? "ShortcutsStep"
          : id === "pilot" ? "PilotStep"
          : view.step.tutorial ? "LightStep" : id === "done" ? "DoneStep" : "SigninStep"
        return Qt.resolvedUrl("steps/" + file + ".qml")
      }
      onLoaded: {
        item.view_ = view
        focusLater.restart()
      }
    }

    Item {
      width: parent.width
      height: 32
      PanelButton {
        anchors.left: parent.left
        theme: view.theme
        visible: !view.standaloneFace && !view.first
        label: "Back"
        onClicked: view.setup.back()
      }
      Row {
        anchors.right: parent.right
        spacing: 8
        PanelButton {
          theme: view.theme
          visible: !view.standaloneFace && !view.first && !view.last && !view.settled
          label: "Skip"
          onClicked: view.setup.skip()
        }
        PanelButton {
          theme: view.theme
          primary: true
          enabled: !!view.body && view.body.ready
          label: view.body ? view.body.primary : "Continue"
          onClicked: view.primaryPressed()
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/steps/LightStep.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/steps/LightStep.qml <<'ESHOS_FILE'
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
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/steps/PilotStep.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/steps/PilotStep.qml <<'ESHOS_FILE'
import QtQuick

Step {
  id: step
  Text {
    anchors.horizontalCenter: parent.horizontalCenter
    text: "“Open my Downloads folder and sort by size.”"
    color: step.theme ? step.theme.accent : "white"
    font.family: step.theme ? step.theme.textFontFamily : ""
    font.pixelSize: step.theme ? step.theme.size.title3 : 15
    font.weight: Font.Medium
  }
  Column {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 4
    Repeater {
      model: [
        { label: "Open Pilot", keys: ["Super", "."] },
        { label: "Stop Pilot", keys: ["Super", "Shift", "."] }
      ]
      delegate: Rectangle {
        id: row
        required property var modelData
        width: 420; height: 40; radius: 12
        color: step.theme ? step.theme.fill("quiet") : "transparent"
        Row {
          anchors.left: parent.left
          anchors.leftMargin: 12
          anchors.verticalCenter: parent.verticalCenter
          spacing: 6
          Repeater {
            model: row.modelData.keys
            delegate: Rectangle {
              required property string modelData
              width: Math.max(26, key.implicitWidth + 16); height: 24; radius: 6
              color: step.theme ? step.theme.fill("stronger") : "transparent"
              Text {
                id: key
                anchors.centerIn: parent
                text: parent.modelData
                color: step.theme ? step.theme.text : "white"
                font.family: step.theme ? step.theme.textFontFamily : ""
                font.weight: Font.DemiBold
              }
            }
          }
        }
        Text {
          anchors.right: parent.right
          anchors.rightMargin: 12
          anchors.verticalCenter: parent.verticalCenter
          text: row.modelData.label
          color: step.theme ? step.theme.muted : "white"
          font.family: step.theme ? step.theme.textFontFamily : ""
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/steps/ShortcutsStep.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/steps/ShortcutsStep.qml <<'ESHOS_FILE'
import QtQuick

// The keys worth knowing, each ticked when it is pressed.
Step {
  id: step
  readonly property var shortcuts: [
    { id: "menu", keys: ["Super", "Space"], label: "The menu, on the notch" },
    { id: "screenshot", keys: ["Super", "Print"], label: "A screenshot (Esc to close)" }
  ]
  readonly property bool done: !!setup && setup.isDone("shortcuts")
  ready: done

  Column {
    anchors.horizontalCenter: parent.horizontalCenter
    width: 420
    spacing: 4
    Repeater {
      model: step.shortcuts
      delegate: Rectangle {
        id: row
        required property var modelData
        readonly property bool pressed: !!step.setup && (step.done || !!step.setup.pressed[modelData.id])
        width: parent.width
        height: 40
        radius: 12
        color: step.theme ? step.theme.fill("quiet") : "transparent"
        Row {
          anchors.left: parent.left
          anchors.leftMargin: 12
          anchors.verticalCenter: parent.verticalCenter
          spacing: 6
          Repeater {
            model: row.modelData.keys
            delegate: Rectangle {
              required property string modelData
              width: cap.implicitWidth + 16
              height: 24
              radius: 7
              color: step.theme ? step.theme.fill("strong") : "transparent"
              Text {
                id: cap
                anchors.centerIn: parent
                text: parent.modelData
                color: step.theme ? step.theme.text : "white"
                font.family: step.theme ? step.theme.textFontFamily : "sans"
                font.pixelSize: step.theme ? step.theme.size.callout : 12
                font.weight: Font.DemiBold
              }
            }
          }
        }
        Text {
          anchors.right: tick.left
          anchors.rightMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          text: row.modelData.label
          color: step.theme ? step.theme.muted : "gray"
          font.family: step.theme ? step.theme.textFontFamily : "sans"
          font.pixelSize: step.theme ? step.theme.size.callout : 12
        }
        Text {
          id: tick
          anchors.right: parent.right
          anchors.rightMargin: 14
          anchors.verticalCenter: parent.verticalCenter
          text: row.pressed ? "󰗠" : "󰔰"
          color: !step.theme ? "gray" : row.pressed ? step.theme.system.green : step.theme.fill("stronger")
          font.family: step.theme ? step.theme.fontFamily : "monospace"
          font.pixelSize: step.theme ? step.theme.size.title3 : 15
        }
      }
    }
  }
}
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-agent-light /usr/bin/eshos-agent-light
