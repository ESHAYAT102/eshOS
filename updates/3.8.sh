#!/usr/bin/bash
# eshOS 3.8
# - Other devices can find this computer in LocalSend: the firewall now lets it through on local networks and Tailscale.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# LocalSend finds and receives from devices on local networks and Tailscale.
for proto in tcp udp; do
  for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16; do
    ufw allow in proto "$proto" from "$net" to any port 53317 comment eshos-localsend
  done
  ufw allow in on tailscale0 to any port 53317 proto "$proto" comment eshos-localsend
done
