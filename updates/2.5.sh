#!/usr/bin/bash
# eshOS 2.5
# - Passwordless boot now works: the boot image is rebuilt with the unlock key.
# - Faster startup: logging in no longer waits for the network.
# - The ESH logo shows only once during startup.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-boot-rebuild
put 755 /usr/share/eshos/bin/eshos-boot-rebuild <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Rebuild the boot images after an initramfs, kernel or command line change
# eshos:args=[--initramfs PKGBASE=FILE]... [PKGBASE...] | --pacman-install | --pacman-remove
# eshos:hidden=true
# eshos:requires-sudo=true

# Limine: limine-mkinitcpio, which reports a kernel it could not rebuild but
# still exits 0, so its output is checked. systemd-boot: mkinitcpio builds a
# plain initramfs per kernel, eshos-boot-sync stores it as a boot image with
# the command line in effect and publishes the images. Either way a failure
# exits non-zero.
#
# --pacman-install / --pacman-remove are the pacman hooks' entry points on
# systemd-boot machines; --pacman-install reads the hook targets on stdin.
#
# --initramfs PKGBASE=FILE stores FILE as that kernel's initramfs on
# systemd-boot instead of building one: the installer passes the generic one
# its root image carries, which saves the install its 4 s of mkinitcpio. Every
# other kernel builds as usual, and so does this one when FILE is missing or
# the kernel isn't installed. The first kernel update builds its own, with
# autodetect, as on any machine.

set -euo pipefail

MODULES=${ESHOS_BOOT_MODULES:-/usr/lib/modules}
MKINITCPIO=${ESHOS_BOOT_MKINITCPIO:-/usr/bin/mkinitcpio}
declare -A PREBUILT=()

installed_kernels() {
  local pkgbase
  for pkgbase in "$MODULES"/*/pkgbase; do
    [[ -f $pkgbase ]] && printf '%s %s\n' "$(<"$pkgbase")" "$(basename "$(dirname "$pkgbase")")"
  done
  return 0
}

rebuild_limine() {
  local log status=0
  log=$(mktemp)
  limine-mkinitcpio "$@" 2>&1 | tee "$log" || status=$?
  if grep -q 'mkinitcpio failed for kernel' "$log"; then
    status=1
  fi
  rm -f "$log"
  return "$status"
}

# The boot hooks Limine's entry tool runs before it builds an image, kept as
# the contract: Snapdragon's device tree list refreshes there
# (install/hardware/qualcomm/dtb-uki.sh). Exit codes 100 and up stop the build.
run_pre_hooks() {
  local hook status
  for hook in "${ESHOS_BOOT_HOOKS_DIR:-/etc/boot/hooks/pre.d}"/*; do
    [[ -x $hook && $hook != *.disabled ]] || continue
    # Limine's own hooks (config enrollment) are Limine's business.
    [[ $(readlink -f "$hook") == */limine-* ]] && continue
    status=0
    HOOK_CALLER=eshos-boot-rebuild "$hook" || status=$?
    if ((status >= 100)); then
      echo "Boot hook $hook failed ($status); not building boot images" >&2
      return 1
    fi
  done
}

