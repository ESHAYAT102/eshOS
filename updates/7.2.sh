#!/usr/bin/bash
# eshOS 7.2
# - Pilot is faster: in a conversation it starts reading your words as soon as you pause, opens and closes browser folders without asking the model, and finishes simple tasks with fewer replies.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

pin=42d4efa08d98b8af58100ecb88d06afc0a27aa0b
sum=5831afd3503c4db63be492ce63c3d1e9fb5696a9a16dc695b0f207f44921aa52
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot
