#!/usr/bin/bash
# eshOS 8.8
# - Agent Center: choosing a session on another computer now opens its window here, or says where it is.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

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
    } else {
      act.command = ["python3", agents.localPath("agent_center.py"), "focus", s.agent || "claude", s.id, s.title || ""]
      if (s.machine) act.command = act.command.concat([s.machine])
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
  agent_center.py focus <agent> <session> <title> [machine]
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


def pick_remote(windows, agent, title, machine):
    """The window here that shows another computer's session, or None."""
    # Only a terminal or the agent's app can show one: a web page may share its title.
    terminals = [w for w in windows
                 if any(name in w.get("class", "").lower() for name in ("ghostty", "kitty", "alacritty", "foot"))]
    for word in (title, machine):
        for window in terminals:
            if word and word.lower() in window.get("title", "").lower():
                return window
    # OpenCode's app can be connected to another computer.
    apps = [w for w in windows if "opencode" in w.get("class", "").lower()]
    return apps[0] if agent == "opencode" and apps else None


def focus(agent, session, title, machine=""):
    windows = json.loads(subprocess.check_output(["hyprctl", "clients", "-j"], timeout=4))
    if machine:
        window = pick_remote(windows, agent, title, machine)
    else:
        window = pick(windows, agent, None if agent == "opencode" else session_pid(agent, session), title)
    if not window or not window.get("address", "").startswith("0x"):
        raise ValueError("That session is on " + machine if machine else "No window found for that session")
    subprocess.run(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:%s" })' % window["address"]],
                   check=True, stdout=subprocess.DEVNULL, timeout=4)


if __name__ == "__main__":
    try:
        if len(sys.argv) == 6 and sys.argv[1] == "answer":
            answer(sys.argv[2], sys.argv[3], sys.argv[4], json.loads(sys.argv[5]))
        elif len(sys.argv) in (5, 6) and sys.argv[1] == "focus":
            focus(*sys.argv[2:])
        else:
            sys.exit(__doc__)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
ESHOS_FILE
