#!/usr/bin/bash
# eshOS 5.7
# - Restoring a second snapshot before restarting no longer deletes the system you are using.
# - If a snapshot's startup files cannot be built, the restore stops and your current system stays as it was.
# - The voice typing indicator no longer blocks clicks along the bottom of the screen.
# - Confetti's menu setup tool accepts comments in your menu file.
# - If you use the Walker launcher with the Clouds theme, the selected item is easier to read once you choose the theme again.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-snapshot-restore
put 755 /usr/share/eshos/bin/eshos-snapshot-restore <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Put a snapshot in the place of the system, from the next start
# eshos:args=<number>
# eshos:hidden=true
# eshos:requires-sudo=true

set -euo pipefail

number=${1:?Usage: eshos-snapshot-restore <number>}
[[ $number =~ ^[0-9]+$ ]] || { echo "Not a snapshot number: $number" >&2; exit 2; }
(( EUID == 0 )) || exec sudo "$(readlink -f "$0")" "$number"

device=$(findmnt -no SOURCE / | sed 's/\[.*//')
[[ $(findmnt -no FSTYPE /) == btrfs ]] || { echo "The system is not on btrfs." >&2; exit 1; }
# The name the running system has now: a restore renames it.
running=$(findmnt -no FSROOT /)
boot=/boot
mountpoint -q "$boot" && [[ -s $boot/limine.conf ]] ||
  { echo "The Limine boot partition is not mounted at $boot." >&2; exit 1; }

exec 9>/run/eshos-boot.lock
flock -x 9
top=$(mktemp -d /run/eshos-snapshot.XXXXXX)
root=$top/@
old=$top/@before-restore
work="" boot_work=""
activating=0 committed=0 swapped=0 kept=0 had_old=0
boot_changed=()

