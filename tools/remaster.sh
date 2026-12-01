#!/usr/bin/env bash
# Puts this repository's files into an existing eshOS ISO, inside a virtual
# machine running Arch's live system, so no root is needed here. Much faster than
# tools/build.sh: packages are only removed, never downloaded or built.
#
#   remaster.sh <base.iso> [output.iso]     (output: out/eshos-remaster.iso)
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo/tools/vm.sh"
base=${1:?Usage: remaster.sh <base.iso> [output.iso]}
output=${2:-$repo/out/eshos-remaster.iso}
[[ -f $base && $base -ef $output ]] && { echo "Choose an output other than the base ISO." >&2; exit 1; }
server=${ESHOS_MIRROR:-https://geo.mirror.pkgbuild.com}
live=$cache/archlinux-x86_64.iso
port=${ESHOS_PORT:-2231}
[[ -f $live ]] || { echo "Arch's live system is not in $cache; run tools/build.sh once." >&2; exit 1; }
vm_key
run=$(mktemp -d)
vm=""
work_disk=$(mktemp "$cache/remaster.XXXXXX.qcow2")
qemu-img create -q -f qcow2 "$work_disk" 90G
finish() {
  [[ -z $vm ]] || kill "$vm" 2>/dev/null || true
  rm -f "${run:?}/vars.fd" "$work_disk"
  rmdir "${run:?}"
}
trap finish EXIT

mapfile -t args < <(vm_args "$run/vars.fd" "${ESHOS_MEMORY:-8G}" "${ESHOS_CPUS:-$(( $(nproc) / 2 ))}"
  credential ssh.authorized_keys.root "$(cat "$cache/key.pub")")
qemu-system-x86_64 "${args[@]}" -display none -boot order=d -cdrom "$live" \
  -drive "file=$work_disk,if=none,id=work,discard=unmap,cache=unsafe" -device virtio-blk-pci,drive=work,serial=work \
  -drive "file=$base,if=none,id=base,format=raw,readonly=on" -device virtio-blk-pci,drive=base,serial=base \
  -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22" &
vm=$!

echo "Starting the build machine..."
wait_ssh "$port" $vm
ssh_vm "$port" "ESHOS_MIRROR='$server' bash -euo pipefail" <<'REMOTE'
systemctl is-system-running --wait >/dev/null || true
mkfs.ext4 -q /dev/disk/by-id/virtio-work
mkdir -p /build
mount -o discard /dev/disk/by-id/virtio-work /build
mkdir -p /build/repo /build/work /build/out
# xorriso writes the new ISO; the live system has the rest.
missing=()
command -v xorriso >/dev/null || missing+=(libisoburn)
command -v mcopy >/dev/null || missing+=(mtools)
command -v mksquashfs >/dev/null || missing+=(squashfs-tools)
(( ${#missing[@]} == 0 )) || {
  echo "Server = $ESHOS_MIRROR/\$repo/os/\$arch" >/etc/pacman.d/mirrorlist
  pacman -Sy --noconfirm --needed "${missing[@]}" >/build/setup.log 2>&1 || { tail -20 /build/setup.log; exit 1; }
}
REMOTE
tar -C "$repo" --exclude=./out --exclude=./.git -cf - . | ssh_vm "$port" tar -C /build/repo --no-same-owner -xf -

mkdir -p "$repo/out"
echo "Rewriting the ISO (the full log is in out/remaster.log)..."
if ! ssh_vm "$port" 'bash /build/repo/image/remaster.sh /dev/disk/by-id/virtio-base /build/work /build/out/eshos.iso 2>&1' </dev/null | tee "$repo/out/remaster.log" | grep --line-buffered -E '^(==|Removing|System image|Built )'; then
  tail -30 "$repo/out/remaster.log" >&2
  exit 1
fi
ssh_vm "$port" 'cat /build/out/eshos.iso' </dev/null >"$output.part"
mv "$output.part" "$output"
ssh_vm "$port" 'systemctl poweroff' </dev/null || true
wait $vm || true
vm=""
echo "ISO: $output"
