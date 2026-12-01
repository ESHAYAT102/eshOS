#!/usr/bin/env bash
# Builds the ISO inside a virtual machine running Arch's official live system,
# so no root is needed here and nothing here changes. The result lands in out/.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo/tools/vm.sh"
# Where the build downloads from. ESHOS_MIRROR picks another Arch mirror when
# the usual one is slow; packages and the live system are signature-checked.
server=${ESHOS_MIRROR:-https://geo.mirror.pkgbuild.com}
mirror=$server/iso/latest
base=$cache/archlinux-x86_64.iso
port=${ESHOS_PORT:-2231}

if [[ ! -f $base ]]; then
  echo "Downloading Arch's live system, once..."
  curl -fL --progress-bar -o "$base.part" "$mirror/archlinux-x86_64.iso"
  curl -fsSL -o "$base.sig" "$mirror/archlinux-x86_64.iso.sig"
  pacman-key --verify "$base.sig" "$base.part"
  mv "$base.part" "$base"
fi
vm_key
run=$(mktemp -d)
vm=""
rm -f "${cache:?}/work.qcow2"
qemu-img create -q -f qcow2 "$cache/work.qcow2" 90G
[[ -f $cache/packages.qcow2 ]] || qemu-img create -q -f qcow2 "$cache/packages.qcow2" 40G
finish() {
  [[ -z $vm ]] || kill "$vm" 2>/dev/null || true
  rm -f "${run:?}/vars.fd" "${cache:?}/work.qcow2"
  rmdir "${run:?}"
}
trap finish EXIT

mapfile -t args < <(vm_args "$run/vars.fd" "${ESHOS_MEMORY:-8G}" "${ESHOS_CPUS:-$(( $(nproc) / 2 ))}"
  credential ssh.authorized_keys.root "$(cat "$cache/key.pub")")
qemu-system-x86_64 "${args[@]}" -display none -cdrom "$base" \
  -drive "file=$cache/work.qcow2,if=none,id=work,discard=unmap" -device virtio-blk-pci,drive=work,serial=work \
  -drive "file=$cache/packages.qcow2,if=none,id=packages,discard=unmap" -device virtio-blk-pci,drive=packages,serial=packages \
  -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22" &
vm=$!

echo "Starting the build machine..."
wait_ssh "$port" $vm
ssh_vm "$port" "ESHOS_MIRROR='$server' bash -euo pipefail" <<'REMOTE'
systemctl is-system-running --wait >/dev/null || true
work=/dev/disk/by-id/virtio-work packages=/dev/disk/by-id/virtio-packages
mkfs.ext4 -q "$work"
blkid "$packages" >/dev/null || mkfs.ext4 -q "$packages"
mkdir -p /build /cache
# Deleted files give their space back to this computer.
mount -o discard "$work" /build
mount "$packages" /cache
mkdir -p /build/env /cache/pkg
echo "Server = $ESHOS_MIRROR/\$repo/os/\$arch" >/etc/pacman.d/mirrorlist
sed -i 's|^#CacheDir *=.*|CacheDir = /cache/pkg|' /etc/pacman.conf
# The live system is a snapshot, older than the mirrors. Rather than upgrade it
# in memory, build inside a current Arch installed on the work disk.
# retry <command...>: a mirror that does not answer for a moment is no reason to
# give up.
retry() {
  local attempt
  for attempt in 1 2 3; do
    "$@" && return
    (( attempt == 3 )) || sleep 30
  done
  return 1
}
{
  sed -i '/^\[options\]/a DisableDownloadTimeout' /etc/pacman.conf
  retry pacman -Sy --noconfirm --needed archlinux-keyring
  retry pacstrap -c /build/env base archiso arch-install-scripts libisoburn erofs-utils mtools dosfstools \
    squashfs-tools btrfs-progs zstd imagemagick
} >/build/setup.log 2>&1 || { tail -20 /build/setup.log; exit 1; }
mkdir -p /build/env/build /build/env/cache
# A mount point of its own, which pacman needs to count free space in it.
mount --bind /build/env /build/env
mount --bind /build/env/build /build/env/build
mount --bind /cache /build/env/cache
mkdir -p /build/env/build/repo
REMOTE
tar -C "$repo" --exclude=./out --exclude=./.git --exclude=.git.disabled -cf - . | ssh_vm "$port" tar -C /build/env/build/repo --no-same-owner -xf -

echo "Building (the full log is in out/build.log)..."
mkdir -p "$repo/out"
if ! ssh_vm "$port" "ESHOS_MIRROR='$server' arch-chroot /build/env bash /build/repo/iso/build.sh --work /build/work --out /build/out --cache /cache/pkg 2>&1" </dev/null >"$repo/out/build.log"; then
  tail -30 "$repo/out/build.log" >&2
  ssh_vm "$port" 'umount -R /build/env/cache; umount /cache; sync' </dev/null 2>/dev/null || true
  exit 1
fi
grep -E '^(System image|Built )' "$repo/out/build.log"

name=$(ssh_vm "$port" 'cd /build/env/build/out && ls eshos-*.iso' </dev/null)
ssh_vm "$port" "cat /build/env/build/out/$name" </dev/null >"$repo/out/$name.part"
mv "$repo/out/$name.part" "$repo/out/$name"
ssh_vm "$port" 'umount /build/env/cache; umount /cache; sync; systemctl poweroff' </dev/null 2>/dev/null || true
wait $vm || true
vm=""
echo "ISO: $repo/out/$name"
