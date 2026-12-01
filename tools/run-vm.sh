#!/usr/bin/env bash
# Opens a virtual machine window to try eshOS by hand. It only has virtual
# disks, so nothing in it can touch this machine's drives.
#
#   run-vm.sh         the newest ISO, with an empty 64 GB disk to install onto
#   run-vm.sh disk    what you installed, without the ISO
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo/tools/vm.sh"
disk=$cache/try.qcow2
extra=()
if [[ ${1:-} == disk ]]; then
  [[ -f $disk ]] || { echo "Nothing installed yet. Run tools/run-vm.sh first." >&2; exit 1; }
else
  iso=${1:-$(newest_iso)}
  rm -f "${cache:?}/try.qcow2" "${cache:?}/try-vars.fd"
  qemu-img create -q -f qcow2 "$disk" 64G
  extra=(-cdrom "$iso")
fi
mapfile -t args < <(vm_args "$cache/try-vars.fd" 4G 4)
exec qemu-system-x86_64 -name eshOS "${args[@]}" "${extra[@]}" \
  -drive "file=$disk,if=none,id=disk,discard=unmap" -device nvme,drive=disk,serial=eshos-try \
  -nic user,model=virtio-net-pci -usb -device usb-tablet -display gtk,zoom-to-fit=on,show-menubar=off
