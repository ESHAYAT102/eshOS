#!/usr/bin/env bash
# Try the packaged build locally before publishing it. No home files are copied.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo"
island=shell/addons/guilhermerisu.island
shared=(default/eshos/eshos-menu.jsonc "$island/Island.qml" "$island/addons/Addons.qml"
  "$island/views/menu/EshosMenu.qml" "$island/views/settings/SettingsView.qml"
  "$island/views/settings/pages/OsSettingsPage.qml" shell/plugins/menu/Menu.qml)
stage=$(mktemp -d "${TMPDIR:-/tmp}/pilot.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
for f in "${shared[@]}"; do
  if ! cmp -s "desktop/$f" "/usr/share/eshos/$f" &&
     ! git show "HEAD:desktop/$f" | cmp -s - "/usr/share/eshos/$f"; then
    echo "Local changes in /usr/share/eshos/$f. Leaving the installation alone." >&2
    exit 1
  fi
done
zstd -dq pilot/bin/eshos-pilot.zst -o "$stage/eshos-pilot"
chmod 755 "$stage/eshos-pilot"
"$stage/eshos-pilot" --version
for f in /usr/bin/eshos-pilot /usr/lib/systemd/user/eshos-pilot.service \
  /usr/share/licenses/eshos-pilot/Freefall /usr/share/eshos/default/hypr/pilot.lua \
  /usr/share/eshos/"$island"/addons/pilot; do
  if [[ -e $f || -L $f ]]; then
    echo "$f already exists. Leaving the installation alone." >&2
    exit 1
  fi
done
if eshos-hyprland-session-locked; then
  echo "Unlock the desktop first." >&2
  exit 1
fi
pkexec /usr/bin/bash -euc '
  cd "$1"
  install -Dm755 "$2/eshos-pilot" /usr/bin/eshos-pilot
  install -Dm644 desktop/root/usr/lib/systemd/user/eshos-pilot.service /usr/lib/systemd/user/eshos-pilot.service
  install -Dm644 desktop/root/usr/share/licenses/eshos-pilot/Freefall /usr/share/licenses/eshos-pilot/Freefall
  shift 2
  for f in "$@"; do
    install -Dm644 "desktop/$f" "/usr/share/eshos/$f"
  done
  systemctl --global enable eshos-pilot.service
' install-pilot "$repo" "$stage" default/hypr/pilot.lua \
  "$island"/addons/pilot/{Keys.js,PilotAddon.qml,PilotView.qml,PilotPill.qml,PilotReply.qml,PilotSink.qml,PilotTarget.qml} "${shared[@]}"
systemctl --user daemon-reload
systemctl --user start eshos-pilot.service
eshos-restart-shell
# Install toggles.lua separately once both live dictation paths are verified.
eshos-pilot status --json
