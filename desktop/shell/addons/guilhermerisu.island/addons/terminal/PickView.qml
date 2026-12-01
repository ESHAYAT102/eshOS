import QtQuick
import Quickshell.Io
import "../../components"
import "TerminalLogic.js" as Logic

// A list to pick from, in place of fzf: search on top, the matches on the left,
// and what's known about the highlighted one on the right (for packages, a card
// made from pacman's listing).
// ↑/↓ move, Tab ticks (where several can be picked), Enter confirms, Esc
// clears the search or cancels.
Item {
  id: pick
  required property var view_
  readonly property var host: view_.host
  readonly property var theme: view_.theme
  readonly property var terminal: view_.terminal
  readonly property var request: view_.request || ({})
  readonly property bool multi: !!request.multi
  readonly property bool removing: /remove|delete|uninstall/i.test(terminal.title)
  readonly property bool installing: /install/i.test(terminal.title) && !removing

  property var all: []
  property var lower: []
  property bool loaded: false
  property var matches: ({ items: [], total: 0 })
  readonly property var shown: matches.items
  property var ticked: []
  readonly property string current: shown[list.currentIndex] || ""
  // A search that found nothing can be taken elsewhere (see notch-bin/fzf).
  readonly property bool offerElsewhere: !!request.empty && loaded && !shown.length && search.text.trim() !== ""

  implicitHeight: view_.roomy

  function takeFocus() { search.focusInput() }

  function filter() {
    matches = Logic.filterItems(all, lower, search.text, 300)
    list.currentIndex = 0
    list.positionViewAtBeginning()
  }
  function isTicked(item) { return ticked.indexOf(item) !== -1 }
  function tick(item) {
    if (!item || !multi) return
    var next = ticked.slice(), at = next.indexOf(item)
    if (at === -1) next.push(item)
    else next.splice(at, 1)
    ticked = next
  }
  function elsewhere() { terminal.reply("empty", [search.text.trim()]) }
  function confirm() {
    // Typing is filtered a moment later: judge what has been typed so far.
    if (filterSoon.running) { filterSoon.stop(); filter() }
    if (offerElsewhere && !ticked.length) { elsewhere(); return }
    var values = ticked.length ? ticked : current ? [current] : []
    if (values.length) terminal.reply("ok", values)
  }

  Process {
    running: true
    command: ["cat", "--", pick.request.items || "/dev/null"]
    stdout: StdioCollector {
      onStreamFinished: {
        var items = text.split("\n")
        if (items.length && items[items.length - 1] === "") items.pop()
        pick.all = items
        pick.lower = items.map(function(s) { return s.toLowerCase() })
        pick.loaded = true
        if (pick.request.query) search.fill(pick.request.query)
        pick.filter()
      }
    }
  }
  Timer { id: filterSoon; interval: 60; onTriggered: pick.filter() }

  // ---------- details of the highlighted item ----------

  property string preview: ""
  property string previewFor: ""
  property bool showBuild: false
  readonly property bool hasBuild: !!request.alternate
  readonly property var fields: showBuild ? null : Logic.parseInfo(preview)
  onCurrentChanged: { showBuild = false; previewSoon.restart() }
  onShowBuildChanged: previewSoon.restart()
  Timer { id: previewSoon; interval: 140; onTriggered: pick.fetch() }
  function fetch() {
    var template = showBuild ? request.alternate : request.preview
    if (!template || !current) { preview = ""; previewFor = ""; return }
    // A Process ignores a new command while it runs: ask again when it ends.
    if (previewer.running) { previewer.running = false; previewSoon.restart(); return }
    previewer.item = current
    previewer.command = ["bash", "-c", Logic.previewCommand(template, current, search.text, request.delimiter || "")]
    previewer.running = true
  }
  Process {
    id: previewer
    property string item: ""
    stdout: StdioCollector {
      onStreamFinished: {
        if (previewer.item !== pick.current) return
        pick.preview = Logic.cleanLog(text).join("\n")
        pick.previewFor = previewer.item
        details.contentY = 0
      }
    }
  }

  // ---------- layout ----------

  SearchField {
    id: search
    host: pick.host
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    placeholder: !pick.loaded ? "Loading…" : "Search " + pick.all.length.toLocaleString(Qt.locale(), "f", 0)
      + (pick.installing || pick.removing ? " packages" : " items")
    onTextChanged: filterSoon.restart()
    onKeyPressed: function(event) {
      var page = Math.max(1, Math.floor(list.height / 34) - 1)
      if (event.key === Qt.Key_Down) { list.currentIndex = Math.min(pick.shown.length - 1, list.currentIndex + 1); event.accepted = true }
      else if (event.key === Qt.Key_Up) { list.currentIndex = Math.max(0, list.currentIndex - 1); event.accepted = true }
      else if (event.key === Qt.Key_PageDown) { list.currentIndex = Math.min(pick.shown.length - 1, list.currentIndex + page); event.accepted = true }
      else if (event.key === Qt.Key_PageUp) { list.currentIndex = Math.max(0, list.currentIndex - page); event.accepted = true }
      else if (event.key === Qt.Key_Tab) {
        pick.tick(pick.current)
        if (pick.multi) list.currentIndex = Math.min(pick.shown.length - 1, list.currentIndex + 1)
        event.accepted = true
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { pick.confirm(); event.accepted = true }
      else if (event.key === Qt.Key_Escape) {
        if (search.text !== "") search.clear()
        else pick.terminal.reply("cancel")
        event.accepted = true
      }
    }
  }

  ListView {
    id: list
    anchors.left: parent.left
    anchors.top: search.bottom
    anchors.topMargin: 10
    anchors.bottom: footer.top
    anchors.bottomMargin: 10
    width: pick.request.preview ? 292 : parent.width
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: pick.shown
    highlightMoveDuration: 0
    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
    delegate: Rectangle {
      id: row
      required property string modelData
      required property int index
      readonly property bool selected: ListView.isCurrentItem
      readonly property bool checked: pick.ticked.indexOf(modelData) !== -1
      width: list.width
      height: 34
      radius: pick.theme.radii.medium
      color: selected ? pick.theme.fill("raised") : rowMouse.containsMouse ? pick.theme.fill("quiet") : "transparent"
      MouseArea {
        id: rowMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { list.currentIndex = row.index; search.focusInput() }
        onDoubleClicked: { list.currentIndex = row.index; pick.confirm() }
      }
      Rectangle {
        id: box
        visible: pick.multi
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: 17; height: 17; radius: 8.5
        color: row.checked ? (pick.removing ? pick.theme.system.red : pick.theme.accent) : "transparent"
        border.width: row.checked ? 0 : 1.5
        border.color: pick.theme.fill("stronger")
        Text {
          anchors.centerIn: parent
          visible: row.checked
          text: "󰄬"
          color: pick.theme.luminance(box.color) > 0.45 ? "#111111" : "#ffffff"
          font.family: pick.theme.fontFamily
          font.pixelSize: 12
        }
        MouseArea {
          anchors.fill: parent
          anchors.margins: -7
          cursorShape: Qt.PointingHandCursor
          onClicked: { list.currentIndex = row.index; pick.tick(row.modelData); search.focusInput() }
        }
      }
      Text {
        anchors.left: pick.multi ? box.right : parent.left
        anchors.leftMargin: 10
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: row.modelData
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: pick.theme.text
        font.family: pick.theme.textFontFamily
        font.pixelSize: pick.theme.size.body
        font.weight: row.selected ? Font.DemiBold : Font.Normal
      }
    }
    Column {
      anchors.centerIn: parent
      visible: pick.loaded && !pick.shown.length
      spacing: 12
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: "Nothing matches"
        color: pick.theme.muted
        font.family: pick.theme.textFontFamily
        font.pixelSize: pick.theme.size.body
      }
      PanelButton {
        anchors.horizontalCenter: parent.horizontalCenter
        visible: pick.offerElsewhere
        theme: pick.theme
        primary: true
        label: pick.request.empty || ""
        onClicked: pick.elsewhere()
      }
    }
  }
  OverlayScrollbar { flickable: list; parent: list; theme: pick.theme }

  Rectangle {
    id: card
    visible: !!pick.request.preview
    anchors.left: list.right
    anchors.leftMargin: 12
    anchors.right: parent.right
    anchors.top: list.top
    anchors.bottom: list.bottom
    radius: pick.theme.radii.card
    color: pick.theme.fill("quiet")
    border.width: 1
    border.color: pick.theme.hairline

    Flickable {
      id: details
      anchors.fill: parent
      anchors.margins: 16
      clip: true
      contentWidth: width
      contentHeight: content.implicitHeight
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: content
        width: details.width
        spacing: 12
        visible: pick.previewFor === pick.current && pick.preview !== ""

        // A package: its name, version, where it is from and what it is.
        Column {
          width: parent.width
          spacing: 8
          visible: !!pick.fields
          Text {
            width: parent.width
            text: Logic.field(pick.fields, "Name") || pick.current
            wrapMode: Text.Wrap
            color: pick.theme.text
            font.family: pick.theme.textFontFamily
            font.pixelSize: pick.theme.size.title3 + 5
            font.weight: Font.Bold
          }
          Flow {
            width: parent.width
            spacing: 6
            Repeater {
              model: [
                { text: Logic.field(pick.fields, "Repository"), tint: true },
                { text: Logic.field(pick.fields, "Version"), tint: false },
                { text: Logic.field(pick.fields, "Votes") ? "▲ " + Logic.field(pick.fields, "Votes") : "", tint: false },
                { text: Logic.field(pick.fields, "Out-of-date") && Logic.field(pick.fields, "Out-of-date") !== "No" ? "Out of date" : "", tint: false, bad: true },
                { text: Logic.field(pick.fields, "Install Reason") === "Explicitly installed" ? "Installed by you" : "", tint: false }
              ].filter(function(c) { return c.text !== "" })
              delegate: Rectangle {
                required property var modelData
                width: chip.implicitWidth + 18
                height: 22
                radius: 11
                color: modelData.bad ? Qt.rgba(1, 0.27, 0.23, 0.22) : modelData.tint ? pick.theme.accentFill("soft") : pick.theme.fill("raised")
                Text {
                  id: chip
                  anchors.centerIn: parent
                  text: parent.modelData.text
                  color: parent.modelData.bad ? pick.theme.system.red : parent.modelData.tint ? pick.theme.accent : pick.theme.text
                  font.family: pick.theme.textFontFamily
                  font.pixelSize: pick.theme.size.subheadline
                  font.weight: Font.Medium
                }
              }
            }
          }
          Text {
            width: parent.width
            text: Logic.field(pick.fields, "Description")
            wrapMode: Text.Wrap
            color: pick.theme.text
            font.family: pick.theme.textFontFamily
            font.pixelSize: pick.theme.size.body + 1
          }
        }

        Rectangle { width: parent.width; height: 1; color: pick.theme.hairline; visible: !!pick.fields }

        Repeater {
          model: !pick.fields ? [] : [
            ["Download Size", "Download"], ["Installed Size", "Size"], ["URL", "Website"], ["Licenses", "License"],
            ["Maintainer", "Maintainer"], ["Popularity", "Popularity"], ["Last Modified", "Updated"],
            ["Build Date", "Built"], ["Install Date", "Installed"], ["Depends On", "Needs"],
            ["Optional Deps", "Optional"], ["Required By", "Needed by"], ["Conflicts With", "Conflicts"],
            ["Provides", "Provides"], ["Make Deps", "To build"]
          ].map(function(p) {
            var value = Logic.field(pick.fields, p[0])
            if (p[0] !== "Optional Deps") value = value.replace(/\n/g, " ").replace(/\s{2,}/g, ", ")
            return { label: p[1], value: value, link: p[0] === "URL" }
          }).filter(function(r) { return r.value !== "" })
          delegate: Row {
            id: fact
            required property var modelData
            width: content.width
            spacing: 10
            Text {
              width: 92
              text: fact.modelData.label
              color: pick.theme.muted
              font.family: pick.theme.textFontFamily
              font.pixelSize: pick.theme.size.callout
            }
            Text {
              width: fact.width - 102
              text: fact.modelData.value
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              maximumLineCount: 8
              elide: Text.ElideRight
              color: fact.modelData.link ? pick.theme.accent : pick.theme.text
              font.family: pick.theme.textFontFamily
              font.pixelSize: pick.theme.size.callout
              MouseArea {
                anchors.fill: parent
                enabled: fact.modelData.link
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: Qt.openUrlExternally(fact.modelData.value)
              }
            }
          }
        }

        // Anything else (a PKGBUILD, another command's preview) as it is.
        Text {
          width: parent.width
          visible: !pick.fields
          text: pick.preview
          textFormat: Text.PlainText
          wrapMode: Text.WrapAnywhere
          color: pick.theme.text
          font.family: "JetBrainsMono Nerd Font"
          font.pixelSize: pick.theme.size.subheadline
        }
      }
    }
    OverlayScrollbar { flickable: details; parent: details; theme: pick.theme }
    Text {
      anchors.centerIn: parent
      visible: pick.current !== "" && pick.previewFor !== pick.current
      text: "Loading details…"
      color: pick.theme.muted
      font.family: pick.theme.textFontFamily
      font.pixelSize: pick.theme.size.callout
    }
  }

  Item {
    id: footer
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: 32
    Text {
      anchors.left: parent.left
      anchors.leftMargin: 4
      anchors.right: buttons.left
      anchors.rightMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      elide: Text.ElideRight
      text: pick.ticked.length ? pick.ticked.length + " selected: " + pick.ticked.join(", ")
        : pick.multi ? "Tab selects several · Enter confirms" : "Enter confirms"
      color: pick.ticked.length ? pick.theme.text : pick.theme.muted
      font.family: pick.theme.textFontFamily
      font.pixelSize: pick.theme.size.callout
    }
    Row {
      id: buttons
      anchors.right: parent.right
      spacing: 8
      PanelButton {
        theme: pick.theme
        visible: pick.hasBuild
        label: pick.showBuild ? "Details" : "PKGBUILD"
        onClicked: { pick.showBuild = !pick.showBuild; search.focusInput() }
      }
      PanelButton { theme: pick.theme; label: "Cancel"; onClicked: pick.terminal.reply("cancel") }
      PanelButton {
        theme: pick.theme
        primary: !pick.removing
        destructive: pick.removing
        enabled: pick.current !== "" || pick.ticked.length > 0
        label: (pick.removing ? "Remove" : pick.installing ? "Install" : "Choose")
          + (pick.ticked.length > 1 ? " " + pick.ticked.length : "")
        onClicked: pick.confirm()
      }
    }
  }
}
