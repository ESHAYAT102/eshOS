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
  readonly property var rows: definition ? menu.settingsRows(definition.routes, branch ? branch.target : "", view.searchQuery) : []
  property string error: ""
  visible: !!definition
  Layout.fillWidth: true
  spacing: 10

  Connections {
    target: page.view
    function onCurrentPageChanged() {
      page.branches = []
      page.error = ""
    }
  }

  function pick(row) {
    error = ""
    if (row.kind === "menu" || row.kind === "link") {
      branches = branches.concat([row])
      view.clearSearch()
      view.resetPageScroll()
      if (row.provider) menu.loadProvider(row.target)
      return
    }
    if (!row.action) return

    // Settings that finish without opening a prompt stay in the pane.
    if (/^eshos-(hyprland-(corners|window-|workspace-layout-default)|toggle-(animations|idle|nightlight|screensaver|crash-capture)|default-(browser|terminal|editor)|font-set |language |device-(touchpad|touchscreen))/.test(row.action)) {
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

  SettingsButton {
    view: page.view
    visible: !!page.branch && page.view.searchQuery.trim() === ""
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
    title: page.view.searchQuery.trim() !== "" ? "Matching settings"
      : page.branch ? page.branch.label : "System controls"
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
