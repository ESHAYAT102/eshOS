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
