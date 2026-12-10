#!/usr/bin/bash
# eshOS 4.7
# - Install OpenCode Desktop and open it with SUPER + C.
# - Move Zed to SUPER + T and remove the Telegram and Discord shortcuts from the defaults.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/skel/.config/hypr/bindings.lua
put 644 /etc/skel/.config/hypr/bindings.lua <<'ESHOS_FILE'
local function bind(keys, description, command, options)
  hl.unbind(keys)
  o.bind(keys, description, command, options)
end

bind("SUPER + Q", "Close window", hl.dsp.window.close())
hl.unbind("SUPER + T")
bind("ALT + SPACE", "Vicinae", "vicinae toggle")

hl.unbind("SUPER + V")
bind("SUPER + V", "Clipboard manager", "eshos-shell shell toggle eshos.clipboard")
bind("SUPER + F", "Toggle window floating/tiling", hl.dsp.window.float({ action = "toggle" }))
bind("SUPER + SHIFT + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
bind("SUPER + CTRL + L", "Toggle workspace layout", "eshos-hyprland-workspace-layout-toggle")

bind("SUPER + CTRL + G", "Toggle window grouping", hl.dsp.group.toggle())

bind("SUPER + CTRL + E", "Emoji picker", "eshos-menu-emoji")

local function delete_to_boundary(boundary, delete_key)
  return function()
    hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL + SHIFT", key = boundary }))
    hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = delete_key }))
  end
end

bind("ALT + BACKSPACE", "Delete text to start", delete_to_boundary("HOME", "BACKSPACE"))
bind("ALT + DELETE", "Delete text to end", delete_to_boundary("END", "DELETE"))

bind("SUPER + CTRL + S", "Toggle screensaver", "eshos-toggle-screensaver")

bind("SUPER + PRINT", "Screenshot", "eshos-capture-screenshot")
bind("PRINT", "Screenshot fullscreen", "eshos capture screenshot fullscreen copy")
bind("SHIFT + PRINT", "Screenshot selector", "eshos screenshot")
bind("CTRL + PRINT", "Color picking", "pkill hyprpicker || hyprpicker -a")
bind("ALT + PRINT", "Extract text", "eshos-capture-text")

bind("SUPER + ALT + W", "Open Weather", "eshos-notification-weather")
bind("SUPER + CTRL + T", "Tailscale devices", "eshos-shell guilhermerisu.island show tailscale")
bind("SUPER + XF86AudioMute", "Switch audio output", "eshos-audio-output-switch", { locked = true })

bind("SUPER + L", "Lock screen", "eshos-system-lock")
bind("SUPER + SHIFT + L", "Screensaver", "eshos-launch-screensaver")
bind("SUPER + RETURN", "Terminal", [[uwsm app -- $TERMINAL --working-directory="$(eshos-cmd-terminal-cwd)"]])

bind("code:248", "AI", "eshos-app-or-choose claude uwsm app -- $TERMINAL -e claude --dangerously-skip-permissions")

bind("SUPER + E", "Yazi", "uwsm app -- $TERMINAL -e yazi")
bind("SUPER + SHIFT + E", "File manager", "uwsm app -- nautilus --new-window")
bind("SUPER + W", "Browser", "zen-browser")
bind("SUPER + SHIFT + W", "Private Browser", "zen-browser --private-window")
bind("SUPER + SHIFT + R", "Activity", "uwsm app -- $TERMINAL -e btop")
hl.unbind("SUPER + M")
hl.unbind("SUPER + CTRL + V")
bind(
  "SUPER + O",
  "Obsidian",
  [[eshos-app-or-choose obsidian eshos-launch-or-focus obsidian "uwsm app -- obsidian -disable-gpu --enable-wayland-ime"]]
)
bind("SUPER + C", "OpenCode", "uwsm-app -- gtk-launch ai.opencode.desktop")
bind("SUPER + T", "Zed", "eshos-app-or-choose zeditor zeditor")
bind("SUPER + N", "Neovim", "uwsm app -- $TERMINAL -e nvim")
bind("SUPER + SHIFT + S", "Music", "sonora")
bind("SUPER + S", "Spotify", "eshos-app-or-choose spotify spotify")
bind("SUPER + SHIFT + M", "kew", "uwsm app -- $TERMINAL -e kew")
bind("SUPER + ALT + S", "Share", "eshos-app-or-choose localsend localsend")
bind("SUPER + I", "Settings", "eshos-menu toggle setup")
bind("SUPER + X", "Dictation", "eshos-app-or-choose voxtype voxtype record toggle")