rollback() {
  local name i result=0
  # The menu is published last, so undo it first.
  for (( i=${#boot_changed[@]}-1; i>=0; i-- )); do
    name=${boot_changed[i]}
    if [[ -e $boot_work/previous/$name ]]; then
      mv -fT -- "$boot_work/previous/$name" "$boot/$name" || result=1
    else
      rm -f -- "$boot/$name" || result=1
    fi
  done
  if (( kept && had_old )); then
    mv --exchange -T -- "$work/next" "$old" || return 1
  elif (( kept )); then
    mv -T -- "$old" "$work/next" || return 1
  fi
  if (( swapped )); then
    mv --exchange -T -- "$work/next" "$root" || return 1
  fi
  sync -f "$top" "$boot" || result=1
  return "$result"
}

cleanup() {
  local status=$? preserve=0
  trap '' HUP INT TERM
  if (( activating && !committed )); then
    if rollback; then
      echo "The restore failed; the previous root and boot files are back in place." >&2
    else
      echo "The restore could not be rolled back completely. Recovery files: ${work#"$top"/} on the Btrfs top level, and $boot_work." >&2
      preserve=1
      status=1
    fi
  fi
  if [[ -n $work ]] && mountpoint -q "$work/next/boot"; then
    if ! umount "$work/next/boot"; then
      echo "Could not unmount staged boot files at $work/next/boot." >&2
      preserve=1
    fi
  fi
  if (( !preserve )); then
    if [[ -n $work ]]; then
      # The unused copy, or after a restore the system nothing needs any more.
      if [[ -d $work/next ]] && ! btrfs subvolume delete --recursive "$work/next" >/dev/null; then
        echo "Could not remove temporary subvolume ${work#"$top"/}/next." >&2
      fi
      rmdir "$work" || echo "Could not remove temporary Btrfs directory ${work#"$top"/}." >&2
    fi
    if [[ -n $boot_work ]] && ! rm -rf -- "$boot_work"; then
      echo "Could not remove temporary boot files at $boot_work." >&2
    fi
  fi
  if mountpoint -q "$top"; then
    umount -R "$top" || return "$status"
  fi
  rmdir "$top" || true
  return "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
mount -o subvolid=5 "$device" "$top"
source=$top/@snapshots/$number/snapshot
[[ -d $source/usr ]] || { echo "There is no snapshot $number." >&2; exit 1; }

work=$(mktemp -d "$top/.eshos-restore.XXXXXX")
boot_work=$(mktemp -d "$boot/.eshos-restore.XXXXXX")
mkdir "$boot_work/new" "$boot_work/previous"
btrfs subvolume snapshot "$source" "$work/next" >/dev/null

# Rebuild against a staging directory on the ESP. The running system's boot
# files must not change until the snapshot has a usable menu and images.
echo "Rebuilding the boot images for snapshot $number..."
cp -- "$boot/limine.conf" "$boot_work/new/limine.conf"
mount --bind "$boot_work/new" "$work/next/boot"
for tree in "$work"/next/usr/lib/modules/*/; do
  [[ -f $tree/vmlinuz && -f $tree/pkgbase ]] || continue
  cp -- "$tree/vmlinuz" "$boot_work/new/vmlinuz-$(<"$tree/pkgbase")"
done
arch-chroot "$work/next" mkinitcpio -P
arch-chroot "$work/next" eshos-boot-entries
umount "$work/next/boot"

shopt -s nullglob
boot_files=("$boot_work"/new/vmlinuz-* "$boot_work"/new/initramfs-*.img "$boot_work/new/limine.conf")
for file in "${boot_files[@]}"; do
  name=${file##*/}
  if [[ -e $boot/$name ]]; then
    cp -- "$boot/$name" "$boot_work/previous/$name"
  fi
done

# On disk before anything uses them: a power cut must not leave half a kernel.
sync -f "$top" "$boot"

# From here to the end takes a moment. An interrupt would only undo it.
trap '' HUP INT TERM
activating=1
# Exchanged in one step, so there is a system named @ at every moment.
mv --exchange -T -- "$work/next" "$root"
swapped=1
# The system being replaced is kept, one at a time, in case this was a mistake.
# After a restore without a restart, the running system is already the one kept,
# and what was just replaced never started.
if [[ $running != /@before-restore ]]; then
  if [[ -d $old ]]; then
    had_old=1
    mv --exchange -T -- "$work/next" "$old"
  else
    mv -T -- "$work/next" "$old"
  fi
  kept=1
fi
for file in "${boot_files[@]}"; do
  name=${file##*/}
  boot_changed+=("$name")
  mv -fT -- "$file" "$boot/$name"
done
sync -f "$top" "$boot"
committed=1
echo "Snapshot $number takes over at the next start."
ESHOS_FILE

# source: desktop/shell/addons/esh.confetti/bin/confetti-menu
put 755 /usr/share/eshos/shell/addons/esh.confetti/bin/confetti-menu <<'ESHOS_FILE'
#!/usr/bin/env python3

import argparse
import json
import os
from pathlib import Path
import re
import stat
import tempfile

PLUGIN_ID = "esh.confetti"
ENTRY_ID = "trigger.confetti"
MARKER_START = "// BEGIN esh.confetti menu entry"
MARKER_END = "// END esh.confetti menu entry"
ENTRY = f'''  {MARKER_START}
  "{ENTRY_ID}": {{
    "icon": "󰇵",
    "label": "Confetti",
    "description": "Fire confetti across every monitor",
    "when": "eshos-shell {PLUGIN_ID} state >/dev/null 2>&1",
    "action": "eshos-shell {PLUGIN_ID} fire"
  }}
  {MARKER_END}'''


def strip_comments(source):
    output = []
    index = 0
    in_string = False
    escaped = False

    while index < len(source):
        char = source[index]
        following = source[index + 1] if index + 1 < len(source) else ""

        if in_string:
            output.append(char)
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            index += 1
            continue

        if char == '"':
            in_string = True
            output.append(char)
            index += 1
        elif char == "/" and following == "/":
            output.extend("  ")
            index += 2
            while index < len(source) and source[index] != "\n":
                output.append(" ")
                index += 1
        elif char == "/" and following == "*":
            output.extend("  ")
            index += 2
            while index < len(source):
                if source[index:index + 2] == "*/":
                    output.extend("  ")
                    index += 2
                    break
                output.append("\n" if source[index] == "\n" else " ")
                index += 1
        else:
            output.append(char)
            index += 1

    return "".join(output)


def parse_jsonc(source):
    without_comments = strip_comments(source)
    without_trailing_commas = re.sub(r",(\s*[}\]])", r"\1", without_comments)
    value = json.loads(without_trailing_commas)
    if not isinstance(value, dict):
        raise ValueError("menu extension must contain a top-level object")
    return value


def write_atomic(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = stat.S_IMODE(path.stat().st_mode) if path.exists() else 0o644
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            stream.write(content)
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    except BaseException:
        if os.path.exists(temporary):
            os.unlink(temporary)
        raise


def install(path):
    source = path.read_text(encoding="utf-8") if path.exists() else "{}\n"
    items = parse_jsonc(source)

    if MARKER_START in source:
        print("Confetti is already in the eshOS Trigger menu.")
        return
    if ENTRY_ID in items:
        raise ValueError(f"menu entry '{ENTRY_ID}' already exists and is not managed by this plugin")

    significant_source = strip_comments(source).rstrip()
    trimmed_length = len(significant_source)
    if trimmed_length == 0 or source[trimmed_length - 1] != "}":
        raise ValueError("menu extension does not end with a top-level object")

    closing_brace = trimmed_length - 1
    prefix = source[:closing_brace]
    significant_prefix = significant_source[:closing_brace].rstrip()
    content_end = len(significant_prefix)
    separator = "," if items and not significant_prefix.endswith(",") else ""
    before_entry = prefix[:content_end] + separator + prefix[content_end:]
    if not before_entry.endswith("\n"):
        before_entry += "\n"
    updated = before_entry + ENTRY + "\n" + source[closing_brace:]
    parse_jsonc(updated)
    write_atomic(path, updated)
    print("Added Confetti to the eshOS Trigger menu.")


def remove(path):
    if not path.exists():
        print("Confetti is not in the eshOS Trigger menu.")
        return

    source = path.read_text(encoding="utf-8")
    marker = source.find(MARKER_START)
    if marker == -1:
        print("Confetti is not in the eshOS Trigger menu.")
        return

    block_start = source.rfind("\n", 0, marker) + 1
    marker_end = source.find(MARKER_END, marker)
    if marker_end == -1:
        raise ValueError("Confetti menu entry has a start marker but no end marker")
    block_end = source.find("\n", marker_end)
    block_end = len(source) if block_end == -1 else block_end + 1

    before = source[:block_start]
    after = source[block_end:].lstrip("\n")
    significant_before = strip_comments(before).rstrip()
    significant_after = strip_comments(after).lstrip()
    if significant_after.startswith(","):
        comma = len(after) - len(significant_after)
        after = after[:comma] + after[comma + 1:]
    elif significant_after.startswith("}") and significant_before.endswith(","):
        comma = len(significant_before) - 1
        before = before[:comma] + before[comma + 1:]
    updated = before + after
    parse_jsonc(updated)
    write_atomic(path, updated)
    print("Removed Confetti from the eshOS Trigger menu.")


def main():
    parser = argparse.ArgumentParser(description="Manage the Confetti eshOS menu entry.")
    parser.add_argument("action", choices=("install", "remove"))
    arguments = parser.parse_args()

    config_home = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    menu_path = config_home / "eshos" / "extensions" / "eshos-menu.jsonc"
    try:
        globals()[arguments.action](menu_path)
    except (OSError, ValueError, json.JSONDecodeError) as error:
        parser.exit(1, f"confetti-menu: {error}\n")


if __name__ == "__main__":
    main()
ESHOS_FILE

# source: desktop/shell/addons/esh.voxtype-hud/Service.qml
put 644 /usr/share/eshos/shell/addons/esh.voxtype-hud/Service.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

Item {
  id: root

  property var shell: null
  property var manifest: null
  property string eshosPath: ""
  property string daemonState: "idle"
  property bool osdSuppressed: false
  property real peak: 0
  property bool vad: false
  readonly property var heightChoices: [5, 8, 11, 14, 17]
  readonly property int volumeLimit: root.listening
    ? Math.max(3, Math.min(root.heightChoices.length,
        1 + Math.ceil(Math.sqrt(Math.max(0, root.peak)) * 4)))
    : 3

  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ("/run/user/" + Quickshell.env("UID"))
  readonly property bool listening: daemonState === "recording" || daemonState === "streaming"
  readonly property bool active: daemonState !== "idle" && !osdSuppressed
  readonly property var focusedScreen: {
    var focusedName = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
    var screens = Quickshell.screens || []
    for (var i = 0; i < screens.length; i++) {
      if (String(screens[i].name || "") === focusedName) return screens[i]
    }
    return screens.length > 0 ? screens[0] : null
  }

  function loadState(value) {
    var state = String(value || "idle").trim()
    daemonState = ["recording", "streaming", "transcribing"].indexOf(state) >= 0 ? state : "idle"
    if (!listening) {
      peak = 0
      vad = false
    }
  }

  function parseAudio(line) {
    var value = String(line || "").trim()
    if (!value) return
    try {
      var message = JSON.parse(value)
      if (message.status === "disconnected") {
        peak = 0
        vad = false
      } else {
        if (typeof message.peak === "number") peak = Math.max(0, Math.min(1, message.peak))
        if (typeof message.vad === "boolean") vad = message.vad
      }
    } catch (error) {
      // Ignore partial or informational bridge output.
    }
  }

  FileView {
    path: root.runtimeDir + "/voxtype/state"
    watchChanges: true
    printErrors: false
    onLoaded: root.loadState(text())
    onLoadFailed: root.daemonState = "idle"
    onFileChanged: reload()
  }

  FileView {
    path: root.runtimeDir + "/voxtype/osd_suppressed"
    watchChanges: true
    printErrors: false
    onLoaded: root.osdSuppressed = true
    onLoadFailed: root.osdSuppressed = false
    onFileChanged: reload()
  }

  Process {
    id: audioBridge
    command: ["/usr/bin/voxtype-audio-bridge"]
    running: root.listening
    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(data) { root.parseAudio(data) }
    }
    onRunningChanged: {
      if (!running) {
        root.peak = 0
        root.vad = false
        if (root.listening) retryBridge.restart()
      }
    }
  }

  Timer {
    id: retryBridge
    interval: 1000
    onTriggered: if (root.listening && !audioBridge.running) audioBridge.running = true
  }

  PanelWindow {
    id: hudWindow
    screen: root.focusedScreen
    visible: root.active || pill.opacity > 0
    color: "transparent"
    mask: Region { width: 0; height: 0 }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "esh-voxtype-hud"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      left: true
      right: true
      bottom: true
    }
    implicitHeight: 104

    Rectangle {
      id: pill
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: 20
      width: Math.min(parent.width - 32, 132)
      height: 34
      radius: height / 2
      color: Util.alpha(Colors.background, 0.96)
      border.width: 1
      border.color: Util.alpha(Colors.accent, 0.36)
      opacity: root.active ? 1 : 0

      Behavior on opacity {
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
      }

      Row {
        anchors.centerIn: parent
        spacing: 2
        height: 28

        Repeater {
          model: 21

          Rectangle {
            required property int index
            property int selectedHeight: (index * 3 + 1) % root.heightChoices.length
            width: 3
            radius: height / 2
            y: (parent.height - height) / 2
            color: Colors.foreground
            opacity: root.listening ? 0.96 : 0.68
            height: root.heightChoices[Math.min(selectedHeight, root.volumeLimit - 1)]

            Timer {
              interval: 465 + Math.random() * 410
              running: root.active
              repeat: true
              onTriggered: {
                var next = Math.floor(Math.random() * root.heightChoices.length)
                if (next === parent.selectedHeight)
                  next = (next + 1) % root.heightChoices.length
                parent.selectedHeight = next
                interval = 465 + Math.random() * 410
                restart()
              }
            }

            Behavior on height {
              NumberAnimation { duration: 320; easing.type: Easing.InOutSine }
            }

          }
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/themes/clouds/walker.css
put 644 /usr/share/eshos/themes/clouds/walker.css <<'ESHOS_FILE'
@define-color selected-text #9ba4bb;
@define-color text #d0cbb2;
@define-color base #080e15;
@define-color border #9ba4bb66;
@define-color foreground #d0cbb2;
@define-color background #080e15;
@define-color hover #21262c;
@define-color accent #9ba4bb;

window {
  background: transparent;
  border-radius: 10px;
}

window .box-wrapper {
  background: alpha(@background, 0.5);
  color: @text;
  border: 1px solid @border;
  border-radius: 16px;
  padding: 8px;
  margin: 0;
}

window .search-container,
window .search {
  background: alpha(@hover, 0.3);
  color: @foreground;
  border: 1px solid alpha(@border, 0.5);
  border-radius: 10px;
  padding: 8px 12px;
  margin: 4px 3px;
  font-size: 14px;
  font-weight: 500;
}

window .search:focus {
  border-color: @border;
  outline: none;
}

window .bar,
window .scroll,
window .list {
  background: transparent;
  border: none;
  border-radius: 0;
  padding: 0;
}

window child {
  background: transparent;
  color: @text;
  border: none;
  border-radius: 10px;
  padding: 0px;
  transition: all 0.2s ease;
}

window child:selected,
window child:focus,
window child:checked {
  background: @hover;
  color: @selected-text;
  font-weight: 600;
}

window child:active {
  background: @hover;
  color: @selected-text;
  transform: scale(0.98);
}

window .item-box .title {
  color: @foreground;
  font-weight: 500;
  font-size: 12px;
}

window child:selected .title,
window child:focus .title,
window child:checked .title,
window child:active .title {
  color: @selected-text;
  font-weight: 600;
}

window .item-box .subtitle {
  color: alpha(@border, 0.7);
  font-size: 11px;
}

window child:selected .subtitle,
window child:focus .subtitle,
window child:checked .subtitle,
window child:active .subtitle {
  color: @text;
}

window .item-box .icon {
  margin-right: 12px;
  -gtk-icon-size: 20px;
}
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-snapshot-restore /usr/bin/eshos-snapshot-restore
