#!/usr/bin/env bash
# Boots the disk tools/test-install.sh left behind, unlocks it, and looks at the
# desktop: a report and screenshots in out/test/.
#
#   boot-test.sh          check, then shut the machine down
#   boot-test.sh --keep   check, then leave it running (SSH on $ESHOS_PORT)
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo/tools/vm.sh"
port=${ESHOS_PORT:-2232}
password=test1234
out=$repo/out/test
keep=false
[[ ${1:-} != --keep ]] || keep=true
mkdir -p "$out"
rm -f "${out:?}"/desktop-*.png "${out:?}"/boot-*.png "${out:?}/report.txt" "${out:?}/unlock.png"
vm_key
run=$cache/boot-test
mkdir -p "$run"
vm=""
finish() {
  [[ -z $vm ]] || kill "$vm" 2>/dev/null || true
}
trap finish EXIT

mapfile -t args < <(vm_args "$cache/test-vars.fd" 4G 8
  credential ssh.authorized_keys.root "$(cat "$cache/key.pub")"
  credential systemd.unit-dropin.multi-user.target "$(printf '[Unit]\nWants=sshd.service\n')"
  # eshOS's firewall refuses incoming connections; this test machine lets SSH in.
  credential systemd.unit-dropin.sshd.service "$(printf '[Unit]\nAfter=ufw.service\n[Service]\nExecStartPre=-/usr/bin/ufw allow 22/tcp\n')")
setsid qemu-system-x86_64 "${args[@]}" -display none \
  -drive "file=$cache/test.qcow2,if=none,id=disk,discard=unmap" -device nvme,drive=disk,serial=eshos-test \
  -nic "user,model=virtio-net-pci,restrict=on,hostfwd=tcp:127.0.0.1:$port-:22" \
  -monitor "unix:$run/monitor,server,nowait" </dev/null >"$run/qemu.log" 2>&1 &
vm=$!

# Keys pressed while the firmware is still starting would open its menu, so wait
# until the unlock screen with the ESH logo (in mauve) is up.
for (( i = 0; i < 90; i++ )); do
  sleep 1
  shot "$run/monitor" "$out/unlock.png" 2>/dev/null || continue
  mauve=$(magick "$out/unlock.png" -fill black +opaque '#cba6f7' -fill white -opaque '#cba6f7' -format '%[fx:mean>0.02]' info:)
  [[ $mauve == 1 ]] && break
