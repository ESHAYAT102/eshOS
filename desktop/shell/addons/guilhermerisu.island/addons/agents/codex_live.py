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
