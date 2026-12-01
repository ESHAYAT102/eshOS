#!/usr/bin/env bash
# Tries the onboarding's sign-ins on the installed test disk with the internet
# on, up to the point where each asks for an account: the pages, codes and QR
# code come from the real services, and nobody signs in. Works on a copy of the
# disk. Screenshots and a report go to out/onboarding/.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo/tools/vm.sh"
port=${ESHOS_PORT:-2234}
password=test1234
out=$repo/out/onboarding
mkdir -p "$out"
rm -f "${out:?}"/*.png "${out:?}/report.txt"
vm_key
run=$(mktemp -d "$cache/onboarding.XXXXXX")
vm=""
finish() {
  [[ -z $vm ]] || kill "$vm" 2>/dev/null || true
  rm -f "${run:?}/disk.qcow2" "${run:?}/vars.fd" "${run:?}/monitor"
  rmdir "${run:?}"
}
trap finish EXIT
qemu-img create -q -f qcow2 -b "$cache/test.qcow2" -F qcow2 "$run/disk.qcow2"
cp "$cache/test-vars.fd" "$run/vars.fd"
mapfile -t args < <(vm_args "$run/vars.fd" 4G 8
  credential ssh.authorized_keys.root "$(cat "$cache/key.pub")"
  credential systemd.unit-dropin.multi-user.target "$(printf '[Unit]\nWants=sshd.service\n')"
  credential systemd.unit-dropin.sshd.service "$(printf '[Unit]\nAfter=ufw.service\n[Service]\nExecStartPre=-/usr/bin/ufw allow 22/tcp\n')")
qemu-system-x86_64 "${args[@]}" -display none \
  -drive "file=$run/disk.qcow2,if=none,id=disk,discard=unmap,cache=unsafe" -device nvme,drive=disk,serial=eshos-test \
  -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22" \
  -monitor "unix:$run/monitor,server,nowait" </dev/null >/dev/null 2>&1 &
vm=$!

for (( i = 0; i < 90; i++ )); do
  sleep 1
  shot "$run/monitor" "$out/unlock.png" 2>/dev/null || continue
  mauve=$(magick "$out/unlock.png" -fill black +opaque '#cba6f7' -fill white -opaque '#cba6f7' -format '%[fx:mean>0.02]' info:)
  [[ $mauve == 1 ]] && break
done
sleep 3
type_text() {
  local i
  for (( i = 0; i < ${#1}; i++ )); do monitor "$run/monitor" "sendkey ${1:i:1}"; sleep 0.1; done
}
type_text "$password"
monitor "$run/monitor" "sendkey ret"
wait_ssh "$port" "$vm"
ssh_vm "$port" 'for i in $(seq 60); do pgrep -f "quickshell -n -p /usr/share/eshos/shell" >/dev/null && break; sleep 1; done' </dev/null
sleep 15

key() { monitor "$run/monitor" "sendkey $1"; sleep "${2:-2}"; }
look() { shot "$run/monitor" "$out/$1.png"; }
as_user() {
  ssh_vm "$port" "runuser -u esh -- env ESHOS_PATH=/usr/share/eshos HOME=/home/esh XDG_RUNTIME_DIR=/run/user/1000 $*" </dev/null
}
onboarding() { as_user eshos-shell eshos.onboarding "$@"; }
say() { echo "$*" | tee -a "$out/report.txt"; }

# The disk may have finished setup in an earlier test: start it over.
onboarding open welcome >/dev/null; sleep 3
look 00-welcome
say "welcome: $(onboarding status)"
# The welcome card's Enter moves on, to the internet (this machine has no camera).
key ret 3; look 01-after-start
say "after Enter: $(onboarding status)"

# Each sign-in up to the account page. Enter starts it.
for step in claude codex github; do
  onboarding open "$step" >/dev/null; sleep 3
  key ret 15; look "10-$step"
  say "$step: $(onboarding status)"
  say "$step process: $(ssh_vm "$port" "pgrep -af 'eshos-onboarding signin $step' | head -1" </dev/null)"
  onboarding open "$step" >/dev/null; sleep 2; look "11-$step-card"
  onboarding open welcome >/dev/null; sleep 2
done
# Password steps: Tailscale shows its QR code, the update its progress.
onboarding open tailscale >/dev/null; sleep 3
type_text "$password"; key ret 15; look 20-tailscale
say "tailscale: $(onboarding status)"
onboarding open update >/dev/null; sleep 3
key ret 20; look 21-update
sleep 30; look 22-update-later
say "update: $(onboarding status)"
say "update process: $(ssh_vm "$port" "pgrep -af '[e]shos-update|[p]acman -Syu' | head -3" </dev/null)"
onboarding open zapfast >/dev/null; sleep 2; key ret 20; look 30-zapfast
onboarding open shortcuts >/dev/null; sleep 3
key meta_l-spc 3; key esc 2; key alt-spc 4; key esc 3; key meta_l-ret 6; key meta_l-print 5; key esc 4
onboarding open shortcuts >/dev/null; sleep 3; look 31-shortcuts
say "shortcuts: $(onboarding status)"
# Online, the release check answers: nothing pending until a release is published.
say "eshOS releases: $(ssh_vm "$port" 'out=$(runuser -u esh -- eshos-update check 2>&1); echo "exit $? $out"' </dev/null)"
say "log: $(ssh_vm "$port" "journalctl -b -t eshos-shell --no-pager -o cat | grep -iE 'onboarding|TypeError|ReferenceError' | tail -15" </dev/null)"
ssh_vm "$port" 'systemctl poweroff' </dev/null || true
wait "$vm" || true
vm=""
echo "Screenshots: $out"
