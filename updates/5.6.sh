#!/usr/bin/bash
# eshOS 5.6
# - The Island contribution graph remembers your GitHub CLI account even if you sign in after onboarding. It keeps any account you already chose.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-onboarding
put 755 /usr/share/eshos/bin/eshos-onboarding <<'ESHOS_FILE'
#!/usr/bin/python3
# eshos:summary=Open first-login setup, or do one of its steps for the notch
# eshos:args=[open [step]|check <step>|checks|password|face|apps <id...>|update|tailscale|signin <app>|gitlab <host>|zapfast|state [json]]
"""The work behind the notch's setup screens (addons/onboarding).

Every command prints JSON, one object per line. Passwords and tokens arrive on
stdin, are passed to the program that needs them through a pipe, and are never
written anywhere or put on a command line.
"""

import fcntl
import json
import os
import pty
import re
import select
import shutil
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

HOME = Path.home()
USER = os.environ.get("USER") or HOME.name
STATE = HOME / ".local/state/eshos/onboarding.json"
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp") / "eshos-onboarding"
GLANCE_PYTHON = "/usr/lib/eshos-glance/bin/python3"
FACE_ENROLL = "/usr/lib/eshos/face-enroll"
ENROLLMENT = HOME / ".local/share/glance/enrollment.bin"
CATALOG = Path(os.environ.get("ESHOS_PATH") or "/usr/share/eshos") / "default/apps/catalog.json"
SUDO = "/usr/bin/sudo"
ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[()=>78DEHM][A-Za-z0-9]?|\r")


def emit(**fields):
    print(json.dumps(fields), flush=True)


def run(*command, timeout=15, input_=None, env=None):
    """The command's result, or None when it is missing or hangs."""
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=timeout, input=input_, env=env)
    except (OSError, subprocess.TimeoutExpired):
        return None


def succeeded(*command, timeout=15):
    done = run(*command, timeout=timeout)
    return done is not None and done.returncode == 0


def secret():
    """One line from the notch."""
    return sys.stdin.readline().rstrip("\n")


def is_password(password):
    # unix_chkpwd checks the caller's own password, read from a pipe.
    try:
        return subprocess.run(["/usr/bin/unix_chkpwd", USER, "nonull"], input=password.encode() + b"\0",
                              timeout=20).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def as_root(password, *command, timeout=120):
    done = run(SUDO, "-k", "-S", "-p", "", "--", *command, input_=password + "\n", timeout=timeout)
    return done is not None and done.returncode == 0


# ---------- what is already done ----------

def check_face():
    pam = Path("/etc/pam.d/sudo")
    return {"done": ENROLLMENT.exists() and "pam_glance" in (pam.read_text() if pam.exists() else ""),
            "camera": any(Path("/dev").glob("video*")) or bool(os.environ.get("ESHOS_FACE_SIMULATE"))}


def check_internet():
    done = run("nmcli", "networking", "connectivity", "check", timeout=10)
    return {"done": bool(done and done.stdout.strip() == "full")}


def catalog():
    """The apps setup offers, each marked as installed or not."""
    try:
        groups = json.loads(CATALOG.read_text())["groups"]
    except (OSError, ValueError, KeyError):
        return []
    done = run("pacman", "-Qq", timeout=20)
    installed = set(done.stdout.split()) if done else set()
    for group in groups:
        for app in group["apps"]:
            wanted = app.get("repo", []) + app.get("aur", [])
            app["installed"] = all(package in installed for package in wanted)
    return groups


def check_apps():
    state = read_state()
    return {"done": bool(state.get("apps_done")), "groups": catalog(), "selected": state.get("apps_selected")}


def check_update():
    # A kernel that was replaced takes its modules with it.
    return {"done": bool(read_state().get("updated")),
            "reboot": not Path("/usr/lib/modules", os.uname().release).is_dir()}


def check_tailscale():
    done = run("tailscale", "status", "--json", timeout=8)
    try:
        status = json.loads(done.stdout) if done else {}
    except ValueError:
        status = {}
    peers = sorted((p.get("HostName", "") for p in (status.get("Peer") or {}).values() if p.get("Online")),
                   key=str.lower)
    return {"done": status.get("BackendState") == "Running", "machines": peers[:8]}


