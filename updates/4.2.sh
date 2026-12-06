#!/usr/bin/bash
# eshOS 4.2
# - Remove the old bundled Better Horizon launcher and app shortcuts.
set -euo pipefail

# Older installers placed Better Horizon in each user's home on first login.
if pacman -Qq eshos-better-horizon >/dev/null 2>&1; then
  pacman -R --noconfirm eshos-better-horizon
fi

while IFS=: read -r user _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) || continue
  [[ $home == /* && -d $home ]] || continue
  runuser -u "$user" -- /usr/bin/env -i /usr/bin/bash -e -s -- "$home" <<'USER_SCRIPT'
home=$1
launcher="$home/.local/bin/Better-Horizon"
apps="$home/.local/share/applications"

# The two launcher entries both point to the bundled executable.
for entry in "$apps/better-horizon.desktop" "$apps/horizon-launcher.desktop"; do
  [[ -f $entry && ! -L $entry ]] || continue
  if grep -Fxq "Exec=\"$launcher\"" "$entry"; then
    rm -f -- "$entry"
  fi
done

# The old client entry is hidden and was registered alongside the launcher.
entry="$apps/horizon.desktop"
if [[ -f $entry && ! -L $entry ]] &&
   grep -Fxq 'Exec=horizon-client' "$entry" &&
   grep -Fxq 'StartupWMClass=horizon' "$entry" &&
   grep -Fxq 'NoDisplay=true' "$entry"; then
  rm -f -- "$entry"
fi
rm -f -- "$launcher"
USER_SCRIPT
done < /etc/passwd
