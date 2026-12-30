import QtQuick
import Quickshell.Io
import "../../components"

// Every agent session, this computer's and those sent here: choosing one goes
// to its window. A question OpenCode is waiting on lists its answers under it.
ListPicker {
  id: center
  required property var agents
  placeholder: "Search agents"
  emptyText: "No agents are working"
  rowHeight: 48
  visibleRows: 8

  readonly property var names: ({ codex: "Codex", opencode: "OpenCode" })
  readonly property var states: ({ asking: "Waiting for you", tool: "Running a step", thinking: "Thinking", done: "Done" })

  items: {
    var q = query.trim().toLowerCase()
    var out = []
    var list = agents.sessions
    for (var i = 0; i < list.length; i++) {
      var s = list[i]
      var agent = names[s.agent] || "Claude Code"
      var label = s.title || agent
      var detail = [agent, s.machine || "This computer", states[s.state] || s.state].join("  ·  ")
      if (q && (label + " " + detail).toLowerCase().indexOf(q) < 0) continue
      out.push({ label: label, detail: s.ask ? detail + "  ·  " + s.ask.title : detail, session: s })
      var options = s.ask && (!s.machine || s.answers) ? s.ask.options : []
      for (var j = 0; j < options.length; j++)
        out.push({ label: "↳  " + options[j].label, detail: s.ask.title, session: s, option: options[j] })
    }
    return out
  }

  onChosen: function(entry) {
    if (act.running) return
    var s = entry.session
    if (entry.option) {
      act.command = ["python3", agents.localPath("agent_center.py"), "answer", s.machine || "", s.id,
        s.ask.id, JSON.stringify(entry.option.value)]
      act.done = "Answer sent"
    } else if (s.machine) {
      host.showFeedback("That agent is on " + s.machine, 2200, "system")
      return
    } else {
      act.command = ["python3", agents.localPath("agent_center.py"), "focus", s.agent || "claude", s.id, s.title || ""]
      act.done = ""
    }
    host.view = "rest"
    act.running = true
  }

  Process {
    id: act
    property string done: ""
    stderr: StdioCollector { id: failure; waitForEnd: true }
    onExited: function(code) {
      var text = code === 0 ? done : String(failure.text).trim().split("\n").pop()
      if (text) center.host.showFeedback(text, 2600, "system")
    }
  }

  row: Component {
    Item {
      property var entry: ({})
      property bool selected: false
      Column {
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text {
          width: parent.width
          text: String(entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: center.host.theme.text
          font.family: center.host.theme.textFontFamily
          font.pixelSize: center.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          text: String(entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: entry.session && entry.session.state === "asking" ? center.host.theme.system.orange : center.host.theme.muted
          font.family: center.host.theme.textFontFamily
          font.pixelSize: center.host.theme.size.subheadline
        }
      }
    }
  }
}
