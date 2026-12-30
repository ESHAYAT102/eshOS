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
