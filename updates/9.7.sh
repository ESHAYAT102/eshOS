#!/usr/bin/bash
# eshOS 9.7
# - Alarms with the Lasso sound, repeat days, snooze and Pilot commands, under Trigger > Alarm.
# - Calendar joins the Trigger menu and can pair with a self-hosted Calendar app when a computer is set up for one.
# - Weather has a small Control Center tile.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-alarm
put 755 /usr/share/eshos/bin/eshos-alarm <<'ESHOS_FILE'
#!/usr/bin/python3
"""Local-time alarms. One user service owns the schedule and audio stream."""
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import select
import socket
import subprocess
import sys
import tempfile
import time
import uuid

STATE = Path(os.getenv("XDG_STATE_HOME") or Path.home()/".local/state")/"eshos/alarms.json"
SOCK = Path(os.getenv("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))/"eshos-alarm.sock"
SOUND = Path(__file__).resolve().parents[1]/"default/lasso-alarm.mp3"
DAYS = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")


def repeat_days(mode):
    if mode in ("once", "tomorrow", "daily"):
        return DAYS
    if mode == "weekdays":
        return DAYS[:5]
    selected = set(mode.split(","))
    if not selected.issubset(DAYS):
        raise ValueError("Choose at least one weekday, e.g. Mon,Wed,Fri")
    return tuple(day for day in DAYS if day in selected)


def occurrence(clock, mode, after):
    allowed = repeat_days(mode)
    hour = dt.datetime.strptime(clock, "%H:%M").time()
    day = dt.datetime.fromtimestamp(after).date()
    if mode == "tomorrow":
        day += dt.timedelta(days=1)
    while True:
        stamp = int(dt.datetime.combine(day, hour).timestamp())
        if stamp > after and DAYS[day.weekday()] in allowed:
            return stamp
        day += dt.timedelta(days=1)


def advance(state, row, now):
    if row["repeat"] == "once":
        state["alarms"].remove(row)
    else:
        row["due"] = occurrence(row["clock"], row["repeat"], max(row["due"], now))


def update(state, args, now):
    rows = state["alarms"]
    for row in rows[:]:
        if row["due"] <= now:
            # Allow short delays on resume, without replaying yesterday's alarms.
            if now - row["due"] < 900:
                state["ringing"] = now
            advance(state, row, now)
    rows.sort(key=lambda a: a["due"])
    match args:
        case []:
            return ""
        case ["set", clock, mode]:
            if mode not in ("daily", "weekdays", "once", "tomorrow"):
                mode = ",".join(repeat_days(mode))
            due = occurrence(clock, mode, now)
            repeat = "once" if mode == "tomorrow" else mode
        case ["in", minutes] if 1 <= int(minutes) <= 10080:
            due = now + 60 * int(minutes)
            repeat = "once"
        case ["dismiss"] | ["snooze"]:
            if not state["ringing"]:
                raise ValueError("No alarm is ringing")
            state["ringing"] = 0
            if args[0] == "dismiss":
                return "Alarm dismissed"
            due, repeat = now + 540, "once"
        case ["skip"] | ["skip-tomorrow"]:
            matches = rows
            if args[0] == "skip-tomorrow":
                tomorrow = dt.datetime.fromtimestamp(now).date() + dt.timedelta(days=1)
                matches = [r for r in rows if dt.date.fromtimestamp(r["due"]) == tomorrow]
                if len(matches) > 1:
                    raise ValueError("Multiple alarms tomorrow. Choose one in Alarms.")
            if not matches:
                raise ValueError("No matching alarm")
            advance(state, matches[0], now)
            return "Skipped one alarm"
        case ["clear"]:
            rows.clear()
            return "Alarms cleared"
        case ["remove", key]:
            for row in rows:
                if row["id"] == key:
                    rows.remove(row)
                    return "Alarm removed"
            raise ValueError("Alarm not found")
        case ["show"]:
            lines = ["Alarm ringing"] if state["ringing"] else []
            for r in rows:
                lines.append(time.strftime("%a %-I:%M %p", time.localtime(r["due"])) + " " + r["repeat"])
            return ", ".join(lines) or "No alarms"
        case _:
            raise ValueError("Use set HH:MM once|tomorrow|daily|weekdays|Mon,Wed,Fri, in MINUTES, show, skip, snooze or dismiss")
    if not any(r["due"] == due and r["repeat"] == repeat for r in rows):
        rows.append(dict(id=uuid.uuid4().hex, due=due, repeat=repeat,
                         clock=time.strftime("%H:%M", time.localtime(due))))
    return ("Snoozed until " if args[0] == "snooze" else "Alarm set for ") + time.strftime("%a %-I:%M %p", time.localtime(due))


def save(state, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False, mode="w") as f:
        json.dump(state, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(f.name, path)


def arm(due):
    # Closing this connection disarms only our own wakeup.
    client = socket.socket(socket.AF_UNIX)
    client.settimeout(2)
    try:
        client.connect("/run/eshos-alarm-wake.sock")
        client.sendall(f"{due}\n".encode())
        if client.recv(1) == b"1":
            return client
    except OSError:
        pass
    client.close()
    return None


def serve():
    lock = SOCK.with_suffix(".lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    state = json.loads(STATE.read_text()) if STATE.exists() else dict(alarms=[], ringing=0)
    if STATE.is_symlink() or not isinstance(state.get("alarms"), list) or "ringing" not in state:
        raise ValueError("Unexpected alarm state file")
    # A fresh login only needs the runtime view. Persist on schedule changes.
    persisted = (json.dumps(state["alarms"]), state["ringing"])
    state.pop("volume", None)
    if state["ringing"] < time.time() - 900:
        state["ringing"] = 0
    server = socket.socket(socket.AF_UNIX)
    SOCK.unlink(missing_ok=True)
    server.bind(str(SOCK))
    server.listen()
    player = wake = client = scheduled = None
    retry_at = 0
    previous = ""
    while True:
        now = int(time.time())
        update(state, [], now)
        if client:
            try:
                client.settimeout(1)
                args = json.loads(client.makefile("rb").readline(4096))
                if not isinstance(args, list) or not args or not all(isinstance(a, str) for a in args):
                    raise ValueError("Expected alarm command arguments")
                reply = [True, update(state, args, now)]
            except (OSError, ValueError, TypeError) as exc:
                reply = [False, str(exc)]
        rows = state["alarms"]
        rows.sort(key=lambda a: a["due"])
        due = rows[0]["due"] if rows else None
        if player and (not state["ringing"] or player.poll() is not None):
            player.terminate()
            player.wait()
            player = None
        if state["ringing"] and not player:
            player = subprocess.Popen(["mpv", "--no-config", "--no-video", "--no-terminal",
                "--loop-file=inf", "--audio-client-name=eshOS Alarm", "--volume=100", str(SOUND)])
        if scheduled != due or (wake and select.select([wake], [], [], 0)[0]) or (
                due and not wake and time.monotonic() >= retry_at):
            if wake:
                wake.close()
            wake = arm(due) if due else None
            scheduled = due
            retry_at = time.monotonic() + 30
        state["wake"] = wake is not None
        encoded = json.dumps(state)
        if encoded != previous:
            schedule = (json.dumps(rows), state["ringing"])
            if schedule != persisted:
                save(state, STATE)
                persisted = schedule
            save(state, SOCK.with_suffix(".json"))
            previous = encoded
        if client:
            if reply[0] and due and not wake and args[0] in ("in", "set", "snooze", "show"):
                reply[1] += ". Wake unavailable; keep the computer awake."
            try:
                client.sendall(json.dumps(reply).encode())
            except OSError:
                pass
            client.close()
            client = None
        delay = max(0, min(30, due - time.time())) if due else None
        if player:
            delay = 2 if delay is None else min(delay, 2)
        ready = select.select([server] + ([wake] if wake else []), [], [], delay)[0]
        if server in ready:
            client, _ = server.accept()


def main(args):
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(4)
        conn.connect(str(SOCK))
        conn.sendall(json.dumps(args or ["show"]).encode() + b"\n")
        ok, message = json.load(conn.makefile())
        print(message)
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    if sys.argv[1:] == ["serve"]:
        serve()
    else:
        try:
            main(sys.argv[1:])
        except (OSError, ValueError):
            print("Alarm service unavailable")
            sys.exit(1)
ESHOS_FILE

# source: desktop/bin/eshos-calendar-link
put 755 /usr/share/eshos/bin/eshos-calendar-link <<'ESHOS_FILE'
#!/usr/bin/python3
"""Optional per-user Calendar subscription. Keep the read key out of shell IPC."""
import json
import os
from pathlib import Path
import re
import secrets
import sys
import tempfile
import urllib.error
import urllib.request

USER = str(os.getuid())
PROFILE = Path("/etc/eshos/calendar") / USER
KEY = Path("/var/lib/eshos/calendar") / USER / "read"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def fetch(origin, token, etag):
    request = urllib.request.Request(f"{origin}/api/eshos/{token}.ics")
    if etag and re.fullmatch(r'[\x21-\x7e]{1,128}', etag):
        request.add_header("If-None-Match", etag)
    try:
        with urllib.request.build_opener(NoRedirect).open(request, timeout=10) as response:
            body = response.read(4 * 1024 * 1024 + 1)
            if len(body) <= 4 * 1024 * 1024 and body.startswith(b"BEGIN:VCALENDAR") and body.rstrip().endswith(b"END:VCALENDAR"):
                return dict(status="ready", ics=body.decode(), etag=response.headers.get("ETag", ""))
    except urllib.error.HTTPError as exc:
        if exc.code == 304 and etag:
            return dict(status="ready")
        if exc.code in (404, 410):
            return dict(status="revoked" if exc.code == 410 else "pending")
    return dict(status="offline")


def main(args):
    if not PROFILE.is_file():
        return dict(status="disabled")
    origin = PROFILE.read_text().strip()
    if not re.fullmatch(r"https://[A-Za-z0-9.-]+(:[0-9]+)?", origin):
        return dict(status="disabled")
    if args[0] in ("pair", "resume", "open"):
        from gi.repository import Gio, GLib
        url = origin + "/"
        if args[0] == "resume":
            token = KEY.read_text().strip()
            if not re.fullmatch("[0-9a-f]{64}", token):
                return dict(status="offline")
            url += "#eshos=" + token
        elif args[0] == "pair":
            token = secrets.token_hex(32)
            with tempfile.NamedTemporaryFile(dir=KEY.parent, mode="w", delete=False) as f:
                f.write(token)
            os.replace(f.name, KEY)
            url += "#eshos=" + token
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        bus.call_sync("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                      "org.freedesktop.portal.OpenURI", "OpenURI",
                      GLib.Variant("(ssa{sv})", ("", url, {})), None, Gio.DBusCallFlags.NONE, 5000, None)
        return dict(status="opened")
    if not KEY.exists():
        return dict(status="unpaired")
    token = KEY.read_text().strip()
    if not re.fullmatch("[0-9a-f]{64}", token):
        return dict(status="unpaired")
    return fetch(origin, token, args[1] if len(args) > 1 else "")


if __name__ == "__main__":
    try:
        result = main(sys.argv[1:])
    except Exception:
        # urllib and portal diagnostics can include the private URI.
        result = dict(status="offline")
    print(json.dumps(result, ensure_ascii=False))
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
  "trigger.alarm": {"icon":"󰀠","label":"Alarm","aliases":["alarms","wake up"]},
  "trigger.timer": {"icon":"󰔛","label":"Timer","aliases":["countdown","set timer"],"action":"eshos-shell guilhermerisu.island show timer"},
  "trigger.calendar": {"icon":"󰃭","label":"Calendar","aliases":["agenda","events"],"action":"eshos-shell guilhermerisu.island show calendar"},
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
  "trigger.alarm.set": {"icon":"󰀠","label":"Set one","aliases":["set alarm"],"action":"eshos-shell guilhermerisu.island show alarms"},
  "trigger.alarm.show": {"icon":"󰀠","label":"Show all","action":"eshos-shell guilhermerisu.island show alarm-list"},
  "trigger.alarm.clear": {"icon":"󰀠","label":"Clear all","action":"eshos-shell guilhermerisu.island show alarm-clear"},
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
  "trigger.taildrop": {"icon":"󰒊","label":"Taildrop","aliases":["taildrop","send files","receive files","tailscale files"],"action":"eshos-shell guilhermerisu.island show taildrop"},
  "remove.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","when":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove herdr-app-bin'"},
  "urls.add": {"icon":"+","label":"Add shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut add'"},
  "urls.remove": {"icon":"-","label":"Remove shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut remove'"},
  "urls.edit": {"icon":"󰄟","label":"Edit shortcuts file","action":"eshos-launch-editor ~/.config/eshos/url-shortcuts.json"}
}
ESHOS_FILE

# source: desktop/root/usr/lib/eshos/alarm-wake
put 644 /usr/lib/eshos/alarm-wake <<'ESHOS_FILE'
"""Hold one kernel alarm until the client disconnects or the deadline passes."""
import os
import select
import sys
import time

if select.select([0], [], [], 3)[0]:
    deadline = int(sys.stdin.buffer.readline(16))
    if time.time() < deadline <= time.time() + 9 * 86400:
        fd = os.timerfd_create(8)  # CLOCK_REALTIME_ALARM
        os.timerfd_settime(fd, flags=os.TFD_TIMER_ABSTIME, initial=deadline)
        os.write(1, b"1")
        select.select([0, fd], [], [])
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/system/eshos-alarm-wake.socket
put 644 /usr/lib/systemd/system/eshos-alarm-wake.socket <<'ESHOS_FILE'
[Unit]
Description=eshOS alarm wake requests

[Socket]
ListenStream=/run/eshos-alarm-wake.sock
SocketMode=0660
SocketGroup=wheel
Accept=yes
MaxConnections=16

[Install]
WantedBy=sockets.target
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/system/eshos-alarm-wake@.service
put 644 '/usr/lib/systemd/system/eshos-alarm-wake@.service' <<'ESHOS_FILE'
[Unit]
Description=Wake for a scheduled eshOS alarm

[Service]
DynamicUser=yes
AmbientCapabilities=CAP_WAKE_ALARM
CapabilityBoundingSet=CAP_WAKE_ALARM
NoNewPrivileges=yes
ProtectHome=yes
ProtectSystem=strict
PrivateDevices=yes
PrivateNetwork=yes
StandardInput=socket
StandardOutput=socket
ExecStart=/usr/bin/python3 -I /usr/lib/eshos/alarm-wake
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/user/eshos-alarm.service
put 644 /usr/lib/systemd/user/eshos-alarm.service <<'ESHOS_FILE'
[Unit]
Description=eshOS alarms

[Service]
ExecStart=/usr/bin/eshos-alarm serve
Restart=on-failure
RestartSec=3
UMask=0077

[Install]
WantedBy=default.target
ESHOS_FILE

# source: desktop/shell/Commons/AlarmControls.qml
put 644 /usr/share/eshos/shell/Commons/AlarmControls.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import qs.Commons

ColumnLayout {
  spacing: 8
  Text {
    Layout.alignment: Qt.AlignHCenter
    text: "Alarm   " + Qt.formatTime(new Date(AlarmState.data.ringing * 1000), "h:mm AP")
    color: "#ffab38"
    font.pixelSize: 19
    font.weight: Font.DemiBold
  }
  RowLayout {
    spacing: 8
    Repeater {
      model: ["Snooze · 9 min", "Dismiss"]
      Rectangle {
        required property int index
        required property string modelData
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 38
        radius: 19
        color: index === 0 ? "#ffab38" : "#38383a"
        opacity: hit.pressed ? 0.7 : 1
        Accessible.role: Accessible.Button
        Accessible.name: modelData
        function act() { AlarmState.send([index === 0 ? "snooze" : "dismiss"]) }
        Accessible.onPressAction: act()
        Text {
          anchors.centerIn: parent
          text: parent.modelData
          color: parent.index === 0 ? "#111111" : "white"
          font.pixelSize: 14
          font.weight: Font.Medium
        }
        MouseArea { id: hit; anchors.fill: parent; onClicked: parent.act() }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/Commons/AlarmState.qml
put 644 /usr/share/eshos/shell/Commons/AlarmState.qml <<'ESHOS_FILE'
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
  id: root
  property var data: ({ alarms: [], ringing: 0 })
  readonly property bool ringing: !!data.ringing
  readonly property var alarms: data.alarms
  property string error: ""
  property bool ready: false
  signal saved()
  FileView {
    id: state
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/eshos-alarm.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: root.ready = false
    onLoaded: {
      try {
        root.data = JSON.parse(text())
        root.ready = true
      } catch (_) { root.ready = false }
    }
  }
  Timer { interval: 5000; repeat: true; running: !root.ready; onTriggered: state.reload() }
  function send(args) {
    if (command.running) return
    error = ""
    command.command = ["eshos-alarm"].concat(args)
    command.running = true
  }
  Process {
    id: command
    onExited: function(code) {
      if (code !== 0) root.error = "Couldn’t update alarms. Check the alarm service."
      else if (command.command[1] === "set") root.saved()
      state.reload()
    }
  }
}
ESHOS_FILE

# source: desktop/shell/Commons/qmldir
put 644 /usr/share/eshos/shell/Commons/qmldir <<'ESHOS_FILE'
module qs.Commons
singleton AlarmState 1.0 AlarmState.qml
AlarmControls 1.0 AlarmControls.qml
singleton AudioNodes 1.0 AudioNodes.qml
singleton Border 1.0 Border.qml
singleton Colors 1.0 Colors.qml
singleton I18n 1.0 I18n.qml
singleton InputDevices 1.0 InputDevices.qml
singleton IpcRegistry 1.0 IpcRegistry.qml
singleton InputMethodState 1.0 InputMethodState.qml
singleton Style 1.0 Style.qml
singleton UntypedInput 1.0 UntypedInput.qml
singleton Util 1.0 Util.qml
ShellIpc 1.0 ShellIpc.qml
Translations 1.0 Translations.qml
WatchedFile 1.0 WatchedFile.qml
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
    { id: "hex", name: "Hex", icon: "󰍬", color: "#ff453a", default: true, source: "hex/HexAddon.qml",
      description: "Show Hex dictation status in Control Center" },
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
    { id: "alarms", name: "Alarms", icon: "󰀠", color: "#ff9f0a", default: true, source: "alarms/AlarmsAddon.qml",
      description: "Schedule alarms, snooze or dismiss them on the island" },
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
    if (id === "hex" && saved.hex === undefined && saved.voxtype !== undefined) return !!saved.voxtype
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

# source: desktop/shell/addons/guilhermerisu.island/addons/alarms/AlarmView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/alarms/AlarmView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import qs.Commons
import "../../components"

ColumnLayout {
  id: page
  required property var host
  readonly property var theme: host.theme
  property int hour: 7
  readonly property int displayHour: hour % 12 || 12
  readonly property string period: hour < 12 ? "AM" : "PM"
  function togglePeriod() { hour = (hour + 12) % 24 }
  property int minute: 0
  property int mode: 0
  readonly property var days: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  property int selected: 0
  readonly property bool canSave: mode !== 3 || selected !== 0
  property string route: "alarms"
  readonly property bool picker: route === "alarms"
  readonly property bool clearing: route === "alarm-clear"
  property bool active: host && host.view === route
  property bool expanded: false
  property bool editMinute: false
  readonly property color tint: theme.system.orange
  onActiveChanged: if (active) {
    expanded = false
    mode = 0
    selected = 0
    Qt.callLater(function() { page.forceActiveFocus() })
  }
  Connections {
    target: AlarmState
    function onSaved() { if (page.active) page.host.view = "rest" }
  }
  function save() {
    if (!picker) return
    if (!canSave) { expanded = true; return }
    var repeat = mode === 3 ? days.filter(function(day, i) { return selected & (1 << i) }).join(",")
                            : ["once", "daily", "weekdays"][mode]
    AlarmState.send(["set", two(hour) + ":" + two(minute), repeat])
  }
  function turn(minutes, step) {
    if (!step) return
    var wheel = minutes ? minuteWheel : hourWheel
    wheel.rollFrom(minutes ? minute : displayHour, step)
    if (minutes) minute = (minute + step % 60 + 60) % 60
    else hour = (hour + step % 24 + 24) % 24
  }
  Keys.onEscapePressed: if (expanded) expanded = false; else host.view = "rest"
  Keys.onReturnPressed: save()
  Keys.onEnterPressed: save()
  Keys.onLeftPressed: editMinute = false
  Keys.onRightPressed: editMinute = true
  Keys.onUpPressed: turn(editMinute, 1)
  Keys.onDownPressed: turn(editMinute, -1)
  spacing: 12
  function two(n) { return String(n).padStart(2, "0") }
  component Label: Text {
    color: page.theme.text
    font.family: page.theme.textFontFamily
    font.pixelSize: 15
  }
  component Action: Rectangle {
    property string label
    property bool primary: false
    signal clicked()
    implicitWidth: caption.implicitWidth + 24
    implicitHeight: 34
    radius: 17
    color: primary ? "#ffab38" : pointer.containsMouse ? page.theme.wellHover : page.theme.well
    activeFocusOnTab: true
    border.width: activeFocus ? 2 : 0
    border.color: page.theme.text
    Accessible.name: label
    Accessible.role: Accessible.Button
    Accessible.onPressAction: clicked()
    Keys.onReturnPressed: clicked()
    Keys.onSpacePressed: clicked()
    Label {
      id: caption
      anchors.centerIn: parent
      text: parent.label
      color: parent.primary ? "#111111" : page.theme.text
      font.pixelSize: 14
    }
    MouseArea { id: pointer; anchors.fill: parent; hoverEnabled: true; onClicked: parent.clicked() }
  }
  component Face: Text {
    property real shift: 0
    anchors.horizontalCenter: parent.horizontalCenter
    y: (parent.height - height) / 2 + shift * parent.height * 0.8
    color: page.tint
    font.family: page.theme.textFontFamily
    font.pixelSize: page.theme.px(46)
    font.weight: Font.Light
    font.features: { "tnum": 1, "case": 1 }
    font.letterSpacing: page.theme.tracking(page.theme.textFontFamily, page.theme.px(46))
    transform: Scale {
      origin.y: height / 2
      yScale: Math.max(0, 1 - Math.abs(shift) * 0.6)
    }
  }
  component Drum: Item {
    id: drum
    property bool minutes: false
    property string leaving: ""
    property int direction: 1
    function rollFrom(value, step) {
      leaving = page.two(value)
      direction = step > 0 ? -1 : 1
      roller.restart()
    }
    implicitWidth: digits.implicitWidth + 8
    implicitHeight: 56
    clip: true
    Rectangle {
      anchors.fill: parent
      radius: 14
      color: Qt.rgba(1, 159 / 255, 10 / 255, 0.22)
      opacity: drag.containsMouse || drag.pressed ? 0.4 : 0
      Behavior on opacity { MotionAnimation { theme: page.theme; pace: "fade"; curve: "fade" } }
    }
    NumberAnimation {
      id: roller
      target: roller
      property real roll: 0
      property: "roll"
      from: 1
      to: 0
      duration: page.theme.motionDuration("expressive")
      easing.type: Easing.BezierSpline
      easing.bezierCurve: page.theme.motionCurve("settle")
    }
    Face {
      visible: roller.roll > 0
      text: drum.leaving
      shift: -drum.direction * (1 - roller.roll)
      opacity: roller.roll
    }
    Face {
      id: digits
      text: page.two(drum.minutes ? page.minute : page.displayHour)
      shift: drum.direction * roller.roll
      opacity: 1 - roller.roll * 0.8
    }
    MouseArea {
      id: drag
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.SizeVerCursor
      property real held: 0
      property real lastY: 0
      onWheel: function(event) {
        page.editMinute = minutes
        held += event.angleDelta.y
        var steps = Math.trunc(held / 120)
        page.turn(minutes, steps)
        held -= steps * 120
      }
      onPressed: function(mouse) {
        page.forceActiveFocus()
        page.editMinute = minutes
        lastY = mouse.y
      }
      onPositionChanged: function(mouse) {
        if (!pressed) return
        var steps = Math.trunc((mouse.y - lastY) / 18)
        page.turn(minutes, steps)
        lastY += steps * 18
      }
    }
  }
  RowLayout {
    visible: !page.picker
    Layout.fillWidth: true
    Label {
      Layout.fillWidth: true
      text: !AlarmState.ready ? "Loading alarms…" : !AlarmState.alarms.length
        ? "No alarms set" : page.clearing ? "Clear all alarms?" : "Alarms"
      font.weight: Font.Medium
    }
    Action {
      label: page.clearing && AlarmState.alarms.length ? "Cancel" : "Done"
      onClicked: page.host.view = "rest"
    }
    Action {
      visible: page.clearing && AlarmState.alarms.length > 0
      label: "Clear all"
      primary: true
      onClicked: AlarmState.send(["clear"])
    }
  }
  Item {
    visible: page.picker
    Layout.fillWidth: true
    implicitHeight: 52
    Row {
      spacing: 12
      Repeater {
        model: ["󰄬", "󰅖"]
        Rectangle {
          required property int index
          required property string modelData
          opacity: index || page.canSave ? 1 : 0.4
          width: 52
          height: 52
          radius: 26
          color: index ? "#48484a" : Qt.rgba(1, 159 / 255, 10 / 255, 0.22)
          scale: button.pressed ? 0.92 : 1
          Behavior on scale { MotionAnimation { theme: page.theme; pace: button.pressed ? "press" : "standard" } }
          Accessible.role: Accessible.Button
          Accessible.name: index ? "Cancel" : "Set alarm"
          function act() { if (index) page.host.view = "rest"; else page.save() }
          Accessible.onPressAction: act()
          Text {
            anchors.centerIn: parent
            text: parent.modelData
            color: parent.index ? "white" : page.tint
            font.family: page.theme.fontFamily
            font.pixelSize: 36
          }
          MouseArea {
            id: button
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.act()
          }
        }
      }
    }
    Row {
      id: clock
      anchors.verticalCenter: parent.verticalCenter
      anchors.right: parent.right
      anchors.rightMargin: -4
      Drum { id: hourWheel }
      Label {
        anchors.verticalCenter: parent.verticalCenter
        text: ":"
        font.pixelSize: page.theme.px(42)
        font.weight: Font.Light
        color: page.tint
      }
      Drum { id: minuteWheel; minutes: true }
      Label {
        anchors.verticalCenter: parent.verticalCenter
        width: 44
        height: 52
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: page.period
        color: page.tint
        font.pixelSize: page.theme.px(18)
        font.weight: Font.Medium
        font.underline: activeFocus || periodMouse.containsMouse
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: text + ", switch AM or PM"
        Accessible.onPressAction: page.togglePeriod()
        Keys.onSpacePressed: page.togglePeriod()
        Keys.onReturnPressed: page.togglePeriod()
        MouseArea {
          id: periodMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: page.togglePeriod()
          onWheel: function(event) {
            if (event.angleDelta.y) page.hour = page.displayHour % 12 + (event.angleDelta.y > 0 ? 12 : 0)
          }
        }
      }
    }
    Label {
      anchors.right: clock.left
      anchors.rightMargin: 6
      anchors.bottom: parent.bottom
      anchors.bottomMargin: 4
      text: ["Alarm", "Daily", "Weekdays", "Custom"][page.mode] + (page.expanded ? " ⌃" : " ⌄")
      font.pixelSize: page.theme.px(18)
      font.weight: Font.Medium
      color: page.tint
      activeFocusOnTab: true
      Accessible.role: Accessible.Button
      Accessible.name: "Repeat and saved alarms"
      function toggle() { page.expanded = !page.expanded }
      Accessible.onPressAction: toggle()
      Keys.onSpacePressed: toggle()
      Keys.onReturnPressed: toggle()
      MouseArea {
        anchors.fill: parent
        anchors.topMargin: -18
        cursorShape: Qt.PointingHandCursor
        onClicked: parent.toggle()
      }
    }
  }
  AlarmControls { visible: AlarmState.ringing; Layout.fillWidth: true }
  ListView {
    id: list
    Layout.fillWidth: true
    Layout.preferredHeight: Math.min(page.picker ? 3 : 6, count) * 46
    visible: (page.expanded || page.route === "alarm-list") && count > 0
    clip: true
    model: AlarmState.alarms
    delegate: RowLayout {
      required property var modelData
      width: list.width
      height: 46
      Label {
        text: Qt.formatDateTime(new Date(modelData.due * 1000), "ddd h:mm AP")
        font.pixelSize: 18
      }
      Label {
        text: modelData.repeat.split(",").join(", ")
        color: page.theme.secondary
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        font.pixelSize: 13
        wrapMode: Text.WordWrap
      }
      Action { label: "Remove"; onClicked: AlarmState.send(["remove", modelData.id]) }
    }
  }
  RowLayout {
    visible: page.expanded
    Layout.fillWidth: true
    Repeater {
      model: ["Once", "Daily", "Weekdays", "Custom"]
      Action {
        required property string modelData
        required property int index
        label: modelData
        Layout.fillWidth: true
        primary: page.mode === index
        onClicked: {
          if (index === 3 && page.mode !== 3)
            page.selected = [0, 127, 31][page.mode]
          page.mode = index
        }
      }
    }
  }
  RowLayout {
    visible: page.expanded && page.mode === 3
    Layout.fillWidth: true
    Repeater {
      model: page.days
      Action {
        required property string modelData
        required property int index
        label: modelData
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        primary: !!(page.selected & (1 << index))
        Accessible.role: Accessible.CheckBox
        Accessible.checked: primary
        onClicked: page.selected ^= 1 << index
      }
    }
  }
  Label {
    Layout.fillWidth: true
    wrapMode: Text.Wrap
    font.pixelSize: 13
    color: page.theme.secondary
    visible: text.length > 0
    text: AlarmState.error || (AlarmState.alarms.length && !AlarmState.data.wake
      ? "Wake unavailable. Keep the computer awake." : "")
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/alarms/AlarmsAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/alarms/AlarmsAddon.qml <<'ESHOS_FILE'
import QtQuick
import qs.Commons
import ".."
import "../../views/control-center"

Addon {
  id: alarms
  views: [
    { name: "alarms", width: 440, padding: 20, component: page },
    { name: "alarm-list", width: 440, padding: 20, component: listPage },
    { name: "alarm-clear", width: 440, padding: 20, component: clearPage }
  ]
  tiles: [{ key: "alarms", title: "Alarms", component: tile }]
  ongoing: AlarmState.ringing
  pillAsks: true
  pillWidth: 340
  pillHeight: 102
  function pillClicked() {}
  pill: Component {
    Item {
      visible: alarms.pillShown
      AlarmControls { anchors.fill: parent; anchors.margins: 14 }
    }
  }
  Component {
    id: tile
    CcTile {
      center: parent.center
      anchors.fill: parent
      title: "Alarms"
      icon: "󰀠"
      checked: AlarmState.ringing || AlarmState.alarms.length > 0
      subtitle: AlarmState.ringing ? "Ringing" : checked
        ? Qt.formatDateTime(new Date(AlarmState.alarms[0].due * 1000), "ddd h:mm AP") : "Off"
      onClicked: alarms.host.view = "alarms"
    }
  }
  Component { id: page; AlarmView { host: alarms.host } }
  Component { id: listPage; AlarmView { host: alarms.host; route: "alarm-list" } }
  Component { id: clearPage; AlarmView { host: alarms.host; route: "alarm-clear" } }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/calendar/CalendarAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/calendar/CalendarAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import ".."

// The month and the day's events from the ICS calendars set in the addon's
// options, as an island view (see CalendarView), a control center tile (see
// CalendarTile), and a pill 10 minutes before each timed event (see
// CalendarPill). The calendars are fetched every 30 minutes, again when
// their list changes, and when the view opens on a reading older than that.
// Repeating events are expanded from their rules (see repeats).
Addon {
  id: calendarAddon
  views: [{ name: "calendar", width: 480, padding: 22, component: calendarView }]
  tiles: [{ key: "today", title: "Calendar", component: calendarTile }]
  pill: Component { CalendarPill { calendar: calendarAddon } }
  pillWidth: 340
  pillHeight: restHeight + 12
  function pillClicked() { selectToday(); host.view = "calendar" }

  Component {
    id: calendarView
    CalendarView { calendar: calendarAddon; active: calendarAddon.host.view === "calendar" }
  }
  Component {
    id: calendarTile
    CalendarTile { calendar: calendarAddon; center: parent.center }
  }

  // The calendars' URLs, any whitespace or commas between them; webcal://
  // is fetched over https.
  readonly property var urls: String(addon.option("urls") || "").split(/[\s,]+/)
    .filter(function(url) { return url !== "" })
    .map(function(url) { return url.replace(/^webcal:\/\//i, "https://") })
  readonly property int refreshMs: 30 * 60 * 1000
  readonly property int reminderMs: 10 * 60 * 1000

  // "missing" (no calendar), "loading", "ready", or "offline" (none of them
  // could be read, and nothing is kept from before).
  property string status: urls.length === 0 ? "missing" : "loading"
  // Each calendar's last good reading, by URL, kept when a fetch fails.
  property var read: ({})
  property real fetchedAt: 0
  // Every calendar's events: { title, start, end (ms, end exclusive),
  // allDay, color }.
  readonly property var events: {
    var all = linkedEvents.map(function(event) {
      return Object.assign({ color: colorFor(event) }, event)
    })
    for (var i = 0; i < urls.length; i++) {
      var own = read[urls[i]] || []
      for (var j = 0; j < own.length; j++) all.push(Object.assign({ color: colorFor(own[j]) }, own[j]))
    }
    return all
  }

  // Today, and the day the view shows (both at midnight) and its month.
  readonly property date today: {
    var now = host.clockDate
    return new Date(now.getFullYear(), now.getMonth(), now.getDate())
  }
  property date selected: today
  property int shownYear: today.getFullYear()
  property int shownMonth: today.getMonth()
  property date lastToday: today
  // Past midnight, a view left on the old today follows to the new one.
  onTodayChanged: {
    if (sameDay(selected, lastToday)) selectToday()
    lastToday = today
  }
  function selectToday() { select(today) }
  function select(day) {
    selected = day
    shownYear = day.getFullYear()
    shownMonth = day.getMonth()
  }
  function shiftDay(by) {
    select(new Date(selected.getFullYear(), selected.getMonth(), selected.getDate() + by))
  }
  function shiftMonth(by) {
    var first = new Date(shownYear, shownMonth + by, 1)
    shownYear = first.getFullYear()
    shownMonth = first.getMonth()
  }
  function sameDay(a, b) {
    return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate()
  }

  // The day's events: all-day ones first, then by start.
  function eventsOn(day) {
    var from = day.getTime()
    var to = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1).getTime()
    return events.filter(function(e) {
      return e.start < to && (e.end > from || (e.end === e.start && e.start >= from))
    }).sort(function(a, b) {
      if (a.allDay !== b.allDay) return a.allDay ? -1 : 1
      return a.start - b.start || a.title.localeCompare(b.title)
    })
  }
  // Today's next timed event not yet over, or null.
  readonly property var nextToday: {
    var now = host.clockDate.getTime()
    var left = eventsOn(today).filter(function(e) { return !e.allDay && e.end > now })
    return left[0] || null
  }

  // "15:00", or "3:00 PM" without the 24-hour clock.
  function timeText(ms) {
    var d = new Date(ms)
    var h = d.getHours(), m = (d.getMinutes() < 10 ? "0" : "") + d.getMinutes()
    if (host.settings.clock24h) return (h < 10 ? "0" : "") + h + ":" + m
    return ((h + 11) % 12 + 1) + ":" + m + (h < 12 ? " AM" : " PM")
  }
  function spanText(event) {
    if (event.allDay) return "All day"
    if (event.end <= event.start) return timeText(event.start)
    return timeText(event.start) + " – " + timeText(event.end)
  }

  // Each event's colour: its own (COLOR) if it has one, or else one of the
  // accent and the theme's own colours, picked by its title, so a repeating
  // event keeps its colour.
  property var themeColors: ({})
  function colorFor(event) {
    if (event.hint) return Qt.lighter(event.hint, 1)
    var names = ["accent", "red", "blue", "green", "yellow", "magenta", "orange"]
    var hash = 0
    for (var i = 0; i < event.title.length; i++) hash = (hash * 31 + event.title.charCodeAt(i)) | 0
    var hex = themeColors[names[Math.abs(hash) % names.length]]
    return hex ? Qt.lighter(hex, 1) : host.theme.accent
  }
  FileView {
    id: themeColorsFile
    path: calendarAddon.host.theme.home + "/.local/state/eshos/current/theme/colors.toml"
    printErrors: false
    onLoaded: {
      var found = {}
      text().split("\n").forEach(function(line) {
        var m = line.match(/^\s*([a-z_]+)\s*=\s*"(#[0-9a-fA-F]{6})"/)
        if (m) found[m[1]] = m[2]
      })
      calendarAddon.themeColors = found
    }
  }
  Connections {
    target: calendarAddon.host.theme
    function onNameChanged() { themeColorsFile.reload() }
  }

  // The paired web app updates independently of the user's other ICS feeds.
  property string linkStatus: "disabled"
  property var linkedEvents: []
  property string linkTag: ""
  property bool openingFailed: false
  readonly property bool paired: linkStatus === "ready" || (linkStatus === "offline" && !!linkTag)
  function refreshLink() {
    if (linkFetch.running || linkOpen.running) return
    linkFetch.command = ["eshos-calendar-link", "fetch", linkTag]
    linkFetch.running = true
  }
  function openCalendar() {
    if (linkOpen.running) return
    openingFailed = false
    var action = linkStatus === "pending" ? "resume" :
      linkStatus === "unpaired" || linkStatus === "revoked" ? "pair" : "open"
    linkOpen.command = ["eshos-calendar-link", action]
    linkOpen.running = true
  }
  Process {
    id: linkOpen
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        calendarAddon.openingFailed = !text.includes('"opened"')
        if (!calendarAddon.openingFailed && linkOpen.command[1] === "pair")
          calendarAddon.linkStatus = "pending"
      }
    }
  }
  Process {
    id: linkFetch
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var response
        try { response = JSON.parse(text) } catch (_) { return }
        if (response.ics) {
          calendarAddon.linkedEvents = calendarAddon.parse(response.ics)
          calendarAddon.linkTag = response.etag || ""
        } else if (response.status !== "ready" && response.status !== "offline") {
          calendarAddon.linkedEvents = []
          calendarAddon.linkTag = ""
        }
        calendarAddon.linkStatus = response.status
      }
    }
  }
  Timer {
    interval: calendarAddon.linkStatus === "pending" ? 5000 : 30000
    running: !["disabled", "unpaired", "revoked"].includes(calendarAddon.linkStatus)
    repeat: true
    onTriggered: calendarAddon.refreshLink()
  }
  // ---------- Fetching ----------

  onUrlsChanged: fetch()
  Component.onCompleted: { fetch(); refreshLink() }
  Timer {
    interval: calendarAddon.refreshMs
    repeat: true
    running: calendarAddon.urls.length > 0
    onTriggered: calendarAddon.fetch()
  }
  function viewOpened() {
    selectToday()
    if (linkStatus !== "disabled") refreshLink()
    if (urls.length > 0 && Date.now() - fetchedAt > refreshMs) fetch()
  }
  function retry() { fetch(); refreshLink() }

  // Every calendar in one go, each one's text after a "\x1e<index>" line and
  // followed by "\x1f<curl's exit code>". An answer for a list since changed
  // is dropped, and the fetch made again once it exits.
  Process {
    id: fetcher
    property var urls: []
    onExited: if (fetcher.urls.join(" ") !== calendarAddon.urls.join(" ")) calendarAddon.fetch()
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (fetcher.urls.join(" ") !== calendarAddon.urls.join(" ")) return
        var next = {}, good = 0
        text.split("\x1e").forEach(function(part) {
          var m = part.match(/^(\d+)\n([\s\S]*)\x1f(\d+)\n?$/)
          if (!m) return
          var url = fetcher.urls[Number(m[1])]
          if (m[3] === "0" && /BEGIN:VCALENDAR/.test(m[2])) {
            next[url] = calendarAddon.parse(m[2])
            good++
          } else if (calendarAddon.read[url]) {
            next[url] = calendarAddon.read[url]
          }
        })
        calendarAddon.read = next
        if (good > 0) calendarAddon.fetchedAt = Date.now()
        calendarAddon.status = good > 0 || Object.keys(next).length > 0 ? "ready" : "offline"
      }
    }
  }
  function fetch() {
    if (urls.length === 0) { status = "missing"; read = {}; return }
    if (fetcher.running) return
    if (status !== "ready") status = "loading"
    fetcher.urls = urls
    fetcher.command = ["bash", "-c",
      'i=0; for u in "$@"; do printf "\\036%d\\n" "$i"; curl -sfL --max-time 15 "$u"; printf "\\037%d\\n" "$?"; i=$((i+1)); done',
      "calendar"].concat(urls)
    fetcher.running = true
  }

  // ---------- ICS ----------

  // The calendar's events, a repeating one's occurrences from a year back to
  // two years ahead. Times in UTC ("…Z") are converted; any other is read as
  // local time, its TZID not looked at.
  readonly property int yearMs: 366 * 24 * 3600 * 1000
  function parse(ics) {
    var lines = ics.replace(/\r?\n[ \t]/g, "").split(/\r?\n/)
    var found = [], event = null
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i]
      if (line === "BEGIN:VEVENT") { event = { EXDATE: [] }; continue }
      if (line === "END:VEVENT") { if (event) found.push(event); event = null; continue }
      if (!event) continue
      var colon = line.indexOf(":")
      if (colon < 0) continue
      var head = line.slice(0, colon).split(";")
      var name = head[0].toUpperCase()
      var prop = { value: line.slice(colon + 1), params: head.slice(1).join(";").toUpperCase() }
      // Each EXDATE line can list several dates.
      if (name === "EXDATE") prop.value.split(",").forEach(function(value) {
        event.EXDATE.push({ value: value, params: prop.params })
      })
      else if (event[name] === undefined) event[name] = prop
    }

    // A moved or cancelled occurrence comes as its own event, naming the
    // one it replaces by UID and RECURRENCE-ID.
    var replaced = {}
    found.forEach(function(e) {
      var id = e["RECURRENCE-ID"] && icsDate(e["RECURRENCE-ID"])
      if (id && e.UID) replaced[e.UID.value + "|" + id.ms] = true
    })
    var from = Date.now() - yearMs, to = Date.now() + 2 * yearMs
    var events = []
    found.forEach(function(e) {
      var one = finish(e)
      if (!one) return
      if (!e.RRULE) {
        if (one.end >= from) events.push(one)
        return
      }
      var skip = {}
      e.EXDATE.forEach(function(prop) { var d = icsDate(prop); if (d) skip[d.ms] = true })
      var uid = e.UID ? e.UID.value : ""
      var length = one.end - one.start
      repeats(e.RRULE.value, one.start, to).forEach(function(start) {
        if (skip[start] || replaced[uid + "|" + start] || start + length < from) return
        events.push({ title: one.title, start: start, end: start + length, allDay: one.allDay, hint: one.hint })
      })
    })
    return events
  }
  function finish(event) {
    if (!event.DTSTART) return null
    if (event.STATUS && event.STATUS.value.toUpperCase() === "CANCELLED") return null
    var start = icsDate(event.DTSTART)
    if (!start) return null
    var end = event.DTEND ? icsDate(event.DTEND) : null
    if (!end && event.DURATION) end = { ms: start.ms + durationMs(event.DURATION.value), allDay: start.allDay }
    if (!end) {
      var s = new Date(start.ms)
      end = { ms: start.allDay ? new Date(s.getFullYear(), s.getMonth(), s.getDate() + 1).getTime() : start.ms }
    }
    return {
      title: plainText((event.SUMMARY || { value: "" }).value) || "Untitled",
      start: start.ms,
      end: Math.max(end.ms, start.ms),
      allDay: start.allDay,
      hint: event.COLOR ? event.COLOR.value.trim() :
        appColors[(event["X-ESHOS-COLOR"] || {}).value] || ""
    }
  }
  readonly property var appColors: ({
    rosewater: "#f5e0dc", flamingo: "#f2cdcd", pink: "#f5c2e7", mauve: "#cba6f7",
    red: "#f38ba8", maroon: "#eba0ac", peach: "#fab387", yellow: "#f9e2af",
    green: "#a6e3a1", teal: "#94e2d5", sky: "#89dceb", sapphire: "#74c7ec",
    blue: "#89b4fa", lavender: "#b4befe"
  })

  // The starts (ms) of a rule's occurrences up to `to`, from the first at
  // `first`: FREQ, INTERVAL, COUNT, UNTIL, BYDAY ("MO", "2TU", "-1FR"),
  // BYMONTHDAY, BYMONTH, and BYSETPOS. Each is at the first's time of day,
  // weeks starting on Monday.
  function repeats(text, first, to) {
    var rule = {}
    text.split(";").forEach(function(part) {
      var kv = part.split("=")
      if (kv.length === 2) rule[kv[0].toUpperCase()] = kv[1].toUpperCase()
    })
    var freq = rule.FREQ
    if (["DAILY", "WEEKLY", "MONTHLY", "YEARLY"].indexOf(freq) < 0) return [first]
    var every = Math.max(1, Number(rule.INTERVAL) || 1)
    var count = Number(rule.COUNT) || 0
    var until = to
    if (rule.UNTIL) {
      var u = icsDate({ value: rule.UNTIL })
      // A day's UNTIL takes in the whole of it.
      if (u) until = Math.min(to, u.allDay ? u.ms + 24 * 3600 * 1000 - 1 : u.ms)
    }
    var codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
    var byDay = rule.BYDAY ? rule.BYDAY.split(",").map(function(d) {
      var m = d.match(/^([+-]?\d+)?([A-Z]{2})$/)
      return m ? { n: Number(m[1] || 0), day: codes.indexOf(m[2]) } : null
    }).filter(function(d) { return d && d.day >= 0 }) : []
    var byMonthDay = rule.BYMONTHDAY ? rule.BYMONTHDAY.split(",").map(Number) : []
    var byMonth = rule.BYMONTH ? rule.BYMONTH.split(",").map(function(m) { return Number(m) - 1 }) : []
    var setPos = rule.BYSETPOS ? rule.BYSETPOS.split(",").map(Number) : []

    var s = new Date(first)
    var at = function(y, mo, d) { return new Date(y, mo, d, s.getHours(), s.getMinutes(), s.getSeconds()) }
    var daysIn = function(y, mo) { return new Date(y, mo + 1, 0).getDate() }
    // A month's days matching BYMONTHDAY and BYDAY ("2TU" the second
    // Tuesday, "-1FR" the last Friday), or `fallback` without either.
    var monthDays = function(y, mo, fallback) {
      var length = daysIn(y, mo), days = []
      if (byMonthDay.length) {
        byMonthDay.forEach(function(d) {
          var day = d < 0 ? length + d + 1 : d
          if (day >= 1 && day <= length) days.push(day)
        })
        if (byDay.length) days = days.filter(function(day) {
          var wd = new Date(y, mo, day).getDay()
          return byDay.some(function(b) { return b.day === wd })
        })
      } else if (byDay.length) {
        byDay.forEach(function(b) {
          var all = []
          for (var day = 1; day <= length; day++) if (new Date(y, mo, day).getDay() === b.day) all.push(day)
          if (b.n === 0) days = days.concat(all)
          else { var pick = all[b.n > 0 ? b.n - 1 : all.length + b.n]; if (pick) days.push(pick) }
        })
      } else if (fallback <= length) {
        days.push(fallback)
      }
      return days.map(function(day) { return at(y, mo, day) })
    }

    var starts = [], made = 0
    var monday = new Date(s.getFullYear(), s.getMonth(), s.getDate() - (s.getDay() + 6) % 7)
    for (var p = 0; p < 10000; p++) {
      var period = []
      if (freq === "DAILY") {
        period = [at(s.getFullYear(), s.getMonth(), s.getDate() + p * every)]
        if (byDay.length) period = period.filter(function(d) { return byDay.some(function(b) { return b.day === d.getDay() }) })
        if (byMonthDay.length) period = period.filter(function(d) {
          var length = daysIn(d.getFullYear(), d.getMonth())
          return byMonthDay.some(function(md) { return (md < 0 ? length + md + 1 : md) === d.getDate() })
        })
      } else if (freq === "WEEKLY") {
        var days = byDay.length ? byDay.map(function(b) { return b.day }) : [s.getDay()]
        for (var i = 0; i < 7; i++) {
          var d = at(monday.getFullYear(), monday.getMonth(), monday.getDate() + p * every * 7 + i)
          if (days.indexOf(d.getDay()) >= 0) period.push(d)
        }
      } else if (freq === "MONTHLY") {
        var month = new Date(s.getFullYear(), s.getMonth() + p * every, 1)
        period = monthDays(month.getFullYear(), month.getMonth(), s.getDate())
      } else {
        var year = s.getFullYear() + p * every
        var months = byMonth.length ? byMonth : [s.getMonth()]
        months.forEach(function(mo) { period = period.concat(monthDays(year, mo, s.getDate())) })
      }
      if (byMonth.length && freq !== "YEARLY")
        period = period.filter(function(d) { return byMonth.indexOf(d.getMonth()) >= 0 })
      period.sort(function(a, b) { return a - b })
      if (setPos.length) {
        var kept = period
        period = setPos.map(function(n) { return kept[n > 0 ? n - 1 : kept.length + n] }).filter(function(d) { return d })
        period.sort(function(a, b) { return a - b })
      }

      var periodStart = period.length ? period[0].getTime() : 0
      for (var j = 0; j < period.length; j++) {
        var ms = period[j].getTime()
        if (ms < first) continue
        if (ms > until || (count && made >= count)) return starts
        starts.push(ms)
        made++
      }
      // Past the end with nothing left to make: periods only move later.
      if (periodStart > until) break
      if (freq === "DAILY" && at(s.getFullYear(), s.getMonth(), s.getDate() + p * every).getTime() > until) break
      if (freq === "WEEKLY" && monday.getTime() + p * every * 7 * 24 * 3600 * 1000 > until) break
      if (freq === "MONTHLY" && new Date(s.getFullYear(), s.getMonth() + p * every, 1).getTime() > until) break
      if (freq === "YEARLY" && new Date(s.getFullYear() + p * every, 0, 1).getTime() > until) break
    }
    return starts
  }

  // "20261002" (a day), "20261002T150000" (local), "20261002T150000Z" (UTC).
  function icsDate(prop) {
    var m = prop.value.match(/^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z?))?$/)
    if (!m) return null
    var y = Number(m[1]), mo = Number(m[2]) - 1, d = Number(m[3])
    if (m[4] === undefined || m[4] === "") return { ms: new Date(y, mo, d).getTime(), allDay: true }
    var h = Number(m[4]), mi = Number(m[5]), s = Number(m[6])
    if (m[7] === "Z") return { ms: Date.UTC(y, mo, d, h, mi, s), allDay: false }
    return { ms: new Date(y, mo, d, h, mi, s).getTime(), allDay: false }
  }
  // "PT1H30M", "P1D", "P2W".
  function durationMs(text) {
    var m = String(text).match(/^[+]?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/)
    if (!m) return 0
    var n = function(i) { return Number(m[i] || 0) }
    return (((n(1) * 7 + n(2)) * 24 + n(3)) * 60 + n(4)) * 60000 + n(5) * 1000
  }
  function plainText(text) {
    return text.replace(/\\([\;,nN])/g, function(all, c) { return c === "n" || c === "N" ? " " : c }).trim()
  }

  // ---------- Reminders ----------

  // The event the pill is about, and those already shown, by calendar
  // colour, title, and start. While another surface is open the pill can't
  // show, so it's tried again on the next tick, until the event starts.
  property var reminder: null
  property var reminded: ({})
  Timer {
    interval: 20 * 1000
    repeat: true
    running: calendarAddon.events.length > 0
    triggeredOnStart: true
    onTriggered: calendarAddon.checkReminders()
  }
  function checkReminders() {
    var now = Date.now()
    for (var i = 0; i < events.length; i++) {
      var e = events[i]
      if (e.allDay || e.start <= now || e.start - now > reminderMs) continue
      var key = e.color + "|" + e.title + "|" + e.start
      if (reminded[key] || host.surfaceOpen) continue
      var next = Object.assign({}, reminded)
      next[key] = true
      reminded = next
      reminder = e
      host.showFeedback("", 8000, "addon:" + addon.id)
      return
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/calendar/CalendarTile.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/calendar/CalendarTile.qml <<'ESHOS_FILE'
import QtQuick
import "../../views/control-center"

// The control center tile, a CcTile like the others: its badge holds
// today's weekday over the date, as Apple's calendar icon, and a dot in the
// next event's colour; beside it that event and when, relative
// while it's near ("In 25 min · 16:36", "Now · until 17:36"), or the date
// ("October 2") and that there's none left. The badge is lit, as a tile
// switched on, while the event is on or within the reminder's lead time.
// Opens the calendar view. `calendar` is the CalendarAddon.
CcTile {
  id: tile
  required property var calendar
  readonly property var next: calendar.nextToday
  readonly property real now: calendar.host.clockDate.getTime()
  readonly property bool ongoing: !!next && next.start <= now
  readonly property int minutesLeft: next ? Math.max(1, Math.round((next.start - now) / 60000)) : 0
  readonly property bool soon: !!next && (ongoing || next.start - now <= calendar.reminderMs)
  readonly property var weekdays: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
  readonly property string weekday: weekdays[calendar.today.getDay()]
  readonly property var months: ["January", "February", "March", "April", "May", "June", "July",
    "August", "September", "October", "November", "December"]
  // "October 2"
  readonly property string dateText: months[calendar.today.getMonth()] + " " + calendar.today.getDate()

  anchors.fill: parent
  checked: soon
  title: next ? next.title : dateText
  subtitle: !next ? (calendar.urls.length === 0 && !calendar.paired ? "No calendar added" : "No more events today")
    : ongoing ? "Now · until " + calendar.timeText(next.end)
    : minutesLeft <= 60 ? "In " + minutesLeft + " min · " + calendar.timeText(next.start)
    : calendar.spanText(next)
  onClicked: calendar.host.view = "calendar"

  // Over the badge (centred on the capsule's end), left without an icon.
  readonly property real badgeLeft: (height - badgeSize) / 2
  Column {
    x: tile.badgeLeft + (tile.badgeSize - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: 1
    spacing: -5
    Text {
      anchors.horizontalCenter: parent.horizontalCenter
      text: tile.weekday.slice(0, 3).toUpperCase()
      color: tile.checked ? tile.center.badgeOnInk : tile.center.accent
      font.family: tile.center.host.theme.textFontFamily
      font.pixelSize: tile.center.host.theme.size.footnote
      font.weight: Font.Bold
      font.letterSpacing: tile.center.host.theme.tracking(tile.center.host.theme.textFontFamily, tile.center.host.theme.size.footnote)
    }
    Text {
      anchors.horizontalCenter: parent.horizontalCenter
      text: tile.calendar.today.getDate()
      color: tile.checked ? tile.center.badgeOnInk : tile.center.text
      font.family: tile.center.host.theme.textFontFamily
      font.letterSpacing: tile.center.host.theme.tracking(tile.center.host.theme.textFontFamily, tile.center.host.theme.size.title2)
      font.pixelSize: tile.center.host.theme.size.title2
      font.weight: Font.Normal
      font.features: { "tnum": 1 }
    }
  }
  // The next event's calendar, on the badge's edge.
  Rectangle {
    visible: !!tile.next
    x: tile.badgeLeft + tile.badgeSize - width + 1
    y: (tile.height + tile.badgeSize) / 2 - height + 1
    width: 13
    height: 13
    radius: width / 2
    color: tile.color
    Rectangle {
      anchors.centerIn: parent
      width: 9
      height: 9
      radius: width / 2
      color: tile.next ? tile.next.color : "transparent"
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/calendar/CalendarView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/calendar/CalendarView.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"

// The calendar view, as Apple's widget: on the left the selected day's
// weekday, date, and events; on the right its month, Monday first, its weeks
// spread over the same height. As in Apple's Calendar, today is a filled
// accent circle while it's the day shown, and accent numbers once another
// day is picked, that one in a grey circle. A day clicked shows its events,
// as do ←/→ (a day) and ↑/↓ (a week); scrolling or the chevrons (shown on
// hover) change the month, which slides in from that side. Esc closes; it
// opens on today.
Item {
  id: view
  required property var calendar
  property bool active: false
  // In a control center zone: it doesn't take the keyboard, which stays with
  // the control center (Esc closes that).
  property bool inZone: false
  readonly property var host: view.calendar.host
  readonly property var theme: host.theme
  readonly property color accent: theme.accent

  // White text, Apple style, whatever the theme's text colour.
  readonly property color ink: "#ffffff"
  readonly property color inkMuted: Qt.rgba(1, 1, 1, 0.45)

  readonly property int cell: 34
  // Six weeks' room always, so the island keeps its height from month to
  // month; a month of fewer weeks spreads them over it, as Apple's widget.
  readonly property int gridHeight: 6 * 30
  readonly property int gridWidth: 7 * cell
  // Three events fit beside the month; past that, two and a count of the
  // rest, as Apple's widget.
  readonly property int eventsShown: dayEvents.length > 3 ? 2 : 3
  readonly property var dayEvents: view.calendar.eventsOn(view.calendar.selected)

  readonly property var weekdays: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
  readonly property var months: ["January", "February", "March", "April", "May", "June", "July",
    "August", "September", "October", "November", "December"]

  implicitHeight: Math.max(month.y + month.height, left.implicitHeight)

  onActiveChanged: {
    if (!active) return
    view.calendar.viewOpened()
    if (!inZone) Qt.callLater(function() { view.forceActiveFocus() })
  }
  Keys.onEscapePressed: host.view = "rest"
  Keys.onLeftPressed: view.calendar.shiftDay(-1)
  Keys.onRightPressed: view.calendar.shiftDay(1)
  Keys.onUpPressed: view.calendar.shiftDay(-7)
  Keys.onDownPressed: view.calendar.shiftDay(7)

  // ---------- The day ----------

  Column {
    id: left
    anchors.left: parent.left
    anchors.right: month.left
    anchors.rightMargin: 24
    spacing: 0

    Text {
      text: view.weekdays[view.calendar.selected.getDay()].toUpperCase()
      color: view.accent
      font.family: view.theme.textFontFamily
      font.pixelSize: view.theme.size.body
      font.weight: Font.Bold
      font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.body)
    }
    Text {
      text: view.calendar.selected.getDate()
      color: view.ink
      font.family: view.theme.textFontFamily
      font.pixelSize: view.theme.px(52)
      font.weight: Font.Light
      font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.px(52))
      font.features: { "tnum": 1 }
    }
    Item { width: 1; height: 8 }

    Column {
      width: parent.width
      spacing: 6
      Repeater {
        model: view.dayEvents.slice(0, view.eventsShown)
        delegate: Rectangle {
          required property var modelData
          width: parent.width
          height: eventText.implicitHeight + 12
          radius: 8
          color: view.theme.withAlpha(modelData.color, 0.18)
          Rectangle {
            x: 6
            anchors.verticalCenter: parent.verticalCenter
            width: 3
            height: parent.height - 12
            radius: 1.5
            color: modelData.color
          }
          Column {
            id: eventText
            x: 15
            width: parent.width - 21
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1
            Text {
              width: parent.width
              text: modelData.title
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: Qt.lighter(modelData.color, 1.2)
              font.family: view.theme.textFontFamily
              font.pixelSize: view.theme.size.body
              font.weight: Font.Medium
              font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.body)
            }
            Text {
              width: parent.width
              text: view.calendar.spanText(modelData)
              color: view.theme.withAlpha(Qt.lighter(modelData.color, 1.2), 0.7)
              font.family: view.theme.textFontFamily
              font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.callout)
              font.pixelSize: view.theme.size.callout
              font.weight: Font.Normal
              font.features: { "tnum": 1 }
            }
          }
        }
      }
      Text {
        visible: view.dayEvents.length > view.eventsShown
        readonly property int rest: view.dayEvents.length - view.eventsShown
        text: rest + " more event" + (rest === 1 ? "" : "s")
        color: view.inkMuted
        font.family: view.theme.textFontFamily
        font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.callout)
        font.pixelSize: view.theme.size.callout
        font.weight: Font.Medium
      }
      // Nothing that day, or why there's nothing to show.
      Text {
        id: notice
        readonly property string status: view.calendar.paired ? "ready" : view.calendar.status
        readonly property bool actionable: status === "missing" || status === "offline"
        visible: view.dayEvents.length === 0 && !(status === "missing" && view.calendar.linkStatus !== "disabled")
        width: parent.width
        wrapMode: Text.WordWrap
        text: status === "missing" ? "Add a calendar in Settings"
          : status === "offline" ? "Couldn't reach your calendars"
          : status === "loading" ? "Loading…"
          : "No events"
        color: actionable && noticeMouse.containsMouse ? view.ink : view.inkMuted
        font.family: view.theme.textFontFamily
        font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.body)
        font.pixelSize: view.theme.size.body
        font.weight: Font.Medium
        font.underline: actionable
        MouseArea {
          id: noticeMouse
          anchors.fill: parent
          enabled: notice.actionable
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: notice.status === "missing"
            ? view.host.openSettings("Addons", view.calendar.addon.id)
            : view.calendar.retry()
        }
      }
      Text {
        readonly property string stateName: view.calendar.linkStatus
        visible: stateName !== "disabled"
        width: parent.width
        wrapMode: Text.WordWrap
        text: view.calendar.openingFailed ? "Try opening Calendar again"
          : stateName === "pending" ? "Finish pairing in Calendar"
          : stateName === "offline" ? "Calendar offline · Retry"
          : stateName === "ready" ? "Open Calendar ↗"
          : stateName === "revoked" ? "Reconnect Calendar" : "Connect Calendar"
        color: linkMouse.containsMouse ? view.ink : view.accent
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body
        font.weight: Font.Medium
        MouseArea {
          id: linkMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: parent.stateName === "offline" ? view.calendar.retry() : view.calendar.openCalendar()
        }
      }
    }
  }

  // ---------- The month ----------

  Item {
    id: month
    anchors.right: parent.right
    width: view.gridWidth
    height: grid.y + view.gridHeight

    readonly property var first: new Date(view.calendar.shownYear, view.calendar.shownMonth, 1)
    // Blank cells before the 1st, Monday first.
    readonly property int lead: (first.getDay() + 6) % 7
    readonly property int length: new Date(view.calendar.shownYear, view.calendar.shownMonth + 1, 0).getDate()
    readonly property int weeks: Math.ceil((lead + length) / 7)
    readonly property real rowHeight: view.gridHeight / weeks

    // A month changed slides in from the side it's on, as the old fades.
    property int lastIndex: view.calendar.shownYear * 12 + view.calendar.shownMonth
    readonly property int index: view.calendar.shownYear * 12 + view.calendar.shownMonth
    onIndexChanged: {
      var by = index > lastIndex ? 1 : -1
      lastIndex = index
      slide.stop()
      slideIn.from = 14 * by
      slide.start()
    }
    ParallelAnimation {
      id: slide
      NumberAnimation { id: slideIn; target: grid; property: "x"; to: 0; duration: view.theme.motionDuration("expressive"); easing.type: Easing.BezierSpline; easing.bezierCurve: view.theme.motionCurve("settle") }
      NumberAnimation { target: grid; property: "opacity"; from: 0.2; to: 1; duration: view.theme.motionDuration("standard"); easing.type: Easing.BezierSpline; easing.bezierCurve: view.theme.motionCurve("settle") }
    }
    HoverHandler { id: monthHover }

    Text {
      id: monthName
      x: (view.cell - 14) / 2
      text: view.months[view.calendar.shownMonth].toUpperCase()
        + (view.calendar.shownYear !== view.calendar.today.getFullYear() ? " " + view.calendar.shownYear : "")
      color: view.accent
      font.family: view.theme.textFontFamily
      font.pixelSize: view.theme.size.body
      font.weight: Font.Bold
      font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.body)
    }
    Row {
      anchors.right: parent.right
      anchors.verticalCenter: monthName.verticalCenter
      opacity: monthHover.hovered ? 1 : 0
      Behavior on opacity { MotionAnimation { theme: view.theme; pace: "fade"; curve: "fade" } }
      Repeater {
        model: [{ glyph: "󰅁", by: -1 }, { glyph: "󰅂", by: 1 }]
        delegate: Text {
          scale: chevronMouse.pressed ? 0.88 : 1
          Behavior on scale { MotionAnimation { theme: view.theme; pace: chevronMouse.pressed ? "press" : "standard" } }
          required property var modelData
          width: view.cell
          horizontalAlignment: Text.AlignHCenter
          text: modelData.glyph
          color: chevronMouse.containsMouse ? view.ink : view.inkMuted
          font.family: view.theme.fontFamily
          font.pixelSize: view.theme.px(16)
          MouseArea {
            id: chevronMouse
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: view.calendar.shiftMonth(parent.modelData.by)
          }
        }
      }
    }

    Row {
      id: weekdayRow
      y: monthName.height + 12
      Repeater {
        model: ["M", "T", "W", "T", "F", "S", "S"]
        delegate: Text {
          required property string modelData
          required property int index
          width: view.cell
          horizontalAlignment: Text.AlignHCenter
          text: modelData
          color: index >= 5 ? view.inkMuted : view.ink
          font.family: view.theme.textFontFamily
          font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.body)
          font.pixelSize: view.theme.size.body
          font.weight: Font.Normal
        }
      }
    }

    Item {
      id: grid
      y: weekdayRow.y + weekdayRow.height + 6
      width: parent.width
      height: view.gridHeight

      Repeater {
        model: month.length
        delegate: Item {
          id: day
          required property int index
          readonly property int slot: month.lead + index
          readonly property date date: new Date(view.calendar.shownYear, view.calendar.shownMonth, index + 1)
          readonly property bool isToday: view.calendar.sameDay(date, view.calendar.today)
          readonly property bool isSelected: view.calendar.sameDay(date, view.calendar.selected)
          readonly property var firstEvent: view.calendar.eventsOn(date)[0] || null
          x: (slot % 7) * view.cell
          y: Math.floor(slot / 7) * month.rowHeight
          width: view.cell
          height: month.rowHeight

          Rectangle {
            anchors.centerIn: parent
            width: 28
            height: 28
            radius: 14
            color: day.isSelected ? (day.isToday ? view.accent : Qt.rgba(1, 1, 1, 0.2))
              : dayMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
            scale: day.isSelected ? 1 : 0.9
            Behavior on color { MotionColorAnimation { theme: view.theme } }
            Behavior on scale { MotionAnimation { theme: view.theme; pace: "expressive" } }
          }
          Text {
            anchors.centerIn: parent
            text: day.index + 1
            color: day.isToday ? (day.isSelected ? view.theme.accentText : view.accent)
              : day.slot % 7 >= 5 ? view.inkMuted : view.ink
            font.family: view.theme.textFontFamily
            font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.body)
            font.pixelSize: view.theme.size.body
            font.weight: day.isToday ? Font.DemiBold : Font.Normal
            font.features: { "tnum": 1 }
          }
          Rectangle {
            visible: !!day.firstEvent
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 + 9
            width: 4
            height: 4
            radius: 2
            color: day.isSelected && day.isToday ? view.theme.accentText
              : day.firstEvent ? day.firstEvent.color : "transparent"
          }
          MouseArea {
            id: dayMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: view.calendar.select(day.date)
          }
        }
      }
    }

    // A notch of the wheel is a month.
    WheelHandler {
      property real held: 0
      acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
      onWheel: function(event) {
        held += event.angleDelta.y
        if (Math.abs(held) < 120) return
        view.calendar.shiftMonth(held > 0 ? -1 : 1)
        held = 0
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/weather/WeatherAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/weather/WeatherAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import ".."
import "../../views/control-center"

// The current weather and the next hours' for the city set in the addon's
// options, from Open-Meteo (no key needed), as an island view (see
// WeatherView). The city is looked up once, its first match kept, then its
// conditions are fetched every 30 minutes, again when the unit changes, and
// when the view opens on a reading older than that.
// With no city set, and "Detect my location" turned on, the place
// comes from the IP address instead: one request to a keyless service (a
// second one is the fallback), which already gives coordinates, so there is
// no Open-Meteo lookup. It is asked once per session (the answer is kept in
// memory for an hour, never written to disk), not on every refresh.
Addon {
  id: weatherAddon
  views: [{ name: "weather", width: 480, padding: 22, component: weatherView }]
  tiles: [{ key: "current", title: "Weather", component: weatherTile }]
  Component {
    id: weatherTile
    CcTile {
      anchors.fill: parent
      center: parent.center
      readonly property var now: weatherAddon.current
      icon: "󰖐"
      title: now ? (weatherAddon.place.split(",")[0] || "Weather") : "Weather"
      subtitle: now ? Math.round(now.temperature) + (weatherAddon.fahrenheit ? "°F" : "°C")
          + " · " + weatherAddon.describe(now.code)
        : weatherAddon.status === "missing" ? "Set location"
        : weatherAddon.status === "unknown" ? "City not found"
        : weatherAddon.status === "offline" ? "Offline" : "Loading…"
      onClicked: weatherAddon.host.view = "weather"
    }
  }
  Component {
    id: weatherView
    WeatherView { weather: weatherAddon; active: weatherAddon.host.view === "weather" }
  }

  readonly property string city: String(addon.option("city") || "").trim()
  readonly property bool detect: !!addon.option("autoLocate")
  // The city is empty and the place comes from the IP address.
  readonly property bool detecting: city === "" && detect
  readonly property bool fahrenheit: !!addon.option("fahrenheit")
  readonly property int refreshMs: 30 * 60 * 1000

  // "missing" (no city, and not detecting), "loading", "ready", "unknown"
  // (no such city), or "offline" (Open-Meteo, or the services that find the
  // user's place, couldn't be reached).
  property string status: city === "" && !detect ? "missing" : "loading"
  property string place: ""
  property real latitude: 0
  property real longitude: 0
  property bool located: false
  property var current: null
  property var hours: []
  readonly property int hourCount: 5
  property real fetchedAt: 0

  // The options arrive one by one when Settings loads (the addon is switched
  // on before its city is read), so locating waits for the dust to settle:
  // with a city set, the empty one seen first must not send the IP address
  // anywhere.
  onCityChanged: Qt.callLater(locate)
  onDetectChanged: Qt.callLater(locate)
  onFahrenheitChanged: fetch()
  Component.onCompleted: Qt.callLater(locate)

  Timer {
    interval: weatherAddon.refreshMs
    repeat: true
    running: weatherAddon.located
    onTriggered: weatherAddon.fetch()
  }
  function viewOpened() { if (located && Date.now() - fetchedAt > refreshMs) fetch() }

  // Each request remembers what it was made for: an answer for a city or
  // unit since changed is dropped, and the request made again once it exits.
  readonly property string forecastKey: located ? latitude + "," + longitude + "," + fahrenheit : ""

  Process {
    id: geocode
    property string city: ""
    onExited: if (city !== weatherAddon.city) weatherAddon.locate()
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (geocode.city !== weatherAddon.city) return
        var match = null
        try { match = (JSON.parse(text).results || [])[0] || null } catch (e) {}
        if (!match) { weatherAddon.status = text === "" ? "offline" : "unknown"; return }
        weatherAddon.place = [match.name, match.country || match.country_code]
          .filter(function(part) { return part }).join(", ")
        weatherAddon.latitude = match.latitude
        weatherAddon.longitude = match.longitude
        weatherAddon.located = true
        weatherAddon.fetch()
      }
    }
  }
  function locate() {
    located = false
    current = null
    hours = []
    if (city === "") {
      if (!detect) { status = "missing"; return }
      status = "loading"
      if (ipPlace && Date.now() - ipAt < ipCacheMs) { useIpPlace(); return }
      if (!asking) lookUp(geoA)
      return
    }
    status = "loading"
    if (geocode.running) return
    geocode.city = city
    geocode.command = ["curl", "-sf", "--max-time", "10", "-G", "https://geocoding-api.open-meteo.com/v1/search",
      "--data-urlencode", "name=" + city, "-d", "count=1", "-d", "format=json"]
    geocode.running = true
  }

  // The place found from the IP address, kept for the session. Two services,
  // the second asked only when the first fails or sends nonsense; both answer
  // { latitude, longitude, city, ... } (geojs.io with the numbers as strings).
  readonly property int ipCacheMs: 60 * 60 * 1000
  readonly property int maxReply: 65536
  property var ipPlace: null
  property real ipAt: 0
  // A lookup is under way. Not Process.running, which only turns true once
  // the process has started: a second locate() right after the first would
  // ask again.
  property bool asking: false

  component GeoLookup: Process {
    id: lookup
    property string url: ""
    property bool last: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: weatherAddon.lookedUp(lookup, weatherAddon.parsePlace(text))
    }
  }
  GeoLookup { id: geoA; url: "https://get.geojs.io/v1/ip/geo.json" }
  GeoLookup { id: geoB; url: "https://ipwho.is/"; last: true }

  function lookUp(lookup) {
    // Only https, and a bounded reply: the URL is fixed, nothing typed goes
    // near the command.
    asking = true
    lookup.command = ["curl", "-sf", "--max-time", "10", "--proto", "=https", "--max-filesize", String(maxReply), lookup.url]
    lookup.running = true
  }
  // null unless the reply holds a usable place.
  function parsePlace(text) {
    if (text === "" || text.length > maxReply) return null
    try {
      var reply = JSON.parse(text)
      var lat = parseFloat(reply.latitude), lon = parseFloat(reply.longitude)
      var name = String(reply.city || reply.region || reply.country || "").trim()
      if (reply.success === false || name === "" || isNaN(lat) || isNaN(lon)
          || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null
      // Two decimals (about a kilometre) is all an IP address knows, and all
      // Open-Meteo needs to be told.
      return {
        name: [name, String(reply.city ? reply.country_code || reply.country || "" : "")]
          .filter(function(part) { return part !== "" }).join(", "),
        latitude: Math.round(lat * 100) / 100,
        longitude: Math.round(lon * 100) / 100
      }
    } catch (e) { return null }
  }
  function lookedUp(lookup, found) {
    asking = false
    // Answered after a city was typed in or detection switched off: the
    // answer isn't wanted any more.
    if (!detecting) return
    if (found) { ipPlace = found; ipAt = Date.now(); useIpPlace(); return }
    if (!lookup.last) lookUp(geoB)
    else status = "offline"
  }
  function useIpPlace() {
    place = ipPlace.name
    latitude = ipPlace.latitude
    longitude = ipPlace.longitude
    located = true
    fetch()
  }

  Process {
    id: forecast
    property string key: ""
    onExited: if (key !== weatherAddon.forecastKey) weatherAddon.fetch()
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (forecast.key !== weatherAddon.forecastKey) return
        try {
          var reply = JSON.parse(text)
          var now = reply.current
          // The hours after this one, in the city's own time.
          var hourly = reply.hourly, hours = []
          for (var i = 0; i < hourly.time.length && hours.length < weatherAddon.hourCount; i++) {
            if (hourly.time[i] <= now.time) continue
            hours.push({
              hour: Number(hourly.time[i].slice(11, 13)),
              code: hourly.weather_code[i],
              day: !!hourly.is_day[i],
              rain: hourly.precipitation_probability[i] || 0,
              temperature: hourly.temperature_2m[i]
            })
          }
          weatherAddon.hours = hours
          weatherAddon.current = {
            temperature: now.temperature_2m,
            feelsLike: now.apparent_temperature,
            code: now.weather_code,
            day: !!now.is_day,
            fahrenheit: weatherAddon.fahrenheit
          }
          weatherAddon.fetchedAt = Date.now()
          weatherAddon.status = "ready"
        } catch (e) {
          if (!weatherAddon.current) weatherAddon.status = "offline"
        }
      }
    }
  }
  function fetch() {
    if (!located || forecast.running) return
    forecast.key = forecastKey
    forecast.command = ["curl", "-sf", "--max-time", "10", "-G", "https://api.open-meteo.com/v1/forecast",
      "-d", "latitude=" + latitude, "-d", "longitude=" + longitude,
      "-d", "current=temperature_2m,apparent_temperature,weather_code,is_day",
      "-d", "hourly=temperature_2m,weather_code,precipitation_probability,is_day",
      "-d", "forecast_hours=" + (hourCount + 2), "-d", "timezone=auto",
      "-d", "temperature_unit=" + (fahrenheit ? "fahrenheit" : "celsius")]
    forecast.running = true
  }
  function retry() { located ? fetch() : locate() }

  // WMO weather codes, as Open-Meteo reports them (see WeatherIcon too).
  function describe(code) {
    if (code === 0) return "Clear"
    if (code === 1) return "Mainly clear"
    if (code === 2) return "Partly cloudy"
    if (code === 3) return "Overcast"
    if (code === 45 || code === 48) return "Fog"
    if (code >= 51 && code <= 57) return "Drizzle"
    if (code >= 61 && code <= 67) return code >= 65 ? "Heavy rain" : "Rain"
    if (code >= 71 && code <= 77) return "Snow"
    if (code >= 80 && code <= 82) return "Rain showers"
    if (code === 85 || code === 86) return "Snow showers"
    if (code >= 95) return "Thunderstorm"
    return "Unknown"
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/menu/EshosMenu.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/menu/EshosMenu.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"
import "../../components/IconSource.js" as IconSource
// eshOS's own menu model: parsing, merging your overrides, conditions,
// labels, and search ranking all behave exactly like its menu.
import "file:///usr/share/eshos/shell/plugins/menu/MenuModel.js" as MenuModel
import "file:///usr/share/eshos/shell/services/AppSearch.js" as AppSearch
import "../../components/FuzzySearch.js" as FuzzySearch  // caelestia: fuzzy search

// The eshOS menu in the island: eshOS's default menu merged with your
// ~/.config/eshos/extensions/eshos-menu.jsonc. Enter (or →) opens a
// submenu or runs an entry; Esc, ←, or Backspace on an empty search goes
// back (Esc at the top closes). Searching covers the current menu and
// everything under it, showing where each result lives.
ListPicker {
  id: menu
  placeholder: activeMenu === "root"
    ? (host.addons.option("ask", "menuSearch") ? ["Search"].concat(host.addons.launcherHints).join(" or ") : "Search")
    : MenuModel.pathFor(items_, activeMenu)
  emptyText: "Nothing matches"
  rowHeight: 46
  visibleRows: activeMenu === "root" && query.trim() === "" ? 10 : 9
  items: rows
  onChosen: function(entry) { if (entry && entry.addonRow) entry.run(); else activate(entry) }
  onKeyFilter: function(event) {
    var empty = query === ""
    if (event.key === Qt.Key_Escape && activeMenu !== "root") { goBack(); event.accepted = true }
    else if (empty && (event.key === Qt.Key_Backspace || event.key === Qt.Key_Left) && activeMenu !== "root") { goBack(); event.accepted = true }
    else if (empty && event.key === Qt.Key_Right && selected && (selected.kind === "menu" || selected.kind === "link")) { activate(selected); event.accepted = true }
  }
  onActiveChanged: {
    if (!active) return
    var route = MenuModel.resolveRoute(items_, itemOrder, host.menuRoute || "root")
    activeMenu = MenuModel.item(items_, route) ? route : "root"
    navStack = []
    evaluateGuards()
    // Opened straight at a list submenu: fill it, as walking into it would.
    var opened = MenuModel.item(items_, activeMenu)
    if (opened && opened.provider) loadProvider(activeMenu)
  }

  readonly property string eshosPath: Quickshell.env("ESHOS_PATH") || "/usr/share/eshos"
  property var launcher: null

  // ---------- Menu data ----------

  property var defaultItems: []
  property var userItems: []
  property var items_: ({})
  property var itemOrder: []
  property var whenResults: ({})
  property var checkedResults: ({})
  property var disabledResults: ({})
  property bool guardsPending: false

  FileView {
    id: menuDefaultFile
    path: menu.eshosPath + "/default/eshos/eshos-menu.jsonc"
    watchChanges: true
    printErrors: false
    onLoaded: { menu.defaultItems = MenuModel.parseMenuJsonc((typeof menuDefaultFile.text === "function" ? menuDefaultFile.text() : menuDefaultFile.__text)); menu.rebuild() }
    onFileChanged: reload()
  }
  FileView {
    id: menuUserFile
    path: menu.host.home + "/.config/eshos/extensions/eshos-menu.jsonc"
    watchChanges: true
    printErrors: false
    onLoaded: { menu.userItems = MenuModel.parseMenuJsonc((typeof menuUserFile.text === "function" ? menuUserFile.text() : menuUserFile.__text)); menu.rebuild() }
    onLoadFailed: { menu.userItems = []; menu.rebuild() }
    onFileChanged: reload()
  }

  function rebuild() {
    var merged = MenuModel.mergeMenuSources(defaultItems, userItems)
    items_ = merged.items
    itemOrder = merged.itemOrder
    mergeApps()
    evaluateGuards()
  }

  readonly property bool searchApps: !!host.settings.menuApps && !!launcher && typeof MenuModel.mergeAppRows === "function"
  readonly property var hiddenApps: launcher ? launcher.hiddenIds : ({})
  onSearchAppsChanged: mergeApps()
  onHiddenAppsChanged: mergeApps()
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { menu.mergeApps() }
  }
  function mergeApps() {
    if (typeof MenuModel.mergeAppRows !== "function") return
    var rows = []
    if (searchApps) {
      var hidden = hiddenApps
      AppSearch.sortedEntries(DesktopEntries.applications.values || [], "", function(entry) {
        return !!hidden[String(entry.id || "")]
      }).forEach(function(row) {
        var app = row.entry
        var appId = String(app.id || "")
        if (!appId) return
        var subtext = AppSearch.entrySubtext(app)
        var aliases = subtext ? [subtext] : []
        try {
          if (app.keywords && typeof app.keywords.join === "function") aliases = aliases.concat(app.keywords)
        } catch (e) { }
        rows.push({ id: "apps." + appId, parent: "apps", kind: "app", icon: "", appIcon: String(app.icon || ""),
          appId: appId, label: AppSearch.entryName(app), title: "", target: "", description: subtext,
          action: "", provider: "", aliases: aliases, when: "", checked: "", order: 0 })
      })
    }
    var merged = MenuModel.mergeAppRows(items_, itemOrder, rows)
    items_ = merged.items
    itemOrder = merged.itemOrder
  }

  // `when` (show/hide) and `checked` (✓) conditions, run as one batch the
  // way eshOS's menu does. A row only hides on an explicit false.
  Process {
    id: guardProc
    property string collected: ""
    stdout: SplitParser { onRead: function(data) { guardProc.collected += data + "\n" } }
    onExited: function(exitCode, exitStatus) {
      if (exitCode !== 0 || exitStatus !== 0) return
      var nextWhen = ({}), nextChecked = ({}), nextDisabled = ({})
      guardProc.collected.split("\n").forEach(function(line) {
        line = line.trim()
        var colon = line.lastIndexOf(":")
        if (colon < 0) return
        var value = line.substring(colon + 1) === "1"
        var rest = line.substring(0, colon)
        var tagAt = rest.lastIndexOf(":")
        if (tagAt < 0) return
        var id = rest.substring(0, tagAt), tag = rest.substring(tagAt + 1)
        if (tag === "w") nextWhen[id] = value
        else if (tag === "c") nextChecked[id] = value
        else if (tag === "d") nextDisabled[id] = value
      })
      menu.whenResults = nextWhen
      menu.checkedResults = nextChecked
      menu.disabledResults = nextDisabled
      if (menu.guardsPending) Qt.callLater(function() { menu.evaluateGuards() })
    }
  }
  function evaluateGuards() {
    // Process ignores a command change while it is running, so a second
    // evaluation has to wait for the batch in flight rather than be dropped.
    if (guardProc.running) {
      guardsPending = true
      return
    }
    guardsPending = false
    var script = MenuModel.guardScript(items_)
    if (!script) {
      whenResults = ({})
      checkedResults = ({})
      disabledResults = ({})
      return
    }
    guardProc.collected = ""
    guardProc.command = ["bash", "-lc", script]
    guardProc.running = true
  }

  // ---------- Providers (submenus filled at runtime) ----------

  function shellQuote(value) { return "'" + String(value).replace(/'/g, "'\\''") + "'" }
  // Setup > Pilot. `eshos-pilot list X` rows go back to `eshos-pilot set`.
  function pilotList(list, key) {
    return {
      script: "eshos-pilot list " + list + " 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value) { return "eshos-pilot set " + key + " " + menu.shellQuote(value) + " || eshos-notification-send 'Could not change the Pilot setting'" }
    }
  }
  readonly property var pilotProviders: ({
    "pilot-providers": pilotList("providers", "provider"),
    "pilot-models": pilotList("models", "model"),
    "pilot-efforts": pilotList("efforts", "effort"),
    "pilot-dictation": pilotList("dictation", "dictation"),
    "pilot-mics": pilotList("mics", "mic"),
    // The third column is the agent's id when it is connected.
    "pilot-agents": {
      script: "eshos-pilot list agents 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value, current) {
        var verb = value === current ? "disconnect" : "connect"
        return "if e=$(eshos-pilot " + verb + " " + menu.shellQuote(value) + " 2>&1); then eshos-notification-send 'Agent " + verb + "ed' 'Start a new session of it to see the change'; else eshos-notification-send 'Could not " + verb + " the agent' \"$e\"; fi"
      }
    },
    // One row to remove each shortcut, then the stop shortcut.
    "pilot-shortcuts": {
      script: "eshos-pilot keys 2>/dev/null | sed 's/^/Remove /'; s=$(eshos-pilot get stop_shortcut 2>/dev/null) && printf 'Change Stop Shortcut (now %s)\\tstop\\n' \"$(sed 's/SUPER/Super/; s/SHIFT/Shift/; s/CTRL/Ctrl/; s/ALT/Alt/; s/period$/./; s/comma$/,/; s/code:248/AI key/' <<<\"$s\")\"",
      icon: "󰆴",
      iconFor: function(value) { return value === "stop" ? "󰓛" : "󰆴" },
      volatile: true,
      actionFor: function(value) {
        if (value === "stop") return "eshos-pilot keys stop || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"
        return "eshos-pilot keys remove " + menu.shellQuote(value) + " && hyprctl reload || eshos-notification-send 'Could not remove the shortcut'"
      }
    }
  })
  readonly property var providers: (Object.assign({
    "fonts": {
      script: "current=$(eshos-font-current 2>/dev/null); eshos-font-list 2>/dev/null | while read -r f; do [[ -z $f ]] && continue; printf '%s\\t%s\\t%s\\n' \"$f\" \"$f\" \"$current\"; done",
      icon: "",
      actionFor: function(value) { return "eshos-font-set " + menu.shellQuote(value) }
    },
    "power-profiles": {
      script: "current=$(powerprofilesctl get 2>/dev/null); eshos-powerprofiles-list 2>/dev/null | while read -r p; do [[ -z $p ]] && continue; printf '%s\\t%s\\t%s\\n' \"$p\" \"$p\" \"$current\"; done",
      icon: "󰐋",
      actionFor: function(value) { return "eshos-powerprofiles-set autodetect " + menu.shellQuote(value) }
    },
    "kernels": {
      script: "current=$(eshos-kernel get 2>/dev/null); eshos-kernel list 2>/dev/null | while read -r k; do [[ -z $k ]] && continue; printf '%s\\t%s\\t%s\\n' \"$k\" \"$k\" \"$current\"; done",
      icon: "\uf17c",
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation \"eshos-kernel set " + menu.shellQuote(value) + "\"" }
    },
    "snapshots": {
      script: "eshos-snapshot list 2>/dev/null | while IFS=$'\\t' read -r n title; do [[ -z $n ]] && continue; printf '%s\\t%s\\t\\n' \"$title\" \"$n\"; done",
      icon: "\udb80\udc6f",
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation \"eshos-snapshot restore " + Number(value) + "\"" }
    },
    "languages": {
      script: "current=$(eshos-language 2>/dev/null); eshos-language list 2>/dev/null | while IFS=$'\\t' read -r name code english; do [[ -z $code ]] && continue; printf '%s\\t%s\\t%s\\t%s\\n' \"$name\" \"$code\" \"$current\" \"$english\"; done",
      icon: "\uf1ab",
      actionFor: function(value) { return "eshos-language " + menu.shellQuote(value) }
    }
  }, pilotProviders))
  Process {
    id: providerProc
    property string menuId: ""
    property string providerKey: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: menu.mergeProviderRows(text, providerProc.menuId, providerProc.providerKey)
    }
    // A submenu opened while a slow list was running is filled after it.
    onExited: {
      var next = menu.waitingProvider
      menu.waitingProvider = ""
      if (next) Qt.callLater(function() { menu.loadProvider(next) })
    }
  }
  property string waitingProvider: ""
  function loadProvider(id) {
    var entry = MenuModel.item(items_, id)
    var spec = entry && entry.provider ? providers[entry.provider] : null
    if (!spec) return
    if (providerProc.running) { waitingProvider = id; return }
    providerProc.menuId = id
    providerProc.providerKey = entry.provider
    providerProc.command = ["bash", "-lc", spec.script]
    providerProc.running = true
  }
  function mergeProviderRows(raw, menuId, providerKey) {
    var spec = providers[providerKey]
    if (!spec) return
    var rows = [], taken = ({})
    String(raw || "").split("\n").forEach(function(line) {
      line = line.trim()
      if (!line) return
      var parts = line.split("\t")
      var label = parts[0] || "", value = parts[1] || parts[0] || "", current = parts[2] || ""
      if (!label) return
      var rowId = menuId + "." + MenuModel.slugify(value)
      while (taken[rowId]) rowId += "-"
      taken[rowId] = true
      rows.push({ id: rowId, parent: menuId, kind: "action", icon: value === current ? "✓" : (spec.iconFor ? spec.iconFor(value) : spec.icon),
        label: label, title: "", target: "", description: "", action: spec.actionFor(value, current),
        provider: "", aliases: [], when: "", checked: "", order: 0 })
    })
    var merged = MenuModel.swapProviderRows(items_, itemOrder, menuId, rows)
    items_ = merged.items
    itemOrder = merged.itemOrder
  }


  // urlShortcuts: name -> URL pairs from ~/.config/eshos/url-shortcuts.json
  property var urlShortcuts: ({})
  FileView {
    id: urlShortcutFile
    path: Quickshell.env("HOME") + "/.config/eshos/url-shortcuts.json"
    watchChanges: true
    printErrors: false
    onLoaded: { try { menu.urlShortcuts = JSON.parse((typeof urlShortcutFile.text === "function" ? urlShortcutFile.text() : urlShortcutFile.__text)) } catch (e) { menu.urlShortcuts = ({}) } }
    onLoadFailed: menu.urlShortcuts = ({})
    onFileChanged: reload()
  }
  Process { id: urlOpener }
  function shortcutRows(q) {
    var needle = String(q || "").trim().toLowerCase()
    if (!needle) return []
    var found = []
    Object.keys(urlShortcuts).forEach(function(name) {
      var at = name.toLowerCase().indexOf(needle)
      if (at < 0) return
      var url = String(urlShortcuts[name])
      found.push({ rank: at === 0 ? 0 : 1, name: name, url: url })
    })
    found.sort(function(a, b) { return a.rank - b.rank || a.name.localeCompare(b.name) })
    return found.map(function(f) {
      return { addonRow: true, key: "url-" + f.name, label: f.name, detail: "Open " + f.url,
        glyph: "\udb80\udf37", tile: "#4f8ef7", ink: "#ffffff",
        run: function() {
          menu.host.view = "rest"
          urlOpener.command = ["bash", "-lc", "sleep 0.15; xdg-open '" + f.url.replace(/'/g, "'\\''") + "'"]
          urlOpener.startDetached()
        } }
    })
  }

  // ---------- Navigation ----------

  property string activeMenu: "root"
  property var navStack: []
  function isVisible(entry) { return MenuModel.isVisible(items_, itemOrder, whenResults, entry, 0) }

  // Newer MenuModel builds slot disabledResults (the `disabled:` guard) into
  // displayRow before the entry, older ones don't. Route through one wrapper
  // so the island runs against either instead of shifting every argument.
  function displayRow(entry, detail, score, section) {
    if (MenuModel.displayRow.length >= 8)
      return MenuModel.displayRow(items_, itemOrder, checkedResults, disabledResults, entry, detail, score, section)
    return MenuModel.displayRow(items_, itemOrder, checkedResults, entry, detail, score)
  }
  // Same for the `disabled:` guard check: older MenuModel builds don't have
  // isDisabled, and their guard script never reports one anyway.
  function entryDisabled(entry) {
    if (typeof MenuModel.isDisabled === "function") return MenuModel.isDisabled(disabledResults, entry)
    return !!(entry && disabledResults[entry.id])
  }

  // The Settings pane uses the same entries, guards and providers as the menu.
  function settingsRows(routes, branch, query) {
    var q = String(query || "").trim()
    var rows = []
    for (var i = 0; i < itemOrder.length; i++) {
      var entry = MenuModel.item(items_, itemOrder[i])
      if (!entry) continue
      var inScope = branch && !q ? entry.parent === branch : routes.some(function(route) {
        if (route.children) return q ? MenuModel.isDescendantOf(items_, entry.id, route.id) : entry.parent === route.id
        return entry.id === route.id || (q && MenuModel.isDescendantOf(items_, entry.id, route.id))
      })
      if (!inScope) continue
      var titleMatches = entry.title && entry.title.toLowerCase().indexOf(q.toLowerCase()) !== -1
      if (q && !titleMatches && !MenuModel.matchesQuery(entry, q, true)) continue
      if (!isVisible(entry)) continue
      var detail = q ? MenuModel.parentPathFor(items_, entry.id) : entry.description
      rows.push(displayRow(entry, detail, entry.order))
    }
    return rows
  }

  function fuzzyFill(results, misses, q) {
    var words = function(entry) { return (entry.aliases || []).concat(entry.searchTerms || [], [entry.id.split(".").pop()]) }
    return FuzzySearch.fill(results, misses, q, {
      strong: function(row) {
        var entry = MenuModel.item(items_, row.itemId)
        return FuzzySearch.strong(q, entry.label, words(entry))
      },
      name: function(entry) { return entry.label },
      extras: words,
      result: function(entry) {
        var row = displayRow(entry, MenuModel.parentPathFor(items_, entry.id), 0)
        row.key = row.itemId
        return row
      }
    })
  }

  readonly property var rows: {
    var q = query.trim()
    var active = MenuModel.item(items_, activeMenu) ? activeMenu : "root"
    var list = []
    var misses = []
    for (var i = 0; i < itemOrder.length; i++) {
      var entry = MenuModel.item(items_, itemOrder[i])
      if (!entry || entry.id === "root") continue
      if (q) {
        if (!MenuModel.isDescendantOf(items_, entry.id, active)) continue
        var shown = isVisible(entry) && !entryDisabled(entry)
        if (!MenuModel.matchesQuery(entry, q, shown)) { if (shown) misses.push(entry); continue }
        list.push(displayRow(entry, MenuModel.parentPathFor(items_, entry.id), MenuModel.searchScore(items_, entry, q)))
      } else {
        if (entry.parent !== active || !isVisible(entry)) continue
        list.push(displayRow(entry, "", entry.order))
      }
    }
    if (q) list.sort(function(a, b) { return a.score !== b.score ? a.score - b.score : a.path.localeCompare(b.path) })
    var results = list.map(function(r) { r.key = r.itemId; return r })
    if (q) results = fuzzyFill(results, misses, q)
    if (q) results = shortcutRows(q).concat(results)
    if (q && host.addons.option("ask", "menuSearch")) {
      var addonRows = host.addons.launcherRows(q)
      var first = addonRows.filter(function(row) { return row.first || !results.length })
      var last = addonRows.filter(function(row) { return first.indexOf(row) === -1 })
      return first.concat(results, last)
    }
    // webSearch: nothing matched, so offer the query as a DuckDuckGo search
    if (q && !list.length && !shortcutRows(q).length) {
      return results.concat([{ addonRow: true, key: "web-search", label: "Search DuckDuckGo", detail: q,
        glyph: "\udb80\udf49", tile: "#de5833", ink: "#ffffff",
        run: function() { menu.run("xdg-open " + menu.shellQuote("https://duckduckgo.com/?q=" + encodeURIComponent(q))) } }])
    }
    return results
  }

  function openMenu(id, push) {
    if (push && id !== activeMenu) navStack = navStack.concat([activeMenu])
    activeMenu = id
    clearSearch()
    var entry = MenuModel.item(items_, id)
    if (entry && entry.provider) loadProvider(id)
  }
  function goBack() {
    if (navStack.length) {
      var previous = navStack[navStack.length - 1]
      navStack = navStack.slice(0, -1)
      openMenu(previous, false)
    } else {
      var entry = MenuModel.item(items_, activeMenu)
      openMenu(entry && entry.parent ? entry.parent : "root", false)
    }
  }

  // Close first so the action lands on your session, not the island.
  Process { id: runner }
  function run(command) {
    host.view = "rest"
    runner.command = ["bash", "-lc", "sleep 0.15; " + command]
    runner.startDetached()
  }
  // Menu actions that would open a separate eshOS overlay open the
  // island's own view instead.
  function nativeView(command) {
    var c = String(command || "")
    if (c === "eshos-shell guilhermerisu.island show alarms") return "alarms"
    if (c === "eshos-shell guilhermerisu.island show alarm-list") return "alarm-list"
    if (c === "eshos-shell guilhermerisu.island show alarm-clear") return "alarm-clear"
    if (c === "eshos-shell guilhermerisu.island show timer") return "timer"
    if (c === "eshos-shell guilhermerisu.island show calendar") return "calendar"
    if (/^eshos-reminder\s+(-i|--interactive)\s*$/.test(c) || c.indexOf("summon eshos.reminders") !== -1) return "reminder"
    if (c.indexOf("summon eshos.clipboard") !== -1) return "clipboard"
    if (c.indexOf("summon eshos.image-picker") !== -1 && c.indexOf("themes") !== -1) return "themes"
    if (c.indexOf("summon eshos.image-picker") !== -1 && c.indexOf("background") !== -1) return "wallpapers"
    if (/^eshos-menu-keybindings\s*$/.test(c)) return "keybinds"
    var pm = /^eshos-menu-plugin\s+(enable|disable|clone|remove)\s*$/.exec(c)
    if (pm) return "plugin-" + pm[1]
    return ""
  }
  function activate(row) {
    if (!row || row.disabled) return
    // The Apps submenu is a native list in eshOS's menu; the island's
    // launcher covers it.
    if (row.provider === "apps") { host.view = "apps"; return }
    if (row.kind === "app") { if (launcher) launcher.launch({ id: row.appId }); return }
    if (row.kind === "menu" || row.kind === "link") openMenu(row.target || row.itemId, true)
    else if (row.action) { var nv = nativeView(row.action); if (nv) host.view = nv; else run(row.action) }
  }

  row: Component {
    Item {
      id: menuRow
      property var entry: ({})
      property bool selected: false
      readonly property bool isMenu: entry.kind === "menu" || entry.kind === "link"
      readonly property bool isAddon: !!(entry && entry.addonRow)
      readonly property bool isApp: entry.kind === "app"

      Rectangle {
        id: addonTile
        visible: menuRow.isAddon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 28; height: 28; radius: 8
        color: menuRow.isAddon && menuRow.entry.tile ? menuRow.entry.tile : menu.host.theme.fill("subtle")
        Text {
          anchors.centerIn: parent
          visible: menuRow.isAddon
          text: menuRow.isAddon ? String(menuRow.entry.glyph || "") : ""
          color: (menuRow.entry && menuRow.entry.ink) || "#ffffff"
          font.family: menu.host.theme.fontFamily
          font.pixelSize: menu.host.theme.px(15)
        }
      }
      Image {
        id: appIcon
        anchors.centerIn: icon
        width: 24; height: 24
        visible: menuRow.isApp && status === Image.Ready
        source: menuRow.isApp ? IconSource.source(menuRow.entry.appIcon) : ""
        sourceSize.width: 48
        sourceSize.height: 48
        fillMode: Image.PreserveAspectFit
        asynchronous: true
      }
      Text {
        id: icon
        visible: !menuRow.isAddon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 24
        horizontalAlignment: Text.AlignHCenter
        text: menuRow.isApp ? "󰀻" : String(menuRow.entry.icon || "")
        opacity: appIcon.visible ? 0 : 1
        color: menu.host.theme.muted
        font.family: menuRow.entry.iconFont || menu.host.theme.fontFamily
        font.pixelSize: menu.host.theme.px(17)
      }
      Column {
        anchors.left: menuRow.isAddon ? addonTile.right : icon.right
        anchors.leftMargin: 12
        anchors.right: chevron.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1
        Text {
          width: parent.width
          text: String(menuRow.entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: menu.host.theme.text
          font.family: menu.host.theme.textFontFamily
          font.letterSpacing: menu.host.theme.tracking(menu.host.theme.textFontFamily, menu.host.theme.size.title3)
          font.pixelSize: menu.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          visible: text !== ""
          text: String(menuRow.entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: menu.host.theme.muted
          font.family: menu.host.theme.textFontFamily
          font.letterSpacing: menu.host.theme.tracking(menu.host.theme.textFontFamily, menu.host.theme.size.subheadline)
          font.pixelSize: menu.host.theme.size.subheadline
        }
      }
      Text {
        id: chevron
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: menuRow.isMenu
        text: "󰅂"
        color: menu.host.theme.muted
        font.family: menu.host.theme.fontFamily
        font.pixelSize: menu.host.theme.px(16)
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/io.github.smoothpixels.lock-designs/Service.qml
put 644 /usr/share/eshos/shell/addons/io.github.smoothpixels.lock-designs/Service.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import "Bridge.js" as Bridge

// Lock Designs: the lock screen itself. A clone of eshOS's eshos.lock, so
// the session lock, the PAM password and fingerprint flows and display
// blanking are the stock ones. What changes is that the lock surface shows
// one of the designs in ~/.config/eshos/lock-designs instead of a fixed
// view, and this service also owns the design list, the saved selection, the
// preview window, and the verified on-demand asset downloads that
// Picker.qml drives.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property string eshosPath: ""

  readonly property string pluginId: manifest && manifest.id ? String(manifest.id) : "io.github.smoothpixels.lock-designs"
  readonly property string home: Quickshell.env("HOME")
  readonly property string userName: Quickshell.env("USER") || Quickshell.env("LOGNAME")
  readonly property string pluginDir: decodeURIComponent(Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "").replace(/\/$/, ""))

  // Everything a design needs lives in one folder: the design files, the
  // base components they build on, previews, the asset catalog, downloaded
  // assets and this plugin's settings. Users drop their own designs in too.
  readonly property string designsDir: home + "/.config/eshos/lock-designs"
  readonly property string previewsDir: designsDir + "/thirdparty-previews"
  readonly property string settingsPath: designsDir + "/settings.json"
  readonly property string catalogPath: designsDir + "/thirdparty-assets.json"
  readonly property string fallbackDesignPath: designsDir + "/Classic.qml"
  readonly property string defaultDesignId: "my-classic"
  readonly property string currentBackgroundLink: home + "/.local/state/eshos/current/background"
  // Name of the active eshOS theme, shown in the picker header. eshOS
  // writes it lower-case with dashes; shown as words.
  readonly property string themeNamePath: home + "/.local/state/eshos/current/theme.name"
  property string themeName: ""
  function titleCase(s) {
    return String(s).split(/[-_ ]+/).filter(function(w) { return w.length > 0 })
      .map(function(w) { return w.charAt(0).toUpperCase() + w.slice(1) }).join(" ")
  }
  FileView {
    path: root.themeNamePath
    watchChanges: true
    printErrors: false
    onLoaded: root.themeName = root.titleCase(String(text() || "").trim())
    onFileChanged: reload()
  }

  // ---------------------------------------------------------------------
  // Lock state. Same shape as eshos.lock so the behaviour users know
  // (stranded-lock recovery, blanking, fingerprint retry) is unchanged.
  // ---------------------------------------------------------------------
  property bool lockRequested: false
  property bool pendingSessionLock: false
  property bool authenticatingPassword: false
  property bool fingerprintAuthenticating: false
  property bool passwordPamConfigured: false
  property bool fingerprintConfigured: false
  property bool previewVisible: false
  property bool displayBlanked: false
  property string enteredPassword: ""
  property string pendingPassword: ""
  property string failureMessage: ""
  property int failedAttempts: 0
  property string backgroundPath: ""
  property int backgroundVersion: 0
  property string lastEvent: "init"
  property string lastEventAt: ""
  property bool strandedLock: false
  property bool strandedLockResolved: false

  // The session lock does not always announce that it let go, which left this
  // true after an unlock and every later lock refused. So it is read again
  // after each change, counted by lockRevision.
  property int lockRevision: 0
  readonly property bool locked: {
    var revision = lockRevision
    var requested = lockRequested, held = sessionLock.locked, secure = sessionLock.secure
    return requested || held || secure
  }
  function recheckLocked() { Qt.callLater(function() { root.lockRevision++ }) }
  readonly property bool authenticating: authenticatingPassword || fingerprintAuthenticating

  function realScreenCount() {
    var screens = Quickshell.screens || []
    var count = 0
    for (var i = 0; i < screens.length; i++) {
      var screen = screens[i]
      if (screen && screen.name && screen.width > 0 && screen.height > 0) count += 1
    }
    return count
  }

  function hasRealScreen() { return realScreenCount() > 0 }

  property double lastScreensChangeAt: 0  // caelestia
  function queueSessionLock() {
    pendingSessionLock = true
    if (Date.now() - root.lastScreensChangeAt > 1500 && hasRealScreen()) {
      root.requestSessionLock()
      if (!pendingSessionLockTimer.running) pendingSessionLockTimer.start()
      return
    }
    if (!sessionLockStabilizeTimer.running) logEvent("lock-pending: screen-stabilizing")
    sessionLockStabilizeTimer.restart()
    if (!pendingSessionLockTimer.running) pendingSessionLockTimer.start()
  }

  // caelestia: the desktop as it was just before locking, for designs that
  // animate in from it. Private tmpfs, removed on unlock.
  readonly property string desktopShotDir: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/eshos-lock"
  property bool desktopShotTaken: false
  property bool desktopShotOk: false
  Process {
    id: desktopShotProc
    onExited: function(code) { if (!root.desktopShotTaken) root.desktopShotOk = code === 0; root.desktopShotDone() }
  }
  Timer { id: desktopShotGuard; interval: 350; onTriggered: root.desktopShotDone() }
  function desktopShotDone() {
    if (root.desktopShotTaken) return
    desktopShotGuard.stop()
    root.desktopShotTaken = true
    root.requestSessionLock()
  }
  // The island's shape right now; nothing if the island can't say.
  function islandGeometry() {
    try { var r = IpcRegistry.call("caelestia.island", "lockGeometry", []); return r.ran ? r.output : "" }
    catch (e) { return "" }
  }
  property double desktopShotSerial: 0
  function nextDesktopShotSerial() { root.desktopShotSerial = Date.now(); return String(root.desktopShotSerial) }
  function desktopShotFor(scr) {
    return root.desktopShotOk && scr ? root.desktopShotDir + "/" + scr.name + "-" + root.desktopShotSerial + ".ppm" : ""
  }
  function clearDesktopShot() {
    root.desktopShotTaken = false
    root.desktopShotOk = false
    Quickshell.execDetached(["rm", "-rf", root.desktopShotDir])
  }
  function requestSessionLock() {
    if (!lockRequested || sessionLock.locked || sessionLock.secure) return
    if (sessionLockStabilizeTimer.running) return
    if (!hasRealScreen()) {
      if (!pendingSessionLock || lastEvent !== "lock-pending: no-real-screen") logEvent("lock-pending: no-real-screen")
      pendingSessionLock = true
      if (!pendingSessionLockTimer.running) pendingSessionLockTimer.start()
      return
    }
    if (!root.desktopShotTaken) {
      if (!desktopShotProc.running) {
        desktopShotProc.command = ["bash", "-c", 'umask 077; d="$1"; n="$2"; g="$3"; shift 3; rm -rf "$d"; mkdir -p "$d"; printf %s "$g" >"$d/island.json"; for o in "$@"; do grim -t ppm -o "$o" "$d/$o-$n.ppm.part" && mv "$d/$o-$n.ppm.part" "$d/$o-$n.ppm" & done; wait', "_", root.desktopShotDir, root.nextDesktopShotSerial(), root.islandGeometry()]
          .concat(Quickshell.screens.map(function(s) { return s.name }))
        desktopShotProc.running = true
        desktopShotGuard.restart()
      }
      return
    }
    pendingSessionLock = false
    pendingSessionLockTimer.stop()
    sessionLock.locked = true
  }

  // ext-session-lock outlives its client and a shell restart carries no lock
  // over, so a session found locked this early is an orphan behind Hyprland's
  // failsafe. Outputs are often still absent here, so ask until the answer
  // means something.
  function checkStrandedLock() {
    if (strandedLockResolved || strandedLockCheckProc.running) return
    if (locked || lockRequested) { strandedLockResolved = true; return }
    strandedLockCheckProc.running = true
  }

  function recoverStrandedLock() {
    if (!strandedLock || locked || !passwordPamConfigured) return
    strandedLock = false
    logEvent("lock-stranded: recovering")
    beginLock()
  }

  function refreshBackground() { if (!readlinkProc.running) readlinkProc.running = true }
  function refreshFingerprintStatus() { if (!fingerprintCheckProc.running) fingerprintCheckProc.running = true }

  function logEvent(event) {
    lastEvent = event
    lastEventAt = new Date().toISOString()
    console.log("lock-designs " + lastEventAt + " " + event)
  }

  function resetAuthenticationState() {
    enteredPassword = ""
    pendingPassword = ""
    failureMessage = ""
    failedAttempts = 0
    authenticatingPassword = false
    fingerprintAuthenticating = false
    fingerprintRetryTimer.stop()
    root.stopFace()
    if (passwordPam.active) passwordPam.abort()
    if (fingerprintPam.active) fingerprintPam.abort()
  }

  function beginLock() {
    if (!passwordPamConfigured) { logEvent("lock-denied: missing-pam"); return false }
    resetAuthenticationState()
    root.desktopShotTaken = false
    root.desktopShotOk = false
    lockRequested = true
    displayBlanked = false
    armBlankTimer()
    logEvent("lock-requested")
    queueSessionLock()
    Qt.callLater(function() {
      root.refreshBackground()
      root.refreshFingerprintStatus()
    })
    return true
  }

  // caelestia: designs that animate out get to finish before the unlock.
  property bool unlockOutro: false
  Timer { id: unlockOutroGuard; interval: 2000; onTriggered: root.finishUnlock() }
  function beginUnlock() {
    if (["my-pill"].indexOf(root.activeDesignId) === -1 || root.unlockOutro) { root.finishUnlock(); return }
    root.unlockOutro = true
    unlockOutroGuard.restart()
  }
  function finishUnlock() {
    root.unlockOutro = false
    unlockOutroGuard.stop()
    if (!root.locked && !lockRequested) return
    lockRequested = false
    pendingSessionLock = false
    sessionLockStabilizeTimer.stop()
    pendingSessionLockTimer.stop()
    resetAuthenticationState()
    idleBlankTimer.stop()
    sessionLock.locked = false
    recheckLocked()
    root.clearDesktopShot()
    logEvent("unlocked")
    runWake()
  }

  function armBlankTimer() {
    idleBlankTimer.armedAt = Date.now()
    idleBlankTimer.restart()
  }

  function runWake() {
    displayBlanked = false
    if (!wakeProcess.running) wakeProcess.running = true
    if (lockRequested) armBlankTimer()
  }

  function runBlank() {
    return // caelestia-mode: the lock screen never blanks the display
    displayBlanked = true
    if (!blankProcess.running) blankProcess.running = true
  }

  function submitPassword(value) {
    var password = String(value || "")
    if (!lockRequested || authenticatingPassword || password.length === 0) return
    runWake()
    pendingPassword = password
    failureMessage = ""
    authenticatingPassword = true
    if (!passwordPam.start()) { handlePasswordFailure(); return }
    Qt.callLater(respondToPasswordPrompt)
  }

  function respondToPasswordPrompt() {
    if (!authenticatingPassword || !passwordPam.active || !passwordPam.responseRequired) return
    passwordPam.respond(pendingPassword)
  }

  function handlePasswordFailure() {
    if (!lockRequested) return
    authenticatingPassword = false
    enteredPassword = ""
    pendingPassword = ""
    failedAttempts += 1
    failureMessage = "Authentication failed (" + failedAttempts + ")"
    runWake()
  }

  // Face unlock (Glance), run only when asked for.
  readonly property string faceCtl: "/usr/bin/glancectl"
  property bool faceConfigured: false
  property bool faceAuthenticating: false
  property int faceFailures: 0
  Process {
    id: faceCheck
    running: true
    // Turning off Glance can leave the enrollment on disk.
    command: ["sh", "-c", "test -f \"$1\" && systemctl --user is-enabled --quiet glanced.service && systemctl --user is-active --quiet glanced.service",
              "face-check", root.home + "/.local/share/glance/enrollment.bin"]
    onExited: function(code) { root.faceConfigured = code === 0 }
  }
  Process {
    id: faceProc
    command: [root.faceCtl, "authenticate", "--json"]
    onExited: function(code) { root.faceDone(code === 0) }
  }
  Timer { id: faceGuard; interval: 20000; onTriggered: { root.faceDone(false); faceProc.running = false } }
  function startFace() {
    if (!lockRequested || !root.locked || !root.faceConfigured || root.unlockOutro
        || root.authenticatingPassword || root.faceAuthenticating || faceProc.running) return
    runWake()
    failureMessage = ""
    root.faceAuthenticating = true
    faceGuard.restart()
    faceProc.running = true
  }
  function faceDone(recognised) {
    // A scan that was cancelled (unlocked, or a new lock) counts for nothing.
    if (!root.faceAuthenticating) return
    faceGuard.stop()
    root.faceAuthenticating = false
    if (!lockRequested) return
    if (recognised) root.beginUnlock()
    else root.faceFailures += 1
  }
  function stopFace() {
    faceGuard.stop()
    root.faceAuthenticating = false
    root.faceFailures = 0
    faceProc.running = false
    root.faceConfigured = false
    faceCheck.running = true
  }
  function startFingerprint() {
    if (!lockRequested || !sessionLock.secure || !fingerprintConfigured) return
    if (fingerprintPam.active || fingerprintAuthenticating) return
    fingerprintAuthenticating = true
    if (!fingerprintPam.start()) fingerprintAuthenticating = false
  }

  function handleFingerprintFinished(result) {
    fingerprintAuthenticating = false
    if (!lockRequested) return
    if (result === PamResult.Success) beginUnlock()
    else if (fingerprintConfigured) fingerprintRetryTimer.restart()
  }

  // ---------------------------------------------------------------------
  // Designs: shipped ones are synced into designsDir on load, then the folder
  // is scanned so user-added files show up alongside them.
  // ---------------------------------------------------------------------
  property var designs: []
  property int designsRevision: 0
  property bool synced: false

  function designById(id) {
    var key = String(id || "")
    if (key.length === 0) return null
    for (var i = 0; i < designs.length; i++) if (designs[i].id === key) return designs[i]
    return null
  }

  function rescanDesigns() {
    if (!scanProc.running) scanProc.running = true
  }

  // A design that fetches assets is only usable once every file is on disk;
  // otherwise it would render with a missing video or font.
  function designUsable(d) {
    if (!d) return false
    if (!catalog[d.id]) return true
    return installedAssets[d.id] === true
  }

  // ---------------------------------------------------------------------
  // Settings: a small JSON file next to the designs. The first run adopts a
  // design a previously installed lock plugin had saved in shell.json, if
  // there is one, so switching over keeps the lock screen the user picked.
  // ---------------------------------------------------------------------
  property var settings: ({})
  property bool settingsLoaded: false
  property string legacyDesignId: ""
  readonly property string selectedDesignId: settings && settings.design ? String(settings.design) : legacyDesignId
  readonly property bool twelveHour: settings && settings.twelveHour === true
  // Empty means "follow the theme font".
  readonly property string fontSetting: settings && settings.font ? String(settings.font) : ""
  readonly property string displayFont: fontSetting.length > 0 ? fontSetting : Style.font.family
  readonly property var activeDesign: {
    var d = designById(selectedDesignId)
    if (!designUsable(d)) d = designById(defaultDesignId)
    return d
  }
  readonly property string activeDesignId: activeDesign ? activeDesign.id : ""
  readonly property string activeDesignPath: activeDesign ? activeDesign.path : fallbackDesignPath

  // Runs after each of the three async loads (sync, settings, shell.json);
  // whichever lands last completes the adoption.
  function adoptLegacyDesign() {
    if (!synced || !settingsLoaded || legacyDesignId.length === 0) return
    if (settings && settings.design) return
    if (!designById(legacyDesignId)) return
    saveSettings({ design: legacyDesignId })
    logEvent("adopted-design: " + legacyDesignId)
  }

  function saveSettings(patch) {
    var next = {}
    for (var k in settings) next[k] = settings[k]
    for (var p in patch) next[p] = patch[p]
    settings = next
    if (!synced) return
    settingsFile.setText(JSON.stringify(next, null, 2) + "\n")
  }

  function setDesign(id) {
    var d = designById(id)
    if (!d) return "unknown-design"
    if (!designUsable(d)) return "assets-missing"
    saveSettings({ design: d.id })
    return "ok"
  }

  function setTwelveHour(on) {
    saveSettings({ twelveHour: on === true })
  }

  function setDisplayFont(family) {
    saveSettings({ font: String(family || "") })
  }

  // ---------------------------------------------------------------------
  // Asset catalog and verified downloads.
  // ---------------------------------------------------------------------
  property var catalog: ({})
  property var installedAssets: ({})
  // id -> { phase: queued|downloading|verifying|failed, fileIndex, fileCount,
  //         bytes, doneBytes, totalBytes, error }
  property var downloads: ({})
  property var downloadQueue: []

  function scanInstalled() {
    if (!installedScanProc.running) installedScanProc.running = true
  }

  function patchDownload(id, patch) {
    var current = downloads[id] || {}
    var next = {}
    for (var k in current) next[k] = current[k]
    for (var p in patch) next[p] = patch[p]
    var copy = {}
    for (var c in downloads) copy[c] = downloads[c]
    copy[id] = next
    downloads = copy
  }

  function clearDownload(id) {
    var copy = {}
    for (var c in downloads) if (c !== id) copy[c] = downloads[c]
    downloads = copy
  }

  // Catalog paths are relative and stay inside designsDir, whatever a hand-
  // edited catalog says.
  function safeRelativePath(p) {
    var s = String(p || "")
    return s.length > 0 && s.indexOf("..") === -1 && s.charAt(0) !== "/" && s.indexOf("\\") === -1
  }

  function safeAssetsDir(d) {
    return /^[a-z0-9][a-z0-9._-]*-assets$/.test(String(d || ""))
  }

  function downloadAssets(id) {
    var entry = catalog[id]
    if (!entry || !Array.isArray(entry.files) || entry.files.length === 0) return "no-catalog-entry"
    if (installedAssets[id] === true) return "installed"
    var state = downloads[id]
    if (state && state.phase !== "failed") return "busy"
    if (!safeAssetsDir(entry.assetsDir)) {
      patchDownload(id, { phase: "failed", error: "Refusing the catalog's asset folder name: " + entry.assetsDir })
      return "bad-catalog"
    }
    var total = 0
    for (var i = 0; i < entry.files.length; i++) {
      var f = entry.files[i]
      if (!safeRelativePath(f.path) || !f.url) {
        patchDownload(id, { phase: "failed", error: "Refusing a malformed catalog entry for " + id })
        return "bad-catalog"
      }
      // No digest, no download: this is the whole point of the catalog.
      if (!/^[0-9a-fA-F]{64}$/.test(String(f.sha256 || ""))) {
        patchDownload(id, { phase: "failed", error: "The catalog has no SHA-256 digest for " + f.path + ", refusing to download it." })
        return "unpinned"
      }
      total += Number(f.size) > 0 ? Number(f.size) : 0
    }
    patchDownload(id, { phase: "queued", fileIndex: 0, fileCount: entry.files.length, bytes: 0, doneBytes: 0, totalBytes: total, error: "" })
    downloadQueue.push(id)
    pumpDownloads()
    return "ok"
  }

  function cancelDownload(id) {
    var i = downloadQueue.indexOf(id)
    if (i !== -1) downloadQueue.splice(i, 1)
    if (fetchProc.running && fetchProc.currentId === id) {
      fetchProc.cancelled = true
      fetchProc.running = false
    }
    clearDownload(id)
  }

  // One file at a time across the whole queue. Each file is fetched to a
  // .part file, hashed, and only moved into place when the digest matches;
  // mirrors listed in the catalog are tried in order.
  function pumpDownloads() {
    if (fetchProc.running || downloadQueue.length === 0) return
    var id = downloadQueue[0]
    var entry = catalog[id]
    var state = downloads[id]
    if (!entry || !state || state.phase === "failed") { downloadQueue.shift(); pumpDownloads(); return }
    if (state.fileIndex >= entry.files.length) {
      downloadQueue.shift()
      clearDownload(id)
      scanInstalled()
      logEvent("assets-installed: " + id)
      pumpDownloads()
      return
    }
    var f = entry.files[state.fileIndex]
    var dest = designsDir + "/" + entry.assetsDir + "/" + f.path
    var urls = [String(f.url)]
    if (Array.isArray(f.mirrors)) for (var m = 0; m < f.mirrors.length; m++) urls.push(String(f.mirrors[m]))
    patchDownload(id, { phase: "downloading", bytes: 0 })
    fetchProc.currentId = id
    fetchProc.cancelled = false
    fetchProc.lastError = ""
    fetchProc.command = ["bash", "-c", root.fetchScript, "lock-designs-fetch", dest, String(f.sha256).toLowerCase()].concat(urls)
    fetchProc.running = true
  }

  readonly property string fetchScript: '
    dest="$1"; want="$2"; shift 2
    part="$dest.part"
    mkdir -p "$(dirname "$dest")" || { echo "FAIL:cannot create $(dirname "$dest")"; exit 1; }
    for url in "$@"; do
      rm -f "$part"
      echo "SOURCE:$url"
      curl -fsSL --retry 2 --retry-delay 1 --connect-timeout 20 --max-time 7200 -o "$part" "$url" &
      cpid=$!
      while kill -0 "$cpid" 2>/dev/null; do
        sz=$(stat -c%s "$part" 2>/dev/null || echo 0)
        echo "BYTES:$sz"
        sleep 0.25
      done
      if ! wait "$cpid" || [ ! -f "$part" ]; then echo "FAIL:download failed from $url"; continue; fi
      echo "VERIFY"
      got=$(sha256sum "$part" | cut -d" " -f1)
      if [ "$got" = "$want" ]; then mv -f "$part" "$dest"; echo "OK"; exit 0; fi
      echo "FAIL:digest mismatch from $url"
      rm -f "$part"
    done
    rm -f "$part"
    exit 1
  '

  function removeAssets(id) {
    var entry = catalog[id]
    if (!entry || !safeAssetsDir(entry.assetsDir)) return "no-catalog-entry"
    if (downloads[id] && downloads[id].phase !== "failed") return "busy"
    removeAssetsProc.command = ["rm", "-rf", "--", designsDir + "/" + entry.assetsDir]
    removeAssetsProc.running = true
    return "ok"
  }

  function designAssetsDir(d) {
    if (!d) return ""
    if (d.assetsDir && d.assetsDir.length > 0) return d.assetsDir
    return catalog[d.id] ? String(catalog[d.id].assetsDir || "") : ""
  }

  onActiveDesignIdChanged: prefetchTimer.restart()

  // ---------------------------------------------------------------------
  // Preview: the design full screen on a layer above everything, without
  // locking. Enter adopts the previewed design, Esc or a click closes.
  // ---------------------------------------------------------------------
  property string previewDesignId: ""
  readonly property var previewDesign: designById(previewDesignId) || activeDesign

  property var previewScreen: null

  // The screen Hyprland says has focus, so the window opens where the user
  // is looking on a multi-monitor desk; falls back to the first screen.
  function focusedScreen() {
    var name = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
    var screens = Quickshell.screens || []
    for (var i = 0; i < screens.length; i++) if (screens[i].name === name) return screens[i]
    return screens.length > 0 ? screens[0] : null
  }

  // Optional screen name (as `hyprctl monitors` lists them) puts the preview
  // on that output instead of the focused one.
  // The hint pill in the preview fades a few seconds after the last key or
  // wheel step, so a design can be looked at (or captured) without it.
  property bool previewHintShown: true
  Timer {
    interval: 4000
    running: root.previewVisible && root.previewHintShown
    onTriggered: root.previewHintShown = false
  }

  function showPreview(id, screenName) {
    previewHintShown = true
    var wanted = String(screenName || "")
    var chosen = null
    if (wanted.length > 0) {
      var screens = Quickshell.screens || []
      for (var i = 0; i < screens.length; i++) if (screens[i].name === wanted) chosen = screens[i]
    }
    previewScreen = chosen || focusedScreen()
    previewDesignId = String(id || "")
    refreshBackground()
    refreshFingerprintStatus()
    previewVisible = true
  }

  // Designs worth browsing full screen: every one whose assets are present.
  readonly property var browsable: designs.filter(function(d) { return root.designUsable(d) })

  // Arrow keys and the wheel step through them while the preview is up.
  function previewStep(delta) {
    var list = browsable
    if (list.length === 0) return
    var currentId = previewDesign ? previewDesign.id : activeDesignId
    var index = -1
    for (var i = 0; i < list.length; i++) if (list[i].id === currentId) { index = i; break }
    index = index < 0 ? 0 : (index + delta + list.length) % list.length
    previewDesignId = list[index].id
  }

  function hidePreview() { previewVisible = false }

  // ---------------------------------------------------------------------
  // Windows
  // ---------------------------------------------------------------------
  WlSessionLock {
    id: sessionLock
    locked: false

    onSecureStateChanged: {
      root.recheckLocked()
      root.logEvent("secure=" + secure)
      if (secure) {
        root.pendingSessionLock = false
        sessionLockStabilizeTimer.stop()
        pendingSessionLockTimer.stop()
        root.startFingerprint()
      }
    }

    onLockStateChanged: {
      root.logEvent("session-locked=" + locked)
      root.recheckLocked()
      if (locked) {
        root.pendingSessionLock = false
        sessionLockStabilizeTimer.stop()
        pendingSessionLockTimer.stop()
      }
      if (!locked && root.lockRequested) {
        root.lockRequested = false
        root.pendingSessionLock = false
        sessionLockStabilizeTimer.stop()
        pendingSessionLockTimer.stop()
        root.resetAuthenticationState()
        root.runWake()
      }
    }

    WlSessionLockSurface {
      id: lockSurface
      color: Colors.background
      Rectangle {
        visible: AlarmState.ringing
        onVisibleChanged: if (visible && root.lockRequested) root.runWake()
        z: 20
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: 32
        width: Math.min(350, parent.width - 24)
        height: 106
        radius: 26
        color: "#101010"
        AlarmControls { anchors.fill: parent; anchors.margins: 15 }
      }

      // caelestia: the desktop grab, shown first and until the design has drawn.
      property string grabShownFor: ""
      readonly property bool designMayLoad: !lockHost.desktopPath || grabShownFor === lockHost.desktopPath
      Image {
        id: lockGrab
        anchors.fill: parent
        z: 1
        visible: !lockHost.ready && lockHost.loadError.length === 0 && !lockGrabGuard.expired
        source: lockHost.desktopPath ? "file://" + lockHost.desktopPath : ""
        asynchronous: false
        cache: true
        Connections {
          target: lockGrab.Window.window
          ignoreUnknownSignals: true
          function onFrameSwapped() { if (lockGrab.status === Image.Ready) lockSurface.grabShownFor = lockHost.desktopPath }
        }
        // Never hold the design back for long, nor cover a design that never shows.
        Timer { interval: 150; running: lockHost.desktopPath.length > 0; onTriggered: lockSurface.grabShownFor = lockHost.desktopPath }
        Timer { id: lockGrabGuard; property bool expired: false; interval: 4000; running: lockHost.desktopPath.length > 0; onRunningChanged: if (running) expired = false; onTriggered: expired = true }
      }
      LockHost {
        id: lockHost
        anchors.fill: parent
        designPath: lockSurface.designMayLoad ? root.activeDesignPath : ""
        fallbackPath: root.fallbackDesignPath
        backgroundPath: root.backgroundPath
        backgroundVersion: root.backgroundVersion
        fingerprintConfigured: root.fingerprintConfigured
        authenticatingPassword: root.authenticatingPassword
        failureMessage: root.failureMessage
        failedAttempts: root.failedAttempts
        inputEnabled: root.lockRequested
        loadBackground: root.locked
        passwordText: root.enteredPassword
        videoPlaying: !root.displayBlanked
        twelveHour: root.twelveHour
        displayFont: root.displayFont
        unlockPlayback: root.unlockOutro
        desktopPath: root.desktopShotFor(lockSurface.screen)
        faceConfigured: root.faceConfigured
        faceAuthenticating: root.faceAuthenticating
        faceFailures: root.faceFailures
        onFaceRequested: root.startFace()
        designStore: root
        onUnlockFinished: root.finishUnlock()
        onPasswordTextEdited: function(password) { root.enteredPassword = password }
        onSubmitPassword: function(password) { root.submitPassword(password) }
        onClearFailureRequested: root.failureMessage = ""
        onWakeRequested: root.runWake()
      }
    }
  }

  PanelWindow {
    id: previewWindow
    screen: root.previewScreen
    visible: root.previewVisible
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "eshos-lock-preview"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    // Only instantiated while showing, so no design (or its video) lives in
    // memory between previews.
    Loader {
      anchors.fill: parent
      active: root.previewVisible
      sourceComponent: LockHost {
        designPath: root.previewDesign ? root.previewDesign.path : root.fallbackDesignPath
        fallbackPath: root.fallbackDesignPath
        backgroundPath: root.backgroundPath
        backgroundVersion: root.backgroundVersion
        fingerprintConfigured: root.fingerprintConfigured
        inputEnabled: false
        loadBackground: true
        videoPlaying: root.previewVisible
        twelveHour: root.twelveHour
        displayFont: root.displayFont
      }
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
      onClicked: root.previewVisible = false
    }

    Item {
      id: previewKeys
      anchors.fill: parent
      focus: true
      Keys.onPressed: function(event) {
        root.previewHintShown = true
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Q) {
          root.previewVisible = false
          event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          if (root.previewDesign) root.setDesign(root.previewDesign.id)
          root.previewVisible = false
          event.accepted = true
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up || event.key === Qt.Key_PageUp || event.key === Qt.Key_Backspace) {
          root.previewStep(-1)
          event.accepted = true
        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down || event.key === Qt.Key_PageDown || event.key === Qt.Key_Space || event.key === Qt.Key_Tab) {
          root.previewStep(1)
          event.accepted = true
        }
      }

      // Wheel in any direction browses too. Touchpads send many small
      // deltas, so they are summed and a step is taken per notch's worth.
      property real wheelAccum: 0
      WheelHandler {
        onWheel: function(event) {
          root.previewHintShown = true
          var d = event.angleDelta.y !== 0 ? event.angleDelta.y : -event.angleDelta.x
          previewKeys.wheelAccum += d
          if (Math.abs(previewKeys.wheelAccum) >= 100) {
            root.previewStep(previewKeys.wheelAccum < 0 ? 1 : -1)
            previewKeys.wheelAccum = 0
          }
        }
      }
    }

    Rectangle {
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(28)
      width: hint.implicitWidth + Style.space(28)
      height: hint.implicitHeight + Style.space(14)
      radius: height / 2
      color: Qt.rgba(0, 0, 0, 0.55)
      opacity: root.previewHintShown ? 1 : 0
      visible: opacity > 0
      Behavior on opacity { NumberAnimation { duration: 350 } }
      Text {
        id: hint
        anchors.centerIn: parent
        text: (root.previewDesign ? root.previewDesign.name : "Preview")
          + (root.previewDesign && root.previewDesign.id === root.activeDesignId ? "  ·  in use" : "  ·  Enter to use it")
          + "  ·  ← → to browse  ·  Esc to close"
        color: "#f2f2f2"
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }

    onVisibleChanged: if (visible) Qt.callLater(function() { previewKeys.forceActiveFocus() })
  }

  // ---------------------------------------------------------------------
  // PAM
  // ---------------------------------------------------------------------
  PamContext {
    id: passwordPam
    config: "eshos-lock-password"
    user: root.userName
    onResponseRequiredChanged: root.respondToPasswordPrompt()
    onPamMessage: root.respondToPasswordPrompt()
    onCompleted: function(result) {
      root.authenticatingPassword = false
      root.pendingPassword = ""
      if (!root.lockRequested) return
      if (result === PamResult.Success) root.beginUnlock()
      else root.handlePasswordFailure()
    }
    onError: function(error) { root.handlePasswordFailure() }
  }

  PamContext {
    id: fingerprintPam
    config: "eshos-lock-fingerprint"
    user: root.userName
    onCompleted: function(result) { root.handleFingerprintFinished(result) }
    onError: function(error) {
      root.fingerprintAuthenticating = false
      if (root.lockRequested && root.fingerprintConfigured) fingerprintRetryTimer.restart()
    }
  }

  Timer {
    id: fingerprintRetryTimer
    interval: 250
    repeat: false
    onTriggered: root.startFingerprint()
  }

  // ---------------------------------------------------------------------
  // Processes
  // ---------------------------------------------------------------------
  Process {
    id: readlinkProc
    command: ["readlink", "-f", root.currentBackgroundLink]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var next = String(text || "").trim()
        var changed = next !== root.backgroundPath
        if (changed) {
          root.backgroundPath = next
          root.backgroundVersion += 1
        }
      }
    }
  }

  Process {
    id: fingerprintCheckProc
    command: ["bash", "-c", "if [[ -f /etc/pam.d/eshos-lock-fingerprint ]] && command -v fprintd-list >/dev/null 2>&1 && fprintd-list \"$USER\" 2>/dev/null | grep -qi finger; then echo yes; else echo no; fi"]
    stdout: StdioCollector { id: fingerprintCheckStdout; waitForEnd: true }
    onExited: {
      root.fingerprintConfigured = String(fingerprintCheckStdout.text || "").trim() === "yes"
      if (root.lockRequested && root.fingerprintConfigured) root.startFingerprint()
      else if (!root.fingerprintConfigured && fingerprintPam.active) fingerprintPam.abort()
    }
  }

  Process {
    id: strandedLockCheckProc
    command: ["bash", "-c", "eshos-hyprland-session-locked"]
    onExited: function(exitCode) {
      // No output to read the lock off yet.
      if (exitCode === 2) return
      root.strandedLockResolved = true
      root.strandedLock = exitCode === 0 && !root.locked && !root.lockRequested
      root.recoverStrandedLock()
    }
  }

  Process {
    id: wakeProcess
    command: ["bash", "-c", "eshos-system-wake"]
  }

  Process {
    id: blankProcess
    command: ["bash", "-c", "eshos-brightness-keyboard off; eshos-brightness-display off"]
  }

  // Shipped designs, base components, previews and the catalog are mirrored
  // into designsDir. rsync only touches what changed, so a shell restart is
  // cheap; nothing else in that folder is deleted.
  Process {
    id: syncProc
    command: ["bash", "-c", "set -e; mkdir -p \"$1\"; rsync -a --exclude settings.json \"$0/designs/\" \"$1/\"", root.pluginDir, root.designsDir]
    stderr: StdioCollector { onStreamFinished: if (text) console.warn("lock-designs sync:", String(text).trim()) }
    onExited: function(exitCode) {
      root.synced = true
      if (exitCode !== 0) console.warn("lock-designs: syncing designs into " + root.designsDir + " failed (" + exitCode + ")")
      root.rescanDesigns()
      catalogFile.reload()
      settingsFile.reload()
      Qt.callLater(root.adoptLegacyDesign)
    }
  }

  // Every *.qml in designsDir whose root is a DesignBase is a design. Marker
  // comments in the first lines describe it: `// source: qylock` puts it in
  // the third-party group, `// timebased: true` flags it, `// name:` and
  // `// description:` override the name derived from the file name.
  Process {
    id: scanProc
    command: ["bash", "-c", root.scanScript, "lock-designs-scan", root.designsDir, root.pluginDir]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").split("\n").filter(function(l) { return l.length > 0 })
        var list = lines.map(function(line) {
          var p = line.split("\t")
          var file = p[0]
          var stem = file.replace(/\.qml$/, "")
          var id = "my-" + stem.toLowerCase().replace(/[^a-z0-9]+/g, "-")
          var derived = stem.replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[-_]+/g, " ")
          var source = p[1] || ""
          return {
            id: id,
            file: file,
            path: root.designsDir + "/" + file,
            name: p[3] && p[3].length > 0 ? p[3] : derived,
            description: p[4] || "",
            source: source,
            thirdParty: source.length > 0,
            timeBased: (p[2] || "").length > 0 && p[2] !== "false",
            video: p[5] === "1",
            hasPreview: p[6] === "1",
            shipped: p[7] === "1",
            assetsDir: p[8] || ""
          }
        })
        // Classic, then the shipped originals, then the user's own files,
        // then the third-party ports; alphabetical inside each group.
        function rank(d) {
          if (d.id === root.defaultDesignId) return 0
          if (d.thirdParty) return 3
          return d.shipped ? 1 : 2
        }
        list.sort(function(a, b) {
          var ra = rank(a), rb = rank(b)
          if (ra !== rb) return ra - rb
          return a.name.localeCompare(b.name)
        })
        var before = JSON.stringify(root.designs)
        root.designs = list
        if (JSON.stringify(list) !== before) root.designsRevision += 1
        root.scanInstalled()
        Qt.callLater(root.adoptLegacyDesign)
      }
    }
  }

  readonly property string scanScript: '
    cd "$1" 2>/dev/null || exit 0
    shopt -s nullglob
    for f in *.qml; do
      grep -q "^DesignBase {" "$f" || continue
      head=$(head -n 16 "$f")
      src=$(printf "%s\\n" "$head" | sed -n "s#^// source: *##p" | head -1)
      tb=$(printf "%s\\n" "$head" | sed -n "s#^// timebased: *##p" | head -1)
      nm=$(printf "%s\\n" "$head" | sed -n "s#^// name: *##p" | head -1)
      ds=$(printf "%s\\n" "$head" | sed -n "s#^// description: *##p" | head -1)
      if grep -q -E "MediaPlayer|VideoOutput" "$f"; then vid=1; else vid=0; fi
      stem="${f%.qml}"
      id="my-$(printf "%s" "$stem" | tr "[:upper:]" "[:lower:]" | sed -E "s/[^a-z0-9]+/-/g")"
      if [ -f "thirdparty-previews/$id.jpg" ]; then pv=1; else pv=0; fi
      if [ -f "$2/designs/$f" ]; then sh=1; else sh=0; fi
      as=$(grep -o -m1 -E \'resolvedUrl\\("[A-Za-z0-9._-]+-assets/?"\\)\' "$f" | sed -E \'s/.*"([^"]+-assets)\\/?".*/\\1/\')
      printf "%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$f" "$src" "$tb" "$nm" "$ds" "$vid" "$pv" "$sh" "$as"
    done
  '

  // Which catalog designs have every file on disk.
  Process {
    id: installedScanProc
    command: ["bash", "-c", "cd \"$0\" 2>/dev/null || exit 0; find . -path './*-assets/*' -type f -printf '%P\\n'", root.designsDir]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var present = {}
        String(text || "").split("\n").forEach(function(l) { if (l.length > 0) present[l] = true })
        var installed = {}
        for (var id in root.catalog) {
          var entry = root.catalog[id]
          if (!entry || !Array.isArray(entry.files) || entry.files.length === 0) continue
          var complete = true
          for (var i = 0; i < entry.files.length; i++) {
            if (!present[entry.assetsDir + "/" + entry.files[i].path]) { complete = false; break }
          }
          if (complete) installed[id] = true
        }
        root.installedAssets = installed
      }
    }
  }

  Process {
    id: fetchProc
    property string currentId: ""
    property string lastError: ""
    property bool cancelled: false
    stdout: SplitParser {
      onRead: function(line) {
        var s = String(line)
        if (s.indexOf("BYTES:") === 0) root.patchDownload(fetchProc.currentId, { bytes: parseInt(s.substring(6)) || 0 })
        else if (s === "VERIFY") root.patchDownload(fetchProc.currentId, { phase: "verifying" })
        else if (s.indexOf("FAIL:") === 0) fetchProc.lastError = s.substring(5)
      }
    }
    onExited: function(exitCode) {
      var id = fetchProc.currentId
      if (fetchProc.cancelled) {
        fetchProc.cancelled = false
        root.pumpDownloads()
        return
      }
      if (exitCode !== 0) {
        var i = root.downloadQueue.indexOf(id)
        if (i !== -1) root.downloadQueue.splice(i, 1)
        root.patchDownload(id, { phase: "failed", error: fetchProc.lastError || "Download failed" })
        console.warn("lock-designs: assets for " + id + " failed: " + (fetchProc.lastError || "exit " + exitCode))
        root.pumpDownloads()
        return
      }
      var state = root.downloads[id] || {}
      var entry = root.catalog[id]
      var file = entry && entry.files ? entry.files[state.fileIndex || 0] : null
      var size = file && Number(file.size) > 0 ? Number(file.size) : (state.bytes || 0)
      root.patchDownload(id, { fileIndex: (state.fileIndex || 0) + 1, doneBytes: (state.doneBytes || 0) + size, bytes: 0 })
      root.pumpDownloads()
    }
  }

  Process {
    id: removeAssetsProc
    onExited: root.scanInstalled()
  }

  // ---------------------------------------------------------------------
  // Files
  // ---------------------------------------------------------------------
  FileView {
    id: settingsFile
    path: root.settingsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var parsed = JSON.parse(String(text() || "") || "{}")
        root.settings = parsed && typeof parsed === "object" ? parsed : {}
      } catch (e) {
        console.warn("lock-designs: settings.json is not valid JSON, keeping the last known settings")
      }
      root.settingsLoaded = true
      Qt.callLater(root.adoptLegacyDesign)
    }
    onLoadFailed: {
      root.settingsLoaded = true
      Qt.callLater(root.adoptLegacyDesign)
    }
  }

  FileView {
    id: catalogFile
    path: root.catalogPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try { root.catalog = JSON.parse(String(text() || "") || "{}") } catch (e) { root.catalog = {} }
      root.scanInstalled()
    }
    onLoadFailed: root.catalog = {}
  }

  FileView {
    id: legacySettingsFile
    path: root.home + "/.config/eshos/shell.json"
    printErrors: false
    onLoaded: {
      try {
        var parsed = JSON.parse(String(text() || "") || "{}")
        var list = parsed && Array.isArray(parsed.plugins) ? parsed.plugins : []
        for (var i = 0; i < list.length; i++) {
          var entry = list[i]
          if (entry && String(entry.id || "") === "io.github.sirjul1337.lock-explorer" && entry.design) {
            root.legacyDesignId = String(entry.design)
            break
          }
        }
      } catch (e) {}
      Qt.callLater(root.adoptLegacyDesign)
    }
  }

  FileView {
    path: "/etc/pam.d/eshos-lock-password"
    watchChanges: true
    printErrors: false
    onLoaded: root.passwordPamConfigured = true
    onLoadFailed: root.passwordPamConfigured = false
    onFileChanged: reload()
  }

  // ---------------------------------------------------------------------
  // Timers
  // ---------------------------------------------------------------------
  Timer {
    id: idleBlankTimer
    interval: 5000
    repeat: false
    property double armedAt: 0
    onTriggered: {
      // A countdown frozen by suspend fires right after resume, which would
      // blank the freshly woken unlock screen under the user. Wall-clock time
      // exposes the gap: take a fresh run-up instead of blanking.
      if (Date.now() - armedAt > interval + 2000) { root.armBlankTimer(); return }
      // Only a password check in flight holds the display up; the fingerprint
      // PAM stays armed for the whole lock.
      if (root.lockRequested && !root.authenticatingPassword) root.runBlank()
    }
  }

  Timer {
    id: sessionLockStabilizeTimer
    interval: 500
    repeat: false
    onTriggered: root.requestSessionLock()
  }

  Timer {
    id: pendingSessionLockTimer
    interval: 100
    repeat: true
    onTriggered: root.requestSessionLock()
  }

  Timer {
    id: strandedLockRetryTimer
    interval: 500
    repeat: true
    readonly property int budget: 20
    property int remaining: 20
    running: !root.strandedLockResolved && remaining > 0
    function rearm() { if (!root.strandedLockResolved) remaining = budget }
    onTriggered: {
      remaining -= 1
      root.checkStrandedLock()
    }
  }

  Connections {
    target: Quickshell
    function onScreensChanged() {
      root.lastScreensChangeAt = Date.now()
      root.requestSessionLock()
      strandedLockRetryTimer.rearm()
      root.checkStrandedLock()
    }
  }

  onAuthenticatingPasswordChanged: {
    if (!lockRequested) return
    if (authenticatingPassword) idleBlankTimer.stop()
    else armBlankTimer()
  }

  // No lock before PAM is known good. An answer from before then may be
  // stale (the failsafe can be cleared from a TTY), so re-ask.
  onPasswordPamConfiguredChanged: {
    if (!passwordPamConfigured) return
    strandedLock = false
    strandedLockResolved = false
    strandedLockRetryTimer.rearm()
    checkStrandedLock()
  }

  // ---------------------------------------------------------------------
  // IPC: `eshos-shell lock <method>`
  // ---------------------------------------------------------------------
  // caelestia: SUPER + L straight from Hyprland. The script bound to the same
  // key runs too, arrives later and finds the screen already locking.
  GlobalShortcut {
    appid: "caelestia"
    name: "lock"
    description: "Lock screen"
    onPressed: if (!root.locked) root.beginLock()
  }

  IpcHandler {
    target: "lock"

    function lock(): string {
      if (!root.passwordPamConfigured) return "missing-pam"
      if (!root.locked && !root.beginLock()) return "failed"
      return "ok"
    }

    function isLocked(): string { return root.locked ? "true" : "false" }

    function status(): string {
      return JSON.stringify({
        locked: root.locked,
        requested: root.lockRequested,
        pending: root.pendingSessionLock,
        sessionLocked: sessionLock.locked,
        secure: sessionLock.secure,
        realScreens: root.realScreenCount(),
        passwordPam: root.passwordPamConfigured,
        fingerprint: root.fingerprintConfigured,
        faceConfigured: root.faceConfigured,
        faceAuthenticating: root.faceAuthenticating,
        authenticating: root.authenticating,
        design: root.activeDesignId,
        selectedDesign: root.selectedDesignId,
        designs: root.designs.length,
        lastEvent: root.lastEvent,
        lastEventAt: root.lastEventAt
      })
    }

    function preview(): string { root.showPreview(""); return "ok" }
    function previewDesign(id: string): string {
      if (!root.designById(id)) return "unknown-design"
      root.showPreview(id)
      return "ok"
    }
    function previewDesignOn(id: string, screen: string): string {
      if (!root.designById(id)) return "unknown-design"
      root.showPreview(id, screen)
      return "ok"
    }
    function hidePreview(): string { root.previewVisible = false; return "ok" }
    function previewStep(delta: string): string {
      if (!root.previewVisible) root.showPreview("")
      root.previewStep(parseInt(delta) || 1)
      return root.previewDesign ? root.previewDesign.id : ""
    }

    function design(): string { return root.activeDesignId }
    function designs(): string {
      return JSON.stringify(root.designs.map(function(d) {
        return { id: d.id, name: d.name, file: d.file, ready: root.designUsable(d), source: d.source, assets: root.designAssetsDir(d) }
      }))
    }
    function setDesign(id: string): string { return root.setDesign(id) }
    function rescanDesigns(): string { root.rescanDesigns(); return "ok" }
    function download(id: string): string { return root.downloadAssets(id) }
    function removeAssets(id: string): string { return root.removeAssets(id) }
    function font(): string { return root.displayFont }
    function setFont(family: string): string { root.setDisplayFont(family); return "ok" }
    function setClockFormat(value: string): string {
      root.setTwelveHour(String(value) === "12" || String(value) === "true")
      return "ok"
    }

    // Opens (or closes) the picker. `explore` is the name earlier menu rows
    // used for a lock screen picker, so those rows keep working.
    function explore(): string { root.togglePicker(); return "ok" }
    function picker(): string { root.togglePicker(); return "ok" }
  }

  // The picker is this plugin's overlay entry; the host toggles it by plugin
  // id. Going through the CLI keeps this independent of which functions the
  // host hands a service.
  function togglePicker() {
    if (!pickerToggleProc.running) pickerToggleProc.running = true
  }

  Process {
    id: pickerToggleProc
    command: ["eshos-shell", "shell", "toggle", root.pluginId, "{}"]
  }

  // ---------------------------------------------------------------------
  // What the picker sees. Bound properties, so its bindings update; no PAM
  // state and never the typed password.
  // ---------------------------------------------------------------------
  QtObject {
    id: facade
    readonly property var designs: root.designs
    readonly property int designsRevision: root.designsRevision
    readonly property string selectedDesignId: root.selectedDesignId
    readonly property string activeDesignId: root.activeDesignId
    readonly property var catalog: root.catalog
    readonly property var installedAssets: root.installedAssets
    readonly property var downloads: root.downloads
    readonly property string designsDir: root.designsDir
    readonly property string previewsDir: root.previewsDir
    readonly property string fallbackDesignPath: root.fallbackDesignPath
    readonly property string backgroundPath: root.backgroundPath
    readonly property int backgroundVersion: root.backgroundVersion
    readonly property bool fingerprintConfigured: root.fingerprintConfigured
    readonly property bool twelveHour: root.twelveHour
    readonly property string fontSetting: root.fontSetting
    readonly property string displayFont: root.displayFont
    readonly property string themeName: root.themeName
    readonly property bool previewVisible: root.previewVisible
    readonly property bool locked: root.locked
    function designUsable(d) { return root.designUsable(d) }
    function setDesign(id) { return root.setDesign(id) }
    function setTwelveHour(on) { root.setTwelveHour(on) }
    function setDisplayFont(family) { root.setDisplayFont(family) }
    function rescanDesigns() { root.rescanDesigns(); root.refreshBackground(); root.refreshFingerprintStatus() }
    function downloadAssets(id) { return root.downloadAssets(id) }
    function cancelDownload(id) { root.cancelDownload(id) }
    function removeAssets(id) { return root.removeAssets(id) }
    function showPreview(id) { root.showPreview(id) }
    function hidePreview() { root.hidePreview() }
    function lockNow() { return root.beginLock() }
  }

  // Video designs pay ~700 ms the first time QtMultimedia loads; take that
  // hit at an idle moment after startup instead of at the first lock.
  Timer {
    interval: 6000
    running: true
    onTriggered: { warmup.active = true; root.prefetchActiveMedia(); root.prewarmDesign() }
  }

  // Reads the active design's media once so the first lock after a boot
  // finds it in the page cache rather than on disk. Low priority, no output.
  // caelestia: kept, so what it loaded stays loaded.
  property var warmDesign: null
  property var designComponents: ({})  // compiled designs, by their text
  // Compiled here, not by the lock surface: a Component stops working once
  // whatever made it is gone.
  function compileDesign(code, url) { return Qt.createQmlObject(code, root, url) }
  function prewarmDesign() {
    if (root.activeDesignPath) root.warmDesign = Qt.createComponent(encodeURI("file://" + root.activeDesignPath), Component.Asynchronous)
  }
  function prefetchActiveMedia() {
    var d = activeDesign
    var dir = designAssetsDir(d)
    if (!d || dir.length === 0 || prefetchProc.running) return
    prefetchProc.command = ["nice", "-n", "19", "bash", "-c", "cat -- \"$0\"/*.mp4 \"$0\"/*.webm \"$0\"/*.png \"$0\"/*.jpg > /dev/null 2>&1; true", designsDir + "/" + dir]
    prefetchProc.running = true
  }
  Process { id: prefetchProc }
  Timer { id: prefetchTimer; interval: 1500; onTriggered: root.prefetchActiveMedia() }
  Loader {
    id: warmup
    active: false
    source: Qt.resolvedUrl("Warmup.qml")
  }

  Component.onCompleted: {
    Bridge.publish(facade)
    refreshBackground()
    refreshFingerprintStatus()
    checkStrandedLock()
    syncProc.running = true
  }
  Component.onDestruction: Bridge.retract(facade)
}
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-alarm /usr/bin/eshos-alarm
ln -sfn ../share/eshos/bin/eshos-calendar-link /usr/bin/eshos-calendar-link

