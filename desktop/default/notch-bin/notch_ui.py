"""Asks the island's activity view a question (see the Terminal addon).

The wrappers beside this file (fzf, gum, ...) describe what they would have
drawn in the terminal; the island draws it and writes the answer back.
"""
import json
import os
import subprocess
import time

FOLDER = os.environ.get("NOTCH_DIR", "")


def ipc(*args):
    try:
        done = subprocess.run(["eshos-shell", "eshos.terminal", *args],
                              capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return done.stdout.strip() if done.returncode == 0 else ""


def ask(request):
    """The reply ({"status", "values"}), or None if the island cannot be asked."""
    if not FOLDER or not os.path.isdir(FOLDER):
        return None
    question = os.path.join(FOLDER, "request.json")
    answer = os.path.join(FOLDER, "reply.json")
    if os.path.exists(answer):
        os.remove(answer)
    with open(question, "w") as handle:
        json.dump(request, handle)
    if ipc("ask", FOLDER) != "ok":
        return None
    checked = time.monotonic()
    while not os.path.exists(answer):
        time.sleep(0.05)
        # A shell that went away must not leave the command waiting for ever.
        if time.monotonic() - checked > 3:
            checked = time.monotonic()
            if ipc("status") != "running":
                return {"status": "cancel", "values": []}
    with open(answer) as handle:
        reply = json.load(handle)
    os.remove(answer)
    return reply


def flags(arguments, valued):
    """Splits gum-style arguments into ({flag: value}, [positional])."""
    options, positional = {}, []
    index = 0
    while index < len(arguments):
        argument = arguments[index]
        if argument == "--":
            positional.extend(arguments[index + 1:])
            break
        if argument.startswith("--"):
            name, equals, value = argument[2:].partition("=")
            if equals:
                options[name] = value
            elif name in valued and index + 1 < len(arguments):
                index += 1
                options[name] = arguments[index]
            else:
                options[name] = True
        else:
            positional.append(argument)
        index += 1
    return options, positional
