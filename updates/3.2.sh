#!/usr/bin/bash
# eshOS 3.2
# - Videos open in a floating window that fits the screen.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/hypr/apps/system.lua
put 644 /usr/share/eshos/default/hypr/apps/system.lua <<'ESHOS_FILE'
-- Floating windows.
o.window({ tag = "floating-window" }, { float = true })
o.window({ tag = "floating-window" }, { center = true })
o.window({ tag = "floating-window" }, { size = { 875, 600 } })

o.window(
  "(org.eshos.btop|org.eshos.terminal|org.eshos.bash|org.codeberg.dnkl.foot|org.gnome.NautilusPreviewer|org.gnome.Papers|eshOS|About|TUI.float)",
  {
    tag = "+floating-window",
  }
)

-- The image viewer floats over what it was opened from.
o.window("^imv$", { tag = "+floating-window" })

-- MPV fits the video to the screen. Center the resulting floating window.
o.window("^mpv$", { float = true, center = true })

-- The portal only ever shows dialogs — file pickers, screen shares, permission
-- prompts — so every one of its windows belongs in the floating treatment,
-- whatever the app that asked for it titled it.
o.window("xdg-desktop-portal-gtk", { tag = "+floating-window" })
o.window({
  class = "(sublime_text|DesktopEditors|org.gnome.Nautilus)",
  title = "^(Open.*Files?|Open [F|f]older.*|Save.*Files?|Save.*As|Save|All Files|.*wants to [open|save].*|[C|c]hoose.*)",
}, { tag = "+floating-window" })

-- The About fastfetch layout needs more columns than the standard float provides.
-- This size only covers the first launch: eshos-launch-about measures the
-- rendered content, remembers the size that hugs it, and applies that as its own
-- rule before every later launch.
o.window("org.eshos.about", { float = true })
o.window("org.eshos.about", { center = true })
o.window("org.eshos.about", { size = { 920, 480 } })

-- Files' Space preview floats over the file manager, at the size it picks
-- to fit the screen.

-- Files is the file chooser other apps get through the portal (see
-- hyprland-portals.conf), and its dialogs float as the GTK ones did.


-- Omaview sizes its window to the picture or video it opens, so it floats and
-- centers without the standard float's fixed size.

-- Popped window rounding.
o.window({ tag = "pop" }, { rounding = 8 })

-- Prevent idle while open.
o.window({ tag = "noidle" }, { idle_inhibit = "always" })
ESHOS_FILE

# source: desktop/root/etc/mpv/scripts/eshos-fit.lua
put 644 /etc/mpv/scripts/eshos-fit.lua <<'ESHOS_FILE'
-- Open the window at 90% of the screen, keeping the video's shape. This is set
-- before the window exists, so it never opens at one size and then changes.
local utils = require("mp.utils")

local result = mp.command_native({
  name = "subprocess", args = { "hyprctl", "monitors", "-j" },
  capture_stdout = true, playback_only = false,
})
local monitors = result.status == 0 and utils.parse_json(result.stdout) or {}

for _, monitor in ipairs(monitors) do
  if monitor.focused then
    -- A size in pixels, which mpv divides by the next whole scale. Its own
    -- percentages come out too small on a fractionally scaled screen.
    local factor = 0.9 * math.ceil(monitor.scale) / monitor.scale
    local width, height = monitor.width, monitor.height
    if monitor.transform % 2 == 1 then width, height = height, width end
    mp.set_property("options/autofit", string.format("%dx%d", math.floor(width * factor), math.floor(height * factor)))
  end
end
ESHOS_FILE
