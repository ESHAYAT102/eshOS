import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick.Layouts
import "../controls"

ColumnLayout {
  id: page
  required property var view
  readonly property var controls: view.deviceControls
  readonly property bool shown: visible && view.active
  property string chargeState: ""
  property bool profilesAvailable: false
  property string error: ""
  visible: view.currentPage === "Power & Battery"
  Layout.fillWidth: true
  spacing: 20

  onShownChanged: if (shown) {
    profileCheck.running = true
    if (controls.hasBattery) readCharge.running = true
  }

  Process {
    id: profileCheck
    command: ["powerprofilesctl", "get"]
    onExited: function(code) { page.profilesAvailable = code === 0 }
  }
  Process {
    id: readCharge
    command: ["eshos-battery-limit", "status"]
    stdout: StdioCollector { onStreamFinished: page.chargeState = text.trim() }
  }
  Process {
    id: applyPower
    onExited: function(code) {
      page.error = code === 0 ? "" : "Couldn’t apply the power setting."
      if (page.controls.hasBattery) readCharge.running = true
    }
  }
  function apply(command) {
    if (applyPower.running) return
    error = ""
    applyPower.command = command
    applyPower.running = true
  }

  SettingsGroup {
    view: page.view
    visible: page.profilesAvailable || page.controls.hasBattery
    title: "Power and charging"
    footer: page.error
    SettingsRow {
      view: page.view
      visible: page.profilesAvailable
      label: "Power profile"
      icon: "󰾆"
      last: !page.controls.hasBattery
      SettingsPopUp {
        view: page.view
        enabled: !applyPower.running
        options: page.controls.profileNames.filter(function(name) {
          return name !== "performance" || PowerProfiles.hasPerformanceProfile
        }).map(function(name) { return { label: page.controls.profileLabels[name], value: name } })
        value: page.controls.profileName
        onPicked: function(name) { page.apply(["eshos-powerprofiles-set", "autodetect", name]) }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.controls.hasBattery
      label: "Battery level"
      icon: "󰁹"
      detail: page.controls.batteryPercent + "%" + (page.controls.charging ? " · On AC power" : "")
      last: !chargeLimit.visible
    }
    SettingsRow {
      id: chargeLimit
      view: page.view
      visible: page.controls.hasBattery && page.chargeState !== "" && page.chargeState !== "unsupported"
      label: "Charge limit"
      detail: page.chargeState === "once" ? "Charging to 100% once" : "Limit charging on supported hardware"
      icon: "󰂄"
      last: true
      SettingsPopUp {
        view: page.view
        enabled: !applyPower.running && !readCharge.running
        options: [
          { label: "Limit charging", value: "on" },
          { label: "Charge to 100% once", value: "once" },
          { label: "Allow full charging", value: "off" }
        ]
        value: page.chargeState === "mixed" ? "on" : page.chargeState
        onPicked: function(mode) { page.apply(["eshos-battery-limit", mode]) }
      }
    }
  }
}
