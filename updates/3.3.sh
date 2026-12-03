#!/usr/bin/bash
# eshOS 3.3
# - Sonora gets eshOS's appearance. This replaces your own Sonora appearance settings.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/skel/.config/sonora/settings.json
put 644 /etc/skel/.config/sonora/settings.json <<'ESHOS_FILE'
{
  "appearance": {
    "theme": "catppuccin/mocha",
    "adaptive_theme": false,
    "ambient": true,
    "ambient_motion": true,
    "visualizer": true,
    "visualizer_style": "wave",
    "visualizer_absolute": false,
    "visualizer_screens": {
      "cover": true,
      "lyrics": false,
      "queue": false
    },
    "player_bar_layout": "minimal",
    "player_bar_island": "off",
    "player_bar_island_page": true,
    "player_bar_transparent": true,
    "player_bar_time_left": false,
    "icons": "solar",
    "rounding": "rounded",
    "row_size": "regular",
    "page_width": "centered",
    "blur": true,
    "blur_window": true,
    "font_size": 14.0,
    "transparent": false,
    "transparency": 0.15,
    "server_side_decorations": true,
    "window_rounding": "square",
    "window_controls": true,
    "traffic_light_controls": false,
    "traffic_light_reversed": false,
    "controls_on_left": false,
    "reduce_motion": "system",
    "motion_pace": "base",
    "battery_saver": "off",
    "theme_overrides": {
      "background": null,
      "foreground": null,
      "border": null,
      "muted": null,
      "overlay": null,
      "overlay_foreground": null,
      "muted_foreground": null,
      "secondary": null,
      "secondary_hover": null,
      "secondary_active": null,
      "primary": null,
      "primary_foreground": null,
      "primary_hover": null,
      "danger": null,
      "danger_foreground": null,
      "danger_hover": null,
      "popover": null,
      "popover_foreground": null,
      "progress_bar": null,
      "selection": null,
      "sidebar": null,
      "sidebar_accent": null,
      "sidebar_border": null,
      "title_bar_border": null,
      "table_head": null,
      "table_head_foreground": null,
      "table_row_border": null,
      "table_hover": null,
      "table_active": null,
      "table_active_border": null,
      "status_error": null,
      "status_success": null,
      "status_warning": null,
      "status_info": null,
      "radius": null,
      "font_size": null
    },
    "fullscreen_controls_autohide": "automatic",
    "os_fullscreen": false
  }
}
ESHOS_FILE

# The owner allowed replacing Sonora's appearance in every account for this
# release. Its other settings stay as they are.
new=/etc/skel/.config/sonora/settings.json
while IFS=: read -r user _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home ]] || continue
  runuser -u "$user" -- env HOME="$home" bash -euo pipefail -s "$new" <<'AS_USER' ||
file=$HOME/.config/sonora/settings.json
mkdir -p "${file%/*}"
if [[ -s $file ]]; then
  tmp=$(mktemp "$file.XXXXXX")
  jq --slurpfile new "$1" '.appearance = $new[0].appearance' "$file" >"$tmp" || { rm -f "$tmp"; exit 1; }
  # Written through, so a linked settings file stays a link.
  cat "$tmp" >"$file"
  rm -f "$tmp"
else
  install -m600 "$1" "$file"
fi
AS_USER
    echo "Sonora's appearance was not changed for $user." >&2
done < <(getent passwd)
