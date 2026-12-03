#!/usr/bin/bash
# eshOS 3.1
# - Remove the bundled Better Horizon installer and stop installing it at first login.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-first-session
put 755 /usr/share/eshos/bin/eshos-first-session <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Apply the theme to apps on a user's first login
# eshos:hidden=true

done_file=$HOME/.local/state/eshos/first-session-done
[[ -e $done_file ]] && exit 0

# GTK, icon, cursor and font settings live in dconf, which only a running
# session can write; the theme files themselves are already in place.
gsettings set org.gnome.desktop.interface cursor-theme MacTahoe-cursors
eshos-theme-set-gnome && eshos-theme-set-qt && eshos-theme-set-icons || exit 1

mkdir -p "${done_file%/*}"
touch "$done_file"
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-first-session /usr/bin/eshos-first-session

# Older images carry the offline installer as a system package.
if pacman -Qq eshos-better-horizon >/dev/null 2>&1; then
  pacman -R --noconfirm eshos-better-horizon
fi