done
[[ $mauve == 1 ]] || { echo "The unlock screen never appeared." >&2; exit 1; }
sleep 3
shot "$run/monitor" "$out/unlock.png"
type_text() {
  local i character
  for (( i = 0; i < ${#1}; i++ )); do
    character=${1:i:1}
    [[ $character != " " ]] || character=spc
    monitor "$run/monitor" "sendkey $character"
    sleep 0.1
  done
}
type_text "$password"
monitor "$run/monitor" "sendkey ret"
# What is on screen between the password and the desktop.
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do
  sleep 1
  shot "$run/monitor" "$out/boot-$i.png" 2>/dev/null || true
done
wait_ssh "$port" "$vm"
# The desktop, and time for it to settle.
ssh_vm "$port" 'for i in $(seq 60); do pgrep -f "quickshell -n -p /usr/share/eshos/shell" >/dev/null && break; sleep 1; done' </dev/null || true
sleep 20
shot "$run/monitor" "$out/desktop-01-idle.png"

ssh_vm "$port" 'bash -s' <<'CHECKS' | tee "$out/report.txt"
echo == state; systemctl is-system-running; systemctl --failed --no-legend --plain
echo == release; grep PRETTY /etc/os-release; uname -r
echo == disk; df -h --output=size,used,avail / | tail -1
echo == packages; pacman -Qq | wc -l; pacman -Dk 2>&1 | tail -1
uid=$(id -u esh) rt=/run/user/$(id -u esh)
sig=$(ls "$rt/hypr" 2>/dev/null | head -1)
as_user() { runuser -u esh -- env ESHOS_PATH=/usr/share/eshos XDG_RUNTIME_DIR="$rt" HYPRLAND_INSTANCE_SIGNATURE="$sig" WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS="unix:path=$rt/bus" "$@"; }
echo == session; loginctl list-sessions --no-legend; pgrep -a -x 'Hyprland|quickshell|fcitx5' | cut -c1-200
echo == home; ls /home/esh
echo == looks; as_icon=$(runuser -u esh -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus gsettings get org.gnome.desktop.interface icon-theme); echo "icons: $as_icon"; ls /usr/share/icons
echo == user units; as_user systemctl --user --failed --no-legend --plain
echo == config errors; as_user hyprctl configerrors | head -20
echo == monitors; as_user hyprctl monitors | head -12
echo == layers; as_user hyprctl layers | grep -oE 'namespace: .*' | sort | uniq -c
echo == shell log; journalctl -b -t eshos-shell --no-pager -o cat | grep -iE 'warn|error|fail' | head -60
echo == session log; journalctl -b -t eshos-session -t eshos-greeter --no-pager -o cat | grep -iE '^(ERR|error)|failed' | head -30
echo == journal errors; journalctl -b -p err --no-pager -o short | tail -30
echo == splash; journalctl -b --no-pager -o cat -t eshos-splash-hold | head; cat /run/eshos-splash/session.log 2>/dev/null | tail -15; ls -la /boot/initramfs-linux.img
echo == apps
for c in zen-browser ghostty nvim mpv loupe papers shotwell dcraw sonora kew cava tensaku stormy tty-clock \
  disktree zapfast pop gh glab bun pnpm git-open ports localterm moonify milo yoinks argus skate \
  skater mosh nwg-look tailscale vicinae glancectl omasnap yay hyprland-preview-share-picker \
  eshos-apps-install eshos-app-or-choose; do
  command -v "$c" >/dev/null || echo "missing $c"
done
test -x /usr/lib/eshos-screensaver/eshos-screensaver || echo "missing screensaver"
echo == libraries
# Programs whose shared libraries are not all installed.
for f in /usr/bin/* /usr/lib/eshos-screensaver/*; do
  [[ -f $f && ! -L $f ]] && head -c4 "$f" | grep -q ELF || continue
  ldd "$f" 2>/dev/null | grep -q 'not found' && echo "$f: $(ldd "$f" | grep 'not found' | awk '{print $1}' | tr '\n' ' ')"
done
echo == tools run
home=$(mktemp -d); chown esh "$home"
t() { timeout 25 runuser -u esh -- env HOME="$home" "$@" </dev/null >/tmp/tool.log 2>&1 || echo "$1 failed ($?): $(tail -3 /tmp/tool.log | tr '\n' ' ' | cut -c1-300)"; }
t ports --help; t localterm --help; t moonify --help; t milo --help; t yoinks --help; t argus --help; command -v skater >/dev/null || echo 'missing skater'
t glancectl --help; t pop --help; t stormy --help; t zapfast --version; t bun --version; t stylua --version; t unzip -v
printf 'icon font: '; fc-list : family | grep -x eshos || echo missing
rm -rf "$home"
echo == units
systemctl is-enabled tailscaled.service snapper-cleanup.timer snapper-boot.timer | tr '\n' ' '; echo
as_user systemctl --user is-active vicinae.service eshos-confetti.service | tr '\n' ' '; echo
getcap /usr/libexec/vicinae/vicinae-input-server
echo == apps offered during setup
runuser -u esh -- env ESHOS_PATH=/usr/share/eshos eshos-onboarding check apps | jq -r '.groups[].apps[] | select(.installed) | "already installed: " + .id'
jq -r '[.groups[].apps[].id] | "offered: " + (length|tostring)' /usr/share/eshos/default/apps/catalog.json
echo == snapshots
runuser -u esh -- eshos-snapshot list </dev/null | head -5
echo == first login
ls /home/esh/.local/bin/ 2>/dev/null; test -e /home/esh/.local/state/eshos/first-session-done && echo done
echo == password handover
# The unlock screen's password is handed to the session and no copy stays behind.
keyctl search @u user cryptsetup >/dev/null 2>&1 && echo "STILL in the kernel keyring" || echo "taken from the kernel keyring"
# Apps keep and read their sign-ins without any password prompt.
printf 'keyring locked: '; as_user busctl --user get-property org.freedesktop.secrets /org/freedesktop/secrets/aliases/default org.freedesktop.Secret.Collection Locked 2>&1
echo kept | as_user timeout 15 secret-tool store --label=boot-test eshos test && printf 'keyring read back: %s\n' "$(as_user timeout 15 secret-tool lookup eshos test </dev/null)"
as_user secret-tool clear eshos test </dev/null
grep -c boot-password /etc/pam.d/eshos-login; journalctl -b --no-pager -o cat | grep -iE 'boot-password|session-unlock|pam_exec' | tail -5
echo == speed test
t_speed() { timeout 30 runuser -u esh -- eshos-network-speedtest "$1" </dev/null 2>&1 | tail -1; }
test -x /usr/lib/eshos/speedtest && echo "client present" || echo "client missing"
echo == confetti
as_user eshos-shell esh.confetti fire </dev/null; as_user eshos-shell esh.confetti state </dev/null
echo == onboarding
as_user eshos-shell eshos.onboarding status </dev/null
runuser -u esh -- env XDG_RUNTIME_DIR=/run/user/1000 eshos-onboarding checks </dev/null
# The face scan's code loads with Glance's own Python; without a camera it says so.
echo x | runuser -u esh -- /usr/lib/eshos-glance/bin/python3 -I /usr/lib/eshos/face-enroll --name test --preview /tmp/face.jpg 2>/dev/null | tail -1
echo == editor parts
ls /home/esh/.local/share/nvim/site/parser | wc -l; ls /home/esh/.local/share/nvim/mason/bin | tr '\n' ' '; echo
echo == editor
runuser -u esh -- env HOME=/home/esh nvim --headless "+lua local m = {} for n, p in pairs(require('lazy.core.config').plugins) do if not p._.installed then m[#m+1] = n end end io.stdout:write('missing plugins: ' .. #m .. ' ' .. table.concat(m, ' ') .. '\\n')" +qa </dev/null 2>&1 | tail -5
echo == shell
runuser -u esh -- env HOME=/home/esh TERM=xterm-256color zsh -ic 'print -r -- "$PROMPT"; alias u; whence -w _zsh_autosuggest_start _eshos_prompt_theme' </dev/null 2>&1 | head; cat /home/esh/.config/zsh/private.zsh
echo == END
CHECKS

key() { monitor "$run/monitor" "sendkey $1"; sleep "${2:-2}"; }
look() { shot "$run/monitor" "$out/desktop-$1.png"; }
# The first login opens the onboarding on the notch: look at every step, then
# close it so the rest of the desktop can be tried.
onboarding() {
  ssh_vm "$port" "runuser -u esh -- env ESHOS_PATH=/usr/share/eshos XDG_RUNTIME_DIR=/run/user/1000 eshos-shell eshos.onboarding $*" </dev/null
}
onboarding open welcome >/dev/null; sleep 3; look 40-onboarding-welcome
for step in face internet apps update tailscale claude codex github gitlab zapfast shortcuts done; do
  onboarding open "$step" >/dev/null; sleep 3; look "41-onboarding-$step"
  if [[ $step == apps ]]; then
    key a 1; look 41-onboarding-apps-all
  fi
done
onboarding finish; sleep 2
key meta_l-spc; look 02-menu; key esc 1
key meta_l-alt-spc; look 03-apps; key esc 1
key meta_l-ctrl-spc 5; look 04-wallpapers; key esc 1
key meta_l-shift-ctrl-spc 4; look 05-themes; key esc 1
key meta_l-a; look 06-control-center; key esc 1
key meta_l-ret 4; type_text "sudo true"; key ret 4; look 07-sudo
type_text "$password"; key ret 3; look 08-sudo-done
key meta_l-q 1
# Menu commands on the notch: remove a package, for real, then About.
on_notch() {
  ssh_vm "$port" "runuser -u esh -- env XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t /run/user/1000/hypr | head -1) hyprctl dispatch 'hl.dsp.exec_cmd(\"$1\")'" </dev/null >/dev/null
}
on_notch "eshos-launch-on-notch eshos-pkg-remove"; sleep 5
type_text "tree"; sleep 4; look 12-remove-list
key ret 6; look 13-remove-password
type_text "$password"; key ret 9; look 14-remove-done
ssh_vm "$port" 'pacman -Q tree >/dev/null 2>&1 && echo "tree still installed" || echo "tree removed"' </dev/null | tee -a "$out/report.txt"
key ret 3
on_notch "eshos-launch-about"; sleep 6; look 15-about; key esc 2
# The new desktop tools, one at a time.
on_notch() { ssh_vm "$port" "runuser -u esh -- env XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t /run/user/1000/hypr | head -1) hyprctl dispatch 'hl.dsp.exec_cmd(\"$1\")'" </dev/null >/dev/null; }
key alt-spc 5; look 16-vicinae; key esc 2
monitor "$run/monitor" "sendkey meta_l-alt-spc"; look 17-confetti; sleep 4
key print 3; look 18-screenshot
key shift-print 4; look 19-screenshot-select; key esc 2
key meta_l-shift-l 8; look 20-screensaver; key ret 3
on_notch "eshos-shell shell summon eshos.speedtest"; sleep 6; look 21-speedtest; key esc 2
on_notch "eshos-shell shell summon eshos.disk-speedtest"; sleep 6; look 22-disk-speedtest; key esc 2
key meta_l-ret 12; type_text "fastfetch"; key ret 6; look 23-fastfetch
type_text "nvim"; key ret 12; look 24-neovim; key shift-semicolon 0.5; type_text "qa"; key ret 2; key meta_l-q 2
key meta_l-w 25; look 25-zen; key meta_l-q 3
# A key for an app that is not installed opens the app list.
key meta_l-c 4; look 26-app-list; onboarding finish; sleep 2
on_notch "nautilus --new-window"; sleep 8; look 27-files; key meta_l-q 3
key meta_l-spc 2; type_text "snapshots"; sleep 2; look 30-menu-search; key esc 1
key meta_l-l 5; look 09-lock
type_text "$password"; key ret 5; look 10-unlocked
ssh_vm "$port" 'loginctl terminate-user esh' </dev/null || true
sleep 15; look 11-login-screen

if $keep; then
  trap - EXIT
  echo "Left running. SSH: port $port. Monitor: $run/monitor"
else
  ssh_vm "$port" 'systemctl poweroff' </dev/null || true
  wait "$vm" || true
  vm=""
fi
echo "Screenshots: $out"
