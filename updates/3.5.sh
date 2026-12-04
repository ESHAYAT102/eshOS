#!/usr/bin/bash
# eshOS 3.5
# - Remove the Super+Shift+D Docker shortcut.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/hypr/bindings/applications.lua
put 644 /usr/share/eshos/default/hypr/bindings/applications.lua <<'ESHOS_FILE'
local keyboard = require("default.hypr.keyboard")

-- Essential application bindings.
o.bind("SUPER + RETURN", "Terminal", o.launch_terminal())
o.bind("SUPER + SHIFT + RETURN", "Browser", { eshos = "browser" })
o.bind("SUPER + SHIFT + F", "File manager", { eshos = "files" })
o.bind("SUPER + ALT + SHIFT + F", "File manager (cwd)", { eshos = "files-cwd" })
o.bind("SUPER + SHIFT + B", "Browser", { eshos = "browser" })
o.bind("SUPER + SHIFT + ALT + B", "Browser (private)", { eshos = "browser --private" })
o.bind("SUPER + SHIFT + N", "Editor", { eshos = "editor" })
o.bind("SUPER + ALT + RETURN", "Tmux", { eshos = "terminal-tmux" })
o.bind("SUPER + CTRL + RETURN", "Herdr", { eshos = "terminal-herdr" })

o.bind("SUPER + SHIFT + O", "Obsidian", [[eshos-app-or-choose obsidian eshos-launch-or-focus obsidian "uwsm app -- obsidian"]])
ESHOS_FILE
