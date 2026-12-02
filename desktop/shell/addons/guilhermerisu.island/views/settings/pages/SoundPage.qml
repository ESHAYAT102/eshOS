import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import "../controls"
import "../../../addons/displays" as DisplayControls

ColumnLayout {
  id: page
  required property var view
  readonly property var controls: view.deviceControls
  visible: view.currentPage === "Sound"
  Layout.fillWidth: true
  spacing: 20

  PwObjectTracker { objects: page.visible && page.view.active && page.controls.sink ? [page.controls.sink] : [] }

  Repeater {
    model: ["Output", "Input"]
    delegate: SettingsGroup {
      id: sound
      required property string modelData
      readonly property bool output: modelData === "Output"
      readonly property var node: output ? page.controls.sink : page.controls.microphoneSource
      readonly property var devices: output ? page.controls.outputs : page.controls.inputs
      readonly property bool ready: !!(node && node.audio && node.ready)
      view: page.view
      title: modelData
      footer: ready ? "" : "No audio device available."

      SettingsRow {
        view: page.view
        visible: sound.devices.length > 0 && sound.ready
        label: sound.output ? "Speakers" : "Microphone"
        icon: sound.output ? "󰓃" : "󰍬"
        SettingsPopUp {
          view: page.view
          options: sound.devices.map(function(device) {
            var name = device.description || device.nickname || device.name || "Audio device"
            return { label: name, short: name.length > 24 ? name.slice(0, 23) + "…" : name, value: device.id }
          })
          value: sound.node ? sound.node.id : -1
          onPicked: function(id) {
            var device = sound.devices.find(function(candidate) { return candidate.id === id })
            if (!device) return
            if (sound.output) Pipewire.preferredDefaultAudioSink = device
            else Pipewire.preferredDefaultAudioSource = device
          }
        }
      }
      SettingsRow {
        view: page.view
        visible: sound.ready
        label: "Volume"
        detail: sound.ready ? Math.round(sound.node.audio.volume * 100) + "%" : ""
        icon: "󰕾"
        DisplayControls.PaneSlider {
          view: page.view
          width: page.view.controlWidth
          height: implicitHeight
          value: sound.ready ? sound.node.audio.volume : 0
          onMoved: function(level) { if (sound.ready) sound.node.audio.volume = level }
        }
      }
      SettingsRow {
        view: page.view
        visible: sound.ready
        label: "Mute"
        icon: "󰖁"
        last: true
        SettingsSwitch {
          view: page.view
          checked: sound.ready && sound.node.audio.muted
          onToggled: function(muted) { if (sound.ready) sound.node.audio.muted = muted }
        }
      }
    }
  }
}
