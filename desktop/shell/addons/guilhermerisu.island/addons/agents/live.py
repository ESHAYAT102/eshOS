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
