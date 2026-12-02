#!/usr/bin/env python3
"""Edit literal shortcuts in the user's Hyprland Lua file without running it."""

import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

TOKENS = re.compile(
    r"--\[(?P<comment_eq>=*)\[[\s\S]*?\](?P=comment_eq)\]"
    r"|--[^\r\n]*"
    r"|\[(?P<string_eq>=*)\[[\s\S]*?\](?P=string_eq)\]"
    r"""|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'"""
    r"|[A-Za-z_][A-Za-z_0-9]*|[^\s]"
)
LITERAL = re.compile(r"""["'][^"'\\\r\n]+["']""")
MODS = ("SUPER", "SHIFT", "CTRL", "ALT")
ALIASES = {"CONTROL": "CTRL", "META": "SUPER", "WIN": "SUPER",
           "LOGO": "SUPER", "MOD4": "SUPER", "PAGE_UP": "PRIOR",
           "PAGE_DOWN": "NEXT", "GRAVE": "~"}


def normalized(keys):
    words = [ALIASES.get(word, word) for word in re.findall(r"[^+\s]+", keys.upper())]
    if not words:
        return ""
    return " + ".join([mod for mod in MODS if mod in words[:-1]] + words[-1:])


def bindings(source):
    tokens = [t for t in TOKENS.finditer(source) if not t[0].startswith("--")]
    words = [t[0] for t in tokens]
    for index, token in enumerate(tokens):
        if token[0] == "for" and words[index + 4:index + 8] == ["in", "ipairs", "(", "{"]:
            end = index + 8
            literals = []
            while end + 1 < len(words) and LITERAL.fullmatch(words[end]):
                literals.append(tokens[end])
                end += 1
                if words[end] != ",":
                    break
                end += 1
            if words[end:end + 6] == ["}", ")", "do", "bind", "(", words[index + 3]]:
                start = token.start()
                if not source[source.rfind("\n", 0, start) + 1:start].strip():
                    for literal in literals:
                        yield normalized(literal[0][1:-1]), start, literal
            continue
        if token[0] != "bind" or index + 3 >= len(tokens):
            continue
        start = token.start()
        if index >= 2 and tokens[index - 1][0] == ".":
            if tokens[index - 2][0] not in {"o", "hl"}:
                continue
            start = tokens[index - 2].start()
        if source[source.rfind("\n", 0, start) + 1:start].strip():
            continue
        paren, literal, comma = tokens[index + 1:index + 4]
        if paren[0] != "(" or comma[0] != "," or not LITERAL.fullmatch(literal[0]):
            continue
        yield normalized(literal[0][1:-1]), start, literal


def set_binding(path, source, entries, old, new):
    if not re.fullmatch(r"(?:[A-Z]+ \+ )*[A-Z0-9_]+", new):
        raise ValueError("Press a new key combination to change this shortcut.")
    matches = [(start, literal) for keys, start, literal in entries if keys == old]
    if len(matches) != 1:
        raise ValueError("This shortcut has no unique literal binding in bindings.lua.")
    if any(keys == normalized(new) for keys, _, _ in entries):
        raise ValueError("That shortcut is already in bindings.lua.")
    start, literal = matches[0]
    # Keep the inherited shortcut suppressed when moving an override.
    original = literal[0]
    indent = source[source.rfind("\n", 0, start) + 1:start]
    newline = "\r\n" if "\r\n" in source else "\n"
    updated = (source[:start] + f"hl.unbind({original})" + newline + indent + source[start:literal.start()]
               + json.dumps(new) + source[literal.end():])
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".bindings-", suffix=".lua", delete=False) as tmp:
        staging = Path(tmp.name)
        tmp.write(updated.encode())
        os.fchmod(tmp.fileno(), stat.S_IMODE(path.stat().st_mode))
    try:
        checked = subprocess.run(["luac", "-p", staging], capture_output=True)
        if checked.returncode:
            raise ValueError("The Lua syntax check failed. bindings.lua was not changed.")
        if path.read_bytes() != source.encode():
            raise ValueError("bindings.lua changed while recording. Try again.")
        staging.replace(path)
    finally:
        staging.unlink(missing_ok=True)


def main():
    command, filename, *args = sys.argv[1:]
    path = Path(filename).resolve(strict=True)
    source = path.read_bytes().decode()
    entries = list(bindings(source))
    if command == "list":
        from collections import Counter
        counts = Counter(keys for keys, _, _ in entries)
        for keys, count in counts.items():
            if count == 1:
                print(keys)
    elif command == "set":
        set_binding(path, source, entries, *args)
        reload = subprocess.run(["hyprctl", "reload", "config-only"], capture_output=True)
        if reload.returncode or reload.stdout.strip() != b"ok":
            raise ValueError("Saved bindings.lua. Hyprland could not reload the config.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
