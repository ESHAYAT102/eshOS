import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../../components"
import "../../components/IconSource.js" as IconSource
// eshOS's own launcher ranking, so results match its menu exactly.
import "file:///usr/share/eshos/shell/services/AppSearch.js" as AppSearch
import "../../components/FuzzySearch.js" as FuzzySearch  // caelestia: fuzzy search

// Application launcher: the shared list view over the installed apps (icon
// tile and name). Search matches names, descriptions, and keywords. Uses the
// same app set as eshOS's launcher (desktop entries minus its hidden lists)
// and launches the same way. Enabled addons can add rows for the typed text
// (Ask AI's, see addons/Addon.qml): after the apps, or first when they say
// so or no app matches.
ListPicker {
  id: launcher
  placeholder: ["Search"].concat(host.addons.launcherHints).join(" or ")
  emptyText: "No apps match"
  items: {
    var text = query.trim()
    if (!text) return results
    var matches = fuzzyApps(text)
    var rows = host.addons.launcherRows(text)
    var first = rows.filter(function(row) { return row.first || !matches.length })
    var last = rows.filter(function(row) { return first.indexOf(row) === -1 })
    return shortcutRows(text).concat(first, matches, last)
  }
  onChosen: function(entry) { if (entry.addonRow) entry.run(); else launch(entry) }
  onActiveChanged: if (active) hiddenScan.running = true


  // urlShortcuts: name -> URL pairs from ~/.config/eshos/url-shortcuts.json
  property var urlShortcuts: ({})
  FileView {
    id: urlShortcutFile
    path: Quickshell.env("HOME") + "/.config/eshos/url-shortcuts.json"
    watchChanges: true
    printErrors: false
    onLoaded: { try { launcher.urlShortcuts = JSON.parse((typeof urlShortcutFile.text === "function" ? urlShortcutFile.text() : urlShortcutFile.__text)) } catch (e) { launcher.urlShortcuts = ({}) } }
    onLoadFailed: launcher.urlShortcuts = ({})
    onFileChanged: reload()
  }
  Process { id: urlOpener }
  function shortcutRows(q) {
    var needle = String(q || "").trim().toLowerCase()
    if (!needle) return []
    var found = []
    Object.keys(urlShortcuts).forEach(function(name) {
      var at = name.toLowerCase().indexOf(needle)
      if (at < 0) return
      var url = String(urlShortcuts[name])
      found.push({ rank: at === 0 ? 0 : 1, name: name, url: url })
    })
    found.sort(function(a, b) { return a.rank - b.rank || a.name.localeCompare(b.name) })
    return found.map(function(f) {
      return { addonRow: true, key: "url-" + f.name, label: f.name, detail: "Open " + f.url,
        glyph: "\udb80\udf37", tile: "#4f8ef7", ink: "#ffffff",
        run: function() {
          launcher.host.view = "rest"
          urlOpener.command = ["bash", "-lc", "sleep 0.15; xdg-open '" + f.url.replace(/'/g, "'\\''") + "'"]
          urlOpener.startDetached()
        } }
    })
  }

  function fuzzyApps(text) {
    var all = AppSearch.sortedEntries(DesktopEntries.applications.values || [], "",
      function(entry) { return !!hiddenIds[String(entry.id || "")] }).map(function(row) { return row.entry })
    var words = function(app) {
      var list = [AppSearch.entrySubtext(app), String(app.id || "")]
      try { if (app.keywords && typeof app.keywords.join === "function") list = list.concat(app.keywords) } catch (e) { }
      return list
    }
    var exact = results
    var found = ({})
    exact.forEach(function(app) { found[String(app.id)] = true })
    return FuzzySearch.fill(exact, all.filter(function(app) { return !found[String(app.id)] }), text, {
      strong: function(app) { return FuzzySearch.strong(text, AppSearch.entryName(app), words(app)) },
      name: function(app) { return AppSearch.entryName(app) },
      extras: words,
      result: function(app) { return app }
    })
  }

  // DesktopEntries changes when apps are installed or removed.
  property int appsRevision: 0
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { launcher.appsRevision++ }
  }
  readonly property var results: {
    appsRevision; hiddenIds
    var values = DesktopEntries.applications.values || []
    return AppSearch.sortedEntries(values, query, function(entry) { return !!hiddenIds[String(entry.id || "")] })
      .map(function(row) { return row.entry })
  }

  row: Component {
    Item {
      id: appRow
      property var entry: ({})
      property bool selected: false
      readonly property bool isAddon: !!(entry && entry.addonRow)

      ClippingRectangle {
        id: iconTile
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 36; height: 36; radius: 10
        // App icons carry their own shape; only glyphs sit on a tile.
        color: appRow.isAddon && appRow.entry.tile ? appRow.entry.tile
          : !appRow.isAddon && appIcon.status === Image.Ready ? "transparent"
          : launcher.host.theme.fill("subtle")
        Text {
          anchors.centerIn: parent
          visible: appRow.isAddon
          text: appRow.isAddon ? appRow.entry.glyph || "" : ""
          color: appRow.isAddon && appRow.entry.ink ? appRow.entry.ink : launcher.host.theme.text
          font.family: "JetBrainsMono Nerd Font"
          font.pixelSize: launcher.host.theme.px(22)
        }
        Image {
          id: appIcon
          anchors.centerIn: parent
          width: 32; height: 32
          visible: !appRow.isAddon && status === Image.Ready
          source: appRow.isAddon ? "" : IconSource.source(appRow.entry && appRow.entry.icon)
          sourceSize.width: 64
          sourceSize.height: 64
          fillMode: Image.PreserveAspectFit
          asynchronous: true
        }
        Text {
          anchors.centerIn: parent
          visible: !appRow.isAddon && appIcon.status !== Image.Ready
          text: "󰀻"
          color: launcher.host.theme.muted
          font.family: launcher.host.theme.fontFamily
          font.pixelSize: launcher.host.theme.px(18)
        }
      }
      Text {
        anchors.left: iconTile.right
        anchors.leftMargin: 12
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: !appRow.isAddon
        text: appRow.isAddon ? "" : AppSearch.entryName(appRow.entry)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: launcher.host.theme.text
        font.family: launcher.host.theme.textFontFamily
        font.letterSpacing: launcher.host.theme.tracking(launcher.host.theme.textFontFamily, launcher.host.theme.size.title3)
        font.pixelSize: launcher.host.theme.size.title3
        font.weight: Font.Medium
      }
      // An addon's row: its label and detail, muted, on one line
      // ("Ask Claude" and the question).
      Row {
        anchors.left: iconTile.right
        anchors.leftMargin: 12
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: appRow.isAddon
        spacing: 8
        Text {
          id: askLabel
          text: appRow.isAddon ? appRow.entry.label || "" : ""
          color: launcher.host.theme.text
          font.family: launcher.host.theme.textFontFamily
          font.letterSpacing: launcher.host.theme.tracking(launcher.host.theme.textFontFamily, launcher.host.theme.size.title3)
          font.pixelSize: launcher.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width - askLabel.width - parent.spacing
          text: appRow.isAddon ? appRow.entry.detail || "" : ""
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: launcher.host.theme.muted
          font.family: launcher.host.theme.textFontFamily
          font.letterSpacing: launcher.host.theme.tracking(launcher.host.theme.textFontFamily, launcher.host.theme.size.title3)
          font.pixelSize: launcher.host.theme.size.title3
        }
      }
    }
  }

  // ---------- Hidden entries (same sources as eshOS's AppLibrary) ----------

  readonly property string eshosPath: Quickshell.env("ESHOS_PATH") || "/usr/share/eshos"
  property var configuredHidden: ({})
  property var desktopHidden: ({})
  readonly property var hiddenIds: Object.assign({}, configuredHidden, desktopHidden)

  function idSet(raw) {
    var set = {}
    String(raw || "").split(/\n/).forEach(function(line) {
      var id = line.trim().replace(/\.desktop$/, "")
      if (id) set[id] = true
    })
    return set
  }
  FileView {
    id: launcherHidesFile
    path: launcher.eshosPath + "/default/eshos/launcher.hides"
    watchChanges: true
    printErrors: false
    onLoaded: launcher.configuredHidden = launcher.idSet((typeof launcherHidesFile.text === "function" ? launcherHidesFile.text() : launcherHidesFile.__text))
    onFileChanged: reload()
  }
  Process {
    id: hiddenScan
    command: ["bash", launcher.eshosPath + "/shell/services/hidden-entries.sh",
      [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP"), Quickshell.env("DESKTOP_SESSION")]
        .filter(function(v) { return String(v || "").length > 0 }).join(":")]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: launcher.desktopHidden = launcher.idSet(text)
    }
  }
  Component.onCompleted: hiddenScan.running = true

  // ---------- Launching ----------

  Process { id: runner }
  function launch(entry) {
    if (!entry || !entry.id) return
    host.view = "rest"
    // Same as eshOS: gtk-launch inside a uwsm app scope, keeping the
    // .desktop suffix so ids like org.telegram.desktop resolve.
    runner.command = ["uwsm-app", "--", "gtk-launch", String(entry.id) + ".desktop"]
    runner.startDetached()
  }
}
