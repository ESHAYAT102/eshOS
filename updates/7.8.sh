#!/usr/bin/bash
# eshOS 7.8
# - OpenCode joins Claude Code and Codex in the island. The Caps Lock light stays on during work and blinks for questions. Sign out and back in once to enable the indicator and prevent flicker while typing.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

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

    threading.Thread(target=follow, daemon=True).start()
    shown = "off"
    publish(None)
    try:
        while True:
            state = now_state[0]
            if state != "off":
                on = state == "working" or int(time.monotonic() / BLINK) % 2 == 0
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
        here = summary(scanner()[1].look())
        print("here:", here)
        print("light:", strongest([here] + files()))
    else:
        sys.exit("Usage: eshos-agent-light run | report <host> | receive <name> | set <working|waiting|off> [name] | status")


if __name__ == "__main__":
    main(sys.argv[1:])
ESHOS_FILE

# source: desktop/root/etc/systemd/user/wayland-wm@hyprland.desktop.service.d/80-agent-light.conf
put 644 '/etc/systemd/user/wayland-wm@hyprland.desktop.service.d/80-agent-light.conf' <<'ESHOS_FILE'
[Service]
Environment=LD_PRELOAD=/usr/lib/eshos/agent-light.so
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/user/eshos-agent-light.service
put 644 /usr/lib/systemd/user/eshos-agent-light.service <<'ESHOS_FILE'
[Unit]
Description=Show coding agent activity on the Caps Lock light
ConditionPathExistsGlob=/sys/class/leds/*::capslock
PartOf=graphical-session.target

[Service]
ExecStart=/usr/bin/eshos-agent-light run
Restart=on-failure
RestartSec=5

[Install]
WantedBy=graphical-session.target
ESHOS_FILE

# source: desktop/root/usr/share/eshos/agent-light/caps.c
put 644 /usr/share/eshos/agent-light/caps.c <<'ESHOS_FILE'
// Only the compositor's LED output changes. Key events and lock state are untouched.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <libinput.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static char path[4096];

__attribute__((constructor)) static void init(void) {
    char exe[4096];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
    if (n < 0) return;
    exe[n] = 0;
    if (strcmp(exe, "/usr/bin/Hyprland")) return;
    // Do not propagate this service's preload to desktop applications.
    unsetenv("LD_PRELOAD");
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (runtime)
        snprintf(path, sizeof path, "%s/eshos-agent-light/caps.override", runtime);
}

static unsigned int adjusted(unsigned int leds) {
    if (!path[0]) return leds;
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return leds;
    struct stat st;
    char c;
    // Ignore a stale override if the indicator stopped unexpectedly.
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_uid == getuid()
        && difftime(time(NULL), st.st_mtime) <= 3 && read(fd, &c, 1) == 1) {
        if (c == '1') leds |= LIBINPUT_LED_CAPS_LOCK;
        if (c == '0') leds &= ~LIBINPUT_LED_CAPS_LOCK;
    }
    close(fd);
    return leds;
}

void libinput_device_led_update(struct libinput_device *device, enum libinput_led leds) {
    static void (*update)(struct libinput_device *, enum libinput_led);
    if (!update) update = dlsym(RTLD_NEXT, "libinput_device_led_update");
    if (update) update(device, adjusted(leds));
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/Addons.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/Addons.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io

// Addons: niche features kept out of the core, each switched on in Settings →
// Addons and kept in its own folder here. An addon's files are only read
// while it's enabled: its root (an Addon) is loaded from its file then, and
// everything it adds to the island is declared inside that root.
Item {
  id: addons
  required property var host
  required property var settings

  // Each addon: id, name, icon (and its color, and optionally iconLayers drawn
  // in its place, see PaneIcon), description, whether it starts enabled, its
  // root file (relative to this folder), and its options
  // ({ key, label, detail, type: "switch" | "popup" | "segmented" | "text",
  // default, choices, placeholder, icon (a text field's leading glyph) }).
  // `describedWith` ({ key, text }) shows that option in the description
  // once it's set, `text`'s %1 standing for its value. Its views' keybindings are tagged with its id in
  // companion/bindings.sh. `zone` offers the addon as a zone of the control
  // center (what it shows is the addon's own first view or Settings page, or
  // a `zone` it draws, see Addon.qml): `true` for a zone named for the addon,
  // else { title, minWidth } to name it differently, and to size it where the
  // view's own width (less its padding) isn't what a column needs; it is
  // shown only in columns at least `minWidth` wide. An addon with several
  // lists them as `zones: [{ key, title, about, minWidth, editable }]`, `about`
  // being its line in the add panel (else the addon's description).
  // A new addon gets its zone with this one line, `zone: true`, none in its
  // own files. Meetings, Keyboard Layout and Ask AI have none: nothing of
  // theirs but a pill or a one-off answer is on screen to put in a column.
  readonly property var entries: [
    { id: "weather", name: "Weather", icon: "󰖐", color: "#1f8ef1", default: false, source: "weather/WeatherAddon.qml",
      zone: { minWidth: 320 },
      iconLayers: [
        { circle: true, color: "#ffd60a", x: 0.65, y: 0.37, size: 0.36 },
        { glyph: "󰅟", color: "#ffffff", opacity: 0.9, x: 0.45, y: 0.57, size: 0.74 }
      ],
      description: "Current conditions for your city, or where you are (found from your IP address)",
      describedWith: { key: "city", text: "Current conditions in %1" },
      options: [
        { key: "city", label: "City", detail: "Looked up on Open-Meteo", type: "text", default: "", placeholder: "e.g. Lisbon", icon: "󰟙" },
        // Off to keep an empty City from asking a third party where you are.
        { key: "autoLocate", label: "Detect my location", detail: "No city set: asks get.geojs.io (or ipwho.is) once, with your IP", type: "switch", default: false },
        { key: "fahrenheit", label: "Temperature", detail: "Unit shown on the pill", type: "segmented", default: false,
          choices: [{ label: "°C", value: false }, { label: "°F", value: true }] }
      ] },
    { id: "calendar", name: "Calendar", icon: "󰃭", color: "#f7f7f7", default: false, source: "calendar/CalendarAddon.qml",
      zone: { minWidth: 400 },
      iconLayers: [
        { rect: true, color: "#f2564f", x: 0.5, y: 0.13, width: 1, height: 0.36 },
        { date: "month", color: "#ffffff", weight: Font.Bold, x: 0.5, y: 0.17, size: 0.2 },
        { date: "day", color: "#2c2c2e", weight: Font.Light, x: 0.5, y: 0.63, size: 0.56 }
      ],
      description: "Your month and the day's events",
      options: [
        { key: "urls", label: "Calendars", detail: "ICS links, separated by spaces", type: "text", default: "", placeholder: "https://…/basic.ics" }
      ] },
    { id: "zapfast", name: "ZapFast Calls", icon: "󰏲", color: "#25d366", default: true, source: "zapfast/ZapFastAddon.qml",
      description: "A ringing ZapFast (WhatsApp) call on the island",
      options: [
        { key: "log", label: "ZapFast log", detail: "Where calls are read from; empty for ZapFast's own", type: "text", default: "", placeholder: "~/.local/state/zapfast/zapfast.log" }
      ] },
    { id: "polkit", name: "Password Prompt", icon: "󰌾", color: "#5e5ce6", default: true, source: "polkit/PolkitAddon.qml",
      description: "The password prompt for privileged actions, in the island" },
    { id: "audio", name: "Audio", icon: "󰕾", color: "#cba6f7", default: true, source: "audio/AudioAddon.qml",
      description: "Output volume from 0 to 150%, mute and outputs (show audio)" },
    { id: "voxtype", name: "Voxtype", icon: "󰍬", color: "#ff453a", default: true, source: "voxtype/VoxtypeAddon.qml",
      description: "Dictation (Voxtype) recording and transcribing on the island" },
    { id: "updates", name: "Updates", icon: "󰚰", color: "#ff9f0a", default: true, source: "updates/UpdatesAddon.qml",
      description: "Tells you about pending system updates, and greys out the Control Center's update button when there are none" },
    { id: "storage", name: "Storage", icon: "󰋊", color: "#f97316", default: true, source: "storage/StorageAddon.qml",
      description: "What takes up this disk, as a dithered bar with a cleanup suggestion (show storage)",
      options: [
        { key: "demo", label: "Reference data", detail: "Show the reference design's numbers instead of this machine's", type: "switch", default: false }
      ] },
    { id: "faceunlock", name: "Face Unlock", icon: "󰱻", color: "#30d158", default: true, source: "faceunlock/FaceUnlockAddon.qml",
      description: "The face scan (Glance) on the island, for sudo and the lock screen" },
    { id: "terminal", name: "Activities", icon: "󰆍", color: "#1c1c1e", default: true, source: "terminal/TerminalAddon.qml",
      description: "Installs, updates and other menu commands, on the island" },
    { id: "onboarding", name: "Onboarding", icon: "󰒓", color: "#8e8e93", default: true, source: "onboarding/OnboardingAddon.qml",
      description: "First-login setup: face unlock, internet, updates and sign-ins" },
    // Before the timer, so a call holds the island over a countdown.
    { id: "meetings", name: "Meetings", icon: "󰏲", color: "#30d158", default: false, source: "meetings/MeetingsAddon.qml",
      description: "Calls on the island, with mute and hang up",
      options: [
        { key: "teams", label: "Teams", detail: "Calls and meetings, in the app or a browser", type: "switch", default: true },
        { key: "zoom", label: "Zoom", detail: "Meetings, in the app or a browser", type: "switch", default: true },
        { key: "meet", label: "Google Meet", detail: "Meetings in a browser", type: "switch", default: true },
        { key: "discord", label: "Discord", detail: "Calls and voice channels, in the app or a browser", type: "switch", default: false },
        { key: "slack", label: "Slack", detail: "Huddles, in the app or a browser", type: "switch", default: true }
      ] },
    { id: "timer", name: "Timer", icon: "󰔛", color: "#1c1c1e", default: false, source: "timer/TimerAddon.qml",
      zone: { minWidth: 340 },
      iconLayers: [
        { rect: true, color: "#ff9f0a", x: 0.5, y: 0.13, width: 0.2, height: 0.08, radius: 0.5 },
        { circle: true, color: "#ff9f0a", x: 0.5, y: 0.56, size: 0.68 },
        { circle: true, color: "#1c1c1e", x: 0.5, y: 0.56, size: 0.52 },
        { rect: true, color: "#ffffff", x: 0.5, y: 0.47, width: 0.07, height: 0.2, radius: 0.5 },
        { circle: true, color: "#ffffff", x: 0.5, y: 0.56, size: 0.1 }
      ],
      description: "A countdown on the island" },
    { id: "stats", name: "System Stats", icon: "󰓅", color: "#232325", default: true, source: "stats/StatsAddon.qml",
      zone: { minWidth: 300 },
      // Activity Monitor's: a red and a blue wave either side of a line,
      // over a faint grid.
      iconLayers: [1, 2, 3, 4, 5, 6, 7].reduce(function(grid, n) {
        return grid.concat([
          { rect: true, color: "#ffffff", opacity: 0.07, x: 0.5, y: n / 8, width: 1, height: 0.01 },
          { rect: true, color: "#ffffff", opacity: 0.07, x: n / 8, y: 0.5, width: 0.01, height: 1 }
        ])
      }, []).concat([
        { line: wave(-1, [0.22, 0.34, 0.49, 0.63, 0.76], [0.07, 0.15, 0.25, 0.12, 0.15]), color: "#ff6b5e", fill: true },
        { line: wave(1, [0.3, 0.42, 0.55, 0.67, 0.77], [0.08, 0.17, 0.27, 0.15, 0.08]), color: "#3d8bff", fill: true },
        { rect: true, color: "#ff6b5e", x: 0.5, y: 0.492, width: 1, height: 0.03 },
        { rect: true, color: "#3d8bff", x: 0.5, y: 0.518, width: 1, height: 0.025 }
      ]),
      description: "Live CPU, memory, GPU, and disk use" },
    { id: "displays", name: "Displays", icon: "󰖨", color: "#cba6f7", default: true, source: "displays/DisplaysAddon.qml",
      zone: { minWidth: 480 },
      // macOS's: a white sun, a disc ringed by eight rounded rays.
      iconLayers: [{ circle: true, color: "#ffffff", x: 0.5, y: 0.5, size: 0.32 }]
        .concat([0, 1, 2, 3, 4, 5, 6, 7].map(function(i) {
          var a = i * Math.PI / 4, c = Math.cos(a), s = Math.sin(a)
          return { line: [[0.5 + 0.25 * c, 0.5 + 0.25 * s], [0.5 + 0.33 * c, 0.5 + 0.33 * s]], color: "#ffffff", width: 0.075 }
        })),
      description: "Arrange monitors and set their modes" },
    // After Displays, so its "keep these settings?" countdown stays ahead.
    // Its settings are in the eshOS menu (Setup > Pilot).
    { id: "pilot", name: "Pilot", icon: "󰇀", color: "#0a84ff", default: true, source: "pilot/PilotAddon.qml",
      description: "Say or type what to do on screen, on the island (Super + .)" },
    { id: "tray", name: "System Tray", icon: "󰀻", color: "#5e5ce6", default: false, source: "tray/TrayAddon.qml",
      zone: { minWidth: 260 },
      iconLayers: [
        { rect: true, color: "#ffffff", opacity: 0.95, x: 0.5, y: 0.26, width: 0.8, height: 0.14, radius: 0.5 },
        { circle: true, color: "#34c759", x: 0.56, y: 0.26, size: 0.07 },
        { circle: true, color: "#ff9f0a", x: 0.68, y: 0.26, size: 0.07 },
        { circle: true, color: "#5e5ce6", x: 0.8, y: 0.26, size: 0.07 },
        { rect: true, color: "#ffffff", opacity: 0.95, x: 0.66, y: 0.61, width: 0.52, height: 0.46, radius: 0.16 },
        { rect: true, color: "#c7c7cc", x: 0.66, y: 0.47, width: 0.34, height: 0.05, radius: 0.5 },
        { rect: true, color: "#5e5ce6", x: 0.66, y: 0.61, width: 0.44, height: 0.12, radius: 0.3 },
        { rect: true, color: "#ffffff", x: 0.66, y: 0.61, width: 0.34, height: 0.05, radius: 0.5 },
        { rect: true, color: "#c7c7cc", x: 0.66, y: 0.75, width: 0.34, height: 0.05, radius: 0.5 }
      ],
      description: "Apps tray icons and menus" },
    { id: "github", name: "Contributions", icon: "󰊤", color: "#24292f", default: true, source: "github/GithubAddon.qml",
      description: "A year of GitHub and GitLab contributions as one graph (SUPER + G)" },
    { id: "tailscale", name: "Tailscale", icon: "󰌷", color: "#4f8ef7", default: true, source: "tailscale/TailscaleAddon.qml",
      description: "Your tailnet devices: who is online, their IPs and names (show tailscale)" },
    { id: "keyboard", name: "Keyboard Layout", icon: "󰌌", color: "#30b0c7", default: false, source: "keyboard/KeyboardAddon.qml",
      iconLayers: [{ rect: true, color: "#ffffff", x: 0.5, y: 0.55, width: 0.8, height: 0.5, radius: 0.16 }]
        .concat([0.41, 0.55].reduce(function(keys, y) {
          return keys.concat([0.23, 0.365, 0.5, 0.635, 0.77].map(function(x) {
            return { rect: true, color: "#a9bcc2", x: x, y: y, width: 0.1, height: 0.09, radius: 0.25 }
          }))
        }, []))
        .concat([{ rect: true, color: "#a9bcc2", x: 0.5, y: 0.69, width: 0.5, height: 0.09, radius: 0.4 }]),
      description: "Show the layout on the pill when it changes" },
    // All Models' robot; its Settings pane takes the picked agent's logo.
    { id: "agents", name: "Agents", icon: "󰚩", color: "#5e5ce6", default: false, source: "agents/AgentsAddon.qml",
      zone: { minWidth: 340 },
      description: "Agent limits, daily tokens, and Claude Code at work",
      options: [
        { key: "live", label: "Live Activity", detail: "Your coding agent's turn on the island while it works", type: "switch", default: true },
        { key: "agent", label: "Agent", detail: "Usage read by eshOS's agent collectors", type: "popup", default: "claude",
          choices: [{ label: "Claude", value: "claude" }, { label: "Codex", value: "codex" }, { label: "All Models", value: "all" }] }
      ] },
    { id: "ask", name: "Ask AI", icon: "󰚩", color: "#000000", default: true, source: "ask/AskAddon.qml",
      // Siri's: a glass sphere on black, with a ribbon of light across it,
      // white in the middle and tinted orange and blue at its edges.
      iconLayers: [
        { circle: true, color: "#e5e5ea", opacity: 0.9, x: 0.5, y: 0.5, size: 0.78 },
        { circle: true, color: "#7c7c82", x: 0.5, y: 0.5, size: 0.75 },
        { circle: true, color: "#2c2c2e", opacity: 0.75, x: 0.5, y: 0.47, size: 0.62 },
        { circle: true, color: "#ffffff", opacity: 0.12, x: 0.42, y: 0.32, size: 0.3 },
        siriWave(0.2, 0.8, 0.012, "#ff9f0a", 0.45, 0.035),
        siriWave(0.2, 0.8, -0.012, "#cba6f7", 0.45, 0.035),
        siriWave(0.16, 0.84, 0, "#ffffff", 0.3, 0.09),
        siriWave(0.24, 0.76, 0, "#ffffff", 0.55, 0.045),
        siriWave(0.34, 0.66, 0, "#ffffff", 0.95, 0.03)
      ],
      description: "Answers launcher questions in the island",
      options: [
        { key: "with", label: "Ask With", detail: "Uses the command-line tool you're signed in to", type: "popup", default: "claude",
          choices: [{ label: "Claude", value: "claude" }, { label: "Codex", value: "codex" }, { label: "Gemini", value: "gemini" }] },
        { key: "geminiModel", label: "Gemini Model", detail: "Speed and reasoning profile", type: "popup", default: "gemini-3.8-flash-low", visibleWith: "gemini",
          choices: [
            { label: "Gemini 3.8 Flash Low (Fastest)", value: "gemini-3.8-flash-low" },
            { label: "Gemini 3.8 Flash Medium (Balanced)", value: "gemini-3.8-flash-medium" },
            { label: "Gemini 3.8 Flash High (Deep Thinking)", value: "gemini-3.8-flash-high" }
          ] },
        { key: "claudeModel", label: "Claude Model", detail: "Model profile for Claude", type: "popup", default: "haiku", visibleWith: "claude",
          choices: [
            { label: "Claude Haiku (Fastest)", value: "haiku" },
            { label: "Claude Sonnet (Balanced)", value: "sonnet" },
            { label: "Claude Opus (Deep Thinking)", value: "opus" }
          ] },
        { key: "codexModel", label: "Codex Model", detail: "Model profile for Codex", type: "popup", default: "gpt-5.6-terra", visibleWith: "codex",
          choices: [
            { label: "GPT-5.6 Luna (Fastest)", value: "gpt-5.6-luna" },
            { label: "GPT-5.6 Terra (Balanced)", value: "gpt-5.6-terra" },
            { label: "GPT-5.6 Sol (Deep Thinking)", value: "gpt-5.6-sol" },
            { label: "GPT-6 Sol (Next-Gen)", value: "gpt-6-sol" }
          ] },
        { key: "menuSearch", label: "eshOS Menu", detail: "Also search and ask from the eshOS menu", type: "switch", default: false }
      ] }
  ]

  // A smooth wave off the icon's middle line, rising (sign -1) or falling,
  // with a bump of each height at each x; for the System Stats icon.
  function wave(sign, centers, heights) {
    var points = [[0, 0.5]]
    for (var x = 0; x <= 1.0001; x += 0.0125) {
      var y = 0
      for (var i = 0; i < centers.length; i++) y += heights[i] * Math.exp(-Math.pow((x - centers[i]) / 0.042, 2))
      points.push([x, 0.5 + sign * Math.min(0.34, y)])
    }
    points.push([1, 0.5])
    return points
  }
  // Part of Siri's ribbon of light, from x `from` to `to`, shifted down by
  // `dy`: an S across the sphere, for the Ask AI icon.
  function siriWave(from, to, dy, color, opacity, width) {
    var points = []
    for (var x = from; x <= to + 0.0001; x += 0.01)
      points.push([x, 0.54 + dy - 0.045 * Math.sin((x - 0.2) / 0.6 * 2 * Math.PI)])
    return { line: points, color: color, opacity: opacity, width: width }
  }
  function entry(id) {
    for (var i = 0; i < entries.length; i++) if (entries[i].id === id) return entries[i]
    return null
  }
  function isEnabled(id) {
    var saved = settings.addons || {}
    if (saved[id] !== undefined) return !!saved[id]
    var e = entry(id)
    return !!(e && e.default)
  }
  function setEnabled(id, on) {
    var next = Object.assign({}, settings.addons || {})
    next[id] = !!on
    settings.addons = next
  }
  function option(id, key) {
    var saved = (settings.addonOptions || {})[id] || {}
    if (saved[key] !== undefined) return saved[key]
    var e = entry(id)
    var options = e && e.options || []
    for (var i = 0; i < options.length; i++) if (options[i].key === key) return options[i].default
    return undefined
  }
  function setOption(id, key, value) {
    var next = Object.assign({}, settings.addonOptions || {})
    next[id] = Object.assign({}, next[id] || {})
    next[id][key] = value
    settings.addonOptions = next
  }

  // Ask AI was core, set by `askAi` ("claude", "chatgpt" for Codex, or
  // "none" for off): carried over once to its addon, then cleared. Late,
  // so the addon settings it fills in are loaded first.
  Connections {
    target: addons.settings
    function onAskAiChanged() { Qt.callLater(addons.migrateAsk) }
  }
  function migrateAsk() {
    var old = settings.askAi
    if (!old) return
    if ((settings.addons || {}).ask === undefined) setEnabled("ask", old !== "none")
    if (old === "claude" && ((settings.addonOptions || {}).ask || {}).with === undefined) setOption("ask", "with", "claude")
    settings.askAi = ""
  }

  // A disabled addon's keybindings are switched off in island-bindings.lua,
  // their keys kept (see companion/bindings.sh). Synced on start and on
  // each change; the script does nothing when the list is unchanged.
  readonly property string enabledIds: entries.filter(function(e) { return addons.isEnabled(e.id) })
    .map(function(e) { return e.id }).join(",")
  onEnabledIdsChanged: syncBindings()
  Component.onCompleted: { syncBindings(); Qt.callLater(migrateAsk) }
  property bool bindingsStale: false
  Process {
    id: bindingSync
    onExited: if (addons.bindingsStale) addons.syncBindings()
  }
  function syncBindings() {
    if (bindingSync.running) { bindingsStale = true; return }
    bindingsStale = false
    bindingSync.command = ["bash", host.setup.companionDir + "/bindings.sh", "addons", enabledIds]
    bindingSync.running = true
  }

  // The enabled addons' roots, in registry order.
  property var loaded: []
  function collect() {
    var roots = []
    for (var i = 0; i < slots.count; i++) {
      var slot = slots.itemAt(i)
      if (slot && slot.item) roots.push(slot.item)
    }
    loaded = roots
  }
  Repeater {
    id: slots
    model: addons.entries
    delegate: Loader {
      id: slot
      required property var modelData
      readonly property bool wanted: addons.isEnabled(modelData.id)
      onWantedChanged: load()
      Component.onCompleted: load()
      function load() {
        if (!wanted) { source = ""; return }
        // Already made: onWantedChanged and Component.onCompleted both call
        // this, and making it again drops the root that zones, pages and the
        // sampler already hold.
        if (item) return
        var e = modelData
        slot.setSource(String(Qt.resolvedUrl(e.source)).replace(/^qs:/, "file:"), {
          host: addons.host,
          addon: {
            id: e.id, name: e.name,
            option: function(key) { return addons.option(e.id, key) },
            setOption: function(key, value) { addons.setOption(e.id, key, value) }
          }
        })
      }
      onItemChanged: addons.collect()
    }
  }

  // An enabled addon's root by id, or null.
  function root(id) {
    for (var i = 0; i < loaded.length; i++) if (loaded[i].addon.id === id) return loaded[i]
    return null
  }

  // The enabled addons' launcher rows for the typed text (see Addon.qml),
  // and what they add to its placeholder.
  function launcherRows(text) {
    var rows = []
    for (var i = 0; i < loaded.length; i++) {
      var row = loaded[i].launcherRow(text)
      if (row) rows.push(Object.assign({ addonRow: true }, row))
    }
    return rows
  }
  readonly property var launcherHints: loaded.map(function(own) { return own.launcherHint })
    .filter(function(hint) { return hint !== "" })

  // The live activity on the island now, if an addon's: the feedback kind
  // "addon:<id>" names it.
  function pillFor(kind) {
    if (String(kind).indexOf("addon:") !== 0) return null
    var id = String(kind).slice(6)
    for (var i = 0; i < loaded.length; i++)
      if (loaded[i].addon.id === id && loaded[i].pill) return loaded[i]
    return null
  }

  // The addon whose ongoing activity holds the resting island, if any: the
  // first in registry order with `ongoing` set, one asking (`pillAsks`)
  // before the rest.
  readonly property var ongoing: {
    var first = null
    for (var i = 0; i < loaded.length; i++) {
      if (!loaded[i].ongoing || !loaded[i].pill) continue
      if (loaded[i].pillAsks) return loaded[i]
      if (!first) first = loaded[i]
    }
    return first
  }

  // Every enabled addon's views, and its control center tiles keyed
  // "<addon id>.<tile key>".
  readonly property var views: {
    var result = []
    for (var i = 0; i < loaded.length; i++) result = result.concat(loaded[i].views || [])
    return result
  }
  readonly property var tiles: {
    var result = []
    for (var i = 0; i < loaded.length; i++) {
      var own = loaded[i].tiles || []
      for (var j = 0; j < own.length; j++)
        result.push(Object.assign({}, own[j], { key: loaded[i].addon.id + "." + own[j].key }))
    }
    return result
  }
  // Every enabled addon's Settings panes, in registry order.
  readonly property var settingsPages: {
    var result = []
    for (var i = 0; i < loaded.length; i++) {
      // Drawn with its addon's icon unless it has its own.
      var own = entry(loaded[i].addon.id)
      result = result.concat((loaded[i].settingsPages || []).map(function(page) {
        return Object.assign({ icon: own.icon, color: own.color, iconLayers: own.iconLayers }, page)
      }))
    }
    return result
  }
  function settingsPage(title) {
    for (var i = 0; i < settingsPages.length; i++) if (settingsPages[i].title === title) return settingsPages[i]
    return null
  }
  function tileFor(key) {
    for (var i = 0; i < tiles.length; i++) if (tiles[i].key === key) return tiles[i]
    return null
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/AgentsAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/AgentsAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import ".."

// Agents: Claude Code's or Codex's usage as a pane in Settings (see
// AgentsPage), the agent picked in the addon's options. The figures are
// eshOS's own: its eshos-agent-usage-<agent> collectors write one record
// per agent into ~/.local/state/eshos/agents/usage/, the same ones the stock
// Agents bar panel reads. The record is read as soon as Settings opens, and
// regenerated then and every few minutes while it stays open; the collectors
// reuse their recent transcript scans, so only the limits go over the wire.
//
// While Claude Code works, it's a live activity too (see AgentsPill): its
// turn as it goes, read from its transcripts by live.py, with Clawd
// (AgentsMascot) acting it out. It says when a turn's done.
Addon {
  id: agentsAddon
  pill: Component { AgentsPill { agents: agentsAddon } }
  ongoing: working || finished
  pillWidth: 236
  // Claude's orange, or the theme's accent when live activities aren't
  // colorful; amber while it waits on you.
  readonly property color ink: asking ? host.theme.system.orange
    : !host.settings.colorfulLiveActivities ? host.theme.accent
    : live && live.agent === "codex" ? host.theme.system.blue  // eshos: Codex
    : live && live.agent === "opencode" ? host.theme.text : "#d97757"  // eshos: OpenCode
  // Drawn with the picked agent's logo, not the addon's, at its size; the
  // pane leads with the agent as its own header (see AgentsPage).
  settingsPages: [{
    title: "Agents", icon: provider.glyph, color: provider.color, header: false,
    iconLayers: [{ glyph: provider.glyph, color: "#ffffff", x: 0.5, y: 0.5, size: provider.glyphSize }],
    source: Qt.resolvedUrl("AgentsPage.qml"), properties: { agents: agentsAddon },
    about: "Usage limits and tokens by day for your coding agent.",
    search: "agents ai claude code codex usage limits rate session 5-hour five hour weekly week tokens day plan subscription"
  }]

  // Claude's mark reads smaller than Codex's at the same size, so it's drawn larger.
  readonly property var providers: ({
    claude: { id: "claude", name: "Claude Code", glyph: "", glyphSize: 0.7, color: "#d97757", login: "claude auth login" },
    codex: { id: "codex", name: "Codex", glyph: "", glyphSize: 0.6, color: host.theme.system.blue, login: "codex login" },
    // Every model on this machine, from all-usage.py: no limits, just tokens.
    all: { id: "all", name: "All Models", glyph: "󰚩", glyphSize: 0.6, color: host.theme.system.indigo, login: "" }
  })
  readonly property var provider: providers[addon.option("agent")] || providers.claude

  // Or a zone of the control center is on screen (see zoneViews in Addon.qml).
  readonly property bool watching: host.view === "settings" || zoneViews > 0
  readonly property string usageDir: host.home + "/.local/state/eshos/agents/usage"
  readonly property string recordPath: provider.id === "all"
    ? host.home + "/.cache/guilhermerisu.island/agents/all.json"
    : usageDir + "/" + provider.id + ".json"

  // The latest record for the picked agent, or null before one is read.
  property var record: null
  property bool updating: false
  onProviderChanged: { record = null; recordFile.reload(); refresh() }
  onWatchingChanged: if (watching) { recordFile.reload(); refresh() }

  FileView {
    id: recordFile
    path: agentsAddon.recordPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      try { agentsAddon.take(JSON.parse(text())) } catch (e) {}
    }
    onFileChanged: reload()
  }

  // Mid-refresh, Codex's record lands without limits before codex-limits.py
  // fills them in; the ones already shown are kept until then.
  function take(next) {
    var old = record
    if (updating && old && old.id === next.id && !(next.limits || []).length && (old.limits || []).length)
      next = Object.assign({}, next, { limits: old.limits, usageStatusText: "", tierLabel: next.tierLabel || old.tierLabel })
    record = next
  }

  // A run collapses into one queued rerun if asked again meanwhile.
  property bool rerun: false
  Process {
    id: update
    onExited: {
      agentsAddon.updating = false
      recordFile.reload()
      if (agentsAddon.rerun) { agentsAddon.rerun = false; agentsAddon.refresh() }
    }
    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("agents addon:", text.trim())
    }
  }
  function refresh() {
    if (update.running) { rerun = true; return }
    updating = true
    // Codex's collector gives up on its limits here, so codex-limits.py
    // fills them in after it (see there).
    // All Models regenerates both agents' records, then merges them with
    // the other models' sessions (all-usage.py).
    update.command = provider.id === "all"
      ? ["bash", "-c", "eshos-agent-usage-update claude codex; python3 \"$1\"; python3 \"$2\"", "bash",
         agentsAddon.localPath("codex-limits.py"), agentsAddon.localPath("all-usage.py")]
      : provider.id === "codex"
      ? ["bash", "-c", "eshos-agent-usage-update codex; python3 \"$1\"", "bash", agentsAddon.localPath("codex-limits.py")]
      : ["eshos-agent-usage-update", provider.id]
    update.running = true
  }
  function localPath(file) { return decodeURIComponent(String(Qt.resolvedUrl(file)).replace("file://", "")) }
  Timer {
    interval: 5 * 60 * 1000
    repeat: true
    running: agentsAddon.watching
    onTriggered: agentsAddon.refresh()
  }

  // ---------- Live activity ----------

  // Claude Code's sessions at work, newest first (see live.py); the pill
  // shows the newest.
  property var sessions: []
  readonly property var session: sessions.length ? sessions[0] : null
  readonly property bool working: sessions.some(function(s) { return s.state !== "done" })
  readonly property var live: working ? sessions.filter(function(s) { return s.state !== "done" }).sort(function(a, b) { return b.startedAt - a.startedAt })[0] : session
  // Waiting on your answer to a question or its plan.
  readonly property bool asking: !!live && live.state === "asking"

  Process {
    id: liveWatch
    running: agentsAddon.addon.option("live") !== false
    command: ["python3", agentsAddon.localPath("live.py")]
    stdout: SplitParser {
      onRead: function(line) {
        try { agentsAddon.takeSessions(JSON.parse(line).sessions || []) } catch (e) {}
      }
    }
    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("agents addon:", text.trim())
    }
    onRunningChanged: if (!running) agentsAddon.sessions = []
  }

  // A turn that ends while it's shown says so on the pill a moment, as a
  // call that ends does (see AgentsPill); it stays while the pointer's on
  // it.
  property bool finished: false
  function takeSessions(next) {
    var wasWorking = working
    sessions = next
    if (wasWorking && !working && next.length && next[0].state === "done") {
      finished = true
      finishedTimer.restart()
    } else if (working) {
      finished = false
      finishedTimer.stop()
    }
  }
  Timer {
    id: finishedTimer
    interval: 4000
    onTriggered: if (agentsAddon.hovered) restart(); else agentsAddon.finished = false
  }

  // The turn's time, by the second while it's on screen; done, it stops
  // where it ended.
  property real now: Date.now()
  Timer {
    interval: 1000
    repeat: true
    running: agentsAddon.pillShown && agentsAddon.working
    triggeredOnStart: true
    onTriggered: agentsAddon.now = Date.now()
  }
  readonly property real turnTime: !live || !live.startedAt ? 0
    : Math.max(0, (live.state === "done" ? live.doneAt : now) - live.startedAt)
  // 0:04, 12:31, 1:02:10
  function timeText(ms) {
    var s = Math.max(0, Math.floor(ms / 1000))
    var h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60)
    var ss = ("0" + s % 60).slice(-2)
    return h > 0 ? h + ":" + ("0" + m).slice(-2) + ":" + ss : m + ":" + ss
  }

  // Held by the pointer, a finished turn's "Done" stays (see finishedTimer).
  property bool hovered: false
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/AgentsPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/AgentsPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Shapes
import "../../components"

// Claude Code at work, as Apple's live activities: Clawd leading and the
// turn's time trailing, the clock between them; once the turn's done, a
// green check and "Done" in the time's place. `agents` is the AgentsAddon.
Item {
  id: pill
  required property var agents
  readonly property var host: agents.host
  readonly property var theme: host.theme
  readonly property color ink: agents.ink
  readonly property color doneInk: pill.theme.system.green
  readonly property string phase: agents.live ? agents.live.state : ""
  readonly property bool done: phase === "done"
  readonly property bool codex: !!agents.live && agents.live.agent === "codex"  // eshos
  readonly property bool opencode: !!agents.live && agents.live.agent === "opencode"  // eshos
  readonly property string mood: ({ done: "done", asking: "wave", tool: "walk" })[phase] || "think"

  opacity: agents.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  // Clawd and the time come in from a blur in turn, as the other pills.
  PillReveal { id: reveal; theme: pill.theme; shown: pill.agents.pillShown }

  HoverHandler {
    enabled: pill.agents.pillShown
    onHoveredChanged: pill.agents.hovered = hovered
  }

  // Clawd, walking while it takes a step, thinking between them, and
  // hopping once it's done. Whole pixels, so it stays crisp.
  AgentsMascot {
    anchors.left: parent.left
    anchors.leftMargin: 14
    y: Math.round((parent.height - height) / 2) + 1
    color: pill.ink
    visible: !pill.codex && !pill.opencode
    mood: pill.mood
    running: pill.agents.pillShown && !pill.codex && !pill.opencode
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  // Codex, in the same place and moods.
  CodexMascot {
    anchors.left: parent.left
    anchors.leftMargin: 14
    y: Math.round((parent.height - height) / 2)
    color: pill.ink
    visible: pill.codex
    mood: pill.mood
    running: pill.agents.pillShown && pill.codex
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  // And OpenCode.
  OpenCodeMascot {
    anchors.left: parent.left
    anchors.leftMargin: 20
    y: Math.round((parent.height - height) / 2)
    color: pill.ink
    visible: pill.opencode
    mood: pill.mood
    running: pill.agents.pillShown && pill.opencode
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  // The turn's time, as the other pills give theirs. Done, it gives way
  // to a green check filling in, then "Done" sliding in after it.
  Row {
    id: restRow
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    opacity: reveal.trailingIn
    PillPart { progress: reveal.trailingIn }
    // Folding away as the turn ends.
    Item {
      anchors.verticalCenter: parent.verticalCenter
      property real shown: pill.done ? 0 : 1
      Behavior on shown { MotionAnimation { theme: pill.theme; pace: "morph" } }
      width: restTime.implicitWidth * shown
      height: restTime.implicitHeight
      clip: true
      opacity: shown
      RollingText {
        theme: pill.theme
        id: restTime
        anchors.right: parent.right
        text: pill.agents.timeText(pill.agents.turnTime)
        color: pill.ink
        font.family: pill.theme.textFontFamily
        font.pixelSize: pill.theme.size.body
        font.weight: Font.DemiBold
        font.features: { "tnum": 1, "case": 1 }
        font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
      }
    }
    // Opening in the time's place.
    Item {
      id: doneLabel
      anchors.verticalCenter: parent.verticalCenter
      property real shown: pill.done ? 1 : 0
      Behavior on shown { MotionAnimation { theme: pill.theme; pace: "morph" } }
      width: doneContent.implicitWidth * shown
      height: doneContent.implicitHeight
      clip: true
      Row {
        id: doneContent
        anchors.right: parent.right
        spacing: 5
        // A filled green circle growing in, its tick drawing its two
        // strokes in turn, as SF Symbols' checkmark.circle.fill.
        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: 14
          height: 14
          radius: 7
          color: pill.doneInk
          scale: 0.4 + 0.6 * Math.min(1, doneTick.draw * 2)
          opacity: Math.min(1, doneTick.draw * 3)
          Shape {
            id: doneTick
            anchors.fill: parent
            property real draw: pill.done ? 1 : 0
            Behavior on draw {
              SequentialAnimation {
                PauseAnimation { duration: doneTick.draw > 0 ? 0 : pill.theme.contentRevealDelay + pill.theme.scaled(40) }
                MotionAnimation { theme: pill.theme; pace: "morph" }
              }
            }
            preferredRendererType: Shape.CurveRenderer
            Tick {
              strokeColor: doneTick.draw > 0.01 ? "#000000" : "transparent"
              strokeWidth: 1.8
              startX: 4
              startY: 7.3
              corner: Qt.point(6.2, 9.5)
              end: Qt.point(10.2, 4.7)
              draw: doneTick.draw
            }
          }
        }
        // "Done", sliding in from the right after the tick.
        Text {
          id: doneWord
          anchors.verticalCenter: parent.verticalCenter
          text: "Done"
          color: pill.doneInk
          property real shown: pill.done ? 1 : 0
          Behavior on shown {
            SequentialAnimation {
              PauseAnimation { duration: doneWord.shown > 0 ? 0 : pill.theme.contentRevealDelay + pill.theme.scaled(93) }
              MotionAnimation { theme: pill.theme; pace: "morph" }
            }
          }
          opacity: shown
          transform: Translate { x: 10 * (1 - doneWord.shown) }
          font.family: pill.theme.textFontFamily
          font.pixelSize: pill.theme.size.body
          font.weight: Font.DemiBold
          font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
        }
      }
    }
  }

  // A tick drawing itself in as `draw` runs 0 → 1: from the start down to
  // `corner`, then up to `end`, one stroke after the other.
  component Tick: ShapePath {
    id: tick
    fillColor: "transparent"
    capStyle: ShapePath.RoundCap
    joinStyle: ShapePath.RoundJoin
    property real draw: 1
    property point corner
    property point end
    readonly property real first: Math.min(1, draw * 2)
    readonly property real second: Math.max(0, draw * 2 - 1)
    PathLine { x: tick.startX + (tick.corner.x - tick.startX) * tick.first; y: tick.startY + (tick.corner.y - tick.startY) * tick.first }
    PathLine { x: tick.corner.x + (tick.end.x - tick.corner.x) * tick.second; y: tick.corner.y + (tick.end.y - tick.corner.y) * tick.second }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/OpenCodeMascot.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/OpenCodeMascot.qml <<'ESHOS_FILE'
import QtQuick

// OpenCode's counterpart to Clawd: its mark, a tall frame with a block in the
// lower part, on a 10 × 14 grid of `unit` pixels. It moves in steps, a frame
// every 150 ms while `running`. `mood` as AgentsMascot's: the block rises and
// falls while thinking, runs faster on a step, blinks to call you over, and
// fills the frame once done.
Item {
  id: mark
  property color color: "#ffffff"
  property string mood: "rest"
  property bool running: true
  property real unit: 1.25
  implicitWidth: 10 * unit
  implicitHeight: 14 * unit

  property int tick: 0
  onMoodChanged: tick = 0
  Timer {
    interval: 150
    repeat: true
    running: mark.running && mark.mood !== "done" && mark.mood !== "rest"
    onTriggered: mark.tick++
  }

  readonly property var steps: [0, 0, 0, 1, 2, 3, 4, 4, 4, 3, 2, 1]
  readonly property int rise: mood === "think" ? steps[tick % steps.length]
    : mood === "walk" ? steps[(tick * 2) % steps.length] : 0
  readonly property bool lit: mood !== "wave" || tick % 6 < 3

  Block { gx: 0; gy: 0; w: 10; h: 2 }
  Block { gx: 0; gy: 12; w: 10; h: 2 }
  Block { gx: 0; gy: 2; w: 2; h: 10 }
  Block { gx: 8; gy: 2; w: 2; h: 10 }
  Block {
    gx: 2
    gy: mark.mood === "done" ? 2 : 6 - mark.rise
    w: 6
    h: mark.mood === "done" ? 10 : 6
    opacity: mark.lit ? 0.45 : 0
  }

  component Block: Rectangle {
    required property real gx
    required property real gy
    required property real w
    required property real h
    x: gx * mark.unit
    y: gy * mark.unit
    width: w * mark.unit
    height: h * mark.unit
    color: mark.color
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/codex_live.py
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/codex_live.py <<'ESHOS_FILE'
"""Codex's sessions at work, beside Claude Code's (see live.py).

Follows the rollouts Codex writes as it goes (<home>/sessions/YYYY/MM/DD/
rollout-*.jsonl, for ~/.codex, any ~/.codex-* home, $CODEX_HOME and eshOS's
extra accounts). A turn starts with `task_started` and ends with
`task_complete` or `turn_aborted`; the calls between them that have no output
yet are its running steps, and a `request_user_input` among them means it is
waiting for you. A command waiting for your approval is not written down, so it
reads as a running step.
"""
import glob
import json
import os

STEPS = ("function_call", "custom_tool_call", "local_shell_call", "tool_search_call")
ASKING_TOOLS = ("request_user_input",)


def homes():
    candidates = [os.environ.get("CODEX_HOME", "")]
    candidates += glob.glob(os.path.expanduser("~/.codex*"))
    candidates += glob.glob(os.path.expanduser("~/.local/share/eshos/agent-accounts/codex/*"))
    seen, out = set(), []
    for home in candidates:
        sessions = os.path.join(home, "sessions") if home else ""
        real = os.path.realpath(sessions) if sessions and os.path.isdir(sessions) else ""
        if real and real not in seen:
            seen.add(real)
            out.append(real)
    return out


def recent(now, idle):
    """The rollouts written to in the last `idle` seconds."""
    found = []
    for root in homes():
        for path in glob.glob(os.path.join(root, "*", "*", "*", "rollout-*.jsonl")):
            try:
                if now - os.path.getmtime(path) < idle:
                    found.append(path)
            except OSError:
                pass
    return found


def open_rollouts():
    """The rollouts a running Codex holds open: it does for as long as it has
    the session loaded."""
    found = set()
    for comm in glob.glob("/proc/[0-9]*/comm"):
        try:
            with open(comm) as handle:
                if not handle.read().startswith("codex"):
                    continue
            for fd in glob.glob(comm[:-4] + "fd/*"):
                target = os.readlink(fd)
                if target.endswith(".jsonl"):
                    found.add(os.path.realpath(target))
        except OSError:
            pass
    return found


