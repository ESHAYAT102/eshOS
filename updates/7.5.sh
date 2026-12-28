#!/usr/bin/bash
# eshOS 7.5
# - Pilot is much faster with the built-in apps: say "open the first chat", "open the second folder", "new tab" or "next page" and it happens at once.
# - Pilot no longer goes blind in a newly opened window.
# - The file picker now uses the colors of your theme too.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

pin=93c81d9670b2ea61a4f7fb955d3395a73837a972
sum=dc9e1d4112d9da9d0018cee4e03eb90f9b9341d167d584c77a3d96972797c142
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot

# The file picker's service keeps the colors it started with: restart it for
# whoever is signed in.
while read -r _ user _; do
  systemctl --user --machine="$user@.host" try-restart xdg-desktop-portal-gtk.service ||
    echo "The file picker takes the theme's colors after $user next signs in."
done < <(loginctl list-users --no-legend)
