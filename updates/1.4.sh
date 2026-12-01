#!/usr/bin/bash
# eshOS 1.4
# - The island briefly shows the device name when you plug in or unplug a USB device. Restart to load the new island code.
set -euo pipefail

island=/usr/share/eshos/shell/addons/guilhermerisu.island

# Preserve any existing file at the new path unless it is this release's copy.
put() {
  local temp
  temp=$(mktemp "$island/services/.usb-monitor.XXXXXX")
  install -m "$1" /dev/stdin "$temp" || { rm -f "$temp"; return 1; }
  if ! ln -T "$temp" "$2" 2>/dev/null; then
    if [[ ! -e "$2" && ! -L "$2" ]]; then
      rm -f "$temp"
      return 1
    fi
    if [[ -L "$2" || ! -f "$2" ]] || ! cmp -s "$temp" "$2"; then
      rm -f "$temp"
      echo "Skipping the USB OSD because $2 already exists." >&2
      exit 0
    fi
  fi
  rm -f "$temp"
}

# source: desktop/shell/addons/guilhermerisu.island/services/UsbMonitor.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/services/UsbMonitor.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io

Process {
  id: monitor
  signal deviceStatusChanged(string message)
  property var connectedNames: ({})

  command: ["stdbuf", "-oL", "udevadm", "monitor", "--udev", "--subsystem-match=usb/usb_device", "--property"]
  running: true
  stdout: SplitParser {
    splitMarker: "\n\n"
    onRead: function(event) {
      // Composite devices also emit interface events. Show one OSD per device.
      const action = event.match(/^ACTION=(add|remove)$/m)
      if (!action || !/^DEVTYPE=usb_device$/m.test(event)) return
      const path = event.match(/^DEVPATH=(.+)$/m)
      const model = event.match(/^ID_MODEL_FROM_DATABASE=(.+)$/m) || event.match(/^ID_MODEL=(.+)$/m)
      let name = model ? model[1].replace(/_/g, " ").trim().slice(0, 96) : ""

      if (action[1] === "add") {
        if (path && name) monitor.connectedNames[path[1]] = name
        monitor.deviceStatusChanged(name ? qsTr("%1 connected").arg(name) : qsTr("USB device connected"))
      } else {
        // Removal events may omit metadata from the original add event.
        if (path) {
          name = monitor.connectedNames[path[1]] || name
          delete monitor.connectedNames[path[1]]
        }
        monitor.deviceStatusChanged(name ? qsTr("%1 disconnected").arg(name) : qsTr("USB device disconnected"))
      }
    }
  }
}
ESHOS_FILE

# Add only the USB hook to the installed island.
python3 - "$island/Island.qml" <<'ESHOS_PATCH'
import os
from pathlib import Path
import stat
import sys
import tempfile

path = Path(sys.argv[1])
if path.is_symlink() or not path.is_file():
    sys.exit("The shipped Island.qml is missing or is not a regular file.")

anchor = '  OsdBridge { id: osdBridge; host: root }\n'
hook = """  UsbMonitor {
    onDeviceStatusChanged: function(message) {
      root.showOsd(JSON.stringify({ icon: "󰕓", message: message, duration: 2400 }))
    }
  }
"""
source = path.read_text()
if anchor + hook in source:
    sys.exit(0)
if source.count(anchor) != 1 or "UsbMonitor {" in source:
    print("Skipping the USB OSD because Island.qml has an unexpected layout.", file=sys.stderr)
    sys.exit(0)

with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as output:
    pending = Path(output.name)
    try:
        os.fchmod(output.fileno(), stat.S_IMODE(path.stat().st_mode))
        output.write(source.replace(anchor, anchor + hook, 1))
        output.close()
        pending.replace(path)
    finally:
        pending.unlink(missing_ok=True)
ESHOS_PATCH