local repeat_locked = { locked = true, repeating = true }
bind("ALT + XF86AudioRaiseVolume", nil, "eshos-audio-output-volume raise", repeat_locked)
bind("ALT + XF86AudioLowerVolume", nil, "eshos-audio-output-volume lower", repeat_locked)
-- This HP keyboard reports Alt + volume keys as Alt + F6/F7.
bind("ALT + F6", nil, "eshos-audio-output-volume lower", repeat_locked)
bind("ALT + F7", nil, "eshos-audio-output-volume raise", repeat_locked)
-- This HP keyboard reports Alt + brightness keys as Alt + F3/F4.
bind("ALT + F3", nil, "eshos-brightness-display 1%-", repeat_locked)
bind("ALT + F4", nil, "eshos-brightness-display +1%", repeat_locked)
bind("SUPER + PAGE_UP", nil, "eshos-brightness-display +5%", repeat_locked)
bind("SUPER + PAGE_DOWN", nil, "eshos-brightness-display 5%-", repeat_locked)
bind("SUPER + ALT + PAGE_UP", nil, "eshos-brightness-display +1%", repeat_locked)
bind("SUPER + ALT + PAGE_DOWN", nil, "eshos-brightness-display 1%-", repeat_locked)

bind(
  "SUPER + ALT + B",
  "Open Battery",
  "eshos-shell shell toggle eshos.power"
)

-- The island's views.
for _, keys in ipairs({ "SUPER + comma", "SUPER + period" }) do
  bind(keys, "Clear notifications", "eshos-shell guilhermerisu.island clearNotifications")
end
bind("SUPER + CTRL + comma", "Toggle focus", "eshos-shell guilhermerisu.island toggleFocus")
bind("SUPER + CTRL + R", "Set reminder", "eshos-shell guilhermerisu.island show reminder")
bind("SUPER + CTRL + A", "Audio", "eshos-shell guilhermerisu.island show audio")
bind("SUPER + Z", "Storage", "eshos-shell guilhermerisu.island show storage")
bind("XF86Display", "Show or hide the island", "eshos-shell guilhermerisu.island toggleAutoHide")
bind("SUPER + SLASH", "Keybindings", "eshos-shell guilhermerisu.island show keybinds")
bind("SUPER + U", "Update eshOS", "eshos-launch-floating-terminal-with-presentation eshos-update")

bind("SUPER + ALT + SPACE", "Confetti", "eshos-confetti")
bind("CTRL + ALT + TAB", "Herdr next tab", "eshos-herdr-tab next")
bind("CTRL + ALT + SHIFT + TAB", "Herdr previous tab", "eshos-herdr-tab prev")

-- eshOS ships a Quake console on this same key; drop it so the scratchpad toggles cleanly.
hl.unbind("SUPER + code:49")
hl.unbind("SUPER + SHIFT + code:49")
bind("SUPER + grave", "Toggle scratchpad", hl.dsp.workspace.toggle_special("special"))
bind("SUPER + SHIFT + grave", "Move window to scratchpad",
  hl.dsp.window.move({ workspace = "special:special", follow = false }))

-- Closing the lid should not lock, suspend, or change displays.
hl.unbind("switch:on:Lid Switch")
ESHOS_FILE

pacman -Syu --needed --noconfirm extra/opencode-desktop

# The owner approved migrating only the old default bindings in existing homes.
while IFS=: read -r user _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home ]] || continue
  runuser -u "$user" -- env HOME="$home" bash -euo pipefail -s <<'AS_USER' ||
file=$HOME/.config/hypr/bindings.lua
[[ -f $file && ! -L $file ]] || exit 0
old_c='bind("SUPER + C", "Code editor", "eshos-app-or-choose zeditor zeditor")'
old_t='bind("SUPER + T", "Telegram", "eshos-app-or-choose Telegram uwsm app -- Telegram")'
old_d='bind("SUPER + D", "Discord", "eshos-app-or-choose discord uwsm app -- discord")'
grep -Fxq -e "$old_c" -e "$old_t" -e "$old_d" -- "$file" || exit 0
sed -i \
  -e '/^bind("SUPER + C", "Code editor", "eshos-app-or-choose zeditor zeditor")$/c\bind("SUPER + C", "OpenCode", "uwsm-app -- gtk-launch ai.opencode.desktop")' \
  -e '/^bind("SUPER + T", "Telegram", "eshos-app-or-choose Telegram uwsm app -- Telegram")$/c\bind("SUPER + T", "Zed", "eshos-app-or-choose zeditor zeditor")' \
  -e '/^bind("SUPER + D", "Discord", "eshos-app-or-choose discord uwsm app -- discord")$/d' \
  -- "$file"
AS_USER
    echo "Could not update the Hyprland shortcuts for $user; skipped."
done < <(getent passwd)
