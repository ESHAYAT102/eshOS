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
