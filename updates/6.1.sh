#!/usr/bin/bash
# eshOS 6.1
# - Pilot listens with VoxType or Wispr Flow. Whisper is run by VoxType, with the engine and model VoxType is set to.
# - An older "Automatic" or "Whisper" choice moves to the one you have installed.
set -euo pipefail

# Pilot is one program, too large for this script: fetched from the commit that
# holds it and checked before it is installed.
pin=35b28f1e4ca9d6517282798194dd461e7a2703b2
sum=84bca69a1386c000d2c984882e0a005ad0922041ff35084d6556c9305cf4088f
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
