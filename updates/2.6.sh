#!/usr/bin/bash
# eshOS 2.6
# - SUPER + G shows a year of your GitHub and GitLab contributions in the notch, in your theme's color. It uses your gh and glab sign-ins.
# - Window grouping moves from SUPER + G to SUPER + CTRL + G.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/shell/addons/guilhermerisu.island/addons/github/GithubAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/github/GithubAddon.qml <<'ESHOS_FILE'
import QtQuick
import ".."

// The past year's GitHub and GitLab contributions as one graph: `show github`
// (SUPER + G).
Addon {
  id: githubAddon
  views: [{ name: "github", width: 808, padding: 32, component: githubView }]
  Component {
    id: githubView
    GithubView { host: githubAddon.host; active: githubAddon.host.view === "github" }
  }
}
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
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: view.take(text, true) }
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
import json
import os
import re
import subprocess
import sys
import urllib.request
from pathlib import Path

CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "eshos/contributions.json"


def run(*command):
    done = subprocess.run(command, capture_output=True, text=True, timeout=60)
    if done.returncode:
        raise RuntimeError(done.stderr.strip() or command[0] + " failed")
    return done.stdout + done.stderr if command[1:3] == ("auth", "status") else done.stdout


def github():
    query = ("{viewer{contributionsCollection{contributionCalendar{"
             "weeks{contributionDays{date contributionCount}}}}}}")
    data = json.loads(run("gh", "api", "graphql", "-f", "query=" + query))
    weeks = data["data"]["viewer"]["contributionsCollection"]["contributionCalendar"]["weeks"]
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
        { key: "live", label: "Live Activity", detail: "Claude Code's steps on the island while it works", type: "switch", default: true },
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

# source: desktop/default/hypr/bindings/tiling.lua
put 644 /usr/share/eshos/default/hypr/bindings/tiling.lua <<'ESHOS_FILE'
local keyboard = require("default.hypr.keyboard")

o.bind("SUPER + W", "Close window", hl.dsp.window.close())
o.bind("SUPER + Q", "Close window", hl.dsp.window.close())
o.bind("CTRL + ALT + DELETE", "Close all windows", "eshos-hyprland-window-close-all")