def check_claude():
    done = run("claude", "auth", "status", timeout=20)
    try:
        signed_in = bool(done and json.loads(done.stdout).get("loggedIn"))
    except ValueError:
        signed_in = False
    return {"done": signed_in, "installed": bool(shutil.which("claude"))}


def check_codex():
    return {"done": succeeded("codex", "login", "status"), "installed": bool(shutil.which("codex"))}


def check_github():
    return {"done": succeeded("gh", "auth", "status", "--hostname", "github.com")}


def check_gitlab():
    config = HOME / ".config/glab-cli/config.yml"
    signed_in = config.exists() and re.search(r"^\s+token:\s*\S+", config.read_text(), re.M)
    return {"done": bool(signed_in)}


def check_zapfast():
    # Linked once the phone's number is stored for this device.
    for database in (HOME / ".local/state/zapfast/accounts").glob("*/session.db"):
        try:
            with sqlite3.connect(f"file:{database}?mode=ro", uri=True, timeout=1) as connection:
                if connection.execute("select count(*) from device where coalesce(pn, '') != ''").fetchone()[0]:
                    return {"done": True}
        except sqlite3.Error:
            pass
    return {"done": False}


CHECKS = {"face": check_face, "internet": check_internet, "apps": check_apps, "update": check_update, "tailscale": check_tailscale,
          "claude": check_claude, "codex": check_codex, "github": check_github, "gitlab": check_gitlab,
          "zapfast": check_zapfast}


# ---------- progress kept between logins ----------

def read_state():
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {}


def write_state(state):
    STATE.parent.mkdir(parents=True, exist_ok=True)
    temporary = STATE.with_suffix(".tmp")
    temporary.write_text(json.dumps(state))
    temporary.replace(STATE)


# ---------- programs that need a terminal ----------

class Terminal:
    """A program on a pseudo-terminal of its own, read line by line."""

    def __init__(self, command, pass_fds=(), env=None):
        master, slave = pty.openpty()

        def own_terminal():
            os.setsid()
            import fcntl
            import termios
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        self.process = subprocess.Popen(command, stdin=slave, stdout=slave, stderr=slave, pass_fds=pass_fds,
                                        preexec_fn=own_terminal, env={**os.environ, "COLUMNS": "400", **(env or {})})
        os.close(slave)
        self.master = master
        self.pending = ""

    def send(self, text):
        os.write(self.master, text.encode())

    def lines(self, on_input=None):
        """Yields output as it arrives, a prompt without a newline included.
        Lines typed in the notch are passed to on_input."""
        watch_stdin = on_input is not None
        while True:
            watched = [self.master] + ([sys.stdin] if watch_stdin else [])
            ready, _, _ = select.select(watched, [], [], 0.3)
            if sys.stdin in ready:
                typed = sys.stdin.readline()
                if typed:
                    on_input(typed.rstrip("\n"))
                else:
                    watch_stdin = False
            if self.master in ready:
                try:
                    data = os.read(self.master, 4096)
                except OSError:
                    data = b""
                if not data:
                    break
                # Programs ask their terminal where the cursor is and what
                # colour it has, and some wait for the answer.
                if b"\x1b[6n" in data:
                    self.send("\x1b[1;1R")
                if b"\x1b]11;?" in data:
                    self.send("\x1b]11;rgb:0000/0000/0000\x1b\\")
                self.pending += data.decode(errors="replace")
                *whole, self.pending = self.pending.split("\n")
                for line in whole:
                    yield ANSI.sub("", line)
                if self.pending:
                    yield ANSI.sub("", self.pending)
            elif self.process.poll() is not None:
                break
        self.process.wait()


# ---------- the steps ----------

def password_step():
    ok = is_password(secret())
    emit(ok=ok)
    return 0 if ok else 1