def owns(path):
    return os.path.basename(path).startswith("rollout-")


def session_class(base, iso_ms):
    """live.py's Session, reading a Codex rollout instead."""

    class CodexSession(base):
        def take(self, entry):
            kind = entry.get("type")
            payload = entry.get("payload")
            if kind not in ("event_msg", "response_item") or not isinstance(payload, dict):
                return
            what = payload.get("type") or ""
            stamp = iso_ms(entry.get("timestamp"))
            if kind == "event_msg":
                if what == "task_started":
                    self.running, self.state, self.done_at = {}, "thinking", 0
                    started = payload.get("started_at")
                    self.started = int(started * 1000) if isinstance(started, (int, float)) else stamp
                elif what in ("task_complete", "turn_aborted"):
                    self.finish(stamp)
                else:
                    return
            elif what in STEPS:
                call = payload.get("call_id") or payload.get("id")
                if not call:
                    return
                self.running[call] = payload.get("name") in ASKING_TOOLS
                self.started = self.started or stamp
                self.state, self.done_at = self.working(), 0
            elif what.endswith("_output"):
                self.running.pop(payload.get("call_id"), None)
                if self.state != "done":
                    self.state = self.working()
            elif self.state and self.state != "done":
                self.state = self.working()
            else:
                return
            self.updated = max(self.updated, stamp)

        def snapshot(self):
            return dict(super().snapshot(), agent="codex")

    return CodexSession
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/live.py
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/live.py <<'ESHOS_FILE'
#!/usr/bin/env python3
"""Coding agents' sessions at work (Claude Code, Codex and OpenCode), for the Agents addon's live activity.

Follows the transcripts Claude Code writes as it goes (<config>/projects/
<project>/<session>.jsonl, for ~/.claude and any ~/.claude-* profile) and
prints one JSON line whenever what's worth showing changes:

  {"sessions": [{"id", "state", "startedAt", "doneAt"}]}

newest first, with an "agent" for those that aren't Claude Code. `state` is "thinking", "tool" (a step is running), "asking"
(it's waiting on your answer to a question or its plan), or "done"
(the turn ended, or was interrupted, `doneAt` ms ago at most DONE_KEPT).
`startedAt` is when you sent the turn's prompt, or when its first step
started if the prompt is out of reach.

Only the tail of a transcript is read when it's first seen, then what's
added to it. A session whose program has gone is dropped at once, as is one nothing's
been written to for IDLE seconds, or ASKING_IDLE while it waits on your answer.

Sessions on another computer arrive through eshos-agent-light, when set up.
"""
import calendar
import glob
import json
import os
import sys
import time

