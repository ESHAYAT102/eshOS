#!/usr/bin/bash
# eshOS 2.1
# - Spotify opens in Wayland so it can use the desktop cursor theme.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-launch-spotify
put 755 /usr/share/eshos/bin/eshos-launch-spotify <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Launch or focus Spotify, preferring a natively installed client over the web app.

if [[ -x /usr/bin/spotify ]]; then
  exec eshos-launch-or-focus spotify -- uwsm-app -- spotify
else
  exec eshos-launch-or-focus-webapp Spotify https://open.spotify.com/
fi
ESHOS_FILE

# Preserve a locally installed Spotify launcher.
if [[ ! -e /usr/local/bin/spotify && ! -L /usr/local/bin/spotify ]]; then
# source: desktop/root/usr/local/bin/spotify
put 755 /usr/local/bin/spotify <<'ESHOS_FILE'
#!/bin/bash

# Spotify uses XWayland by default, where it can fall back to Adwaita.
if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
  set -- --ozone-platform=wayland "$@"
fi

exec /usr/bin/spotify "$@"
ESHOS_FILE
fi

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-launch-spotify /usr/bin/eshos-launch-spotify
