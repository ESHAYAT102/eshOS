import QtQuick
import Quickshell.Io
import QtQuick.Layouts
import "../controls"

ColumnLayout {
  id: page
  required property var view
  readonly property var menu: view.osMenu
  readonly property var definition: view.osPages[view.currentPage]
  property var branches: []
  readonly property var branch: branches.length ? branches[branches.length - 1] : null
  readonly property string query: view.currentPage === "Pilot" && "pilot".startsWith(view.searchQuery.trim().toLowerCase()) ? "" : view.searchQuery
  readonly property var rows: definition ? menu.settingsRows(definition.routes, branch ? branch.target : "", query) : []
  property string error: ""
  property bool confirmingErase: false
  property string memoryStatus: ""
  visible: !!definition
  Layout.fillWidth: true
  spacing: 10

  Connections {
    target: page.view
    function onCurrentPageChanged() {
      page.branches = []
      page.error = ""
      page.confirmingErase = false
      page.memoryStatus = ""
    }
  }

  function pick(row) {
    error = ""
    confirmingErase = false
    memoryStatus = ""
    if (row.kind === "menu" || row.kind === "link") {
      branches = branches.concat([row])
      view.clearSearch()
      view.resetPageScroll()
      if (row.provider) menu.loadProvider(row.target)
      return
    }
    if (!row.action) return
    if (row.action === "eshos-pilot new-chat") {
      memory.command = ["eshos-pilot", "new-chat"]
      memory.running = true
      return
    }

    // Settings that finish without opening a prompt stay in the pane.
    if (row.action.startsWith("eshos-pilot set ") || /^eshos-(hyprland-(corners|window-|workspace-layout-default)|toggle-(animations|idle|nightlight|screensaver|crash-capture)|default-(browser|terminal|editor)|font-set |language |device-(touchpad|touchscreen))/.test(row.action)) {
      apply.command = ["bash", "-lc", row.action]
      apply.running = true
    } else menu.activate(row)
  }

  Process {
    id: apply
    onExited: function(code) {
      if (code !== 0) page.error = "Couldn’t apply the setting."
      page.menu.evaluateGuards()
      if (page.branch && page.branch.provider) page.menu.loadProvider(page.branch.target)
    }
  }

  Process {
    id: memory
    onExited: function(code) {
      page.memoryStatus = code !== 0 ? "Couldn’t finish clearing memory. Try again."
        : command[1] === "new-chat" ? "New chat started." : "Pilot memory deleted. Your next request starts fresh."
    }
  }
  SettingsGroup {
    view: page.view
    visible: page.view.currentPage === "Pilot" && !page.branch
    title: "Memory"
    footer: memory.running ? "Clearing…" : page.confirmingErase
      ? "Delete all Pilot history and Pilot’s saved agent sessions? This can’t be undone."
      : page.memoryStatus || "Pilot remembers recent requests across restarts. Your own agent chats are separate."
    RowLayout {
      Layout.fillWidth: true
      Layout.margins: 10
      enabled: !memory.running
      SettingsButton {
        view: page.view
        label: page.confirmingErase ? "Confirm deletion" : "Delete memory and start fresh"
        onClicked: {
          if (!page.confirmingErase) { page.confirmingErase = true; return }
          page.confirmingErase = false
          memory.command = ["eshos-pilot", "delete-memory", "--confirmed"]
          memory.running = true
        }
      }
      SettingsButton {
        view: page.view
        visible: page.confirmingErase
        label: "Cancel"
        onClicked: page.confirmingErase = false
      }
    }
  }
  SettingsButton {
    view: page.view
    visible: !!page.branch && page.query.trim() === ""
    label: "‹  Back"
    onClicked: {
      page.branches = page.branches.slice(0, -1)
      page.error = ""
      page.view.resetPageScroll()
    }
  }

  SettingsGroup {
    view: page.view
    visible: page.rows.length > 0 || !!page.branch || page.error !== ""
    title: page.query.trim() !== "" ? "Matching settings"
      : page.branch ? page.branch.label : page.view.currentPage === "Pilot" ? "Pilot settings" : "System controls"
    footer: page.error || (page.branch && !page.rows.length ? "No options available." : "")
    Repeater {
      model: page.rows
      delegate: SettingsRow {
        id: setting
        required property var modelData
        required property int index
        readonly property bool opensGroup: modelData.kind === "menu" || modelData.kind === "link"
        view: page.view
        label: modelData.label
        detail: modelData.detail
        icon: modelData.iconFont ? "" : modelData.icon
        last: index === page.rows.length - 1
        SettingsButton {
          view: page.view
          enabled: !setting.modelData.disabled && !apply.running
          opacity: enabled ? 1 : 0.5
          label: setting.opensGroup ? "Open ›" : "Select"
          onClicked: page.pick(setting.modelData)
        }
      }
    }
  }
}