def face_step():
    password = secret()
    if not is_password(password):
        emit(event="error", message="That is not your password.")
        return 1
    simulate = bool(os.environ.get("ESHOS_FACE_SIMULATE"))
    RUNTIME.mkdir(mode=0o700, parents=True, exist_ok=True)
    interpreter = [sys.executable] if simulate else [GLANCE_PYTHON, "-I"]
    enroll = subprocess.Popen(interpreter + [os.environ.get("ESHOS_FACE_ENROLL", FACE_ENROLL), "--name", USER,
                                             "--preview", str(RUNTIME / "face.jpg")],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    enroll.stdin.write(password + "\n")
    enroll.stdin.close()
    saved = False
    for line in enroll.stdout:
        print(line, end="", flush=True)
        saved = saved or '"event": "saved"' in line
    if enroll.wait() != 0 or not saved:
        return 1
    if simulate:
        emit(event="done")
        return 0

    run("systemctl", "--user", "daemon-reload")
    run("systemctl", "--user", "enable", "glanced.service")
    run("systemctl", "--user", "restart", "glanced.service", timeout=40)
    for _ in range(60):
        if succeeded("glancectl", "status", timeout=5):
            break
        time.sleep(0.5)
    run("glancectl", "arm", "--passphrase-stdin", input_=password + "\n", timeout=40)
    # sudo tries a face first, and a password it accepts readies the face again
    # after a restart. The lock screen asks Glance by itself.
    edit = ("sed -i -e '/pam_glance\\.so\\|eshos\\/arm-face/d' /etc/pam.d/sudo && "
            "sed -i -e '0,/^auth/s/^auth/auth       sufficient   pam_glance.so allow_setuid\\n&/' "
            "-e '/^auth.*include.*system-auth/a auth       optional     pam_exec.so expose_authtok quiet "
            "/usr/lib/eshos/arm-face' /etc/pam.d/sudo && grep -q pam_glance /etc/pam.d/sudo")
    if not as_root(password, "sh", "-c", edit):
        emit(event="error", message="Your face was saved, but sudo could not be set up.")
        return 1
    emit(event="done")
    return 0


def apps_step(ids):
    password = secret()
    if not is_password(password):
        emit(event="error", message="That is not your password.")
        return 1
    known = {app["id"] for group in catalog() for app in group["apps"]}
    if not ids or not set(ids) <= known:
        emit(event="error", message="Choose apps from the list.")
        return 1
    write_state({**read_state(), "apps_selected": ids, "apps_done": False})
    read_end, write_end = os.pipe()
    os.write(write_end, password.encode() + b"\n")
    os.close(write_end)
    # The ids are checked against the list above, so they are safe in a command.
    command = f'/usr/bin/sudo -S -p "" -v <&{read_end} && exec eshos-apps-install {" ".join(ids)}'
    terminal = Terminal(["bash", "-c", command], pass_fds=(read_end,))
    os.close(read_end)
    failed = set()
    for line in terminal.lines():
        marker = re.fullmatch(r"::app ([a-z0-9-]+) (installing|done|failed)", line.strip())
        # A line still arriving is not a marker yet.
        if marker and line != terminal.pending:
            if marker[2] == "failed":
                failed.add(marker[1])
            emit(event="app", id=marker[1], state=marker[2])
        else:
            emit(event="line", text=line[-300:])
    ok = terminal.process.returncode == 0
    write_state({**read_state(), "apps_done": ok})
    names = {app["id"]: app["name"] for group in catalog() for app in group["apps"]}
    emit(event="done" if ok else "error", failed=sorted(failed),
         message="" if ok else "Could not install " + (", ".join(names.get(i, i) for i in sorted(failed)) or "the apps") + ".")
    return 0 if ok else 1


def update_step():
    password = secret()
    if not is_password(password):
        emit(event="error", message="That is not your password.")
        return 1
    read_end, write_end = os.pipe()
    os.write(write_end, password.encode() + b"\n")
    os.close(write_end)
    # sudo remembers the password for this terminal, which the whole update
    # runs on, so it is asked once.
    command = f'/usr/bin/sudo -S -p "" -v <&{read_end} && exec eshos-update'
    terminal = Terminal(["bash", "-c", command], pass_fds=(read_end,))
    os.close(read_end)
    for line in terminal.lines():
        emit(event="line", text=line[-300:])
    code = terminal.process.returncode
    if code == 0:
        write_state({**read_state(), "updated": True})
    emit(event="done" if code == 0 else "error", code=code, reboot=check_update()["reboot"],
         message="" if code == 0 else "The update did not finish.")
    return 0 if code == 0 else 1


def tailscale_step():
    password = secret()
    if not is_password(password):
        emit(event="error", message="That is not your password.")
        return 1
    RUNTIME.mkdir(mode=0o700, parents=True, exist_ok=True)
    process = subprocess.Popen([SUDO, "-k", "-S", "-p", "", "tailscale", "up", f"--operator={USER}", "--timeout=10m"],
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    process.stdin.write(password + "\n")
    process.stdin.close()
    last = ""
    for line in process.stdout:
        last = line.strip() or last
        link = re.search(r"https://login\.tailscale\.com/\S+", line)
        if link:
            code = RUNTIME / "tailscale.png"
            run("qrencode", "-o", str(code), "-s", "8", "-m", "2", link.group(0))
            emit(event="url", url=link.group(0), qr=str(code) if code.exists() else "")
    if process.wait() != 0:
        emit(event="error", message=last or "Tailscale could not connect.")
        return 1
    emit(event="done")
    return 0


SIGNINS = {
    "claude": ["claude", "auth", "login"],
    "codex": ["codex", "login"],
    "github": ["gh", "auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web"],
}
# GitHub's own questions are switched off: it prints the code and the page, and
# the notch's button opens the page. Nor does it see the display: it would copy
# the code itself, and then wait for ever for the clipboard program to finish.
SIGNIN_ENV = {"github": {"GH_PROMPT_DISABLED": "1", "WAYLAND_DISPLAY": "", "DISPLAY": ""}}
# The sign-in page among whatever else is printed.
SIGNIN_PAGE = {"github": "/login/device"}


def copy(text):
    # wl-copy stays behind to serve the clipboard, holding any pipe it was given.
    try:
        subprocess.run(["wl-copy", "--", text], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
    except (OSError, subprocess.TimeoutExpired):
        pass


def signin_step(app):
    command = SIGNINS[app]
    if not shutil.which(command[0]):
        emit(event="error", message=f"{command[0]} is not installed yet. If it is still installing, try again shortly.")
        return 1
    terminal = Terminal(command, env=SIGNIN_ENV.get(app))
    seen = set()
    for line in terminal.lines(on_input=lambda text: terminal.send(text + "\r")):
        code = re.search(r"one-time code:?\s*([A-Z0-9]{4}-[A-Z0-9]{4})", line)
        if code and "code" not in seen:
            seen.add("code")
            copy(code.group(1))
            emit(event="code", code=code.group(1))
        link = re.search(r"https://[^\s\"'<>]+", line)
        # A link still arriving has no end yet: wait for its whole line.
        if (link and line != terminal.pending and "url" not in seen and "localhost" not in link.group(0)
                and SIGNIN_PAGE.get(app, "") in link.group(0)):
            seen.add("url")
            emit(event="url", url=link.group(0))
        if re.search(r"paste.*code|code.*here", line, re.I) and "paste" not in seen:
            seen.add("paste")
            emit(event="paste")
    if terminal.process.returncode != 0 or not CHECKS[app]()["done"]:
        emit(event="error", message="Signing in did not finish.")
        return 1
    if app == "github":
        run("gh", "auth", "setup-git", "--hostname", "github.com")
        # Use the CLI login, not a token inherited from the session.
        env = {key: value for key, value in os.environ.items() if key not in ("GH_TOKEN", "GITHUB_TOKEN")}
        identity = run("gh", "api", "--hostname", "github.com", "user", "--jq", ".login", env=env)
        login = identity.stdout.strip() if identity and identity.returncode == 0 else ""
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*", login):
            emit(event="error", message="Signed in, but could not read your GitHub username for the Island graph.")
            return 1
        account = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "eshos/contributions-github-account"
        try:
            account.parent.mkdir(parents=True, exist_ok=True)
            with account.open("a+") as preference:
                fcntl.flock(preference, fcntl.LOCK_EX)
                preference.seek(0)
                if not preference.read().strip():
                    preference.seek(0)
                    preference.truncate()
                    preference.write(login + "\n")
        except OSError:
            emit(event="error", message="Signed in, but could not save your GitHub username for the Island graph.")
            return 1
    emit(event="done")
    return 0


def gitlab_step(host):
    token = secret()
    host = re.sub(r"^[a-z]+://", "", host.strip()).rstrip("/")
    if not re.fullmatch(r"[A-Za-z0-9.-]+(:\d+)?(/[A-Za-z0-9._/-]*)?", host) or not token:
        emit(event="error", message="Enter your server's address and a token.")
        return 1
    done = run("glab", "auth", "login", "--hostname", host, "--stdin", input_=token + "\n", timeout=40)
    if done is None or done.returncode != 0 or not succeeded("glab", "auth", "status", "--hostname", host, timeout=30):
        emit(event="error", message="GitLab did not accept that address and token.")
        return 1
    emit(event="done")
    return 0


def main(argv):
    command = argv[0] if argv else "open"
    if command == "open":
        return subprocess.call(["eshos-shell", "eshos.onboarding", "open", argv[1] if len(argv) > 1 else ""])
    if command == "check":
        emit(step=argv[1], **CHECKS[argv[1]]())
    elif command == "checks":
        emit(**{name: check() for name, check in CHECKS.items()})
    elif command == "state":
        if len(argv) > 1:
            write_state({**read_state(), **json.loads(argv[1])})
        emit(**read_state())
    elif command == "password":
        return password_step()
    elif command == "face":
        return face_step()
    elif command == "apps":
        return apps_step(argv[1:])
    elif command == "update":
        return update_step()
    elif command == "tailscale":
        return tailscale_step()
    elif command == "signin":
        return signin_step(argv[1])
    elif command == "gitlab":
        return gitlab_step(argv[1])
    elif command == "zapfast":
        subprocess.Popen(["setsid", "-f", "uwsm-app", "--", "zapfast"], stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL)
        emit(event="opened")
    else:
        print(f"Unknown command: {command}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/github/GithubView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/github/GithubView.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io

// The contribution graph, in the theme's accent. Shows the last result at once
// and reads it again as the view opens. Hover a day for its count; Esc closes.
Item {
  id: view
  required property var host
  property bool active: false

  readonly property var theme: host.theme
  readonly property int gap: 3
  readonly property real cell: Math.max(4, Math.floor((width - 52 * gap) / 53))
  readonly property real gridWidth: 53 * cell + 52 * gap
  readonly property string script: Qt.resolvedUrl("contributions.py").toString().replace(/^(file|qs):(\/\/)?/, "")

  property var result: ({})
  property var hovered: null
  property bool waitingForGithub: false
  readonly property var weeks: result.weeks || []

  implicitHeight: content.implicitHeight

  onActiveChanged: {
    if (!active) return
    hovered = null
    cached.running = true
    fresh.running = true
    Qt.callLater(function() { view.forceActiveFocus() })
  }
  Component.onCompleted: if (active) activeChanged()
  Keys.onEscapePressed: host.view = "rest"

  function take(raw, keepOnError) {
    var data
    try { data = JSON.parse(raw) } catch (e) { return }
    if (data.weeks || (!keepOnError && data.error) || !result.weeks) result = data
  }
  Process {
    id: cached
    command: ["python3", view.script, "--cached"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!view.result.weeks) view.take(text, true) }
  }
  Process {
    id: fresh
    command: ["python3", view.script]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(text)
          view.waitingForGithub = !(data.sources || []).includes("GitHub")
        } catch (e) {}
        view.take(text, true)
      }
    }
  }
  Timer {
    interval: 15000
    repeat: true
    running: view.active && view.waitingForGithub
    onTriggered: if (!fresh.running) fresh.running = true
  }

  function shade(level) {
    if (level === 0) return theme.card
    return Qt.tint(theme.background, theme.withAlpha(theme.accent, [0.3, 0.52, 0.74, 1][level - 1]))
  }
  function monthLabel(index) {
    if (!weeks[index]) return ""
    var month = weeks[index][0].date.slice(5, 7)
    var previous = index > 0 ? weeks[index - 1][0].date.slice(5, 7) : ""
    // A month starting next week would run into this label.
    if (month === previous || (index === 0 && weeks[2] && weeks[2][0].date.slice(5, 7) !== month)) return ""
    return Qt.locale().monthName(Number(month) - 1, Locale.ShortFormat)
  }
  function summary() {
    if (hovered) {
      var date = new Date(hovered.date + "T12:00:00")
      return hovered.count + (hovered.count === 1 ? " contribution on " : " contributions on ") + Qt.locale().toString(date, "ddd, d MMM yyyy")
    }
    if (!result.weeks) return result.error || "Reading your contributions…"
    return Number(result.total).toLocaleString(Qt.locale(), "f", 0) + " contributions"
  }
  function accounts() {
    if (!result.sources) return ""
    var text = result.sources.join(" and ")
    if (result.missing && result.missing.length) text += "  ·  " + result.missing.join(", ") + " unavailable"
    return text
  }

  component Label: Text {
    color: view.theme.secondary
    textFormat: Text.PlainText
    font.family: view.theme.textFontFamily
    font.pixelSize: view.theme.size.footnote
  }

  Column {
    id: content
    anchors.horizontalCenter: parent.horizontalCenter
    width: view.gridWidth
    spacing: 8

    Item {
      width: parent.width
      height: months.implicitHeight
      Label { id: months; text: " " }
      Repeater {
        model: view.weeks.length
        Label {
          required property int index
          x: index * (view.cell + view.gap)
          text: view.monthLabel(index)
        }
      }
    }

    Row {
      spacing: view.gap
      height: 7 * view.cell + 6 * view.gap
      Repeater {
        model: 53
        Column {
          id: week
          required property int index
          readonly property var days: view.weeks[index] || []
          spacing: view.gap
          Repeater {
            model: 7
            Rectangle {
              required property int index
              readonly property var day: week.days[index] || null
              width: view.cell
              height: view.cell
              radius: 3
              color: view.shade(day ? day.level : 0)
              // Days still to come in this week.
              opacity: view.weeks.length && !day ? 0 : 1
              HoverHandler { onHoveredChanged: if (hovered) view.hovered = parent.day; else if (view.hovered === parent.day) view.hovered = null }
            }
          }
        }
      }
    }

    Item {
      width: parent.width
      height: sources.implicitHeight
      Label {
        width: parent.width - sources.width - 12
        elide: Text.ElideRight
        text: view.summary()
      }
      Label {
        id: sources
        anchors.right: parent.right
        text: view.accounts()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/github/contributions.py
put 755 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/github/contributions.py <<'ESHOS_FILE'
#!/usr/bin/env python3
"""The past year's contributions, GitHub's and GitLab's added together, as JSON.

Signed in through the GitHub CLI (gh) and the GitLab CLI (glab). With
--cached, prints the last result without asking anything.
"""
import collections
import datetime as dt
import fcntl
import json
import os
import re
import subprocess
import sys
import urllib.request
from pathlib import Path

CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "eshos/contributions.json"
GITHUB_ACCOUNT = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "eshos/contributions-github-account"


def run(*command, env=None):
    done = subprocess.run(command, capture_output=True, text=True, timeout=60, env=env)
    if done.returncode:
        raise RuntimeError(done.stderr.strip() or command[0] + " failed")
    return done.stdout + done.stderr if command[1:3] == ("auth", "status") else done.stdout


def github():
    query = ("{viewer{login contributionsCollection{contributionCalendar{"
             "weeks{contributionDays{date contributionCount}}}}}}")
    account = GITHUB_ACCOUNT.read_text().strip() if GITHUB_ACCOUNT.exists() else ""
    # Only pin a stored gh login, never an identity from a session token.
    env = os.environ.copy()
    for key in ("GH_TOKEN", "GITHUB_TOKEN"):
        env.pop(key, None)
    if account:
        token = run("gh", "auth", "token", "--hostname", "github.com", "--user", account, env=env).strip()
        if not token:
            raise RuntimeError("No stored GitHub token for " + account)
        env["GH_TOKEN"] = token
    data = json.loads(run("gh", "api", "--hostname", "github.com", "graphql", "-f", "query=" + query, env=env))
    viewer = data["data"]["viewer"]
    weeks = viewer["contributionsCollection"]["contributionCalendar"]["weeks"]
    if not account:
        try:
            GITHUB_ACCOUNT.parent.mkdir(parents=True, exist_ok=True)
            with GITHUB_ACCOUNT.open("a+") as preference:
                fcntl.flock(preference, fcntl.LOCK_EX)
                preference.seek(0)
                if not preference.read().strip():
                    preference.seek(0)
                    preference.truncate()
                    preference.write(viewer["login"] + "\n")
        except OSError as error:
            print(f"Could not save the GitHub account: {error}", file=sys.stderr)
    return {day["date"]: day["contributionCount"] for week in weeks for day in week["contributionDays"]}


def gitlab():
    """Every GitLab server glab is signed in to."""
    accounts = re.findall(r"Logged in to (\S+) as (\S+)", run("glab", "auth", "status"))
    if not accounts:
        raise RuntimeError("not signed in")
    days = collections.Counter()
    for host, user in accounts:
        try:
            # What the profile page draws its own calendar from.
            with urllib.request.urlopen(f"https://{host}/users/{user}/calendar.json", timeout=20) as reply:
                days.update(json.load(reply))
        except (OSError, ValueError):
            # A private profile: count the account's own events instead.
            since = dt.date.today() - dt.timedelta(days=372)
            lines = run("glab", "api", "--hostname", host, "--paginate", "--output", "ndjson",
                        f"events?per_page=100&after={since}")
            days.update(json.loads(line)["created_at"][:10] for line in lines.splitlines() if line.strip())
    return days


def calendar(sources, today):
    """53 weeks ending today, each starting on Sunday."""
    total = collections.Counter()
    for days in sources:
        total.update(days)
    start = today - dt.timedelta(days=(today.weekday() + 1) % 7 + 52 * 7)
    dates = [start + dt.timedelta(days=i) for i in range((today - start).days + 1)]
    # The past year, as the profiles count it.
    first = today - dt.timedelta(days=365)
    busy = sorted(total[d.isoformat()] for d in dates if total[d.isoformat()])
    # Quartiles of the active days, so one huge day does not flatten the rest.
    cuts = [busy[len(busy) * q // 4] for q in (1, 2, 3)] if busy else []
    cells = [{"date": d.isoformat(), "count": total[d.isoformat()],
              "level": 1 + sum(total[d.isoformat()] > c for c in cuts) if total[d.isoformat()] else 0}
             for d in dates]
    return {"weeks": [cells[i:i + 7] for i in range(0, len(cells), 7)],
            "total": sum(total[d.isoformat()] for d in dates if d >= first)}


def main():
    if "--cached" in sys.argv:
        print(CACHE.read_text() if CACHE.exists() else "{}")
        return
    sources, names, missing = [], [], []
    for name, read in (("GitHub", github), ("GitLab", gitlab)):
        try:
            sources.append(read())
            names.append(name)
        except Exception as error:  # one account failing leaves the other
            print(f"{name}: {error}", file=sys.stderr)
            missing.append(name)
    if not sources:
        print(json.dumps({"error": "Sign in with gh auth login or glab auth login"}))
        return
    result = json.dumps({**calendar(sources, dt.date.today()), "sources": names, "missing": missing})
    # A partial result is shown but not kept over a complete one.
    if not missing or not CACHE.exists():
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        part = CACHE.with_suffix(".part")
        part.write_text(result)
        part.replace(CACHE)
    print(result)


if __name__ == "__main__":
    main()
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-onboarding /usr/bin/eshos-onboarding
