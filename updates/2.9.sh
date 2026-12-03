#!/usr/bin/bash
# eshOS 2.9
# - Space in Files previews the selected file again.
# - Pacman shows its Pac-Man progress bar, in color.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

pacman -Syu --needed --noconfirm sushi

# Pac-Man as the progress bar, in color: only these two lines of the file.
conf=/etc/pacman.conf
sed -i 's/^#Color$/Color/' "$conf"
grep -qx 'Color' "$conf" || sed -i '/^\[options\]/a Color' "$conf"
grep -qx 'ILoveCandy' "$conf" || sed -i '/^\[options\]/a ILoveCandy' "$conf"
grep -qx 'ILoveCandy' "$conf"