sys.dont_write_bytecode = True
import codex_live  # noqa: E402  (eshos: Codex beside Claude Code)
import opencode_live  # noqa: E402  (eshos: and OpenCode)

POLL = 0.5          # seconds between looks at the sessions in play
RELIST = 3          # seconds between looks for new transcripts
IDLE = 10 * 60      # a session silent this long is no longer shown
ASKING_IDLE = 60 * 60  # ...unless it's waiting on your answer
DONE_KEPT = 30      # seconds a finished turn stays listed
TAIL = 1 << 20      # bytes read of a transcript first seen
MAX_SESSIONS = 4
ASKING_TOOLS = ("AskUserQuestion", "ExitPlanMode")  # the tools that wait on your answer


def now_ms():
    return int(time.time() * 1000)


def iso_ms(ts):
    try:
        return calendar.timegm(time.strptime(ts[:19], "%Y-%m-%dT%H:%M:%S")) * 1000 + int(ts[20:23] or 0)
    except (TypeError, ValueError):
        return now_ms()


class Session:
    def __init__(self, path):
        self.path = path
        self.id = os.path.splitext(os.path.basename(path))[0]
        self.offset = 0
        self.running = {}      # the turn's running steps by id: whether it's asking
        self.state = ""        # "", thinking, tool, asking, done
        self.started = 0
        self.done_at = 0
        self.updated = 0

    def read(self):
        try:
            size = os.path.getsize(self.path)
        except OSError:
            return
        if size < self.offset:
            self.offset = 0
        if size == self.offset:
            return
        first = self.offset == 0
        start = max(0, size - TAIL) if first else self.offset
        with open(self.path, "rb") as f:
            f.seek(start)
            data = f.read(size - start)
        # A line still being written waits for the next look.
        end = data.rfind(b"\n") + 1
        self.offset = start + end
        chunk = data[:end].decode("utf-8", "replace").splitlines()
        if first and start > 0:
            chunk = chunk[1:]
        for line in chunk:
            try:
                self.take(json.loads(line))
            except (ValueError, AttributeError):
                pass

    def take(self, entry):
        kind = entry.get("type")
        if kind not in ("user", "assistant") or entry.get("isSidechain"):
            return
        stamp = iso_ms(entry.get("timestamp"))
        self.updated = max(self.updated, stamp)
        content = (entry.get("message") or {}).get("content")
        if kind == "user":
            if isinstance(content, str) or not any(b.get("type") == "tool_result" for b in content or []):
                text = content if isinstance(content, str) else " ".join(
                    b.get("text", "") for b in content or [] if b.get("type") == "text")
                if text.startswith("[Request interrupted"):
                    self.finish(stamp)
                elif not entry.get("isMeta") and text.strip() and not text.lstrip().startswith("<"):
                    # A new turn.
                    self.running, self.state, self.started, self.done_at = {}, "thinking", stamp, 0
                return
            for block in content:
                if block.get("type") == "tool_result":
                    self.running.pop(block.get("tool_use_id"), None)
            if self.state != "done":
                self.state = self.working()
            return
        for block in content or []:
            if block.get("type") == "tool_use":
                self.running[block.get("id")] = block.get("name") in ASKING_TOOLS
                self.started = self.started or stamp
        if (entry.get("message") or {}).get("stop_reason") == "end_turn":
            self.finish(stamp)
        elif self.state != "done" or self.running:
            self.state = self.working()
            self.done_at = 0

    def working(self):
        if any(self.running.values()):
            return "asking"
        return "tool" if self.running else "thinking"

    def finish(self, stamp):
        self.running = {}
        self.state = "done"
        self.done_at = stamp

    def shown(self, now):
        if not self.state:
            return False
        if self.state == "done":
            return now - self.done_at < DONE_KEPT * 1000
        # Waiting on you, nothing's written for as long as you take.
        idle = ASKING_IDLE if self.state == "asking" else IDLE
        return now - max(self.updated, mtime_ms(self.path)) < idle * 1000

    def snapshot(self):
        return {"id": self.id, "state": self.state, "startedAt": self.started, "doneAt": self.done_at}


