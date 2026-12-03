#!/usr/bin/bash
# eshOS 2.7
# - Bluetooth keyboards and other devices pair properly: the missing pairing agent is installed, and a remembered but unpaired device is paired before connecting.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-bluetooth-device
put 755 /usr/share/eshos/bin/eshos-bluetooth-device <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Control a Bluetooth device
# eshos:group=bluetooth
# eshos:args=[pair|connect|disconnect|forget] <address>
# eshos:examples=eshos bluetooth device connect 00:11:22:33:44:55

set -e

usage() {
  echo "Usage: eshos-bluetooth-device [pair|connect|disconnect|forget] <address>" >&2
  exit 1
}

action=${1:-}
address=${2:-}

[[ $action == "pair" || $action == "connect" || $action == "disconnect" || $action == "forget" ]] || usage
[[ $address =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || usage

power_on() {
  [[ $(timeout 2s bluetoothctl show 2>/dev/null) == *"Powered: yes"* ]] && return
  # Not bluetoothctl directly: Bluetooth is turned off by an rfkill soft block,
  # and BlueZ refuses to power an adapter up while one is set.
  eshos-bluetooth-power on || true
}

trust_device() {
  bluetoothctl trust "$address" >/dev/null 2>&1 || true
}

case "$action" in
  pair)
    power_on
    timeout 20s bluetoothctl pair "$address" >/dev/null 2>&1 || true
    trust_device
    timeout 20s bluetoothctl connect "$address" >/dev/null 2>&1 || true
    ;;
  connect)
    power_on
    # A device can be remembered (trusted) without ever having paired, as after
    # a pairing that failed. A keyboard cannot connect that way: pair it first.
    if [[ $(timeout 2s bluetoothctl info "$address" 2>/dev/null) == *"Paired: no"* ]]; then
      timeout 20s bluetoothctl pair "$address" >/dev/null 2>&1 || true
    fi
    trust_device
    timeout 20s bluetoothctl connect "$address" >/dev/null 2>&1 || true
    ;;
  disconnect)
    timeout 10s bluetoothctl disconnect "$address" >/dev/null 2>&1 || true
    ;;
  forget)
    power_on
    timeout 10s bluetoothctl disconnect "$address" >/dev/null 2>&1 || true
    timeout 10s bluetoothctl remove "$address" >/dev/null 2>&1 || true
    ;;
esac
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-bluetooth-device /usr/bin/eshos-bluetooth-device

# bt-agent, which bt-agent.service runs; the service starts it by itself.
pacman -Syu --needed --noconfirm bluez-tools
