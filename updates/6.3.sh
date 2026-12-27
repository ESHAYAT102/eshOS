#!/usr/bin/bash
# eshOS 6.3
# - Pilot works with more than one screen: a workspace number means that screen's workspace.
# - Ask it to move a window to the other screen.
set -euo pipefail

# Pilot is one program, too large for this script: fetched from the commit that
# holds it and checked before it is installed.
pin=ce97274f9efcca9f074cf5d189945a90fe6721dd
sum=fd6dbb602b2940ddfa961ea64f1245559222c31812c392454729ef94e9cae6c6
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot

# Start the newer one for whoever is signed in. Otherwise the next sign-in does.
for user in $(loginctl list-users --no-legend | awk '$1 >= 1000 { print $2 }'); do
  systemctl --user -M "$user@" try-restart eshos-pilot.service ||
    echo "Pilot starts the next time $user signs in."
done
