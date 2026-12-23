import QtQuick
import Quickshell
import Quickshell.Io

// The contribution graph, in the theme's accent. Shows the last result at once
// and reads it again as the view opens. Hover a day for its count; Esc closes.
Item {
  id: view
  required property var host
  property bool active: false

  readonly property var theme: host.theme
  readonly property int gap: 3
  readonly property real cell: Math.max(4, Math.floor((width - 52 * gap) / 53))
  readonly property real gridWidth: 53 * cell + 52 * gap
  readonly property string script: Qt.resolvedUrl("contributions.py").toString().replace(/^(file|qs):(\/\/)?/, "")

  property var result: ({})
  property var hovered: null
  property bool waitingForGithub: false
  readonly property var weeks: result.weeks || []

  implicitHeight: content.implicitHeight

  onActiveChanged: {
    if (!active) return
    hovered = null
    cached.running = true
    fresh.running = true
    Qt.callLater(function() { view.forceActiveFocus() })
  }
  Component.onCompleted: if (active) activeChanged()
  Keys.onEscapePressed: host.view = "rest"

  function take(raw, keepOnError) {
    var data
    try { data = JSON.parse(raw) } catch (e) { return }
    if (data.weeks || (!keepOnError && data.error) || !result.weeks) result = data
  }
  Process {
    id: cached
    command: ["python3", view.script, "--cached"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!view.result.weeks) view.take(text, true) }
  }
  Process {
    id: fresh
    command: ["python3", view.script]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(text)
          view.waitingForGithub = !(data.sources || []).includes("GitHub")
        } catch (e) {}
        view.take(text, true)
      }
    }
  }
  Timer {
    interval: 15000
    repeat: true
    running: view.active && view.waitingForGithub
    onTriggered: if (!fresh.running) fresh.running = true
  }

  function shade(level) {
    if (level === 0) return theme.card
    return Qt.tint(theme.background, theme.withAlpha(theme.accent, [0.3, 0.52, 0.74, 1][level - 1]))
  }
  function monthLabel(index) {
    if (!weeks[index]) return ""
    var month = weeks[index][0].date.slice(5, 7)
    var previous = index > 0 ? weeks[index - 1][0].date.slice(5, 7) : ""
    // A month starting next week would run into this label.
    if (month === previous || (index === 0 && weeks[2] && weeks[2][0].date.slice(5, 7) !== month)) return ""
    return Qt.locale().monthName(Number(month) - 1, Locale.ShortFormat)
  }
  function summary() {
    if (hovered) {
      var date = new Date(hovered.date + "T12:00:00")
      return hovered.count + (hovered.count === 1 ? " contribution on " : " contributions on ") + Qt.locale().toString(date, "ddd, d MMM yyyy")
    }
    if (!result.weeks) return result.error || "Reading your contributions…"
    return Number(result.total).toLocaleString(Qt.locale(), "f", 0) + " contributions"
  }
  function accounts() {
    if (!result.sources) return ""
    var text = result.sources.join(" and ")
    if (result.missing && result.missing.length) text += "  ·  " + result.missing.join(", ") + " unavailable"
    return text
  }

  component Label: Text {
    color: view.theme.secondary
    textFormat: Text.PlainText
    font.family: view.theme.textFontFamily
    font.pixelSize: view.theme.size.footnote
  }

  Column {
    id: content
    anchors.horizontalCenter: parent.horizontalCenter
    width: view.gridWidth
    spacing: 8

    Item {
      width: parent.width
      height: months.implicitHeight
      Label { id: months; text: " " }
      Repeater {
        model: view.weeks.length
        Label {
          required property int index
          x: index * (view.cell + view.gap)
          text: view.monthLabel(index)
        }
      }
    }

    Row {
      spacing: view.gap
      height: 7 * view.cell + 6 * view.gap
      Repeater {
        model: 53
        Column {
          id: week
          required property int index
          readonly property var days: view.weeks[index] || []
          spacing: view.gap
          Repeater {
            model: 7
            Rectangle {
              required property int index
              readonly property var day: week.days[index] || null
              width: view.cell
              height: view.cell
              radius: 3
              color: view.shade(day ? day.level : 0)
              // Days still to come in this week.
              opacity: view.weeks.length && !day ? 0 : 1
              HoverHandler { onHoveredChanged: if (hovered) view.hovered = parent.day; else if (view.hovered === parent.day) view.hovered = null }
            }
          }
        }
      }
    }

    Item {
      width: parent.width
      height: sources.implicitHeight
      Label {
        width: parent.width - sources.width - 12
        elide: Text.ElideRight
        text: view.summary()
      }
      Label {
        id: sources
        anchors.right: parent.right
        text: view.accounts()
      }
    }
  }
}
