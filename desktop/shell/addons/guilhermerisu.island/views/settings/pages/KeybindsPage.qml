import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../controls"

// Settings → Keybinds: the island's shortcuts from companion/bindings.sh, and
// recording new ones. Addons' shortcuts aren't listed here: they're set in
// each addon's options on the Addons page, through this page's recorder.
// While recording, Hyprland is switched to an empty submap so its own
// bindings don't take the keys.
ColumnLayout {
  id: page
  required property var view
  visible: view.currentPage === "Keybinds"
  Layout.fillWidth: true
  spacing: 20

  // Loaded when the page (or Addons, which shows each addon's shortcuts)
  // opens; recording and a pending conflict end when it closes.
  readonly property bool shown: view.active && (view.currentPage === "Keybinds" || view.currentPage === "Addons")
  onShownChanged: {
    if (shown) {
      shortcutList.running = true
      boundList.running = true
      if (scope === "system") sourceList.running = true
    }
    else { stopRecording(); cancelPending() }
  }
  Component.onDestruction: if (recordingId !== "") submapReset.running = true

  readonly property string bindingsScript: view.host.setup.companionDir + "/bindings.sh"
  property var shortcuts: []
  property string recordingId: ""
  property string recordHint: ""
  property string pendingId: ""
  property string pendingKeys: ""
  property string pendingConflict: ""
  property var setQueue: []
  property string scope: "island"
  property string systemFilter: ""
  property var editableKeys: []
  property string systemError: ""
  readonly property string systemHelper: view.host.setup.companionDir + "/system-bindings.py"
  readonly property string systemFile: view.host.home + "/.config/hypr/bindings.lua"
  readonly property var systemRows: {
    if (scope !== "system") return []
    var terms = systemFilter.trim().toLowerCase().split(/\s+/)
    return liveBindings.filter(function(binding) {
      if (!editableKeys.includes(binding.keys)) return false
      var searchable = [page.shortcutText(binding.keys), binding.description, binding.command].join(" ").toLowerCase()
      return terms.every(function(term) { return searchable.includes(term) })
    }).map(function(binding) {
      var editable = liveBindings.filter(function(other) { return other.keys === binding.keys }).length === 1
      return { id: "system:" + binding.keys, keys: binding.keys,
        label: binding.description || binding.command || binding.keys, editable: editable }
    })
  }

  Process {
    id: shortcutList
    command: ["bash", page.bindingsScript, "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var list = []
        String(text || "").split("\n").forEach(function(line) {
          var cols = line.split("\t")
          if (cols.length >= 2 && cols[0]) list.push({ id: cols[0], label: cols[1], keys: cols[2] || "", command: cols[3] || "", addon: cols[4] || "" })
        })
        page.shortcuts = list
      }
    }
  }
  Process {
    id: shortcutSet
    onExited: page.runNextSet()
  }
  // Every live binding, so a conflict shows the moment the keys are typed.
  property var liveBindings: []
  Process {
    id: boundList
    command: ["bash", page.bindingsScript, "bound"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        page.liveBindings = String(text || "").split("\n").filter(function(line) { return line !== "" })
          .map(function(line) {
            var cols = line.split("\t")
            return { keys: cols[0], description: cols[1] || "", command: cols.slice(2).join("\t") }
          })
      }
    }
  }
  Process {
    id: sourceList
    command: ["python3", page.systemHelper, "list", page.systemFile]
    stdout: StdioCollector {
      onStreamFinished: page.editableKeys = text.trim().split("\n").filter(function(key) { return key !== "" })
    }
  }
  Process {
    id: systemSet
    stderr: StdioCollector { id: systemSetError }
    onExited: function(code) {
      page.systemError = code === 0 ? "" : (systemSetError.text.trim() || "Couldn’t save the shortcut.")
      sourceList.running = true
      boundList.running = true
    }
  }
  FileView {
    path: page.systemFile
    watchChanges: page.shown && page.scope === "system"
    printErrors: false
    onFileChanged: {
      reload()
      sourceList.running = true
    }
  }

  Process { id: submapEnter; command: ["hyprctl", "dispatch", "hl.dsp.submap(\"island-record\")"] }
  Process { id: submapReset; command: ["hyprctl", "dispatch", "hl.dsp.submap(\"reset\")"] }
  Timer {
    id: recordTimeout
    interval: 10000
    onTriggered: page.stopRecording()
  }

  function setShortcut(id, keys) {
    shortcuts = shortcuts.map(function(entry) {
      if (entry.id === id) return { id: entry.id, label: entry.label, keys: keys, command: entry.command, addon: entry.addon }
      if (keys !== "" && entry.keys === keys) return { id: entry.id, label: entry.label, keys: "", command: entry.command, addon: entry.addon }
      return entry
    })
    queueRun(["set", id, keys])
  }
  function restoreDefaults() {
    stopRecording()
    cancelPending()
    queueRun(["reset"])
  }
  function queueRun(args) {
    setQueue = setQueue.concat([args])
    if (!shortcutSet.running) runNextSet()
  }
  function runNextSet() {
    if (setQueue.length === 0) { shortcutList.running = true; boundList.running = true; return }
    var next = setQueue[0]
    setQueue = setQueue.slice(1)
    shortcutSet.command = ["bash", bindingsScript].concat(next)
    shortcutSet.running = true
  }

  function startRecording(id) {
    cancelPending()
    systemError = ""
    recordingId = id
    recordHint = ""
    submapEnter.running = true
    recordTimeout.restart()
    recorder.forceActiveFocus()
  }
  function stopRecording() {
    if (recordingId === "") return
    recordingId = ""
    recordHint = ""
    recordTimeout.stop()
    submapReset.running = true
    if (page.view.active) page.view.forceActiveFocus()
  }
  function captured(keys) {
    var id = recordingId
    stopRecording()
    if (id.startsWith("system:")) {
      var old = id.slice("system:".length)
      if (old === keys) return
      var conflict = liveBindings.find(function(binding) { return binding.keys === keys })
      if (conflict) {
        systemError = "Already in use: " + (conflict.description || keys)
        return
      }
      systemSet.command = ["python3", systemHelper, "set", systemFile, old, keys]
      systemSet.running = true
      return
    }
    var own = shortcuts.filter(function(e) { return e.id === id })[0]
    var used = liveBindings.filter(function(b) {
      return b.keys === keys && (!own || b.command !== own.command)
    })[0]
    if (!used) { setShortcut(id, keys); return }
    pendingId = id
    pendingKeys = keys
    pendingConflict = used.description
  }
  function applyPending() {
    if (pendingId !== "") setShortcut(pendingId, pendingKeys)
    cancelPending()
  }
  function cancelPending() {
    pendingId = ""
    pendingKeys = ""
    pendingConflict = ""
  }

  // Qt key → Hyprland key name. Digits and punctuation go by their physical
  // key, so Shift doesn't turn 1 into !.
  readonly property var scanKeys: ({
    10: "1", 11: "2", 12: "3", 13: "4", 14: "5", 15: "6", 16: "7", 17: "8", 18: "9", 19: "0",
    20: "MINUS", 21: "EQUAL", 34: "BRACKETLEFT", 35: "BRACKETRIGHT", 47: "SEMICOLON",
    48: "APOSTROPHE", 49: "GRAVE", 51: "BACKSLASH", 59: "COMMA", 60: "PERIOD", 61: "SLASH"
  })
  function keyName(event) {
    var k = event.key
    if (k >= Qt.Key_A && k <= Qt.Key_Z) return String.fromCharCode(k)
    if (k >= Qt.Key_F1 && k <= Qt.Key_F24) return "F" + (k - Qt.Key_F1 + 1)
    var names = {}
    names[Qt.Key_Space] = "SPACE"; names[Qt.Key_Return] = "RETURN"; names[Qt.Key_Enter] = "RETURN"
    names[Qt.Key_Escape] = "ESCAPE"; names[Qt.Key_Tab] = "TAB"; names[Qt.Key_Backtab] = "TAB"
    names[Qt.Key_Backspace] = "BACKSPACE"; names[Qt.Key_Delete] = "DELETE"; names[Qt.Key_Insert] = "INSERT"
    names[Qt.Key_Home] = "HOME"; names[Qt.Key_End] = "END"; names[Qt.Key_PageUp] = "PRIOR"; names[Qt.Key_PageDown] = "NEXT"
    names[Qt.Key_Left] = "LEFT"; names[Qt.Key_Right] = "RIGHT"; names[Qt.Key_Up] = "UP"; names[Qt.Key_Down] = "DOWN"
    names[Qt.Key_Print] = "PRINT"
    return names[k] || scanKeys[event.nativeScanCode] || ""
  }

  function shortcutText(keys) {
    if (!keys) return "None"
    var names = {
      SUPER: "Super", SHIFT: "Shift", CTRL: "Ctrl", ALT: "Alt",
      ESCAPE: "Esc", RETURN: "Enter", BACKSPACE: "Backspace", PRIOR: "Page Up", NEXT: "Page Down",
      COMMA: ",", PERIOD: ".", SLASH: "/", MINUS: "-", EQUAL: "=", GRAVE: "`", SEMICOLON: ";",
      APOSTROPHE: "'", BRACKETLEFT: "[", BRACKETRIGHT: "]", BACKSLASH: "\\"
    }
    return keys.split(" + ").map(function(part) {
      return names[part] || (part.length <= 3 ? part : part.charAt(0) + part.slice(1).toLowerCase())
    }).join(" + ")
  }

  // Each section's shortcuts share its tile colour; each has its own glyph.
  readonly property var shortcutSections: [
    { title: "Menus", ids: ["menu", "apps", "power"], color: "#5e5ce6" },
    { title: "Search", ids: ["keybinds", "emoji", "clipboard"], color: "#cba6f7" },
    { title: "Appearance", ids: ["themes", "wallpapers"], color: "#ff375f" },
    { title: "Island", ids: ["controls", "player", "settings"], color: "#30d158" }
  ]
  readonly property var shortcutIcons: ({
    menu: "󱇙", apps: "󰦨", power: "󰐥", keybinds: "󰥻", emoji: "󰇲", clipboard: "󰅌",
    themes: "󰸌", wallpapers: "󰥶", controls: "󰘮", player: "󰝚", settings: "󰢻"
  })
  function addonEntries(addonId) {
    return page.shortcuts.filter(function(e) { return e.addon === addonId })
  }
  function sectionEntries(section) {
    return page.shortcuts.filter(function(e) { return e.addon === "" && section.ids.indexOf(e.id) !== -1 })
  }

  function selectScope(scope) {
    if (scope === page.scope) return
    page.stopRecording()
    page.cancelPending()
    page.scope = scope
    page.view.resetPageScroll()
    if (scope === "system") {
      boundList.running = true
      sourceList.running = true
    }
  }

  SettingsSegmented {
    view: page.view
    activeFocusOnTab: true
    border.width: activeFocus ? 1 : 0
    border.color: page.view.accent
    options: [{ label: "Island", value: "island" }, { label: "System", value: "system" }]
    value: page.scope
    onPicked: function(scope) { page.selectScope(scope) }
    Keys.onLeftPressed: page.selectScope("island")
    Keys.onRightPressed: page.selectScope("system")
  }

  SettingsGroup {
    view: page.view
    visible: page.scope === "system"
    footer: page.systemError
    SettingsRow {
      view: page.view
      label: "Hyprland bindings"
      detail: "~/.config/hypr/bindings.lua"
      icon: "󰥻"
      SettingsButton {
        view: page.view
        label: "Edit bindings.lua"
        onClicked: {
          page.view.host.view = "rest"
          Quickshell.execDetached(["eshos-launch-editor", page.systemFile])
        }
      }
    }
    SettingsRow {
      view: page.view
      label: "Filter shortcuts"
      last: true
      SettingsTextField {
        view: page.view
        placeholder: "Action or keys"
        value: page.systemFilter
        onEdited: function(text) { page.systemFilter = text }
      }
    }
  }

  SettingsGroup {
    view: page.view
    visible: page.scope === "system"
    title: "Active system shortcuts"
    footer: page.systemRows.length ? "" : boundList.running ? "Loading shortcuts…" : "No shortcuts found."
    Repeater {
      model: page.systemRows
      delegate: ShortcutRow {
        required property var modelData
        required property int index
        view: page.view
        keybinds: page
        entry: modelData
        editable: modelData.editable && !systemSet.running
        last: index === page.systemRows.length - 1
      }
    }
  }

  Repeater {
    model: page.scope === "island" ? page.shortcutSections : []
    delegate: SettingsGroup {
      id: section
      view: page.view
      required property var modelData
      readonly property var entries: page.sectionEntries(modelData)
      visible: entries.length > 0
      title: modelData.title
      Repeater {
        model: section.entries
        delegate: ShortcutRow {
          view: page.view
          keybinds: page
          required property var modelData
          required property int index
          entry: modelData
          icon: page.shortcutIcons[modelData.id] || ""
          iconTint: section.modelData.color
          last: index === section.entries.length - 1
        }
      }
    }
  }

  RowLayout {
    visible: page.scope === "island"
    Layout.fillWidth: true
    SettingsButton { view: page.view; label: "Restore Defaults"; onClicked: page.restoreDefaults() }
    Item { Layout.fillWidth: true }
  }

  // Takes the keyboard while a shortcut is being recorded.
  Item {
    id: recorder
    // Outside the page's layout, so it takes no room in it.
    parent: page.view
    width: 0
    height: 0
    // A modifier's own press doesn't include itself in event.modifiers yet.
    function modifierFor(key) {
      if (key === Qt.Key_Meta || key === Qt.Key_Super_L || key === Qt.Key_Super_R) return Qt.MetaModifier
      if (key === Qt.Key_Shift) return Qt.ShiftModifier
      if (key === Qt.Key_Control) return Qt.ControlModifier
      if (key === Qt.Key_Alt) return Qt.AltModifier
      return 0
    }
    onActiveFocusChanged: if (!activeFocus) page.stopRecording()
    function heldMods(modifiers) {
      var mods = []
      if (modifiers & Qt.MetaModifier) mods.push("SUPER")
      if (modifiers & Qt.ShiftModifier) mods.push("SHIFT")
      if (modifiers & Qt.ControlModifier) mods.push("CTRL")
      if (modifiers & Qt.AltModifier) mods.push("ALT")
      return mods
    }
    function showHeld(modifiers) {
      var mods = heldMods(modifiers)
      page.recordHint = mods.length ? page.shortcutText(mods.join(" + ")) + " + …" : ""
    }
    Keys.onReleased: function(event) {
      event.accepted = true
      if (page.recordingId !== "" && page.keyName(event) === "") showHeld(event.modifiers & ~recorder.modifierFor(event.key))
    }
    Keys.onPressed: function(event) {
      event.accepted = true
      var name = page.keyName(event)
      if (name === "") { showHeld(event.modifiers | recorder.modifierFor(event.key)); return }
      var mods = heldMods(event.modifiers)
      if (name === "ESCAPE" && mods.length === 0) { page.stopRecording(); return }
      var system = page.recordingId.startsWith("system:")
      if (!system && (name === "BACKSPACE" || name === "DELETE") && mods.length === 0) {
        var id = page.recordingId
        page.stopRecording()
        page.setShortcut(id, "")
        return
      }
      if (!system && mods.length === 0 && !/^F\d+$/.test(name)) { page.recordHint = "Add a Modifier"; return }
      page.captured(mods.concat([name]).join(" + "))
    }
  }
}