def mtime_ms(path):
    try:
        return int(os.path.getmtime(path) * 1000)
    except OSError:
        return 0


def roots():
    seen, out = set(), []
    for root in [os.environ.get("CLAUDE_CONFIG_DIR", "")] + glob.glob(os.path.expanduser("~/.claude*")):
        projects = os.path.join(root, "projects") if root else ""
        real = os.path.realpath(projects) if projects and os.path.isdir(projects) else ""
        if real and real not in seen:
            seen.add(real)
            out.append(real)
    return out


Codex = codex_live.session_class(Session, iso_ms)


def process_start(pid):
    try:
        with open("/proc/%d/stat" % pid) as handle:
            return handle.read().rsplit(")", 1)[1].split()[19]
    except (OSError, IndexError):
        return None


def claude_open():
    """The sessions a running Claude Code holds, with what started each, or
    None if it doesn't say."""
    found, says = {}, False
    for root in [os.environ.get("CLAUDE_CONFIG_DIR", "")] + glob.glob(os.path.expanduser("~/.claude*")):
        folder = os.path.join(root, "sessions") if root else ""
        if not folder or not os.path.isdir(folder):
            continue
        says = True
        for path in glob.glob(os.path.join(folder, "*.json")):
            if not os.path.isdir("/proc/" + os.path.basename(path)[:-5]):
                continue
            try:
                with open(path) as handle:
                    record = json.load(handle)
                start = process_start(int(record["pid"]))
                # The number may be another program's by now.
                if start and record.get("procStart") in (None, start):
                    found[record["sessionId"]] = record.get("entrypoint")
            except (OSError, ValueError, KeyError, TypeError):
                pass
    return found if says else None


