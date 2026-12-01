#!/usr/bin/bash
# eshOS 1.3
# - Themes made for Omarchy work as they are: its folders and theme commands lead to eshOS's. Restart after updating.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-omarchy-compat
put 755 /usr/share/eshos/bin/eshos-omarchy-compat <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Link Omarchy's theme paths and commands to eshOS's
# eshos:args=[--system]
# eshos:hidden=true

# Omarchy themes, and the scripts and hooks written for them, name Omarchy's
# folders and commands. These links lead each of those names to eshOS's own.
# Anything already at a path is left exactly as it is.
#
#   eshos-omarchy-compat            this account's folders (run at every login)
#   eshos-omarchy-compat --system   commands and system folders (run as root)

set -euo pipefail

# link <target> <path>
link() {
  [[ -e $2 || -L $2 ]] && return 0
  mkdir -p "${2%/*}"
  ln -s "$1" "$2"
}

if [[ ${1:-} == "--system" ]]; then
  root=${ESHOS_ROOT:-}
  link ../eshos/themes "$root/usr/share/omarchy/themes"
  link ../eshos/default "$root/usr/share/omarchy/default"
  for command in "$root"/usr/share/eshos/bin/eshos \
    "$root"/usr/share/eshos/bin/eshos-{theme,restart,font}-* \
    "$root"/usr/share/eshos/bin/eshos-hook* \
    "$root"/usr/share/eshos/bin/eshos-notification-send; do
    [[ -e $command ]] || continue
    name=${command##*/}
    link "$name" "$root/usr/bin/omarchy${name#eshos}"
  done
  exit 0
fi

config=$HOME/.config/eshos
state=$HOME/.local/state/eshos
mkdir -p "$config"/{themes,themed,backgrounds,hooks} "$state/current"

for folder in themes themed backgrounds hooks; do
  link "../eshos/$folder" "$HOME/.config/omarchy/$folder"
done
link ../../.local/state/eshos/current "$HOME/.config/omarchy/current"
link ../eshos/current "$HOME/.local/state/omarchy/current"
link /usr/share/omarchy "$HOME/.local/share/omarchy"
ESHOS_FILE

# source: desktop/bin/eshos-theme-install
put 755 /usr/share/eshos/bin/eshos-theme-install <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Install a theme from a git repository
# eshos:args=[git-repo-url]
# eshos:examples=eshos theme install https://github.com/example/eshos-example-theme.git
# eshos:examples=eshos theme install git@github.com:example/eshos-example-theme.git

if [[ -z $1 ]]; then
  REPO_URL=$(gum input --placeholder="$(eshos-i18n theme.repoPlaceholder)" --header="")
else
  REPO_URL="$1"
fi

if [[ -z $REPO_URL ]]; then
  exit 1
fi

# Refuse a URL that names a git option or a transport helper before cloning. The
# check is shared with eshos-plugin-add and explains itself; a missing checker
# leaves this non-zero, which refuses the URL rather than cloning it.
eshos-git-url-check "$REPO_URL" || exit 1

THEMES_DIR="$HOME/.config/eshos/themes"

# Strip user@host: prefix from scp-style SSH URLs so basename sees just the path.
# git reads a URL as scp-style when a colon appears before any slash, so the path
# after it need not hold one: `git@host:eshos-blue-theme.git` is a repo in that
# user's home, and leaving its prefix on names the theme after the whole URL.
REPO_PATH="$REPO_URL"
[[ $REPO_PATH != *"://"* && $REPO_PATH == *:* && ${REPO_PATH%%:*} != */* ]] && REPO_PATH="${REPO_PATH#*:}"
THEME_NAME=$(basename -- "$REPO_PATH" .git | sed -E 's/^(eshos|omarchy)-//; s/-theme$//' | tr '[:upper:]' '[:lower:]')
THEME_PATH="$THEMES_DIR/$THEME_NAME"

# The name comes from the URL, is joined into a path that is about to be
# removed, and then names a directory the rest of eshOS passes around by
# name: Appearance > Unlock builds a command line out of the one the picker
# returned. So it is held to the characters a theme name needs rather than
# screened for the harm of the day -- a repo called `..` would take
# ~/.config/eshos with it, and one called `a';'id` would carry its own
# command into that picker. The leading character is kept out of `.` and `-`,
# which also covers `host:-s/foo.git` leaving basename with `.git`.
# A bracket range follows the locale's collation, not ASCII: `[a-z]` takes in
# `é` under en_US.UTF-8. Pin the locale so the set is the one written here.
if ! (LC_ALL=C; [[ $THEME_NAME =~ ^[a-z0-9_][a-z0-9._+-]*$ ]]); then
  echo "Error: '$REPO_URL' does not give a usable theme name."
  exit 1
fi

# Remove existing theme if present
if [[ -d $THEME_PATH ]]; then
  rm -rf "$THEME_PATH"
fi

# Clone the repo directly to ~/.config/eshos/themes
if ! git clone -- "$REPO_URL" "$THEME_PATH"; then
  echo "Error: Failed to clone theme repo."
  exit 1
fi

# Apply the new theme with eshos-theme-set, which stages only the files an
# extra theme is allowed to contribute and names anything it dropped.
eshos-theme-set "$THEME_NAME"
ESHOS_FILE

# source: desktop/bin/eshos-theme-set-pi
put 755 /usr/share/eshos/bin/eshos-theme-set-pi <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Sync the generated eshOS Pi theme
# eshos:args=[--activate]
# eshos:hidden=true

set -euo pipefail

CURRENT_THEME_PATH="$HOME/.local/state/eshos/current/theme"
PI_SOURCE_PATH="$CURRENT_THEME_PATH/pi.json"
PI_AGENT_DIR="$HOME/.pi/agent"
PI_THEME_DIR="$PI_AGENT_DIR/themes"
PI_THEME_PATH="$PI_THEME_DIR/eshos-system.json"
PI_SETTINGS_PATH="$PI_AGENT_DIR/settings.json"
PI_ACTIVATE=0

usage() {
  echo "Usage: eshos-theme-set-pi [--activate]"
}

for arg in "$@"; do
  case "$arg" in
    --activate)
      PI_ACTIVATE=1
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 1
      ;;
  esac
done

if [[ ! -f $PI_SOURCE_PATH ]]; then
  if (( PI_ACTIVATE == 1 )); then
    echo "Pi theme source missing: $PI_SOURCE_PATH" >&2
    echo "Run eshos-theme-refresh after selecting an eshOS theme." >&2
    exit 1
  fi

  exit 0
fi

if (( PI_ACTIVATE == 0 )) && [[ ! -d $PI_AGENT_DIR ]]; then
  exit 0
fi

write_setting_theme() {
  local tmp

  mkdir -p "$PI_AGENT_DIR"

  if [[ -f $PI_SETTINGS_PATH ]]; then
    tmp=$(mktemp "$PI_SETTINGS_PATH.XXXXXX")
    jq '.theme = "eshos-system"' "$PI_SETTINGS_PATH" >"$tmp"
    mv "$tmp" "$PI_SETTINGS_PATH"
  else
    cat >"$PI_SETTINGS_PATH" <<EOF
{
  "theme": "eshos-system"
}
EOF
  fi
}

mkdir -p "$PI_THEME_DIR"
tmp=$(mktemp "$PI_THEME_PATH.XXXXXX")
# pi finds a theme by the name inside it, which a theme written for Omarchy
# gives as omarchy-system.
jq '.name = "eshos-system"' "$PI_SOURCE_PATH" >"$tmp" 2>/dev/null || cp "$PI_SOURCE_PATH" "$tmp"
mv "$tmp" "$PI_THEME_PATH"

if (( PI_ACTIVATE == 1 )); then
  write_setting_theme
fi
ESHOS_FILE

# source: desktop/default/hypr/autostart.lua
put 644 /usr/share/eshos/default/hypr/autostart.lua <<'ESHOS_FILE'
hl.on("hyprland.start", function()
  -- Slow app launch fix -- set systemd and D-Bus activation vars before
  -- starting session services.
  hl.exec_cmd("systemctl --user import-environment $(env | cut -d'=' -f 1)")
  hl.exec_cmd("dbus-update-activation-environment --systemd --all")

  hl.exec_cmd("eshos-omarchy-compat")
  hl.exec_cmd("eshos-launch-shell")
  hl.exec_cmd("eshos-first-session")
  hl.exec_cmd("eshos-powerprofiles-init")
  hl.exec_cmd("eshos-hyprland-software-rendering")
  hl.exec_cmd(o.launch("eshos-hyprland-monitor-watch"))
  hl.exec_cmd(o.launch("udiskie --automount --no-notify --no-tray"))

  -- Run post-boot hooks after startup config has loaded.
  hl.exec_cmd("sleep 2 && eshos-hook post-boot")
end)
ESHOS_FILE

# source: desktop/default/hypr/envs.lua
put 644 /usr/share/eshos/default/hypr/envs.lua <<'ESHOS_FILE'
local paths = require("default.hypr.paths")
local require_optional = require("default.hypr.require_optional")

-- GUM environment variables for styling purposes.
require_optional.module("eshos.current.theme.gum_env")

-- Cursor size.
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")

-- Force all apps to use Wayland.
hl.env("GDK_BACKEND", "wayland,x11,*")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "qtengine")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "wayland")
hl.env("OZONE_PLATFORM", "wayland")
hl.env("XDG_SESSION_TYPE", "wayland")

-- Use LibreOffice's Qt6 VCL backend so it follows qtengine theming and starts ~25-30% faster than gtk3.
hl.env("SAL_USE_VCLPLUGIN", "qt6")

-- Allow better support for screen sharing (Google Meet, Discord, etc).
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")

-- Use XCompose file.
hl.env("XCOMPOSEFILE", paths.home .. "/.XCompose")

-- hyprctl setenv doesn't reach keybind dispatcher env; use hl.env.
hl.env("ESHOS_PATH", paths.eshos_path)
-- For themes and hooks written for Omarchy (see eshos-omarchy-compat).
hl.env("OMARCHY_PATH", "/usr/share/omarchy")

local bin_dir = paths.eshos_path .. "/bin"
local kept = {}
for entry in (os.getenv("PATH") or "/usr/local/bin:/usr/bin"):gmatch("[^:]+") do
  if entry ~= bin_dir then table.insert(kept, entry) end
end
table.insert(kept, 1, bin_dir)
hl.env("PATH", table.concat(kept, ":"))

-- Hardware-specific environment.
require("default.hypr.nvidia")

hl.config({
  xwayland = {
    force_zero_scaling = true,
  },

  ecosystem = {
    no_update_news = true,
    no_donation_nag = true,
  },
})
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-omarchy-compat /usr/bin/eshos-omarchy-compat
ln -sfn ../share/eshos/bin/eshos-theme-install /usr/bin/eshos-theme-install
ln -sfn ../share/eshos/bin/eshos-theme-set-pi /usr/bin/eshos-theme-set-pi

# Omarchy's command and system folder names.
/usr/share/eshos/bin/eshos-omarchy-compat --system

# The same names in each account's own folders. Only paths that do not exist yet
# are created; nothing of anyone's is replaced.
getent passwd | while IFS=: read -r name _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home/.config/eshos ]] || continue
  runuser -u "$name" -- env HOME="$home" /usr/share/eshos/bin/eshos-omarchy-compat </dev/null ||
    echo "Could not link Omarchy's folders for $name; it happens at their next login."
done
