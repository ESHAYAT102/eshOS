# Shared by the scripts in this folder: virtual machines that never touch the
# real disks. Source it, do not run it.
cache=${ESHOS_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/eshos}
mkdir -p "$cache"

# A throwaway SSH key the live systems accept for root, handed over through
# systemd's credentials.
vm_key() {
  [[ -f $cache/key ]] || ssh-keygen -q -t ed25519 -N '' -C eshos-vm -f "$cache/key"
}

# credential <name> <text>: qemu arguments passing a systemd credential.
credential() {
  printf '%s\n' -smbios "type=11,value=io.systemd.credential.binary:$1=$(printf '%s' "$2" | base64 -w0)"
}

# vm_args <vars file> <memory> <cpus>: the machine itself, UEFI. The graphics
# card is a plain one: with 3D passed through, QEMU crashes when the guest shuts
# down, and screenshots do not work.
vm_args() {
  [[ -f $1 ]] || cp /usr/share/edk2/x64/OVMF_VARS.4m.fd "$1"
  printf '%s\n' -enable-kvm -cpu host -smp "$3" -m "$2" \
    -drive "if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.4m.fd" \
    -drive "if=pflash,format=raw,file=$1" \
    -device virtio-vga,xres=1280,yres=800
}

# ssh_vm <port> <command...>
ssh_vm() {
  local port=$1
  shift
  ssh -i "$cache/key" -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=ERROR -o ConnectTimeout=5 root@127.0.0.1 "$@"
}

# wait_ssh <port> <pid of the vm>
wait_ssh() {
  local tries
  for (( tries = 0; tries < 60; tries++ )); do
    kill -0 "$2" 2>/dev/null || { echo "The virtual machine stopped." >&2; return 1; }
    ssh_vm "$1" true </dev/null 2>/dev/null && return
    sleep 3
  done
  echo "The virtual machine did not answer over SSH." >&2
  return 1
}

# monitor <socket> <command>
monitor() { echo "$2" | socat - "unix-connect:$1" >/dev/null; }

# shot <socket> <png>
shot() {
  local try ok=false
  monitor "$1" "screendump $2.ppm"
  # A busy machine writes the picture slowly: wait until it is complete.
  for (( try = 0; try < 15; try++ )); do
    sleep 1
    magick "$2.ppm" "$2" 2>/dev/null && ok=true && break
  done
  rm -f "${2:?}.ppm"
  $ok
}

newest_iso() { ls -t "$repo"/out/eshos-*.iso 2>/dev/null | head -1; }
