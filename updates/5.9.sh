#!/usr/bin/bash
# eshOS 5.9
# - Pilot no longer pauses your videos and music while it listens with VoxType.
# - Leftover bits of loud media are less likely to cut your turn short.
# - The cleaned microphone is no longer left muted by an earlier session.
set -euo pipefail

# Pilot is one program, too large for this script: fetched from the commit that
# holds it and checked before it is installed.
pin=25dcd9ca78a2fb37c9a34fd904613b8855ee4d79
sum=09439ad6080f70bdd64ba384a896205289503303fd979e16317022bb2ebc527d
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