# The alarm sound and the rebuilt Pilot, from the commit that added them.
pin=d3cba19773ee6a0c682e1ee01b6cec2ffe2708da
fetch() { # <path> <sha256> <file>
  curl --disable -fsSL --retry 3 --max-time 120 -o "$3" \
    "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/$1"
  echo "$2  $3" | sha256sum --check --quiet
}
pacman -Q mpv >/dev/null 2>&1 || pacman -Syu --needed --noconfirm mpv
fetch desktop/default/lasso-alarm.mp3 00c49883a44838e860e80d2ce3d79bd2feee9cf21a19aa7e21136f9b9cfbd6d7 lasso.mp3
install -Dm644 lasso.mp3 /usr/share/eshos/default/lasso-alarm.mp3
sum=a5046ad5806ceae9674ced60ac6619e11b1a6459ec9f77f650458af7c8d6e176
fetch pilot/bin/eshos-pilot.zst "$sum" pilot.zst
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot

systemctl daemon-reload
systemctl enable eshos-alarm-wake.socket
systemctl restart eshos-alarm-wake.socket ||
  echo "Alarm wake-up starts after the next restart."
systemctl --global enable eshos-alarm.service
# Start them for whoever is signed in. Otherwise the next sign-in does.
for user in $(loginctl list-users --no-legend | awk '$1 >= 1000 { print $2 }'); do
  { systemctl --user -M "$user@" daemon-reload &&
    systemctl --user -M "$user@" restart eshos-alarm.service &&
    systemctl --user -M "$user@" try-restart eshos-pilot.service; } ||
    echo "Alarms start the next time $user signs in."
done
