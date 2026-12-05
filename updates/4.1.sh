#!/usr/bin/bash
# eshOS 4.1
# - Drag with three fingers on the trackpad. Swiping between workspaces now takes four.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/skel/.config/hypr/input.lua
put 644 /etc/skel/.config/hypr/input.lua <<'ESHOS_FILE'
hl.config({
  input = {
    kb_layout = "us",
    kb_options = "compose:caps,shift:both_capslock_cancel",
    repeat_rate = 40,
    repeat_delay = 600,
    numlock_by_default = false,
    touchpad = {
      natural_scroll = true,
      clickfinger_behavior = true,
      scroll_factor = 0.2,
      disable_while_typing = false,
      drag_3fg = 1,
    },
  },
})
ESHOS_FILE

# source: desktop/skel/.config/hypr/looknfeel.lua
put 644 /etc/skel/.config/hypr/looknfeel.lua <<'ESHOS_FILE'
hl.env("XCURSOR_THEME", "MacTahoe-cursors")
-- Let Hyprland blur GTK windows even when GTK supports client background effects.
hl.env("GDK_WAYLAND_DISABLE", "ext_background_effect_manager_v1")

hl.config({
  cursor = {
    no_hardware_cursors = false,
  },

  general = {
    gaps_in = 0.5,
    gaps_out = 1,
    border_size = 1,
    resize_on_border = true,
    extend_border_grab_area = 15,
    allow_tearing = false,
    hover_icon_on_border = false,
  },

  decoration = {
    rounding = 16,
    rounding_power = 6.0,
    blur = {
      enabled = true,
      size = 8,
      passes = 2,
      noise = 0.02,
      new_optimizations = true,
    },
  },
})

hl.animation({ leaf = "workspaces", enabled = true, speed = 3, bezier = "easeOutQuint", style = "slide" })

hl.gesture({
  fingers = 4,
  direction = "left",
  action = function()
    hl.dispatch(hl.dsp.focus({ workspace = "+1" }))
  end,
})
hl.gesture({
  fingers = 4,
  direction = "right",
  action = function()
    hl.dispatch(hl.dsp.focus({ workspace = "-1" }))
  end,
})

hl.layer_rule({ match = { namespace = "waybar" }, blur = true })
hl.layer_rule({ match = { namespace = "swaync-control-center" }, blur = true, ignore_alpha = 0.5 })
hl.layer_rule({ match = { namespace = "swaync-notification-window" }, blur = true, ignore_alpha = 0.5 })
hl.layer_rule({ match = { namespace = "^(vicinae)$" }, blur = true, ignore_alpha = 0.5 })
hl.layer_rule({
  match = { namespace = "^(eshos-.*|omapager|esh-orbit|omadock)$" },
  blur = true,
  blur_popups = true,
  ignore_alpha = 0.55,
})

o.window(
  {
    title =
    "^(Library|File Upload|Open File|Save File|Select a Folder|Open Folder|Upload(.*)|Save As|Select File|Select Folder|Choose File|Choose an app icon|Sign in - Google Accounts — Zen Browser|Task Manager - Brave|Choose files to send with Taildrop).*$",
  },
  {
    float = true,
    size = { 700, 500 },
    center = true,
  }
)
o.window("xdg-desktop-portal-gtk", { float = true, size = { 800, 600 }, center = true })
o.window({ title = "^(walker).*$" }, { float = true, size = { 300, 300 }, center = true })
o.window({ title = "^(Waypaper).*$" }, { float = true, size = { 900, 600 }, center = true })
o.window("org.localsend.localsend_app", { float = true, size = { 450, 540 }, center = true })
o.window({ title = "^(Voice Recorder).*$" }, {
  pin = true,
  no_blur = true,
  no_shadow = true,
  border_size = 0,
  opacity = "1 1",
})
o.window({ class = "[Ss]crcpy" }, { float = true, pin = true, center = true })
o.window({ title = "^Nexus — .*$" }, { float = true, size = { 900, 560 }, center = true })
o.window({ title = "^OpenCode Screenshot.*$" }, { float = true, size = { 1000, 560 }, center = true })

o.window(".*", { opacity = "0.9 0.8" })

-- Opt another application in to eshOS's standard transparency.
-- Find its class with: hyprctl clients
-- o.transparent_window("my-app")
-- o.transparent_window("my-app", "0.9 0.85") -- Custom active/inactive opacity.
ESHOS_FILE

# The owner allowed changing accounts' own Hyprland files for this release, only
# where both are still eshOS's untouched defaults.
while IFS=: read -r user _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home ]] || continue
  runuser -u "$user" -- env HOME="$home" bash -euo pipefail -s <<'AS_USER' ||
input=$HOME/.config/hypr/input.lua
look=$HOME/.config/hypr/looknfeel.lua
[[ -f $input && -f $look ]] || exit 0
sum() { sha256sum <"$1" | cut -d' ' -f1; }
[[ $(sum "$input") == 8895bc4830b4c54d2486fee84ee6d3d77e5fed98022b7b807ec6701ec231b901 ]] || exit 0
case $(sum "$look") in
1d29ccfb05652dbe9d244719d64473160d0bcfbc0194aa55493de103e261719f|9903fbd558c8e7f9890744e5a80d29aab547e6bdf07057198d2c785c303b4d10|0ec07f4e94e1ea03dbfeeeca408b89e2f764a4bd5931475a221d25ecb7ab246f|5f397642d5bc5f946e44e6a6c0b06598bb4823e32c6b67758beb96e1b0948c0c) ;;
*) exit 0 ;;
esac
# Swipes move first, and moved swipes are accepted above, so a run that stopped
# halfway finishes on the next one.
sed -i --follow-symlinks 's/^  fingers = 3,$/  fingers = 4,/' "$look"
sed -i --follow-symlinks 's/^\(\s*\)disable_while_typing = false,$/&\n\1drag_3fg = 1,/' "$input"
AS_USER
    echo "Could not set up three-finger drag for $user; skipped."
done < <(getent passwd)