o.bind("SUPER + J", "Toggle window split", hl.dsp.layout("togglesplit"))
o.bind("SUPER + P", "Pseudo window", hl.dsp.window.pseudo())
o.bind("SUPER + T", "Toggle window floating/tiling", hl.dsp.window.float({ action = "toggle" }))
o.bind("SUPER + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
o.bind("SUPER + CTRL + F", "Tiled full screen", "eshos-hyprland-window-tiled-fullscreen-toggle")
o.bind("SUPER + ALT + F", "Full width", hl.dsp.window.fullscreen({ mode = "maximized" }))
o.bind("SUPER + O", "Pop window out (float & pin)", "eshos-hyprland-window-pop")
o.bind("SUPER + ALT + Home", "Save window width", "eshos-hyprland-window-width save")
o.bind("SUPER + Home", "Restore window width", "eshos-hyprland-window-width restore")
o.bind("SUPER + L", "Cycle workspace layout", "eshos-hyprland-workspace-layout-toggle")
o.bind("SUPER + ALT + L", "Cycle workspace layout back", "eshos-hyprland-workspace-layout-toggle back")
o.bind("XF86Display", "Cycle workspace layout", "eshos-hyprland-workspace-layout-toggle")

o.bind("SUPER + LEFT", "Focus on left window", hl.dsp.focus({ direction = "l" }))
o.bind("SUPER + RIGHT", "Focus on right window", hl.dsp.focus({ direction = "r" }))
o.bind("SUPER + UP", "Focus on above window", hl.dsp.focus({ direction = "u" }))
o.bind("SUPER + DOWN", "Focus on below window", hl.dsp.focus({ direction = "d" }))

-- Each monitor has workspaces 1-10 of its own; see default/hypr/monitor-workspaces.lua.
for workspace = 1, 10 do
  local key = "code:" .. tostring(workspace + 9)
  o.bind("SUPER + " .. key, "Switch to workspace " .. workspace, o.workspaces.focus(workspace))
  o.bind("SUPER + SHIFT + " .. key, "Move window to workspace " .. workspace, o.workspaces.move_window(workspace))
  o.bind("SUPER + SHIFT + ALT + " .. key, "Move window silently to workspace " .. workspace, o.workspaces.move_window(workspace, false))
end

o.bind("SUPER + S", "Toggle scratchpad", hl.dsp.workspace.toggle_special("scratchpad"))
o.bind("SUPER + ALT + S", "Move window to scratchpad", hl.dsp.window.move({ workspace = "special:scratchpad", follow = false }))
o.bind("SUPER + code:49", "Toggle Quake console", hl.dsp.workspace.toggle_special("qconsole"))
o.bind("SUPER + SHIFT + code:49", "Move window to Quake console", hl.dsp.window.move({ workspace = "special:qconsole", follow = false }))

o.bind("SUPER + TAB", "Next workspace", hl.dsp.focus({ workspace = "m+1" }))
o.bind("SUPER + SHIFT + TAB", "Previous workspace", hl.dsp.focus({ workspace = "m-1" }))
o.bind("SUPER + CTRL + TAB", "Former workspace", hl.dsp.focus({ workspace = "previous_per_monitor" }))

o.bind("SUPER + SHIFT + ALT + LEFT", "Move workspace to left monitor", o.workspaces.move_to_monitor("l"))
o.bind("SUPER + SHIFT + ALT + RIGHT", "Move workspace to right monitor", o.workspaces.move_to_monitor("r"))
o.bind("SUPER + SHIFT + ALT + UP", "Move workspace to up monitor", o.workspaces.move_to_monitor("u"))
o.bind("SUPER + SHIFT + ALT + DOWN", "Move workspace to down monitor", o.workspaces.move_to_monitor("d"))

o.bind("SUPER + SHIFT + CTRL + LEFT", "Move window to left monitor", o.workspaces.move_window_to_monitor("l"))
o.bind("SUPER + SHIFT + CTRL + RIGHT", "Move window to right monitor", o.workspaces.move_window_to_monitor("r"))
o.bind("SUPER + SHIFT + CTRL + UP", "Move window to up monitor", o.workspaces.move_window_to_monitor("u"))
o.bind("SUPER + SHIFT + CTRL + DOWN", "Move window to down monitor", o.workspaces.move_window_to_monitor("d"))

o.bind("SUPER + SHIFT + LEFT", "Swap window to the left", hl.dsp.window.swap({ direction = "l" }))
o.bind("SUPER + SHIFT + RIGHT", "Swap window to the right", hl.dsp.window.swap({ direction = "r" }))
o.bind("SUPER + SHIFT + UP", "Swap window up", hl.dsp.window.swap({ direction = "u" }))
o.bind("SUPER + SHIFT + DOWN", "Swap window down", hl.dsp.window.swap({ direction = "d" }))

-- Going backwards lowers the window it leaves instead of raising the one it lands on: bring_to_top
-- moves the active window to the end of the same list cycle_next walks, so a raise here ping-pongs.
o.bind("ALT + SHIFT + TAB", "Reveal active window on top", hl.dsp.window.alter_zorder({ mode = "bottom" }))
o.bind("ALT + TAB", "Focus on next window", hl.dsp.window.cycle_next())
o.bind("ALT + SHIFT + TAB", "Focus on previous window", hl.dsp.window.cycle_next({ next = false }))
o.bind("ALT + TAB", "Reveal active window on top", hl.dsp.window.bring_to_top())

o.bind("CTRL + ALT + TAB", "Focus on next monitor", hl.dsp.focus({ monitor = "+1" }))
o.bind("CTRL + ALT + SHIFT + TAB", "Focus on previous monitor", hl.dsp.focus({ monitor = "-1" }))

o.bind("SUPER + code:20", "Expand window left", hl.dsp.window.resize({ x = -100, y = 0, relative = true }))
o.bind("SUPER + code:21", "Shrink window left", hl.dsp.window.resize({ x = 100, y = 0, relative = true }))
o.bind("SUPER + SHIFT + code:20", "Shrink window up", hl.dsp.window.resize({ x = 0, y = -100, relative = true }))
o.bind("SUPER + SHIFT + code:21", "Expand window down", hl.dsp.window.resize({ x = 0, y = 100, relative = true }))

o.bind("SUPER + ALT + code:20", "Expand window left a little", hl.dsp.window.resize({ x = -25, y = 0, relative = true }))
o.bind("SUPER + ALT + code:21", "Shrink window left a little", hl.dsp.window.resize({ x = 25, y = 0, relative = true }))
o.bind("SUPER + SHIFT + ALT + code:20", "Shrink window up a little", hl.dsp.window.resize({ x = 0, y = -25, relative = true }))
o.bind("SUPER + SHIFT + ALT + code:21", "Expand window down a little", hl.dsp.window.resize({ x = 0, y = 25, relative = true }))

o.bind("SUPER + CTRL + code:20", "Expand window left a lot", hl.dsp.window.resize({ x = -300, y = 0, relative = true }))
o.bind("SUPER + CTRL + code:21", "Shrink window left a lot", hl.dsp.window.resize({ x = 300, y = 0, relative = true }))
o.bind("SUPER + CTRL + SHIFT + code:20", "Shrink window up a lot", hl.dsp.window.resize({ x = 0, y = -300, relative = true }))
o.bind("SUPER + CTRL + SHIFT + code:21", "Expand window down a lot", hl.dsp.window.resize({ x = 0, y = 300, relative = true }))

o.bind("SUPER + mouse_down", "Scroll active workspace forward", hl.dsp.focus({ workspace = "m+1" }))
o.bind("SUPER + mouse_up", "Scroll active workspace backward", hl.dsp.focus({ workspace = "m-1" }))

o.bind("SUPER + mouse:272", "Move window", hl.dsp.window.drag(), { mouse = true })
o.bind("SUPER + mouse:273", "Resize window", hl.dsp.window.resize(), { mouse = true })

o.bind("SUPER + CTRL + G", "Toggle window grouping", hl.dsp.group.toggle())
o.bind("SUPER + ALT + G", "Move active window out of group", hl.dsp.window.move({ out_of_group = true }))

o.bind("SUPER + ALT + LEFT", "Move window to group on left", hl.dsp.window.move({ into_group = "l" }))
o.bind("SUPER + ALT + RIGHT", "Move window to group on right", hl.dsp.window.move({ into_group = "r" }))
o.bind("SUPER + ALT + UP", "Move window to group on top", hl.dsp.window.move({ into_group = "u" }))
o.bind("SUPER + ALT + DOWN", "Move window to group on bottom", hl.dsp.window.move({ into_group = "d" }))

o.bind("SUPER + ALT + TAB", "Next window in group", hl.dsp.group.next())
o.bind("SUPER + ALT + SHIFT + TAB", "Previous window in group", hl.dsp.group.prev())

o.bind("SUPER + CTRL + LEFT", "Move grouped window focus left", hl.dsp.group.prev())
o.bind("SUPER + CTRL + RIGHT", "Move grouped window focus right", hl.dsp.group.next())

o.bind("SUPER + ALT + mouse_down", "Next window in group", hl.dsp.group.next())
o.bind("SUPER + ALT + mouse_up", "Previous window in group", hl.dsp.group.prev())

for index = 1, 5 do
  o.bind("SUPER + ALT + code:" .. tostring(index + 9), "Switch to group window " .. index, hl.dsp.group.active({ index = index }))
end

local slash = keyboard.key("SLASH")
o.bind("SUPER + " .. slash, "Monitor scaling up", "eshos-hyprland-monitor-scaling up")
o.bind("SUPER + ALT + " .. slash, "Monitor scaling down", "eshos-hyprland-monitor-scaling down")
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
o.bind("XF86PowerOff", "Power menu", { menu = "system" }, { locked = true })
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
o.bind("SUPER + SHIFT + T", "Activity", { tui = "btop" })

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
