import QtQuick
import "../controls"

SettingsGroup {
  id: page
  readonly property var controls: view.deviceControls
  visible: view.currentPage === "Bluetooth"
  title: "Bluetooth"
  footer: controls.btAdapter ? "" : "No Bluetooth adapter available."

  SettingsRow {
    view: page.view
    visible: !!page.controls.btAdapter
    label: "Bluetooth"
    icon: "󰂯"
    SettingsSwitch {
      view: page.view
      checked: !!(page.controls.btAdapter && page.controls.btAdapter.enabled)
      onToggled: function(enabled) { page.controls.setBluetooth(enabled) }
    }
  }
  SettingsRow {
    view: page.view
    visible: !!page.controls.btAdapter
    label: "Devices"
    icon: "󰋋"
    last: true
    SettingsButton {
      view: page.view
      label: "Manage ›"
      onClicked: page.view.host.view = "bluetooth"
    }
  }
}
