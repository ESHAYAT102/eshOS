import QtQuick
import Quickshell.Networking

// Wi-Fi networks, strongest first, with the password asked in place. Already
// online (a cable, a saved network), there is nothing to do.
Step {
  id: step
  readonly property bool online: !!setup && setup.isDone("internet")
  readonly property var device: {
    var devices = Networking.devices ? Networking.devices.values : []
    for (var i = 0; i < devices.length; i++) if (devices[i] && devices[i].type === DeviceType.Wifi) return devices[i]
    return null
  }
  readonly property var networks: {
    var all = device && device.networks ? device.networks.values.slice() : []
    return all.filter(function(n) { return n && n.name }).sort(function(a, b) {
      return (b.connected ? 1 : 0) - (a.connected ? 1 : 0) || b.signalStrength - a.signalStrength
    })
  }
  property int selected: 0
  property string asking: ""
  property var attempt: null
  property string failure: ""
  readonly property var chosen: networks[Math.min(selected, networks.length - 1)] || null

  function secured(network) { return network.security !== WifiSecurityType.Open && network.security !== WifiSecurityType.Owe }

  primary: online ? "Continue" : asking ? "Join" : "Connect"
  ready: online || (asking ? password.text !== "" : !!chosen)
  function activate() {
    if (online) { setup.forward(); return }
    if (!chosen) return
    failure = ""
    if (asking) {
      var name = asking
      for (var i = 0; i < networks.length; i++) if (networks[i].name === name) {
        attempt = networks[i]
        networks[i].connectWithPsk(password.text)
      }
      asking = ""
      password.clear()
    } else if (!chosen.known && secured(chosen)) {
      asking = chosen.name
      Qt.callLater(password.take)
    } else {
      attempt = chosen
      chosen.connect()
    }
  }
  function takeFocus() { if (!asking) return false; password.take(); return true }
  function key(event) {
    if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) { selected = Math.min(networks.length - 1, selected + 1) }
    else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) { selected = Math.max(0, selected - 1) }
    else return false
    list.positionViewAtIndex(selected, ListView.Contain)
    return true
  }

  Connections {
    target: step.attempt
    function onConnectionFailed(reason) {
      step.failure = reason === ConnectionFailReason.NoSecrets || reason === ConnectionFailReason.WifiAuthTimeout
        ? "Wrong password." : "Could not connect."
    }
  }
  Binding {
    when: !!step.device
    target: step.device
    property: "scannerEnabled"
    value: !step.online && !!step.view_ && step.view_.active
    restoreMode: Binding.RestoreNone
  }

  ListView {
    id: list
    anchors.horizontalCenter: parent.horizontalCenter
    width: 420
    height: Math.min(4, step.networks.length) * 40
    visible: !step.online && !step.asking && step.networks.length > 0
    clip: true
    model: step.networks
    boundsBehavior: Flickable.StopAtBounds
    delegate: Rectangle {
      id: row
      required property var modelData
      required property int index
      width: list.width
      height: 40
      radius: 12
      color: index === step.selected ? step.theme.fill("raised") : "transparent"
      Text {
        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.right: marks.left
        anchors.verticalCenter: parent.verticalCenter
        text: row.modelData.name
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: step.theme.text
        font.family: step.theme.textFontFamily
        font.pixelSize: step.theme.size.body
      }
      Text {
        id: marks
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        text: (step.secured(row.modelData) ? "󰌾  " : "")
          + ["󰤯", "󰤟", "󰤢", "󰤥", "󰤨"][Math.max(0, Math.min(4, Math.ceil(row.modelData.signalStrength * 4)))]
        color: step.theme.muted
        font.family: step.theme.fontFamily
        font.pixelSize: step.theme.size.title3
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: { step.selected = row.index; step.activate() }
      }
    }
  }

  Field {
    id: password
    view_: step.view_
    visible: !step.online && step.asking !== ""
    secret: true
    placeholder: "Password for " + step.asking
    onSubmitted: step.activate()
  }

  Note {
    theme: step.theme
    bad: step.failure !== ""
    text: step.online ? "You're online." : step.failure !== "" ? step.failure
      : step.attempt && step.attempt.stateChanging ? "Connecting…"
      : !step.device ? "No Wi-Fi adapter found. Plug in a network cable."
      : step.networks.length === 0 ? "Looking for networks…" : ""
  }
}