# How long a list of other computers' sessions stays good.
REMOTE_STALE = 10


def remote():
    """What eshos-agent-light was sent by other computers."""
    runtime = os.environ.get("XDG_RUNTIME_DIR") or "/run/user/%d" % os.getuid()
    found = []
    for path in glob.glob(os.path.join(runtime, "eshos-agent-light", "from-*")):
        try:
            if "." not in os.path.basename(path) and time.time() - os.path.getmtime(path) < REMOTE_STALE:
                with open(path) as handle:
                    found += json.load(handle)["sessions"]
        except (OSError, ValueError, KeyError, TypeError):
            pass
    return found


class Scanner:
    """This computer's sessions, newest first."""

    def __init__(self):
        self.sessions, self.hot, self.listed = {}, [], 0
        self.opencode = opencode_live.OpenCode(DONE_KEPT)

    def look(self):
        now = time.time()
        if now - self.listed >= RELIST:
            self.listed = now
            # Followed as long as one could still be shown: a question can
            # wait on you longer than a session may otherwise sit quiet.
            self.hot = [p for r in roots() for p in glob.glob(os.path.join(r, "*", "*.jsonl"))
                        if now - mtime_ms(p) / 1000 < max(IDLE, ASKING_IDLE)]
            self.hot += codex_live.recent(now, max(IDLE, ASKING_IDLE))
        for path in self.hot:
            if path not in self.sessions:
                self.sessions[path] = (Codex if codex_live.owns(path) else Session)(path)
            self.sessions[path].read()
        # Forgotten once they've gone quiet, so the next look reads them afresh.
        for path in [p for p in self.sessions if p not in self.hot]:
            del self.sessions[path]
        stamp = now_ms()
        shown = [s for s in self.sessions.values() if s.shown(stamp)]
        # Closed in the middle of a turn: nothing says so in its transcript.
        claude, rollouts = None, None
        if any(s.state != "done" for s in shown):
            claude, rollouts = claude_open(), codex_live.open_rollouts()

        def alive(s):
            if s.state == "done":
                return True
            if codex_live.owns(s.path):
                return s.path in rollouts
            return claude is None or s.id in claude

        found = [dict(s.snapshot(), updated=s.updated) for s in shown if alive(s)]
        opencode = self.opencode.sessions()
        # OpenCode may run Claude Code under its own session: one turn, shown
        # as OpenCode's.
        if claude and any(s["state"] != "done" for s in opencode):
            found = [s for s in found if claude.get(s["id"]) != "opencode"]
        return sorted(found + opencode, key=lambda s: -s["updated"])