rebuild_systemd_boot() {
  local -a only=("$@")
  local pkgbase kver initramfs failed=0 built=0
  run_pre_hooks || return 1
  while read -r pkgbase kver; do
    if ((${#only[@]})) && [[ " ${only[*]} " != *" $pkgbase "* ]]; then
      continue
    fi
    initramfs=${PREBUILT[$pkgbase]:-}
    unset "PREBUILT[$pkgbase]"
    if [[ -n $initramfs && ! -s $initramfs ]]; then
      echo "The pre-built initramfs $initramfs for $pkgbase is missing; building one" >&2
      initramfs=""
    fi
    if [[ -n $initramfs ]]; then
      echo "Using the pre-built initramfs $initramfs for kernel $pkgbase ($kver)"
      eshos-boot-sync import "$pkgbase" "$kver" "$MODULES/$kver/vmlinuz" "$initramfs" || failed=1
      built=1
    else
      initramfs=$(mktemp --suffix=.img)
      if "$MKINITCPIO" -k "$kver" -g "$initramfs"; then
        eshos-boot-sync import "$pkgbase" "$kver" "$MODULES/$kver/vmlinuz" "$initramfs" || failed=1
        built=1
      else
        echo "mkinitcpio failed for kernel $pkgbase ($kver)" >&2
        failed=1
      fi
      rm -f "$initramfs"
    fi
  done < <(installed_kernels)
  for pkgbase in "${!PREBUILT[@]}"; do
    echo "Kernel $pkgbase isn't installed or isn't being rebuilt; ignoring its pre-built initramfs" >&2
  done
  if ((built)); then
    eshos-boot-sync sync || failed=1
  fi
  return "$failed"
}

# Kernels whose vmlinuz changed; nothing (meaning all kernels) when anything
# else the initramfs is built from changed.
pacman_kernels() {
  local -a kernels=()
  local target all=0 kver
  while read -r target; do
    if [[ $target == usr/lib/modules/*/vmlinuz ]]; then
      kver=${target#usr/lib/modules/}
      kver=${kver%/vmlinuz}
      [[ -f $MODULES/$kver/pkgbase ]] && kernels+=("$(<"$MODULES/$kver/pkgbase")")
    else
      all=1
    fi
  done
  if ((!all)); then
    printf '%s\n' "${kernels[@]}"
  fi
}

record_initcpio_state() {
  if command -v eshos-boot-sync-initcpio >/dev/null 2>&1; then
    eshos-boot-sync-initcpio --record || true
  fi
}

case ${1:-} in
--pacman-install)
  mapfile -t kernels < <(pacman_kernels)
  rebuild_systemd_boot "${kernels[@]}"
  if ((${#kernels[@]} == 0)); then
    record_initcpio_state
  fi
  ;;
--pacman-remove)
  # After the transaction: the sync drops the live entries of a kernel that is
  # no longer installed, and an upgraded kernel keeps its published image until
  # the install hook replaces it. A snapshot pinned to an image keeps it.
  eshos-boot-sync sync
  ;;
*)
  kernels=()
  while (($#)); do
    case $1 in
    --initramfs)
      [[ ${2:-} == ?*=?* ]] || { echo "--initramfs needs PKGBASE=FILE" >&2; exit 2; }
      PREBUILT[${2%%=*}]=${2#*=}
      shift
      ;;
    *) kernels+=("$1") ;;
    esac
    shift
  done
  status=0
  for backend in $(eshos-boot-backend --managed); do
    case $backend in
    limine) rebuild_limine "${kernels[@]}" || status=1 ;;
    systemd-boot) rebuild_systemd_boot "${kernels[@]}" || status=1 ;;
    # eshOS's installer sets up Limine by itself, without limine-entry-tool,
    # and boots the images mkinitcpio's presets write.
    none)
      if [[ -f ${ESHOS_BOOT_LIMINE_CONF:-/boot/limine.conf} ]]; then
        "$MKINITCPIO" -P || status=1
      fi
      ;;
    esac
  done
  if ((status == 0 && ${#kernels[@]} == 0)); then
    record_initcpio_state
  fi
  exit "$status"
  ;;
esac
ESHOS_FILE

# source: desktop/default/splash/stop
put 755 /usr/share/eshos/default/splash/stop <<'ESHOS_FILE'
#!/usr/bin/ash
# Takes the splash down. In the initramfs (an emergency shell, or a passphrase
# asked on the console), seatd hands the console back in text mode with its
# keyboard on as sway goes. In the real root, whose eshos-splash-stop.service
# runs this with /bin/sh just before the login screen, seatd most likely can't:
# its root is still the initramfs, whose /dev switch_root moved away, so the
# console stays in graphics mode with its keyboard off ("The handoff to the
# desktop" in docs/boot-splash.md).

run=/run/eshos-splash

# Sends signal $1 to the splash's own processes among those named in the rest:
# those systemd didn't start. The initramfs started them in the root cgroup,
# and in the real root systemd has moved them into init.scope as it started.
# What systemd starts, such as a seatd.service of the system's own, is in a
# unit's cgroup.
signal_splash() {
  local signal=$1 pid
  shift
  for pid in $(pidof "$@"); do
    case $(cat "/proc/$pid/cgroup" 2>/dev/null) in
      "" | "0::/" | "0::/init.scope") kill "-$signal" "$pid" 2>/dev/null ;;
    esac
  done
}

# The session only once: a pid recorded at boot can belong to anything else by
# the time this runs again (an emergency shell after the real root's stop, say).
session=$(cat "$run/session.pid" 2>/dev/null)
rm -f "$run/session.pid"
if [ -n "$session" ] && [ "$(cat "/proc/$session/comm" 2>/dev/null)" = session ]; then
  # Where the progress bar is, for the startup cover's bar to start there
  # (shell/startup-cover.qml): its value, or "none" while it shows none. Only
  # the splash's Quickshell is in $run's runtime directory to answer. In the
  # initramfs, whose busybox has no timeout, nothing answers, and no cover
  # follows there.
  for ui in $(pidof quickshell); do
    progress=$(XDG_RUNTIME_DIR=$run/runtime timeout 1 quickshell ipc --pid "$ui" call splash progress 2>/dev/null) && break
  done
  case $progress in
    none | [0-9]*) echo "$progress" >/run/eshos-splash-progress ;;
  esac
  # Tells the session not to start the splash again (see session).
  touch "$run/stopping"
  signal_splash TERM sway
  # In the real root sway usually cannot exit cleanly (see above) and gets
  # killed below, so waiting long for it only delays the desktop.
  wait=30
  [ -e /etc/initrd-release ] || wait=5
  i=0
  while kill -0 "$session" 2>/dev/null && [ "$i" -lt "$wait" ]; do
    sleep 0.1
    i=$((i + 1))
  done
  if kill -0 "$session" 2>/dev/null; then
    signal_splash KILL quickshell sway seatd seatd-launch
    kill -9 "$session" 2>/dev/null
    # A killed seatd leaves the console keyboard off. Turn it back on in the
    # mode the keymap hook chose, so a prompt there can be typed into, even
    # though the screen can stay dark.
    if [ -e /keymap.bin ] && [ ! -e /keymap.utf8 ]; then
      kbd_mode -a -C /dev/console
    else
      kbd_mode -u -C /dev/console
    fi
  fi
fi
# Whatever of the splash outlived its session.
signal_splash KILL quickshell sway seatd seatd-launch
if [ -e "$run/shm" ]; then
  umount /dev/shm && rmdir /dev/shm
  rm -f "$run/shm"
fi
if [ -e "$run/awake" ]; then
  while read -r control; do
    echo auto >"$control"
  done <"$run/awake"
  rm -f "$run/awake"
fi
exit 0
ESHOS_FILE

# source: desktop/shell/startup-cover.qml
put 644 /usr/share/eshos/shell/startup-cover.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// The startup cover: the boot splash's background, without its logo, from
// Hyprland's first frame until the desktop is ready. The logo is left to the
// boot splash: Hyprland blanks the screen as it takes over, so drawing it here
// again showed it twice. eshos-launch-shell starts this small instance ahead of
// a session's first shell, whose plugins and services take a second or more to
// load. The shell (BackgroundIntro.qml) says over the socket below when to
// reveal the desktop; this fades out then, and quits, which tells the shell the
// reveal is over. It fades out after 10 seconds whatever the shell does.
ShellRoot {
  id: root

  property real coverOpacity: 1

  SequentialAnimation {
    id: reveal

    NumberAnimation {
      target: root
      property: "coverOpacity"
      to: 0
      duration: Style.duration(420)
      easing.type: Easing.OutCubic
    }

    ScriptAction {
      script: Qt.quit()
    }
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: cover

      required property var modelData

      screen: modelData
      color: "transparent"
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      WlrLayershell.namespace: "eshos-background"

      // No pointer over the startup cover, as over the splash: the cover takes
      // the pointer, which also keeps clicks off the desktop it hides.
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        cursorShape: Qt.BlankCursor
      }

      Component.onCompleted: {
        // The first frame must use the theme, not the palette defaults.
        Commons.Colors.colorsFile.waitForJob()

        // The MouseArea's cursor applies only once Qt Quick sees the pointer, which
        // at startup comes after Qt has answered the pointer's enter with an arrow.
        // A window cursor set before the window shows is the answer itself; the
        // window is made only after this, once the cover is visible. Set where
        // Quickshell has it, so the cover still loads where it doesn't.
        if ("cursorShape" in WlrLayershell) WlrLayershell.cursorShape = Qt.BlankCursor
      }

      Rectangle {
        anchors.fill: parent
        color: Commons.Colors.splashBackground
        opacity: root.coverOpacity
      }
    }
  }

  SocketServer {
    active: true
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/hypr/" + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") + "/startup-cover.sock"
    handler: Socket {
      parser: SplitParser {
        onRead: data => {
          if (data === "reveal") reveal.start()
        }
      }
    }
  }

  Timer {
    running: true
    interval: 10000
    onTriggered: reveal.start()
  }
}
ESHOS_FILE

# source: desktop/root/etc/mkinitcpio.conf.d/zzz-eshos-kms.conf
put 644 /etc/mkinitcpio.conf.d/zzz-eshos-kms.conf <<'ESHOS_FILE'
# On an installed machine with an AMD or Intel GPU, its driver goes into the
# boot image. The splash then draws on the driver the desktop uses, which can
# take its picture over; a driver loading later blanks the screen in between.
# The ISO's image is built before first-boot-done exists and stays generic.
if [[ -f /var/lib/eshos/first-boot-done ]]; then
  for _eshos_card in /sys/class/drm/card*/device/driver; do
    _eshos_driver=$(readlink "$_eshos_card" 2>/dev/null)
    case ${_eshos_driver##*/} in
      amdgpu | i915 | xe)
        MODULES+=("${_eshos_driver##*/}")
        unset ESHOS_SPLASH_NO_KMS
        ;;
    esac
  done
  unset _eshos_card _eshos_driver
fi
ESHOS_FILE

# source: image/overlay/etc/systemd/system/systemd-user-sessions.service
put 644 /etc/systemd/system/systemd-user-sessions.service <<'ESHOS_FILE'
# eshOS: systemd's own unit without After=network.target, which held the
# desktop back for the seconds NetworkManager takes to start. A drop-in cannot
# remove an ordering, so this replaces the whole unit.
[Unit]
Description=Permit User Sessions
Documentation=man:systemd-user-sessions.service(8)
After=remote-fs.target nss-user-lookup.target home.mount

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/lib/systemd/systemd-user-sessions start
ExecStop=/usr/lib/systemd/systemd-user-sessions stop
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-boot-rebuild /usr/bin/eshos-boot-rebuild

# Pick up the replaced systemd-user-sessions unit.
systemctl daemon-reload

# The splash and graphics driver are in the boot image, as is the unlock key on
# a machine with passwordless boot: rebuild it.
eshos-update-boot-splash
