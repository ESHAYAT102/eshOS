#!/usr/bin/env bash
# Installs the newest ISO onto an empty virtual disk without any questions,
# boots the result, unlocks it, and reports what it finds. Screenshots and the
# report are saved to out/test/.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo/tools/vm.sh"
iso=${1:-$(newest_iso)}
port=${ESHOS_PORT:-2232}
password=test1234
out=$repo/out/test
mkdir -p "$out"
rm -f "${out:?}"/*.png "${out:?}"/*.txt "${out:?}"/*.log
vm_key
# On disk: the installed system is too big for a /tmp held in memory.
run=$(mktemp -d "$cache/install.XXXXXX")
vm=""
finish() {
  [[ -z $vm ]] || kill "$vm" 2>/dev/null || true
  rm -f "${run:?}/disk.qcow2" "${run:?}/vars.fd" "${run:?}/live" "${run:?}/disk"
  rmdir "${run:?}"
}
trap finish EXIT
qemu-img create -q -f qcow2 "$run/disk.qcow2" 48G
# A disposable disk: speed matters more than surviving a crash.
disk=(-drive "file=$run/disk.qcow2,if=none,id=disk,discard=unmap,cache=unsafe" -device nvme,drive=disk,serial=eshos-test)

echo "== Booting $iso"
mapfile -t args < <(vm_args "$run/vars.fd" 4G 8; credential ssh.authorized_keys.root "$(cat "$cache/key.pub")")
qemu-system-x86_64 "${args[@]}" "${disk[@]}" -display none -cdrom "$iso" \
  -nic "user,model=virtio-net-pci,restrict=on,hostfwd=tcp:127.0.0.1:$port-:22" \
  -monitor "unix:$run/live,server,nowait" &
vm=$!
wait_ssh "$port" $vm
sleep 5
shot "$run/live" "$out/1-setup.png"

echo "== Installing"
printf 'DISK=/dev/nvme0n1\nPASSWORD=%s\nUSERNAME=esh\nHOSTNAME_=eshos-test\nTIMEZONE=Etc/UTC\nFULLNAME="Test Person"\nEMAIL=test@example.com\nPHONE=\n' "$password" |
  ssh_vm "$port" 'cat >/root/answers'
# Run on a console of its own, so the progress screen can be photographed.
ssh_vm "$port" 'chvt 8; eshos-install --answers /root/answers </dev/tty8 >/dev/tty8 2>/var/log/eshos-install.errors' </dev/null &
install=$!
for (( i = 1; i <= 60; i++ )); do
  kill -0 $install 2>/dev/null || break
  sleep 1.5
  shot "$run/live" "$(printf '%s/progress-%02d.png' "$out" "$i")"
done
if ! wait $install; then
  ssh_vm "$port" 'tail -30 /var/log/eshos-install.log; cat /var/log/eshos-install.errors' </dev/null || true
  exit 1
fi
ssh_vm "$port" 'tail -1 /var/log/eshos-install.log' </dev/null | tee "$out/time.txt"
ssh_vm "$port" 'cat /var/log/eshos-install.log' </dev/null >"$out/install.log"
ssh_vm "$port" 'systemctl poweroff' </dev/null || true
wait $vm || true

echo "== Booting the installed system"
# The installed disk stays behind in the cache, to boot again by hand or with
# tools/boot-test.sh.
cp "$run/disk.qcow2" "$cache/test.qcow2"
cp "$run/vars.fd" "$cache/test-vars.fd"
finish
trap - EXIT
exec bash "$repo/tools/boot-test.sh"
