#!/usr/bin/bash
# eshOS 8.0
# - Expand notifications and reply from the island.
# - Improved vision for Pilot.
# - Universal Clipboard sends text and pictures between your eshOS computers.
# - Agent Center lists your coding agents in one place.
# - Super + Ctrl + Esc sends every shortcut to a remote desktop.
# - Desktop Recall can reopen your apps after a reboot (off until you turn it on).
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-agent-light
put 755 /usr/share/eshos/bin/eshos-agent-light <<'ESHOS_FILE'
#!/usr/bin/python3

# eshos:summary=Show on the Caps Lock light whether an AI agent is working or waiting for you
# eshos:args=run | report <host> [--answers] | receive <name> | set <working|waiting|off> [name] | status
# eshos:hidden=true

"""Light on: an agent is working. Blinking: one is waiting for your answer.
Otherwise the light is left to Caps Lock.

  run              drive the light (the computer with the keyboard)
  report <host>    send this computer's agents to <host> over SSH; with
                   --answers, <host> may also answer OpenCode's questions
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


def pilot_state():
    """The watch stream belongs to Quickshell. Other clients can query state."""
    try:
        with socket.socket(socket.AF_UNIX) as link:
            link.settimeout(0.5)
            link.connect(os.path.join(os.path.dirname(RUNTIME), "eshos-pilot.sock"))
            link.sendall(b'{"op":"state"}\n')
            with link.makefile("rb") as stream:
                phase = json.loads(stream.readline(1048576))["ok"]["phase"]
                return {"thinking": "working", "acting": "working", "confirm": "waiting"}.get(phase, "off")
    except (OSError, ValueError, TypeError, KeyError):
        return "off"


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
            pilot = pilot_state()
            time.sleep(0.4)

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


def take_answers(stream):
    """Answers chosen on the other computer (only with --answers)."""
    import opencode_live
    for line in stream:
        try:
            answer = json.loads(line)
            opencode_live.reply(answer["session"], answer["ask"], answer["value"])
        except Exception as error:  # one bad answer must not stop the rest
            print("eshos-agent-light: answer not sent:", error, file=sys.stderr, flush=True)


def send_answers(name):
    folder = os.path.join(RUNTIME, "answers." + name)
    while True:
        for path in glob.glob(os.path.join(folder, "*.json")):
            try:
                fresh = time.time() - os.path.getmtime(path) < 30
                with open(path) as handle:
                    line = handle.read()
                os.unlink(path)
                if fresh:
                    print(line.replace("\n", " "), flush=True)
            except OSError:
                pass
        time.sleep(0.3)


def report(host, answers=False):
    name = os.uname().nodename.split(".")[0]
    live, look = scanner()
    link = subprocess.Popen(
        ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
         host, "PATH=\"$HOME/.local/bin:$PATH\" eshos-agent-light receive " + "".join(c for c in name if c.isalnum() or c == "-")],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE if answers else subprocess.DEVNULL, text=True)
    if answers:
        threading.Thread(target=take_answers, args=(link.stdout,), daemon=True).start()
    sent, at = None, 0
    while link.poll() is None:
        sessions = look.look()
        state = json.dumps({"state": summary(sessions), "answers": answers,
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
    name = os.path.basename(name).replace(".", "-")
    threading.Thread(target=send_answers, args=(name,), daemon=True).start()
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
    elif len(args) in (2, 3) and args[0] == "report" and args[2:] in ([], ["--answers"]):
        report(args[1], answers=len(args) == 3)
    elif len(args) == 2 and args[0] == "receive":
        receive(args[1])
    elif len(args) in (2, 3) and args[0] == "set" and args[1] in ("working", "waiting", "off"):
        save("set-" + (args[2] if len(args) == 3 else "agent"), args[1])
    elif args == ["status"]:
        pilot = pilot_state()
        here = strongest([summary(scanner()[1].look()), pilot])
        print("pilot:", pilot)
        print("here:", here)
        print("light:", strongest([here] + files()))
    else:
        sys.exit("Usage: eshos-agent-light run | report <host> [--answers] | receive <name> | set <working|waiting|off> [name] | status")


if __name__ == "__main__":
    main(sys.argv[1:])
ESHOS_FILE

# source: desktop/bin/eshos-system
put 755 /usr/share/eshos/bin/eshos-system <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Log out, reboot, reboot to the BIOS, or shut down after closing applications
# eshos:args=<logout|reboot|firmware|shutdown>
# eshos:examples=eshos system logout | eshos system reboot | eshos system firmware | eshos system shutdown
# eshos:aliases=eshos logout | eshos reboot | eshos shutdown

usage="Usage: eshos-system <logout|reboot|firmware|shutdown>"
for arg in "$@"; do
  case $arg in
    -h | --help) echo "$usage"; exit 0 ;;
  esac
done
if (( $# > 2 )); then
  echo "$usage" >&2
  exit 2
fi

action=${1:-}
case $action in
  logout) command=(uwsm stop) ;;
  reboot) command=(systemctl reboot --no-wall) ;;
  firmware) command=(systemctl reboot --firmware-setup --no-wall) ;;
  shutdown) command=(systemctl poweroff --no-wall) ;;
  *) echo "$usage" >&2; exit 2 ;;
esac

# Each action has whole sentences of its own, so a translation can inflect it.
# Keep literal eshos-i18n calls inside helpers so they only run when the
# delayed OSD or a failure notification is actually shown, while staying visible
# to the static i18n key check.
exit_message() {
  case $action in
    logout) eshos-i18n system.loggingOut ;;
    reboot) eshos-i18n system.rebooting ;;
    firmware) eshos-i18n system.rebootingToFirmware ;;
    shutdown) eshos-i18n system.shuttingDown ;;
  esac
}

notify_failure() {
  local title body
  case $action in
    logout)
      title=$(eshos-i18n system.logoutFailed)
      body=$(eshos-i18n system.logoutRetry)
      ;;
    reboot)
      title=$(eshos-i18n system.rebootFailed)
      body=$(eshos-i18n system.rebootRetry)
      ;;
    firmware)
      title=$(eshos-i18n system.firmwareFailed)
      body=$(eshos-i18n system.firmwareRetry)
      ;;
    shutdown)
      title=$(eshos-i18n system.shutdownFailed)
      body=$(eshos-i18n system.shutdownRetry)
      ;;
  esac
  eshos-notification-send -u critical "$title" "$body"
}

exit_session() {
  # systemctl only finds out the firmware can't do it after the apps are gone.
  if [[ $action == "firmware" ]]; then
    local answer
    answer=$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanRebootToFirmwareSetup 2>/dev/null)
    if [[ $answer != 's "yes"' ]]; then
      return 1
    fi
  fi

  local cover_shown=0 cover_pid="" cover_ms="" osd_pid=""
  if [[ $action != "logout" ]]; then
    eshos-state clear re*-required
    cover_ms=$(eshos-shell shell showShutdownCover 2>/dev/null || true)
    if [[ $cover_ms =~ ^[0-9]+$ ]]; then
      cover_shown=1
      if (( cover_ms > 0 )); then
        local wait_ms=$(( cover_ms + 100 )) wait_sec
        printf -v wait_sec '%d.%03d' $(( wait_ms / 1000 )) $(( wait_ms % 1000 ))
        sleep "$wait_sec" &
        cover_pid=$!
      fi
    fi
  fi

  # Only show the OSD when no shutdown cover is up (otherwise it stacks over the
  # logo), and only once the exit has taken 2 seconds so a quick one doesn't flash it.
  if (( !cover_shown )); then
    { sleep 2; eshos-osd -i "${action/firmware/reboot}" -m "$(exit_message)" -d 0; } &
    osd_pid=$!
  fi

  # Desktop Recall notes what is open before it all closes.
  timeout 3s eshos-desktop-recall freeze 2>/dev/null || true

  # Proceed as soon as apps exit, with a bound for unresponsive windows.
  timeout 2s eshos-hyprland-window-close-all --wait
  if [[ -n $cover_pid ]]; then
    wait "$cover_pid"
  fi

  if "${command[@]}"; then
    # The unit kills the delayed OSD when this script exits, so stay until the session goes down.
    if [[ -n $osd_pid ]]; then
      wait "$osd_pid"
    fi
  else
    local status=$?
    if [[ -n $osd_pid ]]; then
      kill "$osd_pid" 2>/dev/null
      eshos-shell -q osd close
    fi
    if (( cover_shown )); then
      eshos-shell -q shell hideShutdownCover
    fi
    return "$status"
  fi
}

if [[ ${2:-} == "--inhibited" ]]; then
  exit_session
elif [[ ${2:-} == "--execute" ]]; then
  if [[ $action == "shutdown" ]]; then
    # Block lid handling explicitly: it ignores high-level sleep inhibitors.
    systemd-inhibit --what=sleep:idle:handle-lid-switch \
      --who=eshOS --why="Shutdown in progress" --mode=block \
      "$0" "$action" --inhibited
  else
    exit_session
  fi
  status=$?
  if (( status != 0 )); then
    notify_failure
    exit "$status"
  fi
elif [[ -z ${2:-} ]]; then
  # Survive closing the terminal that requested the session exit.
  systemd-run --user --collect --quiet --property=Type=exec --property=RuntimeMaxSec=30s \
    --setenv=PATH --setenv=HYPRLAND_INSTANCE_SIGNATURE --setenv=ESHOS_PATH \
    "$0" "$action" --execute
else
  echo "$usage" >&2
  exit 2
fi
ESHOS_FILE

# source: desktop/default/eshos/eshos-menu.jsonc
put 644 /usr/share/eshos/default/eshos/eshos-menu.jsonc <<'ESHOS_FILE'
// The eshOS menu. Add your own entries in ~/.config/eshos/extensions/eshos-menu.jsonc.
{
  "apps": {"icon":"󰀻","label":"Apps","aliases":["app","applications"],"action":"eshos-shell guilhermerisu.island apps"},
  "appearance": {"icon":"󰏘","label":"Appearance","aliases":["style"]},
  "trigger": {"icon":"󱓞","label":"Trigger"},
  "urls": {"icon":"󰌷","label":"URL Shortcuts","aliases":["url","urls","shortcut","shortcuts","bookmarks"]},
  "setup": {"icon":"","label":"Setup","aliases":["settings"]},
  "install": {"icon":"󰉉","label":"Install"},
  "remove": {"icon":"󰭌","label":"Remove","aliases":["uninstall"]},
  "update": {"icon":"","label":"Update","aliases":["restart","refresh"]},
  "learn": {"icon":"󰧑","label":"Learn"},
  "system": {"icon":"","label":"System","aliases":["power-menu"],"action":"eshos-shell guilhermerisu.island power"},
  "system.about": {"icon":"","label":"About","aliases":["about"],"action":"eshos-launch-about"},
  "system.screensaver": {"icon":"󱄄","label":"Screensaver","action":"eshos-launch-screensaver force"},
  "system.lock": {"icon":"","label":"Lock","action":"eshos-system-lock"},
  "system.suspend": {"icon":"󰒲","label":"Sleep","aliases":["suspend"],"when":"! eshos-toggle-enabled suspend-off && ! eshos-sleep-disabled","action":"systemctl suspend"},
  "system.hibernate": {"icon":"󰤁","label":"Hibernate","when":"eshos-hibernation-available && ! eshos-sleep-disabled","action":"systemctl hibernate"},
  "system.logout": {"icon":"󰍃","label":"Logout","action":"eshos-system logout"},
  "system.snapshots": {"icon":"󰁯","label":"Snapshots","when":"[[ -n $(eshos-snapshot list) ]]","provider":"snapshots"},
  "system.reboot": {"icon":"󰜉","label":"Reboot","alt":"system.firmware","action":"eshos-system reboot"},
  "system.firmware": {"icon":"󰘚","label":"Reboot to BIOS","description":"Restart into the UEFI firmware setup","when":"[[ -d /sys/firmware/efi ]]","action":"eshos-system firmware"},
  "system.shutdown": {"icon":"󰐥","label":"Shutdown","action":"eshos-system shutdown"},
  "learn.keybindings": {"icon":"","label":"Keybindings","action":"eshos-shell guilhermerisu.island show keybinds"},
  "appearance.theme": {"icon":"󰸌","label":"Theme","aliases":["theme","themes"],"action":"eshos-shell guilhermerisu.island themes"},
  "appearance.background": {"icon":"","label":"Background","aliases":["background","wallpaper"],"action":"eshos-shell guilhermerisu.island wallpapers"},
  "appearance.font": {"icon":"","label":"Font","provider":"fonts"},
  "appearance.icons": {"icon":"󰠱","label":"Icons","action":"icons=$(eshos-icons-switcher); [[ -n $icons ]] && eshos-icons-set \"$icons\""},
  "appearance.windows": {"icon":"󰖲","label":"Windows"},
  "appearance.windows.gaps-on": {"icon":"","label":"Window Gaps On","when":"eshos-hyprland-toggle-enabled window-no-gaps","action":"eshos-hyprland-window-gaps-toggle"},
  "appearance.windows.gaps-off": {"icon":"","label":"Window Gaps Off","when":"! eshos-hyprland-toggle-enabled window-no-gaps","action":"eshos-hyprland-window-gaps-toggle"},
  "appearance.windows.corners": {"icon":"󰘇","label":"Window Corners"},
  "appearance.windows.corners.theme": {"icon":"󰏘","label":"Theme Corners","checked":"[[ $(eshos-hyprland-corners) == \"theme\" ]]","action":"eshos-hyprland-corners theme"},
  "appearance.windows.corners.sharp": {"icon":"󰝣","label":"Sharp Corners","checked":"[[ $(eshos-hyprland-corners) == \"sharp\" ]]","action":"eshos-hyprland-corners sharp"},
  "appearance.windows.corners.rounded": {"icon":"󰘇","label":"Rounded Corners","checked":"[[ $(eshos-hyprland-corners) == \"rounded\" ]]","action":"eshos-hyprland-corners rounded"},
  "appearance.windows.transparency": {"icon":"󰂵","label":"Window Opacity"},
  "appearance.windows.transparency.opaque": {"icon":"󰝤","label":"Opaque Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"opaque\" ]]","action":"eshos-hyprland-window-transparency opaque"},
  "appearance.windows.transparency.transparent": {"icon":"󰝣","label":"Transparent Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"transparent\" ]]","action":"eshos-hyprland-window-transparency transparent"},
  "appearance.windows.transparency.glassy": {"icon":"󰂵","label":"Glassy Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"glassy\" ]]","action":"eshos-hyprland-window-transparency glassy"},
  "appearance.windows.one-window-ratio-on": {"icon":"","label":"1-Window Ratio On","when":"! eshos-hyprland-toggle-enabled single-window-aspect-ratio","action":"eshos-hyprland-window-single-square-aspect-toggle"},
  "appearance.windows.one-window-ratio-off": {"icon":"","label":"1-Window Ratio Off","when":"eshos-hyprland-toggle-enabled single-window-aspect-ratio","action":"eshos-hyprland-window-single-square-aspect-toggle"},
  "appearance.branding": {"icon":"","iconFont":"eshos","label":"Branding"},
  "appearance.branding.screensaver": {"icon":"󱄄","label":"Screensaver"},
  "appearance.branding.about": {"icon":"","label":"About"},
  "appearance.branding.about.text": {"icon":"","label":"Edit Text","action":"eshos-branding-about text"},
  "appearance.branding.about.image": {"icon":"","label":"Set From Image","action":"eshos-branding-about image"},
  "appearance.branding.about.default": {"icon":"","label":"Restore Default","action":"eshos-branding-about reset"},
  "appearance.branding.screensaver.text": {"icon":"","label":"Edit Text","action":"eshos-branding-screensaver text"},
  "appearance.branding.screensaver.image": {"icon":"","label":"Set From Image","action":"eshos-branding-screensaver image"},
  "appearance.branding.screensaver.default": {"icon":"","label":"Restore Default","action":"eshos-branding-screensaver reset"},
  "appearance.workspace-layout": {"icon":"󱂬","label":"Workspace Layout","title":"Default Workspace Layout"},
  "appearance.workspace-layout.dwindle": {"icon":"󱓻","label":"Tiling","checked":"[[ $(eshos-hyprland-workspace-layout-default) == \"dwindle\" ]]","action":"eshos-hyprland-workspace-layout-default dwindle"},
  "appearance.workspace-layout.scrolling": {"icon":"󰝥","label":"Scrolling","checked":"[[ $(eshos-hyprland-workspace-layout-default) == \"scrolling\" ]]","action":"eshos-hyprland-workspace-layout-default scrolling"},
  "appearance.animations-on": {"icon":"󰗘","label":"Animations On","when":"eshos-hyprland-animations-off","action":"eshos-toggle-animations"},
  "appearance.animations-off": {"icon":"󰗘","label":"Animations Off","when":"! eshos-hyprland-animations-off","action":"eshos-toggle-animations"},
  "trigger.toggle": {"icon":"󰔎","label":"Toggle","aliases":["toggle","toggles"]},
  "trigger.toggle.idle-lock-on": {"icon":"","label":"Stay Awake","when":"[[ ! -f ~/.local/state/eshos/indicators/stay-awake ]]","action":"eshos-toggle-idle"},
  "trigger.toggle.idle-lock-off": {"icon":"","label":"Allow Sleep","when":"[[ -f ~/.local/state/eshos/indicators/stay-awake ]]","action":"eshos-toggle-idle"},
  "trigger.toggle.notifications-on": {"icon":"󰂛","label":"Notifications On","when":"[[ $(eshos-shell notifications isDnd) == on ]]","action":"eshos-toggle-notification-silencing"},
  "trigger.toggle.notifications-off": {"icon":"󰂛","label":"Silence Notifications","when":"[[ $(eshos-shell notifications isDnd) != on ]]","action":"eshos-toggle-notification-silencing"},
  "trigger.toggle.nightlight-on": {"icon":"󰔎","label":"Nightlight On","when":"[[ $(eshos-toggle-nightlight --status) != *'\"enabled\":true'* ]]","action":"eshos-toggle-nightlight"},
  "trigger.toggle.nightlight-off": {"icon":"󰔎","label":"Nightlight Off","when":"[[ $(eshos-toggle-nightlight --status) == *'\"enabled\":true'* ]]","action":"eshos-toggle-nightlight"},
  "trigger.toggle.screensaver-on": {"icon":"󱄄","label":"Screensaver On","when":"eshos-toggle-enabled screensaver-off","action":"eshos-toggle-screensaver"},
  "trigger.toggle.screensaver-off": {"icon":"󱄄","label":"Screensaver Off","when":"! eshos-toggle-enabled screensaver-off","action":"eshos-toggle-screensaver"},
  "trigger.toggle.crash-capture-on": {"icon":"󱚡","label":"Crash Capture On","when":"eshos-toggle-enabled crash-capture-off","action":"eshos-toggle-crash-capture"},
  "trigger.toggle.crash-capture-off": {"icon":"󱚡","label":"Crash Capture Off","when":"! eshos-toggle-enabled crash-capture-off","action":"eshos-toggle-crash-capture"},
  "trigger.emoji": {"icon":"","label":"Emoji","aliases":["emoji","emojis"],"action":"eshos-shell guilhermerisu.island show emoji"},
  "trigger.clipboard-history": {"icon":"󰅇","label":"Clipboard History","action":"eshos-shell shell summon eshos.clipboard"},
  "trigger.reminder": {"icon":"󰢌","label":"Reminder","aliases":["reminder"]},
  "trigger.capture": {"icon":"","label":"Capture","aliases":["capture","screenshot","screenrecord","screen-record","screenrecording"]},
  "trigger.capture.screenshot": {"icon":"","label":"Screenshot","action":"eshos-capture-screenshot"},
  "trigger.capture.screenrecord.stop": {"icon":"","label":"Stop Screenrecording","when":"eshos-capture-screenrecording --status","action":"eshos-capture-screenrecording --stop-recording"},
  "trigger.capture.screenrecord": {"icon":"","label":"Screenrecord"},
  "trigger.capture.text": {"icon":"󰴑","label":"Text","action":"eshos-capture-text"},
  "trigger.capture.qr": {"icon":"󰐲","label":"QR Code","action":"eshos-capture-qr"},
  "trigger.capture.color": {"icon":"󰃉","label":"Color","action":"pkill hyprpicker || hyprpicker -a"},
  "trigger.capture.screenrecord.no-audio": {"icon":"","label":"With no audio","action":"eshos-capture-screenrecording"},
  "trigger.capture.screenrecord.desktop-audio": {"icon":"","label":"With desktop audio","action":"eshos-capture-screenrecording --with-desktop-audio"},
  "trigger.capture.screenrecord.microphone": {"icon":"","label":"With desktop + microphone audio","action":"eshos-capture-screenrecording --with-desktop-audio --with-microphone-audio"},
  "trigger.capture.screenrecord.webcam": {"icon":"","label":"With desktop + microphone audio + webcam","when":"eshos-hw-webcam","action":"eshos-capture-screenrecording-with-webcam"},
  "trigger.transcode": {"icon":"󰧸","label":"Transcode","action":"eshos-transcode"},
  "trigger.share": {"icon":"","label":"Share","aliases":["share"]},
  "trigger.hardware": {"icon":"","label":"Hardware","aliases":["hardware","hw"]},
  "trigger.tests": {"icon":"󰓅","label":"Speed Test"},
  "trigger.hardware.laptop-display-on": {"icon":"󰛧","label":"Laptop Display On","when":"eshos-hw-laptop && eshos-hyprland-toggle-enabled internal-monitor-disable","action":"eshos-hyprland-monitor-internal toggle"},
  "trigger.hardware.laptop-display-off": {"icon":"󰛧","label":"Laptop Display Off","when":"eshos-hw-laptop && ! eshos-hyprland-toggle-enabled internal-monitor-disable","action":"eshos-hyprland-monitor-internal toggle"},
  "trigger.hardware.mirror-display-on": {"icon":"󰍹","label":"Mirror Display On","when":"eshos-hw-laptop && ! eshos-hyprland-toggle-enabled internal-monitor-mirror","action":"eshos-hyprland-monitor-internal-mirror toggle"},
  "trigger.hardware.mirror-display-off": {"icon":"󰍹","label":"Mirror Display Off","when":"eshos-hw-laptop && eshos-hyprland-toggle-enabled internal-monitor-mirror","action":"eshos-hyprland-monitor-internal-mirror toggle"},
  "trigger.hardware.hybrid-gpu-on": {"icon":"","label":"Switch to dGPU","description":"Enable hybrid dedicated GPU","when":"eshos-hw-hybrid-gpu && grep -q '\"mode\": \"Integrated\"' /etc/supergfxd.conf","action":"eshos-launch-floating-terminal-with-presentation eshos-device-gpu-hybrid"},
  "trigger.hardware.hybrid-gpu-off": {"icon":"","label":"Switch to iGPU","description":"Use integrated GPU only","when":"eshos-hw-hybrid-gpu && ! grep -q '\"mode\": \"Integrated\"' /etc/supergfxd.conf","action":"eshos-launch-floating-terminal-with-presentation eshos-device-gpu-hybrid"},
  "trigger.hardware.touchpad-on": {"icon":"󰟸","label":"Enable Touchpad","when":"eshos-hw-touchpad && [[ -f ~/.local/state/eshos/toggles/hypr/touchpad-disabled-name ]]","action":"eshos-device-touchpad"},
  "trigger.hardware.touchpad-off": {"icon":"󰟸","label":"Disable Touchpad","when":"eshos-hw-touchpad && [[ ! -f ~/.local/state/eshos/toggles/hypr/touchpad-disabled-name ]]","action":"eshos-device-touchpad"},
  "trigger.hardware.touchpad-haptics": {"icon":"󰌌","label":"Touchpad Haptics"},
  "trigger.hardware.touchpad-haptics.low": {"icon":"󰌌","label":"low","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"low\" ]]","action":"dell-xps-touchpad-haptics set low"},
  "trigger.hardware.touchpad-haptics.mid": {"icon":"󰌌","label":"mid","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"mid\" ]]","action":"dell-xps-touchpad-haptics set mid"},
  "trigger.hardware.touchpad-haptics.high": {"icon":"󰌌","label":"high","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"high\" ]]","action":"dell-xps-touchpad-haptics set high"},
  "trigger.hardware.touchscreen-on": {"icon":"󰆽","label":"Enable Touchscreen","when":"eshos-hw-touchscreen && [[ -f ~/.local/state/eshos/toggles/hypr/touchscreen-disabled-name ]]","action":"eshos-device-touchscreen"},
  "trigger.hardware.touchscreen-off": {"icon":"󰆽","label":"Disable Touchscreen","when":"eshos-hw-touchscreen && [[ ! -f ~/.local/state/eshos/toggles/hypr/touchscreen-disabled-name ]]","action":"eshos-device-touchscreen"},
  "trigger.reminder.set": {"icon":"󰢌","label":"Set one","aliases":["reminder-set","remind"],"action":"eshos-reminder -i"},
  "trigger.reminder.show": {"icon":"󰢌","label":"Show all","action":"eshos-reminder show"},
  "trigger.reminder.clear": {"icon":"󰢌","label":"Clear all","action":"eshos-reminder clear"},
  "trigger.share.clipboard": {"icon":"","label":"Clipboard","action":"eshos-menu-share clipboard"},
  "trigger.share.file": {"icon":"","label":"File","action":"eshos-menu-share file"},
  "trigger.share.folder": {"icon":"","label":"Folder","action":"eshos-menu-share folder"},
  "trigger.share.receive": {"icon":"󰥦","label":"Receive","action":"uwsm-app -- localsend"},
  "trigger.tests.network-speedtest": {"icon":"󰓅","label":"Network Speed Test","action":"eshos-shell shell summon eshos.speedtest"},
  "trigger.tests.disk-speedtest": {"icon":"󰋊","label":"Disk Speed Test","action":"eshos-shell shell summon eshos.disk-speedtest"},
  "setup.onboarding": {"icon":"󰒓","label":"Onboarding","aliases":["onboarding","welcome"],"action":"eshos-onboarding open"},
  "setup.settings": {"icon":"󰢻","label":"System Settings","aliases":["settings","preferences"],"action":"eshos-shell guilhermerisu.island show settings"},
  "setup.recall": {"icon":"󰁯","label":"Desktop Recall","aliases":["recall","restore session"],"description":"Reopen apps and terminals on their workspaces after a reboot","checked":"eshos-desktop-recall enabled","action":"eshos-desktop-recall toggle"},
  "setup.pilot": {"icon":"󰚩","label":"Pilot","aliases":["pilot","computer use","agent","assistant"],"description":"Ask for things to be done on the screen","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.turn-off": {"icon":"󰐥","label":"Turn Off Pilot","when":"eshos-cmd-present eshos-pilot && [[ $(eshos-pilot get enabled 2>/dev/null) == on ]]","action":"eshos-pilot off && hyprctl reload && eshos-notification-send 'Pilot is off' || eshos-notification-send 'Could not turn Pilot off'"},
  "setup.pilot.turn-on": {"icon":"󰐥","label":"Turn On Pilot","when":"eshos-cmd-present eshos-pilot && [[ $(eshos-pilot get enabled 2>/dev/null) == off ]]","action":"e=$(eshos-pilot on 2>&1); s=$?; hyprctl reload; if ((s)); then eshos-notification-send 'Could not turn Pilot on' \"$e\"; else eshos-notification-send 'Pilot is on'; fi"},
  "setup.pilot.provider": {"icon":"󰅟","label":"Provider","description":"The signed-in agent that does the thinking","when":"eshos-cmd-present eshos-pilot","provider":"pilot-providers"},
  "setup.pilot.model": {"icon":"󰘚","label":"Model","when":"eshos-cmd-present eshos-pilot","provider":"pilot-models"},
  "setup.pilot.effort": {"icon":"󰧑","label":"Reasoning Effort","description":"More effort is slower","when":"eshos-cmd-present eshos-pilot","provider":"pilot-efforts"},
  "setup.pilot.continuous": {"icon":"󰍬","label":"Keep Listening","description":"Follow up without reopening. Say “stop listening” to end","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get continuous 2>/dev/null) == on ]]","action":"eshos-pilot set continuous toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.quiet": {"icon":"󰖁","label":"Ignore Voice While Audio Plays","description":"Stricter. Follow-ups are not heard while music or video plays","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get ignore_while_playing 2>/dev/null) == on ]]","action":"eshos-pilot set ignore_while_playing toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.echo": {"icon":"󰓃","label":"Cancel Speaker Echo","description":"Hears you, not the video or music coming out of the speakers","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get echo_cancel 2>/dev/null) == on ]]","action":"eshos-pilot set echo_cancel toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.new-chat": {"icon":"󰐕","label":"New Chat","description":"Forget the previous conversation and start fresh","action":"eshos-pilot new-chat"},
  "setup.pilot.voice": {"icon":"󰍬","label":"Voice","aliases":["dictation","microphone"],"when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.voice.listen": {"icon":"󰍬","label":"Listen When Pilot Opens","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get voice 2>/dev/null) == on ]]","action":"eshos-pilot set voice toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.send": {"icon":"󰒊","label":"Send When You Stop Talking","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get auto_submit 2>/dev/null) == on ]]","action":"eshos-pilot set auto_submit toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause": {"icon":"󰔛","label":"Pause Length","description":"How long you stop before it is sent","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.voice.pause.short": {"icon":"󰔛","label":"Short (0.6 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 600 ]]","action":"eshos-pilot set silence_ms 600 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.normal": {"icon":"󰔛","label":"Normal (0.9 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 900 ]]","action":"eshos-pilot set silence_ms 900 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.long": {"icon":"󰔛","label":"Long (1.5 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 1500 ]]","action":"eshos-pilot set silence_ms 1500 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.longest": {"icon":"󰔛","label":"Very Long (2.5 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 2500 ]]","action":"eshos-pilot set silence_ms 2500 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.dictation": {"icon":"󰗊","label":"Dictation","description":"What turns speech into text","when":"eshos-cmd-present eshos-pilot","provider":"pilot-dictation"},
  "setup.pilot.voice.mic": {"icon":"󰍬","label":"Microphone","when":"eshos-cmd-present eshos-pilot","provider":"pilot-mics"},
  "setup.pilot.confirm": {"icon":"󰒃","label":"Confirmations","aliases":["safety"],"description":"When Pilot asks before it acts","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.confirm.always": {"icon":"󰒃","label":"Always Ask","description":"Before every change on the screen","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == always ]]","action":"eshos-pilot set confirm always || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.risky": {"icon":"󰒃","label":"Ask Before Risky Actions","description":"Before sending, buying, deleting, closing or running a command","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == risky ]]","action":"eshos-pilot set confirm risky || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.minimal": {"icon":"󰒃","label":"Ask Only Before Losing Work or Running Commands","description":"Minimal: the fewest questions","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == minimal ]]","action":"eshos-pilot set confirm minimal || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.never": {"icon":"󰒃","label":"Never Ask (Full Bypass)","description":"Runs commands, deletes, sends and buys without asking","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == never ]]","action":"eshos-pilot set confirm never || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.shortcuts": {"icon":"󰌌","label":"Shortcuts","description":"The keys that open and stop Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-shortcuts"},
  "setup.pilot.shortcuts.add": {"icon":"󰐕","label":"Record a New Shortcut","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys add || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"},
  "setup.pilot.shortcuts.reset": {"icon":"󰕌","label":"Back to Default Shortcuts","description":"Super + . and the AI key; stop with Super + Shift + .","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys reset && hyprctl reload || eshos-notification-send 'Could not reset the shortcuts'"},
  "setup.pilot.marker": {"icon":"󰓾","label":"Show Target on Screen","description":"Mark what is about to be clicked","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get show_target 2>/dev/null) == on ]]","action":"eshos-pilot set show_target toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.pictures": {"icon":"󰋩","label":"Let Pilot See Pictures","description":"When the model gets a picture of the window","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.pictures.always": {"icon":"󰋩","label":"Always","description":"With each request, and when the window changes","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == always ]]","action":"eshos-pilot set screen_pictures always"},
  "setup.pilot.pictures.needed": {"icon":"󰋩","label":"Only When Needed","description":"Only when the text is not enough","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == needed ]]","action":"eshos-pilot set screen_pictures needed"},
  "setup.pilot.pictures.never": {"icon":"󰋩","label":"Never","description":"Text only","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == never ]]","action":"eshos-pilot set screen_pictures never"},
  "setup.pilot.cursor": {"icon":"󰇀","label":"Cursor Speed","description":"How fast Pilot's cursor moves to what it clicks","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.cursor.slow": {"icon":"󰇀","label":"Slow","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == slow ]]","action":"eshos-pilot set cursor_speed slow"},
  "setup.pilot.cursor.normal": {"icon":"󰇀","label":"Normal","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == normal ]]","action":"eshos-pilot set cursor_speed normal"},
  "setup.pilot.cursor.fast": {"icon":"󰇀","label":"Fast","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == fast ]]","action":"eshos-pilot set cursor_speed fast"},
  "setup.pilot.cursor.off": {"icon":"󰇀","label":"Hidden","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == off ]]","action":"eshos-pilot set cursor_speed off"},
  "setup.pilot.agents": {"icon":"󰌘","label":"Agents","aliases":["mcp"],"description":"Which agents can use Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-agents"},
  "setup.pilot.agents.all": {"icon":"󰐕","label":"Connect All","when":"eshos-cmd-present eshos-pilot","action":"if e=$(eshos-pilot connect all 2>&1); then eshos-notification-send 'Pilot' \"$e\"; else eshos-notification-send 'Could not connect every agent' \"$e\"; fi"},
  "setup.pilot.agents.other": {"icon":"󰋼","label":"Other Agents","description":"Copy what to add to them","when":"eshos-cmd-present eshos-pilot","action":"wl-copy 'eshos-pilot mcp'; eshos-notification-send 'Copied: eshos-pilot mcp' 'Add an MCP server that runs this command'"},
  "setup.pilot.test": {"icon":"󰐊","label":"Test Pilot","when":"eshos-cmd-present eshos-pilot","action":"e=$(eshos-pilot test 2>&1) || eshos-pilot status --json | grep -q '\"running\":true' || eshos-notification-send 'Pilot test failed' \"$e\""},
  "setup.pilot.bench": {"icon":"󰓅","label":"Speed Test","description":"Time how fast Pilot reads and answers","when":"eshos-cmd-present eshos-pilot","action":"eshos-launch-floating-terminal-with-presentation 'eshos-pilot bench'"},
  "setup.pilot.status": {"icon":"󰋼","label":"Status","when":"eshos-cmd-present eshos-pilot","action":"eshos-notification-send 'Pilot status' \"$(eshos-pilot status 2>&1)\""},
  "setup.pilot.restart": {"icon":"󰜉","label":"Restart Pilot","when":"eshos-cmd-present eshos-pilot","action":"if e=$(eshos-pilot restart 2>&1); then eshos-notification-send 'Pilot restarted'; else eshos-notification-send 'Could not restart Pilot' \"$e\"; fi"},
  "setup.default": {"icon":"","label":"Defaults","aliases":["default","defaults"]},
  "setup.default.browser": {"icon":"","label":"Browser","title":"Default Browser"},
  "setup.default.browser.chromium": {"icon":"","label":"Chromium","checked":"[[ \"$(eshos-default-browser)\" == \"chromium\" ]]","action":"eshos-default-browser chromium"},
  "setup.default.browser.chrome": {"icon":"󰊯","label":"Chrome","checked":"[[ \"$(eshos-default-browser)\" == \"chrome\" ]]","action":"eshos-default-browser chrome"},
  "setup.default.browser.brave": {"icon":"󰖟","label":"Brave","checked":"[[ \"$(eshos-default-browser)\" == \"brave\" ]]","action":"eshos-default-browser brave"},
  "setup.default.browser.brave-origin": {"icon":"󰖟","label":"Brave Origin","checked":"[[ \"$(eshos-default-browser)\" == \"brave-origin\" ]]","action":"eshos-default-browser brave-origin"},
  "setup.default.browser.edge": {"icon":"󰇩","label":"Edge","checked":"[[ \"$(eshos-default-browser)\" == \"edge\" ]]","action":"eshos-default-browser edge"},
  "setup.default.browser.firefox": {"icon":"","label":"Firefox","checked":"[[ \"$(eshos-default-browser)\" == \"firefox\" ]]","action":"eshos-default-browser firefox"},
  "setup.default.browser.zen": {"icon":"󰖟","label":"Zen","checked":"[[ \"$(eshos-default-browser)\" == \"zen\" ]]","action":"eshos-default-browser zen"},
  "setup.default.browser.ladybird": {"icon":"󰠭","label":"Ladybird","checked":"[[ \"$(eshos-default-browser)\" == \"ladybird\" ]]","action":"eshos-default-browser ladybird"},
  "setup.default.terminal": {"icon":"","label":"Terminal","title":"Default Terminal"},
  "setup.default.terminal.alacritty": {"icon":"","label":"Alacritty","checked":"[[ \"$(eshos-default-terminal)\" == \"alacritty\" ]]","action":"eshos-default-terminal alacritty"},
  "setup.default.terminal.foot": {"icon":"","label":"Foot","checked":"[[ \"$(eshos-default-terminal)\" == \"foot\" ]]","action":"eshos-default-terminal foot"},
  "setup.default.terminal.ghostty": {"icon":"","label":"Ghostty","checked":"[[ \"$(eshos-default-terminal)\" == \"ghostty\" ]]","action":"eshos-default-terminal ghostty"},
  "setup.default.terminal.kitty": {"icon":"","label":"Kitty","checked":"[[ \"$(eshos-default-terminal)\" == \"kitty\" ]]","action":"eshos-default-terminal kitty"},
  "setup.default.editor": {"icon":"","label":"Editor","title":"Default Editor"},
  "setup.default.editor.neovim": {"icon":"","label":"Neovim","checked":"[[ \"$(eshos-default-editor)\" == \"nvim\" ]]","action":"eshos-default-editor nvim"},
  "setup.default.editor.vscode": {"icon":"","label":"VSCode","checked":"[[ \"$(eshos-default-editor)\" == \"code\" ]]","action":"eshos-default-editor code"},
  "setup.default.editor.cursor": {"icon":"","iconFont":"eshos","label":"Cursor","checked":"[[ \"$(eshos-default-editor)\" == \"cursor\" ]]","action":"eshos-default-editor cursor"},
  "setup.default.editor.zed": {"icon":"","label":"Zed","checked":"[[ \"$(eshos-default-editor)\" == \"zeditor\" ]]","action":"eshos-default-editor zed"},
  "setup.default.editor.sublime": {"icon":"","label":"Sublime Text","checked":"[[ \"$(eshos-default-editor)\" == \"subl\" ]]","action":"eshos-default-editor sublime_text"},
  "setup.default.editor.helix": {"icon":"","label":"Helix","checked":"[[ \"$(eshos-default-editor)\" == \"helix\" ]]","action":"eshos-default-editor helix"},
  "setup.default.editor.vim": {"icon":"","label":"Vim","checked":"[[ \"$(eshos-default-editor)\" == \"vim\" ]]","action":"eshos-default-editor vim"},
  "setup.default.editor.emacs": {"icon":" ","label":"Emacs","checked":"[[ \"$(eshos-default-editor)\" == \"emacs\" ]]","action":"eshos-default-editor emacs"},
  "setup.security": {"icon":"","label":"Security"},
  "setup.git": {"icon":"","label":"Git","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-git"},
  "setup.config": {"icon":"","label":"Config"},
  "setup.security.fingerprint": {"icon":"󰈷","label":"Fingerprint","when":"eshos-hw-fingerprint","action":"eshos-setup-security-fingerprint"},
  "setup.security.glance": {"icon":"󰱻","label":"Set Up Face Unlock (Glance)","aliases":["face","glance","enable face unlock"],"when":"! grep -q pam_glance /etc/pam.d/sudo","action":"eshos-setup-security-glance"},
  "setup.security.fido2": {"icon":"","label":"Fido2","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-fido2"},
  "setup.security.sshd": {"icon":"󰣀","label":"SSHD","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-sshd"},
  "setup.security.ssh-agent": {"icon":"󰣀","label":"SSH Agent","when":"! systemctl --user -q is-enabled gcr-ssh-agent.socket","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-ssh-agent"},
  "setup.security.sudoless-docker": {"icon":"󰡨","label":"Sudoless Docker","when":"eshos-sudo-docker --configured","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-sudoless-docker"},
  "setup.security.passwordless-sudo": {"icon":"󰟵","label":"Passwordless Sudo","action":"eshos-launch-floating-terminal-with-presentation eshos-sudo-passwordless"},
  "setup.security.passwordless-login": {"icon":"","label":"Passwordless Login","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-passwordless-login"},
  "setup.config.hyprland": {"icon":"","label":"Hyprland","action":"eshos-launch-editor \"$HOME/.config/hypr/hyprland.lua\""},
  "setup.config.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-launch-editor ~/.config/hypr/hyprsunset.conf && eshos-restart-hyprsunset"},
  "setup.config.xcompose": {"icon":"󰞅","label":"XCompose","action":"eshos-launch-editor ~/.XCompose && eshos-restart-xcompose"},
  "setup.keyboard": {"icon":"","label":"Keyboard"},
  "setup.keyboard.input-config": {"icon":"󰌌","label":"Input Configuration","description":"Edit keyboard, pointer and touchpad settings","action":"eshos-launch-editor ~/.config/hypr/input.lua"},
  "setup.keyboard.layouts": {"icon":"","label":"Keyboard Layouts","when":"test -f \"$ESHOS_PATH/default/input-methods/typing_setup.py\"","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-keyboard"},
  "setup.keyboard.input-methods": {"icon":"󰌌","label":"Input Methods","when":"test -f \"$ESHOS_PATH/default/input-methods/typing_setup.py\"","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-input"},
  "setup.keyboard.keybindings": {"icon":"","label":"Keybindings","when":"[[ -f ~/.config/hypr/bindings.lua ]]","action":"eshos-launch-editor \"$HOME/.config/hypr/bindings.lua\""},
  "setup.region": {"icon":"󰇧","label":"Region"},
  "setup.region.language": {"icon":"","label":"Language","provider":"languages"},
  "setup.region.formats": {"icon":"󰃰","label":"Formats","description":"How dates, times, numbers and units are written","action":"eshos-menu-region-formats"},
  "setup.region.timezone": {"icon":"","label":"Timezone","action":"eshos-menu-timezone"},
  "setup.network": {"icon":"󰛳","label":"Network","aliases":["network"]},
  "setup.network.dns": {"icon":"󰇖","label":"DNS","aliases":["dns"]},
  "setup.network.dns.dhcp": {"icon":"󰩟","label":"DHCP","checked":"[[ \"$(eshos-dns)\" == \"DHCP\" ]]","action":"eshos-dns DHCP"},
  "setup.network.dns.cloudflare": {"icon":"󰅟","label":"Cloudflare","when":"eshos-region-global","checked":"[[ \"$(eshos-dns)\" == \"Cloudflare\" ]]","action":"eshos-dns Cloudflare"},
  "setup.network.dns.google": {"icon":"󰊭","label":"Google","when":"eshos-region-global","checked":"[[ \"$(eshos-dns)\" == \"Google\" ]]","action":"eshos-dns Google"},
  "setup.network.dns.alidns": {"icon":"󰖟","label":"AliDNS","when":"eshos-region-cn","checked":"[[ \"$(eshos-dns)\" == \"AliDNS\" ]]","action":"eshos-dns AliDNS"},
  "setup.network.dns.custom": {"icon":"","label":"Custom","checked":"[[ \"$(eshos-dns)\" == \"Custom\" ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dns Custom'"},
  "setup.network.hostname": {"icon":"󰌢","label":"Hostname","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-hostname"},
  "setup.network.qr": {"icon":"󰐲","label":"QR Code","aliases":["wifi-qr"],"when":"eshos-network-wifi-connected","action":"eshos-shell shell summon eshos.wifiqr"},
  "install.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-install"},
  "install.aur": {"icon":"󰣇","label":"AUR","action":"eshos-launch-on-notch eshos-pkg-aur-install"},
  "install.ai": {"icon":"󱚤","label":"AI"},
  "install.cli": {"icon":"","label":"CLI"},
  "install.ai.desktop": {"icon":"󰍹","label":"Desktop"},
  "install.ai.cli": {"icon":"","label":"CLI"},
  "install.development": {"icon":"󰵮","label":"Development"},
  "install.editor": {"icon":"","label":"Editor"},
  "install.style": {"icon":"","label":"Style"},
  "install.style.theme": {"icon":"󰸌","label":"Theme","action":"eshos-launch-floating-terminal-with-presentation eshos-theme-install"},
  "install.style.background": {"icon":"","label":"Background","action":"eshos-theme-bg-install"},
  "install.style.icons": {"icon":"󰠱","label":"Icons","action":"eshos-launch-floating-terminal-with-presentation eshos-icons-install"},
  "install.style.font": {"icon":"","label":"Font"},
  "install.style.font.cascadia": {"icon":"","label":"Cascadia Mono","action":"eshos-install-font 'Cascadia Mono' ttf-cascadia-mono-nerd 'CaskaydiaMono Nerd Font'"},
  "install.style.font.meslo": {"icon":"","label":"Meslo LG Mono","action":"eshos-install-font 'Meslo LG Mono' ttf-meslo-nerd 'MesloLGL Nerd Font'"},
  "install.style.font.fira": {"icon":"","label":"Fira Code","action":"eshos-install-font 'Fira Code' ttf-firacode-nerd 'FiraCode Nerd Font'"},
  "install.style.font.victor": {"icon":"","label":"Victor Code","action":"eshos-install-font 'Victor Code' ttf-victor-mono-nerd 'VictorMono Nerd Font'"},
  "install.style.font.bitstream": {"icon":"","label":"Bitstream Vera Mono","action":"eshos-install-font 'Bitstream Vera Code' ttf-bitstream-vera-mono-nerd 'BitstromWera Nerd Font'"},
  "install.style.font.iosevka": {"icon":"","label":"Iosevka","action":"eshos-install-font Iosevka ttf-iosevka-nerd 'Iosevka Nerd Font Mono'"},
  "install.browser": {"icon":"","label":"Browser"},
  "install.terminal": {"icon":"","label":"Terminal"},
  "install.gaming": {"icon":"","label":"Gaming"},
  "install.gaming.steam": {"icon":"","label":"Steam","disabled":"eshos-pkg-present steam","action":"eshos-launch-floating-terminal-with-presentation eshos-install-gaming-steam"},
  "install.gaming.heroic": {"icon":"","label":"Heroic (Epic, GOG)","disabled":"eshos-pkg-present heroic-games-launcher-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install heroic-games-launcher-bin'"},
  "install.gaming.lutris": {"icon":"","label":"Lutris","disabled":"eshos-pkg-present lutris","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install lutris'"},
  "install.gaming.retroarch": {"icon":"","label":"RetroArch","disabled":"eshos-pkg-present retroarch","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install retroarch'"},
  "install.gaming.minecraft": {"icon":"","label":"Minecraft (Prism Launcher)","disabled":"eshos-pkg-present prismlauncher","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install prismlauncher'"},
  "install.browser.chromium": {"icon":"","label":"Chromium","disabled":"eshos-pkg-present chromium","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser chromium'"},
  "install.browser.chrome": {"icon":"","label":"Chrome","disabled":"eshos-pkg-present google-chrome","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser chrome'"},
  "install.browser.edge": {"icon":"󰇩","label":"Edge","when":"eshos-hw-x86","disabled":"eshos-pkg-present microsoft-edge-stable-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser edge'"},
  "install.browser.brave": {"icon":"","label":"Brave","disabled":"eshos-pkg-present brave-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser brave'"},
  "install.browser.brave-origin": {"icon":"","label":"Brave Origin","disabled":"eshos-pkg-present brave-origin-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser brave-origin'"},
  "install.browser.firefox": {"icon":"","label":"Firefox","disabled":"eshos-pkg-present firefox","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser firefox'"},
  "install.browser.zen": {"icon":"󰖟","label":"Zen","disabled":"eshos-pkg-present zen-browser-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser zen'"},
  "install.browser.ladybird": {"icon":"󰠭","label":"Ladybird","disabled":"eshos-pkg-present ladybird-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser ladybird'"},
  "install.editor.vscode": {"icon":"","label":"VSCode","disabled":"eshos-pkg-present visual-studio-code-bin","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-vscode"},
  "install.editor.cursor": {"icon":"","iconFont":"eshos","label":"Cursor","when":"eshos-region-global","disabled":"eshos-pkg-present cursor-bin","action":"eshos-install-and-launch Cursor cursor-bin cursor"},
  "install.editor.zed": {"icon":"","label":"Zed","disabled":"eshos-pkg-present zed","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-zed"},
  "install.editor.sublime": {"icon":"","label":"Sublime Text","disabled":"eshos-pkg-present sublime-text-4","action":"eshos-install-and-launch 'Sublime Text' sublime-text-4 sublime_text"},
  "install.editor.helix": {"icon":"","label":"Helix","disabled":"eshos-pkg-present helix","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-helix"},
  "install.editor.vim": {"icon":"","label":"Vim","disabled":"eshos-pkg-present vim","action":"eshos-install-app Vim vim"},
  "install.editor.emacs": {"icon":" ","label":"Emacs","disabled":"eshos-pkg-present emacs-wayland","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-emacs"},
  "install.terminal.alacritty": {"icon":"","label":"Alacritty","disabled":"eshos-pkg-present alacritty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal alacritty'"},
  "install.terminal.foot": {"icon":"","label":"Foot","disabled":"eshos-pkg-present foot","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal foot'"},
  "install.terminal.ghostty": {"icon":"","label":"Ghostty","disabled":"eshos-pkg-present ghostty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal ghostty'"},
  "install.terminal.kitty": {"icon":"","label":"Kitty","disabled":"eshos-pkg-present kitty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal kitty'"},
  "install.ai.desktop.amp": {"icon":"","iconFont":"eshos","label":"Amp Desktop","disabled":"eshos-pkg-present amp-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install amp-desktop-bin'"},
  "install.ai.desktop.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity Desktop","disabled":"eshos-pkg-present antigravity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install antigravity'"},
  "install.ai.desktop.chatgpt": {"icon":"","iconFont":"eshos","label":"ChatGPT Desktop","disabled":"eshos-pkg-present chatgpt-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install chatgpt-desktop'"},
  "install.ai.desktop.claude": {"icon":"","iconFont":"eshos","label":"Claude Desktop","disabled":"eshos-pkg-present claude-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install claude-desktop'"},
  "install.ai.desktop.grok-bot": {"icon":"","iconFont":"eshos","label":"Grok Bot","disabled":"eshos-pkg-present grok-bot-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install grok-bot-bin'"},
  "install.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","disabled":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install herdr-app-bin'"},
  "install.ai.desktop.hermes": {"icon":"","iconFont":"eshos","label":"Hermes Desktop","disabled":"eshos-pkg-present hermes-agent-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install hermes-agent-desktop-bin'"},
  "install.ai.desktop.lm-studio": {"icon":"","iconFont":"eshos","label":"LM Studio","disabled":"eshos-pkg-present lmstudio-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install lmstudio-bin'"},
  "install.ai.cli.claude": {"icon":"","iconFont":"eshos","label":"Claude Code","disabled":"eshos-pkg-present claude-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install claude-code'"},
  "install.ai.cli.codex": {"icon":"","iconFont":"eshos","label":"Codex","disabled":"eshos-pkg-present openai-codex","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install openai-codex'"},
  "install.ai.cli.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode","disabled":"eshos-pkg-present opencode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install opencode'"},
  "install.ai.cli.amp": {"icon":"","iconFont":"eshos","label":"Amp","disabled":"eshos-pkg-present ampcode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install ampcode'"},
  "install.ai.cli.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity","disabled":"eshos-pkg-present antigravity-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install antigravity-cli'"},
  "install.ai.cli.copilot": {"icon":"","label":"GitHub Copilot","disabled":"eshos-pkg-present github-copilot-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install github-copilot-cli'"},
  "install.ai.cli.crush": {"icon":"","iconFont":"eshos","label":"Crush","disabled":"eshos-pkg-present crush-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install crush-bin'"},
  "install.ai.cli.cursor": {"icon":"","iconFont":"eshos","label":"Cursor CLI","disabled":"eshos-pkg-present cursor-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install cursor-cli'"},
  "install.ai.cli.deepseek": {"icon":"","iconFont":"eshos","label":"DeepSeek Harness","disabled":"eshos-pkg-present deepseek-harness-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install deepseek-harness-bin'"},
  "install.ai.cli.devin": {"icon":"","iconFont":"eshos","label":"Devin","disabled":"eshos-pkg-present devin-cli-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install devin-cli-bin'"},
  "install.ai.cli.e3code": {"icon":"","iconFont":"eshos","label":"E3 Code","disabled":"command -v e3code || [[ -x ~/.local/bin/e3code ]]","action":"xdg-terminal-exec --app-id=org.eshos.terminal --title=eshOS -e bash -c 'eshos-show-logo; curl -fsSL https://get.eshayat.com/e3code/scripts/install.sh | sh; eshos-show-done $?'"},
  "install.ai.cli.freebuff": {"icon":"","iconFont":"eshos","label":"Freebuff","disabled":"eshos-pkg-present freebuff-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install freebuff-bin'"},
  "install.ai.cli.grok": {"icon":"","iconFont":"eshos","label":"Grok Build","disabled":"eshos-pkg-present grok-build-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install grok-build-bin'"},
  "install.ai.cli.kilo": {"icon":"","iconFont":"eshos","label":"Kilo","disabled":"eshos-pkg-present kilo-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install kilo-bin'"},
  "install.ai.cli.kimi": {"icon":"","iconFont":"eshos","label":"Kimi Code","disabled":"eshos-pkg-present kimi-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install kimi-code'"},
  "install.ai.cli.minimax": {"icon":"","iconFont":"eshos","label":"MiniMax Code","disabled":"eshos-pkg-present minimax-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install minimax-code'"},
  "install.ai.cli.muse": {"icon":"","iconFont":"eshos","label":"Muse Code","disabled":"eshos-pkg-present muse-code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install muse-code-bin'"},
  "install.ai.cli.oh-my-pi": {"icon":"","iconFont":"eshos","label":"Oh My Pi","disabled":"eshos-pkg-present oh-my-pi","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install oh-my-pi'"},
  "install.ai.cli.qwen": {"icon":"","iconFont":"eshos","label":"Qwen Code","disabled":"eshos-pkg-present qwen-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install qwen-code'"},
  "install.ai.cli.ollama": {"icon":"","iconFont":"eshos","label":"Ollama","disabled":"eshos-pkg-present ollama","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install ollama'"},
  "install.cli.cloudflare": {"icon":"󰅟","label":"Cloudflare","disabled":"eshos-pkg-present wrangler","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install wrangler'"},
  "install.cli.github": {"icon":"","label":"GitHub","disabled":"eshos-pkg-present github-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install github-cli'"},
  "install.cli.hunk": {"icon":"","label":"Hunk","disabled":"eshos-pkg-present hunk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install hunk'"},
  "install.ai.desktop.openclaw": {"icon":"","iconFont":"eshos","label":"OpenClaw","disabled":"eshos-pkg-present openclaw","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install openclaw'"},
  "install.ai.desktop.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode Desktop","disabled":"eshos-pkg-present opencode-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install opencode-desktop'"},
  "install.ai.desktop.perplexity": {"icon":"","iconFont":"eshos","label":"Perplexity","disabled":"eshos-pkg-present perplexity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install perplexity'"},
  "install.ai.desktop.t3-code": {"icon":"","iconFont":"eshos","label":"T3 Code","disabled":"eshos-pkg-present t3code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install t3code-bin'"},
  "install.development.rails": {"icon":"󰫏","label":"Ruby on Rails","disabled":"eshos-pkg-present ruby","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install rails'"},
  "install.development.docker-dbs": {"icon":"","label":"Docker DB","action":"eshos-launch-floating-terminal-with-presentation eshos-install-docker-dbs"},
  "install.development.javascript": {"icon":"","label":"JavaScript"},
  "install.development.go": {"icon":"","label":"Go","disabled":"eshos-pkg-present go","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install go'"},
  "install.development.php": {"icon":"","label":"PHP"},
  "install.development.python": {"icon":"","label":"Python","disabled":"eshos-pkg-present python-pip","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install python'"},
  "install.development.elixir": {"icon":"","label":"Elixir"},
  "install.development.zig": {"icon":"","label":"Zig","disabled":"eshos-pkg-present zig","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install zig'"},
  "install.development.rust": {"icon":"","label":"Rust","disabled":"eshos-pkg-present rustup","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install rust'"},
  "install.development.java": {"icon":"","label":"Java","disabled":"eshos-pkg-present jdk-openjdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install java'"},
  "install.development.dotnet": {"icon":"","label":".NET","disabled":"eshos-pkg-present dotnet-sdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install dotnet'"},
  "install.development.ocaml": {"icon":"","label":"OCaml","disabled":"eshos-pkg-present opam","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install ocaml'"},
  "install.development.clojure": {"icon":"","label":"Clojure","disabled":"eshos-pkg-present clojure","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install clojure'"},
  "install.development.scala": {"icon":"","label":"Scala","disabled":"eshos-pkg-present scala-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install scala'"},
  "install.development.javascript.node": {"icon":"","label":"Node.js","disabled":"eshos-pkg-present nodejs","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install node'"},
  "install.development.javascript.bun": {"icon":"","label":"Bun","disabled":"eshos-pkg-present bun","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install bun'"},
  "install.development.javascript.deno": {"icon":"","label":"Deno","disabled":"eshos-pkg-present deno","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install deno'"},
  "install.development.php.php": {"icon":"","label":"PHP","disabled":"eshos-pkg-present php","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install php'"},
  "install.development.php.laravel": {"icon":"","label":"Laravel","disabled":"[[ -x $HOME/.config/composer/vendor/bin/laravel ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install laravel'"},
  "install.development.php.symfony": {"icon":"","label":"Symfony","disabled":"eshos-pkg-present symfony-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install symfony'"},
  "install.development.elixir.elixir": {"icon":"","label":"Elixir","disabled":"eshos-pkg-present elixir","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install elixir'"},
  "install.development.elixir.phoenix": {"icon":"","label":"Phoenix","disabled":"compgen -G \"$HOME/.mix/archives/phx_new*\"","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install phoenix'"},
  "remove.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-remove"},
  "remove.ai": {"icon":"󱚤","label":"AI","title":"Remove"},
  "remove.cli": {"icon":"","label":"CLI","title":"Remove"},
  "remove.ai.desktop": {"icon":"󰍹","label":"Desktop","title":"Remove"},
  "remove.ai.cli": {"icon":"","label":"CLI","title":"Remove"},
  "remove.development": {"icon":"󰵮","label":"Development","title":"Remove"},
  "remove.theme": {"icon":"󰸌","label":"Theme","action":"eshos-theme-remove"},
  "remove.icons": {"icon":"󰠱","label":"Icons","action":"eshos-icons-remove"},
  "remove.browser": {"icon":"","label":"Browser","title":"Remove"},
  "remove.security": {"icon":"","label":"Security","title":"Remove"},
  "remove.security.fingerprint": {"icon":"󰈷","label":"Fingerprint","when":"eshos-pkg-present fprintd","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-fingerprint"},
  "remove.security.glance": {"icon":"󰱻","label":"Turn Off Face Unlock (Glance)","aliases":["face","glance","disable face unlock"],"when":"grep -q pam_glance /etc/pam.d/sudo","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-security-glance --keep-enrollment'"},
  "remove.security.fido2": {"icon":"","label":"Fido2","when":"eshos-pkg-present pam-u2f","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-fido2"},
  "remove.security.sshd": {"icon":"󰣀","label":"SSHD","when":"systemctl is-enabled --quiet sshd","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-sshd"},
  "remove.security.sudoless-docker": {"icon":"󰡨","label":"Sudoless Docker","when":"! eshos-sudo-docker --configured","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-sudoless-docker"},
  "remove.ai.desktop.hermes": {"icon":"","iconFont":"eshos","label":"Hermes Desktop","when":"eshos-pkg-present hermes-agent-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove hermes-agent-desktop-bin'"},
  "remove.browser.chromium": {"icon":"","label":"Chromium","when":"eshos-pkg-present chromium","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser chromium'"},
  "remove.browser.chrome": {"icon":"","label":"Chrome","when":"eshos-pkg-present google-chrome","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser chrome'"},
  "remove.browser.edge": {"icon":"󰇩","label":"Edge","when":"eshos-pkg-present microsoft-edge-stable-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser edge'"},
  "remove.browser.brave": {"icon":"","label":"Brave","when":"eshos-pkg-present brave-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser brave'"},
  "remove.browser.brave-origin": {"icon":"","label":"Brave Origin","when":"eshos-pkg-present brave-origin-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser brave-origin'"},
  "remove.browser.firefox": {"icon":"","label":"Firefox","when":"eshos-pkg-present firefox","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser firefox'"},
  "remove.browser.zen": {"icon":"","label":"Zen","when":"eshos-pkg-present zen-browser-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser zen'"},
  "remove.browser.ladybird": {"icon":"󰠭","label":"Ladybird","when":"eshos-pkg-present ladybird-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser ladybird'"},
  "remove.ai.desktop.amp": {"icon":"","iconFont":"eshos","label":"Amp Desktop","when":"eshos-pkg-present amp-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove amp-desktop-bin'"},
  "remove.ai.desktop.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity Desktop","when":"eshos-pkg-present antigravity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove antigravity'"},
  "remove.ai.desktop.chatgpt": {"icon":"","iconFont":"eshos","label":"ChatGPT Desktop","when":"eshos-pkg-present chatgpt-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove chatgpt-desktop'"},
  "remove.ai.desktop.claude": {"icon":"","iconFont":"eshos","label":"Claude Desktop","when":"eshos-pkg-present claude-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove claude-desktop'"},
  "remove.ai.desktop.grok-bot": {"icon":"","iconFont":"eshos","label":"Grok Bot","when":"eshos-pkg-present grok-bot-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove grok-bot-bin'"},
  "remove.ai.desktop.lm-studio": {"icon":"","iconFont":"eshos","label":"LM Studio","when":"eshos-pkg-present lmstudio-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove lmstudio-bin'"},
  "remove.ai.cli.claude": {"icon":"","iconFont":"eshos","label":"Claude Code","when":"eshos-pkg-present claude-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove claude-code'"},
  "remove.ai.cli.codex": {"icon":"","iconFont":"eshos","label":"Codex","when":"eshos-pkg-present openai-codex","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove openai-codex'"},
  "remove.ai.cli.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode","when":"eshos-pkg-present opencode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove opencode'"},
  "remove.ai.cli.amp": {"icon":"","iconFont":"eshos","label":"Amp","when":"eshos-pkg-present ampcode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove ampcode'"},
  "remove.ai.cli.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity","when":"eshos-pkg-present antigravity-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove antigravity-cli'"},
  "remove.ai.cli.copilot": {"icon":"","label":"GitHub Copilot","when":"eshos-pkg-present github-copilot-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove github-copilot-cli'"},
  "remove.ai.cli.crush": {"icon":"","iconFont":"eshos","label":"Crush","when":"eshos-pkg-present crush-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove crush-bin'"},
  "remove.ai.cli.cursor": {"icon":"","iconFont":"eshos","label":"Cursor CLI","when":"eshos-pkg-present cursor-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove cursor-cli'"},
  "remove.ai.cli.deepseek": {"icon":"","iconFont":"eshos","label":"DeepSeek Harness","when":"eshos-pkg-present deepseek-harness-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove deepseek-harness-bin'"},
  "remove.ai.cli.devin": {"icon":"","iconFont":"eshos","label":"Devin","when":"eshos-pkg-present devin-cli-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove devin-cli-bin'"},
  "remove.ai.cli.freebuff": {"icon":"","iconFont":"eshos","label":"Freebuff","when":"eshos-pkg-present freebuff-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove freebuff-bin'"},
  "remove.ai.cli.grok": {"icon":"","iconFont":"eshos","label":"Grok Build","when":"eshos-pkg-present grok-build-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove grok-build-bin'"},
  "remove.ai.cli.kilo": {"icon":"","iconFont":"eshos","label":"Kilo","when":"eshos-pkg-present kilo-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove kilo-bin'"},
  "remove.ai.cli.kimi": {"icon":"","iconFont":"eshos","label":"Kimi Code","when":"eshos-pkg-present kimi-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove kimi-code'"},
  "remove.ai.cli.minimax": {"icon":"","iconFont":"eshos","label":"MiniMax Code","when":"eshos-pkg-present minimax-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove minimax-code'"},
  "remove.ai.cli.muse": {"icon":"","iconFont":"eshos","label":"Muse Code","when":"eshos-pkg-present muse-code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove muse-code-bin'"},
  "remove.ai.cli.oh-my-pi": {"icon":"","iconFont":"eshos","label":"Oh My Pi","when":"eshos-pkg-present oh-my-pi","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove oh-my-pi'"},
  "remove.ai.cli.qwen": {"icon":"","iconFont":"eshos","label":"Qwen Code","when":"eshos-pkg-present qwen-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove qwen-code'"},
  "remove.ai.cli.ollama": {"icon":"","iconFont":"eshos","label":"Ollama","when":"eshos-pkg-present ollama","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove ollama'"},
  "remove.cli.cloudflare": {"icon":"󰅟","label":"Cloudflare","when":"eshos-pkg-present wrangler","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove wrangler'"},
  "remove.cli.github": {"icon":"","label":"GitHub","when":"eshos-pkg-present github-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove github-cli'"},
  "remove.cli.hunk": {"icon":"","label":"Hunk","when":"eshos-pkg-present hunk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove hunk'"},
  "remove.ai.desktop.openclaw": {"icon":"","iconFont":"eshos","label":"OpenClaw","when":"eshos-pkg-present openclaw","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove openclaw'"},
  "remove.ai.desktop.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode Desktop","when":"eshos-pkg-present opencode-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove opencode-desktop'"},
  "remove.ai.desktop.perplexity": {"icon":"","iconFont":"eshos","label":"Perplexity","when":"eshos-pkg-present perplexity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove perplexity'"},
  "remove.ai.desktop.t3-code": {"icon":"","iconFont":"eshos","label":"T3 Code","when":"eshos-pkg-present t3code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove t3code-bin'"},
  "remove.development.rails": {"icon":"󰫏","label":"Ruby on Rails","when":"eshos-pkg-present ruby","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove rails'"},
  "remove.development.javascript": {"icon":"","label":"JavaScript","title":"Remove"},
  "remove.development.go": {"icon":"","label":"Go","when":"eshos-pkg-present go","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove go'"},
  "remove.development.php": {"icon":"","label":"PHP","title":"Remove"},
  "remove.development.python": {"icon":"","label":"Python","when":"eshos-pkg-present python-pip","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove python'"},
  "remove.development.elixir": {"icon":"","label":"Elixir","title":"Remove"},
  "remove.development.zig": {"icon":"","label":"Zig","when":"eshos-pkg-present zig","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove zig'"},
  "remove.development.rust": {"icon":"","label":"Rust","when":"eshos-pkg-present rustup","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove rust'"},
  "remove.development.java": {"icon":"","label":"Java","when":"eshos-pkg-present jdk-openjdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove java'"},
  "remove.development.dotnet": {"icon":"","label":".NET","when":"eshos-pkg-present dotnet-sdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove dotnet'"},
  "remove.development.ocaml": {"icon":"","label":"OCaml","when":"eshos-pkg-present opam","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove ocaml'"},
  "remove.development.clojure": {"icon":"","label":"Clojure","when":"eshos-pkg-present clojure","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove clojure'"},
  "remove.development.scala": {"icon":"","label":"Scala","when":"eshos-pkg-present scala-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove scala'"},
  "remove.development.javascript.node": {"icon":"","label":"Node.js","when":"eshos-pkg-present nodejs","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove node'"},
  "remove.development.javascript.bun": {"icon":"","label":"Bun","when":"eshos-pkg-present bun","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove bun'"},
  "remove.development.javascript.deno": {"icon":"","label":"Deno","when":"eshos-pkg-present deno","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove deno'"},
  "remove.development.php.php": {"icon":"","label":"PHP","when":"eshos-pkg-present php","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove php'"},
  "remove.development.php.laravel": {"icon":"","label":"Laravel","when":"[[ -x $HOME/.config/composer/vendor/bin/laravel ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove laravel'"},
  "remove.development.php.symfony": {"icon":"","label":"Symfony","when":"eshos-pkg-present symfony-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove symfony'"},
  "remove.development.elixir.elixir": {"icon":"","label":"Elixir","when":"eshos-pkg-present elixir","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove elixir'"},
  "remove.development.elixir.phoenix": {"icon":"","label":"Phoenix","when":"compgen -G \"$HOME/.mix/archives/phx_new*\"","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove phoenix'"},
  "update.eshos": {"icon":"","iconFont":"eshos","label":"System","action":"eshos-launch-floating-terminal-with-presentation eshos-update"},
  "update.kernel": {"icon":"","label":"Kernel","when":"(( $(eshos-kernel list | wc -l) > 1 ))","provider":"kernels"},
  "update.config": {"icon":"","label":"Config","title":"Reset to default"},
  "update.themes": {"icon":"󰸌","label":"Extra Themes","when":"eshos-theme-extras","action":"eshos-launch-floating-terminal-with-presentation eshos-theme-update"},
  "update.icons": {"icon":"󰠱","label":"Extra Icons","when":"eshos-icons-extras","action":"eshos-launch-floating-terminal-with-presentation eshos-icons-update"},
  "update.process": {"icon":"","label":"Process","title":"Restart"},
  "update.hardware": {"icon":"󰇅","label":"Hardware","title":"Restart"},
  "update.firmware": {"icon":"","label":"Firmware","action":"eshos-launch-floating-terminal-with-presentation eshos-update-firmware"},
  "update.password": {"icon":"","label":"Password","action":"eshos-launch-floating-terminal-with-presentation 'eshos-drive-password --login'"},
  "update.time": {"icon":"","label":"Time","action":"eshos-launch-floating-terminal-with-presentation eshos-update-time"},
  "update.process.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-restart-hyprsunset"},
  "update.process.shell": {"icon":"󰍜","label":"Shell","action":"eshos-restart-shell"},
  "update.config.hyprland": {"icon":"","label":"Hyprland","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-hyprland"},
  "update.config.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-hyprsunset"},
  "update.config.tmux": {"icon":"","label":"Tmux","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-tmux"},
  "update.config.shell": {"icon":"󰍜","label":"Shell","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-shell"},
  "update.hardware.audio": {"icon":"","label":"Audio","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-audio"},
  "update.hardware.wifi": {"icon":"󱚾","label":"Wi-Fi","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-wifi"},
  "update.hardware.bluetooth": {"icon":"󰂯","label":"Bluetooth","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-bluetooth"},
  "update.hardware.trackpad": {"icon":"󰟸","label":"Trackpad","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-trackpad"},
  "remove.security.ssh-agent": {"icon":"󰣀","label":"SSH Agent","when":"systemctl --user -q is-enabled gcr-ssh-agent.socket","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-service-ssh-agent"},
  "trigger.recall": {"icon":"󰁯","label":"Restore Last Desktop","when":"eshos-desktop-recall enabled","action":"eshos-desktop-recall restore"},
  "trigger.agents": {"icon":"󰚩","label":"Agent Center","aliases":["agents","claude","codex","opencode","sessions"],"action":"eshos-shell guilhermerisu.island show agent-center"},
  "trigger.tailscale": {"icon":"󰌷","label":"Tailscale","aliases":["tailscale","tailnet","devices","vpn"],"action":"eshos-shell guilhermerisu.island show tailscale"},
  "remove.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","when":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove herdr-app-bin'"},
  "urls.add": {"icon":"+","label":"Add shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut add'"},
  "urls.remove": {"icon":"-","label":"Remove shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut remove'"},
  "urls.edit": {"icon":"󰄟","label":"Edit shortcuts file","action":"eshos-launch-editor ~/.config/eshos/url-shortcuts.json"}
}
ESHOS_FILE

# source: desktop/default/hypr/autostart.lua
put 644 /usr/share/eshos/default/hypr/autostart.lua <<'ESHOS_FILE'
hl.on("hyprland.start", function()
  -- Slow app launch fix -- set systemd and D-Bus activation vars before
  -- starting session services.
  hl.exec_cmd("systemctl --user import-environment $(env | cut -d'=' -f 1)")
  hl.exec_cmd("dbus-update-activation-environment --systemd --all")

  hl.exec_cmd("eshos-omarchy-compat")
  hl.exec_cmd("eshos-launch-shell")
  hl.exec_cmd("eshos-first-session")
  hl.exec_cmd("eshos-desktop-recall session")
  hl.exec_cmd("eshos-powerprofiles-init")
  hl.exec_cmd("eshos-hyprland-software-rendering")
  hl.exec_cmd(o.launch("eshos-hyprland-monitor-watch"))
  hl.exec_cmd(o.launch("udiskie --automount --no-notify --no-tray"))

  -- Run post-boot hooks after startup config has loaded.
  hl.exec_cmd("sleep 2 && eshos-hook post-boot")
end)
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
    { id: "agents", name: "Agents", icon: "󰚩", color: "#5e5ce6", default: true, source: "agents/AgentsAddon.qml",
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
  // Agent Center: `show agent-center`, or a click on the pill.
  views: [{ name: "agent-center", width: 520, component: centerView }]
  function pillClicked() { host.view = "agent-center" }
  Component {
    id: centerView
    AgentCenterView { agents: agentsAddon; host: agentsAddon.host; active: agentsAddon.host.view === "agent-center" }
  }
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
            if kind in ("session_meta", "turn_context") and isinstance(payload, dict) and payload.get("cwd"):
                self.folder = os.path.basename(payload["cwd"])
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
MAX_SESSIONS = 12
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
        self.folder = ""       # where it works, to tell sessions apart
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
        if entry.get("cwd"):
            self.folder = os.path.basename(entry["cwd"])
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
        return {"id": self.id, "state": self.state, "startedAt": self.started, "doneAt": self.done_at,
                "title": self.folder}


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
                    sent = json.load(handle)
                machine = os.path.basename(path)[len("from-"):]
                found += [dict(s, machine=machine, answers=sent.get("answers") is True) for s in sent["sessions"]]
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
import re
import time
import urllib.request

POLL = 1  # seconds between questions to the server


def client():
    """A function calling OpenCode's server: call(path) reads, call(path, body) posts."""
    state = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    with open(os.path.join(state, "opencode", "service.json")) as handle:
        service = json.load(handle)
    key = base64.b64encode(("opencode:" + service["password"]).encode()).decode()

    def call(path, body=None):
        headers = {"Authorization": "Basic " + key}
        if body is not None:
            headers["Content-Type"] = "application/json"
            body = json.dumps(body).encode()
        request = urllib.request.Request(service["url"] + path, data=body, headers=headers)
        with urllib.request.urlopen(request, timeout=3) as reply:
            raw = reply.read()
        if body is None:
            return json.loads(raw)["data"]

    return call


# Longer than this, a request can't be read in full on the island, so it can
# only be allowed in OpenCode itself.
READABLE = 90


def question(forms, permissions):
    """What a session is waiting on, with the answers the island may give."""
    if permissions:
        item = permissions[0]
        detail = " ".join([item.get("action", "")] + list(item.get("resources") or []))
        options = [{"label": "Reject", "value": "reject"}]
        if len(detail) <= READABLE and "\n" not in detail:
            options.insert(0, {"label": "Allow once", "value": "once"})
        return {"id": item["id"], "kind": "permission", "title": detail[:READABLE], "options": options}
    item = forms[0]
    fields = [f for f in item.get("fields") or [] if not f.get("hidden")]
    title, options = item.get("title") or "", []
    if len(fields) == 1 and not fields[0].get("when"):
        field = fields[0]
        title = field.get("description") or field.get("title") or title
        if field.get("type") == "boolean":
            options = [{"label": "Yes", "value": True}, {"label": "No", "value": False}]
        elif field.get("type") == "string":
            options = [{"label": o["label"], "value": o["value"]} for o in field.get("options") or []]
    return {"id": item["id"], "kind": "form", "title": title, "options": options}


def reply(session, ask, value):
    """Answers a question that is still open, with one of the offered answers."""
    if not re.fullmatch(r"ses_[A-Za-z0-9]+", session):
        raise ValueError("Not a session")
    call = client()
    path = "/api/session/" + session
    forms, permissions = call(path + "/form"), call(path + "/permission")
    if not (forms or permissions):
        raise ValueError("That question is no longer open")
    now = question(forms, permissions)
    if now["id"] != ask or not any(type(o["value"]) is type(value) and o["value"] == value for o in now["options"]):
        raise ValueError("That question is no longer open")
    if now["kind"] == "permission":
        call(path + "/permission/" + ask + "/reply", {"decision": value})
    else:
        field = [f for f in forms[0]["fields"] if not f.get("hidden")][0]
        call(path + "/form/" + ask + "/reply", {"answer": {field["key"]: value}})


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
        get = client()

        found = {}
        for session in get("/api/session/active"):
            path = "/api/session/" + session
            info = get(path)
            forms, permissions = get(path + "/form"), get(path + "/permission")
            asking = bool(forms or permissions)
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
                              "agent": "opencode", "updated": stamp, "title": info.get("title") or ""}
            if asking:
                found[session]["ask"] = question(forms, permissions)
        return found
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/tailscale/TailscaleView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/tailscale/TailscaleView.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"

// Your tailnet: every device with its name, IP, system and whether it is
// online. Enter or a click copies the device's IP, → copies its MagicDNS
// name. Type to filter by name, IP or system. Refreshes while open.
ListPicker {
  id: ts
  placeholder: "Search devices · Ctrl+S send clipboard · Ctrl+G get"
  emptyText: statusError !== "" ? statusError : (loaded ? "No devices match" : "Asking Tailscale…")
  rowHeight: 52
  visibleRows: 7
  items: rows
  onChosen: function(entry) { copy(entry, false) }
  onKeyFilter: function(event) {
    if (event.modifiers === Qt.ControlModifier && selected && (event.key === Qt.Key_S || event.key === Qt.Key_G)) {
      event.accepted = true
      transfer(selected, event.key === Qt.Key_S ? "send" : "fetch")
      return
    }
    if (event.key === Qt.Key_Right && query === "" && selected) { copy(selected, true); event.accepted = true }
  }
  onActiveChanged: { if (active) refresh() }

  property var devices: []
  property bool loaded: false
  property string statusError: ""

  Timer { interval: 5000; repeat: true; running: ts.active; onTriggered: ts.refresh() }
  Process {
    id: statusProc
    command: ["tailscale", "status", "--json"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: ts.parse(text) }
    stderr: StdioCollector { id: statusErr; waitForEnd: true }
  }
  function refresh() { if (!statusProc.running) statusProc.running = true }

  function ago(iso) {
    var t = Date.parse(iso)
    if (!t || t < 86400000) return ""
    var s = Math.max(0, (Date.now() - t) / 1000)
    if (s < 90) return "just now"
    if (s < 5400) return Math.round(s / 60) + "m ago"
    if (s < 129600) return Math.round(s / 3600) + "h ago"
    return Math.round(s / 86400) + "d ago"
  }
  function parse(raw) {
    var data
    try { data = JSON.parse(raw) } catch (e) {
      statusError = String(statusErr.text || "").trim() || "Tailscale isn't running"
      devices = []; loaded = true; return
    }
    if (data.BackendState && data.BackendState !== "Running") {
      statusError = "Tailscale is " + String(data.BackendState).toLowerCase()
      devices = []; loaded = true; return
    }
    statusError = ""
    var list = []
    function add(p, self) {
      var ips = p.TailscaleIPs || []
      var v4 = ips.filter(function(a) { return a.indexOf(":") < 0 })[0] || ips[0] || ""
      var dns = String(p.DNSName || "").replace(/\.$/, "")
      list.push({ name: String(p.HostName || dns), dns: dns, ip: v4, ips: ips, os: String(p.OS || ""),
        online: !!p.Online || self, self: self, exit: !!p.ExitNode, seen: ago(p.LastSeen) })
    }
    if (data.Self) add(data.Self, true)
    var peers = data.Peer || {}
    Object.keys(peers).forEach(function(k) { add(peers[k], false) })
    list.sort(function(a, b) {
      if (a.self !== b.self) return a.self ? -1 : 1
      if (a.online !== b.online) return a.online ? -1 : 1
      return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
    })
    devices = list
    loaded = true
  }

  readonly property var rows: {
    var q = query.trim().toLowerCase()
    return devices.filter(function(d) {
      return !q || (d.name + " " + d.dns + " " + d.ip + " " + d.os).toLowerCase().indexOf(q) >= 0
    }).map(function(d) {
      var detail = d.ip + "  ·  " + d.os + (d.self ? "  ·  this device" : d.online ? "" : (d.seen ? "  ·  seen " + d.seen : "  ·  offline"))
      if (d.exit) detail += "  ·  exit node"
      return { key: d.dns || d.name, label: d.name, detail: detail, online: d.online, ip: d.ip, dns: d.dns, self: d.self }
    })
  }

  Process { id: copier }
  property string transferResult: ""
  function transfer(row, mode) {
    if (!row.online || row.self || clip.running) return
    transferResult = mode === "send" ? "Clipboard sent to " : "Clipboard copied from "
    transferResult += row.label
    clip.command = ["eshos-universal-clipboard", mode, row.ip]
    clip.running = true
  }
  Process {
    id: clip
    onExited: function(code) {
      if (!ts.active) return
      ts.host.view = "rest"
      ts.host.showFeedback(code === 0 ? ts.transferResult : "Transfer failed · check SSH and clipboard", 2800, "system")
    }
  }
  function copy(row, name) {
    if (!row) return
    var value = name ? row.dns : row.ip
    if (!value) return
    copier.command = ["bash", "-c", "printf '%s' \"$1\" | wl-copy", "--", value]
    copier.startDetached()
    host.view = "rest"
    host.showFeedback("Copied " + value, 1800, "system")
  }

  row: Component {
    Item {
      id: tsRow
      property var entry: ({})
      property bool selected: false
      Rectangle {
        id: dot
        anchors.left: parent.left
        anchors.leftMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 10; height: 10; radius: 5
        color: tsRow.entry.online ? "#34c759" : ts.host.theme.muted
        opacity: tsRow.entry.online ? 1 : 0.5
      }
      Column {
        anchors.left: dot.right
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text {
          width: parent.width
          text: String(tsRow.entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: tsRow.entry.online ? ts.host.theme.text : ts.host.theme.muted
          font.family: ts.host.theme.textFontFamily
          font.pixelSize: ts.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          text: String(tsRow.entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: ts.host.theme.muted
          font.family: ts.host.theme.textFontFamily
          font.pixelSize: ts.host.theme.size.subheadline
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/NotificationPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/NotificationPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Window
import Quickshell.Widgets

// Dynamic Island–style notification pill: the notification's image or app
// icon in a rounded tile, with the title and one line of body beside it.
// Styled like an iOS banner: the title with the time beside it, and the body
// below. A notification with buttons (Open, Edit…) grows a row of them under
// that, and one in an app's stack says how many there are.
IslandPill {
  id: pill
  // The island rectangle; the app tile sizes itself from its height.
  required property Item shape
  // While you type a reply the pill keeps its notification, whatever arrives.
  property var held: null
  readonly property bool replying: held !== null && host.pillReplying
  readonly property var row: (replying ? held : host.notifications.last) || ({})
  function reply(text) {
    var shell = host.shell
    var service = shell && shell.firstPartyServiceFor("eshos.notifications")
    return !!service && !!held && service.notificationReply(held.key, held.timestamp, text)
  }
  function startReply() {
    held = row
    host.holdPill(true)
    reply(null)
    replyField.begin()
  }
  function stopReply() {
    host.holdPill(false)
    held = null
  }
  onShownChanged: if (!shown && held !== null) stopReply()
  property bool imageFailed: false
  onRowChanged: imageFailed = false
  readonly property string iconSource: host.notifications.iconSource(host.notifications.last, imageFailed)
  readonly property var brand: host.notifications.brand(row)
  readonly property var actions: host.settings.notificationButtons
    ? (row.canReply ? [{label: "Reply", reply: true}] : []).concat(row.actions || []) : []
  // Room under the text for the buttons.
  readonly property real actionsExtra: actions.length > 0 ? 42 : 0
  shown: host.notificationPill
  pillWidth: 440
  // With full text the pill grows with the wrapped text, up to 60% of the
  // screen; past that the body is still cut with "…". The island's own
  // failure banners always show in full, since they say what to do.
  readonly property bool fullText: host.settings.notificationFullText || !!row.islandFailure
  readonly property real maxHeight: (Window.height > 0 ? Window.height : 1000) * 0.6
  pillHeight: fullText ? Math.min(maxHeight, Math.max(84, textColumn.height + 44) + actionsExtra) : 84 + actionsExtra
  // The island's own banners act on a click (see Island.qml's showBanner);
  // any other notification takes you to where it came from (and is dismissed).
  function clicked(mouse) {
    if (replying) return
    if (row.islandUpdate) host.updateIsland()
    else if (row.islandSetupRetry) { host.dismissFeedback(); host.setup.install() }
    else { host.dismissFeedback(); host.notifications.open(row, true) }
  }

  PillReveal { id: reveal; theme: host.theme; shown: pill.shown }

  ClippingRectangle {
    id: appTile
    opacity: reveal.leadingIn
    PillPart { target: appTile; progress: reveal.leadingIn }
    anchors.left: parent.left
    anchors.leftMargin: 15 - host.caelestiaPillInset
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: -pill.actionsExtra / 2
    // Grows with the pill so it never pokes past the rounded ends.
    width: height
    height: Math.max(0, Math.min(54, shape.height - 30))
    radius: host.settings.notch ? height * 0.28 : height / 2  // caelestia: round in pill style
    color: "transparent"
    Rectangle {
      anchors.fill: parent
      visible: appTileImage.status !== Image.Ready
      gradient: Gradient {
        GradientStop { position: 0; color: pill.brand ? Qt.lighter(pill.brand.tile, 1.12) : Qt.lighter(host.theme.accent, 1.25) }
        GradientStop { position: 1; color: pill.brand ? pill.brand.tile : host.theme.accent }
      }
    }
    Image {
      id: appTileImage
      anchors.fill: parent
      source: pill.iconSource
      sourceSize.width: 128
      sourceSize.height: 128
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      visible: status === Image.Ready
      onStatusChanged: {
        if (status === Image.Error) pill.imageFailed = true
        else if (status === Image.Ready && pill.row.image)
          Qt.callLater(function() { appTileImage.grabToImage(function(r) { r.saveToFile(pill.host.notifications.iconCachePath(pill.row)) }, Qt.size(128, 128)) })
      }
    }
    Text {
      anchors.centerIn: parent
      visible: appTileImage.status !== Image.Ready
      text: pill.brand ? pill.brand.glyph : String(pill.row.glyph || "") || "󰂚"
      color: pill.brand ? pill.brand.ink : host.theme.accentText
      font.family: pill.brand ? "JetBrainsMono Nerd Font" : host.theme.fontFamily
      font.pixelSize: pill.brand ? Math.round(parent.height * 0.6) : pill.host.theme.px(24)
    }
  }

  // How many of the app's notifications are waiting, on the tile's corner.
  Rectangle {
    opacity: reveal.leadingIn
    visible: pill.row.stack > 1 && host.settings.stackNotifications
    x: appTile.x + appTile.width - width * 0.6
    y: appTile.y - height * 0.4
    width: Math.max(height, stackCount.implicitWidth + 10)
    height: 20
    radius: height / 2
    color: host.theme.accent
    border.width: 2
    border.color: host.theme.background
    Text {
      id: stackCount
      anchors.centerIn: parent
      text: String(pill.row.stack || 0)
      color: host.theme.accentText
      font.family: host.theme.textFontFamily
      font.pixelSize: host.theme.size.subheadline
      font.weight: Font.Bold
    }
  }

  Column {
    id: textColumn
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 0.94 }
    anchors.left: appTile.right
    anchors.leftMargin: 12
    anchors.right: parent.right
    anchors.rightMargin: 30
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: -pill.actionsExtra / 2
    spacing: 2
    Item {
      width: parent.width
      height: title.height
      Text {
        id: title
        anchors.left: parent.left
        anchors.right: age.left
        anchors.rightMargin: 8
        text: host.notifications.title(pill.row)
        textFormat: Text.PlainText
        wrapMode: pill.fullText ? Text.Wrap : Text.NoWrap
        // Elide only bites when the line limit is hit, or with wrapping off.
        maximumLineCount: 4
        elide: Text.ElideRight
        // iOS's type: a semibold title and a regular body of nearly the same
        // size, in SF's stand-in (Adwaita Sans).
        color: host.theme.text
        font.family: host.theme.textFontFamily
        font.pixelSize: host.theme.size.title3
        font.weight: Font.DemiBold
        font.letterSpacing: host.theme.tracking(host.theme.textFontFamily, host.theme.size.title3)
      }
      Text {
        id: age
        anchors.right: parent.right
        anchors.baseline: title.baseline
        text: host.notifications.age(pill.row.timestamp)
        textFormat: Text.PlainText
        color: Qt.rgba(1, 1, 1, 0.45)
        font.family: host.theme.textFontFamily
        font.letterSpacing: host.theme.tracking(host.theme.textFontFamily, host.theme.size.body)
        font.pixelSize: host.theme.size.body
      }
    }
    Text {
      width: parent.width
      text: String(pill.row.body || pill.row.app || "")
      visible: text !== ""
      textFormat: Text.PlainText
      wrapMode: pill.fullText ? Text.Wrap : Text.NoWrap
      // Room left in the capped pill once the title and padding are taken.
      height: pill.fullText ? Math.max(0, Math.min(implicitHeight, pill.maxHeight - pill.actionsExtra - 44 - title.height - textColumn.spacing)) : implicitHeight
      elide: Text.ElideRight
      color: Qt.rgba(1, 1, 1, 0.72)
      font.family: host.theme.textFontFamily
      font.pixelSize: host.theme.size.body
      font.letterSpacing: host.theme.tracking(host.theme.textFontFamily, host.theme.size.body)
    }
  }

  // The buttons the sender (or eshOS, for a code) offers, pressed through
  // the companion; pressing one ends the notification.
  Row {
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 0.94 }
    anchors.left: parent.left
    anchors.leftMargin: 15 - host.caelestiaPillInset
    anchors.right: parent.right
    anchors.rightMargin: 15 - host.caelestiaPillInset
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 15
    visible: pill.actions.length > 0 && !pill.replying
    spacing: 8
    Repeater {
      model: pill.actions.slice(0, 3)
      delegate: Rectangle {
        required property var modelData
        required property int index
        width: (parent.width - (pill.actions.slice(0, 3).length - 1) * parent.spacing) / pill.actions.slice(0, 3).length
        height: 28
        radius: height / 2
        color: Qt.rgba(1, 1, 1, actionMouse.pressed ? 0.28 : actionMouse.containsMouse ? 0.22 : 0.14)
        Behavior on color { MotionColorAnimation { theme: pill.host.theme } }
        Text {
          anchors.fill: parent
          anchors.leftMargin: 10
          anchors.rightMargin: 10
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: String(modelData.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: host.theme.text
          font.family: host.theme.textFontFamily
          font.pixelSize: host.theme.size.body
          font.weight: Font.DemiBold
        }
        MouseArea {
          id: actionMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (modelData.reply) { pill.startReply(); return }
            host.notifications.runAction(pill.row, index - (pill.row.canReply ? 1 : 0))
            host.dismissFeedback()
          }
        }
      }
    }
  }

  // In the buttons' place while replying.
  ReplyField {
    id: replyField
    theme: host.theme
    faint: Qt.rgba(1, 1, 1, 0.45)
    visible: pill.replying
    anchors.left: parent.left
    anchors.leftMargin: 15 - host.caelestiaPillInset
    anchors.right: parent.right
    anchors.rightMargin: 15 - host.caelestiaPillInset
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 14
    onEdited: pill.reply(null)
    onSent: function(text) {
      var ok = pill.reply(text)
      pill.stopReply()
      host.dismissFeedback()
      if (!ok) host.showFeedback("Couldn’t reply. Open the app to continue.", 3000, "system")
    }
    onCancelled: {
      pill.stopReply()
      host.showFeedback("", 6000, "notification")
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/control-center/NotificationHistory.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/control-center/NotificationHistory.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets
import "../../components"

// The control center's notifications, as macOS's Notification Center: a
// heading with Clear All over the newest ones as banners, each dismissed by
// the round × on its corner while hovered. An app's notifications are one
// stack, newest on top, that unfolds with "Show n more". One still on screen
// shows its buttons (Open, Edit…). `center` is the ControlCenter.
ColumnLayout {
  id: history
  required property var center
  readonly property bool empty: history.center.host.notifications.history.length === 0
  visible: !history.center.editMode
  Layout.fillWidth: true
  Layout.topMargin: 4
  spacing: 6
  // Off for the first layout each time the control center opens (as the
  // grid's cardsSettled), so only changes made while it's showing animate.
  property bool settled: false
  // The stacks unfolded, by stack id.
  property var unfolded: ({})
  // The banners in order: each stack's newest, then, when it is unfolded, the
  // rest of it.
  readonly property var shownRows: {
    var out = []
    var stacks = history.center.host.notifications.stacks
    for (var i = 0; i < stacks.length; i++) {
      var open = !!history.unfolded[stacks[i].id]
      out.push(Object.assign({}, stacks[i].head, { stackSize: 1 + stacks[i].rest.length, stackOpen: open, stackId: stacks[i].id }))
      for (var j = 0; open && j < stacks[i].rest.length; j++) out.push(Object.assign({}, stacks[i].rest[j], { child: true }))
    }
    return out
  }
  Connections {
    target: history.center
    function onActiveChanged() {
      history.settled = false
      if (!history.center.active) return
      historySettleTimer.restart()
      notes.positionViewAtBeginning()
    }
  }
  Timer {
    id: historySettleTimer
    interval: history.center.host.theme.motionDuration("morph")
    onTriggered: history.settled = history.center.active
  }
  // The history is re-read on opening, so what's new lands after the list
  // has gone to its start: it opens on the newest either way.
  onShownRowsChanged: if (!history.settled && history.center.active) Qt.callLater(notes.positionViewAtBeginning)

  // What "2m ago" counts from, kept current only while it's on screen.
  property real now: Date.now()
  Timer {
    interval: 20000
    repeat: true
    running: history.center.active
    triggeredOnStart: true
    onTriggered: history.now = Date.now()
  }

  RowLayout {
    Layout.fillWidth: true
    Layout.leftMargin: 8
    Layout.rightMargin: 2
    Text {
      text: "Notifications"
      color: history.center.text
      font.family: history.center.host.theme.textFontFamily
      font.pixelSize: history.center.host.theme.size.body
      font.weight: Font.DemiBold
      font.letterSpacing: history.center.host.theme.tracking(history.center.host.theme.textFontFamily, history.center.host.theme.size.body)
    }
    Item { Layout.fillWidth: true }
    // macOS's round ×, widening into "Clear All" while hovered.
    Rectangle {
      scale: clearMouse.pressed ? 0.94 : 1
      Behavior on scale { MotionAnimation { theme: history.center.host.theme; pace: clearMouse.pressed ? "press" : "standard" } }
      // Goes with the banners it clears.
      opacity: history.empty ? 0 : 1
      visible: opacity > 0.01
      Behavior on opacity {
        enabled: history.settled
        MotionAnimation { theme: history.center.host.theme; pace: history.empty ? "exit" : "fade"; curve: history.empty ? "exit" : "fade" }
      }
      implicitWidth: clearMouse.containsMouse ? clearLabel.implicitWidth + 20 : 22
      implicitHeight: 22
      radius: height / 2
      clip: true
      color: clearMouse.containsMouse ? history.center.wellHover : "transparent"
      Behavior on color { MotionColorAnimation { theme: history.center.host.theme } }
      Behavior on implicitWidth { MotionAnimation { theme: history.center.host.theme; pace: "quick" } }
      Text {
        anchors.centerIn: parent
        opacity: clearMouse.containsMouse ? 0 : 1
        text: "󰅖"
        color: history.center.textMuted
        font.family: history.center.iconFont
        font.pixelSize: history.center.host.theme.px(12)
        Behavior on opacity { MotionAnimation { theme: history.center.host.theme; pace: "fade"; curve: "fade" } }
      }
      Text {
        id: clearLabel
        anchors.centerIn: parent
        opacity: clearMouse.containsMouse ? 1 : 0
        text: "Clear All"
        color: history.center.text
        font.family: history.center.host.theme.textFontFamily
        font.letterSpacing: history.center.host.theme.tracking(history.center.host.theme.textFontFamily, history.center.host.theme.size.subheadline)
        font.pixelSize: history.center.host.theme.size.subheadline
        font.weight: Font.Medium
        Behavior on opacity { MotionAnimation { theme: history.center.host.theme; pace: "fade"; curve: "fade" } }
      }
      MouseArea {
        id: clearMouse
        anchors.fill: parent
        enabled: !history.empty
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: history.center.host.notifications.clearAll()
      }
    }
  }

  // Fades in as the last banners go out; it isn't in the way of new ones.
  Text {
    visible: history.empty
    opacity: history.empty ? 1 : 0
    Behavior on opacity { enabled: history.settled; MotionAnimation { theme: history.center.host.theme; pace: "fade"; curve: "fade" } }
    Layout.fillWidth: true
    Layout.topMargin: 10
    Layout.bottomMargin: 12
    horizontalAlignment: Text.AlignHCenter
    text: "No Notifications"
    color: history.center.textMuted
    font.family: history.center.host.theme.textFontFamily
    font.letterSpacing: history.center.host.theme.tracking(history.center.host.theme.textFontFamily, history.center.host.theme.size.body)
    font.pixelSize: history.center.host.theme.size.body
  }

  ListView {
    id: notes
    // Clear All (or dismissing the last banner) lets the rows fade out and
    // the frame close before the list goes, rather than dropping it at once.
    opacity: history.empty ? 0 : 1
    visible: opacity > 0.01
    Behavior on opacity {
      enabled: history.settled
      MotionAnimation { theme: history.center.host.theme; pace: history.empty ? "exit" : "fade"; curve: history.empty ? "exit" : "fade" }
    }
    Layout.fillWidth: true
    // Out by the × button's overhang, so the banners line up with the cards.
    Layout.leftMargin: -6
    // Grows and shrinks with the rows as they come and go, instead of
    // jumping to the new content height while they're still animating.
    property real frameHeight: history.empty ? 0 : Math.min(contentHeight, 320)
    Behavior on frameHeight { enabled: history.settled; MotionAnimation { theme: history.center.host.theme; pace: "standard" } }
    Layout.preferredHeight: frameHeight
    clip: true
    spacing: 4
    boundsBehavior: Flickable.StopAtBounds
    // Kept by key, so dismissing one slides the rest up instead of
    // rebuilding every banner.
    model: noteRows.model
    KeyedListModel {
      id: noteRows
      values: history.shownRows
      keyOf: function(row) { return history.center.host.notifications.key(row) }
    }
    // A banner fades in where it lands and out where it was, and the rest
    // slide over; the first fill (and anything while hidden) just appears.
    add: Transition {
      enabled: noteRows.primed && history.center.active
      MotionAnimation { theme: history.center.host.theme; property: "opacity"; from: 0; to: 1; pace: "fade"; curve: "fade" }
      MotionAnimation { theme: history.center.host.theme; property: "scale"; from: 0.96; to: 1; pace: "standard" }
    }
    remove: Transition {
      enabled: history.center.active
      MotionAnimation { theme: history.center.host.theme; property: "opacity"; to: 0; pace: "exit"; curve: "exit" }
      MotionAnimation { theme: history.center.host.theme; property: "scale"; to: 0.96; pace: "exit"; curve: "exit" }
    }
    // Also settles opacity and scale, in case a banner was still fading in.
    displaced: Transition {
      MotionAnimation { theme: history.center.host.theme; property: "y"; pace: "standard" }
      MotionAnimation { theme: history.center.host.theme; properties: "opacity,scale"; to: 1; pace: "fade"; curve: "fade" }
    }
    // Soft edges where the list runs on above or below, as in Settings.
    Repeater {
      model: [
        { top: true, shown: notes.contentY - notes.originY > 1 },
        { top: false, shown: notes.contentY - notes.originY < notes.contentHeight - notes.height - 1 }
      ]
      delegate: Rectangle {
        required property var modelData
        parent: notes
        z: 1
        anchors.left: parent.left
        anchors.right: parent.right
        y: modelData.top ? 0 : notes.height - height
        height: 24
        opacity: modelData.shown ? 1 : 0
        Behavior on opacity { MotionAnimation { theme: history.center.host.theme; pace: "fade"; curve: "fade" } }
        gradient: Gradient {
          GradientStop { position: 0; color: modelData.top ? history.center.host.theme.background : "transparent" }
          GradientStop { position: 1; color: modelData.top ? "transparent" : history.center.host.theme.background }
        }
      }
    }
    // Inset by the × button's overhang, which sits on the banner's corner.
    delegate: Item {
      id: note
      required property var entry
      readonly property var modelData: entry
      property bool expanded: false
      property bool failed: false
      property bool replying: false
      readonly property var buttons: !modelData.isActive ? []
        : (modelData.canReply ? [{ label: "Reply", reply: true }] : []).concat(modelData.actions || [])
      function reply(text) {
        var shell = history.center.host.shell
        var service = shell && shell.firstPartyServiceFor("eshos.notifications")
        failed = !service || !service.notificationReply(modelData.key, modelData.timestamp, text)
      }
      // The whole row, × included. Not its mouse areas': the × carries a
      // Tooltip, which takes the hover of what's under it, so the row would
      // lose it as the pointer reached the × (and hide it, and get it back…).
      readonly property bool hovered: noteHover.hovered
      HoverHandler { id: noteHover }
      width: ListView.view.width
      readonly property bool stacked: !!note.modelData.stackSize && note.modelData.stackSize > 1
      // The unfolded rest of a stack sits inset under its newest.
      readonly property real inset: note.modelData.child ? 14 : 0
      height: banner.height + 6 + (stacked && !note.modelData.stackOpen ? 8 : 0)
      // The notifications behind the top one of a folded stack.
      Rectangle {
        visible: note.stacked && !note.modelData.stackOpen
        x: 6 + 10
        y: banner.y + banner.height - 4
        width: banner.width - 20
        height: 12
        radius: history.center.host.theme.radii.card
        color: history.center.tile
        border.width: 1
        border.color: history.center.edge
      }
      Rectangle {
        id: banner
        scale: noteMouse.pressed ? 0.98 : 1
        Behavior on scale { MotionAnimation { theme: history.center.host.theme; pace: noteMouse.pressed ? "press" : "standard" } }
        x: 6 + note.inset
        y: 6
        width: parent.width - 6 - note.inset
        height: Math.max(noteBody.implicitHeight, 36) + 24
        radius: history.center.host.theme.radii.card
        color: note.hovered ? history.center.tile : history.center.card
        border.width: 1
        border.color: history.center.edge
        Behavior on color { MotionColorAnimation { theme: history.center.host.theme } }

        MouseArea {
          id: noteMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          // Closes the control center first, so the app's window gets the keyboard.
          onClicked: {
            history.center.host.view = "rest"
            history.center.host.notifications.openFromCenter(note.modelData)
          }
        }
        // The notification's image or app icon; the banner's accent bell
        // tile when there's none (or it fails to load).
        ClippingRectangle {
          id: avatar
          // A live image handle dies with the shell; fall back to the app
          // icon (then the bell) when it no longer loads.
          // 0: the saved copy of the picture, 1: the picture as sent,
          // 2: the app icon, 3: none.
          property int stage: 0
          readonly property string source: stage === 0 ? "file://" + history.center.host.notifications.iconCachePath(note.modelData)
            : stage === 1 ? history.center.host.notifications.iconSource(note.modelData, false)
            : stage === 2 ? history.center.host.notifications.iconSource(note.modelData, true) : ""
          readonly property var brand: history.center.host.notifications.brand(note.modelData)
          anchors.left: parent.left
          anchors.leftMargin: 12
          anchors.top: parent.top
          anchors.topMargin: 12
          width: 36; height: 36; radius: history.center.host.settings.notch ? history.center.host.theme.radii.large : width / 2  // caelestia: round in pill style
          readonly property bool generic: !brand && noteIcon.status !== Image.Ready
          color: brand ? brand.tile : "transparent"
          // Same tile as the banner (NotificationPill), so a notification
          // looks the same on the pill and here.
          Rectangle {
            anchors.fill: parent
            visible: avatar.generic
            gradient: Gradient {
              GradientStop { position: 0; color: Qt.lighter(history.center.host.theme.accent, 1.25) }
              GradientStop { position: 1; color: history.center.host.theme.accent }
            }
          }
          Image {
            id: noteIcon
            anchors.fill: parent
            source: avatar.source
            sourceSize.width: 128
            sourceSize.height: 128
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: status === Image.Ready
            onStatusChanged: if (status === Image.Error || (status === Image.Null && avatar.stage < 3)) avatar.stage = avatar.stage + 1
          }
          Text {
            anchors.centerIn: parent
            visible: noteIcon.status !== Image.Ready
            text: avatar.brand ? avatar.brand.glyph : "󰂚"
            color: avatar.brand ? avatar.brand.ink : history.center.host.theme.accentText
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: history.center.host.theme.px(20)
          }
        }
        Column {
          id: noteBody
          anchors.left: avatar.right
          anchors.leftMargin: 10
          anchors.right: parent.right
          anchors.rightMargin: 14
          anchors.top: parent.top
          anchors.topMargin: 12
          spacing: 1
          // Like macOS's Notification Center: the title with the time on
          // the same line (the icon already says which app).
          Item {
            width: parent.width
            height: noteTitle.height
            Text {
              id: noteTitle
              anchors.left: parent.left
              anchors.right: noteAge.left
              anchors.rightMargin: 8
              text: history.center.host.notifications.title(note.modelData)
              textFormat: Text.PlainText
              wrapMode: history.center.host.settings.notificationFullText ? Text.Wrap : Text.NoWrap
              elide: Text.ElideRight
              color: history.center.text
              font.family: history.center.host.theme.textFontFamily
              font.pixelSize: history.center.host.theme.size.body
              font.weight: Font.DemiBold
              font.letterSpacing: history.center.host.theme.tracking(history.center.host.theme.textFontFamily, history.center.host.theme.size.body)
            }
            Text {
              id: noteAge
              anchors.right: parent.right
              anchors.baseline: noteTitle.baseline
              text: history.center.host.notifications.age(note.modelData.timestamp, history.now)
              textFormat: Text.PlainText
              color: history.center.textMuted
              font.family: history.center.host.theme.textFontFamily
              font.letterSpacing: history.center.host.theme.tracking(history.center.host.theme.textFontFamily, history.center.host.theme.size.subheadline)
              font.pixelSize: history.center.host.theme.size.subheadline
            }
          }
          Text {
            id: message
            width: parent.width
            text: String(note.modelData.body || "")
            visible: text !== ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            // Four lines unless Settings asks for the whole message.
            maximumLineCount: note.expanded || history.center.host.settings.notificationFullText ? 100000 : 4
            elide: Text.ElideRight
            lineHeight: 1.08
            color: history.center.host.theme.withAlpha(history.center.text, 0.78)
            font.family: history.center.host.theme.textFontFamily
            font.letterSpacing: history.center.host.theme.tracking(history.center.host.theme.textFontFamily, history.center.host.theme.size.callout)
            font.pixelSize: history.center.host.theme.size.callout
          }
          Text {
            visible: message.truncated || note.expanded
            color: history.center.host.theme.accent
            text: note.expanded ? "Show less" : "Read more"
            topPadding: 5
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: note.expanded = !note.expanded
            }
          }
          ReplyField {
            id: replyField
            readonly property double stamp: note.modelData.timestamp
            onStampChanged: { note.replying = false; note.failed = false }
            width: parent.width
            visible: note.replying && !!note.modelData.isActive
            theme: history.center.host.theme
            ink: history.center.text
            faint: history.center.textMuted
            well: history.center.well
            onEdited: note.reply(null)
            onSent: function(text) { note.reply(text); note.replying = false }
            onCancelled: note.replying = false
          }
          Text {
            visible: note.failed
            text: "Couldn’t reply. Open the app to continue."
            color: history.center.textMuted
          }
          // The buttons of a notification still on screen.
          Row {
            visible: history.center.host.settings.notificationButtons && note.buttons.length > 0 && !note.replying
            topPadding: 5
            spacing: 6
            Repeater {
              model: note.buttons
              delegate: Rectangle {
                required property var modelData
                required property int index
                width: Math.min(actionLabel.implicitWidth + 24, 110)
                height: 24
                radius: height / 2
                color: actionMouse.pressed ? history.center.wellHover : actionMouse.containsMouse ? history.center.wellHover : history.center.well
                Behavior on color { MotionColorAnimation { theme: history.center.host.theme } }
                Text {
                  id: actionLabel
                  anchors.centerIn: parent
                  width: parent.width - 16
                  horizontalAlignment: Text.AlignHCenter
                  text: String(modelData.label || "")
                  textFormat: Text.PlainText
                  elide: Text.ElideRight
                  color: history.center.text
                  font.family: history.center.host.theme.textFontFamily
                  font.pixelSize: history.center.host.theme.size.callout
                  font.weight: Font.Medium
                }
                MouseArea {
                  id: actionMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (modelData.reply) { note.replying = true; note.reply(null); replyField.begin() }
                    else history.center.host.notifications.runAction(note.modelData, index - (note.modelData.canReply ? 1 : 0))
                  }
                }
              }
            }
          }
          // Unfolds or folds the app's stack.
          Item {
            visible: note.stacked
            width: parent.width
            height: stackToggle.implicitHeight + 4
            Text {
              id: stackToggle
              anchors.left: parent.left
              anchors.bottom: parent.bottom
              text: note.modelData.stackOpen ? "Show Less" : "Show " + (note.modelData.stackSize - 1) + " More"
              color: history.center.host.theme.accent
              font.family: history.center.host.theme.textFontFamily
              font.pixelSize: history.center.host.theme.size.subheadline
              font.weight: Font.DemiBold
              MouseArea {
                anchors.fill: parent
                anchors.margins: -4
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  var next = Object.assign({}, history.unfolded)
                  next[note.modelData.stackId] = !next[note.modelData.stackId]
                  history.unfolded = next
                }
              }
            }
          }
        }
      }
      // macOS's × on the banner's corner, while the banner is hovered.
      Rectangle {
        x: note.inset
        scale: closeMouse.pressed ? 0.9 : 1
        Behavior on scale { MotionAnimation { theme: history.center.host.theme; pace: closeMouse.pressed ? "press" : "standard" } }
        width: 20; height: 20; radius: 10
        opacity: note.hovered ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { MotionAnimation { theme: history.center.host.theme; pace: "fade"; curve: "fade" } }
        color: closeHover.hovered ? history.center.wellHover : history.center.well
        border.width: 1
        border.color: history.center.host.theme.fill("raised")
        Text {
          anchors.centerIn: parent
          text: "󰅖"
          color: history.center.text
          font.family: history.center.iconFont
          font.pixelSize: history.center.host.theme.px(12)
        }
        HoverHandler { id: closeHover; blocking: false; cursorShape: Qt.PointingHandCursor }
        MouseArea {
          id: closeMouse
          anchors.fill: parent
          anchors.margins: -3
          onClicked: history.center.host.notifications.dismiss(note.modelData)
        }
        Tooltip { theme: history.center.host.theme; text: "Dismiss" }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.notifications/Service.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.notifications/Service.qml <<'ESHOS_FILE'
// The island's notification companion: eshOS's own notification service,
// loaded as it is from the eshOS install, with its toasts taken off the
// screen and everything it knows handed to the island.
//
// Nothing of eshOS's daemon is copied or patched. It keeps owning
// org.freedesktop.Notifications, the stacks, the buttons, Do Not Disturb and
// the history (~/.local/state/eshos/notifications/); this file only
//   - loads it, from wherever the running eshOS keeps it,
//   - empties its toast surface (the Variants of PanelWindows),
//   - publishes what it shows to island-feed.json for the island,
//   - answers the island's requests (island-notifications IPC) by calling
//     the daemon's own functions, and ends banners when their time is up,
//     which the daemon leaves to its toast cards.
// What it needs from the daemon is listed in `needs`. If any of it is missing
// (an eshOS that changed), or the daemon doesn't load, it says so in the
// log and Fallback.qml takes the bus name instead, so banners keep coming.

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

Item {
  id: service

  // Injected by eshos-shell (the service loader).
  property var shell: null
  property string eshosPath: Quickshell.env("ESHOS_PATH")

  readonly property string nativeUrl: "file://" + (eshosPath || "/usr/share/eshos") + "/shell/plugins/notifications/Service.qml"
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/eshos"
  // The daemon's public members used below; its other internals are not touched.
  readonly property var needs: ["layout", "deedsFor", "runDeed", "activate", "closeToast", "doNotDisturb", "setDoNotDisturb"]
  // What nativeRows reads off each of its rows. A row without one of these
  // (an eshOS that changed) hands over to Fallback.qml like a missing member.
  readonly property var rowFields: ["key", "originalId", "ts", "app", "appIcon", "image", "glyph", "summary", "bodyLine", "urgency", "groupKey", "duration"]

  // eshOS's daemon, or null while starting or once Fallback.qml took over.
  property var core: null
  property var fallback: null

  // The same surface the stock service has, for what eshOS asks of it (the
  // bar's Do Not Disturb indicator).
  readonly property bool doNotDisturb: core ? core.doNotDisturb === true : (fallback ? fallback.doNotDisturb : false)
  function setDoNotDisturb(value) {
    if (core) core.setDoNotDisturb(value)
    else if (fallback) fallback.doNotDisturb = !!value
  }

  Component.onCompleted: start()

  function start() {
    var comp = Qt.createComponent(nativeUrl, Component.PreferSynchronous)
    if (comp.status !== Component.Ready) return useFallback("couldn't load " + nativeUrl + ": " + comp.errorString())
    var daemon = comp.createObject(service)
    if (!daemon) return useFallback("couldn't start " + nativeUrl)
    var missing = service.needs.filter(function(name) { return !(name in daemon) })
    if (!missing.length && !(daemon.layout && Array.isArray(daemon.layout.decks))) missing = ["layout.decks"]
    if (missing.length) {
      daemon.destroy()
      return useFallback("it no longer has " + missing.join(", "))
    }
    daemon.shell = Qt.binding(function() { return service.shell })
    // Its toasts: the one Variants it makes PanelWindows from. Created at
    // load, so the (empty, transparent) surfaces exist for an instant.
    var toasts = null
    for (var i = 0; i < daemon.data.length; i++)
      if (daemon.data[i].instances !== undefined && daemon.data[i].delegate !== undefined) toasts = daemon.data[i]
    if (toasts) toasts.model = []
    else console.warn("island notifications: couldn't find the toast surface of eshOS's notification service; its own toasts will show beside the island's")
    core = daemon
    publish()
  }

  function useFallback(why) {
    console.error("island notifications: eshOS's notification service isn't usable (" + why + "); using the basic fallback, without stacks, actions or history")
    fallback = fallbackComponent.createObject(service)
  }
  Component { id: fallbackComponent; Fallback { } }
  // The daemon stopped making sense while running. Its bus name is only free
  // once it is gone, so the fallback waits for that.
  function abandonCore(why) {
    var dead = core
    core = null
    if (dead) dead.destroy()
    fallbackDelay.why = why
    fallbackDelay.restart()
  }
  Timer {
    id: fallbackDelay
    property string why: ""
    interval: 250
    onTriggered: service.useFallback(why)
  }
  Connections {
    target: service.fallback
    ignoreUnknownSignals: true
    function onRowsChanged() { service.publish() }
  }

  // ------------------------------------------------------------- the feed
  //
  // island-feed.json: { version: 1, active: [row...] }, newest first. A row is
  //   key, originalId, timestamp (ms), app, appIcon, image, glyph, summary,
  //   body (one line), urgency, group (the app's stack), stack (how many are in
  //   it), actions [{ label }] (the buttons, in the order runDeed counts them),
  //   shown (ms, when it came on screen; a replayed one keeps its old timestamp).
  // The first six are what the previous companion wrote; the rest is new.
  // It holds what the notifications say, codes included, so it lives in the
  // daemon's private folder, not beside it.
  readonly property string feedDir: stateDir + "/notifications"
  readonly property string feedPath: feedDir + "/island-feed.json"
  property var rows: []
  property string written: ""

  Connections {
    target: service.core
    ignoreUnknownSignals: true
    function onLayoutChanged() { feedDebounce.restart() }
  }
  Timer { id: feedDebounce; interval: 30; onTriggered: service.publish() }

  // The private folder, for when the fallback is all there is, and the feed
  // the previous companion left where anyone could read it.
  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p -- "$1" && chmod 700 -- "$1" && rm -f -- "$2"', "island-feed-prepare", service.feedDir, service.stateDir + "/island-feed.json"]
    onExited: { service.written = ""; service.publish() }
  }

  FileView {
    id: feedFile
    path: service.feedPath
    atomicWrites: true
    printErrors: false
  }

  function nativeRows() {
    var out = []
    var decks = core.layout.decks
    for (var d = 0; d < decks.length; d++)
      for (var r = 0; r < decks[d].rows.length; r++) {
        var row = decks[d].rows[r]
        for (var f = 0; f < rowFields.length; f++)
          if (row[rowFields[f]] === undefined) throw new Error("its rows no longer have " + rowFields[f])
        var key = String(row.key)
        out.push({ key: key, originalId: row.originalId, timestamp: Math.round(row.ts * 1000), app: row.app, appIcon: row.appIcon,
                   image: row.image, glyph: row.glyph, summary: row.summary, body: row.bodyLine, urgency: row.urgency,
                   group: row.groupKey, stack: decks[d].rows.length,
                   canReply: !!(core.refs && core.refs[key] && core.refs[key].hasInlineReply),
                   actions: core.deedsFor(key).map(function(deed) { return { label: deed.kind === "code" ? "Copy code" : deed.label } }),
                   duration: row.duration })
      }
    return out
  }

  // Tried again before giving up, so one bad moment can't end the daemon.
  property int badPublishes: 0
  function publish() {
    var live
    try {
      live = core ? nativeRows() : (fallback ? fallback.rows : [])
      badPublishes = 0
    } catch (e) {
      if (++badPublishes < 3) feedDebounce.restart()
      else { badPublishes = 0; abandonCore(String(e.message || e)) }
      return
    }
    live.sort(function(a, b) { return b.timestamp - a.timestamp })
    rows = live
    track()
    var text = JSON.stringify({ version: 1, active: live.map(function(row) {
      var out = Object.assign({}, row)
      delete out.duration
      out.shown = service.deadlines[row.key].shown
      return out
    }) }) + "\n"
    if (text === written) return
    written = text
    feedFile.setText(text)
  }

  // ------------------------------------------------------------ lifetime
  //
  // A banner ends after its own duration (the daemon's: 5 to 30 seconds, a
  // critical one waits for you), counted from when it, or its latest text
  // or replacement, arrived.
  property var deadlines: ({})
  // Keep draft text inside the shell, out of the feed and process arguments.
  // A null message extends the time to compose, without sending anything.
  function notificationReply(key, stamp, text) {
    var deadline = deadlines[key]
    var ref = core && core.refs && core.refs[key]
    if (!deadline || deadline.timestamp !== stamp || !ref || !ref.hasInlineReply) return false
    if (text === null) {
      if (deadline.at) deadline.at = Date.now() + 90000
      return true
    }
    if (typeof text !== "string" || !text.trim() || text.length > 4096) return false
    try { ref.sendInlineReply(text) } catch (e) { return false }
    if (core.refs[key] === ref) core.closeToast(key, "activated")
    return true
  }
  function track() {
    var next = {}
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      var seen = deadlines[row.key]
      var sig = row.timestamp + "\n" + row.summary + "\n" + row.body
      next[row.key] = seen && seen.sig === sig ? seen : {
        sig: sig,
        at: row.duration > 0 ? Date.now() + row.duration : 0,
        timestamp: row.timestamp,
        shown: seen && seen.timestamp === row.timestamp ? seen.shown : Date.now()
      }
    }
    deadlines = next
  }
  Timer {
    interval: 1000
    repeat: true
    running: service.rows.length > 0
    onTriggered: {
      for (var key in service.deadlines)
        if (service.deadlines[key].at > 0 && service.deadlines[key].at <= Date.now()) service.dismissKey(key, "expired")
    }
  }

  // ----------------------------------------------------------- requests
  function dismissKey(key, reason) {
    if (core) core.closeToast(key, reason || "dismissed", true)
    else if (fallback) fallback.dismiss(key)
  }

  function mutateHistory(change) {
    if (!core || !Array.isArray(core.historyEntries) || typeof core.saveSoon !== "function") {
      console.warn("island notifications: eshOS's notification service can't edit its history; nothing was changed")
      return
    }
    core.historyEntries = change(core.historyEntries)
    core.saveSoon("history")
  }

  ShellIpc {
    target: "island-notifications"

    function ping(): string { return service.core ? "native" : "fallback" }

    // The banner's own dismiss.
    function dismissKey(key: string): string { service.dismissKey(key); return "ok" }

    // A click: eshOS's own routing (its command, the sender's default
    // action, the sender's window, its site), then the banner goes.
    function invokeKey(key: string): string {
      if (service.core) service.core.activate(key, true)
      else if (service.fallback) service.fallback.invoke(key)
      return "ok"
    }

    function openFromCenter(key: string): string {
      if (service.core && typeof service.core.activateFromCenter === "function")
        return service.core.activateFromCenter(key) ? "ok" : "none"
      return invokeKey(key)
    }

    // Button n (from 1) of a banner, as it is listed in the feed.
    function runDeed(key: string, n: int): string {
      if (!service.core) return "none"
      return service.core.runDeed(key, n - 1) ? "ok" : "none"
    }

    // A history entry, or all of them.
    function forgetKey(key: string): string {
      service.mutateHistory(function(entries) { return entries.filter(function(entry) { return entry.key !== key }) })
      return "ok"
    }
    function clearHistory(): string {
      service.mutateHistory(function(entries) { return [] })
      return "ok"
    }
  }
}
ESHOS_FILE

# source: desktop/shell/plugins/notifications/Service.qml
put 644 /usr/share/eshos/shell/plugins/notifications/Service.qml <<'ESHOS_FILE'
// The notification daemon: Quickshell's NotificationServer owns
// org.freedesktop.Notifications. docs/notifications.md describes the system.
//
// The engine began as Omapager, Copyright (c) 2026 Neil Jagdish Patel, under
// the MIT License (https://github.com/omacom/omapager).

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import qs.Commons

import "Store.js" as Store
import "Security.js" as Security
import "Layout.js" as Layout
import "Markup.js" as Markup
import "Delivery.js" as Delivery

Item {
  id: service

  // Injected by eshos-shell (the first-party service loader).
  property var shell: null

  // ------------------------------------------------------------- displays
  //
  // A new deck lands on the focused output and stays there until it empties.
  property string deckDisplayName: ""
  readonly property var displayNames: Quickshell.screens.map(function(screen) { return screen.name })
  readonly property string focusedDisplayName: {
    var name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    return displayNames.indexOf(name) >= 0 ? name : (displayNames[0] || "")
  }
  readonly property string targetDisplayName: displayNames.indexOf(deckDisplayName) >= 0 ? deckDisplayName : focusedDisplayName
  onDisplayNamesChanged: {
    if (deckDisplayName && displayNames.indexOf(deckDisplayName) < 0)
      deckDisplayName = focusedDisplayName
  }
  function pinDeckDisplay() {
    if (toasts.count === 0) deckDisplayName = focusedDisplayName
  }

  function showsOn(name) {
    return name === targetDisplayName
  }

  // ------------------------------------------------------------- quiet
  //
  property bool doNotDisturb: false
  function setDoNotDisturb(value) {
    var on = !!value
    if (on === doNotDisturb) return
    doNotDisturb = on
    saveQuiet()
  }

  // Persisted: nothing on screen says the desktop is quiet, so a reload must not lift it.
  function saveQuiet() { saveSoon("quiet") }

  readonly property int gap: Style.space(6)

  // ------------------------------------------------------------- the bar
  //
  // The deck hangs from the top-right corner, so it clears the bar only when
  // the bar is on the top or right edge and visible.
  readonly property var barRef: shell && shell.bar ? shell.bar : null
  readonly property string barPosition: barRef ? String(barRef.position || "top") : "top"
  readonly property bool barVertical: barPosition === "left" || barPosition === "right"
  readonly property int defaultBarSize: barVertical ? Style.bar.sizeVertical : Style.bar.sizeHorizontal
  function marginsFor(screenName) {
    return Delivery.deckMargins(barPosition, Delivery.barThickness(barRef, screenName, defaultBarSize), Style.gapsOut)
  }
  readonly property int notificationWidth: Style.space(380)
  readonly property int maxNotificationWidth: Style.space(560)

  // ---------------------------------------------------- fullscreen windows
  //
  // Hyprland refuses direct scanout while any overlay-layer surface exists on
  // a monitor, so an idle canvas makes fullscreen games composite each frame.
  // It steps aside under a fullscreen window. Ordinary notifications are
  // silenced there (`quietReason`), so it maps only for cards that get
  // through quiet.
  // Bumped after Hyprland's window snapshot refreshes, so fullscreenOn() re-evaluates.
  property int hyprRevision: 0

  // Per output, for `probe`: is the canvas mapped, stepping aside, showing cards?
  function surfaceStates() {
    var out = []
    var list = surfaceVariants.instances
    for (var i = 0; i < list.length; i++) {
      var s = list[i]
      out.push({ display: s.modelData ? String(s.modelData.name) : "", mapped: s.visible === true,
                 stepAside: s.stepAside === true, showing: s.showingNotifications === true })
    }
    return out
  }

  function fullscreenOn(name) {
    var revision = hyprRevision
    if (!name) return false
    var screen = null
    for (var s = 0; s < Quickshell.screens.length; s++)
      if (String(Quickshell.screens[s].name) === name) screen = Quickshell.screens[s]
    var monitor = screen ? Hyprland.monitorFor(screen) : null
    if (!monitor) return false
    // A special workspace covers the active workspace beneath it, so check
    // only the visible workspace's windows (mirroring BarModel.fullscreenOn).
    var special = monitor.lastIpcObject ? monitor.lastIpcObject.specialWorkspace : null
    var specialName = special && special.name ? String(special.name) : ""
    if (specialName) {
      var all = Hyprland.toplevels ? Hyprland.toplevels.values : []
      for (var t = 0; t < all.length; t++) {
        var toplevel = all[t]
        if (!toplevel || !toplevel.workspace || toplevel.workspace.name !== specialName) continue
        var topIpc = toplevel.lastIpcObject || {}
        if ((Number(topIpc.fullscreen) & 2) !== 0) return true
      }
      return false
    }
    var workspace = monitor.activeWorkspace
    if (!workspace || !workspace.hasFullscreen) return false
    var windows = workspace.toplevels ? workspace.toplevels.values : []
    for (var i = 0; i < windows.length; i++) {
      var ipc = windows[i].lastIpcObject || {}
      // A workspace also reports maximized windows as fullscreen. Only a real
      // fullscreen (mode bit 2) can be scanned out.
      if ((Number(ipc.fullscreen) & 2) !== 0) return true
    }
    return false
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      switch (event.name) {
      case "fullscreen": case "openwindow": case "closewindow": case "movewindowv2":
      case "activewindowv2": case "workspacev2": case "focusedmonv2": case "changefloatingmode":
      case "activespecial": case "activespecialv2":
        hyprRefresh.restart()
      }
    }
  }
  // Debounce a fullscreen burst, then let the IPC answer land before re-reading.
  Timer {
    id: hyprRefresh
    interval: 100
    onTriggered: { Hyprland.refreshMonitors(); Hyprland.refreshWorkspaces(); Hyprland.refreshToplevels(); hyprSettle.restart() }
  }
  Timer {
    id: hyprSettle
    interval: 250
    onTriggered: service.hyprRevision++
  }

  // ------------------------------------------------------------- lifetime
  readonly property int lowDuration: 5000
  readonly property int normalDuration: 8000
  readonly property int maxDuration: 30000

  // Critical waits for you. Everything else gets at least its urgency's
  // minimum, stretched up to 30s when the sender asks for longer.
  function durationFor(urgency, requested) {
    if (urgency === NotificationUrgency.Critical) return 0
    var base = urgency === NotificationUrgency.Low ? lowDuration : normalDuration
    return Math.min(maxDuration, Math.max(base, requested > 0 ? requested : 0))
  }

  // ------------------------------------------------------------- state
  //
  // Live Notification objects stay in a JS map, never the model: a QObject in a
  // ListModel role dangles once the server destroys it and crashes the next read.
  property var refs: ({})
  property int refsRevision: 0
  property int keySeed: 0

  ListModel {
    id: toasts
    onCountChanged: {
      if (count === 0) service.deckDisplayName = ""
      if (service.keyboardMode) Qt.callLater(function() { service.keepSelection(0) })
    }
  }

  // ------------------------------------------------------ live capacity
  //
  // One reservation per row across held, deferred and visible states. Callbacks
  // compare reservation identity, so a closed row cannot come back on key reuse.
  readonly property int maxLiveNotifications: 100
  property var liveKeys: Object.create(null)

  function liveCount() { return Object.keys(liveKeys).length }

  function reserveLive(key) {
    if (!key) return false
    if (liveKeys[key]) return true
    if (liveCount() >= maxLiveNotifications) return false
    liveKeys[key] = { originalId: 0, row: null, scheduled: false, held: false }
    return true
  }

  function releaseLive(key) {
    if (!liveKeys[key]) return
    delete liveKeys[key]
    held = held.filter(function(heldKey) { return heldKey !== key })
  }

  // One clock the cards' relative times hang off, rather than a timer per card.
  // It stops with no cards on screen, so it catches up as soon as one shows:
  // replayed history would otherwise read against the hour it last ticked.
  property double nowTick: Date.now()
  Timer {
    interval: 20000
    repeat: true
    triggeredOnStart: true
    running: toasts.count > 0
    onTriggered: service.nowTick = Date.now()
  }

  // ------------------------------------------------------------- the deck
  //
  // Expansion follows the pointer, with a grace period for crossing gaps.
  property bool pointerIn: false
  property bool expanded: false
  property string openDeck: ""
  property string hoverKey: ""     // the card under the pointer, when open
  property real hoverX: -1         // where it is, in the deck's coordinates
  property real hoverY: -1

  property var heights: ({})       // key -> measured card height
  property var widths: ({})        // key -> measured card width
  property int layoutRevision: 0
  // Cards that arrived since the deck last opened or closed. Once still, they
  // settle into their measured height at once (a late icon, a re-wrap) instead
  // of growing; while they are still dropping in, the move takes it up.
  property var fresh: ({})
  onExpandedChanged: fresh = ({})
  property string arriving: ""

  Timer {
    id: collapseGrace
    interval: 120
    onTriggered: {
      // The keyboard holds the deck open while the pointer passes through.
      if (service.keyboardMode) return
      service.commit(function() { service.expanded = false; service.openDeck = "" })
      service.releaseHeld()
    }
  }

  // New cards wait while the deck is held open, so nothing moves mid-read.
  property var held: []

  function holding() { return (pointerIn || keyboardMode) && expanded }

  function releaseHeld() {
    if (!held.length) return
    var queue = held
    held = []
    for (var i = 0; i < queue.length; i++) {
      var pending = liveKeys[queue[i]]
      if (!pending || !pending.row) continue
      pending.held = false
      service.showRow(pending.row)
    }
  }

  // Nothing waits forever: a pointer parked over the deck must not silence
  // the machine.
  Timer {
    id: heldTooLong
    interval: 30000
    running: service.held.length > 0
    onTriggered: service.releaseHeld()
  }

  function pointerEntered(deckKey) {
    collapseGrace.stop()
    if (expanded && (deckKey === undefined || openDeck === deckKey)) return
    commit(function() {
      service.expanded = true
      if (deckKey !== undefined) service.openDeck = deckKey
    })
  }
  function pointerLeft() { collapseGrace.restart() }

  // ------------------------------------------------------------- keyboard
  //
  // Notifications never take the keyboard on their own: a card grabbing focus
  // as it arrived would swallow whatever you were typing. A keybinding starts
  // this instead. The newest card is selected and its deck opened; arrows move
  // between cards, number keys press a button, Enter clicks the card, Delete
  // dismisses it, and Escape, any choice, or a few idle seconds give the
  // keyboard back.
  property bool keyboardMode: false
  property string keyboardKey: ""
  // Cards that fit only until selection showed their buttons, skipped for the
  // rest of this session so Down does not keep landing on them.
  property var keyboardRejected: ({})

  Timer { id: keyboardIdle; interval: 10000; onTriggered: service.stopKeyboard() }

  // Cards in the order they stand: deck by deck, front to back.
  function keyboardOrder() {
    var out = [], decks = layout.decks
    for (var i = 0; i < decks.length; i++)
      for (var j = 0; j < decks[i].rows.length; j++) out.push(String(decks[i].rows[j].key))
    return out
  }

  function selectCard(key) {
    var at = rowIndexFor(key)
    if (at < 0) return false
    keyboardKey = key
    hoverKey = key
    pointerEntered(Layout.groupKeyFor(toasts.get(at)))
    return true
  }

  function startKeyboard(key) {
    var order = keyboardOrder()
    if (!order.length) return false
    keyboardMode = true
    keyboardRejected = ({})
    selectCard(order.indexOf(key) >= 0 ? key : order[0])
    keyboardIdle.restart()
    return true
  }

  function stopKeyboard() {
    if (!keyboardMode) return
    keyboardIdle.stop()
    keyboardMode = false
    keyboardKey = ""
    // With the pointer over the deck, hover stays where the pointer put it.
    if (!pointerIn) {
      hoverKey = ""
      collapseGrace.restart()
    }
  }

  // The selected card went away: select the one that took its place, or the
  // nearest one above it on screen, or stop.
  function keepSelection(fromIndex) {
    if (!keyboardMode || rowIndexFor(keyboardKey) >= 0 && !leaving[keyboardKey]) return
    var order = keyboardOrder()
    for (var i = Math.min(Math.max(0, fromIndex), order.length - 1); i >= 0; i--) {
      if (!keyboardRejected[order[i]] && reachable(order[i])) { selectCard(order[i]); return }
    }
    stopKeyboard()
  }

  // The deck does not scroll, so a card that would open below the bottom of
  // the screen is out of reach, for the keyboard as for the pointer.
  function reachable(key) {
    var at = rowIndexFor(key)
    if (at < 0) return false
    var place = layoutWith(true, Layout.groupKeyFor(toasts.get(at))).placements[key]
    if (!place || place.hidden) return false
    var screen = null
    for (var s = 0; s < Quickshell.screens.length; s++)
      if (String(Quickshell.screens[s].name) === targetDisplayName) screen = Quickshell.screens[s]
    if (!screen) return true
    var room = screen.height - marginsFor(targetDisplayName).top - gap
    return place.y + (place.height || Style.space(58)) <= room
  }

  // Past cards that do not fit: the rest of a long deck can be out of reach
  // while the next deck, opened in its place, is not.
  function moveSelection(step) {
    var order = keyboardOrder()
    for (var next = order.indexOf(keyboardKey) + step; next >= 0 && next < order.length; next += step) {
      if (!keyboardRejected[order[next]] && reachable(order[next])) { selectCard(order[next]); return }
    }
  }

  // Selecting a card shows its buttons and opening its deck can open its body,
  // so it grows after reachable() said yes. Once it has, step back if it no
  // longer fits.
  function keepSelectionInReach() {
    if (!keyboardMode || reachable(keyboardKey)) return
    keyboardRejected[keyboardKey] = true
    var order = keyboardOrder()
    for (var i = order.indexOf(keyboardKey) - 1; i >= 0; i--) {
      if (!keyboardRejected[order[i]] && reachable(order[i])) { selectCard(order[i]); return }
    }
  }

  // The card's buttons in Delivery.deeds' order, which the card draws and
  // numbers in the same order.
  function deedsFor(key) {
    var at = rowIndexFor(key)
    return at < 0 ? [] : Delivery.deeds(toasts.get(at), actionsOf(key, refsRevision))
  }

  function runDeed(key, index) {
    var deed = deedsFor(key)[index]
    if (!deed) return false
    if (deed.kind === "code") copyCode(deed.value, key)
    else if (deed.kind === "exec") runExecAction(key, Number(deed.value))
    else invokeAction(key, String(deed.value))
    return true
  }

  // True when the key was ours.
  function keyboardPressed(key, text) {
    if (!keyboardMode) return false
    keyboardIdle.restart()
    var selected = keyboardKey
    if (key === Qt.Key_Escape) {
      stopKeyboard()
    } else if (key === Qt.Key_Down || key === Qt.Key_J || key === Qt.Key_Tab) {
      moveSelection(1)
    } else if (key === Qt.Key_Up || key === Qt.Key_K || key === Qt.Key_Backtab) {
      moveSelection(-1)
    } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
      stopKeyboard()
      activate(selected)
    } else if (key === Qt.Key_Delete || key === Qt.Key_Backspace) {
      var at = keyboardOrder().indexOf(selected)
      closeToast(selected, "dismissed")
      keepSelection(at)
    } else if (/^[1-9]$/.test(text)) {
      if (Number(text) <= deedsFor(selected).length) {
        stopKeyboard()
        runDeed(selected, Number(text) - 1)
      }
    } else {
      return false
    }
    return true
  }

  // Fed target sizes, never mid-animation ones, so layout moves on events.
  function noteSize(key, w, h) {
    var dw = Math.abs((widths[key] || 0) - w) >= 0.5
    var dh = Math.abs((heights[key] || 0) - h) >= 0.5
    if (!dw && !dh) return
    // Measured while it is being inserted: the arrival's own move follows.
    if (key === arriving) {
      if (dw) widths[key] = w
      if (dh) heights[key] = h
      return
    }
    if (fresh[key] && !expanded && !sceneRun.running) {
      if (dw) widths[key] = w
      if (dh) heights[key] = h
      land()
    } else {
      commit(function() {
        if (dw) service.widths[key] = w
        if (dh) service.heights[key] = h
      })
    }
    if (dh && key === keyboardKey) keepSelectionInReach()
  }

  // ------------------------------------------------------- the scene clock
  //
  // One clock for the whole deck: each card interpolates from `was` to its
  // placement by t. A Behavior per card would restart on every retarget.
  // Style's strong ease-out, with no overshoot: the cards answer at once and settle
  // without a bounce. Whatever leaves (a card, an open deck) goes quicker than
  // it came, since nobody is waiting on it.
  readonly property var sceneCurve: Style.easeOut
  readonly property int arriveDuration: 250
  readonly property int leaveDuration: 200
  property int sceneDuration: arriveDuration
  // How far a card drops in from, and rises by on its way out.
  readonly property real travel: Style.space(24)

  property real t: 1                 // 0..1, eased, shared by every card
  property var was: ({})             // where each card was when the target moved
  property real deckWas: 0
  // Set while a change lands without the clock, so the cards' text jumps too.
  property bool jumping: false

  NumberAnimation {
    id: sceneRun
    target: service; property: "t"; from: 0; to: 1
    duration: Math.max(1, Style.duration(service.sceneDuration))
    easing.type: Easing.Bezier
    easing.bezierCurve: service.sceneCurve
    onFinished: {
      service.finishLeaving()
      service.settled()
    }
  }

  function at(key, what) {
    var target = placements[key]
    if (!target) return 0
    var to = target[what]
    if (t >= 1) return to
    var from = was[key]
    if (!from || from[what] === undefined) return to
    return from[what] + (to - from[what]) * t
  }

  readonly property real deckHeight: t >= 1 ? layout.height
                                            : deckWas + (layout.height - deckWas) * t

  // Taken *before* a change: afterwards the layout binding already points at
  // the new target, so "was" and "to" would match and nothing would move.
  function snapshot() {
    var snap = {}
    for (var key in placements)
      snap[key] = { y: at(key, "y"), scale: at(key, "scale"),
                    opacity: at(key, "opacity"), height: at(key, "height"),
                    width: at(key, "width") }
    return snap
  }

  // Snapshot, change, then one move for everything from the same instant.
  function commit(change) {
    var snap = snapshot(), deckNow = deckHeight
    change()
    retarget(snap, deckNow, expanded ? arriveDuration : leaveDuration)
  }

  function retarget(snap, deckNow, duration) {
    if (!snap) { snap = snapshot(); deckNow = deckHeight }
    deckWas = deckNow
    was = snap
    sceneDuration = duration || arriveDuration
    layoutRevision += 1
    t = 0
    sceneRun.restart()
  }

  // Keyboard dismissals skip the clock: everything jumps to its place.
  function land() {
    sceneRun.stop()
    jumping = true
    layoutRevision += 1
    t = 1
    jumping = false
    Qt.callLater(landed)
  }

  // Cards come to rest when the clock finishes or a jump has been drawn.
  signal settled()
  // A move started after the jump settles on its own finish instead.
  function landed() { if (t >= 1) settled() }

  readonly property var layout: { const _ = layoutRevision; return layoutWith(expanded, openDeck) }

  // The deck as it would stand with this deck open; the keyboard asks before
  // it moves.
  function layoutWith(isExpanded, deckKey) {
    var rows = []
    for (var i = 0; i < toasts.count; i++) {
      var row = toasts.get(i)
      if (!leaving[row.key]) rows.push(row)   // a card on its way out takes no space
    }
    return Layout.compute(rows, {
      expanded: isExpanded,
      openDeck: deckKey,
      gap: gap,
      deckGap: Style.space(11),
      heightOf: function(key) { return service.heights[key] || Style.space(58) },
      widthOf: function(key) { return (service.widths && service.widths[key]) || service.notificationWidth }
    })
  }

  // A leaving card takes no room in the layout but keeps a placement of its
  // own, rising out of where it was while the others close over it.
  // Copied, not borrowed: writing it into layout.placements would mutate this
  // binding's own input while reading it.
  property var departures: ({})
  readonly property var placements: {
    var out = {}
    var base = layout.placements
    for (var k in base) out[k] = base[k]
    for (var key in leaving) if (departures[key]) out[key] = departures[key]
    return out
  }

  // Our own identity: the sender's id is reused by replaces_id.
  function nextKey() {
    var key
    do {
      keySeed += 1
      key = "n" + Date.now().toString(36) + keySeed.toString(36)
    } while (liveKeys[key])
    return key
  }

  function rowIndexFor(key) {
    for (var i = 0; i < toasts.count; i++)
      if (toasts.get(i).key === key) return i
    return -1
  }

  // id 0 means "a new notification", not "replace the one with id 0".
  function keyForOriginal(id) {
    if (!id) return ""
    for (var key in liveKeys)
      if (liveKeys[key].originalId === id && refs[key]) return key
    return ""
  }

  // The card a new notification repeats word for word (Store.isDuplicate),
  // shown or still waiting to be, offering the same buttons: Reply and Join
  // under the same words are two cards. One on its way out is left to go.
  function keyForDuplicate(row, notification) {
    var buttons = JSON.stringify(senderActions(notification))
    for (var key in liveKeys) {
      if (leaving[key]) continue
      var at = rowIndexFor(key)
      var shown = liveKeys[key].row || (at >= 0 ? toasts.get(at) : null)
      if (Store.isDuplicate(row, shown) && JSON.stringify(actionsOf(key)) === buttons) return key
    }
    return ""
  }

  // ------------------------------------------------------------- arrival
  function handleNotification(notification) {
    // Replacements reuse the same slot, including before its first insertion.
    var known = keyForOriginal(notification.id)
    var row = Store.snapshot(notification, known, NotificationUrgency)
    // So does an identical copy under a new id: it takes over the card it
    // repeats, and the copy it supersedes is closed at its sender.
    var key = known || keyForDuplicate(row, notification) || nextKey()
    row.key = key
    // An unnamed sender's toast is grouped by its own key, known only now.
    row.groupKey = Markup.regroup(row)

    if (!reserveLive(key)) {
      notification.tracked = false
      return
    }
    liveKeys[key].originalId = notification.id || 0
    // Otherwise the object is destroyed when this handler returns.
    notification.tracked = true

    row.duration = row.sticky ? 0 : durationFor(notification.urgency, row.expireTimeout)

    var previous = refs[key]
    refs[key] = notification
    refsRevision += 1
    if (previous !== notification) watchNotification(notification, key)
    if (previous && previous !== notification) {
      try { previous.tracked = false } catch (e) {}
    }

    // Quiet (manual Do Not Disturb or a fullscreen window on the target display)
    // still records it (unless ephemeral), straight to history.
    var muted = Delivery.quietReason(row, doNotDisturb, fullscreenOn(targetDisplayName))
    if (muted) {
      if (!Delivery.isEphemeral(row)) {
        storeRecord(row, muted)
        // Drop any earlier live snapshot so closing a superseded visible card
        // cannot overwrite this newer update in history.
        storeDrop(key)
      }
      release(key)
      // A replacement for a card already on screen leaves that card as it was;
      // one still waiting to be shown is gone, and so is its saved row.
      if (rowIndexFor(key) < 0) {
        releaseLive(key)
        storeDrop(key)
      } else {
        liveKeys[key].row = null
      }
      return
    }

    storePut(row)

    // Only a new card waits while the deck is held; an update changes a card in place.
    if (service.holding() && service.rowIndexFor(key) < 0) {
      var pending = liveKeys[key]
      pending.row = row
      if (!pending.held) {
        pending.held = true
        service.held = service.held.concat([key])
      }
      return
    }

    service.showRow(row)
  }

  function watchNotification(notification, key) {
    var reservation = liveKeys[key]
    notification.closed.connect(function() {
      if (service.refs[key] !== notification) return
      delete service.refs[key]
      service.refsRevision += 1
      // Visible snapshots outlive their sender; pending rows must not appear
      // after the sender withdraws them.
      if (service.rowIndexFor(key) < 0) service.finishClose(key, "closed")
    })
    // NotificationServer emits onNotification only for new objects. A
    // replaces_id update mutates this QObject and emits its property signals,
    // so snapshot once after the whole update rather than once per field.
    var queued = false
    var refresh = function() {
      if (!queued) return
      queued = false
      if (reservation.refresh === refresh) reservation.refresh = null
      if (service.liveKeys[key] !== reservation || service.refs[key] !== notification) return
      service.handleNotification(notification)
    }
    var schedule = function() {
      if (queued || service.liveKeys[key] !== reservation || service.refs[key] !== notification) return
      queued = true
      reservation.refresh = refresh
      Qt.callLater(refresh)
    }
    var signals = [notification.summaryChanged, notification.bodyChanged,
                   notification.appNameChanged, notification.appIconChanged,
                   notification.imageChanged, notification.urgencyChanged,
                   notification.expireTimeoutChanged, notification.hintsChanged,
                   notification.actionsChanged]
    for (var i = 0; i < signals.length; i++) signals[i].connect(schedule)
  }

  // Qt.callLater: mutating the model while a Repeater is mid-incubation
  // crashes in QV4::Object::insertMember.
  function showRow(row) {
    var key = String(row.key || "")
    if (!reserveLive(key)) return
    var pending = liveKeys[key]
    pending.row = row
    pending.originalId = row.originalId || 0
    if (pending.held) {
      pending.held = false
      held = held.filter(function(heldKey) { return heldKey !== key })
    }
    if (pending.scheduled) return
    pending.scheduled = true
    Qt.callLater(function() {
      if (service.liveKeys[key] !== pending) return
      // This insertion may have been queued before a replaces_id update.
      // Consume that update first, including its quiet decision.
      if (pending.refresh) pending.refresh()
      pending.scheduled = false
      if (service.liveKeys[key] !== pending || pending.held || !pending.row) return
      var row = pending.row
      pending.row = null
      var at = service.rowIndexFor(key)
      var snap = service.snapshot(), deckNow = service.deckHeight
      if (at >= 0) {
        // A sender replacing a card on its way out gives it a fresh life:
        // it comes back, rather than leaving with the new words on it.
        if (service.leaving[key]) service.unmarkLeaving(key)
        Store.applyTo(toasts, at, row)      // an update, in place
        service.retarget(snap, deckNow)
      } else {
        service.pinDeckDisplay()
        // Before the insert: the delegate measures itself while it is built.
        service.fresh[key] = true
        service.arriving = key
        toasts.insert(0, row)
        service.arriving = ""
        // It drops in from just above where it lands, from under the bar for
        // the top card, and fades in on the way.
        var landing = service.layout.placements[key]
        snap[key] = { y: (landing ? landing.y : 0) - service.travel,
                      scale: landing ? landing.scale : 1, opacity: 0,
                      height: landing ? landing.height : 0,
                      width: landing ? landing.width : service.notificationWidth }
        service.retarget(snap, deckNow, service.arriveDuration)
      }
    })
  }

  // Let go of the sender's object. Untracking tells it the notification
  // closed, which is when Chromium deletes the avatar it handed us.
  function release(key, reason) {
    var ref = refs[key]
    if (!ref) return
    // Clear identity before invoking the QObject: its close signal can run
    // synchronously and must not cancel a row or release a newer sender.
    delete refs[key]
    refsRevision += 1
    try {
      if (reason === "expired") ref.expire()
      else if (reason) ref.dismiss()
      else ref.tracked = false
    } catch (e) {}
  }

  // ------------------------------------------------------------- departure
  //
  // A leaving row loses its layout room at once but keeps its model slot until
  // it has risen out of sight. Dismissed from the keyboard, it vanishes and
  // goes on the next tick instead: removing it from inside the delegate
  // handler that dismissed it would destroy that delegate mid-call.
  property var leaving: ({})

  function closeToast(key, reason, instant) { closeToasts([key], reason, instant) }

  // One move, or one jump, for the lot, however many cards leave together.
  function closeToasts(keys, reason, instant) {
    var next = {}, marked = false
    for (var k in leaving) next[k] = leaving[k]
    for (var i = 0; i < keys.length; i++) {
      var key = keys[i]
      if (next[key]) continue
      if (rowIndexFor(key) < 0) {
        finishClose(key, reason || "dismissed")
        continue
      }
      next[key] = reason || "dismissed"
      marked = true
    }
    if (!marked) return
    if (instant) {
      jumping = true
      leaving = next
      jumping = false
      land()
      Qt.callLater(finishLeaving)
      return
    }
    var snap = snapshot(), deckNow = deckHeight
    var staying = 0
    for (var r = 0; r < toasts.count; r++) if (!next[toasts.get(r).key]) staying++
    var gone = {}
    for (var d in departures) gone[d] = departures[d]
    for (var j = 0; j < keys.length; j++) {
      var from = snap[keys[j]], place = placements[keys[j]]
      if (!next[keys[j]] || gone[keys[j]] || !from) continue
      // Under the cards closing in, so the one taking its place covers it on
      // the way up. Its text goes first, or it would read through them; the
      // last card keeps its words, with nothing to cover it.
      gone[keys[j]] = { y: from.y - travel, scale: from.scale, opacity: 0,
                        height: from.height, width: from.width,
                        z: 0, front: staying === 0, hidden: place ? place.hidden === true : true,
                        leaving: true, until: Date.now() + Style.duration(leaveDuration) }
    }
    departures = gone
    leaving = next
    retarget(snap, deckNow, leaveDuration)
    if (!departureDeadline.running) departureDeadline.start()
  }

  // A departure ends on its own clock, not the scene's: arrivals and updates
  // restart that, and a card updating every tick would otherwise keep every
  // closed card on screen, and counted against the limit, for good.
  Timer {
    id: departureDeadline
    interval: Math.max(1, Style.duration(service.leaveDuration))
    onTriggered: service.finishDeparted(Date.now())
  }

  function finishDeparted(now) {
    var keys = Object.keys(departures), waiting = false
    for (var i = 0; i < keys.length; i++) {
      if (departures[keys[i]].until <= now) finishClose(keys[i], leaving[keys[i]])
      else waiting = true
    }
    if (waiting) departureDeadline.restart()
  }

  function finishLeaving() {
    var keys = Object.keys(leaving)
    for (var i = 0; i < keys.length; i++) finishClose(keys[i], leaving[keys[i]])
  }

  function unmarkLeaving(key) {
    var rest = {}, stay = {}
    for (var k in leaving) if (k !== key) rest[k] = leaving[k]
    for (var g in departures) if (g !== key) stay[g] = departures[g]
    leaving = rest
    departures = stay
  }

  function finishClose(key, reason) {
    unmarkLeaving(key)
    var at = rowIndexFor(key)
    if (!liveKeys[key]) return
    releaseLive(key)
    release(key, reason)
    if (at >= 0) toasts.remove(at)
    delete heights[key]
    delete widths[key]
    delete fresh[key]
    // A placeholder (the empty-history notice) was never recorded.
    if (key.indexOf("placeholder") !== 0) storeClose(key, reason)
    layoutRevision += 1
  }

  // Over a snapshot of the keys, never over the model's count: closeToast marks
  // a row leaving rather than removing it, so a count loop never progresses.
  function clearAll(reason, instant) {
    var keys = Object.keys(liveKeys)
    closeToasts(keys, reason, instant)
    return keys.length
  }

  // The newest card still on screen, past any on their way out.
  function newestLive() {
    for (var i = 0; i < toasts.count; i++) {
      var key = String(toasts.get(i).key)
      if (!leaving[key]) return key
    }
    return ""
  }

  function dismissNewest(instant) {
    var key = newestLive()
    if (!key) return false
    closeToast(key, "dismissed", instant)
    return true
  }

  // The newest card, by what it offers, its click counting as one: with
  // nothing it is dismissed, with one thing that is done, and with more it
  // takes the keyboard so you can pick.
  function actOnNewest() {
    var key = newestLive()
    if (!key) return false
    var deeds = deedsFor(key).length
    var click = clickable(key)
    if (deeds + (click ? 1 : 0) > 1) startKeyboard(key)
    else if (click) activate(key, true)
    else if (deeds) runDeed(key, 0)
    else closeToast(key, "dismissed", true)
    return true
  }

  // Whether a click does something of the card's own: eshOS's --exec
  // command, the sender's default action, the sender's own window, or a site
  // to go to. Focusing an app by its name alone does not count.
  function clickable(key) {
    var at = rowIndexFor(key)
    if (at < 0) return false
    var row = toasts.get(at)
    if (Security.parseExecArgv(row.execArgv)) return true
    var ref = refs[key]
    var actions = (ref && ref.actions) || []
    for (var i = 0; i < Math.min(actions.length, Security.MAX_ACTIONS); i++)
      if (String(actions[i].identifier) === "default") return true
    return !!(windowForPid(row.senderPid) || Markup.hostname(row.source) || String(row.link || ""))
  }

  // What the sender said can be done with this notification. A restored row
  // has no live sender, so it has none of these.
  function actionsOf(key, revision) { return senderActions(refs[key]) }

  function senderActions(ref) {
    var out = []
    if (!ref || !ref.actions) return out
    for (var i = 0; i < Math.min(ref.actions.length, Security.MAX_ACTIONS); i++) {
      var a = ref.actions[i]
      var identifier = String(a.identifier || "")
      if (identifier.length > Security.MAX_ACTION_ID || !identifier) continue
      if (identifier === "default") {
        // The card click already runs it.
        continue
      }
      var label = Security.bounded(String(a.text || identifier), Security.MAX_ACTION_LABEL)
      if (/^settings$/i.test(label) || /^settings$/i.test(identifier))
        continue
      out.push({ id: identifier, text: label })
    }
    return out
  }

  function invokeAction(key, identifier) {
    if (typeof identifier !== "string" || identifier.length > Security.MAX_ACTION_ID) return
    invokeSenderAction(key, identifier)
    closeToast(key, "activated")
  }

  // An --action button: its argv runs like the click command does.
  function runExecAction(key, index) {
    var at = rowIndexFor(key)
    var actions = Security.parseExecActions(at >= 0 ? toasts.get(at).execActions : "")
    if (!actions || index < 0 || index >= actions.length) return
    Util.execArgv(actions[index].argv)
    closeToast(key, "activated")
  }

  function invokeSenderAction(key, identifier) {
    var ref = refs[key]
    if (!ref || !ref.actions) return false
    for (var i = 0; i < Math.min(ref.actions.length, Security.MAX_ACTIONS); i++) {
      if (String(ref.actions[i].identifier) === identifier) {
        try { ref.actions[i].invoke(); return true } catch (e) { return false }
      }
    }
    return false
  }

  // ------------------------------------------------------- source routing
  //
  // Which open window already shows the source: web apps carry their host in
  // the class (exact); a browser tab only in its title (cautious).

  // Whole words only: "slack" must not match "slackline".
  function wordIn(text, word) {
    var at = text.indexOf(word)
    while (at >= 0) {
      var before = at === 0 ? "" : text.charAt(at - 1)
      var after = text.charAt(at + word.length)
      if (!/[a-z0-9]/.test(before) && !/[a-z0-9]/.test(after)) return true
      at = text.indexOf(word, at + 1)
    }
    return false
  }

  function openWindows() {
    var list = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var ipc = list[i].lastIpcObject
      var wmClass = String((ipc && ipc["class"]) || "")
      if (wmClass) out.push({ wmClass: wmClass,
                              title: String((ipc && ipc.title) || ""),
                              address: String((ipc && ipc.address) || ""),
                              pid: Number((ipc && ipc.pid) || 0),
                              // 0 is the window you are in, 1 the one before it.
                              focusOrder: Number(ipc && ipc.focusHistoryID !== undefined
                                                 ? ipc.focusHistoryID : 9999) })
    }
    return out
  }

  readonly property var browserClasses: /^(chrome|chromium|firefox|zen|brave|edge|vivaldi|helium)/

  // Every Chrome window title ends "- Google Chrome"; left on, a google.com
  // notification would match every Chrome window.
  readonly property var browserSuffix:
    /\s*[-–—|]\s*(google chrome|chromium|mozilla firefox|firefox|zen browser|brave origin|brave|microsoft edge|vivaldi|helium)\s*$/

  // Labels that name nobody: common subdomains and public suffixes.
  readonly property var genericLabels: ({ www: 1, app: 1, web: 1, my: 1, m: 1,
                                          mail: 1, com: 1, org: 1, net: 1,
                                          io: 1, co: 1, dev: 1, ai: 1, so: 1,
                                          site: 1, uk: 1 })

  // What to look for in a title, most telling first: "app.slack.com" gives
  // ["slack"], "news.ycombinator.com" gives ["news", "ycombinator"].
  function brandsOf(host) {
    var labels = String(host || "").toLowerCase().split(".")
    var out = []
    for (var i = 0; i < labels.length; i++) {
      if (labels[i].length >= 4 && !genericLabels[labels[i]]) { out.push(labels[i]); break }
    }
    var registered = labels.length >= 2 ? labels[labels.length - 2] : ""
    if (registered.length >= 4 && !genericLabels[registered] && out.indexOf(registered) < 0)
      out.push(registered)
    return out
  }

  // The sender process's own window: the one identity that is never a guess.
  function windowForPid(pid) {
    var want = Number(pid || 0)
    if (!want) return null
    var windows = openWindows()
    for (var i = 0; i < windows.length; i++)
      if (windows[i].pid === want) return windows[i]
    return null
  }

  // Of several windows that all match, the one you were in most recently.
  function mostRecent(candidates) {
    if (!candidates.length) return null
    var best = candidates[0]
    for (var i = 1; i < candidates.length; i++)
      if (candidates[i].focusOrder < best.focusOrder) best = candidates[i]
    return best
  }

  function windowForSource(source) {
    var name = String(source || "").toLowerCase()
    if (!name) return null
    var windows = openWindows()
    var i

    var found = []
    if (name.indexOf(".") > 0) {
      for (i = 0; i < windows.length; i++)
        if (windows[i].wmClass.toLowerCase().indexOf(name) >= 0) found.push(windows[i])
      if (found.length) return mostRecent(found)

      // A browser tab, then. Browsers only: "slack" in an editor's title is a filename.
      var brands = brandsOf(name)
      for (var b = 0; b < brands.length; b++) {
        found = []
        for (i = 0; i < windows.length; i++) {
          if (!browserClasses.test(windows[i].wmClass.toLowerCase())) continue
          var title = windows[i].title.toLowerCase().replace(browserSuffix, "")
          if (wordIn(title, brands[b])) found.push(windows[i])
        }
        if (found.length) return mostRecent(found)
      }
      return null
    }

    // Not a host (an app name, say "Signal"): match whole web-app host
    // labels and native classes, never shorter than four characters.
    var slug = name.replace(/[^a-z0-9]+/g, "")
    if (slug.length < 4) return null
    // Several words also match a class ending in them: "Telegram Desktop" is
    // org.telegram.desktop, "Brave Browser" brave-browser.
    var words = name.split(/[^a-z0-9]+/).filter(function(w) { return w })
    var tail = words.length > 1 ? "." + words.join(".") : ""
    found = []
    for (i = 0; i < windows.length; i++) {
      var lower = windows[i].wmClass.toLowerCase()
      if (lower === slug) { found.push(windows[i]); continue }
      var dotted = "." + lower.replace(/[^a-z0-9]+/g, ".")
      if (tail && dotted.slice(-tail.length) === tail) { found.push(windows[i]); continue }
      if (lower.indexOf("chrome-") !== 0) continue
      var labels = lower.substring(7).split("__")[0].split(".")
      for (var l = 0; l < labels.length; l++)
        if (labels[l] === slug) { found.push(windows[i]); break }
    }
    return mostRecent(found)
  }

  // By address, because a class is not an identity.
  function focusWindow(win) {
    if (!win || !/^0x[0-9a-f]+$/i.test(String(win.address || ""))) return false
    Hyprland.dispatch('hl.dsp.focus({window = hl.get_window("address:' + win.address + '")})')
    return true
  }

  function openOrigin(row, live) {
    var host = Markup.isBrowser(row.app) && Markup.hostname(row.source)
    if (host) {
      if (focusWindow(windowForSource(host))) return true
      return Security.openExternalUrl("https://" + host + "/")
    }
    // A stored PID may have been reused since the notification arrived.
    var win = (live ? windowForPid(row.senderPid) : null) || windowForSource(row.source)
    if (focusWindow(win)) return true
    if (live && row.link && Security.openExternalUrl(row.link)) return true

    // Use desktop entries to resolve display names to application classes.
    // The notification supplies a name, never a command to launch from history.
    var name = String(row.app || "").trim().toLowerCase()
    if (!name) return false
    var entries = DesktopEntries.applications.values
    var app = entries.find(function(entry) {
      return String(entry.name || "").toLowerCase() === name
        || String(entry.id || "").toLowerCase() === name
    })
    if (!app) return focusWindow(windowForSource(name))
    var windows = openWindows().filter(function(window) {
      var cls = window.wmClass.toLowerCase()
      return cls === String(app.id || "").toLowerCase()
        || cls === String(app.startupClass || "").toLowerCase()
    })
    if (!focusWindow(mostRecent(windows))) app.execute()
    return true
  }

  function activateFromCenter(key) {
    if (rowIndexFor(key) >= 0) {
      activate(key, true, true)
      return true
    }
    // The feed may still call a card live for the tick in which it expires.
    var row = currentHistory().find(function(entry) { return entry.key === key })
    return !!row && openOrigin(row, false)
  }

  // A click: eshOS's own --exec command first, then the sender's default
  // action, then its window, then its site.
  function activate(key, instant, fromCenter) {
    var at = rowIndexFor(key)
    var row = at >= 0 ? toasts.get(at) : null
    var argv = Security.parseExecArgv(row ? row.execArgv : "")
    if (argv) {
      // Detached through bash positional parameters, never a shell string, and
      // outliving the shell, which installer toasts restart on their first act.
      Util.execArgv(argv)
      closeToast(key, "activated", instant)
      return
    }

    var handled = invokeSenderAction(key, "default")
    if (!handled && row && fromCenter) openOrigin(row, true)
    else if (!handled && row) {
      // Source first, link last: a Slack message quoting a link is still a
      // Slack notification, and that link is clickable in its text.
      var win = windowForPid(row.senderPid) || windowForSource(row.source)
      if (win) focusWindow(win)
      else if (Markup.hostname(row.source))
        Security.openExternalUrl("https://" + Markup.hostname(row.source) + "/")
      else if (String(row.link || "")) Security.openExternalUrl(String(row.link))
      else if (String(row.app || "")) Util.execArgv(["eshos-hyprland-focus-app", String(row.app)])
    }
    closeToast(key, "activated", instant)
  }

  // -------------------------------------------------------------- codes
  //
  // Copying the code Detect.js found in a card.
  Process { id: clipProc; running: false }

  function runClip(args) {
    clipProc.running = false
    clipProc.command = args
    clipProc.running = true
  }

  // A code is kept out of clipboard history (--sensitive) and cleared after a
  // while, but only if it is still what is on the clipboard.
  property string secretHeld: ""

  function copySecret(text) {
    var value = String(text || "")
    if (!value || value.length > 64) return
    runClip(["wl-copy", "--sensitive", "--", value])
    secretHeld = value
    secretLife.restart()
  }

  Timer {
    id: secretLife
    interval: 60000
    onTriggered: clipReader.running = true
  }

  Process {
    id: clipReader
    running: false
    command: ["wl-paste", "--no-newline"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (String(text) === service.secretHeld && service.secretHeld)
          service.runClip(["wl-copy", "--clear"])
        service.secretHeld = ""
      }
    }
  }

  function copyCode(value, key) {
    var at = rowIndexFor(String(key || ""))
    var codes = at >= 0 ? String(toasts.get(at).codes) : ""
    if (at < 0 || codes.split(" ").indexOf(String(value)) < 0) return
    copySecret(value)
    // A copied code finishes its card unless it carried several, a moment
    // after the press so the button's tick is seen.
    if (codes.indexOf(" ") <= 0) codeTaken.keys = codeTaken.keys.concat([String(key)])
  }

  Timer {
    id: codeTaken
    property var keys: []
    interval: 900
    repeat: true
    running: keys.length > 0
    onTriggered: {
      var pending = keys
      keys = []
      for (var i = 0; i < pending.length; i++) service.closeToast(pending[i], "activated")
    }
  }

  // ------------------------------------------------------------- store
  //
  // State, not cache, in ~/.local/state/eshos/notifications/: live.json (on
  // screen), history.json and quiet.json, formats in Store.js. Each file is
  // read once at startup and rewritten whole a moment after it changes, so a
  // burst of arrivals writes it once.
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/eshos/notifications"
  property bool storeReady: false
  property bool liveLoaded: false
  property bool historyLoaded: false
  property bool quietLoaded: false
  // Persisted rows: on screen oldest first, history newest first.
  property var liveEntries: []
  property var historyEntries: []
  property var unsaved: ({})

  function storePut(row) {
    // The transient hint asks to by-pass persistence: such a card is not
    // restored after a restart or kept in history, and its sender sends it
    // again when it still applies. An update that turns a card transient takes
    // its stored row out.
    if (row.transient) {
      storeDrop(row.key)
      return
    }
    liveEntries = Store.putLive(liveEntries, Store.persistable(row))
    saveSoon("live")
  }

  // A row that closes moves from live to history.
  function storeClose(key, reason) {
    var entry = Store.liveEntry(liveEntries, key)
    if (!entry) return
    storeDrop(key)
    storeRecord(entry, reason)
  }

  function storeDrop(key) {
    if (!Store.liveEntry(liveEntries, key)) return
    liveEntries = Store.dropLive(liveEntries, key)
    saveSoon("live")
  }

  // Straight to history: a row that closed, or one quiet kept off the screen.
  function storeRecord(row, reason) {
    var now = Date.now() / 1000
    historyEntries = Store.addHistory(historyEntries, Store.closedEntry(row, reason, now), now)
    saveSoon("history")
  }

  // History as of now: rows past their retention go, from disk too.
  function currentHistory() {
    var kept = Store.retain(historyEntries, Date.now() / 1000)
    if (kept.length !== historyEntries.length) {
      historyEntries = kept
      saveSoon("history")
    }
    return kept
  }

  function saveSoon(file) {
    unsaved[file] = true
    if (!saveTimer.running) saveTimer.start()
  }

  // Started, never restarted, so a flood still writes every quarter second.
  Timer {
    id: saveTimer
    interval: 250
    onTriggered: service.flushStore()
  }

  // A file is written only once it has been read, so startup never
  // overwrites what the last session left; its loader saves again.
  function flushStore() {
    if (unsaved.live && liveLoaded) {
      delete unsaved.live
      liveFile.setText(Store.serialise(liveEntries))
    }
    if (unsaved.history && historyLoaded) {
      delete unsaved.history
      historyFile.setText(Store.serialise(historyEntries))
    }
    if (unsaved.quiet && quietLoaded) {
      delete unsaved.quiet
      quietFile.setText(Store.serialiseQuiet({ dnd: doNotDisturb }))
    }
  }

  function loadLive(text) {
    if (liveLoaded) return
    var stored = Store.parseLive(text)
    liveLoaded = true
    restoreRows(stored, false)
    // A row with no room to come back is not on screen to close later, and
    // anything that arrived while the file was being read is newer.
    liveEntries = Store.mergeLive(stored.filter(function(entry) { return !!service.liveKeys[entry.key] }), liveEntries)
    if (unsaved.live || Store.serialise(liveEntries) !== String(text)) saveSoon("live")
  }

  function loadHistory(text) {
    if (historyLoaded) return
    historyEntries = Store.retain(historyEntries.concat(Store.parseHistory(text)), Date.now() / 1000)
    historyLoaded = true
    if (unsaved.history || Store.serialise(historyEntries) !== String(text)) saveSoon("history")
  }

  function loadQuiet(text) {
    if (quietLoaded) return
    applyQuiet(Store.parseQuiet(text))
  }

  function applyQuiet(read) {
    if (quietLoaded) return
    if (read) {
      doNotDisturb = read.dnd
    }
    quietLoaded = true
    if (unsaved.quiet) saveSoon("quiet")
  }

  // The files exist before anything writes them, at 0600; an atomic write
  // keeps the mode of the file it replaces.
  FileView {
    id: liveFile
    path: service.storeReady ? service.stateDir + "/live.json" : ""
    atomicWrites: true
    printErrors: false
    onLoaded: service.loadLive(text())
    onLoadFailed: service.loadLive("")
  }

  FileView {
    id: historyFile
    path: service.storeReady ? service.stateDir + "/history.json" : ""
    atomicWrites: true
    printErrors: false
    onLoaded: service.loadHistory(text())
    onLoadFailed: service.loadHistory("")
  }

  FileView {
    id: quietFile
    path: service.storeReady ? service.stateDir + "/quiet.json" : ""
    atomicWrites: true
    printErrors: false
    onLoaded: service.loadQuiet(text())
    onLoadFailed: service.loadQuiet("")
  }

  // Once at startup: the private directory and its files. Older layouts'
  // leftovers are removed by a migration.
  Process {
    id: storePrepare
    command: ["bash", "-c",
      "umask 077\n" +
      "dir=$1\n" +
      "mkdir -p -- \"$dir\" && chmod 700 -- \"$dir\" || exit 1\n" +
      "for name in live.json history.json quiet.json; do\n" +
      "  file=$dir/$name\n" +
      "  if [[ -L $file ]]; then rm -f -- \"$file\"; fi\n" +
      "  if [[ -f $file ]]; then chmod 600 -- \"$file\"; elif [[ ! -e $file ]]; then : >\"$file\"; fi\n" +
      "done\n",
      "eshos-notifications-state", service.stateDir]
    onExited: function(code) { service.storeReady = code === 0 }
  }

  Component.onCompleted: storePrepare.running = true
  // A reload or a clean exit inside the save delay still writes.
  Component.onDestruction: flushStore()

  function restoreRows(rows, replay) {
    // Restore is oldest first; history is newest first. Both insert at zero.
    for (var i = replay ? rows.length - 1 : 0;
         replay ? i >= 0 : i < rows.length; i += replay ? -1 : 1) {
      var row = Store.restored(rows[i])
      if (!row) continue
      if (liveKeys[row.key]) {
        // Startup must not overwrite a newer live arrival. Replaying the same
        // entry deliberately creates a separate card.
        if (!replay) continue
        row.key = nextKey()
        row.groupKey = Markup.regroup(row)
      }
      if (!reserveLive(row.key)) break
      showRow(row)
    }
  }

  // ------------------------------------------------------------- server
  NotificationServer {
    id: server
    keepOnReload: false
    imageSupported: true
    actionsSupported: true
    inlineReplySupported: true
    bodyMarkupSupported: true
    bodyHyperlinksSupported: true
    persistenceSupported: true

    onNotification: function(notification) { service.handleNotification(notification) }
  }

  // ------------------------------------------------------------- history replay
  //
  // The last few come back as restored rows: no live sender, a short grace.
  readonly property int replayCount: 6

  function replayHistory() {
    var rows = currentHistory().slice(0, replayCount)
    // Replaying nothing at all looks like a dead keybinding, so say so.
    if (rows.length === 0) showPlaceholder(I18n.t("notifications.noneRecent"))
    else restoreRows(rows, true)
  }

  function showPlaceholder(summary) {
    var key = "placeholder" + nextKey()
    if (!reserveLive(key)) return
    var row = Store.normalise({ key: key, app: "eshos-action", summary: summary, glyph: "\u{f009a}",
                                urgency: NotificationUrgency.Low, ts: Date.now() / 1000 })
    row.duration = lowDuration
    row.restored = true
    showRow(row)
  }

  // ------------------------------------------------------------- IPC
  //
  // Keybindings run these handlers directly as global shortcuts, with no client to spawn.
  function runShortcut(method) {
    if (typeof ipcHandler[method] !== "function") return false
    ipcHandler[method]()
    return true
  }

  ShellIpc {
    id: ipcHandler
    target: "notifications"

    function ping(): string { return "ok" }

    function isDnd(): string { return service.doNotDisturb ? "on" : "off" }

    function toggleDnd(): string {
      service.setDoNotDisturb(!service.doNotDisturb)
      return isDnd()
    }

    function setDnd(value: string): string {
      var v = String(value || "").toLowerCase()
      service.setDoNotDisturb(v === "true" || v === "1" || v === "on" || v === "yes")
      return isDnd()
    }

    // Dismiss, press the one button on, or focus the newest card on screen.
    // These are what the keybindings run, and a keypress is answered at once,
    // without motion.
    function act(): string { return service.actOnNewest() ? "ok" : "none" }

    // Dismiss the newest card on screen.
    function dismissOne(): string { return service.dismissNewest(true) ? "ok" : "none" }

    // Every card, every stack.
    function dismissAll(): string { service.clearAll("dismissed", true); return "ok" }

    // Click the newest card, as the pointer would.
    function invokeLast(): string {
      var key = service.newestLive()
      if (!key) return "none"
      service.activate(key, true)
      return "ok"
    }

    // Press button n (from 1) on the newest card.
    function invokeAction(n: int): string {
      var key = service.newestLive()
      if (!key) return "none"
      return service.runDeed(key, n - 1) ? "ok" : "none"
    }

    // Hand the keyboard to the notifications until Escape or a choice.
    function keyboard(): string {
      if (service.keyboardMode) { service.stopKeyboard(); return "off" }
      return service.startKeyboard() ? "on" : "none"
    }

    // Put the last few back on screen.
    function showHistory(): string { service.replayHistory(); return "ok" }

    // Take cards off the screen by summary substring, used by the first-run
    // notifications once their action has been clicked.
    function dismiss(summary: string): string {
      var needle = String(summary || "")
      if (!needle) return "none"
      var keys = []
      for (var i = 0; i < toasts.count; i++)
        if (String(toasts.get(i).summary || "").indexOf(needle) !== -1)
          keys.push(String(toasts.get(i).key))
      for (var k = 0; k < keys.length; k++) service.closeToast(keys[k], "dismissed")
      return keys.length ? "ok" : "none"
    }

    function count(): string { return String(toasts.count) }

    // Open the deck as hovering would, or close it again. A headless session
    // has no pointer.
    function expand(): string {
      if (service.expanded) {
        service.commit(function() {
          service.expanded = false; service.openDeck = ""; service.hoverKey = ""
        })
      } else if (toasts.count > 0) {
        var front = toasts.get(0)
        service.pointerEntered(Layout.groupKeyFor(front))
        service.hoverKey = String(front.key)
      } else {
        service.pointerEntered(undefined)
      }
      return service.expanded ? "expanded" : "collapsed"
    }


    // What the daemon thinks is true, for scripts to check.
    function probe(): string {
      return JSON.stringify({ toasts: toasts.count,
        doNotDisturb: service.doNotDisturb, expanded: service.expanded,
        keyboardMode: service.keyboardMode, keyboardKey: service.keyboardKey,
        displays: service.displayNames, focusedDisplay: service.focusedDisplayName,
        targetDisplay: service.targetDisplayName,
        notificationDisplays: service.displayNames.filter(function(name) { return service.showsOn(name) }),
        surfaces: service.surfaceStates() })
    }
  }

  // ------------------------------------------------------------- surface
  //
  // One fixed-size layer per output, so the compositor never scales a stale
  // buffer; the mask makes everything outside the deck click-through. It stays
  // mapped while idle (remapping re-evaluates focus and drags a scrolling
  // layout's viewport), except where it steps aside for a fullscreen window.
  Variants {
    id: surfaceVariants
    model: Quickshell.screens

    PanelWindow {
      id: surface
      required property var modelData
      screen: modelData
      readonly property bool showingNotifications: service.showsOn(String(modelData.name))
      readonly property var margins: service.marginsFor(String(modelData.name))
      readonly property int maxCardWidth: Math.min(service.maxNotificationWidth,
          Math.max(service.notificationWidth, Math.round(screen.width * 0.6)))
      readonly property bool stepAside: service.fullscreenOn(String(modelData.name))
      readonly property bool hasSomethingToShow: showingNotifications && toasts.count > 0
      visible: !stepAside || hasSomethingToShow
      color: "transparent"

      WlrLayershell.namespace: "eshos-notifications"
      // Below the boot cover, which is also an overlay, until it has gone.
      WlrLayershell.layer: service.shell && service.shell.bootIntro && service.shell.bootIntro.startupPending
        ? WlrLayer.Top : WlrLayer.Overlay
      readonly property bool takesKeyboard: service.keyboardMode && service.targetDisplayName === String(modelData.name)
      WlrLayershell.keyboardFocus: takesKeyboard ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
      exclusionMode: ExclusionMode.Ignore

      // Constant width and full height, so the buffer is allocated once.
      anchors { top: true; bottom: true; right: true }
      implicitWidth: clipper.width + Style.space(10)

      mask: Region { item: surface.showingNotifications ? deck : null }

      Item {
        focus: surface.takesKeyboard
        Keys.onPressed: function(event) {
          event.accepted = service.keyboardPressed(event.key, event.text)
        }
      }

      Item {
        id: clipper
        visible: surface.showingNotifications
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: surface.margins.top
        // Room for the arrival's scale animation, and the gap from the edge.
        readonly property int motionInset: Style.spacing.sm
        width: surface.maxCardWidth + motionInset + surface.margins.right
        height: deck.y + deck.height + motionInset
        clip: true

        Item {
          id: deck
          anchors.right: parent.right
          anchors.rightMargin: surface.margins.right
          width: service.layout.width
          height: service.deckHeight

          // One hover region over the whole deck, so crossing between cards does
          // not flicker it shut. It accepts no buttons; clicks reach the cards.
          MouseArea {
            id: hoverArea
            z: 5000
            anchors.fill: parent
            anchors.margins: -Style.space(4)
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            propagateComposedEvents: true
            cursorShape: containsMouse && !service.keyboardMode && service.hoverKey !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor

            // The cards cannot see hover under this region, so they are told.
            function hoverAt(x, y) {
              service.hoverX = x
              service.hoverY = y
              var places = service.placements
              var found = ""
              for (var key in places) {
                var pl = places[key]
                if (pl.hidden || pl.leaving) continue
                var h = pl.height || Style.space(58)
                var w = pl.width || service.notificationWidth
                var left = deck.width - w
                if (x >= left && x <= deck.width && y >= pl.y && y <= pl.y + h) { found = key; break }
              }
              service.hoverKey = found
            }

            // Cards move under a still pointer after a dismissal: re-hit-test
            // once settled, or a second click invokes a stale card.
            Connections {
              target: service
              function onSettled() {
                Qt.callLater(function() {
                  if (hoverArea.containsMouse)
                    hoverArea.hoverAt(hoverArea.mouseX, hoverArea.mouseY)
                })
              }
            }

            onContainsMouseChanged: {
              service.pointerIn = containsMouse
              if (containsMouse) {
                service.pointerEntered(undefined)
                hoverAt(mouseX, mouseY)
              } else {
                service.hoverKey = ""
                service.pointerLeft()
              }
            }
            onPositionChanged: function(mouse) {
              hoverAt(mouse.x, mouse.y)

              // Which deck you are over decides which opens.
              var decks = service.layout.decks
              for (var i = 0; i < decks.length; i++) {
                var first = decks[i].rows[0]
                var place = service.layout.placements[first.key]
                if (!place) continue
                var top = place.y
                var bottom = top + (service.heights[first.key] || Style.space(58))
                var left = deck.width - (place.width || service.notificationWidth)
                if (mouse.x >= left - Style.space(6) && mouse.y >= top - Style.space(6) && mouse.y <= bottom + Style.space(6)) {
                  // Opening another deck would hide the keyboard's card.
                  if (service.keyboardMode && decks[i].key !== service.openDeck) service.stopKeyboard()
                  service.pointerEntered(decks[i].key)
                  return
                }
              }
            }
          }

          Repeater {
            model: toasts

            Toast {
              id: toastCard
              required property var model
              row: model
              scene: service
              // Positioned explicitly rather than anchored right: Toast mirrors
              // its own subtree in RTL locales, which would flip anchors.right.
              x: deck.width - width
              baseWidth: service.notificationWidth
              maxWidth: surface.maxCardWidth
              place: service.placements[model.key]
                     || ({ y: 0, scale: 1, opacity: 0, z: 1, front: false, hidden: true })
              hovered: service.keyboardMode ? service.keyboardKey === model.key : service.hoverKey === model.key
              selected: service.keyboardMode && service.keyboardKey === model.key
              actions: service.actionsOf(model.key, service.refsRevision)
              hoverX: service.hoverX
              hoverY: service.hoverY
              // A click is the mouse taking over: it ends keyboard mode, which
              // would otherwise keep the keyboard from the app it opened.
              onActionInvoked: function(identifier) { service.stopKeyboard(); service.invokeAction(model.key, identifier) }
              onExecInvoked: function(index) { service.stopKeyboard(); service.runExecAction(model.key, index) }
              onCodeCopied: function(code) { service.stopKeyboard(); service.copyCode(code, model.key) }
              onLinkOpened: service.stopKeyboard()
              now: service.nowTick
              expanded: service.expanded
                        && service.openDeck === Layout.groupKeyFor(model)
              // Hover opens the body only when there is nothing else to open.
              sole: toasts.count === 1
              paused: service.expanded

              drawnWidth: service.at(model.key, "width") || targetWidth
              drawnHeight: service.at(model.key, "height")
              // A hidden output collapses child visibility; its measurements
              // must not overwrite the visible deck's sizes.
              onTargetWidthChanged: if (surface.showingNotifications) service.noteSize(model.key, targetWidth, targetHeight)
              onTargetHeightChanged: if (surface.showingNotifications) service.noteSize(model.key, targetWidth, targetHeight)
              Component.onCompleted: if (surface.showingNotifications) service.noteSize(model.key, targetWidth, targetHeight)

              // Re-report this display's clamped size when the deck moves here
              // (e.g. after unplugging a wider display).
              Connections {
                target: surface
                function onShowingNotificationsChanged() {
                  if (surface.showingNotifications)
                    service.noteSize(toastCard.model.key, toastCard.targetWidth, toastCard.targetHeight)
                }
              }

              onExpired: service.closeToast(model.key, "expired")
              onActivated: { service.stopKeyboard(); service.activate(model.key) }
              onDismissed: { service.stopKeyboard(); service.closeToast(model.key, "dismissed") }
            }
          }
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/services/PluginFirstPartyServiceApi.qml
put 644 /usr/share/eshos/shell/services/PluginFirstPartyServiceApi.qml <<'ESHOS_FILE'
import QtQuick

// Narrow proxy for the non-authentication first-party services used by the
// built-in bar. It intentionally has no generic property or method forwarding.
QtObject {
  required property string ownerPluginId
  required property string serviceId

  property bool stayAwake: false
  property bool enabled: false
  property bool doNotDisturb: false
  property var activePlayer: null
  property var sourcePlayers: []
  property bool active: false
  property var peers: []

  property var _setIdleEnabled: null
  property var _setNightlight: null
  property var _setDoNotDisturb: null
  property var _notificationReply: null
  function notificationReply(key, stamp, text) {
    return serviceId === "eshos.notifications" && !!_notificationReply && _notificationReply(key, stamp, text)
  }
  property var _runAction: null
  property var _playerKey: null
  property var _selectPlayer: null
  property var _refresh: null

  function setIdleEnabled(value) {
    if (serviceId === "eshos.idle" && _setIdleEnabled) _setIdleEnabled(!!value)
  }

  function setNightlight(value) {
    if (serviceId === "eshos.nightlight" && _setNightlight) _setNightlight(!!value)
  }

  function setDoNotDisturb(value) {
    if (serviceId === "eshos.notifications" && _setDoNotDisturb) _setDoNotDisturb(!!value)
  }

  function runAction(action, showFeedback, playerId) {
    if (serviceId === "eshos.media" && _runAction)
      _runAction(String(action || ""), !!showFeedback, String(playerId || ""))
  }

  function playerKey(player) {
    return serviceId === "eshos.media" && _playerKey ? _playerKey(player) : ""
  }

  function selectPlayer(playerId) {
    if (serviceId === "eshos.media" && _selectPlayer) _selectPlayer(String(playerId || ""))
  }

  function refresh() {
    if (serviceId === "eshos.remote-session" && _refresh) _refresh()
  }
}
ESHOS_FILE

# source: desktop/shell/shell.qml
put 644 /usr/share/eshos/shell/shell.qml <<'ESHOS_FILE'
import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import qs.Commons
import qs.Commons as Commons

import "plugins/bar"
import "services"
import "services/AuthServiceStore.js" as AuthServiceStore

ShellRoot {
  id: shell

  // Shared service instances. Plugins receive these via property injection
  // rather than re-importing them as singletons — relative-path imports do
  // not share singleton state, which silently leaves consumers with their
  // own empty copies.
  property PluginRegistry pluginRegistry: PluginRegistry { }
  property BarWidgetRegistry barWidgetRegistry: BarWidgetRegistry { }
  property AppLibrary appLibrary: AppLibrary { shell: shell }
  property BrightnessKeys brightnessKeys: BrightnessKeys { host: shell }
  property BackgroundIntro bootIntro: BackgroundIntro { host: shell }
  property BackgroundSwitch backgroundSwitch: BackgroundSwitch { intro: shell.bootIntro }
  property ShutdownCover shutdownCover: ShutdownCover { }

  property string home: Quickshell.env("HOME")

  // The eshos-shell host is the long-running entry point. Plugins live in
  // sibling directories under plugins/. ESHOS_PATH is provided by the uwsm
  // session environment and is the single source of truth for this checkout.
  property string eshosPath: Quickshell.env("ESHOS_PATH")
  readonly property string shellPath: eshosPath + "/shell"
  readonly property string firstPartyPluginsDir: shellPath + "/plugins"
  readonly property string defaultsPath: eshosPath + "/config/eshos/shell.json"
  readonly property string userConfigPath: home + "/.config/eshos/shell.json"

  // Bundled fallback so the shell can start even when the default shell.json is
  // missing or unreadable. The bar config here mirrors the on-disk defaults
  // closely enough to render a usable bar; not authoritative.
  readonly property var builtinShellConfig: ({
    version: 1,
    idle: {
      screensaver: 150,
      lock: 300
    },
    bar: {
      position: "top",
      background: "none",
      layout: {
        left: [{ id: "eshos.menu" }, { id: "eshos.workspaces" }],
        centerBegin: [],
        center: [{ id: "eshos.clock", format: "dddd HH:mm" }],
        centerEnd: [],
        right: [{ id: "eshos.audio" }]
      }
    },
    plugins: []
  })

  property var defaultsConfig: builtinShellConfig
  property var shellConfig: builtinShellConfig
  property bool defaultsConfigResolved: false
  property bool userConfigResolved: false
  property bool initialPluginScanFinished: false
  // Wait for bar selection to settle before mapping either bar on startup.
  readonly property bool barSelectionReady: defaultsConfigResolved && userConfigResolved && initialPluginScanFinished
  // shell.json has text the shell could not use; persisting would replace it with defaults.
  property bool userConfigUnreadable: false
  property bool pluginReloading: false
  property bool pluginReloadPending: false
  property bool localPluginNeedsReload: false
  property bool sessionLocked: false
  property string _sessionLockPublisherId: ""

  Timer {
    id: localPluginReloadTimer
    interval: 150
    onTriggered: {
      if (shell.localPluginNeedsReload) {
        shell.localPluginNeedsReload = false
        shell.reloadPlugins()
      } else {
        shell.rescanPlugins()
      }
    }
  }

  onShellConfigChanged: {
    if (failedBarId !== "") failedBarId = ""
    pluginRegistry.registryRevision++
    pluginRegistry.pluginsChanged()
  }

  function applyShellConfig() {
    // Decide which source is canonical: a valid user shell.json overrides
    // defaults entirely; otherwise fall back to defaults. We do not deep-merge.
    var defaults = Util.isPlainObject(defaultsConfig) ? defaultsConfig : builtinShellConfig
    var user = null
    var userText = userConfigFile.text() || ""
    if (userText.trim()) {
      try {
        var parsed = JSON.parse(userText)
        if (Util.isPlainObject(parsed) && parsed.version === 1) user = parsed
        else if (Util.isPlainObject(parsed)) console.warn("shell.json missing version: 1, using defaults")
      } catch (e) {
        console.warn("shell.json parse failed, using defaults:", e)
      }
    }
    userConfigUnreadable = !!userText.trim() && !user
    shellConfig = user || defaults
  }

  function loadDefaults(raw) {
    var text = String(raw || "").trim()
    if (!text) {
      defaultsConfig = builtinShellConfig
      applyShellConfig()
      return
    }
    try {
      var parsed = JSON.parse(text)
      if (Util.isPlainObject(parsed) && parsed.version === 1) defaultsConfig = parsed
      else defaultsConfig = builtinShellConfig
    } catch (e) {
      console.warn("default shell.json parse failed, using builtin:", e)
      defaultsConfig = builtinShellConfig
    }
    applyShellConfig()
  }

  function persistShellConfig(nextConfig) {
    var payload = JSON.parse(JSON.stringify(nextConfig))
    payload.version = 1
    shellConfig = payload
    if (userConfigUnreadable) {
      console.warn("shell.json is unreadable, not overwriting it; fix it to save bar changes")
      return
    }
    userConfigFile.setText(JSON.stringify(payload, null, 2) + "\n")
  }

  readonly property var barConfig: shellConfig && Util.isPlainObject(shellConfig.bar) ? shellConfig.bar : builtinShellConfig.bar
  onBarConfigChanged: {
    if (bar && "barConfig" in bar)
      bar.barConfig = shell.barConfigFor(shell.activeBarManifest)
  }
  FileView {
    id: defaultsFile
    path: shell.defaultsPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      shell.loadDefaults(text())
      shell.defaultsConfigResolved = true
    }
    onLoadFailed: function(error) {
      console.warn("default shell.json load failed: " + error + " path=" + shell.defaultsPath)
      shell.loadDefaults("")
      shell.defaultsConfigResolved = true
    }
    onFileChanged: reload()
  }

  FileView {
    id: userConfigFile
    path: shell.userConfigPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    function resolveConfig() {
      shell.applyShellConfig()
      shell.userConfigResolved = true
    }
    onLoaded: resolveConfig()
    onLoadFailed: function(error) { resolveConfig() }
    onFileChanged: reload()
  }

  Component.onCompleted: {
    console.log("eshos-shell paths",
      "eshosPath=" + shell.eshosPath,
      "shellDir=" + Quickshell.shellDir,
      "firstPartyPluginsDir=" + shell.firstPartyPluginsDir,
      "defaultsPath=" + shell.defaultsPath,
      "userConfigPath=" + shell.userConfigPath)
    pluginRegistry.firstPartyDir = shell.firstPartyPluginsDir
    pluginRegistry.shellConfigProvider = function() { return shell.shellConfig }
    pluginRegistry.shellConfigMutator = function(mutate) { shell.mutateShellConfig(mutate) }
    // PluginRegistry.ensureUserDir() runs in its own Component.onCompleted and
    // chains rescan() once the directory exists. We also kick a scan here in
    // case the user dir already existed at startup.
    pluginRegistry.rescan()
    shell._syncServices()
  }

  function mutateShellConfig(mutator) {
    var copy = JSON.parse(JSON.stringify(shellConfig || builtinShellConfig))
    mutator(copy)
    persistShellConfig(copy)
  }

  // Exposed as a property so child plugins (notifications, future panels)
  // can read barSize/barHidden/position to anchor relative to the active bar.
  readonly property string defaultBarId: "eshos.bar"
  readonly property string selectedBarId: {
    var config = shell.barConfig
    if (Util.isPlainObject(config)) {
      var configured = Util.canonicalWidgetId(String(config.id || ""))
      if (configured) return configured
    }
    return shell.defaultBarId
  }
  property string failedBarId: ""
  readonly property bool selectedBarAvailable: {
    var revision = shell.pluginRegistry.registryRevision
    return shell.barOptionAvailable(shell.selectedBarId)
  }
  readonly property string activeBarId: selectedBarId !== failedBarId && selectedBarAvailable ? selectedBarId : defaultBarId
  readonly property var activeBarManifest: {
    var revision = shell.pluginRegistry.registryRevision
    return shell.barManifestFor(shell.activeBarId)
  }
  readonly property string activeBarSourceUrl: activeBarId === defaultBarId ? "" : shell.pluginRegistry.entryPointUrl(activeBarManifest, "bar")
  property var bar: null

  onSelectedBarIdChanged: if (failedBarId !== "") failedBarId = ""

  function barManifestFor(pluginId) {
    var plugins = shell.pluginRegistry ? shell.pluginRegistry.installedPlugins : null
    return plugins ? plugins[String(pluginId || "")] || null : null
  }

  function isBarOptionManifest(manifest) {
    return manifest
      && Array.isArray(manifest.kinds)
      && manifest.kinds.indexOf("bar") !== -1
      && manifest.entryPoints
      && manifest.entryPoints.bar
  }

  function barOptionAvailable(pluginId) {
    var id = String(pluginId || "")
    if (id === "" || id === shell.defaultBarId) return true
    var manifest = shell.barManifestFor(id)
    return shell.isBarOptionManifest(manifest) && shell.pluginRegistry.entryPointUrl(manifest, "bar") !== ""
  }

  function isActiveBarOption(pluginId) {
    return String(pluginId || "") === shell.activeBarId
  }

  function configureBar(target, manifest) {
    if (!target) return
    if ("eshosPath" in target) target.eshosPath = shell.eshosPath
    if ("shell" in target) target.shell = shell.pluginShellFor(manifest)
    if ("manifest" in target) target.manifest = shell.publicPluginManifest(manifest)
    if ("barWidgetRegistry" in target) target.barWidgetRegistry = shell.pluginBarWidgetRegistryFor(manifest)
    if ("pluginRegistry" in target) target.pluginRegistry = shell.pluginRegistryFor(manifest)
    if ("barConfig" in target) target.barConfig = shell.barConfigFor(manifest)
    shell.bar = target
  }

  Component {
    id: defaultBarComponent

    Bar {
      eshosPath: shell.eshosPath
      barWidgetRegistry: shell.barWidgetRegistry
      barConfig: shell.barConfig
      shell: shell
      manifest: shell.barManifestFor(shell.defaultBarId)
    }
  }

  Loader {
    id: defaultBarLoader

    active: shell.barSelectionReady && shell.activeBarId === shell.defaultBarId
    sourceComponent: defaultBarComponent
    onLoaded: shell.configureBar(item, shell.barManifestFor(shell.defaultBarId))
    onActiveChanged: if (!active && shell.activeBarId !== shell.defaultBarId) shell.bar = null
  }

  Loader {
    id: pluginBarLoader

    active: shell.barSelectionReady && !shell.pluginReloading && shell.activeBarId !== shell.defaultBarId && shell.activeBarSourceUrl !== ""
    source: shell.activeBarId !== shell.defaultBarId ? shell.activeBarSourceUrl : ""
    asynchronous: true
    onLoaded: shell.configureBar(item, shell.activeBarManifest)
    onActiveChanged: if (!active) shell.bar = null
    onStatusChanged: {
      if (status === Loader.Error) {
        console.warn("bar option " + shell.activeBarId + " failed to load, falling back to " + shell.defaultBarId)
        shell.failedBarId = shell.activeBarId
      }
    }
  }

  // ------------------------------------------------------------- services
  //
  // Generic loader for any enabled plugin that declares kind "service".
  // First-party infrastructure services are implicitly enabled by the registry;
  // third-party services are enabled by adding the plugin id to shell.json.
  Item {
    id: serviceHost
    visible: false
  }

  property var _services: ({})
  property var _pendingServices: ({})
  property var _pluginShellApis: ({})
  property var _pluginShellApiDescriptors: ({})
  property var _pluginBarEntryShellApis: ({})
  property var _pluginRegistryApis: ({})
  property var _pluginBarWidgetRegistryApis: ({})
  property var _pluginAppLibraryApis: ({})
  property var _pluginBarStateApis: ({})
  property var _pluginFirstPartyServiceApis: ({})

  Component {
    id: pluginShellApiComponent
    PluginShellApi { }
  }

  Component {
    id: pluginRegistryApiComponent
    PluginRegistryApi { }
  }

  Component {
    id: pluginBarWidgetRegistryApiComponent
    PluginBarWidgetRegistryApi { }
  }

  Component {
    id: pluginAppLibraryApiComponent
    PluginAppLibraryApi { }
  }

  Component {
    id: pluginBarStateApiComponent
    PluginBarStateApi { }
  }

  Component {
    id: pluginFirstPartyServiceApiComponent
    PluginFirstPartyServiceApi { }
  }

  function publicPluginManifest(manifest) {
    if (!manifest) return null
    if (manifest.__isFirstParty) return manifest
    var copy = JSON.parse(JSON.stringify(manifest))
    // Keep __sourceDir: third-party plugins find their bundled scripts through it.
    // Only the host trust markers are withheld.
    delete copy.__isFirstParty
    delete copy.__hostCapabilities
    return copy
  }

  function publicBarConfig() {
    return JSON.parse(JSON.stringify(shell.barConfig || {}))
  }

  function barConfigFor(manifest) {
    return !manifest || manifest.__isFirstParty
      ? shell.barConfig : shell.publicBarConfig()
  }

  function publicBarWidgetSnapshot() {
    var source = shell.barWidgetRegistry.widgets || {}
    var snapshot = {}
    for (var id in source) {
      var entry = source[id]
      if (!entry) continue
      snapshot[id] = {
        component: entry.component,
        metadata: JSON.parse(JSON.stringify(entry.metadata || {}))
      }
    }
    return snapshot
  }

  function manifestHasKind(manifest, kind) {
    return !!manifest && Array.isArray(manifest.kinds)
      && manifest.kinds.indexOf(kind) !== -1
  }

  function pluginHasBarCapabilities(manifest) {
    return shell.manifestHasKind(manifest, "bar")
  }

  function publicIdleConfigFor(manifest) {
    var metadata = manifest && Util.isPlainObject(manifest.eshos) ? manifest.eshos : null
    if (!metadata || String(metadata.clonedFrom || "") !== "eshos.idle") return ({})
    var idle = shell.shellConfig && Util.isPlainObject(shell.shellConfig.idle)
      ? shell.shellConfig.idle : ({})
    return JSON.parse(JSON.stringify(idle))
  }

  function pluginCloneMaySummon(manifest, requestedId) {
    var metadata = manifest && Util.isPlainObject(manifest.eshos) ? manifest.eshos : null
    var sourceId = metadata ? String(metadata.clonedFrom || "") : ""
    var allowed = {
      "eshos.audio": ["eshos.osd"],
      "eshos.media": ["eshos.osd"],
      "eshos.monitor": ["eshos.osd"],
      "eshos.network": ["eshos.speedtest", "eshos.wifiqr"]
    }
    var targets = allowed[sourceId] || []
    return targets.indexOf(String(requestedId || "")) !== -1
  }

  function pluginOwnsTarget(pluginId, requestedId) {
    var caller = String(pluginId || "")
    if (!caller) return false
    return shell.pluginRegistry.resolveEnabledId(String(requestedId || "")) === caller
  }

  function pluginServiceFor(pluginId, requestedId) {
    if (!shell.pluginOwnsTarget(pluginId, requestedId)) return null
    return shell.serviceFor(shell.pluginRegistry.resolveEnabledId(requestedId))
  }

  function barEntryConfigured(pluginId) {
    var location = shell.pluginRegistry.findEntryLocation(shell.shellConfig, pluginId)
    return location && location.kind === "bar"
  }

  function barPluginMayControl(manifest, requestedId) {
    if (!shell.pluginHasBarCapabilities(manifest)) return false
    var id = shell.pluginRegistry.resolveEnabledId(String(requestedId || ""))
    var target = shell.pluginRegistry.installedPlugins[id]
    if (!target || shell.isAuthenticationService(target, id)) return false
    if (shell.barEntryConfigured(id)) return true
    var uiKinds = ["bar-widget", "panel", "overlay", "menu"]
    for (var i = 0; i < uiKinds.length; i++)
      if (shell.manifestHasKind(target, uiKinds[i])) return true
    return false
  }

  function mutatePluginBarConfig(mutator) {
    if (typeof mutator !== "function") return false
    shell.mutateShellConfig(function(config) {
      var scoped = { bar: JSON.parse(JSON.stringify(config.bar || {})) }
      mutator(scoped)
      if (Util.isPlainObject(scoped.bar)) config.bar = JSON.parse(JSON.stringify(scoped.bar))
    })
    return true
  }

  function pluginAppLibraryFor(cacheKey, pluginId) {
    if (_pluginAppLibraryApis[cacheKey]) return _pluginAppLibraryApis[cacheKey]
    var api = pluginAppLibraryApiComponent.createObject(null, {
      ownerPluginId: pluginId,
      _entryName: function(entry) { return shell.appLibrary.entryName(entry) },
      _entrySubtext: function(entry) { return shell.appLibrary.entrySubtext(entry) },
      _sortedEntries: function(query) { return shell.appLibrary.sortedEntries(query) },
      _iconSource: function(icon) { return shell.appLibrary.iconSource(icon) },
      _refreshIcons: function() { shell.appLibrary.refreshIcons() },
      _launch: function(desktopId, name) { shell.appLibrary.launch(desktopId, name) },
      _remove: function(desktopId, name) { shell.appLibrary.remove(desktopId, name) }
    })
    if (!api) return null
    var next = ({})
    for (var id in _pluginAppLibraryApis) next[id] = _pluginAppLibraryApis[id]
    next[cacheKey] = api
    _pluginAppLibraryApis = next
    return api
  }

  // A copy of the active bar's per-screen thickness (screen name -> number),
  // so a plugin holds no reference into the bar. A bar that reports none
  // gives an empty map.
  function detachedBarSizes(sizes) {
    var copy = ({})
    if (!Util.isPlainObject(sizes)) return copy
    for (var name in sizes) {
      var size = Number(sizes[name])
      if (size > 0) copy[name] = size
    }
    return copy
  }

  function pluginBarStateFor(cacheKey, pluginId) {
    if (_pluginBarStateApis[cacheKey]) return _pluginBarStateApis[cacheKey]
    var api = pluginBarStateApiComponent.createObject(null, { ownerPluginId: pluginId })
    if (!api) return null
    api.barHidden = Qt.binding(function() { return shell.bar ? shell.bar.barHidden === true : false })
    api.barSize = Qt.binding(function() { return shell.bar ? Math.max(0, shell.bar.barSize || 0) : 0 })
    api.barSizes = Qt.binding(function() { return shell.bar ? shell.detachedBarSizes(shell.bar.screenBarSizes) : ({}) })
    api.fontFamily = Qt.binding(function() { return shell.bar ? String(shell.bar.fontFamily || "") : "" })
    api.position = Qt.binding(function() { return shell.bar ? String(shell.bar.position || "top") : "top" })
    var next = ({})
    for (var id in _pluginBarStateApis) next[id] = _pluginBarStateApis[id]
    next[cacheKey] = api
    _pluginBarStateApis = next
    return api
  }

  function pluginFirstPartyServiceFor(cacheKey, pluginId, requestedId) {
    var id = String(requestedId || "")
    var allowed = ["eshos.idle", "eshos.media", "eshos.nightlight", "eshos.notifications", "eshos.remote-session"]
    if (allowed.indexOf(id) === -1) return null
    var proxyKey = cacheKey + "::" + id
    if (_pluginFirstPartyServiceApis[proxyKey]) return _pluginFirstPartyServiceApis[proxyKey]

    function service() {
      return shell.serviceFor(shell.pluginRegistry.resolveEnabledId(id))
    }
    var api = pluginFirstPartyServiceApiComponent.createObject(null, {
      ownerPluginId: pluginId,
      serviceId: id,
      _notificationReply: function(key, stamp, text) {
        if (pluginId !== "guilhermerisu.island" || id !== "eshos.notifications" || shell.sessionLocked) return false
        var target = service()
        return !!target && typeof target.notificationReply === "function" && target.notificationReply(key, stamp, text)
      },
      _setIdleEnabled: function(value) {
        var target = service()
        if (target && typeof target.setIdleEnabled === "function") target.setIdleEnabled(value)
      },
      _setNightlight: function(value) {
        var target = service()
        if (target && typeof target.setNightlight === "function") target.setNightlight(value)
      },
      _setDoNotDisturb: function(value) {
        var target = service()
        if (target && typeof target.setDoNotDisturb === "function") target.setDoNotDisturb(value)
      },
      _runAction: function(action, showFeedback, targetKey) {
        var target = service()
        if (target && typeof target.runAction === "function") target.runAction(action, showFeedback, targetKey)
      },
      _playerKey: function(player) {
        var target = service()
        return target && typeof target.playerKey === "function" ? target.playerKey(player) : ""
      },
      _selectPlayer: function(playerKey) {
        var target = service()
        if (target && typeof target.selectPlayer === "function") target.selectPlayer(playerKey)
      },
      _refresh: function() {
        var target = service()
        if (target && typeof target.refresh === "function") target.refresh()
      }
    })
    if (!api) return null
    api.stayAwake = Qt.binding(function() {
      var target = service()
      return target ? target.stayAwake === true : false
    })
    api.enabled = Qt.binding(function() {
      var target = service()
      return target ? target.enabled === true : false
    })
    api.doNotDisturb = Qt.binding(function() {
      var target = service()
      return target ? target.doNotDisturb === true : false
    })
    api.activePlayer = Qt.binding(function() {
      var target = service()
      return target ? target.activePlayer : null
    })
    api.sourcePlayers = Qt.binding(function() {
      var target = service()
      return target && Array.isArray(target.sourcePlayers) ? target.sourcePlayers : []
    })
    api.active = Qt.binding(function() {
      var target = service()
      return target ? target.active === true : false
    })
    api.peers = Qt.binding(function() {
      var target = service()
      return target && Array.isArray(target.peers) ? target.peers : []
    })
    var next = ({})
    for (var existing in _pluginFirstPartyServiceApis) next[existing] = _pluginFirstPartyServiceApis[existing]
    next[proxyKey] = api
    _pluginFirstPartyServiceApis = next
    return api
  }

  function pluginShellCapabilityProfile(manifest, allowOwnService, barCapabilities) {
    return [
      allowOwnService ? "own-service" : "no-own-service",
      barCapabilities ? "bar" : "no-bar",
      shell.manifestHasKind(manifest, "menu") ? "menu" : "no-menu"
    ].join("|")
  }

  function cacheWithoutKey(cache, key, destroyValue) {
    var next = ({})
    for (var existing in cache) {
      if (existing === key) {
        var value = cache[existing]
        if (destroyValue && value && typeof value.destroy === "function") value.destroy()
      } else {
        next[existing] = cache[existing]
      }
    }
    return next
  }

  function cacheWithoutPrefix(cache, prefix) {
    var next = ({})
    for (var existing in cache) {
      if (existing.indexOf(prefix) === 0) {
        var value = cache[existing]
        if (value && typeof value.destroy === "function") value.destroy()
      } else {
        next[existing] = cache[existing]
      }
    }
    return next
  }

  function revokePluginShellApi(cacheKey) {
    var key = String(cacheKey || "")
    if (!key) return
    _pluginAppLibraryApis = shell.cacheWithoutKey(_pluginAppLibraryApis, key, true)
    _pluginFirstPartyServiceApis = shell.cacheWithoutPrefix(_pluginFirstPartyServiceApis, key + "::")
    _pluginBarEntryShellApis = shell.cacheWithoutPrefix(_pluginBarEntryShellApis, key + ":")
    _pluginShellApis = shell.cacheWithoutKey(_pluginShellApis, key, true)
    _pluginShellApiDescriptors = shell.cacheWithoutKey(_pluginShellApiDescriptors, key, false)
  }

  function createScopedPluginShell(manifest, cacheKey, allowOwnService, barCapabilities) {
    var key = String(manifest && manifest.id || "")
    if (!key) return null
    var profile = shell.pluginShellCapabilityProfile(manifest, allowOwnService, barCapabilities)
    var cached = _pluginShellApis[cacheKey]
    var descriptor = _pluginShellApiDescriptors[cacheKey]
    if (cached && descriptor && descriptor.pluginId === key
        && descriptor.profile === profile) return cached
    if (cached || descriptor) shell.revokePluginShellApi(cacheKey)

    function currentManifest() {
      return shell.pluginRegistry.installedPlugins[key] || null
    }

    function hasCurrentBarCapabilities() {
      return barCapabilities && shell.pluginHasBarCapabilities(currentManifest())
    }

    // Construct the narrow service proxies before any plugin binding can call
    // firstPartyServiceFor(). Creating a QObject while evaluating that binding
    // makes QML re-enter the binding and report a loop on the caller's service
    // property, even though the resulting proxy is otherwise acyclic.
    var firstPartyServices = ({})
    if (barCapabilities) {
      var serviceIds = ["eshos.idle", "eshos.media", "eshos.nightlight", "eshos.notifications", "eshos.remote-session"]
      for (var i = 0; i < serviceIds.length; i++) {
        var serviceId = serviceIds[i]
        firstPartyServices[serviceId] = shell.pluginFirstPartyServiceFor(cacheKey, key, serviceId)
      }
    }

    var api = pluginShellApiComponent.createObject(null, {
      pluginId: key,
      appLibrary: shell.manifestHasKind(manifest, "menu")
        ? shell.pluginAppLibraryFor(cacheKey, key) : null,
      bar: shell.pluginBarStateFor(cacheKey, key),
      barConfig: shell.publicBarConfig(),
      idleConfig: shell.publicIdleConfigFor(manifest),
      _serviceLookup: function(requestedId) {
        return allowOwnService ? shell.pluginServiceFor(key, requestedId) : null
      },
      _firstPartyServiceLookup: function(requestedId) {
        if (allowOwnService && shell.pluginOwnsTarget(key, requestedId))
          return shell.pluginServiceFor(key, requestedId)
        return hasCurrentBarCapabilities() ? (firstPartyServices[requestedId] || null) : null
      },
      _barEntryShellLookup: function(ownerId, moduleName) {
        return hasCurrentBarCapabilities()
          ? shell.pluginShellForBarEntry(cacheKey + ":" + ownerId, moduleName) : null
      },
      _summon: function(requestedId, payloadJson) {
        if (!shell.pluginOwnsTarget(key, requestedId)
            && !shell.barPluginMayControl(currentManifest(), requestedId)
            && !shell.pluginCloneMaySummon(currentManifest(), requestedId)) return false
        return shell.summon(shell.pluginRegistry.resolveEnabledId(requestedId), payloadJson)
      },
      _hide: function(requestedId) {
        if (!shell.pluginOwnsTarget(key, requestedId)
            && !shell.barPluginMayControl(currentManifest(), requestedId)) return false
        return shell.hide(shell.pluginRegistry.resolveEnabledId(requestedId))
      },
      _toggle: function(requestedId, payloadJson) {
        if (!shell.pluginOwnsTarget(key, requestedId)
            && !shell.barPluginMayControl(currentManifest(), requestedId)) return false
        return shell.toggle(shell.pluginRegistry.resolveEnabledId(requestedId), payloadJson)
      },
      _isOpen: function(requestedId) {
        if (!shell.pluginOwnsTarget(key, requestedId)
            && !shell.barPluginMayControl(currentManifest(), requestedId)) return false
        return shell.isPluginOpen(shell.pluginRegistry.resolveEnabledId(requestedId))
      },
      _updateSettings: function(requestedId, settings) {
        if (shell.pluginOwnsTarget(key, requestedId)) return shell.updateEntryInline(key, settings)
        if (hasCurrentBarCapabilities() && shell.barEntryConfigured(requestedId))
          return shell.updateEntryInline(requestedId, settings)
        return false
      },
      _mutateBarConfig: function(mutator) {
        return hasCurrentBarCapabilities() ? shell.mutatePluginBarConfig(mutator) : false
      }
    })
    if (!api) return null
    if (barCapabilities)
      api.sessionLocked = Qt.binding(function() { return shell.sessionLocked })

    var next = ({})
    for (var id in _pluginShellApis) next[id] = _pluginShellApis[id]
    next[cacheKey] = api
    _pluginShellApis = next
    var descriptorNext = ({})
    for (var descriptorKey in _pluginShellApiDescriptors)
      descriptorNext[descriptorKey] = _pluginShellApiDescriptors[descriptorKey]
    descriptorNext[cacheKey] = {
      pluginId: key,
      allowOwnService: allowOwnService === true,
      profile: profile
    }
    _pluginShellApiDescriptors = descriptorNext
    return api
  }

  function scopedPluginShellForId(pluginId) {
    var key = String(pluginId || "")
    var manifest = shell.pluginRegistry.installedPlugins[key]
    if (!manifest) return null
    if (!manifest.__isFirstParty) return shell.pluginShellFor(manifest)
    return shell.createScopedPluginShell(manifest, "hosted:" + key, false, false)
  }

  function pluginShellForId(pluginId) {
    return shell.scopedPluginShellForId(pluginId)
  }

  function pluginShellForBarEntry(ownerId, moduleName) {
    var owner = String(ownerId || "")
    var target = String(moduleName || "")
    if (!owner || !target) return null
    if (!shell.barEntryConfigured(target)) return null
    var cacheKey = owner + "::" + target
    if (_pluginBarEntryShellApis[cacheKey]) return _pluginBarEntryShellApis[cacheKey]

    function owns(requestedId) {
      return shell.pluginRegistry.resolveEnabledId(String(requestedId || ""))
        === shell.pluginRegistry.resolveEnabledId(target)
    }

    function currentManifest() {
      var id = shell.pluginRegistry.resolveEnabledId(target)
      return shell.pluginRegistry.installedPlugins[id] || null
    }

    var api = pluginShellApiComponent.createObject(null, {
      pluginId: target,
      barConfig: shell.publicBarConfig(),
      _summon: function(requestedId, payloadJson) {
        if (!owns(requestedId)
            && !shell.pluginCloneMaySummon(currentManifest(), requestedId)) return false
        return shell.summon(shell.pluginRegistry.resolveEnabledId(requestedId), payloadJson)
      },
      _hide: function(requestedId) {
        return owns(requestedId)
          ? shell.hide(shell.pluginRegistry.resolveEnabledId(target)) : false
      },
      _toggle: function(requestedId, payloadJson) {
        return owns(requestedId)
          ? shell.toggle(shell.pluginRegistry.resolveEnabledId(target), payloadJson) : false
      },
      _isOpen: function(requestedId) {
        return owns(requestedId)
          ? shell.isPluginOpen(shell.pluginRegistry.resolveEnabledId(target)) : false
      },
      _updateSettings: function(requestedId, settings) {
        return String(requestedId || "") === target
          ? shell.updateEntryInline(target, settings) : false
      }
    })
    if (!api) return null
    var next = ({})
    for (var id in _pluginBarEntryShellApis) next[id] = _pluginBarEntryShellApis[id]
    next[cacheKey] = api
    _pluginBarEntryShellApis = next
    return api
  }

  function pluginShellFor(manifest) {
    if (!manifest || manifest.__isFirstParty) return shell
    var key = String(manifest.id || "")
    if (!key) return null
    return shell.createScopedPluginShell(manifest, key, true, shell.pluginHasBarCapabilities(manifest))
  }

  function pluginRegistryFor(manifest) {
    if (!manifest || manifest.__isFirstParty) return shell.pluginRegistry
    var key = String(manifest.id || "")
    if (!key) return null
    if (_pluginRegistryApis[key]) return _pluginRegistryApis[key]

    var api = pluginRegistryApiComponent.createObject(null, {
      pluginId: key,
      manifest: shell.publicPluginManifest(manifest),
      enabled: shell.pluginRegistry.isEnabled(key),
      _entryPointUrl: function(kind) {
        var current = shell.pluginRegistry.installedPlugins[key]
        return current ? shell.pluginRegistry.entryPointUrl(current, kind) : ""
      }
    })
    if (!api) return null

    var next = ({})
    for (var id in _pluginRegistryApis) next[id] = _pluginRegistryApis[id]
    next[key] = api
    _pluginRegistryApis = next
    return api
  }

  function pluginBarWidgetRegistryFor(manifest) {
    if (!manifest || manifest.__isFirstParty) return shell.barWidgetRegistry
    var key = String(manifest.id || "")
    if (!key) return null
    if (_pluginBarWidgetRegistryApis[key]) return _pluginBarWidgetRegistryApis[key]

    var api = pluginBarWidgetRegistryApiComponent.createObject(null, {
      widgets: shell.publicBarWidgetSnapshot(),
      revision: shell.barWidgetRegistry.revision
    })
    if (!api) return null

    var next = ({})
    for (var id in _pluginBarWidgetRegistryApis) next[id] = _pluginBarWidgetRegistryApis[id]
    next[key] = api
    _pluginBarWidgetRegistryApis = next
    return api
  }

  function pluginApiActive(api, plugins) {
    var id = api ? String(api.pluginId || api.ownerPluginId || "") : ""
    var manifest = id ? plugins[id] : null
    return !!manifest && shell.pluginRegistry.isEnabled(id)
  }

  function prunePluginApis() {
    var plugins = shell.pluginRegistry.installedPlugins
    var shellKeys = Object.keys(_pluginShellApis)
    for (var si = 0; si < shellKeys.length; si++) {
      var shellKey = shellKeys[si]
      var shellApi = _pluginShellApis[shellKey]
      var descriptor = _pluginShellApiDescriptors[shellKey]
      var manifest = descriptor ? plugins[descriptor.pluginId] : null
      var barCapabilities = descriptor && descriptor.allowOwnService
        && shell.pluginHasBarCapabilities(manifest)
      var expectedProfile = descriptor
        ? shell.pluginShellCapabilityProfile(manifest, descriptor.allowOwnService, barCapabilities) : ""
      var active = descriptor && manifest && shell.pluginRegistry.isEnabled(descriptor.pluginId)
      if (!active || descriptor.profile !== expectedProfile)
        shell.revokePluginShellApi(shellKey)
    }

    var registryNext = ({})
    for (var registryKey in _pluginRegistryApis) {
      var registryApi = _pluginRegistryApis[registryKey]
      if (shell.pluginApiActive(registryApi, plugins)) registryNext[registryKey] = registryApi
      else if (registryApi && typeof registryApi.destroy === "function") registryApi.destroy()
    }
    _pluginRegistryApis = registryNext

    var widgetNext = ({})
    for (var widgetKey in _pluginBarWidgetRegistryApis) {
      var widgetApi = _pluginBarWidgetRegistryApis[widgetKey]
      if (plugins[widgetKey] && shell.pluginRegistry.isEnabled(widgetKey)) widgetNext[widgetKey] = widgetApi
      else if (widgetApi && typeof widgetApi.destroy === "function") widgetApi.destroy()
    }
    _pluginBarWidgetRegistryApis = widgetNext

    var appNext = ({})
    for (var appKey in _pluginAppLibraryApis) {
      var appApi = _pluginAppLibraryApis[appKey]
      if (shell.pluginApiActive(appApi, plugins)) appNext[appKey] = appApi
      else if (appApi && typeof appApi.destroy === "function") appApi.destroy()
    }
    _pluginAppLibraryApis = appNext

    var barStateNext = ({})
    for (var barStateKey in _pluginBarStateApis) {
      var barStateApi = _pluginBarStateApis[barStateKey]
      if (shell.pluginApiActive(barStateApi, plugins)) barStateNext[barStateKey] = barStateApi
      else if (barStateApi && typeof barStateApi.destroy === "function") barStateApi.destroy()
    }
    _pluginBarStateApis = barStateNext

    var serviceNext = ({})
    for (var serviceKey in _pluginFirstPartyServiceApis) {
      var serviceApi = _pluginFirstPartyServiceApis[serviceKey]
      if (shell.pluginApiActive(serviceApi, plugins)) serviceNext[serviceKey] = serviceApi
      else if (serviceApi && typeof serviceApi.destroy === "function") serviceApi.destroy()
    }
    _pluginFirstPartyServiceApis = serviceNext

    var entryNext = ({})
    for (var entryKey in _pluginBarEntryShellApis) {
      var entryApi = _pluginBarEntryShellApis[entryKey]
      if (entryApi && shell.barEntryConfigured(entryApi.pluginId)) entryNext[entryKey] = entryApi
      else if (entryApi && typeof entryApi.destroy === "function") entryApi.destroy()
    }
    _pluginBarEntryShellApis = entryNext
  }

  function syncPluginApis() {
    shell.prunePluginApis()
    var plugins = shell.pluginRegistry.installedPlugins
    for (var id in _pluginRegistryApis) {
      var registryApi = _pluginRegistryApis[id]
      var manifest = plugins[id]
      registryApi.manifest = shell.publicPluginManifest(manifest)
      registryApi.enabled = !!manifest && shell.pluginRegistry.isEnabled(id)
    }
    for (var widgetId in _pluginBarWidgetRegistryApis) {
      var widgetApi = _pluginBarWidgetRegistryApis[widgetId]
      widgetApi.widgets = shell.publicBarWidgetSnapshot()
      widgetApi.revision = shell.barWidgetRegistry.revision
    }
    for (var shellKey in _pluginShellApis) {
      var shellApi = _pluginShellApis[shellKey]
      var descriptor = _pluginShellApiDescriptors[shellKey]
      var shellManifest = descriptor ? plugins[descriptor.pluginId] : null
      shellApi.barConfig = shell.publicBarConfig()
      shellApi.idleConfig = shell.publicIdleConfigFor(shellManifest)
    }
    for (var entryKey in _pluginBarEntryShellApis)
      _pluginBarEntryShellApis[entryKey].barConfig = shell.publicBarConfig()
  }

  // Reassigned as each service registers, so a binding that reads this before
  // looking a service up by id re-evaluates once that service exists.
  readonly property var services: _services

  function serviceFor(pluginId) {
    return _services[String(pluginId)] || null
  }

  function firstPartyServiceFor(pluginId) {
    return serviceFor(shell.pluginRegistry.resolveEnabledId(pluginId))
  }

  function isAuthenticationService(manifest, pluginId) {
    var key = String(pluginId || (manifest && manifest.id) || "")
    return AuthServiceStore.isTrusted(key)
      || (!!manifest && Array.isArray(manifest.__hostCapabilities)
        && manifest.__hostCapabilities.indexOf("authentication") !== -1)
  }

  function ensureService(pluginId) {
    var key = String(pluginId)
    if (_services[key]) return _services[key]
    var manifest = pluginRegistry && pluginRegistry.installedPlugins
      ? pluginRegistry.installedPlugins[key] : null
    if (!manifest) return null
    if (!Array.isArray(manifest.kinds) || manifest.kinds.indexOf("service") === -1) return null
    if (!manifest.entryPoints || !manifest.entryPoints.service) return null
    var url = pluginRegistry.entryPointUrl(manifest, "service")
    if (!url) return null
    if (_pendingServices[key] && _pendingServices[key].url === url) return null
    var authenticationService = shell.isAuthenticationService(manifest, key)
    if (authenticationService && AuthServiceStore.has(key)) return null

    var token = ({ url: url })
    _pendingServices[key] = token
    var comp = Qt.createComponent(url, Component.PreferSynchronous)
    function finalize() {
      if (comp.status === Component.Loading) return
      var stale = _pendingServices[key] !== token
      if (!stale) delete _pendingServices[key]
      if (stale || comp.status !== Component.Ready) {
        if (!stale) console.warn("service plugin load failed for " + key + ": " + comp.errorString())
        comp.destroy()
        return
      }
      var currentManifest = pluginRegistry && pluginRegistry.installedPlugins
        ? pluginRegistry.installedPlugins[key] : null
      var stillService = currentManifest
        && Array.isArray(currentManifest.kinds)
        && currentManifest.kinds.indexOf("service") !== -1
        && currentManifest.entryPoints
        && currentManifest.entryPoints.service
        && pluginRegistry.entryPointUrl(currentManifest, "service") === url
      if (!stillService || !pluginRegistry.isEnabled(key) || shell.pluginReloading) {
        comp.destroy()
        return
      }
      manifest = currentManifest
      authenticationService = shell.isAuthenticationService(manifest, key)
      if ((authenticationService && AuthServiceStore.has(key))
          || (!authenticationService && _services[key])) {
        comp.destroy()
        return
      }
      // Authentication services and third-party services have no visual
      // parent. Parenting either to serviceHost would let a plugin's object
      // traversal walk between the host and credential-bearing QML.
      var inst = comp.createObject(manifest.__isFirstParty && !authenticationService ? serviceHost : null)
      comp.destroy()
      if (!inst) {
        console.warn("service plugin createObject returned null for", key)
        return
      }
      if ("eshosPath" in inst) inst.eshosPath = shell.eshosPath
      if ("shell" in inst) inst.shell = shell.pluginShellFor(manifest)
      if ("manifest" in inst) inst.manifest = shell.publicPluginManifest(manifest)
      if ("barWidgetRegistry" in inst) inst.barWidgetRegistry = shell.pluginBarWidgetRegistryFor(manifest)
      if ("pluginRegistry" in inst) inst.pluginRegistry = shell.pluginRegistryFor(manifest)
      if (authenticationService) {
        var lockMetadata = manifest && Util.isPlainObject(manifest.eshos) ? manifest.eshos : null
        var isLock = key === "eshos.lock" || (!!lockMetadata && String(lockMetadata.clonedFrom || "") === "eshos.lock")
        if (isLock) {
          var publishLock = function(locked) {
            if (shell.pluginRegistry.resolveEnabledId("eshos.lock") === key) {
              shell._sessionLockPublisherId = key
              shell.sessionLocked = !!locked
            }
          }
          if ("publishSessionLocked" in inst) inst.publishSessionLocked = publishLock
          else {
            var syncLegacy = function() { publishLock(!!inst.locked || !!inst.strandedLock) }
            if (inst.lockedChanged && typeof inst.lockedChanged.connect === "function")
              inst.lockedChanged.connect(syncLegacy)
            if (inst.strandedLockChanged && typeof inst.strandedLockChanged.connect === "function")
              inst.strandedLockChanged.connect(syncLegacy)
            syncLegacy()
          }
        }
        // Never publish lock/polkit through ShellRoot._services. The private JS
        // import retains their lifetime without adding a traversable property
        // or QObject parent back to the host shell.
        AuthServiceStore.put(key, inst)
      } else {
        var snext = ({})
        for (var sk in _services) snext[sk] = _services[sk]
        snext[key] = inst
        _services = snext
      }
    }
    if (comp.status === Component.Loading) {
      comp.statusChanged.connect(finalize)
      return null
    }
    finalize()
    return authenticationService ? null : (_services[key] || null)
  }

  function _syncServices() {
    if (!pluginRegistry || !pluginRegistry.installedPlugins) return
    var plugins = pluginRegistry.installedPlugins
    for (var id in plugins) {
      var m = plugins[id]
      if (!m) continue
      if (!Array.isArray(m.kinds) || m.kinds.indexOf("service") === -1) continue
      if (!m.entryPoints || !m.entryPoints.service) continue
      if (!pluginRegistry.isEnabled(id)) continue
      var authenticationService = shell.isAuthenticationService(m, id)
      if (_services[id]) {
        if (authenticationService) {
          // A service that gains a trusted authentication capability must move
          // out of the host's public service map before it is recreated.
          var published = _services[id]
          if (published && typeof published.destroy === "function") published.destroy()
          var withoutPublished = ({})
          for (var publishedId in _services)
            if (publishedId !== id) withoutPublished[publishedId] = _services[publishedId]
          _services = withoutPublished
        } else {
          // A kept instance outlives the rescan; hand it the fresh manifest.
          var kept = _services[id]
          if (kept && "shell" in kept) kept.shell = shell.pluginShellFor(m)
          if (kept && "manifest" in kept) kept.manifest = shell.publicPluginManifest(m)
          continue
        }
      }
      if (AuthServiceStore.has(id)) {
        if (authenticationService) {
          AuthServiceStore.updateManifest(id, shell.publicPluginManifest(m))
          continue
        }
        // A service that loses its trusted authentication capability can move
        // back to the ordinary service map only after the isolated copy dies.
        AuthServiceStore.destroy(id)
      }
      ensureService(id)
    }
    // Drop services for plugins that have been disabled or removed, or that
    // no longer declare a service entry point.
    for (var existingId in _services) {
      var stillThere = plugins[existingId]
      var stillService = stillThere && Array.isArray(stillThere.kinds)
        && stillThere.kinds.indexOf("service") !== -1
        && stillThere.entryPoints && stillThere.entryPoints.service
      var stillEnabled = stillThere && pluginRegistry.isEnabled(existingId)
      if (stillService && stillEnabled) continue
      var inst = _services[existingId]
      if (inst && typeof inst.destroy === "function") inst.destroy()
      var next = ({})
      for (var k in _services) if (k !== existingId) next[k] = _services[k]
      _services = next
    }
    // Cancel pending async loads for services that are no longer enabled or declared.
    var pendingIds = Object.keys(_pendingServices)
    for (var pi = 0; pi < pendingIds.length; pi++) {
      var pendingId = pendingIds[pi]
      var pendingManifest = plugins[pendingId]
      var stillPendingService = pendingManifest
        && Array.isArray(pendingManifest.kinds)
        && pendingManifest.kinds.indexOf("service") !== -1
        && pendingManifest.entryPoints
        && pendingManifest.entryPoints.service
        && pluginRegistry.isEnabled(pendingId)
        && pluginRegistry.entryPointUrl(pendingManifest, "service") === _pendingServices[pendingId].url
      if (!stillPendingService) delete _pendingServices[pendingId]
    }
    // Authentication services are retained outside the root object graph, so
    // reconcile their disable/remove lifecycle separately from _services.
    var authenticationIds = AuthServiceStore.ids()
    for (var ai = 0; ai < authenticationIds.length; ai++) {
      var authenticationId = authenticationIds[ai]
      var authenticationManifest = plugins[authenticationId]
      var stillAuthenticationService = authenticationManifest
        && Array.isArray(authenticationManifest.kinds)
        && authenticationManifest.kinds.indexOf("service") !== -1
        && authenticationManifest.entryPoints
        && authenticationManifest.entryPoints.service
      if (stillAuthenticationService && pluginRegistry.isEnabled(authenticationId)
          && shell.isAuthenticationService(authenticationManifest, authenticationId)) continue
      AuthServiceStore.destroy(authenticationId)
      if (authenticationId === shell._sessionLockPublisherId) {
        shell._sessionLockPublisherId = ""
        shell.sessionLocked = false
      }
    }
  }

  function serviceKeepLoaded(pluginId) {
    var plugins = pluginRegistry && pluginRegistry.installedPlugins
    var manifest = plugins ? plugins[pluginId] : null
    return !!(manifest && manifest.keepLoaded === true)
  }

  // keepLoaded services (lock, idle, polkit) must survive plugin hot-reload.
  // Destroying eshos.lock drops the ext-session-lock client while Hyprland
  // still holds the lock, which surfaces the crashed-lockscreen fallback.
  function unloadPluginServices() {
    _pendingServices = ({})
    var next = ({})
    for (var existingId in _services) {
      if (serviceKeepLoaded(existingId)) {
        next[existingId] = _services[existingId]
        continue
      }
      var inst = _services[existingId]
      if (inst && typeof inst.destroy === "function") inst.destroy()
    }
    _services = next
    var authenticationIds = AuthServiceStore.ids()
    for (var ai = 0; ai < authenticationIds.length; ai++) {
      var authenticationId = authenticationIds[ai]
      if (!serviceKeepLoaded(authenticationId))
        AuthServiceStore.destroy(authenticationId)
    }
  }

  // One handler, so the order is ours: services before panels and bar
  // widgets. Services are built synchronously, and a synchronous load waits
  // for every asynchronous one queued before it. Behind the panels and
  // widgets, the lock, polkit, notifications and idle all waited for the
  // whole bar to compile before they could answer.
  Connections {
    target: shell.pluginRegistry
    function onPluginsChanged() {
      shell.syncPluginApis()
      if (shell.pluginReloading) return
      shell._syncServices()
      shell.syncPanelEntries()
      shell.syncPluginWidgets()
    }
  }

  Connections {
    target: shell.barWidgetRegistry
    function onChanged() { shell.syncPluginApis() }
  }

  Connections {
    target: shell.appLibrary
    function onAppsChanged() {
      for (var id in shell._pluginAppLibraryApis)
        shell._pluginAppLibraryApis[id].appsChanged()
    }
    function onRemovalNeedsTerminal() {
      for (var id in shell._pluginAppLibraryApis)
        shell._pluginAppLibraryApis[id].removalNeedsTerminal()
    }
  }

  // Writes inline settings to a bar layout entry or top-level plugin entry in
  // shell.json. moduleName is the entry id; settings is the merged plugin
  // state. Returns true if anything actually changed. Compute the proposed
  // new shellConfig in a local clone, and only persist if anything actually
  // changed so reactive bindings do not dirty shell.json unnecessarily.
  function updateEntryInline(moduleName, settings) {
    var stripped = Util.canonicalWidgetId(moduleName)
    var copy = JSON.parse(JSON.stringify(shellConfig || builtinShellConfig))
    if (!Util.isPlainObject(copy.bar)) copy.bar = { layout: {} }
    if (!Util.isPlainObject(copy.bar.layout)) copy.bar.layout = {}
    if (!Array.isArray(copy.plugins)) copy.plugins = []

    var sections = Util.barSections
    var foundInLayout = false
    var dirty = false
    for (var s = 0; s < sections.length; s++) {
      var arr = copy.bar.layout[sections[s]] || []
      for (var i = 0; i < arr.length; i++) {
        if (arr[i] && Util.canonicalWidgetId(arr[i].id) === stripped) {
          var next = { id: stripped }
          for (var k in settings) if (k !== "id") next[k] = settings[k]
          if (JSON.stringify(arr[i]) !== JSON.stringify(next)) {
            arr[i] = next
            dirty = true
          }
          foundInLayout = true
        }
      }
    }
    if (!foundInLayout) {
      for (var j = 0; j < copy.plugins.length; j++) {
        if (copy.plugins[j] && copy.plugins[j].id === stripped) {
          var pnext = { id: stripped }
          for (var pk in settings) if (pk !== "id") pnext[pk] = settings[pk]
          if (JSON.stringify(copy.plugins[j]) !== JSON.stringify(pnext)) {
            copy.plugins[j] = pnext
            dirty = true
          }
        }
      }
    }
    if (!dirty) return false
    persistShellConfig(copy)
    return true
  }

  // ---------------------------------------------------------- on-demand panels

  // openPanelIds is a plain object treated as a set. A plugin id maps to
  // `true` while the panel is summoned; deleting the key (well, building a new
  // object without it) hides it. Reassigning the whole object is required for
  // QML to notice the change.
  property var openPanelIds: ({})

  // Pending payloads to deliver to a plugin's open() once its loader resolves.
  // Keyed by plugin id; the value is an array so two summon() calls before
  // the Loader resolves both reach the plugin in arrival order rather than
  // the second clobbering the first.
  property var pendingPayloads: ({})

  // Bar-widget panels (audio, bluetooth, network, power, monitor, etc.)
  // are mounted inside the bar, not via the panel loader below. Route
  // summon/hide/toggle to the live bar instance so panel hotkeys survive
  // plugin/bar reloads: the bar re-creates the widget, while a fixed IPC
  // target only ever routes to one of the per-monitor instances.
  function isBarWidgetPanelPlugin(pluginId) {
    var plugins = shell.pluginRegistry.installedPlugins
    var m = plugins[String(pluginId || "")]
    if (!m || !Array.isArray(m.kinds)) return false
    if (m.kinds.indexOf("bar-widget") === -1) return false
    // Plugins that are also panel/overlay/menu kinds are owned by the
    // panel loader (e.g. eshos.menu); let that path handle them.
    var loaderKinds = ["panel", "overlay", "menu"]
    for (var i = 0; i < loaderKinds.length; i++) {
      if (m.kinds.indexOf(loaderKinds[i]) !== -1) return false
    }
    return true
  }

  function summon(pluginId, payloadJson) {
    var id = shell.pluginRegistry.resolveEnabledId(pluginId)
    if (!id) return false
    var plugins = shell.pluginRegistry.installedPlugins
    if (!plugins[id]) {
      console.warn("summon: unknown plugin", id)
      return false
    }
    // A disabled plugin has no Loader, so setting openPanelIds would only
    // produce an invisible "open" state that toggle() then has to unwind.
    // Tell the caller plainly instead of silently no-op'ing.
    if (!shell.pluginRegistry.isEnabled(id)) {
      console.warn("summon: plugin not enabled, not summoning:", id)
      return false
    }
    // Bar widgets take no payload; payloadJson is dropped on this path.
    if (shell.isBarWidgetPanelPlugin(id)) {
      var summoned = shell.bar && typeof shell.bar.summonBarWidget === "function"
        && shell.bar.summonBarWidget(id)
      if (!summoned) console.warn("summon: no live bar widget for:", id)
      return summoned === true
    }
    var next = ({})
    for (var k in openPanelIds) next[k] = openPanelIds[k]
    next[id] = true
    openPanelIds = next

    // Stash payload so the Loader.onLoaded handler can hand it to open().
    var pending = ({})
    for (var p in pendingPayloads) pending[p] = pendingPayloads[p].slice()
    var queue = pending[id] || []
    queue.push(payloadJson || "")
    pending[id] = queue
    pendingPayloads = pending

    // If the plugin is keepLoaded and already mounted, deliver immediately.
    deliverIfLoaded(id)
    return true
  }

  function hide(pluginId) {
    var id = shell.pluginRegistry.resolveEnabledId(pluginId)
    if (!id) return false
    if (shell.isBarWidgetPanelPlugin(id)) {
      var hidden = shell.bar && typeof shell.bar.hideBarWidget === "function"
        && shell.bar.hideBarWidget(id)
      if (!hidden) console.warn("hide: no live bar widget for:", id)
      return hidden === true
    }
    invokeIfLoaded(id, "close", null)
    if (!openPanelIds[id]) return true
    var next = ({})
    for (var k in openPanelIds) if (k !== id) next[k] = openPanelIds[k]
    openPanelIds = next
    return true
  }

  function isPluginOpen(pluginId) {
    var id = shell.pluginRegistry.resolveEnabledId(pluginId)
    if (shell.isBarWidgetPanelPlugin(id)) {
      return shell.bar && typeof shell.bar.isBarWidgetOpen === "function"
        ? shell.bar.isBarWidgetOpen(id)
        : false
    }
    var loader = panelLoaders[id]
    if (loader && loader.item && loader.item.opened !== undefined)
      return loader.item.opened === true
    return openPanelIds[id] === true
  }

  function toggle(pluginId, payloadJson) {
    var id = shell.pluginRegistry.resolveEnabledId(pluginId)
    return isPluginOpen(id) ? hide(id) : summon(id, payloadJson)
  }

  // Map of pluginId -> Loader, populated by the Instantiator delegate below.
  property var panelLoaders: ({})

  function registerPanelLoader(pluginId, loader) {
    var next = ({})
    for (var k in panelLoaders) next[k] = panelLoaders[k]
    next[pluginId] = loader
    panelLoaders = next
    deliverIfLoaded(pluginId)
  }

  function unregisterPanelLoader(pluginId) {
    if (!panelLoaders[pluginId]) return
    var next = ({})
    for (var k in panelLoaders) if (k !== pluginId) next[k] = panelLoaders[k]
    panelLoaders = next
  }

  function unloadPanels() {
    for (var id in panelLoaders) hide(id)
    panelEntryModel.clear()
    panelLoaders = ({})
    pendingPayloads = ({})
    openPanelIds = ({})
  }

  function deliverIfLoaded(pluginId) {
    var loader = panelLoaders[pluginId]
    if (!loader || !loader.item) return
    var queue = pendingPayloads[pluginId]
    if (!Array.isArray(queue) || queue.length === 0) return
    if (typeof loader.item.open === "function") {
      for (var i = 0; i < queue.length; i++) {
        try { loader.item.open(queue[i]) } catch (e) {
          console.warn("plugin " + pluginId + " open() threw:", e)
        }
      }
    }
    var next = ({})
    for (var k in pendingPayloads) if (k !== pluginId) next[k] = pendingPayloads[k].slice()
    pendingPayloads = next
  }

  function invokeIfLoaded(pluginId, method, arg) {
    var loader = panelLoaders[pluginId]
    if (!loader || !loader.item) return
    if (typeof loader.item[method] !== "function") return
    try { loader.item[method](arg) } catch (e) {
      console.warn("plugin " + pluginId + " " + method + "() threw:", e)
    }
  }

  function callIfLoaded(pluginId, method, arg) {
    var id = shell.pluginRegistry.resolveEnabledId(pluginId)
    var loader = panelLoaders[id]
    if (!loader || !loader.item) return "unknown"
    if (typeof loader.item[method] !== "function") return "unknown"
    try {
      var result = loader.item[method](arg)
      return result === undefined || result === null ? "ok" : String(result)
    } catch (e) {
      console.warn("plugin " + id + " " + method + "() threw:", e)
      return "error"
    }
  }

  // One Loader per discoverable panel/overlay/menu plugin. Active when the
  // host marks it open. The Loader holds onto the instance while active so the
  // plugin's FloatingWindow + state survive between summons within a session.
  //
  // The entries live in a ListModel synced in place. Handing the Instantiator
  // a fresh array instead rebuilt every panel on every plugin change, four
  // times over during startup: each rebuild started a new asynchronous load of
  // every keepLoaded panel while the last was in flight, so two OSDs could run
  // at once, each registering its IPC handler. A full plugin reload clears
  // the model in unloadPanels, so panels still rebuild from fresh code then.
  ListModel { id: panelEntryModel }

  function syncPanelEntries() {
    var wanted = ({})
    var order = []
    var entries = computePanelEntries()
    for (var i = 0; i < entries.length; i++) {
      var entry = entries[i]
      entry.sourceUrl = String(shell.pluginRegistry.entryPointUrl(entry.manifest, entry.kind) || "")
      wanted[entry.id] = entry
      order.push(entry.id)
    }

    // Keep an entry whose plugin still loads the same way; drop the rest.
    for (var j = panelEntryModel.count - 1; j >= 0; j--) {
      var row = panelEntryModel.get(j)
      var next = wanted[row.pluginId]
      if (next && next.kind === row.entryKind && next.keepLoaded === row.keepLoaded && next.sourceUrl === row.sourceUrl) {
        var loader = panelLoaders[row.pluginId]
        if (loader && loader.item) {
          if ("shell" in loader.item) loader.item.shell = shell.pluginShellFor(next.manifest)
          if ("manifest" in loader.item) loader.item.manifest = shell.publicPluginManifest(next.manifest)
          if ("service" in loader.item) loader.item.service = shell.serviceFor(row.pluginId)
        }
        delete wanted[row.pluginId]
      } else {
        panelEntryModel.remove(j)
      }
    }

    for (var k = 0; k < order.length; k++) {
      var added = wanted[order[k]]
      if (!added) continue
      panelEntryModel.append({ pluginId: added.id, entryKind: added.kind, keepLoaded: added.keepLoaded, sourceUrl: added.sourceUrl })
    }
  }

  function computePanelEntries() {
    var out = []
    var plugins = shell.pluginRegistry.installedPlugins
    var panelKinds = ["panel", "overlay", "menu"]
    for (var id in plugins) {
      var m = plugins[id]
      if (!m || !Array.isArray(m.kinds)) continue
      var matched = false
      for (var i = 0; i < panelKinds.length; i++)
        if (m.kinds.indexOf(panelKinds[i]) !== -1) { matched = true; break }
      if (!matched) continue
      if (!shell.pluginRegistry.isEnabled(id)) continue
      var kind = m.kinds.indexOf("panel") !== -1 ? "panel"
        : (m.kinds.indexOf("overlay") !== -1 ? "overlay" : "menu")
      out.push({ id: id, manifest: m, kind: kind, keepLoaded: m.keepLoaded === true })
    }
    return out
  }

  Instantiator {
    model: panelEntryModel
    active: true

    delegate: QtObject {
      id: panelEntry
      required property string pluginId
      required property string entryKind
      required property bool keepLoaded
      required property string sourceUrl
      // The manifest can be replaced on a rescan without the entry changing.
      readonly property var manifest: shell.pluginRegistry.installedPlugins[pluginId]

      property Loader panelLoader: Loader {
        source: panelEntry.sourceUrl
        active: panelEntry.sourceUrl !== "" && (panelEntry.keepLoaded || shell.openPanelIds[panelEntry.pluginId] === true)
        asynchronous: true
        onLoaded: {
          if (!item) return
          if ("eshosPath" in item) item.eshosPath = shell.eshosPath
          if ("shell" in item) item.shell = shell.pluginShellFor(panelEntry.manifest)
          if ("manifest" in item) item.manifest = shell.publicPluginManifest(panelEntry.manifest)
          if ("barWidgetRegistry" in item) item.barWidgetRegistry = shell.pluginBarWidgetRegistryFor(panelEntry.manifest)
          if ("pluginRegistry" in item) item.pluginRegistry = shell.pluginRegistryFor(panelEntry.manifest)
          // Plugins that pair a panel UI with a service entry read shared
          // state off `service`. Hand them the matching singleton if one was
          // loaded.
          if ("service" in item) item.service = shell.serviceFor(panelEntry.pluginId)
          shell.registerPanelLoader(panelEntry.pluginId, this)
        }
        onStatusChanged: {
          if (status === Loader.Error) {
            // Loader.errorString() reflects the source-load failure even when
            // sourceComponent is null. Surface both so the user sees something
            // actionable instead of a panel that silently refuses to open.
            var detail = errorString && errorString() ? errorString() : ""
            if (!detail && sourceComponent) detail = sourceComponent.errorString()
            console.warn("panel plugin " + panelEntry.pluginId + " failed to load:", detail)
            shell.hide(panelEntry.pluginId)
          }
        }
        Component.onDestruction: shell.unregisterPanelLoader(panelEntry.pluginId)
      }
    }
  }

  // ---------------------------------------------------------- plugin loader

  // Mirror plugin registry state into BarWidgetRegistry whenever it changes.
  // Each enabled plugin with kind "bar-widget" gets a Component created from
  // its manifest entry point and registered under its manifest id. Built-in
  // widgets use the same first-party manifest contract as third-party widgets.
  property var pluginWidgetComponents: ({})

  function syncPluginWidgets() {
    var plugins = shell.pluginRegistry.installedPlugins
    var seen = ({})

    for (var pluginId in plugins) {
      var manifest = plugins[pluginId]
      if (!manifest || !manifest.kinds || manifest.kinds.indexOf("bar-widget") === -1) continue
      if (!shell.pluginRegistry.isEnabled(pluginId)) continue

      var registryKey = String(manifest.id)
      seen[registryKey] = true

      // Already loaded with matching source — leave it alone.
      var existing = pluginWidgetComponents[registryKey]
      var url = shell.pluginRegistry.entryPointUrl(manifest, "barWidget")
      if (!url) {
        console.warn("Plugin " + manifest.id + " has no barWidget entry point")
        continue
      }
      var meta = manifest.barWidget || {}
      meta = {
        displayName: meta.displayName || manifest.name,
        description: meta.description || manifest.description,
        category: meta.category || "Plugin",
        allowMultiple: meta.allowMultiple === true,
        defaults: meta.defaults || {},
        settingsForm: meta.settingsForm || "",
        schema: meta.schema || [],
        pluginId: manifest.id,
        sourceDir: manifest.__sourceDir || "",
        source: "plugin",
        firstParty: !!manifest.__isFirstParty
      }

      var placed = shell.pluginRegistry.inBar(pluginId)
      if (!placed) {
        // Keep metadata in the registry so the bar editor and plugin listings
        // still see the widget, without compiling its QML tree until placed.
        if (existing) {
          if (existing.component && typeof existing.component.destroy === "function")
            existing.component.destroy()
          shell.setPluginWidgetComponent(registryKey, null)
        }
        shell.barWidgetRegistry.register(registryKey, null, meta)
        continue
      }

      // A load already in flight for this URL registers itself when it
      // finishes. Starting a second one produces a second Component for the
      // same widget, and swapping a slot's component rebuilds its item —
      // briefly running two of the widget, each registering its IPC handler.
      if (existing && existing.url === url && !existing.component) continue

      // If the component URL is unchanged, just refresh the metadata in
      // place. We can't skip this even when the URL matches: manifests can
      // change schema, defaults, or sourceDir between rescans, and the
      // settings panel reads metadata from the registry.
      if (existing && existing.url === url && shell.barWidgetRegistry.has(registryKey)) {
        shell.barWidgetRegistry.register(registryKey, existing.component, meta)
        continue
      }

      loadPluginWidget(registryKey, url, meta)
    }

    // Drop registrations and in-flight loads for plugins that are no longer present or enabled,
    // including metadata-only registrations for unplaced widgets not tracked in pluginWidgetComponents.
    var trackedIds = Object.keys(pluginWidgetComponents)
    var registered = shell.barWidgetRegistry.widgets || ({})
    for (var rid in registered) {
      if (registered[rid] && registered[rid].metadata && registered[rid].metadata.source === "plugin"
          && trackedIds.indexOf(rid) === -1)
        trackedIds.push(rid)
    }
    var nextWidgets = null
    for (var i = 0; i < trackedIds.length; i++) {
      var id = trackedIds[i]
      if (seen[id]) continue
      if (shell.barWidgetRegistry.has(id)) shell.barWidgetRegistry.unregister(id)
      if (pluginWidgetComponents[id] !== undefined) {
        if (!nextWidgets) {
          nextWidgets = ({})
          for (var k in pluginWidgetComponents) nextWidgets[k] = pluginWidgetComponents[k]
        }
        delete nextWidgets[id]
      }
    }
    if (nextWidgets) pluginWidgetComponents = nextWidgets
  }

  function unloadPluginWidgets() {
    var registered = shell.barWidgetRegistry.widgets || ({})
    var ids = Object.keys(pluginWidgetComponents)
    for (var rid in registered) {
      if (registered[rid] && registered[rid].metadata && registered[rid].metadata.source === "plugin"
          && ids.indexOf(rid) === -1)
        ids.push(rid)
    }
    for (var i = 0; i < ids.length; i++) shell.barWidgetRegistry.unregister(ids[i])
    pluginWidgetComponents = ({})
  }

  // A rescan asked for while another scan ran; it stays a rescan.
  property bool pluginRescanPending: false

  // The watcher names a plugin by its folder, which need not be its manifest
  // id (Superwhisper's superwhisper-panel folder holds superwhisper.panel).
  function localPluginLoaded(dirName) {
    var dir = String(shell.pluginRegistry.pluginsDir || "").replace(/\/+$/, "") + "/" + dirName
    var installed = shell.pluginRegistry.installedPlugins || ({})
    for (var id in installed) {
      var source = String((installed[id] && installed[id].__sourceDir) || "").replace(/\/+$/, "")
      if (source === dir) return true
    }
    return false
  }

  // Rescan without closing anything: the syncs after the scan add, update and
  // drop plugins in place. Only fresh code needs the full reload, which closes
  // every panel and unloads every service. A first login linking a new
  // plugin's panel (Superwhisper's setup) otherwise closed the menu and
  // blanked the wallpaper.
  function rescanPlugins() {
    if (shell.pluginReloading || shell.pluginRegistry.scanning) {
      shell.pluginRescanPending = true
      return
    }
    shell.pluginRegistry.rescan()
  }

  function reloadPlugins() {
    if (shell.pluginReloading || shell.pluginRegistry.scanning) {
      shell.pluginReloadPending = true
      return
    }
    shell.pluginReloading = true
    shell.unloadPanels()
    shell.unloadPluginServices()
    shell.unloadPluginWidgets()
    Qt.callLater(shell.finishPluginReload)
  }

  function finishPluginReload() {
    if (!shell.pluginReloading) return
    if (shell.pluginRegistry.scanning) {
      shell.pluginReloadPending = true
      return
    }
    if (typeof Qt.clearComponentCache === "function") Qt.clearComponentCache()
    shell.pluginRegistry.rescan()
  }

  Connections {
    target: shell.pluginRegistry
    function onLocalPluginChanged(pluginId) {
      // An edit to a plugin the shell already runs needs its fresh code; a
      // plugin that just appeared only needs adding.
      if (shell.localPluginLoaded(pluginId))
        shell.localPluginNeedsReload = true
      console.log("Local plugin changed:", pluginId)
      localPluginReloadTimer.restart()
    }
    function onScanFinished() {
      shell.initialPluginScanFinished = true
      if (shell.pluginReloadPending) {
        shell.pluginReloadPending = false
        shell.pluginReloading = false
        shell.pluginRescanPending = false
        Qt.callLater(shell.reloadPlugins)
        return
      }
      var wasReloading = shell.pluginReloading
      shell.pluginReloading = false
      if (wasReloading) {
        shell._syncServices()
        shell.syncPanelEntries()
        shell.syncPluginWidgets()
      }
      if (shell.pluginRescanPending) {
        shell.pluginRescanPending = false
        Qt.callLater(shell.rescanPlugins)
      }
    }
  }

  function setPluginWidgetComponent(registryKey, entry) {
    var next = ({})
    for (var k in pluginWidgetComponents) if (k !== registryKey) next[k] = pluginWidgetComponents[k]
    if (entry) next[registryKey] = entry
    pluginWidgetComponents = next
  }

  function loadPluginWidget(registryKey, url, meta) {
    // Claim the key before the component exists. Qt.createComponent is
    // asynchronous and syncPluginWidgets runs several times while the shell
    // starts, so without a marker the later passes cannot tell a load in
    // flight from one that never happened.
    var token = { url: url, component: null }
    setPluginWidgetComponent(registryKey, token)

    var comp = Qt.createComponent(url, Component.Asynchronous)
    function finalize() {
      if (comp.status === Component.Loading) return
      var currentManifest = shell.pluginRegistry.installedPlugins[registryKey]
      var stillWidget = currentManifest
        && Array.isArray(currentManifest.kinds)
        && currentManifest.kinds.indexOf("bar-widget") !== -1
        && shell.pluginRegistry.isEnabled(registryKey)
        && shell.pluginRegistry.entryPointUrl(currentManifest, "barWidget") === url
      if (pluginWidgetComponents[registryKey] !== token || !stillWidget || shell.pluginReloading) {
        if (pluginWidgetComponents[registryKey] === token) shell.setPluginWidgetComponent(registryKey, null)
        comp.destroy()
        return
      }
      if (comp.status === Component.Ready) {
        shell.barWidgetRegistry.register(registryKey, comp, meta)
        shell.setPluginWidgetComponent(registryKey, { url: url, component: comp })
      } else if (comp.status === Component.Error) {
        console.warn("Plugin widget " + registryKey + " failed: " + comp.errorString())
        // Drop the claim so a later rescan can retry.
        shell.setPluginWidgetComponent(registryKey, null)
        shell.pluginRegistry.pluginLoadFailed(registryKey, comp.errorString())
        comp.destroy()
      }
    }
    if (comp.status === Component.Loading) {
      comp.statusChanged.connect(finalize)
    } else {
      finalize()
    }
  }

  // ------------------------------------------------------ global shortcuts
  //
  // Bindings that open a menu route or panel, or step the volume, dispatch
  // these through Hyprland, so a keypress reaches the shell without spawning
  // an IPC client or script. The list is shared with default/hypr/helpers.lua, which binds a
  // route or panel missing from it through the command instead.

  function parseShortcuts(raw) {
    var entries = []
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var match = /^([A-Za-z]+)\s+(\S+)\s*$/.exec(lines[i])
      if (match && ["menu", "panel", "panelAt", "audio", "brightness", "ipc"].indexOf(match[1]) !== -1)
        entries.push({ kind: match[1], target: match[2], name: match[1] + "." + match[2] })
    }
    return entries
  }

  // The IPC targets an ipc shortcut may name, and the service that owns each.
  readonly property var ipcShortcutServices: ({ media: "eshos.media", notifications: "eshos.notifications" })

  function runShortcut(entry) {
    if (entry.kind === "menu") {
      shell.toggle("eshos.menu", JSON.stringify({ menu: entry.target }))
    } else if (entry.kind === "ipc") {
      // "media.next" runs the media service's own IPC handler for next;
      // dotted plugin targets like "eshos.dock.apps" dispatch through
      // IpcRegistry in-process.
      var dot = entry.target.lastIndexOf(".")
      var target = entry.target.slice(0, dot)
      var method = entry.target.slice(dot + 1)
      var service = shell.serviceFor(shell.ipcShortcutServices[target] || "")
      if (service && service.runShortcut(method)) {
        if (target === "notifications" && method === "toggleDnd")
          IpcRegistry.call("eshos.indicators", "refresh", [])
        return
      }
      if (IpcRegistry.call(target, method, []).ran) return
      Util.execArgv(["eshos-shell", target, method])
    } else if (entry.kind === "panelAt") {
      var colon = entry.target.indexOf(":")
      var section = colon >= 0 ? entry.target.slice(0, colon) : "right"
      var index = colon >= 0 ? entry.target.slice(colon + 1) : entry.target
      var id = shell.bar && typeof shell.bar.panelWidgetIdAt === "function"
        ? shell.bar.panelWidgetIdAt(section, index)
        : ""
      if (id) shell.toggle(id, "{}")
    } else if (entry.kind === "brightness") {
      if (!shell.brightnessKeys.handle(entry.target))
        Util.execArgv(["eshos-brightness-display", entry.target === "raise" ? "+5%" : "5%-"])
    } else if (entry.kind === "audio") {
      var media = shell.serviceFor("eshos.media")
      if (!media || !media.handleVolumeKey(entry.target))
        Util.execArgv(["eshos-audio-output-volume", entry.target])
    } else {
      shell.toggle(entry.target, "{}")
    }
  }

  FileView {
    id: shortcutsFile
    path: shell.eshosPath + "/default/eshos/shortcuts"
    watchChanges: true
    onFileChanged: reload()
  }

  // qmllint disable unresolved-type required
  Variants {
    model: shell.parseShortcuts(shortcutsFile.text())

    GlobalShortcut {
      required property var modelData

      appid: "eshos"
      name: modelData.name
      description: modelData.kind === "audio" || modelData.kind === "brightness" ? (modelData.kind === "audio" ? "Volume " : "Brightness ") + modelData.target : (modelData.kind === "ipc" ? "Run " + modelData.target : "Toggle the " + modelData.target + " " + modelData.kind)
      onPressed: shell.runShortcut(modelData)
    }
  }
  // qmllint enable unresolved-type required

  // ------------------------------------------------------------ IPC socket
  //
  // eshos-shell reaches the shell here first: a qs ipc client costs ~45ms
  // to start per call, socat ~5ms. A request is target, method and arguments
  // separated by unit separators and ended by a record separator. The reply is
  // "OK" and the output, or "SKIP" when nothing ran (no such target or
  // function, or the wrong number of arguments), which eshos-shell hands to
  // qs ipc for its exact answer. The socket sits in XDG_RUNTIME_DIR, private
  // to the user like qs ipc's own. Like qs ipc, it belongs to one shell: the
  // one running this config on this display. eshos-shell derives the same
  // name from the same two values.
  readonly property string ipcSocketPath: Quickshell.env("XDG_RUNTIME_DIR") + "/eshos-shell-"
    + Qt.md5(shell.eshosPath + "/shell\n" + Quickshell.env("WAYLAND_DISPLAY")).slice(0, 16) + ".sock"

  SocketServer {
    active: shell.eshosPath !== ""
    path: shell.ipcSocketPath

    handler: Socket {
      id: connection

      parser: SplitParser {
        splitMarker: "\u001e"
        onRead: function(data) {
          var fields = String(data).split("\u001f")
          var result = fields.length >= 2 ? IpcRegistry.call(fields[0], fields[1], fields.slice(2)) : { ran: false }
          connection.write(result.ran ? "OK\u001f" + result.output + "\u001e" : "SKIP\u001e")
          connection.flush()
          connection.connected = false
        }
      }
    }
  }

  // --------------------------------------------------- image selector IPC

  function imagePickerItem() {
    var loader = panelLoaders["eshos.image-picker"]
    return loader && loader.item ? loader.item : null
  }

  ShellIpc {
    target: "image-selector"

    function open(imageDirs: string,
                  imageRowsB64: string,
                  selectedImage: string,
                  selectionFile: string,
                  doneFile: string,
                  showLabels: string,
                  filterable: string): string {
      var payload = JSON.stringify({
        imageDirs: imageDirs,
        imageRows: Util.decodeBase64(imageRowsB64),
        selectedImage: selectedImage,
        selectionFile: selectionFile,
        doneFile: doneFile,
        showLabels: showLabels,
        filterable: filterable
      })
      return shell.summon("eshos.image-picker", payload) ? "ok" : "unknown"
    }

    function preload(imageRowsB64: string,
                     selectedImage: string,
                     showLabels: string,
                     filterable: string): string {
      var picker = shell.imagePickerItem()
      if (picker && typeof picker.preloadRows === "function") {
        picker.preloadRows(Util.decodeBase64(imageRowsB64), selectedImage,
                           showLabels, filterable)
      }
      return "ok"
    }

    function cancel(doneFile: string): string {
      var picker = shell.imagePickerItem()
      if (picker && typeof picker.closeSelector === "function") {
        picker.closeSelector(doneFile || "")
      } else {
        shell.hide("eshos.image-picker")
      }
      return "ok"
    }

    function ping(): string {
      return "ok"
    }

  }

  // ---------------------------------------------------------- shell IPC

  ShellIpc {
    target: "shell"

    function prepareThemeIntro(fromPath: string, token: string, colorsB64: string, shellB64: string): void {
      shell.bootIntro.prepareTheme(fromPath, token, colorsB64, shellB64)
    }

    // A theme switch whose cover is up hands the rest over: the still, the
    // intro if there is one, the reveal and Hyprland's reload.
    function playThemeIntro(token: string, stillPath: string, introPath: string, prepared: string): string {
      return shell.backgroundSwitch.play(token, stillPath, introPath, prepared)
    }

    // eshos-theme-bg-set's change, with the intro it found or none.
    function switchBackground(path: string, introPath: string): string {
      return shell.backgroundSwitch.switchTo(path, introPath)
    }

    // What the latest background selection names, ahead of the link while
    // its change is still queued or setting up.
    function selectedBackground(): string {
      return shell.backgroundSwitch.selected()
    }

    // A cover is up or revealing, so the screen does not yet show a frame a
    // new switch could capture as its own outgoing cover.
    function themeIntroBusy(): string {
      return shell.backgroundSwitch.busy ? "pending" : "ready"
    }

    function themeIntroStatus(token: string): string {
      return shell.bootIntro.themeStatus(token)
    }

    function themeIntroCoverStatus(token: string): string {
      return shell.bootIntro.themeCoverStatus(token)
    }

    function showShutdownCover(): string {
      return shell.shutdownCover.show()
    }

    function hideShutdownCover(): void {
      shell.shutdownCover.hide()
    }

    function ping(): string {
      return "ok"
    }

    function applyTheme(colorsB64: string, shellB64: string): string {
      if (shell.bootIntro) shell.bootIntro.cancelTheme()
      var background = shell.firstPartyServiceFor("eshos.background")
      if (background && typeof background.setPendingTheme === "function" && typeof background.applyPendingTheme === "function") {
        background.setPendingTheme(colorsB64, shellB64)
        background.applyPendingTheme()
        return "ok"
      }
      var colorsRaw = ""
      var shellRaw = ""
      try { colorsRaw = Qt.atob(String(colorsB64 || "")) } catch (e) { colorsRaw = "" }
      try { shellRaw = Qt.atob(String(shellB64 || "")) } catch (e2) { shellRaw = "" }
      Commons.Colors.loadColors(colorsRaw)
      Commons.Colors.loadShell(shellRaw)
      Style.scheduleRefresh()
      return "ok"
    }

    // Super+I goes through the bar's reader, which keeps a choice made before
    // any text field has focus until one does.
    function cycleInput(direction: string): string {
      return Commons.InputMethodState.cycle(direction === "back") ? "ok" : "not running"
    }

    // Adds, updates and drops plugins in place, leaving running ones alone.
    function rescanPlugins(): void {
      shell.rescanPlugins()
    }

    // Rebuilds every plugin from fresh code, for an update that kept its manifest.
    function reloadPlugins(): void {
      shell.reloadPlugins()
    }

    function reloadConfig(): string {
      userConfigFile.reload()
      return "ok"
    }

    // Named for the two-state toggle it once was; it now cycles the bar
    // background from clear to glassy to opaque and around.
    function toggleBarTransparency(): string {
      if (shell.bar && typeof shell.bar.cycleBackground === "function") {
        shell.bar.cycleBackground()
        return "ok"
      }
      return "no-bar"
    }

    function setPluginEnabled(id: string, enabled: string): string {
      return shell.pluginRegistry.setEnabled(id, enabled === "true") ? "ok" : "unknown"
    }

    function enablePlugin(id: string, placementJson: string): string {
      try {
        var placement = JSON.parse(placementJson || "{}")
        if (shell.pluginRegistry.setEnabled(id, true, placement)) return "ok"
        return shell.pluginRegistry.lastEnableError || "unknown"
      } catch (e) {
        return "invalid placement: " + e
      }
    }

    // Enable, but only where the widget is not on the bar already, so a caller
    // that cannot know whether it ran before leaves a placed widget alone.
    function putBarWidget(id: string, placementJson: string): string {
      try {
        var error = shell.pluginRegistry.putBarWidget(id, JSON.parse(placementJson || "{}"))
        return error ? error : "ok"
      } catch (e) {
        return "invalid placement: " + e
      }
    }

    function moveBarWidget(id: string, placementJson: string): string {
      try {
        var error = shell.pluginRegistry.moveBarWidget(id, JSON.parse(placementJson || "{}"))
        return error ? error : "ok"
      } catch (e) {
        return "invalid placement: " + e
      }
    }

    function setBarWidget(id: string, key: string, valueJson: string, selectorJson: string): string {
      try {
        var value = JSON.parse(valueJson)
        var selector = JSON.parse(selectorJson || "{}")
        var error = shell.pluginRegistry.setBarWidget(id, key, value, selector)
        return error ? error : "ok"
      } catch (e) {
        return "invalid widget setting: " + e
      }
    }

    function listPlugins(): string {
      var out = []
      var plugins = shell.pluginRegistry.installedPlugins
      for (var id in plugins) {
        var kinds = plugins[id].kinds || []
        var isBarOption = Array.isArray(kinds) && kinds.indexOf("bar") !== -1
        var isBarWidget = Array.isArray(kinds) && kinds.indexOf("bar-widget") !== -1
        var active = isBarOption && shell.isActiveBarOption(id)
        var metadata = plugins[id].eshos
        var clonedFrom = Util.isPlainObject(metadata) ? String(metadata.clonedFrom || "") : ""
        out.push({
          id: id,
          name: plugins[id].name,
          kinds: kinds,
          // What `eshos plugin enable/disable` toggles: for a widget that is
          // its place in the bar, not whether its component is loadable.
          enabled: isBarOption ? active
            : (isBarWidget ? shell.pluginRegistry.inBar(id) : shell.pluginRegistry.isEnabled(id)),
          active: active,
          // A bar has no off, only a successor: you leave one by enabling
          // another, so there is nothing for disable to do to it. Said here so
          // that a caller offering the verbs does not have to read kinds and
          // work it out again.
          canDisable: !isBarOption,
          firstParty: !!plugins[id].__isFirstParty,
          clonedFrom: clonedFrom
        })
      }
      // Consumers should not each invent their own presentation order.
      out.sort(function(left, right) {
        var leftName = String(left.name || left.id)
        var rightName = String(right.name || right.id)
        if (leftName < rightName) return -1
        if (leftName > rightName) return 1
        return String(left.id).localeCompare(String(right.id))
      })
      return JSON.stringify(out)
    }

    // Returns the effective shell.json content as JSON. Useful for debugging
    // and for CLI tools that want to inspect the merged state without
    // re-implementing the load logic.
    function listShellConfig(): string {
      return JSON.stringify(shell.shellConfig || {})
    }

    function debugBarGeometry(): string {
      return JSON.stringify(shell.bar && shell.bar.debugBarGeometry ? shell.bar.debugBarGeometry() : [])
    }

    function summon(id: string, payloadJson: string): string {
      return shell.summon(id, payloadJson) ? "ok" : "unknown"
    }

    function hide(id: string): void {
      shell.hide(id)
    }

    function toggle(id: string, payloadJson: string): void {
      shell.toggle(id, payloadJson)
    }

    // A bar section's panels answer to their position as well as their id, so a
    // hotkey can mean "the third panel in the right section" and keep meaning
    // it after the bar is rearranged. Returns the id it acted on, or "unknown"
    // when the section holds no panel at that position.
    function togglePanelAt(section: string, index: string): string {
      var id = shell.bar && typeof shell.bar.panelWidgetIdAt === "function"
        ? shell.bar.panelWidgetIdAt(section, index)
        : ""
      if (!id) return "unknown"
      shell.toggle(id, "{}")
      return id
    }

    function call(id: string, method: string, arg: string): string {
      return shell.callIfLoaded(id, method, arg)
    }
  }
}
ESHOS_FILE

# source: desktop/bin/eshos-desktop-recall
put 755 /usr/share/eshos/bin/eshos-desktop-recall <<'ESHOS_FILE'
#!/usr/bin/python3 -I

# eshos:summary=Reopen your apps and terminals on their workspaces after a reboot
# eshos:args=on|off|toggle|enabled|save|restore|session|freeze

"""Desktop Recall. Off until turned on.

It remembers which apps were open, on which workspace and, for floating
windows, where. For a terminal it also remembers the folder. It never stores
window titles or command lines, and never runs a command again.
"""
import glob
import json
import os
import re
import shlex
import subprocess
import sys
import time
from urllib.parse import urlsplit

HOME = os.path.expanduser("~")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "eshos")
SNAPSHOT = os.path.join(STATE, "desktop-recall.json")
ENABLED = os.path.join(STATE, "desktop-recall.on")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/run/user/%d" % os.getuid()
FROZEN = os.path.join(RUNTIME, "eshos-desktop-recall.freeze")
RESTORED = os.path.join(RUNTIME, "eshos-desktop-recall.restored")
TERMINALS = ("com.mitchellh.ghostty", "alacritty", "kitty", "foot")
SHELLS = ("bash", "zsh", "fish")


def write(path, text):
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    temporary = "%s.%d.tmp" % (path, os.getpid())
    with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as handle:
        handle.write(text)
    os.replace(temporary, path)


def clients():
    out = subprocess.check_output(["hyprctl", "clients", "-j"], timeout=5)
    return [w for w in json.loads(out) if w.get("mapped") and w.get("class")]


def dispatch(command):
    subprocess.run(["hyprctl", "dispatch", command], stdout=subprocess.DEVNULL, timeout=5)


def shell_folders(pid):
    """The folders of the shells under a terminal's process."""
    parents, names = {}, {}
    for stat in glob.glob("/proc/[0-9]*/stat"):
        try:
            with open(stat) as handle:
                text = handle.read()
            number = int(stat.split("/")[2])
            names[number] = text[text.index("(") + 1:text.rindex(")")]
            parents.setdefault(int(text.rsplit(")", 1)[1].split()[1]), []).append(number)
        except (OSError, ValueError):
            pass
    found, todo = [], list(parents.get(pid, []))
    while todo:
        number = todo.pop(0)
        if names.get(number) in SHELLS:
            try:
                found.append(os.readlink("/proc/%d/cwd" % number))
            except OSError:
                pass
        else:
            todo += parents.get(number, [])
    return found


def folder_for(title, folders):
    """A terminal program may own several windows: the title names the folder."""
    for folder in sorted(folders, key=len, reverse=True):
        short = "~" + folder[len(HOME):] if folder.startswith(HOME) else folder
        if title.endswith(short) or title.endswith(folder):
            return folder
    return folders[0] if len(set(folders)) == 1 else HOME


def snapshot(windows, folders_of=shell_folders):
    out = []
    for window in windows:
        name = window["class"]
        workspace = window.get("workspace") or {}
        number = workspace.get("id", 0)
        place = str(number) if number > 0 else str(workspace.get("name", ""))
        # eshOS's own floating helpers are not part of anyone's work.
        if name.startswith("org.eshos.") or not re.fullmatch(r"[0-9]+|special:[A-Za-z0-9_-]+", place):
            continue
        item = {"class": name, "workspace": place}
        if window.get("floating"):
            item["float"] = [int(v) for v in list(window.get("at", [])) + list(window.get("size", []))]
        if name.lower() in TERMINALS:
            item["folder"] = folder_for(window.get("title", ""), folders_of(window.get("pid", 0)))
        out.append(item)
    return out


def save():
    write(SNAPSHOT, json.dumps({"version": 1, "windows": snapshot(clients())}))


def applications():
    """(id, window class it declares, command line) of each installed app."""
    folders = [os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share"]
    folders += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    seen = {}
    for folder in folders:
        for path in glob.glob(os.path.join(folder, "applications", "*.desktop")):
            name = os.path.basename(path)[:-len(".desktop")]
            if name in seen:
                continue
            entry, inside = {}, False
            try:
                with open(path, errors="replace") as handle:
                    for line in handle:
                        if line.startswith("["):
                            inside = line.strip() == "[Desktop Entry]"
                        elif inside and "=" in line:
                            key, _, value = line.strip().partition("=")
                            entry.setdefault(key, value)
            except OSError:
                continue
            seen[name] = (name, entry.get("StartupWMClass", ""), entry.get("Exec", ""))
    return list(seen.values())


def app_for(window_class, apps):
    low = window_class.lower()
    for name, declared, _ in apps:
        if name.lower() == low or declared.lower() == low:
            return name
    # A web app's window is named after its address: chrome-<host>__<path>-<profile>.
    web = re.match(r"(?:chrome|chromium|brave)-(.+?)__", window_class)
    if web:
        for name, _, command in apps:
            try:
                words = shlex.split(command)
            except ValueError:
                continue
            for word in words:
                if urlsplit(word.partition("--app=")[2] or word).hostname == web.group(1).lower():
                    return name
    return None


def launches(saved, open_now, apps):
    """What to start, and where each window that then appears belongs."""
    have = {}
    for window in open_now:
        have[window["class"]] = have.get(window["class"], 0) + 1
    commands, waiting, started = [], [], set()
    for item in saved:
        name = item["class"]
        if have.get(name, 0) > 0:
            have[name] -= 1
            continue
        if name.lower() in TERMINALS:
            folder = item.get("folder") or HOME
            commands.append(["xdg-terminal-exec", "--dir=" + (folder if os.path.isdir(folder) else HOME)])
        else:
            app = app_for(name, apps)
            if not app:
                continue
            # An app restores its own windows: started once, its windows placed.
            if name not in started:
                commands.append(["uwsm-app", "--", app + ".desktop"])
                started.add(name)
        waiting.append(item)
    return commands, waiting


def place(address, item):
    window = 'window = "address:%s"' % address
    if not re.fullmatch(r"0x[0-9a-f]+", address) or not re.fullmatch(r"[0-9]+|special:[A-Za-z0-9_-]+", item["workspace"]):
        return
    dispatch('hl.dsp.window.move({ workspace = "%s", follow = false, %s })' % (item["workspace"], window))
    if len(item.get("float") or []) == 4:
        x, y, width, height = (int(v) for v in item["float"])
        dispatch('hl.dsp.window.float({ action = "set", %s })' % window)
        dispatch("hl.dsp.window.resize({ x = %d, y = %d, %s })" % (width, height, window))
        dispatch("hl.dsp.window.move({ x = %d, y = %d, %s })" % (x, y, window))


def restore():
    try:
        with open(SNAPSHOT) as handle:
            saved = json.load(handle)["windows"]
    except (OSError, ValueError, KeyError):
        return
    open_now = clients()
    commands, waiting = launches(saved, open_now, applications())
    seen = {w["address"] for w in open_now}
    for command in commands:
        try:
            subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        except OSError as error:
            print(error, file=sys.stderr)
        time.sleep(0.4)
    until = time.monotonic() + 45
    while waiting and time.monotonic() < until:
        time.sleep(0.5)
        for window in clients():
            if window["address"] in seen:
                continue
            seen.add(window["address"])
            for item in waiting:
                if item["class"] == window["class"]:
                    place(window["address"], item)
                    waiting.remove(item)
                    break


def frozen():
    try:
        return time.time() - os.path.getmtime(FROZEN) < 60
    except OSError:
        return False


def session():
    """Runs for as long as the desktop does: restores once, then keeps saving."""
    this = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    try:
        with open(RESTORED) as handle:
            done = handle.read() == this
    except OSError:
        done = False
    if not done:
        write(RESTORED, this)
        if os.path.exists(ENABLED):
            time.sleep(4)  # the shell and tray come first
            try:
                restore()
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                print(error, file=sys.stderr)
    failures = 0
    while failures < 3:
        time.sleep(20)
        if not os.path.exists(ENABLED) or frozen():
            continue
        try:
            save()
            failures = 0
        except (OSError, ValueError, subprocess.SubprocessError):
            failures += 1


def notify(text):
    subprocess.run(["eshos-notification-send", text], check=False)


def main(args):
    command = args[0] if len(args) == 1 else ""
    if command == "toggle":
        command = "off" if os.path.exists(ENABLED) else "on"
        notify("Desktop Recall is " + command)
    if command == "on":
        write(ENABLED, "")
        save()
    elif command == "off":
        for path in (ENABLED, SNAPSHOT):
            if os.path.exists(path):
                os.unlink(path)
    elif command == "enabled":
        sys.exit(0 if os.path.exists(ENABLED) else 1)
    elif command == "save":
        save()
    elif command == "restore":
        restore()
    elif command == "session":
        session()
    elif command == "freeze":
        # Shutting down closes every window: keep what was there just before.
        if os.path.exists(ENABLED) and not frozen():
            save()
            write(FROZEN, "")
    else:
        sys.exit("Usage: eshos-desktop-recall on|off|toggle|enabled|save|restore|session|freeze")


if __name__ == "__main__":
    main(sys.argv[1:])
ESHOS_FILE

# source: desktop/bin/eshos-universal-clipboard
put 755 /usr/share/eshos/bin/eshos-universal-clipboard <<'ESHOS_FILE'
#!/usr/bin/python3 -I
# eshos:summary=Send or fetch one clipboard selection over an existing SSH connection to a Tailscale device
# eshos:args=send|fetch [user@]device
"""Explicit transfers only. No listener, persistent clipboard log or automatic sharing."""
import ipaddress
import json
import os
import re
import subprocess as sp
import sys

LIMIT = 8 * 1024 * 1024
TEXT = b"text/plain;charset=utf-8"
PNG = b"image/png"


def destination(spec, status):
    user, _, host = spec.rpartition("@")
    if user and not re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_.-]*", user):
        raise ValueError("Invalid SSH user")
    matches = []
    for peer in (status.get("Peer") or {}).values():
        ips = peer.get("TailscaleIPs") or []
        if peer.get("Online") and host and host in [peer.get("HostName"), peer.get("DNSName", "").rstrip("."), *ips]:
            matches.append(str(ipaddress.ip_address(host if host in ips else ips[0])))
    if len(matches) != 1 or status.get("BackendState") != "Running":
        raise ValueError("Choose one online Tailscale peer")
    return (user + "@" if user else "") + matches[0]


def unlocked():
    if sp.run(["eshos-hyprland-session-locked"], timeout=4).returncode != 1:
        raise ValueError("Unlock both desktops first")


def validate(packet):
    kind, _, data = packet.partition(b"\n")
    if not 0 < len(data) <= LIMIT:
        raise ValueError("Clipboard must be nonempty and no larger than 8 MiB")
    if kind == TEXT and b"\0" not in data:
        data.decode("utf-8")
    elif kind != PNG or not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("Expected UTF-8 text or a PNG")
    return kind, data


def read_clip():
    unlocked()
    types = sp.check_output(["wl-paste", "--list-types"], timeout=4).splitlines()
    mime = next((t for t in (PNG, TEXT, b"text/plain", b"UTF8_STRING") if t in types), None)
    if not mime or b"x-kde-passwordManagerHint" in types:
        raise ValueError("Copy ordinary text or a PNG first")
    with sp.Popen(["timeout", "6", "wl-paste", "--no-newline", "--type", mime], stdout=sp.PIPE) as reader:
        data = reader.stdout.read(LIMIT + 1)
        reader.stdout.close()
        if reader.wait():
            raise ValueError("Could not read the selection")
    packet = (PNG if mime == PNG else TEXT) + b"\n" + data
    validate(packet)
    return packet


def write_clip(packet):
    kind, data = validate(packet)
    unlocked()
    sp.run(["wl-copy", "--type", kind], input=data, stdout=sp.DEVNULL, stderr=sp.DEVNULL, check=True, timeout=6)


def main(args):
    if args in (["receive"], ["provide"]):
        # A noninteractive SSH session doesn't inherit the compositor environment.
        for line in sp.check_output(["systemctl", "--user", "show-environment"], text=True, timeout=4).splitlines():
            key, _, value = line.partition("=")
            if key in ("WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "XDG_RUNTIME_DIR"):
                os.environ[key] = value
        if args == ["receive"]:
            write_clip(sys.stdin.buffer.read(LIMIT + 64))
        else:
            sys.stdout.buffer.write(read_clip())
        return
    if len(args) != 2 or args[0] not in ("send", "fetch"):
        raise ValueError("Usage: eshos-universal-clipboard send|fetch [user@]device")
    peer = destination(args[1], json.loads(sp.check_output(["tailscale", "status", "--json"], timeout=6)))
    ssh = ["timeout", "20", "ssh", "-T", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes",
           "-oConnectTimeout=5", "-oClearAllForwardings=yes", "-oForwardAgent=no", "--", peer]
    if args[0] == "send":
        sp.run(ssh + ["/usr/bin/eshos-universal-clipboard receive"], input=read_clip(), check=True)
    else:
        unlocked()
        with sp.Popen(ssh + ["/usr/bin/eshos-universal-clipboard provide"], stdin=sp.DEVNULL, stdout=sp.PIPE) as reader:
            packet = reader.stdout.read(LIMIT + 64)
            reader.stdout.close()
            if reader.wait():
                raise ValueError("Check the peer’s SSH access and desktop session")
        write_clip(packet)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (ValueError, OSError, sp.SubprocessError) as error:
        sys.exit(str(error))
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/AgentCenterView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/AgentCenterView.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import "../../components"

// Every agent session, this computer's and those sent here: choosing one goes
// to its window. A question OpenCode is waiting on lists its answers under it.
ListPicker {
  id: center
  required property var agents
  placeholder: "Search agents"
  emptyText: "No agents are working"
  rowHeight: 48
  visibleRows: 8

  readonly property var names: ({ codex: "Codex", opencode: "OpenCode" })
  readonly property var states: ({ asking: "Waiting for you", tool: "Running a step", thinking: "Thinking", done: "Done" })

  items: {
    var q = query.trim().toLowerCase()
    var out = []
    var list = agents.sessions
    for (var i = 0; i < list.length; i++) {
      var s = list[i]
      var agent = names[s.agent] || "Claude Code"
      var label = s.title || agent
      var detail = [agent, s.machine || "This computer", states[s.state] || s.state].join("  ·  ")
      if (q && (label + " " + detail).toLowerCase().indexOf(q) < 0) continue
      out.push({ label: label, detail: s.ask ? detail + "  ·  " + s.ask.title : detail, session: s })
      var options = s.ask && (!s.machine || s.answers) ? s.ask.options : []
      for (var j = 0; j < options.length; j++)
        out.push({ label: "↳  " + options[j].label, detail: s.ask.title, session: s, option: options[j] })
    }
    return out
  }

  onChosen: function(entry) {
    if (act.running) return
    var s = entry.session
    if (entry.option) {
      act.command = ["python3", agents.localPath("agent_center.py"), "answer", s.machine || "", s.id,
        s.ask.id, JSON.stringify(entry.option.value)]
      act.done = "Answer sent"
    } else if (s.machine) {
      host.showFeedback("That agent is on " + s.machine, 2200, "system")
      return
    } else {
      act.command = ["python3", agents.localPath("agent_center.py"), "focus", s.agent || "claude", s.id, s.title || ""]
      act.done = ""
    }
    host.view = "rest"
    act.running = true
  }

  Process {
    id: act
    property string done: ""
    stderr: StdioCollector { id: failure; waitForEnd: true }
    onExited: function(code) {
      var text = code === 0 ? done : String(failure.text).trim().split("\n").pop()
      if (text) center.host.showFeedback(text, 2600, "system")
    }
  }

  row: Component {
    Item {
      property var entry: ({})
      property bool selected: false
      Column {
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text {
          width: parent.width
          text: String(entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: center.host.theme.text
          font.family: center.host.theme.textFontFamily
          font.pixelSize: center.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          text: String(entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: entry.session && entry.session.state === "asking" ? center.host.theme.system.orange : center.host.theme.muted
          font.family: center.host.theme.textFontFamily
          font.pixelSize: center.host.theme.size.subheadline
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/agent_center.py
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/agent_center.py <<'ESHOS_FILE'
"""What Agent Center does: answer a session's question, or go to its window.

  agent_center.py answer <machine or ""> <session> <question> <answer as JSON>
  agent_center.py focus <agent> <session> <title>
"""
import glob
import json
import os
import subprocess
import sys
import time

sys.dont_write_bytecode = True
import opencode_live  # noqa: E402


def answer(machine, session, ask, value):
    if not machine:
        opencode_live.reply(session, ask, value)
        return
    # eshos-agent-light's `receive` carries it back over the SSH connection.
    runtime = os.environ.get("XDG_RUNTIME_DIR") or "/run/user/%d" % os.getuid()
    folder = os.path.join(runtime, "eshos-agent-light", "answers." + os.path.basename(machine))
    os.makedirs(folder, mode=0o700, exist_ok=True)
    path = os.path.join(folder, "%d" % time.time_ns())
    with open(path + ".tmp", "w") as handle:
        json.dump({"session": session, "ask": ask, "value": value}, handle)
    os.replace(path + ".tmp", path + ".json")


def session_pid(agent, session):
    """The program holding a Claude Code or Codex session."""
    if agent == "codex":
        for fd in glob.glob("/proc/[0-9]*/fd/*"):
            try:
                target = os.readlink(fd)
            except OSError:
                continue
            if target.endswith(session + ".jsonl"):
                return int(fd.split("/")[2])
        return None
    for path in glob.glob(os.path.expanduser("~/.claude*/sessions/*.json")):
        try:
            with open(path) as handle:
                record = json.load(handle)
            if record["sessionId"] == session and os.path.isdir("/proc/%d" % record["pid"]):
                return record["pid"]
        except (OSError, ValueError, KeyError, TypeError):
            pass
    return None


def parent(pid):
    try:
        with open("/proc/%d/stat" % pid) as handle:
            return int(handle.read().rsplit(")", 1)[1].split()[1])
    except (OSError, IndexError, ValueError):
        return 0


def pick(windows, agent, pid, title, parent=parent):
    """The window a session is most likely in, or None."""
    found = []
    while pid and pid > 1 and not found:
        found = [w for w in windows if w.get("pid") == pid]
        pid = parent(pid)
    if not found and agent == "opencode":
        found = [w for w in windows if "opencode" in (w.get("class", "") + " " + w.get("title", "")).lower()
                 or w.get("title", "").startswith("OC |")]
    # One terminal program can own several windows: the title tells them apart.
    named = [w for w in found if title and title.lower() in w.get("title", "").lower()]
    return (named or found or [None])[0]


def focus(agent, session, title):
    windows = json.loads(subprocess.check_output(["hyprctl", "clients", "-j"], timeout=4))
    window = pick(windows, agent, None if agent == "opencode" else session_pid(agent, session), title)
    if not window or not window.get("address", "").startswith("0x"):
        raise ValueError("No window found for that session")
    subprocess.run(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:%s" })' % window["address"]],
                   check=True, stdout=subprocess.DEVNULL, timeout=4)


if __name__ == "__main__":
    try:
        if len(sys.argv) == 6 and sys.argv[1] == "answer":
            answer(sys.argv[2], sys.argv[3], sys.argv[4], json.loads(sys.argv[5]))
        elif len(sys.argv) == 5 and sys.argv[1] == "focus":
            focus(*sys.argv[2:])
        else:
            sys.exit(__doc__)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
ESHOS_FILE

# source: desktop/default/hypr/bindings/utilities.lua
put 644 /usr/share/eshos/default/hypr/bindings/utilities.lua <<'ESHOS_FILE'
local keyboard = require("default.hypr.keyboard")

o.bind("SUPER + SPACE", "eshOS menu", { menu = "root" })
o.bind("SUPER + CTRL + E", "Emojis", { panel = "eshos.emojis" })
o.bind("SUPER + CTRL + C", "Capture menu", { menu = "capture" })
o.bind("SUPER + CTRL + O", "Toggle menu", { menu = "toggle" })
o.bind("SUPER + CTRL + H", "Hardware menu", { menu = "hardware" })
o.bind("SUPER + SHIFT + code:201", "eshOS menu", { menu = "root" })
o.bind("SUPER + ESCAPE", "System menu", { menu = "system" })
-- The same menu as SUPER + ESCAPE (see island-bindings.lua).
o.bind("XF86PowerOff", "Power menu", "eshos-shell guilhermerisu.island power", { locked = true })
o.bind("SUPER + K", "Keybindings", { menu = "learn.keybindings" })
o.bind("SUPER + G", "Contribution graph", "eshos-shell guilhermerisu.island show github")
o.bind("SUPER + ALT + K", "Tmux keybindings", "eshos-menu-tmux-keybindings")
o.bind("SUPER + CTRL + K", "Herdr keybindings", "eshos-menu-herdr-keybindings")
o.bind("SUPER + CTRL + SPACE", "Background switcher", { menu = "background" })
o.bind("SUPER + CTRL + W", "Background switcher", { menu = "background" })
o.bind("SUPER + SHIFT + CTRL + SPACE", "Theme menu", { menu = "theme" })
o.bind("SUPER + CTRL + T", "Theme menu", { menu = "theme" })
o.bind("SUPER + BACKSPACE", "Toggle transparency on a window", "eshos-hyprland-window-transparency-toggle")
o.bind("SUPER + SHIFT + BACKSPACE", "Toggle window gaps", "eshos-hyprland-window-gaps-toggle")
o.bind("SUPER + CTRL + BACKSPACE", "Toggle single-window square aspect", "eshos-hyprland-window-single-square-aspect-toggle")
o.bind_toggle("SUPER + CTRL + ALT + F", "Toggle full screen desktop", "fullscreen-desktop")

-- Remote desktops: every shortcut here steps aside, so the keys (Super included)
-- reach the other computer. The same chord brings them back.
local function remote_keys(map, message)
  return function()
    hl.dispatch(hl.dsp.submap(map))
    hl.exec_cmd("eshos-osd -i keyboard -m " .. o.shell_quote(message))
  end
end
hl.define_submap("remote-keys", function()
  hl.bind("SUPER + CTRL + ESCAPE", remote_keys("reset", "Shortcuts are back on this computer"))
end)
o.bind("SUPER + CTRL + ESCAPE", "Send all keys to a remote desktop",
  remote_keys("remote-keys", "Remote keys on · Super + Ctrl + Esc to return"))

-- xkbcommon names the comma keysym "comma"; the upper-case "COMMA" does not match.
o.bind("SUPER + comma", "Dismiss, invoke, or focus last notification", { ipc = "notifications.act" })
o.bind("SUPER + SHIFT + comma", "Dismiss all notifications", { ipc = "notifications.dismissAll" })
o.bind("SUPER + CTRL + comma", "Control notifications with the keyboard", { ipc = "notifications.keyboard" })
o.bind("SUPER + ALT + comma", "Dismiss last notification", { ipc = "notifications.dismissOne" })
o.bind("SUPER + SHIFT + ALT + comma", "Open notification history", { ipc = "notifications.showHistory" })
o.bind("SUPER + CTRL + ALT + comma", "Toggle silencing notifications", { ipc = "notifications.toggleDnd" })

o.bind_toggle("SUPER + CTRL + I", "Toggle locking on idle", "idle")
o.bind("SUPER + CTRL + Delete", "Toggle laptop display", "eshos-hyprland-monitor-internal toggle")
o.bind("SUPER + CTRL + ALT + Delete", "Toggle laptop display mirroring", "eshos-hyprland-monitor-internal-mirror toggle")
o.bind("switch:on:Lid Switch", nil, "eshos-system-lid-close", { locked = true })
o.bind("switch:off:Lid Switch", nil, "eshos-hyprland-monitor-clamshell", { locked = true })
-- Apple Silicon reports its lid through the SMC, under its own switch name.
o.bind("switch:on:Apple SMC power/lid events", nil, "eshos-system-lid-close", { locked = true })
o.bind("switch:off:Apple SMC power/lid events", nil, "eshos-hyprland-monitor-clamshell", { locked = true })
-- ChromeOS EC laptops (Googlebooks, Chromebooks) report their lid through cros_ec_buttons.
o.bind("switch:on:cros_ec_buttons", nil, "eshos-system-lid-close", { locked = true })
o.bind("switch:off:cros_ec_buttons", nil, "eshos-hyprland-monitor-clamshell", { locked = true })

o.bind("PRINT", "Screenshot", "eshos-capture-screenshot")
o.bind("SUPER + CTRL + ALT + C", "Screenshot", "eshos-capture-screenshot")
o.bind("SUPER + SHIFT + CTRL + ALT + C", "Screenrecording with no audio", "eshos-capture-screenrecording")
o.bind("ALT + PRINT", "Screenrecording", "eshos-capture-screenrecording --stop-recording || eshos-menu toggle trigger.capture.screenrecord")
o.bind("SUPER + ALT + code:34", "Make webcam overlay smaller", "eshos-capture-webcam-resize smaller")
o.bind("SUPER + ALT + code:35", "Make webcam overlay larger", "eshos-capture-webcam-resize larger")
o.bind("SUPER + PRINT", "Color picker", "pkill hyprpicker || hyprpicker -a")
o.bind("SUPER + CTRL + PRINT", "Extract text (OCR) from screenshot", "eshos-capture-text")

-- Keyboard control for the slurp region picker (see eshos-capture-region).
-- The binds are enabled exactly as long as a selection layer is on screen
-- (slurp opens one per monitor), so they cannot leak or get stuck.
-- They are disabled rather than unbound, since Hyprland's unbind() removes every
-- bind on the chord, the user's own included. Without descriptions, the
-- keybindings menu leaves them out.
local selection_layers = 0
local selection_keys = {
  ["RETURN"] = "--take-window",
  ["CTRL + RETURN"] = "--take-fullscreen",
  ["TAB"] = "--select-window next",
  ["CTRL + TAB"] = "--select-window prev",
  ["LEFT"] = "--select-window left",
  ["RIGHT"] = "--select-window right",
  ["UP"] = "--select-window up",
  ["DOWN"] = "--select-window down",
}
local selection_binds = {}

-- Any unbind of the chord expires the handle, and Hyprland 0.56 dereferences an
-- expired handle in every method but tostring().
local function selection_bind_alive(keybind)
  return keybind ~= nil and tostring(keybind) ~= "HL.Keybind(expired)"
end

hl.on("layer.opened", function(layer)
  if layer.namespace == "selection" then
    selection_layers = selection_layers + 1
    if selection_layers == 1 then
      for keys, mode in pairs(selection_keys) do
        if not selection_bind_alive(selection_binds[keys]) then
          selection_binds[keys] = hl.bind(keys, hl.dsp.exec_cmd("eshos-capture-region " .. mode))
        end
        selection_binds[keys]:set_enabled(true)
      end
    end
  end
end)

hl.on("layer.closed", function(layer)
  if layer.namespace == "selection" and selection_layers > 0 then
    selection_layers = selection_layers - 1
    if selection_layers == 0 then
      for _, keybind in pairs(selection_binds) do
        if selection_bind_alive(keybind) then
          keybind:set_enabled(false)
        end
      end
    end
  end
end)

o.bind("SUPER + CTRL + S", "Share", { menu = "share" })

o.bind("SUPER + CTRL + " .. keyboard.key("PERIOD"), "Transcode", "eshos-transcode")

o.bind("SUPER + CTRL + R", "Set reminder", { menu = "reminder-set" })
o.bind("SUPER + CTRL + ALT + R", "Show reminders", "eshos-reminder show")
o.bind("SUPER + SHIFT + CTRL + R", "Clear reminders", "eshos-reminder clear")

o.bind("SUPER + CTRL + ALT + T", "Show time", "eshos-notification-time")
o.bind("SUPER + CTRL + ALT + B", "Show battery remaining", "eshos-notification-battery")
o.bind("SUPER + CTRL + ALT + W", "Toggle weather", "eshos-notification-weather")

o.bind("SUPER + SHIFT + CTRL + A", "Agent", "eshos-agent --pick")
o.bind("SUPER + CTRL + A", "Audio", { panel = "eshos.audio" })
o.bind("SUPER + CTRL + B", "Bluetooth", { panel = "eshos.bluetooth" })
o.bind("SUPER + CTRL + D", "Display", { panel = "eshos.monitor" })
o.bind("SUPER + CTRL + ALT + D", "Calendar", { panel = "eshos.clock" })
o.bind("SUPER + CTRL + ALT + E", "World clock", { panel = "eshos.elsewhen" })
o.bind("SUPER + CTRL + N", "Network", { panel = "eshos.network" })
o.bind("SUPER + CTRL + P", "Power", { panel = "eshos.power" })
o.bind("SUPER + CTRL + X", "Agents", { panel = "eshos.agents" })
o.bind("SUPER + SHIFT + T", "T3 Code", "uwsm-app -- gtk-launch t3code")

-- The letters above name a panel; the numbers count them. 1 is the leftmost
-- panel in the bar's right section, and a widget with no panel of its own (the
-- tray) is not counted, so the number matches the icon a user would point at.
-- A bar with fewer panels than this leaves the tail of the range doing nothing.
for panel = 1, 9 do
  o.bind(
    "SUPER + CTRL + code:" .. tostring(panel + 9),
    "Bar panel " .. panel,
    { panel_at = "right:" .. panel }
  )
end

o.bind("SUPER + CTRL + Z", "Zoom in", function()
  local zoom = hl.get_config("cursor.zoom_factor") or 1
  hl.config({ cursor = { zoom_factor = zoom + 1 } })
end)

o.bind("SUPER + CTRL + ALT + Z", "Reset zoom", function()
  hl.config({ cursor = { zoom_factor = 1 } })
end)

o.bind("SUPER + CTRL + L", "Lock system", "eshos-system-lock")
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/ReplyField.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/ReplyField.qml <<'ESHOS_FILE'
import QtQuick

// The input and send button that take the place of a notification's buttons
// while you reply. Enter or the button sends; Esc goes back to the buttons.
Item {
  id: field
  required property var theme
  property color ink: theme.text
  property color faint: theme.muted
  property color well: Qt.rgba(1, 1, 1, 0.14)
  property string placeholder: "Reply"
  signal sent(string text)
  signal cancelled()
  signal edited()

  function begin() { input.clear(); Qt.callLater(function() { input.forceActiveFocus() }) }
  function submit() { if (input.text.trim()) field.sent(input.text) }

  implicitHeight: 30

  Rectangle {
    anchors.left: parent.left
    anchors.right: send.left
    anchors.rightMargin: 8
    height: parent.height
    radius: height / 2
    color: field.well
    border.width: 1
    border.color: input.activeFocus ? field.theme.accent : "transparent"
    TextInput {
      id: input
      anchors.fill: parent
      anchors.leftMargin: 12
      anchors.rightMargin: 12
      verticalAlignment: TextInput.AlignVCenter
      clip: true
      maximumLength: 4096
      color: field.ink
      selectionColor: field.theme.accent
      selectedTextColor: field.theme.accentText
      font.family: field.theme.textFontFamily
      font.pixelSize: field.theme.size.body
      onTextEdited: field.edited()
      onAccepted: field.submit()
      Keys.onEscapePressed: field.cancelled()
      Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: !input.text
        text: field.placeholder
        color: field.faint
        font: input.font
      }
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.IBeamCursor
      onPressed: function(mouse) { input.forceActiveFocus(); mouse.accepted = false }
    }
  }

  Rectangle {
    id: send
    anchors.right: parent.right
    width: parent.height
    height: width
    radius: height / 2
    color: field.theme.accent
    opacity: input.text.trim() ? 1 : 0.4
    Text {
      anchors.centerIn: parent
      text: "󰁝"
      color: field.theme.accentText
      font.family: field.theme.fontFamily
      font.pixelSize: Math.round(parent.height * 0.55)
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: field.submit()
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/Island.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/Island.qml <<'ESHOS_FILE'
import QtQuick
import Qt.labs.folderlistmodel
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import "addons"
import "components"
import "services"
import "views"
import "components/Squircle.js" as Squircle
import qs.Commons as EshosCommons  // caelestia
// eshOS's own OSD payload model, so what the island shows matches it.
import "file:///usr/share/eshos/shell/plugins/osd/OsdModel.js" as OsdModel

Item {
  id: root
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null
  property var barWidgetRegistry: null
  property var barConfig: ({})
  property string eshosPath: ""
  // Overall size of the island and everything it opens.
  readonly property real uiScale: 0.7
  // caelestia: in pill style, how far live activities sit in from each end.
  readonly property real caelestiaPillInset: 0
  // caelestia: each screen's island shape, for lockGeometry().
  property var caelestiaIslands: ({})
  function pilotKeyboardWindow() {
    var island = caelestiaIslands[outputName]
    return island ? island.Window.window : null
  }

  // Pilot's stop button takes precedence. The other resting pills are a
  // screen recording, an ongoing addon, downloads or updates, then media.
  readonly property bool resting: view === "rest" && !setup.needsSetup
  readonly property var pilot: addons.root("pilot")
  readonly property bool pilotStopPill: !!pilot && pilot.ongoing && pilot.pillCanStop
  readonly property bool recordingPill: resting && !pilotStopPill && settings.screenRecordingActivity && recorder.active
  readonly property bool restingFree: resting && !pilotStopPill && !recordingPill && !addons.ongoing
  readonly property bool downloadDone: restingFree
    && (downloads.finishedName !== "" || packages.finishedTitle !== "")
  readonly property bool downloadActive: restingFree && (downloads.active || packages.active) && !downloadDone
  readonly property bool downloadPill: downloadDone || downloadActive
  readonly property bool mediaPill: restingFree && !downloadPill && nowPlaying.playing && settings.mediaPill
  // The live-activity pills' height, and the resting clock's.
  readonly property real pillHeight: settings.notch ? 40 : 44
  // restingWidth: what the idle island measures (see restWider), for pills that match it.
  property real restingWidth: 145
  readonly property real clockHeight: clockStacked ? (settings.notch ? 40 : 42) : (settings.notch ? 36 : 40)

  readonly property var nowPlaying: nowPlayingData
  NowPlaying { id: nowPlayingData; shell: root.shell; theme: root.theme }
  readonly property var recorder: screenRecorder
  ScreenRecorder { id: screenRecorder }
  readonly property var downloads: downloadTracker
  DownloadTracker { id: downloadTracker; enabled: root.settings.downloads }
  readonly property var packages: packageTracker
  PackageUpdateTracker { id: packageTracker; enabled: root.settings.systemUpdates }
  Process { id: downloadOpener }
  function openDownloads() {
    if (!downloads.active && downloads.finishedName === "") {
      packages.dismissFinished()
      return
    }
    var path = downloadDone ? downloads.finishedPath : downloads.folder
    downloads.dismissFinished()
    downloadOpener.command = ["sh", "-c", '[ -e "$1" ] && exec xdg-open "$1"; exec xdg-open "$(dirname "$1")"', "sh", path]
    downloadOpener.startDetached()
  }

  readonly property real volume: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    ? Pipewire.defaultAudioSink.audio.volume : -1
  readonly property bool muted: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    && Pipewire.defaultAudioSink.audio.muted)
  readonly property string wantedOutput: String(barConfig.output || "")
  // A configured output that is connected keeps the island; otherwise it
  // follows the focused monitor, and an open view stays where it was opened.
  property string heldOutput: ""
  readonly property bool outputPinned: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === wantedOutput) return true
    return false
  }
  readonly property string outputName: {
    if (outputPinned) return wantedOutput
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === heldOutput) return heldOutput
    var focused = Hyprland.focusedMonitor
    if (focused && focused.name) return String(focused.name)
    return screens.length ? String(screens[0].name) : ""
  }
  readonly property string home: Quickshell.env("HOME")

  readonly property var theme: themeData
  Theme { id: themeData; settings: root.settings; home: root.home }
  readonly property QtObject settings: islandSettings.values
  IslandSettings { id: islandSettings; home: root.home }

  readonly property var clockDate: clock.date
  // The resting pill's text in the chosen Settings → Clock Format (one of
  // clockFormats), following the 24-hour and AM/PM switches.
  readonly property var clockFormats: [
    "time", "stackedDay", "stackedDate", "stackedFull",
    "day", "date", "short", "weekday", "full", "numeric"
  ]
  function isStackedClock(format) {
    return format === "stackedDay" || format === "stackedDate" || format === "stackedFull"
  }
  readonly property bool clockStacked: isStackedClock(settings.clockFormat)
  function formatClockTime(date) {
    var en = Qt.locale("en_US")
    return settings.clock24h ? en.toString(date, "HH:mm:ss")
      : settings.clockAmPm ? en.toString(date, "h:mm:ss AP")
      : en.toString(date, "h:mm:ss AP").replace(/\s*[AP]M$/i, "")
  }
  function formatClockSub(date, format) {
    var en = Qt.locale("en_US")
    switch (format) {
    case "stackedDay": return en.toString(date, "dddd")
    case "stackedDate": return en.toString(date, "d MMM")
    case "stackedFull": return en.toString(date, "ddd d MMM")
    default: return ""
    }
  }
  readonly property string clockTimeText: formatClockTime(clockDate)
  readonly property string clockSubText: formatClockSub(clockDate, settings.clockFormat)
  readonly property string clockWidestText: clockTimeText.length > clockSubText.length ? clockTimeText : clockSubText
  readonly property string clockText: formatClock(clockDate, settings.clockFormat)
  function formatClock(date, format) {
    var en = Qt.locale("en_US")
    var time = formatClockTime(date)
    switch (format) {
    case "stackedDay":
    case "stackedDate":
    case "stackedFull":
      return time + "\n" + formatClockSub(date, format)
    case "day": return en.toString(date, "ddd") + " " + time
    case "date": return en.toString(date, "d MMM") + " " + time
    case "short": return en.toString(date, "ddd d MMM") + " " + time
    case "weekday": return en.toString(date, "dddd") + " " + time
    case "full": return en.toString(date, "ddd d MMM yyyy") + " " + time
    case "numeric": return en.toString(date, "dd/MM/yyyy") + " " + time
    default: return time
    }
  }
  property string view: "rest"
  // Settings opens on settingsPage (and, on Addons, with settingsAddon's
  // options out) the next time it's shown; both are cleared once taken.
  property string settingsPage: ""
  property string settingsAddon: ""
  function openSettings(page, addonId) {
    settingsPage = page || ""
    settingsAddon = addonId || ""
    view = "settings"
  }
  readonly property bool notificationPill: view === "feedback" && feedbackKind === "notification"
  readonly property bool volumePill: view === "feedback" && feedbackKind === "volume"
  readonly property bool osdPill: view === "feedback" && feedbackKind === "osd"
  readonly property bool clipboardPill: view === "feedback" && feedbackKind === "clipboard"
  readonly property bool activityPill: view === "feedback" && feedbackKind === "activity"
  readonly property bool workspacesPill: view === "feedback" && feedbackKind === "workspaces"
  // The addon whose pill is on the island, if any (see addons/Addon.qml):
  // the one shown for a moment, or at rest an ongoing one's.
  readonly property var addonPill: view === "rest" && pilotStopPill ? pilot
    : view === "feedback" ? addons.pillFor(feedbackKind)
    : resting && !recordingPill ? addons.ongoing : null
  onPilotStopPillChanged: if (pilotStopPill && view === "feedback") dismissFeedback()

  // ---------- Workspace switches ----------

  // eshOS's bar's workspaces, for the monitor the island is on: each monitor
  // has 1–10 of its own, which Hyprland numbers in a block of ten per monitor
  // (see default/hypr/monitor-workspaces.lua). 1–5 always, any other of its
  // block that exists, then visitors from an unplugged monitor. Switching
  // shows them for a moment (see WorkspacePill).
  readonly property var islandMonitor: {
    var values = Hyprland.monitors.values
    for (var i = 0; i < values.length; i++) if (values[i].name === outputName) return values[i]
    return Hyprland.focusedMonitor
  }
  readonly property int shownWorkspaceId: islandMonitor && islandMonitor.activeWorkspace ? islandMonitor.activeWorkspace.id : -1
  // Connector -> block, from the file Hyprland keeps them in.
  property var workspaceBlocks: ({})
  function readWorkspaceBlocks(text) {
    var next = {}
    String(text || "").split("\n").forEach(function(line) {
      var fields = line.split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    })
    workspaceBlocks = next
  }
  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || root.home + "/.local/state") + "/eshos/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readWorkspaceBlocks(text())
    onLoadFailed: root.readWorkspaceBlocks("")
  }
  function blockOf(id) { return Math.floor((id - 1) / 10) }
  function workspaceSlot(id) { return (id - 1) % 10 + 1 }
  readonly property int workspaceBlock: {
    var block = islandMonitor ? workspaceBlocks[islandMonitor.name] : undefined
    if (block !== undefined) return block
    return shownWorkspaceId > 0 ? blockOf(shownWorkspaceId) : 0
  }
  readonly property var workspaceIds: {
    var base = workspaceBlock * 10
    var ids = [base + 1, base + 2, base + 3, base + 4, base + 5]
    var guests = []
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id <= 0) continue
      if (blockOf(id) === workspaceBlock) {
        if (ids.indexOf(id) === -1) ids.push(id)
      } else if (values[i].monitor && islandMonitor && values[i].monitor.name === islandMonitor.name) {
        guests.push(id)
      }
    }
    function ascending(a, b) { return a - b }
    return ids.sort(ascending).concat(guests.sort(ascending))
  }
  function focusWorkspace(id) {
    Hyprland.dispatch(islandMonitor && blockOf(id) === workspaceBlock
      ? "o.workspaces.focus(" + workspaceSlot(id) + ", \"" + islandMonitor.name + "\")"
      : "hl.dsp.focus({ workspace = \"" + id + "\" })")
  }
  readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
  onFocusedWorkspaceIdChanged: {
    // A pinned island says nothing about the other monitors' workspaces.
    var elsewhere = outputPinned && Hyprland.focusedMonitor && Hyprland.focusedMonitor.name !== outputName
    if (activities.ready && settings.workspaceHud && focusedWorkspaceId > 0 && !elsewhere) showFeedback("", 1200, "workspaces")
  }

  // ---------- Device live activities: battery, Bluetooth ----------

  readonly property var activities: deviceActivities
  DeviceActivities {
    id: deviceActivities
    settings: root.settings
    onShow: root.showFeedback("", 3200, "activity")
  }


  // Other plugins' bar widgets; the shell opens them through the three
  // functions below (see services/BarWidgetHost).
  readonly property var barWidgets: barWidgetHost
  BarWidgetHost { id: barWidgetHost; host: root }
  function summonBarWidget(id) {
    if (!barWidgetHost.widget(id)) return false
    view = "rest"
    return barWidgetHost.summon(id)
  }
  function hideBarWidget(id) { return barWidgetHost.hide(id) }
  function isBarWidgetOpen(id) { return barWidgetHost.isOpen(id) }

  readonly property var addons: addonHost
  Addons { id: addonHost; host: root; settings: root.settings }

  readonly property var keyboard: keyboardLayout
  KeyboardLayout { id: keyboardLayout }

  readonly property var clipboard: clipboardWatcher
  ClipboardWatcher {
    id: clipboardWatcher
    home: root.home
    settings: root.settings
    onCopied: root.showFeedback("", 2200, "clipboard")
  }

  property bool surfaceContentReady: false
  property string feedback: ""
  property string feedbackKind: ""
  property var surfaceNames: []
  // Once per screen's copy of a view; it stops counting as one when the last
  // copy goes (an addon switched off, a screen unplugged).
  function registerSurface(name) {
    surfaceNames = surfaceNames.concat([name])
  }
  function unregisterSurface(name) {
    var i = surfaceNames.indexOf(name)
    if (i === -1) return
    var next = surfaceNames.slice()
    next.splice(i, 1)
    surfaceNames = next
    if (view === name && next.indexOf(name) === -1) view = "rest"
  }
  readonly property bool surfaceOpen: surfaceNames.indexOf(view) !== -1
  property bool initialized: false
  readonly property bool barHidden: barOffFlag.count > 0
  property bool forceHidden: false
  FolderListModel {
    id: barOffFlag
    folder: "file://" + root.home + "/.local/state/eshos/toggles"
    nameFilters: ["bar-off"]
    showDirs: false
    showHidden: true
  }

  // Auto-hide. The screensaver and fullscreen come live from Wayland and
  // Quickshell's own tracking; only "floating" lives in Hyprland's client
  // list, which Quickshell refetches on request. So while Hide on Tiling is
  // on, a burst of window events asks for it once.
  readonly property bool screensaverActive: ToplevelManager.toplevels.values
    .some(function(t) { return t.appId === "org.eshos.screensaver" })
  readonly property bool autoHideTiling: settings.autoHideTiling
  onAutoHideTilingChanged: if (autoHideTiling) tilingRefreshTimer.restart()
  Connections {
    target: Hyprland
    enabled: root.autoHideTiling
    function onRawEvent(event) {
      var n = String((event && event.name) || "")
      if (["changefloatingmode", "openwindow", "closewindow", "movewindowv2"].indexOf(n) >= 0)
        tilingRefreshTimer.restart()
    }
  }
  Timer {
    id: tilingRefreshTimer
    interval: 60
    onTriggered: Hyprland.refreshToplevels()
  }

  function surfaceOpenFor(v) { return surfaceNames.indexOf(v) !== -1 }

  // Going straight from one view to another, the new one starts halfway
  // through the old one's fade: both are blurred by then (see Surface), so
  // there's no legible overlap and no empty moment.
  property string previousView: "rest"
  property bool switchingSurface: false

  onViewChanged: {
    if (!surfaceOpenFor(view) && view !== "polkit") heldOutput = ""
    else if (!heldOutput) heldOutput = outputName
    if (view === "rest" && updateAnnouncePending) Qt.callLater(announceUpdate)
    surfaceContentReady = false
    switchingSurface = surfaceOpenFor(previousView) && surfaceOpenFor(view)
    previousView = view
    if (switchingSurface) surfaceSwitchEndTimer.restart()
    else surfaceSwitchEndTimer.stop()
    if (surfaceOpenFor(view)) surfaceRevealTimer.restart()
    else surfaceRevealTimer.stop()
  }

  SystemClock { id: clock; precision: SystemClock.Seconds }
  PwObjectTracker { objects: [Pipewire.defaultAudioSink] }

  // A reply being typed in the notification pill holds it, and the keyboard.
  property bool pillReplying: false
  function holdPill(on) {
    pillReplying = on
    if (on) feedbackTimer.stop()
  }
  function showFeedback(message, duration, kind) {
    if (pillReplying || surfaceOpen || pilotStopPill || view === "polkit") return
    if (feedbackKind === "notification" && kind !== "notification" && feedbackTimer.running) return
    feedback = String(message || "")
    feedbackKind = String(kind || "system")
    view = "feedback"
    feedbackTimer.interval = duration || 2800
    feedbackTimer.restart()
  }

  // The HUD shows when the volume or mute state differs from the last one seen
  // on the same output. An output's first reading (at startup, or after
  // switching outputs) is it reporting in, so it's only remembered.
  property var hudSink: null
  property real hudVolume: -1
  property bool hudMuted: false
  function volumeFeedback() {
    var sink = Pipewire.defaultAudioSink
    if (!initialized || !sink || !sink.ready || volume < 0) return
    var changed = hudSink === sink && (volume !== hudVolume || muted !== hudMuted)
    hudSink = sink
    hudVolume = volume
    hudMuted = muted
    if (changed && settings.volumeHud) showFeedback("", 1800, "volume")
  }
  readonly property bool sinkReady: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.ready)
  onVolumeChanged: volumeFeedback()
  onMutedChanged: volumeFeedback()
  onSinkReadyChanged: volumeFeedback()
  Component.onCompleted: {
    initialized = true
    if (autoHideTiling) tilingRefreshTimer.restart()
  }

  // The media service handles the media keys and summons the stock OSD, which
  // is off, so the island watches every player instead: the one that paused,
  // resumed or changed track is the one shown, whichever the service calls
  // active. The pill waits a beat so a skip (title and state changing
  // together) shows once, and a player that is closing (stopping, then
  // vanishing) shows nothing.
  Instantiator {
    model: Mpris.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() { root.mediaFeedback(modelData) }
      function onTrackTitleChanged() { root.mediaFeedback(modelData) }
    }
  }
  function mediaFeedback(player) {
    if (!initialized || !settings.playbackOsd) return
    mediaFeedbackTimer.player = player
    mediaFeedbackTimer.restart()
  }
  Timer {
    id: mediaFeedbackTimer
    interval: 250
    property var player: null
    onTriggered: {
      var players = Mpris.players ? Mpris.players.values : []
      if (!player || players.indexOf(player) < 0 || !root.settings.playbackOsd) return
      var title = String(player.trackTitle || "")
      if (title === "") return
      var artist = String(player.trackArtist || "")
      root.showOsd(JSON.stringify({
        icon: player.isPlaying ? "media-play" : "media-pause",
        message: title + (artist ? " - " + artist : ""),
        duration: "1500"
      }))
    }
  }

  // ---------- eshOS OSD ----------
  //
  // Payloads from the `osd` IPC target (eshos-osd and eshOS's scripts)
  // and from the backlight watch, shown in the island's own pill. Volume and
  // mute payloads are skipped while the sink watcher above covers them.
  property string osdIcon: ""
  property string osdMessage: ""
  property bool osdProgress: false
  property real osdValue: 0
  property real osdMaxValue: 100
  function showOsd(payloadJson) {
    var p
    try { p = JSON.parse(String(payloadJson || "{}")) } catch (e) { return }
    var state = OsdModel.stateForShow(p.icon || "", p.message || "",
      p.value === undefined ? "" : String(p.value),
      p.max === undefined ? "100" : String(p.max),
      p.progressText || "",
      p.duration === undefined ? "" : String(p.duration))
    if (settings.volumeHud && /^(volume|mute)/.test(state.iconKey)) return
    if (!settings.brightnessHud && /^(brightness|display)$/.test(state.iconKey)) return
    osdIcon = state.icon
    osdMessage = state.message
    osdProgress = state.hasProgress
    osdValue = state.value
    osdMaxValue = state.maxValue
    showFeedback("", state.duration > 0 ? state.duration : 1200, "osd")
  }

  readonly property var setup: companionSetup
  CompanionSetup {
    id: companionSetup
    home: root.home
    onFailureBanner: function(row) { root.showBanner(row, 10000) }
  }

  readonly property var updater: islandUpdater
  IslandUpdater {
    id: islandUpdater
    pluginDir: root.setup.pluginDir
    onAvailable: root.announceUpdate()
    onFailed: function(row) { root.showBanner(row, 15000) }
  }
  OsdBridge { id: osdBridge; host: root }
  UsbMonitor {
    onDeviceStatusChanged: function(message) {
      root.showOsd(JSON.stringify({ icon: "󰕓", message: message, duration: 2400 }))
    }
  }
  // The banner waits until nothing else is on the island.
  property bool updateAnnouncePending: false
  function announceUpdate() {
    if (surfaceOpen || view === "feedback") { updateAnnouncePending = true; return }
    updateAnnouncePending = false
    showBanner(updater.bannerRow("A new version is ready. Click to update."), 10000)
  }
  function updateIsland() {
    if (updater.status === "updating") return
    showBanner(updater.bannerRow("Updating Island…"), 120000)
    updater.update()
  }

  Timer {
    id: feedbackTimer
    repeat: false
    onTriggered: {
      if (root.view === "feedback") root.view = "rest"
      root.feedbackKind = ""
    }
  }

  Timer {
    id: surfaceRevealTimer
    interval: root.switchingSurface ? Math.round(root.theme.motionDuration("exit") / 2) : root.theme.contentRevealDelay
    repeat: false
    onTriggered: root.surfaceContentReady = true
  }
  // Once the new view has settled the switch is over, so the view resizing
  // itself afterwards moves as usual.
  Timer {
    id: surfaceSwitchEndTimer
    interval: Math.round(root.theme.motionDuration("exit") / 2) + root.theme.motionDuration("morph")
    repeat: false
    onTriggered: root.switchingSurface = false
  }

  readonly property var notifications: notificationClient
  NotificationClient {
    id: notificationClient
    home: root.home
    historyVisible: root.view === "controls" || root.view === "notifications"
    stacked: root.settings.stackNotifications
    // Keeps the pill in step when the notification is dismissed elsewhere.
    onDismissedElsewhere: if (root.notificationPill) root.dismissFeedback()
    onArrived: function(row) {
      // One with buttons stays long enough to press one.
      if (!root.surfaceOpen) root.showFeedback(String(row.summary || row.app || "Notification"),
        Math.max(root.settings.bannerSeconds * 1000, root.settings.notificationButtons && (row.actions || []).length > 0 ? 8000 : 0), "notification")
    }
  }
  // The island's own banners (setup, updates) in the notification pill.
  function showBanner(row, duration) {
    notifications.last = row
    showFeedback("", duration, "notification")
  }

  function dismissFeedback() {
    feedbackTimer.stop()
    feedbackKind = ""
    view = "rest"
  }
  function dismissPillNotification() {
    var row = notifications.last
    dismissFeedback()
    if (row) notifications.command("dismissKey", row)
  }

  property string menuRoute: "root"

  // A tray app whose own menu the tray view opens straight to (see
  // TrayList), set by a right click on it in the hover capsules.
  property var trayMenuFor: null
  readonly property string hoverMode: settings.hoverStyle ? settings.hoverStyle : settings.hoverCapsules ? "capsules" : settings.hoverExpand ? "expand" : "none"

  function toggleView(name) {
    view = view === name ? "rest" : name
    return view
  }

  // caelestia: lockGeometry() again, for callers inside the shell.
  EshosCommons.ShellIpc {
    target: "caelestia.island"
    function lockGeometry(): string { return caelestiaIslandIpc.lockGeometry() }
  }

  IpcHandler {
    id: caelestiaIslandIpc
    target: "guilhermerisu.island"
    function show(name: string): string {
      // A view that isn't there (a disabled addon's) leaves the island alone.
      if (!root.surfaceOpenFor(name)) return root.view
      if (name === "menu") root.menuRoute = "root"
      return root.toggleView(name)
    }
    function openMenu(route: string): string {
      root.menuRoute = String(route || "root")
      root.view = "menu"
      return root.view
    }
    // An addon's pane in Settings (System Stats, Agents, Displays); again, while it's
    // showing, closes Settings (see SettingsView).
    // For eshos-menu: the same route again closes it.
    function toggleMenu(route: string): string {
      var wanted = String(route || "root")
      if (root.view !== "menu") return openMenu(wanted)
      var same = root.menuRoute === wanted
      root.view = "rest"
      return same ? root.view : openMenu(wanted)
    }
    function closeMenu(): string {
      if (root.view === "menu") root.view = "rest"
      return root.view
    }
    function addonSettings(id: string): string {
      var addon = root.addons.root(id)
      var pages = addon ? addon.settingsPages || [] : []
      if (!pages.length) return root.view
      // Already open: SettingsView takes the page itself (or closes).
      if (root.view === "settings") root.settingsPage = pages[0].title
      else root.openSettings(pages[0].title)
      return root.view
    }
    function toggle(): string { return root.toggleView("controls") }
    function themes(): string { return root.toggleView("themes") }
    function wallpapers(): string { return root.toggleView("wallpapers") }
    function apps(): string { return root.toggleView("apps") }
    function power(): string { return root.toggleView("power") }
    // Ask AI's, while that addon is enabled (see addons/ask).
    function ask(question: string): string {
      var ask = root.addons.root("ask")
      if (ask) ask.ask(question)
      return root.view
    }
    // From services/update.sh, when the update couldn't go ahead.
    function updateFailed(reason: string): string {
      root.updater.fail(reason)
      return "shown"
    }
    function companionStatus(): string { return root.setup.status }
    function installCompanion(): string {
      root.setup.install()
      return "installing"
    }
    function clearNotifications(): string {
      notifications.clearAll()
      return "cleared"
    }
    function toggleFocus(): string {
      var svc = root.shell ? root.shell.firstPartyServiceFor("eshos.notifications") : null
      if (!svc) return "unavailable"
      svc.setDoNotDisturb(!svc.doNotDisturb)
      return svc.doNotDisturb ? "on" : "off"
    }
    // Flips both "Hide automatically" settings together (fullscreen and tiled).
    function toggleAutoHide(): string {
      root.forceHidden = !root.forceHidden
      return root.forceHidden ? "hidden" : "shown"
    }
    // caelestia: the island's shape on screen right now, in screen pixels.
    function lockGeometry(): string {
      var it = root.caelestiaIslands[root.outputName]
      if (!it) return "{}"
      var a = it.mapToItem(null, 0, 0), b = it.mapToItem(null, it.width, it.height)
      var k = (b.x - a.x) / Math.max(1, it.width)
      return JSON.stringify({ screen: root.outputName, x: a.x, y: a.y, w: b.x - a.x, h: b.y - a.y,
        top: Math.max(0, it.topLeftRadius) * k, bottom: Math.max(0, it.radius) * k, notch: !!root.settings.notch,
        view: root.view, pill: it.activePill ? String(it.activePill).split("(")[0] : "", target: it.targetWidth * k })
    }
    function showHistory(): string {
      root.view = "controls"
      return root.view
    }
    function close(): string {
      root.view = "rest"
      return "rest"
    }
  }

  // An open view closes on a click outside the island (see outsideArea),
  // armed a moment after it opens so the click that opened it can't count.
  property bool outsideClickArmed: false
  readonly property bool closesOnOutsideClick: surfaceOpen && outsideClickArmed
  Timer {
    interval: 120
    running: root.surfaceOpen && !root.outsideClickArmed
    onTriggered: root.outsideClickArmed = true
  }
  onSurfaceOpenChanged: if (!surfaceOpen) outsideClickArmed = false
  Variants {
    model: Quickshell.screens
    delegate: Component { Scope {
      id: perScreen
      required property var modelData
      PanelWindow {
        id: window
        screen: perScreen.modelData
        visible: perScreen.modelData.name === root.outputName
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.namespace: "eshos-island"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: (island.activeSurface && island.activeSurface.wantsKeyboard)
            || (root.pilot && root.pilot.receiving) || (root.pillReplying && root.notificationPill)
          ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        readonly property var monitor: Hyprland.monitorFor(screen)
        readonly property var activeWorkspace: (monitor && monitor.activeWorkspace) ? monitor.activeWorkspace : Hyprland.focusedWorkspace

        readonly property bool hasFullscreen: {
          var ws = activeWorkspace
          if (!ws) return false
          if (ws.hasFullscreen) return true
          var tl = ws.toplevels.values
          for (var i = 0; i < tl.length; i++)
            if (tl[i].wayland && tl[i].wayland.fullscreen) return true
          return false
        }
        readonly property bool hasScreensaver: root.screensaverActive

        readonly property bool hasTiled: {
          var ws = activeWorkspace
          var tl = ws ? ws.toplevels.values : []
          for (var i = 0; i < tl.length; i++) {
            var ipc = tl[i].lastIpcObject
            if (ipc && ipc.mapped !== false && !ipc.hidden && !ipc.floating) return true
          }
          return false
        }

        readonly property bool autoHideCondition: (
          root.forceHidden ||
          (root.settings.autoHideFullscreen && hasFullscreen) ||
          hasScreensaver ||
          (root.settings.autoHideTiling && hasTiled)
        )

        property bool edgeRevealed: false
        Timer {
          id: edgeLeaveTimer
          interval: 400
          onTriggered: window.edgeRevealed = false
        }

        readonly property bool isEffectivelyHidden: (root.barHidden || autoHideCondition)
          && (root.view === "rest" || hasScreensaver)
          && !root.pilotStopPill
          && !(root.addons.ongoing && root.addons.ongoing.revealIsland === true)

        // Hover at the top edge can bring a hidden island back.
        readonly property bool revealArmed: isEffectivelyHidden && !hasScreensaver

        readonly property bool islandHidden: isEffectivelyHidden
          && !(revealArmed && edgeRevealed)

        // Only the island takes input, except while a view is open: then the
        // whole screen does, so outsideArea can close it. While the island can
        // auto-hide, revealStrip takes hover input at the edge to slide it back.
        mask: Region {
          item: root.closesOnOutsideClick ? outsideArea : window.islandHidden ? null : island
          regions: [
            Region { item: window.revealArmed ? revealStrip : null },
            Region { item: satellitePill && satellitePill.shown ? satellitePill : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.leftGroup : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.rightGroup : null }
          ]
        }
        // Everything the island draws lives in uiScale-d space, scaled from the
        // top centre so it stays attached to the top edge.
        Item {
          id: uiScaler
          readonly property real s: root.uiScale
          width: parent.width / s
          height: parent.height / s
          x: (parent.width - width) / 2
          y: 0
          scale: s
          transformOrigin: Item.Top
        MouseArea {
          id: outsideArea
          anchors.fill: parent
          enabled: root.closesOnOutsideClick
          acceptedButtons: Qt.AllButtons
          // Clicks on the island's blank space fall through to here too.
          onPressed: function(mouse) {
            // A password prompt hidden this way could not be got back:
            // it stays until it is answered, or closed with its button or Esc.
            if (root.view !== "polkit" && !island.contains(mapToItem(island, mouse.x, mouse.y))) root.view = "rest"
          }
        }

        Item {
          id: revealStrip
          anchors.top: parent.top
          anchors.horizontalCenter: parent.horizontalCenter
          width: Math.max(island.width + 80, 260)
          // Once revealed it reaches down past the island, so the gap above
          // the floating pill still counts as hovering and doesn't hide it.
          height: !window.revealArmed ? 0
            : window.edgeRevealed ? (root.settings.notch ? 0 : 8) + island.height : 4
          visible: height > 0

          HoverHandler {
            id: revealHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
                window.edgeRevealed = true
              } else {
                if (!islandPointerHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
        }

        // While a view is open the island floats over the windows: a soft,
        // wide shadow for depth plus a tight, darker one where it meets them
        // (the resting pill stays flat, like hardware).
        // The tight one is the squircle itself, blurred: a rounded-rect
        // shadow would peek out where the squircle's corners ease in.
        Item {
          x: island.x
          y: island.y + 2
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          opacity: root.surfaceOpen ? 1 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
          layer.enabled: visible
          layer.effect: MultiEffect { blurEnabled: true; blurMax: 8; blur: 1 }
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: Qt.rgba(0, 0, 0, 0.4)
              PathSvg { path: island.outline }
            }
          }
        }
        IslandShadow { shape: island; offset.y: 14; blur: 48; spread: -4; color: Qt.rgba(0, 0, 0, 0.6) }

        // Hovering the resting island splits the bar's items into capsules
        // beside it (see HoverCapsules).
        HoverCapsules {
          id: hoverCapsules
          host: root
          island: island
          shown: (root.hoverMode === "capsules") && island.capsulesShown && !window.islandHidden
          anchors.fill: parent
          // Under the island, so the capsules can start tucked beneath it.
          z: -1
        }

        NotchEar { shape: island }
        NotchEar { shape: island; mirrored: true }

        Rectangle {
          id: island
          Item { Component.onCompleted: root.caelestiaIslands[perScreen.modelData.name] = island }
          x: (parent.width - width) / 2
          // On a spring like the shape, so hiding and showing again quickly
          // turns around smoothly.
          MotionSpring { id: ySpring; theme: root.theme; pace: "standard"; target: window.islandHidden ? -island.height - 20 : root.settings.notch ? 0 : 8 }
          y: ySpring.value
          readonly property Item activeSurface: views.surfaceFor(root.view)
          readonly property Item activePill: pills.active
          readonly property bool glanceHovered: clockHover.hovered || islandPointerHover.hovered || (satellitePill && satellitePill.isHovered)
          property bool glanceActive: false
          readonly property bool hasGlanceItems: glanceBar ? glanceBar.hasItems : false
          Timer {
            id: glanceLeaveTimer
            interval: 180
            onTriggered: island.glanceActive = false
          }
          onGlanceHoveredChanged: {
            if (glanceHovered) {
              glanceLeaveTimer.stop()
              if (root.hoverMode === "expand" && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill) island.glanceActive = true
            } else {
              glanceLeaveTimer.restart()
            }
          }

          readonly property bool capsulesHovered: clockHover.hovered || islandPointerHover.hovered || (hoverCapsules && hoverCapsules.hovered)
          property bool capsulesActive: false
          Timer {
            id: capsulesLeaveTimer
            interval: 180
            onTriggered: island.capsulesActive = false
          }
          // A moment's pause before showing, like macOS's hover reveals, so
          // passing over the island doesn't flash the capsules.
          Timer {
            id: capsulesEnterTimer
            interval: root.theme.scaled(80)
            onTriggered: if (root.hoverMode === "capsules" && root.resting) island.capsulesActive = true
          }
          onCapsulesHoveredChanged: {
            if (capsulesHovered) {
              capsulesLeaveTimer.stop()
              if (!island.capsulesActive) capsulesEnterTimer.restart()
            } else {
              capsulesEnterTimer.stop()
              capsulesLeaveTimer.restart()
            }
          }

          Connections {
            target: root
            function onViewChanged() {
              if (root.view !== "rest" && !(root.volumePill && island.capsulesActive)) {
                island.glanceActive = false
                island.capsulesActive = false
                glanceLeaveTimer.stop()
                capsulesLeaveTimer.stop()
                capsulesEnterTimer.stop()
              }
            }
          }
          readonly property bool hasNonMediaActivePill: pills.active !== null && pills.active !== mediaPillItem
          readonly property bool isGlanceExpanded: island.glanceActive && (root.hoverMode === "expand") && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill
          readonly property bool capsulesShown: island.capsulesActive && (root.hoverMode === "capsules") && (root.resting || root.volumePill)
          // How much wider than a bare time the chosen clock format is; the
          // resting pill and the pills that keep the clock in the middle grow by it.
          readonly property real clockExtra: Math.max(0, Math.ceil(clockLabel.advanceWidth || clockMetrics.advanceWidth) + 56 - 100)
          readonly property real baseGlanceWidth: root.settings.notch ? 420 : 440
          readonly property real glanceWidth: glanceBar && glanceBar.neededWidth > 0
            ? Math.min(baseGlanceWidth + clockExtra, Math.max(180, glanceBar.neededWidth))
            : baseGlanceWidth + clockExtra
          readonly property real targetWidth: activeSurface ? activeSurface.islandWidth
            : island.isGlanceExpanded ? island.glanceWidth
            : activePill ? activePill.pillWidth + (activePill.keepsClock ? clockExtra : 0)
              + (activePill.caelestiaNoInset ? 0 : 2 * root.caelestiaPillInset)
            : root.view === "feedback" ? 280
            : root.setup.needsSetup ? (root.setup.warning.length > 24 ? 320 : 250)
            : 100 + clockExtra + (root.settings.notch ? 45 : 16)  // restWider (caelestia: tighter as a pill)
          readonly property real targetHeight: activeSurface ? activeSurface.islandHeight
            : island.isGlanceExpanded ? (root.mediaPill ? root.pillHeight : root.clockHeight)
            : activePill ? activePill.pillHeight
            : root.view === "rest" ? root.clockHeight : 52
          readonly property real targetRadius: activeSurface && activeSurface.cornerRadius > 0 ? activeSurface.cornerRadius
            : activePill && activePill.pillRadius > 0 ? activePill.pillRadius
            : root.surfaceOpen ? 30 : 38
          readonly property real radiusCap: radiusSpring.value
          radius: Math.min(height / 2, root.settings.notch && !root.surfaceOpen ? Math.min(radiusCap, 16) : radiusCap)
          topLeftRadius: root.settings.notch ? 0 : radius
          topRightRadius: root.settings.notch ? 0 : radius
          readonly property bool lifted: root.view === "rest" && clockHover.hovered && !root.settings.notch && !island.isGlanceExpanded && !island.capsulesShown
          // Lifts a touch under the pointer and squishes while pressed, then
          // springs back past its size on release, like the iPhone's island.
          // The springs run in hundredths, as they settle to a tenth of a unit.
          readonly property bool squished: !root.settings.notch && (islandTap.pressed || squishHold.running)
          Timer { id: squishHold; interval: root.theme.motionDuration("press") }
          MotionSpring { id: liftSpring; theme: root.theme; pace: "quick"; target: island.lifted ? 100 : 0 }
          MotionSpring {
            id: pressSpring
            theme: root.theme
            pace: island.squished ? "press" : "standard"
            bounce: island.squished ? 0 : 0.35
            target: island.squished ? 100 : 0
          }
          scale: root.settings.notch ? 1.0 : (1 + liftSpring.value * 0.00018 - pressSpring.value * 0.0003)
          // With the notch the island hangs from the top edge, so it scales from there.
          transformOrigin: root.settings.notch ? Item.Top : Item.Center
          HoverHandler { id: clockHover; enabled: root.view === "rest" }
          HoverHandler {
            id: islandPointerHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
              } else {
                if (window.edgeRevealed && !revealHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
          // The black itself is the squircle below; the Rectangle only keeps
          // the radius and clipping the pills and views rely on.
          color: "transparent"
          clip: true
          readonly property var cornerRadii: ({ topLeft: topLeftRadius, topRight: topRightRadius, bottomLeft: radius, bottomRight: radius })
          readonly property string outline: Squircle.path(width, height, cornerRadii, 0.6)
          // The same outline inset half a pixel, so a 1px edge stroke lands
          // inside the shape. Only built while the edge shows, so a resting
          // pill's morphs redraw one outline, not two.
          readonly property string edgeOutline: !islandEdge.visible ? ""
            : root.settings.notch ? Squircle.notchPath(width - 1, height - 1, Math.max(0, radius - 0.5), 10, 0.6)
            : Squircle.path(width - 1, height - 1, ({
                topLeft: Math.max(0, topLeftRadius - 0.5), topRight: Math.max(0, topRightRadius - 0.5),
                bottomLeft: Math.max(0, radius - 0.5), bottomRight: Math.max(0, radius - 0.5) }), 0.6)
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: root.theme.background
              Behavior on fillColor { MotionColorAnimation { theme: root.theme } }
              PathSvg { path: island.outline }
            }
          }
          // Width, height and corners ride springs, so a change of mind
          // mid-morph keeps its momentum. Growing, the width leads and the
          // height follows a beat later, each swinging a touch past its size
          // as the Dynamic Island does; shrinking, the height goes first. A
          // pill shrinking back (an activity ending) dips a little under its
          // size before it settles, a shrug; closing a view lands flat.
          // Going from one view to a smaller one is a way back, as quick as a close.
          readonly property bool shrinkingToView: root.switchingSurface && (targetHeight < heightSpring.value - 1 || targetWidth < widthSpring.value - 1)
          readonly property string morphPace: root.surfaceOpen && !shrinkingToView ? "morph" : "collapse"
          MotionSpring { id: widthSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: heightSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: radiusSpring; theme: root.theme; pace: island.morphPace; target: island.targetRadius }
          Timer { id: widthLag; interval: root.theme.morphLag; onTriggered: widthSpring.target = island.targetWidth }
          Timer { id: heightLag; interval: root.theme.morphLag; onTriggered: heightSpring.target = island.targetHeight }
          // A view settles its height over a few frames as it lays out; a
          // lag already counting keeps counting and lands on the latest
          // size, so the height still trails the width by one beat.
          readonly property bool shrugs: !root.surfaceOpen && heightSpring.value <= 120
          onTargetWidthChanged: {
            widthSpring.bounce = targetWidth > widthSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetWidth < widthSpring.value) { if (!widthLag.running) widthLag.start(); return }
            widthLag.stop()
            widthSpring.target = targetWidth
          }
          onTargetHeightChanged: {
            heightSpring.bounce = targetHeight > heightSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetHeight > heightSpring.value) { if (!heightLag.running) heightLag.start(); return }
            heightLag.stop()
            heightSpring.target = targetHeight
          }
          Component.onCompleted: {
            widthSpring.target = widthSpring.value = targetWidth
            heightSpring.target = heightSpring.value = targetHeight
          }
          width: Math.max(40, widthSpring.value)
          height: Math.max(28, heightSpring.value)

          function tap(position) {
            feedbackTimer.stop()
            if (island.activePill) island.activePill.clicked(position)
            else if (root.view === "rest" && root.setup.needsSetup) root.setup.pillClicked()
            else root.view = "controls"
          }

          MouseArea {
            id: islandTap
            anchors.fill: parent
            enabled: root.view === "rest" || root.view === "feedback"
            onPressed: squishHold.restart()
            onClicked: function(mouse) { island.tap(mouse) }
          }

          MultiPointTouchArea {
            id: islandTouch
            anchors.fill: parent
            enabled: islandTap.enabled
            mouseEnabled: false
            maximumTouchPoints: 1
            property bool handled: false
            property bool moved: false
            property bool startedOnNotification: false

            function dispatch(action) {
              Quickshell.execDetached(["hyprctl", "dispatch", action])
            }

            function swipe(point) {
              if (handled) return
              var dx = point.x - point.startX
              var dy = point.y - point.startY
              if (Math.abs(dx) >= 8 || Math.abs(dy) >= 8) {
                moved = true
                touchHold.stop()
              }
              if (Math.abs(dx) >= 32 && Math.abs(dx) > Math.abs(dy) * 1.3) {
                handled = true
                if (startedOnNotification || root.notificationPill) {
                  if (root.notificationPill) root.dismissFeedback()
                  return
                }
                dispatch(dx > 0 ? 'hl.dsp.focus({ workspace = "m-1" })'
                                : 'hl.dsp.focus({ workspace = "m+1" })')
              }
            }

            Timer {
              id: touchHold
              interval: 500
              onTriggered: {
                islandTouch.handled = true
                islandTouch.dispatch('hl.dsp.workspace.toggle_special("special")')
              }
            }

            onPressed: {
              handled = false
              moved = false
              startedOnNotification = root.notificationPill
              touchHold.restart()
            }
            onUpdated: function(points) { if (points.length) swipe(points[0]) }
            onReleased: function(points) {
              touchHold.stop()
              if (!points.length) return
              swipe(points[0])
              if (!handled && !moved) island.tap(points[0])
            }
            onCanceled: touchHold.stop()
            onEnabledChanged: if (!enabled) touchHold.stop()
          }

          // The live activities (see IslandPill); at most one is shown at a time.
          Item {
            id: pills
            anchors.fill: parent
            anchors.leftMargin: active && !active.caelestiaNoInset ? root.caelestiaPillInset : 0
            anchors.rightMargin: anchors.leftMargin
            readonly property Item active: {
              for (var i = 0; i < children.length; i++) if (children[i].shown) return children[i]
              return null
            }
            NotificationPill { host: root; shape: island; anchors.fill: parent }
            VolumeSlider { host: root; anchors.fill: parent }
            OsdPill { host: root; anchors.fill: parent }
            ClipboardPill { host: root; anchors.fill: parent }
            DevicePill { host: root; anchors.fill: parent }
            WorkspacePill { host: root; anchors.fill: parent }
            AddonPills { host: root; anchors.fill: parent }
            RecordingPill { host: root; anchors.fill: parent }
            MediaPill { id: mediaPillItem; host: root; shape: island; anchors.fill: parent }
            DownloadPill { host: root; anchors.fill: parent }
          }

          Binding { id: restingWidthBinding; target: root; property: "restingWidth"; value: island.clockExtra + (root.settings.notch ? 145 : 116) }
          GlanceBar {
            id: glanceBar
            host: root
            shown: island.isGlanceExpanded
            clockWidth: Math.max(clockLabel.width, clockLabel.advanceWidth || clockMetrics.advanceWidth)
            anchors.fill: parent
          }

          IslandLabel { id: clockLabel; host: root; pill: island.activePill; anchors.centerIn: parent }
          TextMetrics { id: clockMetrics; font: clockLabel.font; text: root.clockStacked ? root.clockWidestText : root.clockText }

          Views { id: views; host: root; anchors.fill: parent }
        }
        // A faint light edge around the open island (and banners like
        // notifications), so the fill still reads against a matching
        // wallpaper; fainter on the resting pill while it's lifted.
        Item {
          id: islandEdge
          x: island.x
          y: island.y
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          readonly property bool prominent: root.surfaceOpen || root.view === "feedback"
          opacity: prominent ? 1 : (island.lifted || island.isGlanceExpanded) ? 0.6 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: islandEdge.prominent || island.lifted || island.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
          Shape {
            anchors.fill: parent
            anchors.margins: 0.5
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: 1
              // Same hairline as open-view chrome (cards, wells), so banners
              // don't read brighter than an expanded island.
              strokeColor: root.theme.hairline
              fillColor: "transparent"
              PathSvg { path: island.edgeOutline }
            }
          }
        }

        MediaSatellitePill {
          id: satellitePill
          host: root
          shape: island
          hasMediaInGlance: glanceBar ? (glanceBar.left1Kind === "media" || glanceBar.left2Kind === "media"
            || glanceBar.right1Kind === "media" || glanceBar.right2Kind === "media") : false
        }
        }
      }

      // The strip Hyprland keeps free for the resting island, so tiled windows
      // start under it. Fixed, so views opening and the morph never move the
      // windows; it goes while the island is hidden for good (bar off, or an
      // auto-hide), not with edgeRevealed or an open view. A window of its own
      // because the island's is full-screen with no exclusive zone. An island
      // that follows the focused monitor reserves on all of them, or every
      // change of focus would re-tile two monitors.
      PanelWindow {
        screen: window.screen
        visible: (window.visible || !root.outputPinned) && root.settings.reserveSpace && !root.barHidden && !window.autoHideCondition
        color: "transparent"
        anchors { top: true; left: true; right: true }
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: Math.ceil(((root.settings.notch ? 0 : 8) + root.clockHeight) * root.uiScale)
        implicitHeight: exclusiveZone
        // Nothing to click: the island's own window is above it.
        mask: Region {}
        WlrLayershell.namespace: "eshos-island-reserve"
        WlrLayershell.layer: WlrLayer.Top
      }
    } }
  }

  // A shadow under the island, there while a view is open.
  component IslandShadow: RectangularShadow {
    required property Item shape
    x: shape.x
    y: shape.y
    width: shape.width
    height: shape.height
    radius: shape.radius
    opacity: root.surfaceOpen ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
  }

  // With the notch, a concave corner either side of the island where it
  // meets the top edge; `mirrored` is the right one.
  component NotchEar: Shape {
    id: ear
    required property Item shape
    property bool mirrored: false
    readonly property real r: 10
    visible: root.settings.notch && shape.y > -r
    x: mirrored ? shape.x + shape.width - 0.5 : shape.x - r
    y: shape.y
    width: r + 0.5
    height: r
    property real edgeOpacity: (root.surfaceOpen || root.view === "feedback") ? 1 : (shape.lifted || shape.isGlanceExpanded) ? 0.6 : 0
    Behavior on edgeOpacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen || root.view === "feedback" || shape.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
    // Drawn as the island is, so the two edges antialias alike where they meet.
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeWidth: -1
      fillColor: root.theme.background
      PathSvg {
        readonly property real r: ear.r
        path: ear.mirrored
          ? "M 0 0 L 0 " + r + " L 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0 Z"
          : "M " + (r + 0.5) + " 0 L " + (r + 0.5) + " " + r + " L " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0 Z"
      }
    }
    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      opacity: ear.edgeOpacity
      visible: opacity > 0.01
      ShapePath {
        strokeWidth: 1
        strokeColor: root.theme.hairline
        fillColor: "transparent"
        PathSvg {
          readonly property real r: ear.r
          path: ear.mirrored
            ? "M 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0"
            : "M " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0"
        }
      }
    }
  }
}
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-agent-light /usr/bin/eshos-agent-light
ln -sfn ../share/eshos/bin/eshos-system /usr/bin/eshos-system
ln -sfn ../share/eshos/bin/eshos-desktop-recall /usr/bin/eshos-desktop-recall
ln -sfn ../share/eshos/bin/eshos-universal-clipboard /usr/bin/eshos-universal-clipboard

# Pilot: questions about the screen. The binary is fetched from the
# commit that holds it.
pin=823ee37f4ae3fc409fd748980256233f9745717e
sum=3ef8ea7fded95c2f0016690bad53cdf576e5589ae688d94a99c18f769d099e6a
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot

# The light's service takes the new script now, for whoever is signed in.
while read -r _ user _; do
  systemctl --user --machine="$user@.host" try-restart eshos-agent-light.service ||
    echo "The Caps Lock light updates after $user next signs in."
done < <(loginctl list-users --no-legend)
