#!/usr/bin/bash
# eshOS 1.9
# - System Settings opens from the eshOS menu, with new Sound, Bluetooth, Power and OS pages. Keybinds has a System tab that records new keys straight into your bindings.lua. The change takes effect after the shell restarts.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/shell/addons/guilhermerisu.island/views/settings/SettingsView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/SettingsView.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"
import QtQuick.Layouts
import "controls"
import "pages"

Item {
  id: settingsView
  required property var host
  required property var osMenu
  required property var deviceControls

  readonly property var osPages: ({
    "Appearance": { icon: "󰏘", about: "Themes, wallpaper, fonts and window appearance.", routes: [{ id: "appearance", children: true }, { id: "trigger.toggle.nightlight-on" }, { id: "trigger.toggle.nightlight-off" }] },
    "Keyboard & Input": { icon: "󰌌", about: "Keyboard configuration, compose sequences and input devices.", routes: [{ id: "setup.keyboard", children: true }, { id: "setup.config.xcompose" }, { id: "trigger.hardware.touchpad-on" }, { id: "trigger.hardware.touchpad-off" }, { id: "trigger.hardware.touchpad-haptics" }, { id: "trigger.hardware.touchscreen-on" }, { id: "trigger.hardware.touchscreen-off" }] },
    "Default Apps": { icon: "󰀻", about: "Choose your browser, terminal and editor.", routes: [{ id: "setup.default", children: true }] },
    "Language & Region": { icon: "󰇧", about: "System language, regional formats and time zone.", routes: [{ id: "setup.region", children: true }] },
    "Security": { icon: "󰌆", about: "Sign-in, authentication and remote access.", routes: [{ id: "setup.security", children: true }, { id: "update.password" }, { id: "remove.security.ssh-agent" }] },
    "System": { icon: "󰍹", about: "System updates, hardware and configuration.", routes: [{ id: "update", children: true }, { id: "setup.config" }, { id: "setup.git" }, { id: "setup.onboarding" }, { id: "system.about" }, { id: "system.snapshots" }, { id: "trigger.toggle.crash-capture-on" }, { id: "trigger.toggle.crash-capture-off" }, { id: "trigger.hardware.hybrid-gpu-on" }, { id: "trigger.hardware.hybrid-gpu-off" }] },
    "Network": { routes: [{ id: "setup.network.dns" }, { id: "setup.network.qr" }, { id: "trigger.tailscale" }] },
    "Power & Battery": { routes: [{ id: "trigger.toggle.idle-lock-on" }, { id: "trigger.toggle.idle-lock-off" }, { id: "trigger.toggle.screensaver-on" }, { id: "trigger.toggle.screensaver-off" }] }
  })
  function resetPageScroll() { scroller.contentY = 0 }
  function clearSearch() { searchInput.text = "" }
  property bool active: false
  readonly property var settings: host.settings
  property string currentPage: "General"
  // The shortcuts, for the Addons page's rows too.
  readonly property var keybinds: keybindsPage
  property string searchQuery: ""
  // The core panes, with the enabled addons' own (see addons/Addon.qml)
  // after Addons.
  readonly property var addonPages: host.addons.settingsPages
  readonly property var pages: ["General", "Appearance", "Network", "Bluetooth", "Sound", "Power & Battery", "Keyboard & Input", "Default Apps", "Language & Region", "Security", "System", "Notifications", "Live Activities", "Addons"]
    .concat(addonPages.map(function(page) { return page.title }), ["Keybinds"])
  onPagesChanged: if (pages.indexOf(currentPage) === -1) currentPage = "General"
  readonly property var pageInfo: {
    var info = Object.assign({}, corePageInfo)
    Object.keys(osPages).forEach(function(name) {
      if (!info[name]) info[name] = osPages[name]
    })
    for (var i = 0; i < addonPages.length; i++) {
      var flat = flatAddonIcons[addonPages[i].title] || {}
      info[addonPages[i].title] = { icon: flat.icon || addonPages[i].icon, color: flat.color || addonPages[i].color, layers: addonPages[i].iconLayers || [], about: addonPages[i].about || "", header: addonPages[i].header !== false }
    }
    return info
  }
  // Settings draws its pane icons flat (see PaneIcon); an addon pane whose
  // own icon only reads drawn in layers gets a line glyph and colour here.
  readonly property var flatAddonIcons: ({
    "System Stats": { icon: "󰺢", color: "#8b5cf6" },
    "Displays": { icon: "󰍹", color: "#0ea5e9" }
  })
  readonly property var corePageInfo: ({
    "General": { icon: "󰢻", color: settingsView.host.theme.system.gray, about: "Appearance, motion, and how the pill looks at rest." },
    "Live Activities": { icon: "󰨚", color: "#34c759", about: "Choose what shows up on the pill while it's happening." },
    "Notifications": { icon: "󰂜", color: "#ff3b30", about: "How notification banners appear on the island." },
    "Network": { icon: "󰖩", color: "#cba6f7", about: "Wi-Fi, Ethernet, and VPN connections, and the computer's name on the network." },
    "Bluetooth": { icon: "󰂯", color: "#0ea5e9", about: "Bluetooth and paired devices." },
    "Sound": { icon: "󰕾", color: "#0ea5e9", about: "Choose speakers and microphones and adjust their levels." },
    "Power & Battery": { icon: "󰁹", color: "#34c759", about: "Power profile, battery charging and sleep." },
    "Addons": { icon: "󰐕", color: settingsView.host.theme.system.blue, about: "Extras that stay unloaded until you add them." },
    "Keybinds": { icon: "󰥻", color: settingsView.host.theme.system.gray, about: "Keyboard shortcuts for the island and Hyprland." }
  })
  function pageMatches(page) {
    var query = searchQuery.trim().toLowerCase()
    if (query === "") return true
    var terms = {
      "General": "general time format 12-hour clock style hide automatically appearance display shape island style dynamic island colorful sidebar icons colorful live activities theme accent neutral motion animation speed pill notch style 24-hour clock am pm format date day weekday font typography text size custom autohide hide fullscreen tiling tile eshos menu search apps applications",
      "Live Activities": "live activities now playing media cover sound wave play pause playback track clipboard downloads screen recording record system updates battery charging low bluetooth devices network wifi ethernet volume brightness hud osd workspace workspaces indicator",
      "Notifications": "notifications banner duration stack stacked group buttons actions",
      "Network": "network wifi wi-fi ethernet vpn wireguard openvpn connection connections ip address dns dhcp router gateway hostname password hidden forget networkmanager nmtui",
      "Addons": "addons extensions extras store cart add remove " + host.addons.entries.map(function(addon) {
        return [addon.name, addon.description || ""].concat((addon.options || []).map(function(option) { return option.label || "" })).join(" ")
      }).join(" "),
      "Sound": "sound audio volume mute speakers headphones microphone input output",
      "Bluetooth": "bluetooth wireless devices pair connect",
      "Power & Battery": "power profile battery charging charge limit top up power saver performance balanced sleep stay awake",
      "Keybinds": "keybinds keybindings keyboard shortcuts keys hyprland bindings.lua"
    }
    var addonPage = host.addons.settingsPage(page)
    if (addonPage) terms[page] = page + " " + (addonPage.search || "")
    return String(terms[page] || page).toLowerCase().indexOf(query) !== -1
      || !!(osPages[page] && osMenu.settingsRows(osPages[page].routes, "", query).length)
  }
  readonly property bool hasSearchResults: {
    var query = searchQuery
    if (query === "") return true
    for (var i = 0; i < pages.length; i++) if (pageMatches(pages[i])) return true
    return false
  }

  readonly property color panel: host.theme.background
  readonly property color text: host.theme.text
  readonly property color textMuted: host.theme.secondary
  readonly property color card: host.theme.card
  readonly property color well: host.theme.well
  readonly property color wellHover: host.theme.wellHover
  readonly property color divider: host.theme.hairline
  readonly property color edge: host.theme.hairline
  readonly property color accent: host.theme.accent
  readonly property color accentInk: host.theme.accentText

  readonly property int detailFontSize: host.theme.px(13)
  readonly property int detailCaptionFontSize: host.theme.px(11)
  readonly property int detailTitleFontSize: host.theme.px(22)
  // A pane title's exact weight on Adwaita Sans's weight axis, set with
  // font.weight: Font.Bold (the fallback for fonts without the axis).
  readonly property var titleFontAxes: ({ "wght": 500 })
  // The narrowest a row's pop-up or segmented control gets, so the controls
  // down the right of a group line up on both edges.
  readonly property int controlWidth: 156

  function revealSettingsItem(item) {
    var top = item.mapToItem(groups, 0, 0).y
    var bottom = top + item.height
    if (top < scroller.contentY) scroller.contentY = top
    else if (bottom > scroller.contentY + scroller.height)
      scroller.contentY = Math.min(bottom - scroller.height, Math.max(0, scroller.contentHeight - scroller.height))
  }

  implicitHeight: 672
  onActiveChanged: {
    if (active && host.settingsPage !== "") {
      currentPage = host.settingsPage
      host.settingsPage = ""
    }
    if (active) osMenu.evaluateGuards()
    if (active) Qt.callLater(function() { settingsView.forceActiveFocus() })
    else closePopups()
  }
  // A pane asked for while Settings is open (an addon's shortcut): go to it,
  // or close Settings when it's already the one showing.
  Connections {
    target: settingsView.host
    function onSettingsPageChanged() {
      if (!settingsView.active || settingsView.host.settingsPage === "") return
      if (settingsView.host.settingsPage === settingsView.currentPage) settingsView.host.view = "rest"
      else settingsView.currentPage = settingsView.host.settingsPage
      settingsView.host.settingsPage = ""
    }
  }
  onCurrentPageChanged: {
    closePopups()
    scroller.contentY = 0
    if (active) pageIn.restart()
  }
  // A new pane settles in: up a few pixels as it fades in, as System
  // Settings' panes do, instead of the old one swapping out in place.
  ParallelAnimation {
    id: pageIn
    MotionAnimation { theme: settingsView.host.theme; target: groups; property: "opacity"; from: 0; to: 1; pace: "fade"; curve: "fade" }
    MotionAnimation { theme: settingsView.host.theme; target: groupsShift; property: "y"; from: 6; to: 0; pace: "standard" }
  }
  Keys.onEscapePressed: {
    if (menuButton || fontPickerButton) closePopups()
    else host.view = "controls"
  }
  Shortcut {
    enabled: settingsView.active
    sequences: [StandardKey.Find]
    onActivated: searchInput.forceActiveFocus()
  }
  // The pop-up menu and the font picker share one scrim and close together.
  function closePopups() {
    menuButton = null
    fontPickerButton = null
  }

  RowLayout {
    anchors.fill: parent
    spacing: 0

    // The sidebar runs to the island's edge in a lighter grey of its own.
    // Its outer corners follow the open island's (30, square on top in
    // notch style).
    Rectangle {
      Layout.preferredWidth: 220
      Layout.fillHeight: true
      color: settingsView.host.theme.fill("subtle")
      topLeftRadius: settingsView.settings.notch ? 0 : 30
      bottomLeftRadius: 30
      ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 13
        anchors.topMargin: 16
        anchors.bottomMargin: 16
        spacing: 2
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 30
          Layout.bottomMargin: 12
          radius: settingsView.host.theme.radii.medium
          color: settingsView.host.theme.fill("subtle")
          border.width: searchInput.activeFocus ? 2 : 0
          border.color: settingsView.host.theme.accentFill("ring")
          Text {
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: settingsView.textMuted
            font.family: settingsView.host.theme.fontFamily
            font.pixelSize: settingsView.host.theme.px(14)
          }
          Text {
            anchors.left: parent.left
            anchors.leftMargin: 30
            anchors.verticalCenter: parent.verticalCenter
            visible: searchInput.text === ""
            text: "Search"
            color: settingsView.textMuted
            font.family: settingsView.host.theme.textFontFamily
            font.letterSpacing: settingsView.host.theme.tracking(settingsView.host.theme.textFontFamily, settingsView.host.theme.size.body)
            font.pixelSize: settingsView.host.theme.size.body
          }
          TextInput {
            id: searchInput
            activeFocusOnTab: true
            anchors.left: parent.left
            anchors.leftMargin: 30
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            color: settingsView.text
            font.family: settingsView.host.theme.textFontFamily
            font.letterSpacing: settingsView.host.theme.tracking(settingsView.host.theme.textFontFamily, settingsView.host.theme.size.body)
            font.pixelSize: settingsView.host.theme.size.body
            onTextChanged: {
              settingsView.searchQuery = text
              if (text.trim() === "" || settingsView.pageMatches(settingsView.currentPage)) return
              for (var i = 0; i < settingsView.pages.length; i++) {
                if (settingsView.pageMatches(settingsView.pages[i])) {
                  settingsView.currentPage = settingsView.pages[i]
                  break
                }
              }
            }
            Keys.onEscapePressed: function(event) {
              if (text !== "") { text = ""; event.accepted = true }
              else event.accepted = false
            }
          }
        }
        Flickable {
          id: sidebarScroll
          Layout.fillWidth: true
          Layout.fillHeight: true
          visible: settingsView.hasSearchResults
          contentWidth: width
          contentHeight: sidebarRows.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          clip: true
          function revealSelection() {
            var item = sidebarItems.itemAt(settingsView.pages.indexOf(settingsView.currentPage))
            if (!item || !item.visible) return
            if (item.y < contentY) contentY = item.y
            else if (item.y + item.height > contentY + height)
              contentY = Math.max(0, item.y + item.height - height)
          }
          Connections {
            target: settingsView
            function onCurrentPageChanged() { Qt.callLater(sidebarScroll.revealSelection) }
            function onSearchQueryChanged() { Qt.callLater(sidebarScroll.revealSelection) }
          }
          OverlayScrollbar { flickable: sidebarScroll; parent: sidebarScroll; theme: settingsView.host.theme }
          ColumnLayout {
            id: sidebarRows
            width: sidebarScroll.width
            spacing: 2
            z: 1
            // One highlight for the open pane that glides between the rows.
            Rectangle {
              parent: sidebarScroll.contentItem
              readonly property Item at: sidebarItems.itemAt(settingsView.pages.indexOf(settingsView.currentPage))
              visible: !!at && at.visible
              x: at ? at.x : 0
              y: at ? at.y : 0
              width: at ? at.width : 0
              height: at ? at.height : 0
              radius: 8
              color: settingsView.host.theme.fill("raised")
              Behavior on y { MotionAnimation { theme: settingsView.host.theme; pace: "quick" } }
            }
            Repeater {
              id: sidebarItems
              model: settingsView.pages
              delegate: SidebarItem {
                view: settingsView
                required property string modelData
                title: modelData
              }
            }
          }
        }
        Text {
          visible: settingsView.searchQuery !== "" && !settingsView.hasSearchResults
          text: "No Results"
          color: settingsView.textMuted
          font.family: settingsView.host.theme.textFontFamily
          font.letterSpacing: settingsView.host.theme.tracking(settingsView.host.theme.textFontFamily, settingsView.host.theme.size.body)
          font.pixelSize: settingsView.host.theme.size.body
          Layout.alignment: Qt.AlignHCenter
          Layout.topMargin: 18
        }
        Item { Layout.fillHeight: true; visible: !settingsView.hasSearchResults }
      }
    }

    ColumnLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.leftMargin: 12
      Layout.rightMargin: 12
      Layout.topMargin: 12
      Layout.bottomMargin: 4
      spacing: 6
      Flickable {
        id: scroller
        Layout.fillWidth: true
        Layout.fillHeight: true
        contentHeight: groups.implicitHeight + 28
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
          id: groups
          x: 4
          width: scroller.width - 8
          spacing: 20
          transform: Translate { id: groupsShift }

          PaneHeader { view: settingsView; page: settingsView.currentPage }
          GeneralPage { view: settingsView }
          ActivitiesPage { view: settingsView }
          NotificationsPage { view: settingsView }
          NetworkPage { view: settingsView }
          BluetoothPage { view: settingsView }
          SoundPage { view: settingsView }
          PowerPage { view: settingsView }
          OsSettingsPage { view: settingsView }
          AddonsPage { view: settingsView }
          // By count: addonPages is rebuilt whenever any addon loads, and a
          // new array as the model would recreate the open page.
          Repeater {
            model: settingsView.addonPages.length
            delegate: Loader {
              id: addonPage
              required property int index
              readonly property var modelData: settingsView.addonPages[index] || ({})
              readonly property bool shown: settingsView.currentPage === modelData.title
              visible: shown
              Layout.fillWidth: true
              Layout.preferredHeight: item ? item.implicitHeight : 0
              onShownChanged: load()
              Component.onCompleted: load()
              function load() {
                if (!shown) { source = ""; return }
                setSource(modelData.source, Object.assign({ view: settingsView }, modelData.properties || {}))
              }
              Binding { target: addonPage.item; property: "shown"; value: addonPage.shown && settingsView.active; when: addonPage.item !== null }
            }
          }
          KeybindsPage { id: keybindsPage; view: settingsView }
        }
      }
      // Soft edges where the page runs on above or below. A fixed model, so
      // scrolling only changes the opacity (and the fade runs) instead of
      // rebuilding the edges.
      Repeater {
        model: 2
        delegate: Rectangle {
          required property int index
          readonly property bool upper: index === 0
          parent: scroller
          z: 1
          anchors.left: parent.left
          anchors.right: parent.right
          y: upper ? 0 : scroller.height - height
          height: 24
          opacity: (upper ? scroller.contentY > 1 : scroller.contentY < scroller.contentHeight - scroller.height - 1) ? 1 : 0
          Behavior on opacity { MotionAnimation { theme: settingsView.host.theme; pace: "fade"; curve: "fade" } }
          gradient: Gradient {
            GradientStop { position: 0; color: upper ? settingsView.panel : "transparent" }
            GradientStop { position: 1; color: upper ? "transparent" : settingsView.panel }
          }
        }
      }
    }
  }

  // ---------- Pop-ups ----------

  property alias menuButton: popMenu.button
  function openMenu(button) { popMenu.openFor(button) }
  property alias fontPickerButton: fontPanel.button
  function openFontPicker(button) { fontPanel.openFor(button) }
  MouseArea {
    anchors.fill: parent
    z: 49
    visible: settingsView.menuButton !== null || settingsView.fontPickerButton !== null
    onClicked: settingsView.closePopups()
    onWheel: function(wheel) { settingsView.closePopups() }
  }
  SettingsMenu { id: popMenu; view: settingsView }
  SettingsFontPanel { id: fontPanel; view: settingsView }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/controls/ShortcutRow.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/controls/ShortcutRow.qml <<'ESHOS_FILE'
