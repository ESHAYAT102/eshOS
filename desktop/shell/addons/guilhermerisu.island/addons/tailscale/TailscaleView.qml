import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"
import "file:///usr/share/eshos/shell/plugins/panels/tailscale/Model.js" as Tailnet

// Your tailnet: every device with its name, IP, system and whether it is
// online. Enter or a click copies the device's IP, → copies its MagicDNS
// name. Type to filter by name, IP or system. Refreshes while open.
ListPicker {
  id: ts
  property bool taildrop: false
  property bool sharing: false
  placeholder: taildrop ? "Taildrop · Search your devices" : "Search devices · Ctrl+S send clipboard · Ctrl+G get"
  emptyText: statusError !== "" ? statusError : !loaded ? "Asking Tailscale…"
    : taildrop && !sharing ? "File sharing is off on this tailnet"
    : taildrop && !query ? "No eligible devices online" : "No devices match"
  rowHeight: 52
  visibleRows: 7
  items: rows
  onChosen: function(entry) { if (taildrop) sendFiles(entry); else copy(entry, false) }
  onKeyFilter: function(event) {
    if (taildrop) return
    if (event.modifiers === Qt.ControlModifier && selected && (event.key === Qt.Key_S || event.key === Qt.Key_G)) {
      event.accepted = true
      transfer(selected, event.key === Qt.Key_S ? "send" : "fetch")
      return
    }
    if (event.key === Qt.Key_Right && query === "" && selected) { copy(selected, true); event.accepted = true }
  }
  function sendFiles(entry) {
    if (!entry || !entry.canSend) return
    Quickshell.execDetached(["eshos-tailscale-send", entry.ip])
    host.view = "rest"
  }
  onActiveChanged: { if (active) refresh() }

  property var devices: []
  property bool loaded: false
  property string statusError: ""

  Timer { interval: 5000; repeat: true; running: ts.active; onTriggered: ts.refresh() }
  Process {
    id: statusProc
    command: ["tailscale", "status", "--json"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: ts.parse(text) }
    stderr: StdioCollector { id: statusErr; waitForEnd: true }
  }
  function refresh() { if (!statusProc.running) statusProc.running = true }

  function ago(iso) {
    var t = Date.parse(iso)
    if (!t || t < 86400000) return ""
    var s = Math.max(0, (Date.now() - t) / 1000)
    if (s < 90) return "just now"
    if (s < 5400) return Math.round(s / 60) + "m ago"
    if (s < 129600) return Math.round(s / 3600) + "h ago"
    return Math.round(s / 86400) + "d ago"
  }
  function parse(raw) {
    var data
    try { data = JSON.parse(raw) } catch (e) {
      statusError = String(statusErr.text || "").trim() || "Tailscale isn't running"
      devices = []; loaded = true; return
    }
    if (data.BackendState && data.BackendState !== "Running") {
      statusError = "Tailscale is " + String(data.BackendState).toLowerCase()
      devices = []; loaded = true; return
    }
    statusError = ""
    sharing = Tailnet.hasFileSharing(data.Self)
    var list = []
    function add(p, self) {
      var ips = p.TailscaleIPs || []
      var v4 = ips.filter(function(a) { return a.indexOf(":") < 0 })[0] || ips[0] || ""
      var dns = String(p.DNSName || "").replace(/\.$/, "")
      list.push({ name: String(p.HostName || dns), dns: dns, ip: v4, ips: ips, os: String(p.OS || ""),
        canSend: !self && !!v4 && !!p.Online && ts.sharing && Tailnet.isTaildropTarget(p, data.Self.UserID),
        online: !!p.Online || self, self: self, exit: !!p.ExitNode, seen: ago(p.LastSeen) })
    }
    if (data.Self) add(data.Self, true)
    var peers = data.Peer || {}
    Object.keys(peers).forEach(function(k) { add(peers[k], false) })
    list.sort(function(a, b) {
      if (a.self !== b.self) return a.self ? -1 : 1
      if (a.online !== b.online) return a.online ? -1 : 1
      return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
    })
    devices = list
    loaded = true
  }

  readonly property var rows: {
    var q = query.trim().toLowerCase()
    return devices.filter(function(d) {
      if (ts.taildrop && !d.canSend) return false
      return !q || (d.name + " " + d.dns + " " + d.ip + " " + d.os).toLowerCase().indexOf(q) >= 0
    }).map(function(d) {
      var detail = d.ip + "  ·  " + d.os + (d.self ? "  ·  this device" : d.online ? "" : (d.seen ? "  ·  seen " + d.seen : "  ·  offline"))
      if (d.exit) detail += "  ·  exit node"
      return { key: d.dns || d.name, label: d.name, detail: detail, online: d.online, ip: d.ip, dns: d.dns, self: d.self, canSend: d.canSend }
    })
  }

  Process { id: copier }
  property string transferResult: ""
  function transfer(row, mode) {
    if (!row.online || row.self || clip.running) return
    transferResult = mode === "send" ? "Clipboard sent to " : "Clipboard copied from "
    transferResult += row.label
    clip.command = ["eshos-universal-clipboard", mode, row.ip]
    clip.running = true
  }
  Process {
    id: clip
    onExited: function(code) {
      if (!ts.active) return
      ts.host.view = "rest"
      ts.host.showFeedback(code === 0 ? ts.transferResult : "Transfer failed · check SSH and clipboard", 2800, "system")
    }
  }
  function copy(row, name) {
    if (!row) return
    var value = name ? row.dns : row.ip
    if (!value) return
    copier.command = ["bash", "-c", "printf '%s' \"$1\" | wl-copy", "--", value]
    copier.startDetached()
    host.view = "rest"
    host.showFeedback("Copied " + value, 1800, "system")
  }

  row: Component {
    Item {
      id: tsRow
      property var entry: ({})
      property bool selected: false
      function clickAt(x, y) {
        if (!send.visible || x < send.x) return false
        ts.sendFiles(entry)
        return true
      }
      Text {
        id: send
        visible: !!tsRow.entry.canSend
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: "Send files…"
        color: tsRow.selected ? ts.host.theme.text : ts.host.theme.secondary
        font.family: ts.host.theme.textFontFamily
        font.pixelSize: ts.host.theme.size.callout
        font.weight: Font.Medium
      }
      Rectangle {
        id: dot
        anchors.left: parent.left
        anchors.leftMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 10; height: 10; radius: 5
        color: tsRow.entry.online ? "#34c759" : ts.host.theme.muted
        opacity: tsRow.entry.online ? 1 : 0.5
      }
      Column {
        anchors.left: dot.right
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: send.visible ? send.width + 12 : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text {
          width: parent.width
          text: String(tsRow.entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: tsRow.entry.online ? ts.host.theme.text : ts.host.theme.muted
          font.family: ts.host.theme.textFontFamily
          font.pixelSize: ts.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          text: String(tsRow.entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: ts.host.theme.muted
          font.family: ts.host.theme.textFontFamily
          font.pixelSize: ts.host.theme.size.subheadline
        }
      }
    }
  }
}
