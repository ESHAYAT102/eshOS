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
