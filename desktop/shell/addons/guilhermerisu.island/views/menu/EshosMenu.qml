import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"
import "../../components/IconSource.js" as IconSource
// eshOS's own menu model: parsing, merging your overrides, conditions,
// labels, and search ranking all behave exactly like its menu.
import "file:///usr/share/eshos/shell/plugins/menu/MenuModel.js" as MenuModel
import "file:///usr/share/eshos/shell/services/AppSearch.js" as AppSearch
import "../../components/FuzzySearch.js" as FuzzySearch  // caelestia: fuzzy search

// The eshOS menu in the island: eshOS's default menu merged with your
// ~/.config/eshos/extensions/eshos-menu.jsonc. Enter (or →) opens a
// submenu or runs an entry; Esc, ←, or Backspace on an empty search goes
// back (Esc at the top closes). Searching covers the current menu and
// everything under it, showing where each result lives.
ListPicker {
  id: menu
  placeholder: activeMenu === "root"
    ? (host.addons.option("ask", "menuSearch") ? ["Search"].concat(host.addons.launcherHints).join(" or ") : "Search")
    : MenuModel.pathFor(items_, activeMenu)
  emptyText: "Nothing matches"
  rowHeight: 46
  visibleRows: activeMenu === "root" && query.trim() === "" ? 10 : 9
  items: rows
  onChosen: function(entry) { if (entry && entry.addonRow) entry.run(); else activate(entry) }
  onKeyFilter: function(event) {
    var empty = query === ""
    if (event.key === Qt.Key_Escape && activeMenu !== "root") { goBack(); event.accepted = true }
    else if (empty && (event.key === Qt.Key_Backspace || event.key === Qt.Key_Left) && activeMenu !== "root") { goBack(); event.accepted = true }
    else if (empty && event.key === Qt.Key_Right && selected && (selected.kind === "menu" || selected.kind === "link")) { activate(selected); event.accepted = true }
  }
  onActiveChanged: {
    if (!active) return
    var route = MenuModel.resolveRoute(items_, itemOrder, host.menuRoute || "root")
    activeMenu = MenuModel.item(items_, route) ? route : "root"
    navStack = []
    evaluateGuards()
    // Opened straight at a list submenu: fill it, as walking into it would.
    var opened = MenuModel.item(items_, activeMenu)
    if (opened && opened.provider) loadProvider(activeMenu)
  }

  readonly property string eshosPath: Quickshell.env("ESHOS_PATH") || "/usr/share/eshos"
  property var launcher: null

  // ---------- Menu data ----------

  property var defaultItems: []
  property var userItems: []
  property var items_: ({})
  property var itemOrder: []
  property var whenResults: ({})
  property var checkedResults: ({})
  property var disabledResults: ({})
  property bool guardsPending: false

  FileView {
    id: menuDefaultFile
    path: menu.eshosPath + "/default/eshos/eshos-menu.jsonc"
    watchChanges: true
    printErrors: false
    onLoaded: { menu.defaultItems = MenuModel.parseMenuJsonc((typeof menuDefaultFile.text === "function" ? menuDefaultFile.text() : menuDefaultFile.__text)); menu.rebuild() }
    onFileChanged: reload()
  }
  FileView {
    id: menuUserFile
    path: menu.host.home + "/.config/eshos/extensions/eshos-menu.jsonc"
    watchChanges: true
    printErrors: false
    onLoaded: { menu.userItems = MenuModel.parseMenuJsonc((typeof menuUserFile.text === "function" ? menuUserFile.text() : menuUserFile.__text)); menu.rebuild() }
    onLoadFailed: { menu.userItems = []; menu.rebuild() }
    onFileChanged: reload()
  }

  function rebuild() {
    var merged = MenuModel.mergeMenuSources(defaultItems, userItems)
    items_ = merged.items
    itemOrder = merged.itemOrder
    mergeApps()
    evaluateGuards()
  }

  readonly property bool searchApps: !!host.settings.menuApps && !!launcher && typeof MenuModel.mergeAppRows === "function"
  readonly property var hiddenApps: launcher ? launcher.hiddenIds : ({})
  onSearchAppsChanged: mergeApps()
  onHiddenAppsChanged: mergeApps()
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { menu.mergeApps() }
  }
  function mergeApps() {
    if (typeof MenuModel.mergeAppRows !== "function") return
    var rows = []
    if (searchApps) {
      var hidden = hiddenApps
      AppSearch.sortedEntries(DesktopEntries.applications.values || [], "", function(entry) {
        return !!hidden[String(entry.id || "")]
      }).forEach(function(row) {
        var app = row.entry
        var appId = String(app.id || "")
        if (!appId) return
        var subtext = AppSearch.entrySubtext(app)
        var aliases = subtext ? [subtext] : []
        try {
          if (app.keywords && typeof app.keywords.join === "function") aliases = aliases.concat(app.keywords)
        } catch (e) { }
        rows.push({ id: "apps." + appId, parent: "apps", kind: "app", icon: "", appIcon: String(app.icon || ""),
          appId: appId, label: AppSearch.entryName(app), title: "", target: "", description: subtext,
          action: "", provider: "", aliases: aliases, when: "", checked: "", order: 0 })
      })
    }
    var merged = MenuModel.mergeAppRows(items_, itemOrder, rows)
    items_ = merged.items
    itemOrder = merged.itemOrder
  }

  // `when` (show/hide) and `checked` (✓) conditions, run as one batch the
  // way eshOS's menu does. A row only hides on an explicit false.
  Process {
    id: guardProc
    property string collected: ""
    stdout: SplitParser { onRead: function(data) { guardProc.collected += data + "\n" } }
    onExited: function(exitCode, exitStatus) {
      if (exitCode !== 0 || exitStatus !== 0) return
      var nextWhen = ({}), nextChecked = ({}), nextDisabled = ({})
      guardProc.collected.split("\n").forEach(function(line) {
        line = line.trim()
        var colon = line.lastIndexOf(":")
        if (colon < 0) return
        var value = line.substring(colon + 1) === "1"
        var rest = line.substring(0, colon)
        var tagAt = rest.lastIndexOf(":")
        if (tagAt < 0) return
        var id = rest.substring(0, tagAt), tag = rest.substring(tagAt + 1)
        if (tag === "w") nextWhen[id] = value
        else if (tag === "c") nextChecked[id] = value
        else if (tag === "d") nextDisabled[id] = value
      })
      menu.whenResults = nextWhen
      menu.checkedResults = nextChecked
      menu.disabledResults = nextDisabled
      if (menu.guardsPending) Qt.callLater(function() { menu.evaluateGuards() })
    }
  }
  function evaluateGuards() {
    // Process ignores a command change while it is running, so a second
    // evaluation has to wait for the batch in flight rather than be dropped.
    if (guardProc.running) {
      guardsPending = true
      return
    }
    guardsPending = false
    var script = MenuModel.guardScript(items_)
    if (!script) {
      whenResults = ({})
      checkedResults = ({})
      disabledResults = ({})
      return
    }
    guardProc.collected = ""
    guardProc.command = ["bash", "-lc", script]
    guardProc.running = true
  }

  // ---------- Providers (submenus filled at runtime) ----------

  function shellQuote(value) { return "'" + String(value).replace(/'/g, "'\\''") + "'" }
  // Setup > Pilot. `eshos-pilot list X` rows go back to `eshos-pilot set`.
  function pilotList(list, key) {
    return {
      script: "eshos-pilot list " + list + " 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value) { return "eshos-pilot set " + key + " " + menu.shellQuote(value) + " || eshos-notification-send 'Could not change the Pilot setting'" }
    }
  }
  readonly property var pilotProviders: ({
    "pilot-providers": pilotList("providers", "provider"),
    "pilot-models": pilotList("models", "model"),
    "pilot-efforts": pilotList("efforts", "effort"),
    "pilot-dictation": pilotList("dictation", "dictation"),
    "pilot-mics": pilotList("mics", "mic"),
    // The third column is the agent's id when it is connected.
    "pilot-agents": {
      script: "eshos-pilot list agents 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value, current) {
        var verb = value === current ? "disconnect" : "connect"
        return "if e=$(eshos-pilot " + verb + " " + menu.shellQuote(value) + " 2>&1); then eshos-notification-send 'Agent " + verb + "ed' 'Start a new session of it to see the change'; else eshos-notification-send 'Could not " + verb + " the agent' \"$e\"; fi"
      }
    },
    // One row to remove each shortcut, then the stop shortcut.
    "pilot-shortcuts": {
      script: "eshos-pilot keys 2>/dev/null | sed 's/^/Remove /'; s=$(eshos-pilot get stop_shortcut 2>/dev/null) && printf 'Change Stop Shortcut (now %s)\\tstop\\n' \"$(sed 's/SUPER/Super/; s/SHIFT/Shift/; s/CTRL/Ctrl/; s/ALT/Alt/; s/period$/./; s/comma$/,/; s/code:248/AI key/' <<<\"$s\")\"",
      icon: "󰆴",
      iconFor: function(value) { return value === "stop" ? "󰓛" : "󰆴" },
      volatile: true,
      actionFor: function(value) {
        if (value === "stop") return "eshos-pilot keys stop || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"
        return "eshos-pilot keys remove " + menu.shellQuote(value) + " && hyprctl reload || eshos-notification-send 'Could not remove the shortcut'"
      }
    }
  })
  readonly property var providers: (Object.assign({
    "fonts": {
      script: "current=$(eshos-font-current 2>/dev/null); eshos-font-list 2>/dev/null | while read -r f; do [[ -z $f ]] && continue; printf '%s\\t%s\\t%s\\n' \"$f\" \"$f\" \"$current\"; done",
      icon: "",
      actionFor: function(value) { return "eshos-font-set " + menu.shellQuote(value) }
    },
    "power-profiles": {
      script: "current=$(powerprofilesctl get 2>/dev/null); eshos-powerprofiles-list 2>/dev/null | while read -r p; do [[ -z $p ]] && continue; printf '%s\\t%s\\t%s\\n' \"$p\" \"$p\" \"$current\"; done",
      icon: "󰐋",
      actionFor: function(value) { return "eshos-powerprofiles-set autodetect " + menu.shellQuote(value) }
    },
    "kernels": {
      script: "current=$(eshos-kernel get 2>/dev/null); eshos-kernel list 2>/dev/null | while read -r k; do [[ -z $k ]] && continue; printf '%s\\t%s\\t%s\\n' \"$k\" \"$k\" \"$current\"; done",
      icon: "\uf17c",
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation \"eshos-kernel set " + menu.shellQuote(value) + "\"" }
    },
    "snapshots": {
      script: "eshos-snapshot list 2>/dev/null | while IFS=$'\\t' read -r n title; do [[ -z $n ]] && continue; printf '%s\\t%s\\t\\n' \"$title\" \"$n\"; done",
      icon: "\udb80\udc6f",
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation \"eshos-snapshot restore " + Number(value) + "\"" }
    },
    "languages": {
      script: "current=$(eshos-language 2>/dev/null); eshos-language list 2>/dev/null | while IFS=$'\\t' read -r name code english; do [[ -z $code ]] && continue; printf '%s\\t%s\\t%s\\t%s\\n' \"$name\" \"$code\" \"$current\" \"$english\"; done",
      icon: "\uf1ab",
      actionFor: function(value) { return "eshos-language " + menu.shellQuote(value) }
    }
  }, pilotProviders))
  Process {
    id: providerProc
    property string menuId: ""
    property string providerKey: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: menu.mergeProviderRows(text, providerProc.menuId, providerProc.providerKey)
    }
    // A submenu opened while a slow list was running is filled after it.
    onExited: {
      var next = menu.waitingProvider
      menu.waitingProvider = ""
      if (next) Qt.callLater(function() { menu.loadProvider(next) })
    }
  }
  property string waitingProvider: ""
  function loadProvider(id) {
    var entry = MenuModel.item(items_, id)
    var spec = entry && entry.provider ? providers[entry.provider] : null
    if (!spec) return
    if (providerProc.running) { waitingProvider = id; return }
    providerProc.menuId = id
    providerProc.providerKey = entry.provider
    providerProc.command = ["bash", "-lc", spec.script]
    providerProc.running = true
  }
  function mergeProviderRows(raw, menuId, providerKey) {
    var spec = providers[providerKey]
    if (!spec) return
    var rows = [], taken = ({})
    String(raw || "").split("\n").forEach(function(line) {
      line = line.trim()
      if (!line) return
      var parts = line.split("\t")
      var label = parts[0] || "", value = parts[1] || parts[0] || "", current = parts[2] || ""
      if (!label) return
      var rowId = menuId + "." + MenuModel.slugify(value)
      while (taken[rowId]) rowId += "-"
      taken[rowId] = true
      rows.push({ id: rowId, parent: menuId, kind: "action", icon: value === current ? "✓" : (spec.iconFor ? spec.iconFor(value) : spec.icon),
        label: label, title: "", target: "", description: "", action: spec.actionFor(value, current),
        provider: "", aliases: [], when: "", checked: "", order: 0 })
    })
    var merged = MenuModel.swapProviderRows(items_, itemOrder, menuId, rows)
    items_ = merged.items
    itemOrder = merged.itemOrder
  }


  // urlShortcuts: name -> URL pairs from ~/.config/eshos/url-shortcuts.json
  property var urlShortcuts: ({})
  FileView {
    id: urlShortcutFile
    path: Quickshell.env("HOME") + "/.config/eshos/url-shortcuts.json"
    watchChanges: true
    printErrors: false
    onLoaded: { try { menu.urlShortcuts = JSON.parse((typeof urlShortcutFile.text === "function" ? urlShortcutFile.text() : urlShortcutFile.__text)) } catch (e) { menu.urlShortcuts = ({}) } }
    onLoadFailed: menu.urlShortcuts = ({})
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
          menu.host.view = "rest"
          urlOpener.command = ["bash", "-lc", "sleep 0.15; xdg-open '" + f.url.replace(/'/g, "'\\''") + "'"]
          urlOpener.startDetached()
        } }
    })
  }

  // ---------- Navigation ----------

  property string activeMenu: "root"
  property var navStack: []
  function isVisible(entry) { return MenuModel.isVisible(items_, itemOrder, whenResults, entry, 0) }

  // Newer MenuModel builds slot disabledResults (the `disabled:` guard) into
  // displayRow before the entry, older ones don't. Route through one wrapper
  // so the island runs against either instead of shifting every argument.
  function displayRow(entry, detail, score, section) {
    if (MenuModel.displayRow.length >= 8)
      return MenuModel.displayRow(items_, itemOrder, checkedResults, disabledResults, entry, detail, score, section)
    return MenuModel.displayRow(items_, itemOrder, checkedResults, entry, detail, score)
  }
  // Same for the `disabled:` guard check: older MenuModel builds don't have
  // isDisabled, and their guard script never reports one anyway.
  function entryDisabled(entry) {
    if (typeof MenuModel.isDisabled === "function") return MenuModel.isDisabled(disabledResults, entry)
    return !!(entry && disabledResults[entry.id])
  }

  // The Settings pane uses the same entries, guards and providers as the menu.
  function settingsRows(routes, branch, query) {
    var q = String(query || "").trim()
    var rows = []
    for (var i = 0; i < itemOrder.length; i++) {
      var entry = MenuModel.item(items_, itemOrder[i])
      if (!entry) continue
      var inScope = branch && !q ? entry.parent === branch : routes.some(function(route) {
        if (route.children) return q ? MenuModel.isDescendantOf(items_, entry.id, route.id) : entry.parent === route.id
        return entry.id === route.id || (q && MenuModel.isDescendantOf(items_, entry.id, route.id))
      })
      if (!inScope) continue
      var titleMatches = entry.title && entry.title.toLowerCase().indexOf(q.toLowerCase()) !== -1
      if (q && !titleMatches && !MenuModel.matchesQuery(entry, q, true)) continue
      if (!isVisible(entry)) continue
      var detail = q ? MenuModel.parentPathFor(items_, entry.id) : entry.description
      rows.push(displayRow(entry, detail, entry.order))
    }
    return rows
  }

  function fuzzyFill(results, misses, q) {
    var words = function(entry) { return (entry.aliases || []).concat(entry.searchTerms || [], [entry.id.split(".").pop()]) }
    return FuzzySearch.fill(results, misses, q, {
      strong: function(row) {
        var entry = MenuModel.item(items_, row.itemId)
        return FuzzySearch.strong(q, entry.label, words(entry))
      },
      name: function(entry) { return entry.label },
      extras: words,
      result: function(entry) {
        var row = displayRow(entry, MenuModel.parentPathFor(items_, entry.id), 0)
        row.key = row.itemId
        return row
      }
    })
  }

  readonly property var rows: {
    var q = query.trim()
    var active = MenuModel.item(items_, activeMenu) ? activeMenu : "root"
    var list = []
    var misses = []
    for (var i = 0; i < itemOrder.length; i++) {
      var entry = MenuModel.item(items_, itemOrder[i])
      if (!entry || entry.id === "root") continue
      if (q) {
        if (!MenuModel.isDescendantOf(items_, entry.id, active)) continue
        var shown = isVisible(entry) && !entryDisabled(entry)
        if (!MenuModel.matchesQuery(entry, q, shown)) { if (shown) misses.push(entry); continue }
        list.push(displayRow(entry, MenuModel.parentPathFor(items_, entry.id), MenuModel.searchScore(items_, entry, q)))
      } else {
        if (entry.parent !== active || !isVisible(entry)) continue
        list.push(displayRow(entry, "", entry.order))
      }
    }
    if (q) list.sort(function(a, b) { return a.score !== b.score ? a.score - b.score : a.path.localeCompare(b.path) })
    var results = list.map(function(r) { r.key = r.itemId; return r })
    if (q) results = fuzzyFill(results, misses, q)
    if (q) results = shortcutRows(q).concat(results)
    if (q && host.addons.option("ask", "menuSearch")) {
      var addonRows = host.addons.launcherRows(q)
      var first = addonRows.filter(function(row) { return row.first || !results.length })
      var last = addonRows.filter(function(row) { return first.indexOf(row) === -1 })
      return first.concat(results, last)
    }
    // webSearch: nothing matched, so offer the query as a DuckDuckGo search
    if (q && !list.length && !shortcutRows(q).length) {
      return results.concat([{ addonRow: true, key: "web-search", label: "Search DuckDuckGo", detail: q,
        glyph: "\udb80\udf49", tile: "#de5833", ink: "#ffffff",
        run: function() { menu.run("xdg-open " + menu.shellQuote("https://duckduckgo.com/?q=" + encodeURIComponent(q))) } }])
    }
    return results
  }

  function openMenu(id, push) {
    if (push && id !== activeMenu) navStack = navStack.concat([activeMenu])
    activeMenu = id
    clearSearch()
    var entry = MenuModel.item(items_, id)
    if (entry && entry.provider) loadProvider(id)
  }
  function goBack() {
    if (navStack.length) {
      var previous = navStack[navStack.length - 1]
      navStack = navStack.slice(0, -1)
      openMenu(previous, false)
    } else {
      var entry = MenuModel.item(items_, activeMenu)
      openMenu(entry && entry.parent ? entry.parent : "root", false)
    }
  }

  // Close first so the action lands on your session, not the island.
  Process { id: runner }
  function run(command) {
    host.view = "rest"
    runner.command = ["bash", "-lc", "sleep 0.15; " + command]
    runner.startDetached()
  }
  // Menu actions that would open a separate eshOS overlay open the
  // island's own view instead.
  function nativeView(command) {
    var c = String(command || "")
    if (c === "eshos-shell guilhermerisu.island show alarms") return "alarms"
    if (c === "eshos-shell guilhermerisu.island show alarm-list") return "alarm-list"
    if (c === "eshos-shell guilhermerisu.island show alarm-clear") return "alarm-clear"
    if (c === "eshos-shell guilhermerisu.island show timer") return "timer"
    if (c === "eshos-shell guilhermerisu.island show calendar") return "calendar"
    if (/^eshos-reminder\s+(-i|--interactive)\s*$/.test(c) || c.indexOf("summon eshos.reminders") !== -1) return "reminder"
    if (c.indexOf("summon eshos.clipboard") !== -1) return "clipboard"
    if (c.indexOf("summon eshos.image-picker") !== -1 && c.indexOf("themes") !== -1) return "themes"
    if (c.indexOf("summon eshos.image-picker") !== -1 && c.indexOf("background") !== -1) return "wallpapers"
    if (/^eshos-menu-keybindings\s*$/.test(c)) return "keybinds"
    var pm = /^eshos-menu-plugin\s+(enable|disable|clone|remove)\s*$/.exec(c)
    if (pm) return "plugin-" + pm[1]
    return ""
  }
  function activate(row) {
    if (!row || row.disabled) return
    // The Apps submenu is a native list in eshOS's menu; the island's
    // launcher covers it.
    if (row.provider === "apps") { host.view = "apps"; return }
    if (row.kind === "app") { if (launcher) launcher.launch({ id: row.appId }); return }
    if (row.kind === "menu" || row.kind === "link") openMenu(row.target || row.itemId, true)
    else if (row.action) { var nv = nativeView(row.action); if (nv) host.view = nv; else run(row.action) }
  }

  row: Component {
    Item {
      id: menuRow
      property var entry: ({})
      property bool selected: false
      readonly property bool isMenu: entry.kind === "menu" || entry.kind === "link"
      readonly property bool isAddon: !!(entry && entry.addonRow)
      readonly property bool isApp: entry.kind === "app"

      Rectangle {
        id: addonTile
        visible: menuRow.isAddon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 28; height: 28; radius: 8
        color: menuRow.isAddon && menuRow.entry.tile ? menuRow.entry.tile : menu.host.theme.fill("subtle")
        Text {
          anchors.centerIn: parent
          visible: menuRow.isAddon
          text: menuRow.isAddon ? String(menuRow.entry.glyph || "") : ""
          color: (menuRow.entry && menuRow.entry.ink) || "#ffffff"
          font.family: menu.host.theme.fontFamily
          font.pixelSize: menu.host.theme.px(15)
        }
      }
      Image {
        id: appIcon
        anchors.centerIn: icon
        width: 24; height: 24
        visible: menuRow.isApp && status === Image.Ready
        source: menuRow.isApp ? IconSource.source(menuRow.entry.appIcon) : ""
        sourceSize.width: 48
        sourceSize.height: 48
        fillMode: Image.PreserveAspectFit
        asynchronous: true
      }
      Text {
        id: icon
        visible: !menuRow.isAddon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 24
        horizontalAlignment: Text.AlignHCenter
        text: menuRow.isApp ? "󰀻" : String(menuRow.entry.icon || "")
        opacity: appIcon.visible ? 0 : 1
        color: menu.host.theme.muted
        font.family: menuRow.entry.iconFont || menu.host.theme.fontFamily
        font.pixelSize: menu.host.theme.px(17)
      }
      Column {
        anchors.left: menuRow.isAddon ? addonTile.right : icon.right
        anchors.leftMargin: 12
        anchors.right: chevron.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1
        Text {
          width: parent.width
          text: String(menuRow.entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: menu.host.theme.text
          font.family: menu.host.theme.textFontFamily
          font.letterSpacing: menu.host.theme.tracking(menu.host.theme.textFontFamily, menu.host.theme.size.title3)
          font.pixelSize: menu.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          visible: text !== ""
          text: String(menuRow.entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: menu.host.theme.muted
          font.family: menu.host.theme.textFontFamily
          font.letterSpacing: menu.host.theme.tracking(menu.host.theme.textFontFamily, menu.host.theme.size.subheadline)
          font.pixelSize: menu.host.theme.size.subheadline
        }
      }
      Text {
        id: chevron
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: menuRow.isMenu
        text: "󰅂"
        color: menu.host.theme.muted
        font.family: menu.host.theme.fontFamily
        font.pixelSize: menu.host.theme.px(16)
      }
    }
  }
}