import QtQuick
import "../../../components"
import QtQuick.Layouts

// One shortcut, like a row of macOS's Keyboard Shortcuts: the name, and the
// keys on the right as keycaps. Click the keys to type new ones; keys that are
// taken add a warning line with Cancel and Replace.
// `indent` sets a row in under the one it belongs to. With a `detail` line
// and `boxed`, it matches a SettingsRow with its keys in a field
// `fieldWidth` wide (an addon's options), its keycaps joined by "+".
// Otherwise (the Keybinds page) an optional `icon` tile leads the row and
// the keycaps sit side by side, all alike.
// `view` is the SettingsView, for its colours; `keybinds` the KeybindsPage.
Item {
  id: shortcutRow
  required property var view
  required property var keybinds
  property var entry: ({})
  property bool last: false
  property bool editable: true
  property int indent: 0
  property string detail: ""
  property bool boxed: false
  property real fieldWidth: 200
  property string icon: ""
  property color iconTint: view.accent
  readonly property real restHeight: detail !== "" || icon !== "" ? 52 : 44
  readonly property real textLeft: 14 + indent + (icon !== "" ? 38 : 0)
  PaneIcon {
    visible: shortcutRow.icon !== ""
    view: shortcutRow.view
    flat: true
    x: 14 + shortcutRow.indent
    y: (shortcutRow.restHeight - height) / 2
    width: 26
    height: 26
    glyph: shortcutRow.icon
    tint: shortcutRow.iconTint
  }
  readonly property bool recording: shortcutRow.keybinds.recordingId === entry.id
  readonly property bool asking: shortcutRow.keybinds.pendingId === entry.id && shortcutRow.keybinds.pendingConflict !== ""
  Layout.fillWidth: true
  implicitHeight: restHeight + (asking ? 22 : 0)
  Behavior on implicitHeight { MotionAnimation { theme: shortcutRow.view.host.theme; pace: "standard" } }
  // The warning line sits below the resting height; clipped, it rolls out
  // with the row instead of spilling over the next one.
  clip: true

  Column {
    anchors.left: parent.left
    anchors.leftMargin: shortcutRow.textLeft
    anchors.right: keysField.left
    anchors.rightMargin: 10
    y: (shortcutRow.restHeight - height) / 2
    spacing: 2
    Text {
      width: parent.width
      text: shortcutRow.entry.label
      elide: Text.ElideRight
      color: shortcutRow.view.text
      font.family: shortcutRow.view.host.theme.textFontFamily
      font.letterSpacing: shortcutRow.view.host.theme.tracking(shortcutRow.view.host.theme.textFontFamily, shortcutRow.view.detailFontSize)
      font.pixelSize: shortcutRow.view.detailFontSize
      font.weight: shortcutRow.detail !== "" ? Font.Medium : Font.Normal
    }
    Text {
      width: parent.width
      visible: shortcutRow.detail !== ""
      text: shortcutRow.detail
      elide: Text.ElideRight
      color: shortcutRow.view.textMuted
      font.family: shortcutRow.view.host.theme.textFontFamily
      font.letterSpacing: shortcutRow.view.host.theme.tracking(shortcutRow.view.host.theme.textFontFamily, shortcutRow.view.detailCaptionFontSize)
      font.pixelSize: shortcutRow.view.detailCaptionFontSize
    }
  }
  Rectangle {
    id: keysField
    anchors.right: parent.right
    anchors.rightMargin: shortcutRow.boxed ? 14 : 10
    y: (shortcutRow.restHeight - height) / 2
    readonly property bool caps: !shortcutRow.recording && shortcutRow.entry.keys !== ""
    width: shortcutRow.boxed ? shortcutRow.fieldWidth
      : Math.max(shortcutRow.recording ? 150 : 0, (caps ? keycaps.implicitWidth : keysText.implicitWidth) + (caps ? 8 : 16))
    height: 28
    radius: 6
    scale: keysMouse.pressed ? 0.98 : 1
    Behavior on scale { MotionAnimation { theme: shortcutRow.view.host.theme; pace: keysMouse.pressed ? "press" : "standard" } }
    // Cross-fades with Cancel and Replace while a conflict is asked about.
    opacity: shortcutRow.asking ? 0 : 1
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: shortcutRow.view.host.theme; pace: shortcutRow.asking ? "exit" : "fade"; curve: "fade" } }
    color: shortcutRow.recording ? shortcutRow.view.host.theme.accentFill("soft")
      : shortcutRow.boxed ? shortcutRow.view.host.theme.fill(keysMouse.containsMouse ? "subtle" : "quiet")
      : keysMouse.containsMouse && !caps ? shortcutRow.view.well : shortcutRow.view.host.theme.withAlpha(shortcutRow.view.well, 0)
    // Boxed, it's a field as the text fields and pop-ups beside it.
    border.width: shortcutRow.boxed && !shortcutRow.recording ? 1 : 0
    border.color: shortcutRow.view.host.theme.fill("raised")
    Behavior on width { MotionAnimation { theme: shortcutRow.view.host.theme; pace: "standard" } }
    Behavior on color { MotionColorAnimation { theme: shortcutRow.view.host.theme } }
    // Focus ring: settles in from slightly larger, like macOS's.
    Rectangle {
      anchors.centerIn: parent
      width: parent.width + 6
      height: parent.height + 6
      radius: parent.radius + 3
      color: "transparent"
      border.width: 3
      border.color: shortcutRow.view.host.theme.accentFill("ring")
      opacity: shortcutRow.recording ? 1 : 0
      scale: shortcutRow.recording ? 1 : 1.12
      Behavior on opacity { MotionAnimation { theme: shortcutRow.view.host.theme; pace: "fade"; curve: "fade" } }
      Behavior on scale { MotionAnimation { theme: shortcutRow.view.host.theme; pace: "standard" } }
    }
    // The keys as keycaps, as macOS shows shortcuts, joined by a quiet "+".
    Row {
      id: keycaps
      anchors.centerIn: parent
      visible: keysField.caps
      spacing: shortcutRow.boxed ? 6 : 4
      Repeater {
        model: keysField.caps ? shortcutRow.keybinds.shortcutText(shortcutRow.entry.keys).split(" + ") : []
        delegate: Row {
          id: capGroup
          required property string modelData
          required property int index
          spacing: 6
          Text {
            visible: shortcutRow.boxed && capGroup.index > 0
            anchors.verticalCenter: parent.verticalCenter
            text: "+"
            color: shortcutRow.view.textMuted
            font.family: shortcutRow.view.host.theme.textFontFamily
            font.pixelSize: shortcutRow.view.detailCaptionFontSize
          }
          Rectangle {
            id: cap
            readonly property string modelData: capGroup.modelData
            // A single-character key (",") still reads as a key, not a mark.
            width: Math.max(26, capText.implicitWidth + 14)
            height: shortcutRow.boxed ? 22 : 26
            radius: shortcutRow.view.host.theme.radii.small
            color: shortcutRow.view.host.theme.solid(keysMouse.containsMouse ? "stronger" : "raised")
            border.width: 1
            border.color: shortcutRow.view.host.theme.fill("subtle")
            Behavior on color { MotionColorAnimation { theme: shortcutRow.view.host.theme } }
            // The key's lower edge, as a keycap's.
            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.leftMargin: parent.radius / 2
              anchors.rightMargin: parent.radius / 2
              height: 1
              color: Qt.rgba(0, 0, 0, 0.35)
            }
            Text {
              id: capText
              anchors.centerIn: parent
              text: cap.modelData
              color: shortcutRow.view.text
              font.family: shortcutRow.view.host.theme.textFontFamily
              font.letterSpacing: shortcutRow.view.host.theme.tracking(shortcutRow.view.host.theme.textFontFamily, shortcutRow.view.detailCaptionFontSize)
              font.pixelSize: shortcutRow.view.detailCaptionFontSize
              font.weight: Font.DemiBold
            }
          }
        }
      }
    }
    Text {
      id: keysText
      visible: !keysField.caps
      anchors.centerIn: parent
      text: shortcutRow.recording ? (shortcutRow.keybinds.recordHint || "Type Shortcut") : shortcutRow.keybinds.shortcutText(shortcutRow.entry.keys)
      color: shortcutRow.recording ? shortcutRow.view.accent
        : shortcutRow.entry.keys === "" ? shortcutRow.view.textMuted : shortcutRow.view.text
      font.family: shortcutRow.view.host.theme.textFontFamily
      font.letterSpacing: shortcutRow.view.host.theme.tracking(shortcutRow.view.host.theme.textFontFamily, shortcutRow.view.detailFontSize)
      font.pixelSize: shortcutRow.view.detailFontSize
      Behavior on color { MotionColorAnimation { theme: shortcutRow.view.host.theme } }
    }
    MouseArea {
      id: keysMouse
      anchors.fill: parent
      // Still drawn while it fades out under Cancel and Replace; not clickable.
      enabled: shortcutRow.editable && !shortcutRow.asking
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: shortcutRow.recording ? shortcutRow.keybinds.stopRecording() : shortcutRow.keybinds.startRecording(shortcutRow.entry.id)
    }
  }
  Row {
    anchors.right: parent.right
    anchors.rightMargin: 10
    y: (shortcutRow.restHeight - 28) / 2
    spacing: 6
    opacity: shortcutRow.asking ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: shortcutRow.view.host.theme; pace: shortcutRow.asking ? "fade" : "exit"; curve: "fade" } }
    SettingsButton { view: shortcutRow.view; label: "Cancel"; onClicked: shortcutRow.keybinds.cancelPending() }
    SettingsButton { view: shortcutRow.view; label: "Replace"; primary: true; onClicked: shortcutRow.keybinds.applyPending() }
  }
  Row {
    x: shortcutRow.textLeft
    y: shortcutRow.restHeight - 2
    spacing: 5
    opacity: shortcutRow.asking ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: shortcutRow.view.host.theme; pace: shortcutRow.asking ? "fade" : "exit"; curve: "fade" } }
    Text {
      text: "󰀪"
      color: "#febc2e"
      font.family: shortcutRow.view.host.theme.fontFamily
      font.pixelSize: shortcutRow.view.host.theme.px(12)
    }
    Text {
      text: shortcutRow.keybinds.shortcutText(shortcutRow.keybinds.pendingKeys) + " is used by " + shortcutRow.keybinds.pendingConflict
      color: shortcutRow.view.textMuted
      font.family: shortcutRow.view.host.theme.textFontFamily
      font.letterSpacing: shortcutRow.view.host.theme.tracking(shortcutRow.view.host.theme.textFontFamily, shortcutRow.view.detailCaptionFontSize)
      font.pixelSize: shortcutRow.view.detailCaptionFontSize
    }
  }
  Rectangle {
    visible: !shortcutRow.last
    anchors.left: parent.left
    anchors.leftMargin: shortcutRow.indent
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: 1
    color: shortcutRow.view.divider
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/pages/KeybindsPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/pages/KeybindsPage.qml <<'ESHOS_FILE'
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
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/pages/BluetoothPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/pages/BluetoothPage.qml <<'ESHOS_FILE'
import QtQuick
import "../controls"

SettingsGroup {
  id: page
  readonly property var controls: view.deviceControls
  visible: view.currentPage === "Bluetooth"
  title: "Bluetooth"
  footer: controls.btAdapter ? "" : "No Bluetooth adapter available."

  SettingsRow {
    view: page.view
    visible: !!page.controls.btAdapter
    label: "Bluetooth"
    icon: "󰂯"
    SettingsSwitch {
      view: page.view
      checked: !!(page.controls.btAdapter && page.controls.btAdapter.enabled)
      onToggled: function(enabled) { page.controls.setBluetooth(enabled) }
    }
  }
  SettingsRow {
    view: page.view
    visible: !!page.controls.btAdapter
    label: "Devices"
    icon: "󰋋"
    last: true
    SettingsButton {
      view: page.view
      label: "Manage ›"
      onClicked: page.view.host.view = "bluetooth"
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/pages/OsSettingsPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/pages/OsSettingsPage.qml <<'ESHOS_FILE'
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
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/pages/PowerPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/pages/PowerPage.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick.Layouts
import "../controls"

ColumnLayout {
  id: page
  required property var view
  readonly property var controls: view.deviceControls
  readonly property bool shown: visible && view.active
  property string chargeState: ""
  property bool profilesAvailable: false
  property string error: ""
  visible: view.currentPage === "Power & Battery"
  Layout.fillWidth: true
  spacing: 20

  onShownChanged: if (shown) {
    profileCheck.running = true
    if (controls.hasBattery) readCharge.running = true
  }

  Process {
    id: profileCheck
    command: ["powerprofilesctl", "get"]
    onExited: function(code) { page.profilesAvailable = code === 0 }
  }
  Process {
    id: readCharge
    command: ["eshos-battery-limit", "status"]
    stdout: StdioCollector { onStreamFinished: page.chargeState = text.trim() }
  }
  Process {
    id: applyPower
    onExited: function(code) {
      page.error = code === 0 ? "" : "Couldn’t apply the power setting."
      if (page.controls.hasBattery) readCharge.running = true
    }
  }
  function apply(command) {
    if (applyPower.running) return
    error = ""
    applyPower.command = command
    applyPower.running = true
  }

  SettingsGroup {
    view: page.view
    visible: page.profilesAvailable || page.controls.hasBattery
    title: "Power and charging"
    footer: page.error
    SettingsRow {
      view: page.view
      visible: page.profilesAvailable
      label: "Power profile"
      icon: "󰾆"
      last: !page.controls.hasBattery
      SettingsPopUp {
        view: page.view
        enabled: !applyPower.running
        options: page.controls.profileNames.filter(function(name) {
          return name !== "performance" || PowerProfiles.hasPerformanceProfile
        }).map(function(name) { return { label: page.controls.profileLabels[name], value: name } })
        value: page.controls.profileName
        onPicked: function(name) { page.apply(["eshos-powerprofiles-set", "autodetect", name]) }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.controls.hasBattery
      label: "Battery level"
      icon: "󰁹"
      detail: page.controls.batteryPercent + "%" + (page.controls.charging ? " · On AC power" : "")
      last: !chargeLimit.visible
    }
    SettingsRow {
      id: chargeLimit
      view: page.view
      visible: page.controls.hasBattery && page.chargeState !== "" && page.chargeState !== "unsupported"
      label: "Charge limit"
      detail: page.chargeState === "once" ? "Charging to 100% once" : "Limit charging on supported hardware"
      icon: "󰂄"
      last: true
      SettingsPopUp {
        view: page.view
        enabled: !applyPower.running && !readCharge.running
        options: [
          { label: "Limit charging", value: "on" },
          { label: "Charge to 100% once", value: "once" },
          { label: "Allow full charging", value: "off" }
        ]
        value: page.chargeState === "mixed" ? "on" : page.chargeState
        onPicked: function(mode) { page.apply(["eshos-battery-limit", mode]) }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/pages/SoundPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/pages/SoundPage.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import "../controls"
import "../../../addons/displays" as DisplayControls

ColumnLayout {
  id: page
  required property var view
  readonly property var controls: view.deviceControls
  visible: view.currentPage === "Sound"
  Layout.fillWidth: true
  spacing: 20

  PwObjectTracker { objects: page.visible && page.view.active && page.controls.sink ? [page.controls.sink] : [] }

  Repeater {
    model: ["Output", "Input"]
    delegate: SettingsGroup {
      id: sound
      required property string modelData
      readonly property bool output: modelData === "Output"
      readonly property var node: output ? page.controls.sink : page.controls.microphoneSource
      readonly property var devices: output ? page.controls.outputs : page.controls.inputs
      readonly property bool ready: !!(node && node.audio && node.ready)
      view: page.view
      title: modelData
      footer: ready ? "" : "No audio device available."

      SettingsRow {
        view: page.view
        visible: sound.devices.length > 0 && sound.ready
        label: sound.output ? "Speakers" : "Microphone"
        icon: sound.output ? "󰓃" : "󰍬"
        SettingsPopUp {
          view: page.view
          options: sound.devices.map(function(device) {
            var name = device.description || device.nickname || device.name || "Audio device"
            return { label: name, short: name.length > 24 ? name.slice(0, 23) + "…" : name, value: device.id }
          })
          value: sound.node ? sound.node.id : -1
          onPicked: function(id) {
            var device = sound.devices.find(function(candidate) { return candidate.id === id })
            if (!device) return
            if (sound.output) Pipewire.preferredDefaultAudioSink = device
            else Pipewire.preferredDefaultAudioSource = device
          }
        }
      }
      SettingsRow {
        view: page.view
        visible: sound.ready
        label: "Volume"
        detail: sound.ready ? Math.round(sound.node.audio.volume * 100) + "%" : ""
        icon: "󰕾"
        DisplayControls.PaneSlider {
          view: page.view
          width: page.view.controlWidth
          height: implicitHeight
          value: sound.ready ? sound.node.audio.volume : 0
          onMoved: function(level) { if (sound.ready) sound.node.audio.volume = level }
        }
      }
      SettingsRow {
        view: page.view
        visible: sound.ready
        label: "Mute"
        icon: "󰖁"
        last: true
        SettingsSwitch {
          view: page.view
          checked: sound.ready && sound.node.audio.muted
          onToggled: function(muted) { if (sound.ready) sound.node.audio.muted = muted }
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/Views.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/Views.qml <<'ESHOS_FILE'
import QtQuick
import "../components"
import "control-center"
import "bluetooth"
import "wifi"
import "power"
import "launcher"
import "themes"
import "wallpapers"
import "emoji"
import "reminder"
import "keybinds"
import "clipboard"
import "menu"
import "player"
import "settings"
import "notifications"
import "../addons/tray"

// Every view the island can open. Each is a Surface: its name (also its IPC
// route: `eshos-shell guilhermerisu.island show <name>`), how wide the
// island gets, its padding, and the view itself. Adding a view means adding
// its folder under views/ and one Surface here. Enabled addons' views are
// added at the end (see addons/Addon.qml).
Item {
  id: views
  required property var host

  readonly property var surfaces: [controlsSurface, wifiSurface, bluetoothSurface, themesSurface, wallpapersSurface, appsSurface, powerSurface, emojiSurface, reminderSurface, keybindsSurface, clipboardSurface, menuSurface, trayMenuSurface, playerSurface, settingsSurface, notificationsSurface]
  function surfaceFor(name) {
    for (var i = 0; i < surfaces.length; i++) if (surfaces[i].viewName === name) return surfaces[i]
    for (var j = 0; j < addonSurfaces.count; j++) {
      var surface = addonSurfaces.itemAt(j)
      if (surface && surface.viewName === name) return surface
    }
    return null
  }

  // The control center's height cap: the one dragged out on its handle (0 =
  // the default 780), within the screen, plus some room while editing for the
  // zones' bars and the add panel. The island sits 8 px under the top edge, so
  // `screenMargin` leaves the same below it. `dragMax` is the live value
  // while the handle is held (-1 otherwise).
  readonly property real screenMargin: 60
  readonly property real screenLimit: Math.max(260, Window.height - screenMargin)
  readonly property real editRoom: controlCenter.editMode ? 100 : 0
  property real dragMax: -1
  readonly property real chosenMax: dragMax >= 0 ? dragMax
    : views.host.settings.controlCenterMaxHeight > 0 ? views.host.settings.controlCenterMaxHeight : 780
  readonly property real controlsMaxHeight: Math.min(Math.max(260, Math.min(chosenMax, screenLimit)) + editRoom, screenLimit)

  Surface {
    id: controlsSurface
    host: views.host
    viewName: "controls"
    // Follows the columns the control center shows.
    fixedWidth: controlCenter.islandWidth
    maxHeight: views.controlsMaxHeight
    // Taller than the island allows (many controls added): scrolls, so the
    // notifications under them stay in reach.
    Flickable {
      id: controlsScroll
      // Wider than the view by the island's padding, so what pokes out of the
      // control center (a notification's × sits on its corner) isn't cut.
      readonly property real bleed: 12
      anchors.fill: parent
      anchors.leftMargin: -bleed
      anchors.rightMargin: -bleed
      implicitWidth: controlCenter.implicitWidth
      implicitHeight: controlCenter.implicitHeight
      contentWidth: width
      contentHeight: controlCenter.implicitHeight
      flickableDirection: Flickable.VerticalFlick
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      // Not while editing: dragging a control would flick the page instead.
      interactive: contentHeight > height && !controlCenter.editMode
      function scrollTo(y) { contentY = Math.max(0, Math.min(contentHeight - height, y)) }
      // Not left past the end when what's in it gets shorter (a zone removed).
      onContentHeightChanged: scrollTo(contentY)
      onHeightChanged: scrollTo(contentY)
      // Editing keeps the flick off (it would steal the drags), so the wheel
      // scrolls by hand: a tall layout in one column would be cut off.
      WheelHandler {
        enabled: controlCenter.editMode
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: function(event) { controlsScroll.scrollTo(controlsScroll.contentY - event.angleDelta.y / 2) }
      }
      // More below: what's there fades into the island instead of being cut.
      Rectangle {
        parent: controlsScroll
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 28
        opacity: controlsScroll.contentY < controlsScroll.contentHeight - controlsScroll.height - 1 ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { MotionAnimation { theme: views.host.theme; pace: "fade"; curve: "fade" } }
        gradient: Gradient {
          GradientStop { position: 0; color: views.host.theme.withAlpha(views.host.theme.background, 0) }
          GradientStop { position: 1; color: views.host.theme.background }
        }
      }
      OverlayScrollbar { flickable: controlsScroll; parent: controlsScroll; theme: views.host.theme }
      ControlCenter { id: controlCenter; host: views.host; active: controlsSurface.active; surfacePadding: controlsSurface.padding; x: controlsScroll.bleed; width: controlsScroll.width - 2 * controlsScroll.bleed
        // From the top each time it opens, and as edit mode starts.
        onActiveChanged: if (active) controlsScroll.contentY = 0
        onEditModeChanged: controlsScroll.contentY = 0
      }
    }
  }

  Surface {
    id: wifiSurface
    host: views.host
    viewName: "wifi"
    fixedWidth: 480
    WifiView { host: views.host; active: wifiSurface.active; anchors.fill: parent }
  }

  Surface {
    id: bluetoothSurface
    host: views.host
    viewName: "bluetooth"
    fixedWidth: 480
    BluetoothView { host: views.host; active: bluetoothSurface.active; anchors.fill: parent }
  }

  Surface {
    id: themesSurface
    host: views.host
    viewName: "themes"
    fixedWidth: 820
    padding: 20
    ThemeSwitcher { host: views.host; active: themesSurface.active; anchors.fill: parent }
  }

  Surface {
    id: wallpapersSurface
    host: views.host
    viewName: "wallpapers"
    fixedWidth: 820
    padding: 20
    WallpaperSwitcher { host: views.host; active: wallpapersSurface.active; anchors.fill: parent }
  }

  Surface {
    id: appsSurface
    host: views.host
    viewName: "apps"
    fixedWidth: 600
    AppLauncher { id: appLauncher; host: views.host; active: appsSurface.active; anchors.fill: parent }
  }

  Surface {
    id: emojiSurface
    host: views.host
    viewName: "emoji"
    fixedWidth: 600
    EmojiPicker { host: views.host; active: emojiSurface.active; anchors.fill: parent }
  }

  Surface {
    id: reminderSurface
    host: views.host
    viewName: "reminder"
    fixedWidth: 600
    ReminderView { host: views.host; active: reminderSurface.active; anchors.fill: parent }
  }

  Surface {
    id: keybindsSurface
    host: views.host
    viewName: "keybinds"
    fixedWidth: 700
    KeybindList { host: views.host; active: keybindsSurface.active; anchors.fill: parent }
  }

  Surface {
    id: clipboardSurface
    host: views.host
    viewName: "clipboard"
    fixedWidth: 780
    ClipboardList { host: views.host; active: clipboardSurface.active; anchors.fill: parent }
  }

  Surface {
    id: menuSurface
    host: views.host
    viewName: "menu"
    fixedWidth: 520
    EshosMenu { id: menuView; host: views.host; launcher: appLauncher; active: menuSurface.active; anchors.fill: parent }
  }

  // A tray app's menu, opened from the hover capsules (see HoverCapsules)
  // whether or not the tray addon is on.
  Surface {
    id: trayMenuSurface
    host: views.host
    viewName: "trayMenu"
    fixedWidth: 440
    TrayList { host: views.host; active: trayMenuSurface.active; anchors.fill: parent }
  }

  Surface {
    id: playerSurface
    host: views.host
    viewName: "player"
    fixedWidth: 440
    padding: 24
    PlayerView { host: views.host; active: playerSurface.active; anchors.fill: parent }
  }

  // Just the notification history, opened from the hover capsules' bell.
  Surface {
    id: notificationsSurface
    host: views.host
    viewName: "notifications"
    fixedWidth: 440
    NotificationsView { host: views.host; active: notificationsSurface.active; anchors.fill: parent }
  }

  Surface {
    id: settingsSurface
    host: views.host
    viewName: "settings"
    fixedWidth: 780
    // SettingsView pads itself, so its sidebar can run to the island's edge.
    padding: 0
    SettingsView { host: views.host; osMenu: menuView; deviceControls: controlCenter.controls; active: settingsSurface.active; anchors.fill: parent }
  }

  Surface {
    id: powerSurface
    host: views.host
    viewName: "power"
    padding: 18
    PowerMenu { host: views.host; active: powerSurface.active; anchors.fill: parent }
  }

  Repeater {
    id: addonSurfaces
    model: views.host.addons.views
    delegate: Surface {
      required property var modelData
      // Its item's own size, if it has one, over its entry's.
      readonly property var own: view && view.item
      host: views.host
      viewName: modelData.name
      fixedWidth: own && own.surfaceWidth !== undefined ? own.surfaceWidth : modelData.width || 0
      padding: own && own.surfacePadding !== undefined ? own.surfacePadding
        : modelData.padding === undefined ? 16 : modelData.padding
      cornerRadius: own && own.surfaceRadius !== undefined ? own.surfaceRadius : 0
      Loader { anchors.fill: parent; sourceComponent: modelData.component }
    }
  }

  // The grip under the control center: drag it to set how tall the island may
  // grow (the rest scrolls), double-click for the default. It rides the
  // island's bottom edge, inside the surface's padding, so it never overlaps
  // the content and stays put when the content is shorter than the cap.
  Item {
    id: resizeHandle
    visible: controlsSurface.active
    opacity: controlsSurface.opacity
    anchors.bottom: parent.bottom
    anchors.horizontalCenter: parent.horizontalCenter
    width: 72
    height: controlsSurface.padding
    // Pointer y in the window, not in the handle: the handle moves with the
    // island while it is dragged.
    property real pressY
    property real pressHeight
    property bool moved
    Rectangle {
      anchors.centerIn: parent
      width: 36; height: 5; radius: 2.5
      color: grip.containsMouse || grip.pressed ? views.host.theme.fill("stronger") : views.host.theme.fill("strong")
      Behavior on color { MotionColorAnimation { theme: views.host.theme } }
      opacity: grip.containsMouse || grip.pressed || controlCenter.editMode ? 1 : 0
      Behavior on opacity { MotionAnimation { theme: views.host.theme; pace: "fade"; curve: "fade" } }
    }
    MouseArea {
      id: grip
      anchors.fill: parent
      hoverEnabled: true
      preventStealing: true
      cursorShape: Qt.SizeVerCursor
      onPressed: function(mouse) {
        resizeHandle.pressY = mapToItem(null, mouse.x, mouse.y).y
        // The height shown, which is under the cap when the content is short.
        resizeHandle.pressHeight = controlsSurface.islandHeight
        resizeHandle.moved = false
      }
      onPositionChanged: function(mouse) {
        if (!pressed) return
        var dy = mapToItem(null, mouse.x, mouse.y).y - resizeHandle.pressY
        if (!resizeHandle.moved && Math.abs(dy) < 2) return
        resizeHandle.moved = true
        views.dragMax = Math.max(260, Math.min(resizeHandle.pressHeight + dy - views.editRoom, views.screenLimit - views.editRoom))
      }
      onReleased: {
        if (views.dragMax >= 0) views.host.settings.controlCenterMaxHeight = Math.round(views.dragMax)
        views.dragMax = -1
      }
      onCanceled: views.dragMax = -1
      onDoubleClicked: views.host.settings.controlCenterMaxHeight = 0
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/menu/EshosMenu.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/menu/EshosMenu.qml <<'ESHOS_FILE'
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
  readonly property var providers: ({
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
  })
  Process {
    id: providerProc
    property string menuId: ""
    property string providerKey: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: menu.mergeProviderRows(text, providerProc.menuId, providerProc.providerKey)
    }
  }
  function loadProvider(id) {
    var entry = MenuModel.item(items_, id)
    var spec = entry && entry.provider ? providers[entry.provider] : null
    if (!spec || providerProc.running) return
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
      rows.push({ id: rowId, parent: menuId, kind: "action", icon: value === current ? "✓" : spec.icon,
        label: label, title: "", target: "", description: "", action: spec.actionFor(value),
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
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/companion/system-bindings.py
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/companion/system-bindings.py <<'ESHOS_FILE'
#!/usr/bin/env python3
"""Edit literal shortcuts in the user's Hyprland Lua file without running it."""

import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

TOKENS = re.compile(
    r"--\[(?P<comment_eq>=*)\[[\s\S]*?\](?P=comment_eq)\]"
    r"|--[^\r\n]*"
    r"|\[(?P<string_eq>=*)\[[\s\S]*?\](?P=string_eq)\]"
    r"""|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'"""
    r"|[A-Za-z_][A-Za-z_0-9]*|[^\s]"
)
LITERAL = re.compile(r"""["'][^"'\\\r\n]+["']""")
MODS = ("SUPER", "SHIFT", "CTRL", "ALT")
ALIASES = {"CONTROL": "CTRL", "META": "SUPER", "WIN": "SUPER",
           "LOGO": "SUPER", "MOD4": "SUPER", "PAGE_UP": "PRIOR",
           "PAGE_DOWN": "NEXT", "GRAVE": "~"}


def normalized(keys):
    words = [ALIASES.get(word, word) for word in re.findall(r"[^+\s]+", keys.upper())]
    if not words:
        return ""
    return " + ".join([mod for mod in MODS if mod in words[:-1]] + words[-1:])


def bindings(source):
    tokens = [t for t in TOKENS.finditer(source) if not t[0].startswith("--")]
    words = [t[0] for t in tokens]
    for index, token in enumerate(tokens):
        if token[0] == "for" and words[index + 4:index + 8] == ["in", "ipairs", "(", "{"]:
            end = index + 8
            literals = []
            while end + 1 < len(words) and LITERAL.fullmatch(words[end]):
                literals.append(tokens[end])
                end += 1
                if words[end] != ",":
                    break
                end += 1
            if words[end:end + 6] == ["}", ")", "do", "bind", "(", words[index + 3]]:
                start = token.start()
                if not source[source.rfind("\n", 0, start) + 1:start].strip():
                    for literal in literals:
                        yield normalized(literal[0][1:-1]), start, literal
            continue
        if token[0] != "bind" or index + 3 >= len(tokens):
            continue
        start = token.start()
        if index >= 2 and tokens[index - 1][0] == ".":
            if tokens[index - 2][0] not in {"o", "hl"}:
                continue
            start = tokens[index - 2].start()
        if source[source.rfind("\n", 0, start) + 1:start].strip():
            continue
        paren, literal, comma = tokens[index + 1:index + 4]
        if paren[0] != "(" or comma[0] != "," or not LITERAL.fullmatch(literal[0]):
            continue
        yield normalized(literal[0][1:-1]), start, literal


def set_binding(path, source, entries, old, new):
    if not re.fullmatch(r"(?:[A-Z]+ \+ )*[A-Z0-9_]+", new):
        raise ValueError("Press a new key combination to change this shortcut.")
    matches = [(start, literal) for keys, start, literal in entries if keys == old]
    if len(matches) != 1:
        raise ValueError("This shortcut has no unique literal binding in bindings.lua.")
    if any(keys == normalized(new) for keys, _, _ in entries):
        raise ValueError("That shortcut is already in bindings.lua.")
    start, literal = matches[0]
    # Keep the inherited shortcut suppressed when moving an override.
    original = literal[0]
    indent = source[source.rfind("\n", 0, start) + 1:start]
    newline = "\r\n" if "\r\n" in source else "\n"
    updated = (source[:start] + f"hl.unbind({original})" + newline + indent + source[start:literal.start()]
               + json.dumps(new) + source[literal.end():])
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".bindings-", suffix=".lua", delete=False) as tmp:
        staging = Path(tmp.name)
        tmp.write(updated.encode())
        os.fchmod(tmp.fileno(), stat.S_IMODE(path.stat().st_mode))
    try:
        checked = subprocess.run(["luac", "-p", staging], capture_output=True)
        if checked.returncode:
            raise ValueError("The Lua syntax check failed. bindings.lua was not changed.")
        if path.read_bytes() != source.encode():
            raise ValueError("bindings.lua changed while recording. Try again.")
        staging.replace(path)
    finally:
        staging.unlink(missing_ok=True)


def main():
    command, filename, *args = sys.argv[1:]
    path = Path(filename).resolve(strict=True)
    source = path.read_bytes().decode()
    entries = list(bindings(source))
    if command == "list":
        from collections import Counter
        counts = Counter(keys for keys, _, _ in entries)
        for keys, count in counts.items():
            if count == 1:
                print(keys)
    elif command == "set":
        set_binding(path, source, entries, *args)
        reload = subprocess.run(["hyprctl", "reload", "config-only"], capture_output=True)
        if reload.returncode or reload.stdout.strip() != b"ok":
            raise ValueError("Saved bindings.lua. Hyprland could not reload the config.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
ESHOS_FILE

# source: desktop/default/eshos/eshos-menu.jsonc
put 644 /usr/share/eshos/default/eshos/eshos-menu.jsonc <<'ESHOS_FILE'
// The eshOS menu. Add your own entries in ~/.config/eshos/extensions/eshos-menu.jsonc.
{
  "apps": {"icon":"󰀻","label":"Apps","aliases":["app","applications"],"action":"eshos-shell guilhermerisu.island apps"},
  "appearance": {"icon":"󰏘","label":"Appearance","aliases":["style"]},
  "trigger": {"icon":"󱓞","label":"Trigger"},
  "urls": {"icon":"󰌷","label":"URL Shortcuts","aliases":["url","urls","shortcut","shortcuts","bookmarks"]},
  "setup": {"icon":"","label":"Setup","aliases":["settings"]},
  "install": {"icon":"󰉉","label":"Install"},
  "remove": {"icon":"󰭌","label":"Remove","aliases":["uninstall"]},
  "update": {"icon":"","label":"Update","aliases":["restart","refresh"]},
  "learn": {"icon":"󰧑","label":"Learn"},
  "system": {"icon":"","label":"System","aliases":["power-menu"],"action":"eshos-shell guilhermerisu.island power"},
  "system.about": {"icon":"","label":"About","aliases":["about"],"action":"eshos-launch-about"},
  "system.screensaver": {"icon":"󱄄","label":"Screensaver","action":"eshos-launch-screensaver force"},
  "system.lock": {"icon":"","label":"Lock","action":"eshos-system-lock"},
  "system.suspend": {"icon":"󰒲","label":"Sleep","aliases":["suspend"],"when":"! eshos-toggle-enabled suspend-off && ! eshos-sleep-disabled","action":"systemctl suspend"},
  "system.hibernate": {"icon":"󰤁","label":"Hibernate","when":"eshos-hibernation-available && ! eshos-sleep-disabled","action":"systemctl hibernate"},
  "system.logout": {"icon":"󰍃","label":"Logout","action":"eshos-system logout"},
  "system.snapshots": {"icon":"󰁯","label":"Snapshots","when":"[[ -n $(eshos-snapshot list) ]]","provider":"snapshots"},
  "system.reboot": {"icon":"󰜉","label":"Reboot","alt":"system.firmware","action":"eshos-system reboot"},
  "system.firmware": {"icon":"󰘚","label":"Reboot to BIOS","description":"Restart into the UEFI firmware setup","when":"[[ -d /sys/firmware/efi ]]","action":"eshos-system firmware"},
  "system.shutdown": {"icon":"󰐥","label":"Shutdown","action":"eshos-system shutdown"},
  "learn.keybindings": {"icon":"","label":"Keybindings","action":"eshos-shell guilhermerisu.island show keybinds"},
  "appearance.theme": {"icon":"󰸌","label":"Theme","aliases":["theme","themes"],"action":"eshos-shell guilhermerisu.island themes"},
  "appearance.background": {"icon":"","label":"Background","aliases":["background","wallpaper"],"action":"eshos-shell guilhermerisu.island wallpapers"},
  "appearance.font": {"icon":"","label":"Font","provider":"fonts"},
  "appearance.icons": {"icon":"󰠱","label":"Icons","action":"icons=$(eshos-icons-switcher); [[ -n $icons ]] && eshos-icons-set \"$icons\""},
  "appearance.windows": {"icon":"󰖲","label":"Windows"},
  "appearance.windows.gaps-on": {"icon":"","label":"Window Gaps On","when":"eshos-hyprland-toggle-enabled window-no-gaps","action":"eshos-hyprland-window-gaps-toggle"},
  "appearance.windows.gaps-off": {"icon":"","label":"Window Gaps Off","when":"! eshos-hyprland-toggle-enabled window-no-gaps","action":"eshos-hyprland-window-gaps-toggle"},
  "appearance.windows.corners": {"icon":"󰘇","label":"Window Corners"},
  "appearance.windows.corners.theme": {"icon":"󰏘","label":"Theme Corners","checked":"[[ $(eshos-hyprland-corners) == \"theme\" ]]","action":"eshos-hyprland-corners theme"},
  "appearance.windows.corners.sharp": {"icon":"󰝣","label":"Sharp Corners","checked":"[[ $(eshos-hyprland-corners) == \"sharp\" ]]","action":"eshos-hyprland-corners sharp"},
  "appearance.windows.corners.rounded": {"icon":"󰘇","label":"Rounded Corners","checked":"[[ $(eshos-hyprland-corners) == \"rounded\" ]]","action":"eshos-hyprland-corners rounded"},
  "appearance.windows.transparency": {"icon":"󰂵","label":"Window Opacity"},
  "appearance.windows.transparency.opaque": {"icon":"󰝤","label":"Opaque Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"opaque\" ]]","action":"eshos-hyprland-window-transparency opaque"},
  "appearance.windows.transparency.transparent": {"icon":"󰝣","label":"Transparent Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"transparent\" ]]","action":"eshos-hyprland-window-transparency transparent"},
  "appearance.windows.transparency.glassy": {"icon":"󰂵","label":"Glassy Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"glassy\" ]]","action":"eshos-hyprland-window-transparency glassy"},
  "appearance.windows.one-window-ratio-on": {"icon":"","label":"1-Window Ratio On","when":"! eshos-hyprland-toggle-enabled single-window-aspect-ratio","action":"eshos-hyprland-window-single-square-aspect-toggle"},
  "appearance.windows.one-window-ratio-off": {"icon":"","label":"1-Window Ratio Off","when":"eshos-hyprland-toggle-enabled single-window-aspect-ratio","action":"eshos-hyprland-window-single-square-aspect-toggle"},
  "appearance.branding": {"icon":"","iconFont":"eshos","label":"Branding"},
  "appearance.branding.screensaver": {"icon":"󱄄","label":"Screensaver"},
  "appearance.branding.about": {"icon":"","label":"About"},
  "appearance.branding.about.text": {"icon":"","label":"Edit Text","action":"eshos-branding-about text"},
  "appearance.branding.about.image": {"icon":"","label":"Set From Image","action":"eshos-branding-about image"},
  "appearance.branding.about.default": {"icon":"","label":"Restore Default","action":"eshos-branding-about reset"},
  "appearance.branding.screensaver.text": {"icon":"","label":"Edit Text","action":"eshos-branding-screensaver text"},
  "appearance.branding.screensaver.image": {"icon":"","label":"Set From Image","action":"eshos-branding-screensaver image"},
  "appearance.branding.screensaver.default": {"icon":"","label":"Restore Default","action":"eshos-branding-screensaver reset"},
  "appearance.workspace-layout": {"icon":"󱂬","label":"Workspace Layout","title":"Default Workspace Layout"},
  "appearance.workspace-layout.dwindle": {"icon":"󱓻","label":"Tiling","checked":"[[ $(eshos-hyprland-workspace-layout-default) == \"dwindle\" ]]","action":"eshos-hyprland-workspace-layout-default dwindle"},
  "appearance.workspace-layout.scrolling": {"icon":"󰝥","label":"Scrolling","checked":"[[ $(eshos-hyprland-workspace-layout-default) == \"scrolling\" ]]","action":"eshos-hyprland-workspace-layout-default scrolling"},
  "appearance.animations-on": {"icon":"󰗘","label":"Animations On","when":"eshos-hyprland-animations-off","action":"eshos-toggle-animations"},
  "appearance.animations-off": {"icon":"󰗘","label":"Animations Off","when":"! eshos-hyprland-animations-off","action":"eshos-toggle-animations"},
  "trigger.toggle": {"icon":"󰔎","label":"Toggle","aliases":["toggle","toggles"]},
  "trigger.toggle.idle-lock-on": {"icon":"","label":"Stay Awake","when":"[[ ! -f ~/.local/state/eshos/indicators/stay-awake ]]","action":"eshos-toggle-idle"},
  "trigger.toggle.idle-lock-off": {"icon":"","label":"Allow Sleep","when":"[[ -f ~/.local/state/eshos/indicators/stay-awake ]]","action":"eshos-toggle-idle"},
  "trigger.toggle.notifications-on": {"icon":"󰂛","label":"Notifications On","when":"[[ $(eshos-shell notifications isDnd) == on ]]","action":"eshos-toggle-notification-silencing"},
  "trigger.toggle.notifications-off": {"icon":"󰂛","label":"Silence Notifications","when":"[[ $(eshos-shell notifications isDnd) != on ]]","action":"eshos-toggle-notification-silencing"},
  "trigger.toggle.nightlight-on": {"icon":"󰔎","label":"Nightlight On","when":"[[ $(eshos-toggle-nightlight --status) != *'\"enabled\":true'* ]]","action":"eshos-toggle-nightlight"},
  "trigger.toggle.nightlight-off": {"icon":"󰔎","label":"Nightlight Off","when":"[[ $(eshos-toggle-nightlight --status) == *'\"enabled\":true'* ]]","action":"eshos-toggle-nightlight"},
  "trigger.toggle.screensaver-on": {"icon":"󱄄","label":"Screensaver On","when":"eshos-toggle-enabled screensaver-off","action":"eshos-toggle-screensaver"},
  "trigger.toggle.screensaver-off": {"icon":"󱄄","label":"Screensaver Off","when":"! eshos-toggle-enabled screensaver-off","action":"eshos-toggle-screensaver"},
  "trigger.toggle.crash-capture-on": {"icon":"󱚡","label":"Crash Capture On","when":"eshos-toggle-enabled crash-capture-off","action":"eshos-toggle-crash-capture"},
  "trigger.toggle.crash-capture-off": {"icon":"󱚡","label":"Crash Capture Off","when":"! eshos-toggle-enabled crash-capture-off","action":"eshos-toggle-crash-capture"},
  "trigger.emoji": {"icon":"","label":"Emoji","aliases":["emoji","emojis"],"action":"eshos-shell guilhermerisu.island show emoji"},
  "trigger.clipboard-history": {"icon":"󰅇","label":"Clipboard History","action":"eshos-shell shell summon eshos.clipboard"},
  "trigger.reminder": {"icon":"󰢌","label":"Reminder","aliases":["reminder"]},
  "trigger.capture": {"icon":"","label":"Capture","aliases":["capture","screenshot","screenrecord","screen-record","screenrecording"]},
  "trigger.capture.screenshot": {"icon":"","label":"Screenshot","action":"eshos-capture-screenshot"},
  "trigger.capture.screenrecord.stop": {"icon":"","label":"Stop Screenrecording","when":"eshos-capture-screenrecording --status","action":"eshos-capture-screenrecording --stop-recording"},
  "trigger.capture.screenrecord": {"icon":"","label":"Screenrecord"},
  "trigger.capture.text": {"icon":"󰴑","label":"Text","action":"eshos-capture-text"},
  "trigger.capture.qr": {"icon":"󰐲","label":"QR Code","action":"eshos-capture-qr"},
  "trigger.capture.color": {"icon":"󰃉","label":"Color","action":"pkill hyprpicker || hyprpicker -a"},
  "trigger.capture.screenrecord.no-audio": {"icon":"","label":"With no audio","action":"eshos-capture-screenrecording"},
  "trigger.capture.screenrecord.desktop-audio": {"icon":"","label":"With desktop audio","action":"eshos-capture-screenrecording --with-desktop-audio"},
  "trigger.capture.screenrecord.microphone": {"icon":"","label":"With desktop + microphone audio","action":"eshos-capture-screenrecording --with-desktop-audio --with-microphone-audio"},
  "trigger.capture.screenrecord.webcam": {"icon":"","label":"With desktop + microphone audio + webcam","when":"eshos-hw-webcam","action":"eshos-capture-screenrecording-with-webcam"},
  "trigger.transcode": {"icon":"󰧸","label":"Transcode","action":"eshos-transcode"},
  "trigger.share": {"icon":"","label":"Share","aliases":["share"]},
  "trigger.hardware": {"icon":"","label":"Hardware","aliases":["hardware","hw"]},
  "trigger.tests": {"icon":"󰓅","label":"Speed Test"},
  "trigger.hardware.laptop-display-on": {"icon":"󰛧","label":"Laptop Display On","when":"eshos-hw-laptop && eshos-hyprland-toggle-enabled internal-monitor-disable","action":"eshos-hyprland-monitor-internal toggle"},
  "trigger.hardware.laptop-display-off": {"icon":"󰛧","label":"Laptop Display Off","when":"eshos-hw-laptop && ! eshos-hyprland-toggle-enabled internal-monitor-disable","action":"eshos-hyprland-monitor-internal toggle"},
  "trigger.hardware.mirror-display-on": {"icon":"󰍹","label":"Mirror Display On","when":"eshos-hw-laptop && ! eshos-hyprland-toggle-enabled internal-monitor-mirror","action":"eshos-hyprland-monitor-internal-mirror toggle"},
  "trigger.hardware.mirror-display-off": {"icon":"󰍹","label":"Mirror Display Off","when":"eshos-hw-laptop && eshos-hyprland-toggle-enabled internal-monitor-mirror","action":"eshos-hyprland-monitor-internal-mirror toggle"},
  "trigger.hardware.hybrid-gpu-on": {"icon":"","label":"Switch to dGPU","description":"Enable hybrid dedicated GPU","when":"eshos-hw-hybrid-gpu && grep -q '\"mode\": \"Integrated\"' /etc/supergfxd.conf","action":"eshos-launch-floating-terminal-with-presentation eshos-device-gpu-hybrid"},
  "trigger.hardware.hybrid-gpu-off": {"icon":"","label":"Switch to iGPU","description":"Use integrated GPU only","when":"eshos-hw-hybrid-gpu && ! grep -q '\"mode\": \"Integrated\"' /etc/supergfxd.conf","action":"eshos-launch-floating-terminal-with-presentation eshos-device-gpu-hybrid"},
  "trigger.hardware.touchpad-on": {"icon":"󰟸","label":"Enable Touchpad","when":"eshos-hw-touchpad && [[ -f ~/.local/state/eshos/toggles/hypr/touchpad-disabled-name ]]","action":"eshos-device-touchpad"},
  "trigger.hardware.touchpad-off": {"icon":"󰟸","label":"Disable Touchpad","when":"eshos-hw-touchpad && [[ ! -f ~/.local/state/eshos/toggles/hypr/touchpad-disabled-name ]]","action":"eshos-device-touchpad"},
  "trigger.hardware.touchpad-haptics": {"icon":"󰌌","label":"Touchpad Haptics"},
  "trigger.hardware.touchpad-haptics.low": {"icon":"󰌌","label":"low","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"low\" ]]","action":"dell-xps-touchpad-haptics set low"},
  "trigger.hardware.touchpad-haptics.mid": {"icon":"󰌌","label":"mid","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"mid\" ]]","action":"dell-xps-touchpad-haptics set mid"},
  "trigger.hardware.touchpad-haptics.high": {"icon":"󰌌","label":"high","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"high\" ]]","action":"dell-xps-touchpad-haptics set high"},
  "trigger.hardware.touchscreen-on": {"icon":"󰆽","label":"Enable Touchscreen","when":"eshos-hw-touchscreen && [[ -f ~/.local/state/eshos/toggles/hypr/touchscreen-disabled-name ]]","action":"eshos-device-touchscreen"},
  "trigger.hardware.touchscreen-off": {"icon":"󰆽","label":"Disable Touchscreen","when":"eshos-hw-touchscreen && [[ ! -f ~/.local/state/eshos/toggles/hypr/touchscreen-disabled-name ]]","action":"eshos-device-touchscreen"},
  "trigger.reminder.set": {"icon":"󰢌","label":"Set one","aliases":["reminder-set","remind"],"action":"eshos-reminder -i"},
  "trigger.reminder.show": {"icon":"󰢌","label":"Show all","action":"eshos-reminder show"},
  "trigger.reminder.clear": {"icon":"󰢌","label":"Clear all","action":"eshos-reminder clear"},
  "trigger.share.clipboard": {"icon":"","label":"Clipboard","action":"eshos-menu-share clipboard"},
  "trigger.share.file": {"icon":"","label":"File","action":"eshos-menu-share file"},
  "trigger.share.folder": {"icon":"","label":"Folder","action":"eshos-menu-share folder"},
  "trigger.share.receive": {"icon":"󰥦","label":"Receive","action":"uwsm-app -- localsend"},
  "trigger.tests.network-speedtest": {"icon":"󰓅","label":"Network Speed Test","action":"eshos-shell shell summon eshos.speedtest"},
  "trigger.tests.disk-speedtest": {"icon":"󰋊","label":"Disk Speed Test","action":"eshos-shell shell summon eshos.disk-speedtest"},
  "setup.onboarding": {"icon":"󰒓","label":"Onboarding","aliases":["onboarding","welcome"],"action":"eshos-onboarding open"},
  "setup.settings": {"icon":"󰢻","label":"System Settings","aliases":["settings","preferences"],"action":"eshos-shell guilhermerisu.island show settings"},
  "setup.default": {"icon":"","label":"Defaults","aliases":["default","defaults"]},
  "setup.default.browser": {"icon":"","label":"Browser","title":"Default Browser"},
  "setup.default.browser.chromium": {"icon":"","label":"Chromium","checked":"[[ \"$(eshos-default-browser)\" == \"chromium\" ]]","action":"eshos-default-browser chromium"},
  "setup.default.browser.chrome": {"icon":"󰊯","label":"Chrome","checked":"[[ \"$(eshos-default-browser)\" == \"chrome\" ]]","action":"eshos-default-browser chrome"},
  "setup.default.browser.brave": {"icon":"󰖟","label":"Brave","checked":"[[ \"$(eshos-default-browser)\" == \"brave\" ]]","action":"eshos-default-browser brave"},
  "setup.default.browser.brave-origin": {"icon":"󰖟","label":"Brave Origin","checked":"[[ \"$(eshos-default-browser)\" == \"brave-origin\" ]]","action":"eshos-default-browser brave-origin"},
  "setup.default.browser.edge": {"icon":"󰇩","label":"Edge","checked":"[[ \"$(eshos-default-browser)\" == \"edge\" ]]","action":"eshos-default-browser edge"},
  "setup.default.browser.firefox": {"icon":"","label":"Firefox","checked":"[[ \"$(eshos-default-browser)\" == \"firefox\" ]]","action":"eshos-default-browser firefox"},
  "setup.default.browser.zen": {"icon":"󰖟","label":"Zen","checked":"[[ \"$(eshos-default-browser)\" == \"zen\" ]]","action":"eshos-default-browser zen"},
  "setup.default.browser.ladybird": {"icon":"󰠭","label":"Ladybird","checked":"[[ \"$(eshos-default-browser)\" == \"ladybird\" ]]","action":"eshos-default-browser ladybird"},
  "setup.default.terminal": {"icon":"","label":"Terminal","title":"Default Terminal"},
  "setup.default.terminal.alacritty": {"icon":"","label":"Alacritty","checked":"[[ \"$(eshos-default-terminal)\" == \"alacritty\" ]]","action":"eshos-default-terminal alacritty"},
  "setup.default.terminal.foot": {"icon":"","label":"Foot","checked":"[[ \"$(eshos-default-terminal)\" == \"foot\" ]]","action":"eshos-default-terminal foot"},
  "setup.default.terminal.ghostty": {"icon":"","label":"Ghostty","checked":"[[ \"$(eshos-default-terminal)\" == \"ghostty\" ]]","action":"eshos-default-terminal ghostty"},
  "setup.default.terminal.kitty": {"icon":"","label":"Kitty","checked":"[[ \"$(eshos-default-terminal)\" == \"kitty\" ]]","action":"eshos-default-terminal kitty"},
  "setup.default.editor": {"icon":"","label":"Editor","title":"Default Editor"},
  "setup.default.editor.neovim": {"icon":"","label":"Neovim","checked":"[[ \"$(eshos-default-editor)\" == \"nvim\" ]]","action":"eshos-default-editor nvim"},
  "setup.default.editor.vscode": {"icon":"","label":"VSCode","checked":"[[ \"$(eshos-default-editor)\" == \"code\" ]]","action":"eshos-default-editor code"},
  "setup.default.editor.cursor": {"icon":"","iconFont":"eshos","label":"Cursor","checked":"[[ \"$(eshos-default-editor)\" == \"cursor\" ]]","action":"eshos-default-editor cursor"},
  "setup.default.editor.zed": {"icon":"","label":"Zed","checked":"[[ \"$(eshos-default-editor)\" == \"zeditor\" ]]","action":"eshos-default-editor zed"},
  "setup.default.editor.sublime": {"icon":"","label":"Sublime Text","checked":"[[ \"$(eshos-default-editor)\" == \"subl\" ]]","action":"eshos-default-editor sublime_text"},
  "setup.default.editor.helix": {"icon":"","label":"Helix","checked":"[[ \"$(eshos-default-editor)\" == \"helix\" ]]","action":"eshos-default-editor helix"},
  "setup.default.editor.vim": {"icon":"","label":"Vim","checked":"[[ \"$(eshos-default-editor)\" == \"vim\" ]]","action":"eshos-default-editor vim"},
  "setup.default.editor.emacs": {"icon":" ","label":"Emacs","checked":"[[ \"$(eshos-default-editor)\" == \"emacs\" ]]","action":"eshos-default-editor emacs"},
  "setup.security": {"icon":"","label":"Security"},
  "setup.git": {"icon":"","label":"Git","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-git"},
  "setup.config": {"icon":"","label":"Config"},
  "setup.security.fingerprint": {"icon":"󰈷","label":"Fingerprint","when":"eshos-hw-fingerprint","action":"eshos-setup-security-fingerprint"},
  "setup.security.glance": {"icon":"󰱻","label":"Face Unlock (Glance)","aliases":["face","glance"],"when":"! grep -q pam_glance /etc/pam.d/sudo","action":"eshos-onboarding open face"},
  "setup.security.fido2": {"icon":"","label":"Fido2","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-fido2"},
  "setup.security.sshd": {"icon":"󰣀","label":"SSHD","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-sshd"},
  "setup.security.ssh-agent": {"icon":"󰣀","label":"SSH Agent","when":"! systemctl --user -q is-enabled gcr-ssh-agent.socket","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-ssh-agent"},
  "setup.security.sudoless-docker": {"icon":"󰡨","label":"Sudoless Docker","when":"eshos-sudo-docker --configured","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-sudoless-docker"},
  "setup.security.passwordless-sudo": {"icon":"󰟵","label":"Passwordless Sudo","action":"eshos-launch-floating-terminal-with-presentation eshos-sudo-passwordless"},
  "setup.security.passwordless-login": {"icon":"","label":"Passwordless Login","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-passwordless-login"},
  "setup.config.hyprland": {"icon":"","label":"Hyprland","action":"eshos-launch-editor \"$HOME/.config/hypr/hyprland.lua\""},
  "setup.config.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-launch-editor ~/.config/hypr/hyprsunset.conf && eshos-restart-hyprsunset"},
  "setup.config.xcompose": {"icon":"󰞅","label":"XCompose","action":"eshos-launch-editor ~/.XCompose && eshos-restart-xcompose"},
  "setup.keyboard": {"icon":"","label":"Keyboard"},
  "setup.keyboard.input-config": {"icon":"󰌌","label":"Input Configuration","description":"Edit keyboard, pointer and touchpad settings","action":"eshos-launch-editor ~/.config/hypr/input.lua"},
  "setup.keyboard.layouts": {"icon":"","label":"Keyboard Layouts","when":"test -f \"$ESHOS_PATH/default/input-methods/typing_setup.py\"","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-keyboard"},
  "setup.keyboard.input-methods": {"icon":"󰌌","label":"Input Methods","when":"test -f \"$ESHOS_PATH/default/input-methods/typing_setup.py\"","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-input"},
  "setup.keyboard.keybindings": {"icon":"","label":"Keybindings","when":"[[ -f ~/.config/hypr/bindings.lua ]]","action":"eshos-launch-editor \"$HOME/.config/hypr/bindings.lua\""},
  "setup.region": {"icon":"󰇧","label":"Region"},
  "setup.region.language": {"icon":"","label":"Language","provider":"languages"},
  "setup.region.formats": {"icon":"󰃰","label":"Formats","description":"How dates, times, numbers and units are written","action":"eshos-menu-region-formats"},
  "setup.region.timezone": {"icon":"","label":"Timezone","action":"eshos-menu-timezone"},
  "setup.network": {"icon":"󰛳","label":"Network","aliases":["network"]},
  "setup.network.dns": {"icon":"󰇖","label":"DNS","aliases":["dns"]},
  "setup.network.dns.dhcp": {"icon":"󰩟","label":"DHCP","checked":"[[ \"$(eshos-dns)\" == \"DHCP\" ]]","action":"eshos-dns DHCP"},
  "setup.network.dns.cloudflare": {"icon":"󰅟","label":"Cloudflare","when":"eshos-region-global","checked":"[[ \"$(eshos-dns)\" == \"Cloudflare\" ]]","action":"eshos-dns Cloudflare"},
  "setup.network.dns.google": {"icon":"󰊭","label":"Google","when":"eshos-region-global","checked":"[[ \"$(eshos-dns)\" == \"Google\" ]]","action":"eshos-dns Google"},
  "setup.network.dns.alidns": {"icon":"󰖟","label":"AliDNS","when":"eshos-region-cn","checked":"[[ \"$(eshos-dns)\" == \"AliDNS\" ]]","action":"eshos-dns AliDNS"},
  "setup.network.dns.custom": {"icon":"","label":"Custom","checked":"[[ \"$(eshos-dns)\" == \"Custom\" ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dns Custom'"},
  "setup.network.hostname": {"icon":"󰌢","label":"Hostname","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-hostname"},
  "setup.network.qr": {"icon":"󰐲","label":"QR Code","aliases":["wifi-qr"],"when":"eshos-network-wifi-connected","action":"eshos-shell shell summon eshos.wifiqr"},
  "install.apps": {"icon":"󰀻","label":"Recommended Apps","aliases":["apps","choose apps"],"action":"eshos-onboarding open apps"},
  "install.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-install"},
  "install.ai": {"icon":"󱚤","label":"AI"},
  "install.cli": {"icon":"","label":"CLI"},
  "install.ai.desktop": {"icon":"󰍹","label":"Desktop"},
  "install.ai.cli": {"icon":"","label":"CLI"},
  "install.development": {"icon":"󰵮","label":"Development"},
  "install.editor": {"icon":"","label":"Editor"},
  "install.style": {"icon":"","label":"Style"},
  "install.style.theme": {"icon":"󰸌","label":"Theme","action":"eshos-launch-floating-terminal-with-presentation eshos-theme-install"},
  "install.style.background": {"icon":"","label":"Background","action":"eshos-theme-bg-install"},
  "install.style.icons": {"icon":"󰠱","label":"Icons","action":"eshos-launch-floating-terminal-with-presentation eshos-icons-install"},
  "install.style.font": {"icon":"","label":"Font"},
  "install.style.font.cascadia": {"icon":"","label":"Cascadia Mono","action":"eshos-install-font 'Cascadia Mono' ttf-cascadia-mono-nerd 'CaskaydiaMono Nerd Font'"},
  "install.style.font.meslo": {"icon":"","label":"Meslo LG Mono","action":"eshos-install-font 'Meslo LG Mono' ttf-meslo-nerd 'MesloLGL Nerd Font'"},
  "install.style.font.fira": {"icon":"","label":"Fira Code","action":"eshos-install-font 'Fira Code' ttf-firacode-nerd 'FiraCode Nerd Font'"},
  "install.style.font.victor": {"icon":"","label":"Victor Code","action":"eshos-install-font 'Victor Code' ttf-victor-mono-nerd 'VictorMono Nerd Font'"},
  "install.style.font.bitstream": {"icon":"","label":"Bitstream Vera Mono","action":"eshos-install-font 'Bitstream Vera Code' ttf-bitstream-vera-mono-nerd 'BitstromWera Nerd Font'"},
  "install.style.font.iosevka": {"icon":"","label":"Iosevka","action":"eshos-install-font Iosevka ttf-iosevka-nerd 'Iosevka Nerd Font Mono'"},
  "install.browser": {"icon":"","label":"Browser"},
  "install.terminal": {"icon":"","label":"Terminal"},
  "install.aur": {"icon":"󰣇","label":"AUR","action":"eshos-launch-on-notch eshos-pkg-aur-install"},
  "install.browser.chromium": {"icon":"","label":"Chromium","disabled":"eshos-pkg-present chromium","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser chromium'"},
  "install.browser.chrome": {"icon":"","label":"Chrome","disabled":"eshos-pkg-present google-chrome","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser chrome'"},
  "install.browser.edge": {"icon":"󰇩","label":"Edge","when":"eshos-hw-x86","disabled":"eshos-pkg-present microsoft-edge-stable-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser edge'"},
  "install.browser.brave": {"icon":"","label":"Brave","disabled":"eshos-pkg-present brave-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser brave'"},
  "install.browser.brave-origin": {"icon":"","label":"Brave Origin","disabled":"eshos-pkg-present brave-origin-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser brave-origin'"},
  "install.browser.firefox": {"icon":"","label":"Firefox","disabled":"eshos-pkg-present firefox","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser firefox'"},
  "install.browser.zen": {"icon":"󰖟","label":"Zen","disabled":"eshos-pkg-present zen-browser-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser zen'"},
  "install.browser.ladybird": {"icon":"󰠭","label":"Ladybird","disabled":"eshos-pkg-present ladybird-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser ladybird'"},
  "install.editor.vscode": {"icon":"","label":"VSCode","disabled":"eshos-pkg-present visual-studio-code-bin","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-vscode"},
  "install.editor.cursor": {"icon":"","iconFont":"eshos","label":"Cursor","when":"eshos-region-global","disabled":"eshos-pkg-present cursor-bin","action":"eshos-install-and-launch Cursor cursor-bin cursor"},
  "install.editor.zed": {"icon":"","label":"Zed","disabled":"eshos-pkg-present zed","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-zed"},
  "install.editor.sublime": {"icon":"","label":"Sublime Text","disabled":"eshos-pkg-present sublime-text-4","action":"eshos-install-and-launch 'Sublime Text' sublime-text-4 sublime_text"},
  "install.editor.helix": {"icon":"","label":"Helix","disabled":"eshos-pkg-present helix","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-helix"},
  "install.editor.vim": {"icon":"","label":"Vim","disabled":"eshos-pkg-present vim","action":"eshos-install-app Vim vim"},
  "install.editor.emacs": {"icon":" ","label":"Emacs","disabled":"eshos-pkg-present emacs-wayland","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-emacs"},
  "install.terminal.alacritty": {"icon":"","label":"Alacritty","disabled":"eshos-pkg-present alacritty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal alacritty'"},
  "install.terminal.foot": {"icon":"","label":"Foot","disabled":"eshos-pkg-present foot","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal foot'"},
  "install.terminal.ghostty": {"icon":"","label":"Ghostty","disabled":"eshos-pkg-present ghostty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal ghostty'"},
  "install.terminal.kitty": {"icon":"","label":"Kitty","disabled":"eshos-pkg-present kitty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal kitty'"},
  "install.ai.desktop.amp": {"icon":"","iconFont":"eshos","label":"Amp Desktop","disabled":"eshos-pkg-present amp-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install amp-desktop-bin'"},
  "install.ai.desktop.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity Desktop","disabled":"eshos-pkg-present antigravity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install antigravity'"},
  "install.ai.desktop.chatgpt": {"icon":"","iconFont":"eshos","label":"ChatGPT Desktop","disabled":"eshos-pkg-present chatgpt-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install chatgpt-desktop'"},
  "install.ai.desktop.claude": {"icon":"","iconFont":"eshos","label":"Claude Desktop","disabled":"eshos-pkg-present claude-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install claude-desktop'"},
  "install.ai.desktop.grok-bot": {"icon":"","iconFont":"eshos","label":"Grok Bot","disabled":"eshos-pkg-present grok-bot-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install grok-bot-bin'"},
  "install.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","disabled":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install herdr-app-bin'"},
  "install.ai.desktop.hermes": {"icon":"","iconFont":"eshos","label":"Hermes Desktop","disabled":"eshos-pkg-present hermes-agent-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install hermes-agent-desktop-bin'"},
  "install.ai.desktop.lm-studio": {"icon":"","iconFont":"eshos","label":"LM Studio","disabled":"eshos-pkg-present lmstudio-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install lmstudio-bin'"},
  "install.ai.cli.claude": {"icon":"","iconFont":"eshos","label":"Claude Code","disabled":"eshos-pkg-present claude-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install claude-code'"},
  "install.ai.cli.codex": {"icon":"","iconFont":"eshos","label":"Codex","disabled":"eshos-pkg-present openai-codex","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install openai-codex'"},
  "install.ai.cli.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode","disabled":"eshos-pkg-present opencode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install opencode'"},
  "install.ai.cli.amp": {"icon":"","iconFont":"eshos","label":"Amp","disabled":"eshos-pkg-present ampcode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install ampcode'"},
  "install.ai.cli.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity","disabled":"eshos-pkg-present antigravity-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install antigravity-cli'"},
  "install.ai.cli.copilot": {"icon":"","label":"GitHub Copilot","disabled":"eshos-pkg-present github-copilot-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install github-copilot-cli'"},
  "install.ai.cli.crush": {"icon":"","iconFont":"eshos","label":"Crush","disabled":"eshos-pkg-present crush-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install crush-bin'"},
  "install.ai.cli.cursor": {"icon":"","iconFont":"eshos","label":"Cursor CLI","disabled":"eshos-pkg-present cursor-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install cursor-cli'"},
  "install.ai.cli.deepseek": {"icon":"","iconFont":"eshos","label":"DeepSeek Harness","disabled":"eshos-pkg-present deepseek-harness-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install deepseek-harness-bin'"},
  "install.ai.cli.devin": {"icon":"","iconFont":"eshos","label":"Devin","disabled":"eshos-pkg-present devin-cli-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install devin-cli-bin'"},
  "install.ai.cli.freebuff": {"icon":"","iconFont":"eshos","label":"Freebuff","disabled":"eshos-pkg-present freebuff-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install freebuff-bin'"},
  "install.ai.cli.grok": {"icon":"","iconFont":"eshos","label":"Grok Build","disabled":"eshos-pkg-present grok-build-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install grok-build-bin'"},
  "install.ai.cli.kilo": {"icon":"","iconFont":"eshos","label":"Kilo","disabled":"eshos-pkg-present kilo-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install kilo-bin'"},
  "install.ai.cli.kimi": {"icon":"","iconFont":"eshos","label":"Kimi Code","disabled":"eshos-pkg-present kimi-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install kimi-code'"},
  "install.ai.cli.minimax": {"icon":"","iconFont":"eshos","label":"MiniMax Code","disabled":"eshos-pkg-present minimax-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install minimax-code'"},
  "install.ai.cli.muse": {"icon":"","iconFont":"eshos","label":"Muse Code","disabled":"eshos-pkg-present muse-code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install muse-code-bin'"},
  "install.ai.cli.oh-my-pi": {"icon":"","iconFont":"eshos","label":"Oh My Pi","disabled":"eshos-pkg-present oh-my-pi","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install oh-my-pi'"},
  "install.ai.cli.qwen": {"icon":"","iconFont":"eshos","label":"Qwen Code","disabled":"eshos-pkg-present qwen-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install qwen-code'"},
  "install.ai.cli.ollama": {"icon":"","iconFont":"eshos","label":"Ollama","disabled":"eshos-pkg-present ollama","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install ollama'"},
  "install.cli.cloudflare": {"icon":"󰅟","label":"Cloudflare","disabled":"eshos-pkg-present wrangler","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install wrangler'"},
  "install.cli.github": {"icon":"","label":"GitHub","disabled":"eshos-pkg-present github-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install github-cli'"},
  "install.cli.hunk": {"icon":"","label":"Hunk","disabled":"eshos-pkg-present hunk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install hunk'"},
  "install.ai.desktop.openclaw": {"icon":"","iconFont":"eshos","label":"OpenClaw","disabled":"eshos-pkg-present openclaw","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install openclaw'"},
  "install.ai.desktop.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode Desktop","disabled":"eshos-pkg-present opencode-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install opencode-desktop'"},
  "install.ai.desktop.perplexity": {"icon":"","iconFont":"eshos","label":"Perplexity","disabled":"eshos-pkg-present perplexity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install perplexity'"},
  "install.ai.desktop.t3-code": {"icon":"","iconFont":"eshos","label":"T3 Code","disabled":"eshos-pkg-present t3code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install t3code-bin'"},
  "install.development.rails": {"icon":"󰫏","label":"Ruby on Rails","disabled":"eshos-pkg-present ruby","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install rails'"},
  "install.development.docker-dbs": {"icon":"","label":"Docker DB","action":"eshos-launch-floating-terminal-with-presentation eshos-install-docker-dbs"},
  "install.development.javascript": {"icon":"","label":"JavaScript"},
  "install.development.go": {"icon":"","label":"Go","disabled":"eshos-pkg-present go","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install go'"},
  "install.development.php": {"icon":"","label":"PHP"},
  "install.development.python": {"icon":"","label":"Python","disabled":"eshos-pkg-present python-pip","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install python'"},
  "install.development.elixir": {"icon":"","label":"Elixir"},
  "install.development.zig": {"icon":"","label":"Zig","disabled":"eshos-pkg-present zig","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install zig'"},
  "install.development.rust": {"icon":"","label":"Rust","disabled":"eshos-pkg-present rustup","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install rust'"},
  "install.development.java": {"icon":"","label":"Java","disabled":"eshos-pkg-present jdk-openjdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install java'"},
  "install.development.dotnet": {"icon":"","label":".NET","disabled":"eshos-pkg-present dotnet-sdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install dotnet'"},
  "install.development.ocaml": {"icon":"","label":"OCaml","disabled":"eshos-pkg-present opam","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install ocaml'"},
  "install.development.clojure": {"icon":"","label":"Clojure","disabled":"eshos-pkg-present clojure","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install clojure'"},
  "install.development.scala": {"icon":"","label":"Scala","disabled":"eshos-pkg-present scala-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install scala'"},
  "install.development.javascript.node": {"icon":"","label":"Node.js","disabled":"eshos-pkg-present nodejs","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install node'"},
  "install.development.javascript.bun": {"icon":"","label":"Bun","disabled":"eshos-pkg-present bun","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install bun'"},
  "install.development.javascript.deno": {"icon":"","label":"Deno","disabled":"eshos-pkg-present deno","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install deno'"},
  "install.development.php.php": {"icon":"","label":"PHP","disabled":"eshos-pkg-present php","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install php'"},
  "install.development.php.laravel": {"icon":"","label":"Laravel","disabled":"[[ -x $HOME/.config/composer/vendor/bin/laravel ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install laravel'"},
  "install.development.php.symfony": {"icon":"","label":"Symfony","disabled":"eshos-pkg-present symfony-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install symfony'"},
  "install.development.elixir.elixir": {"icon":"","label":"Elixir","disabled":"eshos-pkg-present elixir","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install elixir'"},
  "install.development.elixir.phoenix": {"icon":"","label":"Phoenix","disabled":"compgen -G \"$HOME/.mix/archives/phx_new*\"","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install phoenix'"},
  "remove.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-remove"},
  "remove.ai": {"icon":"󱚤","label":"AI","title":"Remove"},
  "remove.cli": {"icon":"","label":"CLI","title":"Remove"},
  "remove.ai.desktop": {"icon":"󰍹","label":"Desktop","title":"Remove"},
  "remove.ai.cli": {"icon":"","label":"CLI","title":"Remove"},
  "remove.development": {"icon":"󰵮","label":"Development","title":"Remove"},
  "remove.theme": {"icon":"󰸌","label":"Theme","action":"eshos-theme-remove"},
  "remove.icons": {"icon":"󰠱","label":"Icons","action":"eshos-icons-remove"},
  "remove.browser": {"icon":"","label":"Browser","title":"Remove"},
  "remove.security": {"icon":"","label":"Security","title":"Remove"},
  "remove.security.fingerprint": {"icon":"󰈷","label":"Fingerprint","when":"eshos-pkg-present fprintd","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-fingerprint"},
  "remove.security.glance": {"icon":"󰱻","label":"Face Unlock (Glance)","when":"grep -q pam_glance /etc/pam.d/sudo","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-glance"},
  "remove.security.fido2": {"icon":"","label":"Fido2","when":"eshos-pkg-present pam-u2f","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-fido2"},
  "remove.security.sshd": {"icon":"󰣀","label":"SSHD","when":"systemctl is-enabled --quiet sshd","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-sshd"},
  "remove.security.sudoless-docker": {"icon":"󰡨","label":"Sudoless Docker","when":"! eshos-sudo-docker --configured","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-sudoless-docker"},
  "remove.ai.desktop.hermes": {"icon":"","iconFont":"eshos","label":"Hermes Desktop","when":"eshos-pkg-present hermes-agent-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove hermes-agent-desktop-bin'"},
  "remove.browser.chromium": {"icon":"","label":"Chromium","when":"eshos-pkg-present chromium","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser chromium'"},
  "remove.browser.chrome": {"icon":"","label":"Chrome","when":"eshos-pkg-present google-chrome","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser chrome'"},
  "remove.browser.edge": {"icon":"󰇩","label":"Edge","when":"eshos-pkg-present microsoft-edge-stable-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser edge'"},
  "remove.browser.brave": {"icon":"","label":"Brave","when":"eshos-pkg-present brave-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser brave'"},
  "remove.browser.brave-origin": {"icon":"","label":"Brave Origin","when":"eshos-pkg-present brave-origin-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser brave-origin'"},
  "remove.browser.firefox": {"icon":"","label":"Firefox","when":"eshos-pkg-present firefox","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser firefox'"},
  "remove.browser.zen": {"icon":"","label":"Zen","when":"eshos-pkg-present zen-browser-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser zen'"},
  "remove.browser.ladybird": {"icon":"󰠭","label":"Ladybird","when":"eshos-pkg-present ladybird-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser ladybird'"},
  "remove.ai.desktop.amp": {"icon":"","iconFont":"eshos","label":"Amp Desktop","when":"eshos-pkg-present amp-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove amp-desktop-bin'"},
  "remove.ai.desktop.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity Desktop","when":"eshos-pkg-present antigravity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove antigravity'"},
  "remove.ai.desktop.chatgpt": {"icon":"","iconFont":"eshos","label":"ChatGPT Desktop","when":"eshos-pkg-present chatgpt-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove chatgpt-desktop'"},
  "remove.ai.desktop.claude": {"icon":"","iconFont":"eshos","label":"Claude Desktop","when":"eshos-pkg-present claude-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove claude-desktop'"},
  "remove.ai.desktop.grok-bot": {"icon":"","iconFont":"eshos","label":"Grok Bot","when":"eshos-pkg-present grok-bot-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove grok-bot-bin'"},
  "remove.ai.desktop.lm-studio": {"icon":"","iconFont":"eshos","label":"LM Studio","when":"eshos-pkg-present lmstudio-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove lmstudio-bin'"},
  "remove.ai.cli.claude": {"icon":"","iconFont":"eshos","label":"Claude Code","when":"eshos-pkg-present claude-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove claude-code'"},
  "remove.ai.cli.codex": {"icon":"","iconFont":"eshos","label":"Codex","when":"eshos-pkg-present openai-codex","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove openai-codex'"},
  "remove.ai.cli.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode","when":"eshos-pkg-present opencode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove opencode'"},
  "remove.ai.cli.amp": {"icon":"","iconFont":"eshos","label":"Amp","when":"eshos-pkg-present ampcode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove ampcode'"},
  "remove.ai.cli.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity","when":"eshos-pkg-present antigravity-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove antigravity-cli'"},
  "remove.ai.cli.copilot": {"icon":"","label":"GitHub Copilot","when":"eshos-pkg-present github-copilot-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove github-copilot-cli'"},
  "remove.ai.cli.crush": {"icon":"","iconFont":"eshos","label":"Crush","when":"eshos-pkg-present crush-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove crush-bin'"},
  "remove.ai.cli.cursor": {"icon":"","iconFont":"eshos","label":"Cursor CLI","when":"eshos-pkg-present cursor-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove cursor-cli'"},
  "remove.ai.cli.deepseek": {"icon":"","iconFont":"eshos","label":"DeepSeek Harness","when":"eshos-pkg-present deepseek-harness-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove deepseek-harness-bin'"},
  "remove.ai.cli.devin": {"icon":"","iconFont":"eshos","label":"Devin","when":"eshos-pkg-present devin-cli-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove devin-cli-bin'"},
  "remove.ai.cli.freebuff": {"icon":"","iconFont":"eshos","label":"Freebuff","when":"eshos-pkg-present freebuff-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove freebuff-bin'"},
  "remove.ai.cli.grok": {"icon":"","iconFont":"eshos","label":"Grok Build","when":"eshos-pkg-present grok-build-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove grok-build-bin'"},
  "remove.ai.cli.kilo": {"icon":"","iconFont":"eshos","label":"Kilo","when":"eshos-pkg-present kilo-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove kilo-bin'"},
  "remove.ai.cli.kimi": {"icon":"","iconFont":"eshos","label":"Kimi Code","when":"eshos-pkg-present kimi-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove kimi-code'"},
  "remove.ai.cli.minimax": {"icon":"","iconFont":"eshos","label":"MiniMax Code","when":"eshos-pkg-present minimax-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove minimax-code'"},
  "remove.ai.cli.muse": {"icon":"","iconFont":"eshos","label":"Muse Code","when":"eshos-pkg-present muse-code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove muse-code-bin'"},
  "remove.ai.cli.oh-my-pi": {"icon":"","iconFont":"eshos","label":"Oh My Pi","when":"eshos-pkg-present oh-my-pi","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove oh-my-pi'"},
  "remove.ai.cli.qwen": {"icon":"","iconFont":"eshos","label":"Qwen Code","when":"eshos-pkg-present qwen-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove qwen-code'"},
  "remove.ai.cli.ollama": {"icon":"","iconFont":"eshos","label":"Ollama","when":"eshos-pkg-present ollama","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove ollama'"},
  "remove.cli.cloudflare": {"icon":"󰅟","label":"Cloudflare","when":"eshos-pkg-present wrangler","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove wrangler'"},
  "remove.cli.github": {"icon":"","label":"GitHub","when":"eshos-pkg-present github-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove github-cli'"},
  "remove.cli.hunk": {"icon":"","label":"Hunk","when":"eshos-pkg-present hunk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove hunk'"},
  "remove.ai.desktop.openclaw": {"icon":"","iconFont":"eshos","label":"OpenClaw","when":"eshos-pkg-present openclaw","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove openclaw'"},
  "remove.ai.desktop.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode Desktop","when":"eshos-pkg-present opencode-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove opencode-desktop'"},
  "remove.ai.desktop.perplexity": {"icon":"","iconFont":"eshos","label":"Perplexity","when":"eshos-pkg-present perplexity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove perplexity'"},
  "remove.ai.desktop.t3-code": {"icon":"","iconFont":"eshos","label":"T3 Code","when":"eshos-pkg-present t3code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove t3code-bin'"},
  "remove.development.rails": {"icon":"󰫏","label":"Ruby on Rails","when":"eshos-pkg-present ruby","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove rails'"},
  "remove.development.javascript": {"icon":"","label":"JavaScript","title":"Remove"},
  "remove.development.go": {"icon":"","label":"Go","when":"eshos-pkg-present go","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove go'"},
  "remove.development.php": {"icon":"","label":"PHP","title":"Remove"},
  "remove.development.python": {"icon":"","label":"Python","when":"eshos-pkg-present python-pip","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove python'"},
  "remove.development.elixir": {"icon":"","label":"Elixir","title":"Remove"},
  "remove.development.zig": {"icon":"","label":"Zig","when":"eshos-pkg-present zig","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove zig'"},
  "remove.development.rust": {"icon":"","label":"Rust","when":"eshos-pkg-present rustup","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove rust'"},
  "remove.development.java": {"icon":"","label":"Java","when":"eshos-pkg-present jdk-openjdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove java'"},
  "remove.development.dotnet": {"icon":"","label":".NET","when":"eshos-pkg-present dotnet-sdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove dotnet'"},
  "remove.development.ocaml": {"icon":"","label":"OCaml","when":"eshos-pkg-present opam","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove ocaml'"},
  "remove.development.clojure": {"icon":"","label":"Clojure","when":"eshos-pkg-present clojure","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove clojure'"},
  "remove.development.scala": {"icon":"","label":"Scala","when":"eshos-pkg-present scala-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove scala'"},
  "remove.development.javascript.node": {"icon":"","label":"Node.js","when":"eshos-pkg-present nodejs","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove node'"},
  "remove.development.javascript.bun": {"icon":"","label":"Bun","when":"eshos-pkg-present bun","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove bun'"},
  "remove.development.javascript.deno": {"icon":"","label":"Deno","when":"eshos-pkg-present deno","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove deno'"},
  "remove.development.php.php": {"icon":"","label":"PHP","when":"eshos-pkg-present php","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove php'"},
  "remove.development.php.laravel": {"icon":"","label":"Laravel","when":"[[ -x $HOME/.config/composer/vendor/bin/laravel ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove laravel'"},
  "remove.development.php.symfony": {"icon":"","label":"Symfony","when":"eshos-pkg-present symfony-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove symfony'"},
  "remove.development.elixir.elixir": {"icon":"","label":"Elixir","when":"eshos-pkg-present elixir","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove elixir'"},
  "remove.development.elixir.phoenix": {"icon":"","label":"Phoenix","when":"compgen -G \"$HOME/.mix/archives/phx_new*\"","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove phoenix'"},
  "update.eshos": {"icon":"","iconFont":"eshos","label":"System","action":"eshos-launch-floating-terminal-with-presentation eshos-update"},
  "update.kernel": {"icon":"","label":"Kernel","when":"(( $(eshos-kernel list | wc -l) > 1 ))","provider":"kernels"},
  "update.config": {"icon":"","label":"Config","title":"Reset to default"},
  "update.themes": {"icon":"󰸌","label":"Extra Themes","when":"eshos-theme-extras","action":"eshos-launch-floating-terminal-with-presentation eshos-theme-update"},
  "update.icons": {"icon":"󰠱","label":"Extra Icons","when":"eshos-icons-extras","action":"eshos-launch-floating-terminal-with-presentation eshos-icons-update"},
  "update.process": {"icon":"","label":"Process","title":"Restart"},
  "update.hardware": {"icon":"󰇅","label":"Hardware","title":"Restart"},
  "update.firmware": {"icon":"","label":"Firmware","action":"eshos-launch-floating-terminal-with-presentation eshos-update-firmware"},
  "update.password": {"icon":"","label":"Password","action":"eshos-launch-floating-terminal-with-presentation 'eshos-drive-password --login'"},
  "update.time": {"icon":"","label":"Time","action":"eshos-launch-floating-terminal-with-presentation eshos-update-time"},
  "update.process.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-restart-hyprsunset"},
  "update.process.shell": {"icon":"󰍜","label":"Shell","action":"eshos-restart-shell"},
  "update.config.hyprland": {"icon":"","label":"Hyprland","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-hyprland"},
  "update.config.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-hyprsunset"},
  "update.config.tmux": {"icon":"","label":"Tmux","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-tmux"},
  "update.config.shell": {"icon":"󰍜","label":"Shell","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-shell"},
  "update.hardware.audio": {"icon":"","label":"Audio","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-audio"},
  "update.hardware.wifi": {"icon":"󱚾","label":"Wi-Fi","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-wifi"},
  "update.hardware.bluetooth": {"icon":"󰂯","label":"Bluetooth","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-bluetooth"},
  "update.hardware.trackpad": {"icon":"󰟸","label":"Trackpad","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-trackpad"},
  "remove.security.ssh-agent": {"icon":"󰣀","label":"SSH Agent","when":"systemctl --user -q is-enabled gcr-ssh-agent.socket","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-service-ssh-agent"},
  "trigger.tailscale": {"icon":"󰌷","label":"Tailscale","aliases":["tailscale","tailnet","devices","vpn"],"action":"eshos-shell guilhermerisu.island show tailscale"},
  "remove.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","when":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove herdr-app-bin'"},
  "urls.add": {"icon":"+","label":"Add shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut add'"},
  "urls.remove": {"icon":"-","label":"Remove shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut remove'"},
  "urls.edit": {"icon":"󰄟","label":"Edit shortcuts file","action":"eshos-launch-editor ~/.config/eshos/url-shortcuts.json"}
}
ESHOS_FILE
