#!/usr/bin/bash
# eshOS 3.7
# - The Docker app opens LazyDocker again: its launcher command was missing.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-launch-docker-tui
put 755 /usr/share/eshos/bin/eshos-launch-docker-tui <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Open LazyDocker with the access needed for the Docker socket

if eshos-sudo-docker; then
  exec sudo -H /usr/bin/lazydocker "$@"
fi

exec /usr/bin/lazydocker "$@"
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-launch-docker-tui /usr/bin/eshos-launch-docker-tui