def public(session):
    return {k: v for k, v in session.items() if k != "updated"}


def main():
    scanner, last = Scanner(), None
    while True:
        if os.getppid() == 1:
            return
        sessions = [public(s) for s in scanner.look()] + remote()
        sessions.sort(key=lambda s: (s["state"] == "done", s["state"] != "asking", -s["startedAt"]))
        out = json.dumps({"sessions": sessions[:MAX_SESSIONS]}, separators=(",", ":"))
        if out != last:
            last = out
            try:
                print(out, flush=True)
            except BrokenPipeError:
                os._exit(0)
        time.sleep(POLL)


if __name__ == "__main__":
    main()
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/opencode_live.py
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/opencode_live.py <<'ESHOS_FILE'
"""OpenCode's sessions at work, beside Claude Code's (see live.py).

Asks OpenCode's local server which sessions are running, and whether one has a
question or a permission request open. The server carries a turn on after its
window is closed, so what it lists is really running.
"""
import base64
import json
import os
import time
import urllib.request

POLL = 1  # seconds between questions to the server


class OpenCode:
    def __init__(self, done_kept):
        self.done_kept = done_kept
        self.running = {}  # session id: its snapshot
        self.done = {}
        self.asked = 0

    def sessions(self):
        now = time.time()
        if now - self.asked >= POLL:
            self.asked = now
            self.ask(int(now * 1000))
        return list(self.running.values()) + list(self.done.values())

    def ask(self, stamp):
        try:
            found = self.fetch(stamp)
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            found = {}
        for session, last in self.running.items():
            if session not in found:
                self.done[session] = dict(last, state="done", doneAt=stamp, updated=stamp)
        self.done = {s: d for s, d in self.done.items()
                     if s not in found and stamp - d["doneAt"] < self.done_kept * 1000}
        self.running = found

    def fetch(self, stamp):
        state = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
        with open(os.path.join(state, "opencode", "service.json")) as handle:
            service = json.load(handle)
        key = base64.b64encode(("opencode:" + service["password"]).encode()).decode()

        def get(path):
            request = urllib.request.Request(service["url"] + path, headers={"Authorization": "Basic " + key})
            with urllib.request.urlopen(request, timeout=3) as reply:
                return json.load(reply)["data"]

        found = {}
        for session in get("/api/session/active"):
            path = "/api/session/" + session
            info = get(path)
            asking = bool(get(path + "/form") or get(path + "/permission"))
            # A subagent is part of its parent's turn, unless it needs an answer.
            if info.get("parentID") and not asking:
                continue
            kind = "asking" if asking else "thinking"
            if not asking:
                last = get(path + "/message?limit=1&order=desc&type=assistant")
                for part in (last[0].get("content") or []) if last else []:
                    if part.get("type") == "tool" and (part.get("state") or {}).get("status") == "running":
                        kind = "tool"
            previous = self.running.get(session) or {}
            started = (info.get("time") or {}).get("busy") or previous.get("startedAt") or stamp
            found[session] = {"id": session, "state": kind, "startedAt": started, "doneAt": 0,
                              "agent": "opencode", "updated": stamp}
        return found
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-agent-light /usr/bin/eshos-agent-light

# Replace by rename: the compositor may still have the previous copy mapped.
if gcc -O2 -shared -fPIC /usr/share/eshos/agent-light/caps.c -ldl -o caps.so; then
  install -Dm755 caps.so /usr/lib/eshos/agent-light.so.new
  mv -f /usr/lib/eshos/agent-light.so.new /usr/lib/eshos/agent-light.so
  systemctl --global enable eshos-agent-light.service
else
  echo "Could not build the keyboard indicator. The island still shows agent activity."
fi
