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
