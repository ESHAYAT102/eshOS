#!/usr/bin/bash
# eshOS 6.2
# - Better with more than one monitor: the island follows the screen you're on and shows that screen's workspaces.
# - Super + Ctrl + Alt + Left or Right moves to the other screen.
# - Displays settings no longer revert, and new accounts' screens no longer overlap.
# - Adds hyprmoncfg, a terminal tool for arranging monitors.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/hypr/bindings/tiling.lua
put 644 /usr/share/eshos/default/hypr/bindings/tiling.lua <<'ESHOS_FILE'
local keyboard = require("default.hypr.keyboard")

o.bind("SUPER + W", "Close window", hl.dsp.window.close())
o.bind("SUPER + Q", "Close window", hl.dsp.window.close())
o.bind("CTRL + ALT + DELETE", "Close all windows", "eshos-hyprland-window-close-all")

o.bind("SUPER + J", "Toggle window split", hl.dsp.layout("togglesplit"))
o.bind("SUPER + P", "Pseudo window", hl.dsp.window.pseudo())
o.bind("SUPER + T", "Toggle window floating/tiling", hl.dsp.window.float({ action = "toggle" }))
o.bind("SUPER + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
o.bind("SUPER + CTRL + F", "Tiled full screen", "eshos-hyprland-window-tiled-fullscreen-toggle")
o.bind("SUPER + ALT + F", "Full width", hl.dsp.window.fullscreen({ mode = "maximized" }))
o.bind("SUPER + O", "Pop window out (float & pin)", "eshos-hyprland-window-pop")
o.bind("SUPER + ALT + Home", "Save window width", "eshos-hyprland-window-width save")
o.bind("SUPER + Home", "Restore window width", "eshos-hyprland-window-width restore")
o.bind("SUPER + L", "Cycle workspace layout", "eshos-hyprland-workspace-layout-toggle")
o.bind("SUPER + ALT + L", "Cycle workspace layout back", "eshos-hyprland-workspace-layout-toggle back")
o.bind("XF86Display", "Cycle workspace layout", "eshos-hyprland-workspace-layout-toggle")

o.bind("SUPER + LEFT", "Focus on left window", hl.dsp.focus({ direction = "l" }))
o.bind("SUPER + RIGHT", "Focus on right window", hl.dsp.focus({ direction = "r" }))
o.bind("SUPER + UP", "Focus on above window", hl.dsp.focus({ direction = "u" }))
o.bind("SUPER + DOWN", "Focus on below window", hl.dsp.focus({ direction = "d" }))

-- Each monitor has workspaces 1-10 of its own; see default/hypr/monitor-workspaces.lua.
for workspace = 1, 10 do
  local key = "code:" .. tostring(workspace + 9)
  o.bind("SUPER + " .. key, "Switch to workspace " .. workspace, o.workspaces.focus(workspace))
  o.bind("SUPER + SHIFT + " .. key, "Move window to workspace " .. workspace, o.workspaces.move_window(workspace))
  o.bind("SUPER + SHIFT + ALT + " .. key, "Move window silently to workspace " .. workspace, o.workspaces.move_window(workspace, false))
end

o.bind("SUPER + S", "Toggle scratchpad", hl.dsp.workspace.toggle_special("scratchpad"))
o.bind("SUPER + ALT + S", "Move window to scratchpad", hl.dsp.window.move({ workspace = "special:scratchpad", follow = false }))
o.bind("SUPER + code:49", "Toggle Quake console", hl.dsp.workspace.toggle_special("qconsole"))
o.bind("SUPER + SHIFT + code:49", "Move window to Quake console", hl.dsp.window.move({ workspace = "special:qconsole", follow = false }))

o.bind("SUPER + TAB", "Next workspace", hl.dsp.focus({ workspace = "m+1" }))
o.bind("SUPER + SHIFT + TAB", "Previous workspace", hl.dsp.focus({ workspace = "m-1" }))
o.bind("SUPER + CTRL + TAB", "Former workspace", hl.dsp.focus({ workspace = "previous_per_monitor" }))

o.bind("SUPER + SHIFT + ALT + LEFT", "Move workspace to left monitor", o.workspaces.move_to_monitor("l"))
o.bind("SUPER + SHIFT + ALT + RIGHT", "Move workspace to right monitor", o.workspaces.move_to_monitor("r"))
o.bind("SUPER + SHIFT + ALT + UP", "Move workspace to up monitor", o.workspaces.move_to_monitor("u"))
o.bind("SUPER + SHIFT + ALT + DOWN", "Move workspace to down monitor", o.workspaces.move_to_monitor("d"))

o.bind("SUPER + SHIFT + CTRL + LEFT", "Move window to left monitor", o.workspaces.move_window_to_monitor("l"))
o.bind("SUPER + SHIFT + CTRL + RIGHT", "Move window to right monitor", o.workspaces.move_window_to_monitor("r"))
o.bind("SUPER + SHIFT + CTRL + UP", "Move window to up monitor", o.workspaces.move_window_to_monitor("u"))
o.bind("SUPER + SHIFT + CTRL + DOWN", "Move window to down monitor", o.workspaces.move_window_to_monitor("d"))

o.bind("SUPER + SHIFT + LEFT", "Swap window to the left", hl.dsp.window.swap({ direction = "l" }))
o.bind("SUPER + SHIFT + RIGHT", "Swap window to the right", hl.dsp.window.swap({ direction = "r" }))
o.bind("SUPER + SHIFT + UP", "Swap window up", hl.dsp.window.swap({ direction = "u" }))
o.bind("SUPER + SHIFT + DOWN", "Swap window down", hl.dsp.window.swap({ direction = "d" }))

-- Going backwards lowers the window it leaves instead of raising the one it lands on: bring_to_top
-- moves the active window to the end of the same list cycle_next walks, so a raise here ping-pongs.
o.bind("ALT + SHIFT + TAB", "Reveal active window on top", hl.dsp.window.alter_zorder({ mode = "bottom" }))
o.bind("ALT + TAB", "Focus on next window", hl.dsp.window.cycle_next())
o.bind("ALT + SHIFT + TAB", "Focus on previous window", hl.dsp.window.cycle_next({ next = false }))
o.bind("ALT + TAB", "Reveal active window on top", hl.dsp.window.bring_to_top())

o.bind("CTRL + ALT + TAB", "Focus on next monitor", hl.dsp.focus({ monitor = "+1" }))
o.bind("CTRL + ALT + SHIFT + TAB", "Focus on previous monitor", hl.dsp.focus({ monitor = "-1" }))
-- Also here, since a new account gives Ctrl + Alt + Tab to Herdr's tabs.
o.bind("SUPER + CTRL + ALT + RIGHT", "Focus on next monitor", hl.dsp.focus({ monitor = "+1" }))
o.bind("SUPER + CTRL + ALT + LEFT", "Focus on previous monitor", hl.dsp.focus({ monitor = "-1" }))

o.bind("SUPER + code:20", "Expand window left", hl.dsp.window.resize({ x = -100, y = 0, relative = true }))
o.bind("SUPER + code:21", "Shrink window left", hl.dsp.window.resize({ x = 100, y = 0, relative = true }))
o.bind("SUPER + SHIFT + code:20", "Shrink window up", hl.dsp.window.resize({ x = 0, y = -100, relative = true }))
o.bind("SUPER + SHIFT + code:21", "Expand window down", hl.dsp.window.resize({ x = 0, y = 100, relative = true }))

o.bind("SUPER + ALT + code:20", "Expand window left a little", hl.dsp.window.resize({ x = -25, y = 0, relative = true }))
o.bind("SUPER + ALT + code:21", "Shrink window left a little", hl.dsp.window.resize({ x = 25, y = 0, relative = true }))
o.bind("SUPER + SHIFT + ALT + code:20", "Shrink window up a little", hl.dsp.window.resize({ x = 0, y = -25, relative = true }))
o.bind("SUPER + SHIFT + ALT + code:21", "Expand window down a little", hl.dsp.window.resize({ x = 0, y = 25, relative = true }))

o.bind("SUPER + CTRL + code:20", "Expand window left a lot", hl.dsp.window.resize({ x = -300, y = 0, relative = true }))
o.bind("SUPER + CTRL + code:21", "Shrink window left a lot", hl.dsp.window.resize({ x = 300, y = 0, relative = true }))
o.bind("SUPER + CTRL + SHIFT + code:20", "Shrink window up a lot", hl.dsp.window.resize({ x = 0, y = -300, relative = true }))
o.bind("SUPER + CTRL + SHIFT + code:21", "Expand window down a lot", hl.dsp.window.resize({ x = 0, y = 300, relative = true }))

o.bind("SUPER + mouse_down", "Scroll active workspace forward", hl.dsp.focus({ workspace = "m+1" }))
o.bind("SUPER + mouse_up", "Scroll active workspace backward", hl.dsp.focus({ workspace = "m-1" }))

o.bind("SUPER + mouse:272", "Move window", hl.dsp.window.drag(), { mouse = true })
o.bind("SUPER + mouse:273", "Resize window", hl.dsp.window.resize(), { mouse = true })

o.bind("SUPER + CTRL + G", "Toggle window grouping", hl.dsp.group.toggle())
o.bind("SUPER + ALT + G", "Move active window out of group", hl.dsp.window.move({ out_of_group = true }))

o.bind("SUPER + ALT + LEFT", "Move window to group on left", hl.dsp.window.move({ into_group = "l" }))
o.bind("SUPER + ALT + RIGHT", "Move window to group on right", hl.dsp.window.move({ into_group = "r" }))
o.bind("SUPER + ALT + UP", "Move window to group on top", hl.dsp.window.move({ into_group = "u" }))
o.bind("SUPER + ALT + DOWN", "Move window to group on bottom", hl.dsp.window.move({ into_group = "d" }))

o.bind("SUPER + ALT + TAB", "Next window in group", hl.dsp.group.next())
o.bind("SUPER + ALT + SHIFT + TAB", "Previous window in group", hl.dsp.group.prev())

o.bind("SUPER + CTRL + LEFT", "Move grouped window focus left", hl.dsp.group.prev())
o.bind("SUPER + CTRL + RIGHT", "Move grouped window focus right", hl.dsp.group.next())

o.bind("SUPER + ALT + mouse_down", "Next window in group", hl.dsp.group.next())
o.bind("SUPER + ALT + mouse_up", "Previous window in group", hl.dsp.group.prev())

for index = 1, 5 do
  o.bind("SUPER + ALT + code:" .. tostring(index + 9), "Switch to group window " .. index, hl.dsp.group.active({ index = index }))
end

local slash = keyboard.key("SLASH")
o.bind("SUPER + " .. slash, "Monitor scaling up", "eshos-hyprland-monitor-scaling up")
o.bind("SUPER + ALT + " .. slash, "Monitor scaling down", "eshos-hyprland-monitor-scaling down")
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/Island.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/Island.qml <<'ESHOS_FILE'
import QtQuick
import Qt.labs.folderlistmodel
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import "addons"
import "components"
import "services"
import "views"
import "components/Squircle.js" as Squircle
import qs.Commons as EshosCommons  // caelestia
// eshOS's own OSD payload model, so what the island shows matches it.
import "file:///usr/share/eshos/shell/plugins/osd/OsdModel.js" as OsdModel

Item {
  id: root
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null
  property var barWidgetRegistry: null
  property var barConfig: ({})
  property string eshosPath: ""
  // Overall size of the island and everything it opens.
  readonly property real uiScale: 0.7
  // caelestia: in pill style, how far live activities sit in from each end.
  readonly property real caelestiaPillInset: 0
  // caelestia: each screen's island shape, for lockGeometry().
  property var caelestiaIslands: ({})

  // Pilot's stop button takes precedence. The other resting pills are a
  // screen recording, an ongoing addon, downloads or updates, then media.
  readonly property bool resting: view === "rest" && !setup.needsSetup
  readonly property var pilot: addons.root("pilot")
  readonly property bool pilotStopPill: !!pilot && pilot.ongoing && pilot.pillCanStop
  readonly property bool recordingPill: resting && !pilotStopPill && settings.screenRecordingActivity && recorder.active
  readonly property bool restingFree: resting && !pilotStopPill && !recordingPill && !addons.ongoing
  readonly property bool downloadDone: restingFree
    && (downloads.finishedName !== "" || packages.finishedTitle !== "")
  readonly property bool downloadActive: restingFree && (downloads.active || packages.active) && !downloadDone
  readonly property bool downloadPill: downloadDone || downloadActive
  readonly property bool mediaPill: restingFree && !downloadPill && nowPlaying.playing && settings.mediaPill
  // The live-activity pills' height, and the resting clock's.
  readonly property real pillHeight: settings.notch ? 40 : 44
  // restingWidth: what the idle island measures (see restWider), for pills that match it.
  property real restingWidth: 145
  readonly property real clockHeight: clockStacked ? (settings.notch ? 40 : 42) : (settings.notch ? 36 : 40)

  readonly property var nowPlaying: nowPlayingData
  NowPlaying { id: nowPlayingData; shell: root.shell; theme: root.theme }
  readonly property var recorder: screenRecorder
  ScreenRecorder { id: screenRecorder }
  readonly property var downloads: downloadTracker
  DownloadTracker { id: downloadTracker; enabled: root.settings.downloads }
  readonly property var packages: packageTracker
  PackageUpdateTracker { id: packageTracker; enabled: root.settings.systemUpdates }
  Process { id: downloadOpener }
  function openDownloads() {
    if (!downloads.active && downloads.finishedName === "") {
      packages.dismissFinished()
      return
    }
    var path = downloadDone ? downloads.finishedPath : downloads.folder
    downloads.dismissFinished()
    downloadOpener.command = ["sh", "-c", '[ -e "$1" ] && exec xdg-open "$1"; exec xdg-open "$(dirname "$1")"', "sh", path]
    downloadOpener.startDetached()
  }

  readonly property real volume: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    ? Pipewire.defaultAudioSink.audio.volume : -1
  readonly property bool muted: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    && Pipewire.defaultAudioSink.audio.muted)
  readonly property string wantedOutput: String(barConfig.output || "")
  // A configured output that is connected keeps the island; otherwise it
  // follows the focused monitor, and an open view stays where it was opened.
  property string heldOutput: ""
  readonly property bool outputPinned: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === wantedOutput) return true
    return false
  }
  readonly property string outputName: {
    if (outputPinned) return wantedOutput
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === heldOutput) return heldOutput
    var focused = Hyprland.focusedMonitor
    if (focused && focused.name) return String(focused.name)
    return screens.length ? String(screens[0].name) : ""
  }
  readonly property string home: Quickshell.env("HOME")

  readonly property var theme: themeData
  Theme { id: themeData; settings: root.settings; home: root.home }
  readonly property QtObject settings: islandSettings.values
  IslandSettings { id: islandSettings; home: root.home }

  readonly property var clockDate: clock.date
  // The resting pill's text in the chosen Settings → Clock Format (one of
  // clockFormats), following the 24-hour and AM/PM switches.
  readonly property var clockFormats: [
    "time", "stackedDay", "stackedDate", "stackedFull",
    "day", "date", "short", "weekday", "full", "numeric"
  ]
  function isStackedClock(format) {
    return format === "stackedDay" || format === "stackedDate" || format === "stackedFull"
  }
  readonly property bool clockStacked: isStackedClock(settings.clockFormat)
  function formatClockTime(date) {
    var en = Qt.locale("en_US")
    return settings.clock24h ? en.toString(date, "HH:mm:ss")
      : settings.clockAmPm ? en.toString(date, "h:mm:ss AP")
      : en.toString(date, "h:mm:ss AP").replace(/\s*[AP]M$/i, "")
  }
  function formatClockSub(date, format) {
    var en = Qt.locale("en_US")
    switch (format) {
    case "stackedDay": return en.toString(date, "dddd")
    case "stackedDate": return en.toString(date, "d MMM")
    case "stackedFull": return en.toString(date, "ddd d MMM")
    default: return ""
    }
  }
  readonly property string clockTimeText: formatClockTime(clockDate)
  readonly property string clockSubText: formatClockSub(clockDate, settings.clockFormat)
  readonly property string clockWidestText: clockTimeText.length > clockSubText.length ? clockTimeText : clockSubText
  readonly property string clockText: formatClock(clockDate, settings.clockFormat)
  function formatClock(date, format) {
    var en = Qt.locale("en_US")
    var time = formatClockTime(date)
    switch (format) {
    case "stackedDay":
    case "stackedDate":
    case "stackedFull":
      return time + "\n" + formatClockSub(date, format)
    case "day": return en.toString(date, "ddd") + " " + time
    case "date": return en.toString(date, "d MMM") + " " + time
    case "short": return en.toString(date, "ddd d MMM") + " " + time
    case "weekday": return en.toString(date, "dddd") + " " + time
    case "full": return en.toString(date, "ddd d MMM yyyy") + " " + time
    case "numeric": return en.toString(date, "dd/MM/yyyy") + " " + time
    default: return time
    }
  }
  property string view: "rest"
  // Settings opens on settingsPage (and, on Addons, with settingsAddon's
  // options out) the next time it's shown; both are cleared once taken.
  property string settingsPage: ""
  property string settingsAddon: ""
  function openSettings(page, addonId) {
    settingsPage = page || ""
    settingsAddon = addonId || ""
    view = "settings"
  }
  readonly property bool notificationPill: view === "feedback" && feedbackKind === "notification"
  readonly property bool volumePill: view === "feedback" && feedbackKind === "volume"
  readonly property bool osdPill: view === "feedback" && feedbackKind === "osd"
  readonly property bool clipboardPill: view === "feedback" && feedbackKind === "clipboard"
  readonly property bool activityPill: view === "feedback" && feedbackKind === "activity"
  readonly property bool workspacesPill: view === "feedback" && feedbackKind === "workspaces"
  // The addon whose pill is on the island, if any (see addons/Addon.qml):
  // the one shown for a moment, or at rest an ongoing one's.
  readonly property var addonPill: view === "rest" && pilotStopPill ? pilot
    : view === "feedback" ? addons.pillFor(feedbackKind)
    : resting && !recordingPill ? addons.ongoing : null
  onPilotStopPillChanged: if (pilotStopPill && view === "feedback") dismissFeedback()

  // ---------- Workspace switches ----------

  // eshOS's bar's workspaces, for the monitor the island is on: each monitor
  // has 1–10 of its own, which Hyprland numbers in a block of ten per monitor
  // (see default/hypr/monitor-workspaces.lua). 1–5 always, any other of its
  // block that exists, then visitors from an unplugged monitor. Switching
  // shows them for a moment (see WorkspacePill).
  readonly property var islandMonitor: {
    var values = Hyprland.monitors.values
    for (var i = 0; i < values.length; i++) if (values[i].name === outputName) return values[i]
    return Hyprland.focusedMonitor
  }
  readonly property int shownWorkspaceId: islandMonitor && islandMonitor.activeWorkspace ? islandMonitor.activeWorkspace.id : -1
  // Connector -> block, from the file Hyprland keeps them in.
  property var workspaceBlocks: ({})
  function readWorkspaceBlocks(text) {
    var next = {}
    String(text || "").split("\n").forEach(function(line) {
      var fields = line.split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    })
    workspaceBlocks = next
  }
  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || root.home + "/.local/state") + "/eshos/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readWorkspaceBlocks(text())
    onLoadFailed: root.readWorkspaceBlocks("")
  }
  function blockOf(id) { return Math.floor((id - 1) / 10) }
  function workspaceSlot(id) { return (id - 1) % 10 + 1 }
  readonly property int workspaceBlock: {
    var block = islandMonitor ? workspaceBlocks[islandMonitor.name] : undefined
    if (block !== undefined) return block
    return shownWorkspaceId > 0 ? blockOf(shownWorkspaceId) : 0
  }
  readonly property var workspaceIds: {
    var base = workspaceBlock * 10
    var ids = [base + 1, base + 2, base + 3, base + 4, base + 5]
    var guests = []
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id <= 0) continue
      if (blockOf(id) === workspaceBlock) {
        if (ids.indexOf(id) === -1) ids.push(id)
      } else if (values[i].monitor && islandMonitor && values[i].monitor.name === islandMonitor.name) {
        guests.push(id)
      }
    }
    function ascending(a, b) { return a - b }
    return ids.sort(ascending).concat(guests.sort(ascending))
  }
  function focusWorkspace(id) {
    Hyprland.dispatch(islandMonitor && blockOf(id) === workspaceBlock
      ? "o.workspaces.focus(" + workspaceSlot(id) + ", \"" + islandMonitor.name + "\")"
      : "hl.dsp.focus({ workspace = \"" + id + "\" })")
  }
  readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
  onFocusedWorkspaceIdChanged: {
    // A pinned island says nothing about the other monitors' workspaces.
    var elsewhere = outputPinned && Hyprland.focusedMonitor && Hyprland.focusedMonitor.name !== outputName
    if (activities.ready && settings.workspaceHud && focusedWorkspaceId > 0 && !elsewhere) showFeedback("", 1200, "workspaces")
  }

  // ---------- Device live activities: battery, Bluetooth ----------

  readonly property var activities: deviceActivities
  DeviceActivities {
    id: deviceActivities
    settings: root.settings
    onShow: root.showFeedback("", 3200, "activity")
  }


  // Other plugins' bar widgets; the shell opens them through the three
  // functions below (see services/BarWidgetHost).
  readonly property var barWidgets: barWidgetHost
  BarWidgetHost { id: barWidgetHost; host: root }
  function summonBarWidget(id) {
    if (!barWidgetHost.widget(id)) return false
    view = "rest"
    return barWidgetHost.summon(id)
  }
  function hideBarWidget(id) { return barWidgetHost.hide(id) }
  function isBarWidgetOpen(id) { return barWidgetHost.isOpen(id) }

  readonly property var addons: addonHost
  Addons { id: addonHost; host: root; settings: root.settings }

  readonly property var keyboard: keyboardLayout
  KeyboardLayout { id: keyboardLayout }

  readonly property var clipboard: clipboardWatcher
  ClipboardWatcher {
    id: clipboardWatcher
    home: root.home
    settings: root.settings
    onCopied: root.showFeedback("", 2200, "clipboard")
  }

  property bool surfaceContentReady: false
  property string feedback: ""
  property string feedbackKind: ""
  property var surfaceNames: []
  // Once per screen's copy of a view; it stops counting as one when the last
  // copy goes (an addon switched off, a screen unplugged).
  function registerSurface(name) {
    surfaceNames = surfaceNames.concat([name])
  }
  function unregisterSurface(name) {
    var i = surfaceNames.indexOf(name)
    if (i === -1) return
    var next = surfaceNames.slice()
    next.splice(i, 1)
    surfaceNames = next
    if (view === name && next.indexOf(name) === -1) view = "rest"
  }
  readonly property bool surfaceOpen: surfaceNames.indexOf(view) !== -1
  property bool initialized: false
  readonly property bool barHidden: barOffFlag.count > 0
  property bool forceHidden: false
  FolderListModel {
    id: barOffFlag
    folder: "file://" + root.home + "/.local/state/eshos/toggles"
    nameFilters: ["bar-off"]
    showDirs: false
    showHidden: true
  }

  // Auto-hide. The screensaver and fullscreen come live from Wayland and
  // Quickshell's own tracking; only "floating" lives in Hyprland's client
  // list, which Quickshell refetches on request. So while Hide on Tiling is
  // on, a burst of window events asks for it once.
  readonly property bool screensaverActive: ToplevelManager.toplevels.values
    .some(function(t) { return t.appId === "org.eshos.screensaver" })
  readonly property bool autoHideTiling: settings.autoHideTiling
  onAutoHideTilingChanged: if (autoHideTiling) tilingRefreshTimer.restart()
  Connections {
    target: Hyprland
    enabled: root.autoHideTiling
    function onRawEvent(event) {
      var n = String((event && event.name) || "")
      if (["changefloatingmode", "openwindow", "closewindow", "movewindowv2"].indexOf(n) >= 0)
        tilingRefreshTimer.restart()
    }
  }
  Timer {
    id: tilingRefreshTimer
    interval: 60
    onTriggered: Hyprland.refreshToplevels()
  }

  function surfaceOpenFor(v) { return surfaceNames.indexOf(v) !== -1 }

  // Going straight from one view to another, the new one starts halfway
  // through the old one's fade: both are blurred by then (see Surface), so
  // there's no legible overlap and no empty moment.
  property string previousView: "rest"
  property bool switchingSurface: false

  onViewChanged: {
    if (!surfaceOpenFor(view) && view !== "polkit") heldOutput = ""
    else if (!heldOutput) heldOutput = outputName
    if (view === "rest" && updateAnnouncePending) Qt.callLater(announceUpdate)
    surfaceContentReady = false
    switchingSurface = surfaceOpenFor(previousView) && surfaceOpenFor(view)
    previousView = view
    if (switchingSurface) surfaceSwitchEndTimer.restart()
    else surfaceSwitchEndTimer.stop()
    if (surfaceOpenFor(view)) surfaceRevealTimer.restart()
    else surfaceRevealTimer.stop()
  }

  SystemClock { id: clock; precision: SystemClock.Seconds }
  PwObjectTracker { objects: [Pipewire.defaultAudioSink] }

  function showFeedback(message, duration, kind) {
    if (surfaceOpen || pilotStopPill || view === "polkit") return
    if (feedbackKind === "notification" && kind !== "notification" && feedbackTimer.running) return
    feedback = String(message || "")
    feedbackKind = String(kind || "system")
    view = "feedback"
    feedbackTimer.interval = duration || 2800
    feedbackTimer.restart()
  }

  // The HUD shows when the volume or mute state differs from the last one seen
  // on the same output. An output's first reading (at startup, or after
  // switching outputs) is it reporting in, so it's only remembered.
  property var hudSink: null
  property real hudVolume: -1
  property bool hudMuted: false
  function volumeFeedback() {
    var sink = Pipewire.defaultAudioSink
    if (!initialized || !sink || !sink.ready || volume < 0) return
    var changed = hudSink === sink && (volume !== hudVolume || muted !== hudMuted)
    hudSink = sink
    hudVolume = volume
    hudMuted = muted
    if (changed && settings.volumeHud) showFeedback("", 1800, "volume")
  }
  readonly property bool sinkReady: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.ready)
  onVolumeChanged: volumeFeedback()
  onMutedChanged: volumeFeedback()
  onSinkReadyChanged: volumeFeedback()
  Component.onCompleted: {
    initialized = true
    if (autoHideTiling) tilingRefreshTimer.restart()
  }

  // The media service handles the media keys and summons the stock OSD, which
  // is off, so the island watches every player instead: the one that paused,
  // resumed or changed track is the one shown, whichever the service calls
  // active. The pill waits a beat so a skip (title and state changing
  // together) shows once, and a player that is closing (stopping, then
  // vanishing) shows nothing.
  Instantiator {
    model: Mpris.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() { root.mediaFeedback(modelData) }
      function onTrackTitleChanged() { root.mediaFeedback(modelData) }
    }
  }
  function mediaFeedback(player) {
    if (!initialized || !settings.playbackOsd) return
    mediaFeedbackTimer.player = player
    mediaFeedbackTimer.restart()
  }
  Timer {
    id: mediaFeedbackTimer
    interval: 250
    property var player: null
    onTriggered: {
      var players = Mpris.players ? Mpris.players.values : []
      if (!player || players.indexOf(player) < 0 || !root.settings.playbackOsd) return
      var title = String(player.trackTitle || "")
      if (title === "") return
      var artist = String(player.trackArtist || "")
      root.showOsd(JSON.stringify({
        icon: player.isPlaying ? "media-play" : "media-pause",
        message: title + (artist ? " - " + artist : ""),
        duration: "1500"
      }))
    }
  }

  // ---------- eshOS OSD ----------
  //
  // Payloads from the `osd` IPC target (eshos-osd and eshOS's scripts)
  // and from the backlight watch, shown in the island's own pill. Volume and
  // mute payloads are skipped while the sink watcher above covers them.
  property string osdIcon: ""
  property string osdMessage: ""
  property bool osdProgress: false
  property real osdValue: 0
  property real osdMaxValue: 100
  function showOsd(payloadJson) {
    var p
    try { p = JSON.parse(String(payloadJson || "{}")) } catch (e) { return }
    var state = OsdModel.stateForShow(p.icon || "", p.message || "",
      p.value === undefined ? "" : String(p.value),
      p.max === undefined ? "100" : String(p.max),
      p.progressText || "",
      p.duration === undefined ? "" : String(p.duration))
    if (settings.volumeHud && /^(volume|mute)/.test(state.iconKey)) return
    if (!settings.brightnessHud && /^(brightness|display)$/.test(state.iconKey)) return
    osdIcon = state.icon
    osdMessage = state.message
    osdProgress = state.hasProgress
    osdValue = state.value
    osdMaxValue = state.maxValue
    showFeedback("", state.duration > 0 ? state.duration : 1200, "osd")
  }

  readonly property var setup: companionSetup
  CompanionSetup {
    id: companionSetup
    home: root.home
    onFailureBanner: function(row) { root.showBanner(row, 10000) }
  }

  readonly property var updater: islandUpdater
  IslandUpdater {
    id: islandUpdater
    pluginDir: root.setup.pluginDir
    onAvailable: root.announceUpdate()
    onFailed: function(row) { root.showBanner(row, 15000) }
  }
  OsdBridge { id: osdBridge; host: root }
  UsbMonitor {
    onDeviceStatusChanged: function(message) {
      root.showOsd(JSON.stringify({ icon: "󰕓", message: message, duration: 2400 }))
    }
  }
  // The banner waits until nothing else is on the island.
  property bool updateAnnouncePending: false
  function announceUpdate() {
    if (surfaceOpen || view === "feedback") { updateAnnouncePending = true; return }
    updateAnnouncePending = false
    showBanner(updater.bannerRow("A new version is ready. Click to update."), 10000)
  }
  function updateIsland() {
    if (updater.status === "updating") return
    showBanner(updater.bannerRow("Updating Island…"), 120000)
    updater.update()
  }

  Timer {
    id: feedbackTimer
    repeat: false
    onTriggered: {
      if (root.view === "feedback") root.view = "rest"
      root.feedbackKind = ""
    }
  }

  Timer {
    id: surfaceRevealTimer
    interval: root.switchingSurface ? Math.round(root.theme.motionDuration("exit") / 2) : root.theme.contentRevealDelay
    repeat: false
    onTriggered: root.surfaceContentReady = true
  }
  // Once the new view has settled the switch is over, so the view resizing
  // itself afterwards moves as usual.
  Timer {
    id: surfaceSwitchEndTimer
    interval: Math.round(root.theme.motionDuration("exit") / 2) + root.theme.motionDuration("morph")
    repeat: false
    onTriggered: root.switchingSurface = false
  }

  readonly property var notifications: notificationClient
  NotificationClient {
    id: notificationClient
    home: root.home
    historyVisible: root.view === "controls" || root.view === "notifications"
    stacked: root.settings.stackNotifications
    // Keeps the pill in step when the notification is dismissed elsewhere.
    onDismissedElsewhere: if (root.notificationPill) root.dismissFeedback()
    onArrived: function(row) {
      // One with buttons stays long enough to press one.
      if (!root.surfaceOpen) root.showFeedback(String(row.summary || row.app || "Notification"),
        Math.max(root.settings.bannerSeconds * 1000, root.settings.notificationButtons && (row.actions || []).length > 0 ? 8000 : 0), "notification")
    }
  }
  // The island's own banners (setup, updates) in the notification pill.
  function showBanner(row, duration) {
    notifications.last = row
    showFeedback("", duration, "notification")
  }

  function dismissFeedback() {
    feedbackTimer.stop()
    feedbackKind = ""
    view = "rest"
  }
  function dismissPillNotification() {
    var row = notifications.last
    dismissFeedback()
    if (row) notifications.command("dismissKey", row)
  }

  property string menuRoute: "root"

  // A tray app whose own menu the tray view opens straight to (see
  // TrayList), set by a right click on it in the hover capsules.
  property var trayMenuFor: null
  readonly property string hoverMode: settings.hoverStyle ? settings.hoverStyle : settings.hoverCapsules ? "capsules" : settings.hoverExpand ? "expand" : "none"

  function toggleView(name) {
    view = view === name ? "rest" : name
    return view
  }

  // caelestia: lockGeometry() again, for callers inside the shell.
  EshosCommons.ShellIpc {
    target: "caelestia.island"
    function lockGeometry(): string { return caelestiaIslandIpc.lockGeometry() }
  }

  IpcHandler {
    id: caelestiaIslandIpc
    target: "guilhermerisu.island"
    function show(name: string): string {
      // A view that isn't there (a disabled addon's) leaves the island alone.
      if (!root.surfaceOpenFor(name)) return root.view
      if (name === "menu") root.menuRoute = "root"
      return root.toggleView(name)
    }
    function openMenu(route: string): string {
      root.menuRoute = String(route || "root")
      root.view = "menu"
      return root.view
    }
    // An addon's pane in Settings (System Stats, Agents, Displays); again, while it's
    // showing, closes Settings (see SettingsView).
    function addonSettings(id: string): string {
      var addon = root.addons.root(id)
      var pages = addon ? addon.settingsPages || [] : []
      if (!pages.length) return root.view
      // Already open: SettingsView takes the page itself (or closes).
      if (root.view === "settings") root.settingsPage = pages[0].title
      else root.openSettings(pages[0].title)
      return root.view
    }
    function toggle(): string { return root.toggleView("controls") }
    function themes(): string { return root.toggleView("themes") }
    function wallpapers(): string { return root.toggleView("wallpapers") }
    function apps(): string { return root.toggleView("apps") }
    function power(): string { return root.toggleView("power") }
    // Ask AI's, while that addon is enabled (see addons/ask).
    function ask(question: string): string {
      var ask = root.addons.root("ask")
      if (ask) ask.ask(question)
      return root.view
    }
    // From services/update.sh, when the update couldn't go ahead.
    function updateFailed(reason: string): string {
      root.updater.fail(reason)
      return "shown"
    }
    function companionStatus(): string { return root.setup.status }
    function installCompanion(): string {
      root.setup.install()
      return "installing"
    }
    function clearNotifications(): string {
      notifications.clearAll()
      return "cleared"
    }
    function toggleFocus(): string {
      var svc = root.shell ? root.shell.firstPartyServiceFor("eshos.notifications") : null
      if (!svc) return "unavailable"
      svc.setDoNotDisturb(!svc.doNotDisturb)
      return svc.doNotDisturb ? "on" : "off"
    }
    // Flips both "Hide automatically" settings together (fullscreen and tiled).
    function toggleAutoHide(): string {
      root.forceHidden = !root.forceHidden
      return root.forceHidden ? "hidden" : "shown"
    }
    // caelestia: the island's shape on screen right now, in screen pixels.
    function lockGeometry(): string {
      var it = root.caelestiaIslands[root.outputName]
      if (!it) return "{}"
      var a = it.mapToItem(null, 0, 0), b = it.mapToItem(null, it.width, it.height)
      var k = (b.x - a.x) / Math.max(1, it.width)
      return JSON.stringify({ screen: root.outputName, x: a.x, y: a.y, w: b.x - a.x, h: b.y - a.y,
        top: Math.max(0, it.topLeftRadius) * k, bottom: Math.max(0, it.radius) * k, notch: !!root.settings.notch,
        view: root.view, pill: it.activePill ? String(it.activePill).split("(")[0] : "", target: it.targetWidth * k })
    }
    function showHistory(): string {
      root.view = "controls"
      return root.view
    }
    function close(): string {
      root.view = "rest"
      return "rest"
    }
  }

  // An open view closes on a click outside the island (see outsideArea),
  // armed a moment after it opens so the click that opened it can't count.
  property bool outsideClickArmed: false
  readonly property bool closesOnOutsideClick: surfaceOpen && outsideClickArmed
  Timer {
    interval: 120
    running: root.surfaceOpen && !root.outsideClickArmed
    onTriggered: root.outsideClickArmed = true
  }
  onSurfaceOpenChanged: if (!surfaceOpen) outsideClickArmed = false
  Variants {
    model: Quickshell.screens
    delegate: Component { Scope {
      id: perScreen
      required property var modelData
      PanelWindow {
        id: window
        screen: perScreen.modelData
        visible: perScreen.modelData.name === root.outputName
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.namespace: "eshos-island"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: (island.activeSurface && island.activeSurface.wantsKeyboard)
            || (root.pilot && root.pilot.receiving)
          ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        readonly property var monitor: Hyprland.monitorFor(screen)
        readonly property var activeWorkspace: (monitor && monitor.activeWorkspace) ? monitor.activeWorkspace : Hyprland.focusedWorkspace

        readonly property bool hasFullscreen: {
          var ws = activeWorkspace
          if (!ws) return false
          if (ws.hasFullscreen) return true
          var tl = ws.toplevels.values
          for (var i = 0; i < tl.length; i++)
            if (tl[i].wayland && tl[i].wayland.fullscreen) return true
          return false
        }
        readonly property bool hasScreensaver: root.screensaverActive

        readonly property bool hasTiled: {
          var ws = activeWorkspace
          var tl = ws ? ws.toplevels.values : []
          for (var i = 0; i < tl.length; i++) {
            var ipc = tl[i].lastIpcObject
            if (ipc && ipc.mapped !== false && !ipc.hidden && !ipc.floating) return true
          }
          return false
        }

        readonly property bool autoHideCondition: (
          root.forceHidden ||
          (root.settings.autoHideFullscreen && hasFullscreen) ||
          hasScreensaver ||
          (root.settings.autoHideTiling && hasTiled)
        )

        property bool edgeRevealed: false
        Timer {
          id: edgeLeaveTimer
          interval: 400
          onTriggered: window.edgeRevealed = false
        }

        readonly property bool isEffectivelyHidden: (root.barHidden || autoHideCondition)
          && (root.view === "rest" || hasScreensaver)
          && !root.pilotStopPill
          && !(root.addons.ongoing && root.addons.ongoing.revealIsland === true)

        // Hover at the top edge can bring a hidden island back.
        readonly property bool revealArmed: isEffectivelyHidden && !hasScreensaver

        readonly property bool islandHidden: isEffectivelyHidden
          && !(revealArmed && edgeRevealed)

        // Only the island takes input, except while a view is open: then the
        // whole screen does, so outsideArea can close it. While the island can
        // auto-hide, revealStrip takes hover input at the edge to slide it back.
        mask: Region {
          item: root.closesOnOutsideClick ? outsideArea : window.islandHidden ? null : island
          regions: [
            Region { item: window.revealArmed ? revealStrip : null },
            Region { item: satellitePill && satellitePill.shown ? satellitePill : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.leftGroup : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.rightGroup : null }
          ]
        }
        // Everything the island draws lives in uiScale-d space, scaled from the
        // top centre so it stays attached to the top edge.
        Item {
          id: uiScaler
          readonly property real s: root.uiScale
          width: parent.width / s
          height: parent.height / s
          x: (parent.width - width) / 2
          y: 0
          scale: s
          transformOrigin: Item.Top
        MouseArea {
          id: outsideArea
          anchors.fill: parent
          enabled: root.closesOnOutsideClick
          acceptedButtons: Qt.AllButtons
          // Clicks on the island's blank space fall through to here too.
          onPressed: function(mouse) {
            if (!island.contains(mapToItem(island, mouse.x, mouse.y))) root.view = "rest"
          }
        }

        Item {
          id: revealStrip
          anchors.top: parent.top
          anchors.horizontalCenter: parent.horizontalCenter
          width: Math.max(island.width + 80, 260)
          // Once revealed it reaches down past the island, so the gap above
          // the floating pill still counts as hovering and doesn't hide it.
          height: !window.revealArmed ? 0
            : window.edgeRevealed ? (root.settings.notch ? 0 : 8) + island.height : 4
          visible: height > 0

          HoverHandler {
            id: revealHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
                window.edgeRevealed = true
              } else {
                if (!islandPointerHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
        }

        // While a view is open the island floats over the windows: a soft,
        // wide shadow for depth plus a tight, darker one where it meets them
        // (the resting pill stays flat, like hardware).
        // The tight one is the squircle itself, blurred: a rounded-rect
        // shadow would peek out where the squircle's corners ease in.
        Item {
          x: island.x
          y: island.y + 2
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          opacity: root.surfaceOpen ? 1 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
          layer.enabled: visible
          layer.effect: MultiEffect { blurEnabled: true; blurMax: 8; blur: 1 }
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: Qt.rgba(0, 0, 0, 0.4)
              PathSvg { path: island.outline }
            }
          }
        }
        IslandShadow { shape: island; offset.y: 14; blur: 48; spread: -4; color: Qt.rgba(0, 0, 0, 0.6) }

        // Hovering the resting island splits the bar's items into capsules
        // beside it (see HoverCapsules).
        HoverCapsules {
          id: hoverCapsules
          host: root
          island: island
          shown: (root.hoverMode === "capsules") && island.capsulesShown && !window.islandHidden
          anchors.fill: parent
          // Under the island, so the capsules can start tucked beneath it.
          z: -1
        }

        NotchEar { shape: island }
        NotchEar { shape: island; mirrored: true }

        Rectangle {
          id: island
          Item { Component.onCompleted: root.caelestiaIslands[perScreen.modelData.name] = island }
          x: (parent.width - width) / 2
          // On a spring like the shape, so hiding and showing again quickly
          // turns around smoothly.
          MotionSpring { id: ySpring; theme: root.theme; pace: "standard"; target: window.islandHidden ? -island.height - 20 : root.settings.notch ? 0 : 8 }
          y: ySpring.value
          readonly property Item activeSurface: views.surfaceFor(root.view)
          readonly property Item activePill: pills.active
          readonly property bool glanceHovered: clockHover.hovered || islandPointerHover.hovered || (satellitePill && satellitePill.isHovered)
          property bool glanceActive: false
          readonly property bool hasGlanceItems: glanceBar ? glanceBar.hasItems : false
          Timer {
            id: glanceLeaveTimer
            interval: 180
            onTriggered: island.glanceActive = false
          }
          onGlanceHoveredChanged: {
            if (glanceHovered) {
              glanceLeaveTimer.stop()
              if (root.hoverMode === "expand" && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill) island.glanceActive = true
            } else {
              glanceLeaveTimer.restart()
            }
          }

          readonly property bool capsulesHovered: clockHover.hovered || islandPointerHover.hovered || (hoverCapsules && hoverCapsules.hovered)
          property bool capsulesActive: false
          Timer {
            id: capsulesLeaveTimer
            interval: 180
            onTriggered: island.capsulesActive = false
          }
          // A moment's pause before showing, like macOS's hover reveals, so
          // passing over the island doesn't flash the capsules.
          Timer {
            id: capsulesEnterTimer
            interval: root.theme.scaled(80)
            onTriggered: if (root.hoverMode === "capsules" && root.resting) island.capsulesActive = true
          }
          onCapsulesHoveredChanged: {
            if (capsulesHovered) {
              capsulesLeaveTimer.stop()
              if (!island.capsulesActive) capsulesEnterTimer.restart()
            } else {
              capsulesEnterTimer.stop()
              capsulesLeaveTimer.restart()
            }
          }

          Connections {
            target: root
            function onViewChanged() {
              if (root.view !== "rest" && !(root.volumePill && island.capsulesActive)) {
                island.glanceActive = false
                island.capsulesActive = false
                glanceLeaveTimer.stop()
                capsulesLeaveTimer.stop()
                capsulesEnterTimer.stop()
              }
            }
          }
          readonly property bool hasNonMediaActivePill: pills.active !== null && pills.active !== mediaPillItem
          readonly property bool isGlanceExpanded: island.glanceActive && (root.hoverMode === "expand") && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill
          readonly property bool capsulesShown: island.capsulesActive && (root.hoverMode === "capsules") && (root.resting || root.volumePill)
          // How much wider than a bare time the chosen clock format is; the
          // resting pill and the pills that keep the clock in the middle grow by it.
          readonly property real clockExtra: Math.max(0, Math.ceil(clockLabel.advanceWidth || clockMetrics.advanceWidth) + 56 - 100)
          readonly property real baseGlanceWidth: root.settings.notch ? 420 : 440
          readonly property real glanceWidth: glanceBar && glanceBar.neededWidth > 0
            ? Math.min(baseGlanceWidth + clockExtra, Math.max(180, glanceBar.neededWidth))
            : baseGlanceWidth + clockExtra
          readonly property real targetWidth: activeSurface ? activeSurface.islandWidth
            : island.isGlanceExpanded ? island.glanceWidth
            : activePill ? activePill.pillWidth + (activePill.keepsClock ? clockExtra : 0)
              + (activePill.caelestiaNoInset ? 0 : 2 * root.caelestiaPillInset)
            : root.view === "feedback" ? 280
            : root.setup.needsSetup ? (root.setup.warning.length > 24 ? 320 : 250)
            : 100 + clockExtra + (root.settings.notch ? 45 : 16)  // restWider (caelestia: tighter as a pill)
          readonly property real targetHeight: activeSurface ? activeSurface.islandHeight
            : island.isGlanceExpanded ? (root.mediaPill ? root.pillHeight : root.clockHeight)
            : activePill ? activePill.pillHeight
            : root.view === "rest" ? root.clockHeight : 52
          readonly property real targetRadius: activeSurface && activeSurface.cornerRadius > 0 ? activeSurface.cornerRadius
            : activePill && activePill.pillRadius > 0 ? activePill.pillRadius
            : root.surfaceOpen ? 30 : 38
          readonly property real radiusCap: radiusSpring.value
          radius: Math.min(height / 2, root.settings.notch && !root.surfaceOpen ? Math.min(radiusCap, 16) : radiusCap)
          topLeftRadius: root.settings.notch ? 0 : radius
          topRightRadius: root.settings.notch ? 0 : radius
          readonly property bool lifted: root.view === "rest" && clockHover.hovered && !root.settings.notch && !island.isGlanceExpanded && !island.capsulesShown
          // Lifts a touch under the pointer and squishes while pressed, then
          // springs back past its size on release, like the iPhone's island.
          // The springs run in hundredths, as they settle to a tenth of a unit.
          readonly property bool squished: !root.settings.notch && (islandTap.pressed || squishHold.running)
          Timer { id: squishHold; interval: root.theme.motionDuration("press") }
          MotionSpring { id: liftSpring; theme: root.theme; pace: "quick"; target: island.lifted ? 100 : 0 }
          MotionSpring {
            id: pressSpring
            theme: root.theme
            pace: island.squished ? "press" : "standard"
            bounce: island.squished ? 0 : 0.35
            target: island.squished ? 100 : 0
          }
          scale: root.settings.notch ? 1.0 : (1 + liftSpring.value * 0.00018 - pressSpring.value * 0.0003)
          // With the notch the island hangs from the top edge, so it scales from there.
          transformOrigin: root.settings.notch ? Item.Top : Item.Center
          HoverHandler { id: clockHover; enabled: root.view === "rest" }
          HoverHandler {
            id: islandPointerHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
              } else {
                if (window.edgeRevealed && !revealHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
          // The black itself is the squircle below; the Rectangle only keeps
          // the radius and clipping the pills and views rely on.
          color: "transparent"
          clip: true
          readonly property var cornerRadii: ({ topLeft: topLeftRadius, topRight: topRightRadius, bottomLeft: radius, bottomRight: radius })
          readonly property string outline: Squircle.path(width, height, cornerRadii, 0.6)
          // The same outline inset half a pixel, so a 1px edge stroke lands
          // inside the shape. Only built while the edge shows, so a resting
          // pill's morphs redraw one outline, not two.
          readonly property string edgeOutline: !islandEdge.visible ? ""
            : root.settings.notch ? Squircle.notchPath(width - 1, height - 1, Math.max(0, radius - 0.5), 10, 0.6)
            : Squircle.path(width - 1, height - 1, ({
                topLeft: Math.max(0, topLeftRadius - 0.5), topRight: Math.max(0, topRightRadius - 0.5),
                bottomLeft: Math.max(0, radius - 0.5), bottomRight: Math.max(0, radius - 0.5) }), 0.6)
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: root.theme.background
              Behavior on fillColor { MotionColorAnimation { theme: root.theme } }
              PathSvg { path: island.outline }
            }
          }
          // Width, height and corners ride springs, so a change of mind
          // mid-morph keeps its momentum. Growing, the width leads and the
          // height follows a beat later, each swinging a touch past its size
          // as the Dynamic Island does; shrinking, the height goes first. A
          // pill shrinking back (an activity ending) dips a little under its
          // size before it settles, a shrug; closing a view lands flat.
          // Going from one view to a smaller one is a way back, as quick as a close.
          readonly property bool shrinkingToView: root.switchingSurface && (targetHeight < heightSpring.value - 1 || targetWidth < widthSpring.value - 1)
          readonly property string morphPace: root.surfaceOpen && !shrinkingToView ? "morph" : "collapse"
          MotionSpring { id: widthSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: heightSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: radiusSpring; theme: root.theme; pace: island.morphPace; target: island.targetRadius }
          Timer { id: widthLag; interval: root.theme.morphLag; onTriggered: widthSpring.target = island.targetWidth }
          Timer { id: heightLag; interval: root.theme.morphLag; onTriggered: heightSpring.target = island.targetHeight }
          // A view settles its height over a few frames as it lays out; a
          // lag already counting keeps counting and lands on the latest
          // size, so the height still trails the width by one beat.
          readonly property bool shrugs: !root.surfaceOpen && heightSpring.value <= 120
          onTargetWidthChanged: {
            widthSpring.bounce = targetWidth > widthSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetWidth < widthSpring.value) { if (!widthLag.running) widthLag.start(); return }
            widthLag.stop()
            widthSpring.target = targetWidth
          }
          onTargetHeightChanged: {
            heightSpring.bounce = targetHeight > heightSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetHeight > heightSpring.value) { if (!heightLag.running) heightLag.start(); return }
            heightLag.stop()
            heightSpring.target = targetHeight
          }
          Component.onCompleted: {
            widthSpring.target = widthSpring.value = targetWidth
            heightSpring.target = heightSpring.value = targetHeight
          }
          width: Math.max(40, widthSpring.value)
          height: Math.max(28, heightSpring.value)

          function tap(position) {
            feedbackTimer.stop()
            if (island.activePill) island.activePill.clicked(position)
            else if (root.view === "rest" && root.setup.needsSetup) root.setup.pillClicked()
            else root.view = "controls"
          }

          MouseArea {
            id: islandTap
            anchors.fill: parent
            enabled: root.view === "rest" || root.view === "feedback"
            onPressed: squishHold.restart()
            onClicked: function(mouse) { island.tap(mouse) }
          }

          MultiPointTouchArea {
            id: islandTouch
            anchors.fill: parent
            enabled: islandTap.enabled
            mouseEnabled: false
            maximumTouchPoints: 1
            property bool handled: false
            property bool moved: false
            property bool startedOnNotification: false

            function dispatch(action) {
              Quickshell.execDetached(["hyprctl", "dispatch", action])
            }

            function swipe(point) {
              if (handled) return
              var dx = point.x - point.startX
              var dy = point.y - point.startY
              if (Math.abs(dx) >= 8 || Math.abs(dy) >= 8) {
                moved = true
                touchHold.stop()
              }
              if (Math.abs(dx) >= 32 && Math.abs(dx) > Math.abs(dy) * 1.3) {
                handled = true
                if (startedOnNotification || root.notificationPill) {
                  if (root.notificationPill) root.dismissFeedback()
                  return
                }
                dispatch(dx > 0 ? 'hl.dsp.focus({ workspace = "m-1" })'
                                : 'hl.dsp.focus({ workspace = "m+1" })')
              }
            }

            Timer {
              id: touchHold
              interval: 500
              onTriggered: {
                islandTouch.handled = true
                islandTouch.dispatch('hl.dsp.workspace.toggle_special("special")')
              }
            }

            onPressed: {
              handled = false
              moved = false
              startedOnNotification = root.notificationPill
              touchHold.restart()
            }
            onUpdated: function(points) { if (points.length) swipe(points[0]) }
            onReleased: function(points) {
              touchHold.stop()
              if (!points.length) return
              swipe(points[0])
              if (!handled && !moved) island.tap(points[0])
            }
            onCanceled: touchHold.stop()
            onEnabledChanged: if (!enabled) touchHold.stop()
          }

          // The live activities (see IslandPill); at most one is shown at a time.
          Item {
            id: pills
            anchors.fill: parent
            anchors.leftMargin: active && !active.caelestiaNoInset ? root.caelestiaPillInset : 0
            anchors.rightMargin: anchors.leftMargin
            readonly property Item active: {
              for (var i = 0; i < children.length; i++) if (children[i].shown) return children[i]
              return null
            }
            NotificationPill { host: root; shape: island; anchors.fill: parent }
            VolumeSlider { host: root; anchors.fill: parent }
            OsdPill { host: root; anchors.fill: parent }
            ClipboardPill { host: root; anchors.fill: parent }
            DevicePill { host: root; anchors.fill: parent }
            WorkspacePill { host: root; anchors.fill: parent }
            AddonPills { host: root; anchors.fill: parent }
            RecordingPill { host: root; anchors.fill: parent }
            MediaPill { id: mediaPillItem; host: root; shape: island; anchors.fill: parent }
            DownloadPill { host: root; anchors.fill: parent }
          }

          Binding { id: restingWidthBinding; target: root; property: "restingWidth"; value: island.clockExtra + (root.settings.notch ? 145 : 116) }
          GlanceBar {
            id: glanceBar
            host: root
            shown: island.isGlanceExpanded
            clockWidth: Math.max(clockLabel.width, clockLabel.advanceWidth || clockMetrics.advanceWidth)
            anchors.fill: parent
          }

          IslandLabel { id: clockLabel; host: root; pill: island.activePill; anchors.centerIn: parent }
          TextMetrics { id: clockMetrics; font: clockLabel.font; text: root.clockStacked ? root.clockWidestText : root.clockText }

          Views { id: views; host: root; anchors.fill: parent }
        }
        // A faint light edge around the open island (and banners like
        // notifications), so the fill still reads against a matching
        // wallpaper; fainter on the resting pill while it's lifted.
        Item {
          id: islandEdge
          x: island.x
          y: island.y
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          readonly property bool prominent: root.surfaceOpen || root.view === "feedback"
          opacity: prominent ? 1 : (island.lifted || island.isGlanceExpanded) ? 0.6 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: islandEdge.prominent || island.lifted || island.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
          Shape {
            anchors.fill: parent
            anchors.margins: 0.5
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: 1
              // Same hairline as open-view chrome (cards, wells), so banners
              // don't read brighter than an expanded island.
              strokeColor: root.theme.hairline
              fillColor: "transparent"
              PathSvg { path: island.edgeOutline }
            }
          }
        }

        MediaSatellitePill {
          id: satellitePill
          host: root
          shape: island
          hasMediaInGlance: glanceBar ? (glanceBar.left1Kind === "media" || glanceBar.left2Kind === "media"
            || glanceBar.right1Kind === "media" || glanceBar.right2Kind === "media") : false
        }
        }
      }

      // The strip Hyprland keeps free for the resting island, so tiled windows
      // start under it. Fixed, so views opening and the morph never move the
      // windows; it goes while the island is hidden for good (bar off, or an
      // auto-hide), not with edgeRevealed or an open view. A window of its own
      // because the island's is full-screen with no exclusive zone. An island
      // that follows the focused monitor reserves on all of them, or every
      // change of focus would re-tile two monitors.
      PanelWindow {
        screen: window.screen
        visible: (window.visible || !root.outputPinned) && root.settings.reserveSpace && !root.barHidden && !window.autoHideCondition
        color: "transparent"
        anchors { top: true; left: true; right: true }
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: Math.ceil(((root.settings.notch ? 0 : 8) + root.clockHeight) * root.uiScale)
        implicitHeight: exclusiveZone
        // Nothing to click: the island's own window is above it.
        mask: Region {}
        WlrLayershell.namespace: "eshos-island-reserve"
        WlrLayershell.layer: WlrLayer.Top
      }
    } }
  }

  // A shadow under the island, there while a view is open.
  component IslandShadow: RectangularShadow {
    required property Item shape
    x: shape.x
    y: shape.y
    width: shape.width
    height: shape.height
    radius: shape.radius
    opacity: root.surfaceOpen ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
  }

  // With the notch, a concave corner either side of the island where it
  // meets the top edge; `mirrored` is the right one.
  component NotchEar: Shape {
    id: ear
    required property Item shape
    property bool mirrored: false
    readonly property real r: 10
    visible: root.settings.notch && shape.y > -r
    x: mirrored ? shape.x + shape.width - 0.5 : shape.x - r
    y: shape.y
    width: r + 0.5
    height: r
    property real edgeOpacity: (root.surfaceOpen || root.view === "feedback") ? 1 : (shape.lifted || shape.isGlanceExpanded) ? 0.6 : 0
    Behavior on edgeOpacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen || root.view === "feedback" || shape.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
    // Drawn as the island is, so the two edges antialias alike where they meet.
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeWidth: -1
      fillColor: root.theme.background
      PathSvg {
        readonly property real r: ear.r
        path: ear.mirrored
          ? "M 0 0 L 0 " + r + " L 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0 Z"
          : "M " + (r + 0.5) + " 0 L " + (r + 0.5) + " " + r + " L " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0 Z"
      }
    }
    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      opacity: ear.edgeOpacity
      visible: opacity > 0.01
      ShapePath {
        strokeWidth: 1
        strokeColor: root.theme.hairline
        fillColor: "transparent"
        PathSvg {
          readonly property real r: ear.r
          path: ear.mirrored
            ? "M 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0"
            : "M " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0"
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/displays/DisplaysAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/displays/DisplaysAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import ".."

// Displays: macOS's System Settings → Displays as a pane in Settings (see
// DisplaysPage). The monitors are read from `hyprctl monitors all -j` while
// Settings is open, and again whenever one is plugged in or removed.
//
// The pane edits `draft`, a copy of the monitors as they are (`original`);
// Apply sends the changed ones to Hyprland (`hyprctl eval` of hl.monitor
// calls) and asks on the island whether to keep them (KeepPill). Keep writes them to
// monitors.lua (monitors.py); Revert, or ten seconds without an answer,
// sends the old ones back.
Addon {
  id: displaysAddon
  settingsPages: [{
    title: "Displays",
    source: Qt.resolvedUrl("DisplaysPage.qml"), properties: { displays: displaysAddon },
    about: "Arrange your monitors and set how they look.",
    search: "displays monitors screens arrangement arrange resolution refresh rate hz scale scaling larger text more space rotation rotate portrait enable disable turn off hdr high dynamic range color colour profile 10-bit night shift brightness ultradim extra dim text size font hyprland"
  }]

  // The question, on the resting island in place of the clock.
  pill: Component { KeepPill { displays: displaysAddon } }
  ongoing: confirming
  pillAsks: true
  pillWidth: 360
  pillHeight: 108
  function pillClicked() {}

  readonly property string configPath: host.home + "/.config/hypr/monitors.lua"
  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("monitors.py")).replace("file://", ""))

  // Or a zone of the control center is on screen (see zoneViews in Addon.qml).
  readonly property bool watching: host.view === "settings" || zoneViews > 0
  // Edits left pending when Settings closed are dropped, as macOS does.
  onWatchingChanged: if (watching) { refresh(true); readBrightness(); readTextSize(); wallpaperRead.running = true }
  // Read once at start too, so a monitor kept in HDR pauses Night Shift
  // (see below) from login on.
  Component.onCompleted: { refresh(true); wallpaperRead.running = true }

  // The wallpaper's real file, as the previews show it: eshos's own path is
  // a link that stays the same when the wallpaper changes, so it couldn't be
  // cached, and the previews wouldn't know to load the new one.
  property string wallpaper: ""
  Process {
    id: wallpaperRead
    command: ["readlink", "-f", displaysAddon.host.home + "/.local/state/eshos/current/background"]
    stdout: StdioCollector { onStreamFinished: displaysAddon.wallpaper = String(text).trim() }
  }

  // Every monitor, as the pane edits it (see entryFrom): `original` as they
  // are, `draft` with the pending edits; empty before the first read.
  property var original: []
  property var draft: []
  property bool loaded: false
  readonly property bool dirty: JSON.stringify(draft) !== JSON.stringify(original)
  property string selected: ""
  readonly property var selectedEntry: find(draft, selected)
  readonly property var enabledCount: draft.filter(function(e) { return !e.disabled }).length

  function find(list, name) {
    for (var i = 0; i < list.length; i++) if (list[i].name === name) return list[i]
    return null
  }
  function copy(value) { return JSON.parse(JSON.stringify(value)) }

  // ---------- Reading ----------

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (/^monitor(added|removed)/.test(event.name)) displaysAddon.refresh(false)
    }
  }
  property bool rerun: false
  property bool rerunReset: false
  property bool resetNext: false
  Process {
    id: reader
    command: ["hyprctl", "monitors", "all", "-j"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { displaysAddon.take(JSON.parse(text), displaysAddon.resetNext) } catch (e) {}
      }
    }
    onExited: if (displaysAddon.rerun) { displaysAddon.rerun = false; displaysAddon.refresh(displaysAddon.rerunReset) }
  }
  // `reset` drops pending edits; otherwise they're kept unless the monitors
  // plugged in changed.
  function refresh(reset) {
    if (reader.running) { rerun = true; rerunReset = rerunReset || !!reset; return }
    rerunReset = false
    resetNext = !!reset
    reader.running = true
  }
  function take(list, reset) {
    var next = list.map(entryFrom).sort(function(a, b) { return a.name < b.name ? -1 : 1 })
    var sameSet = next.map(function(e) { return e.name }).join() === original.map(function(e) { return e.name }).join()
    var keep = !reset && dirty && sameSet
    // Only when they differ: a new list rebuilds every preview drawn from it.
    var json = JSON.stringify(next)
    if (json !== JSON.stringify(original)) original = next
    if (!keep && json !== JSON.stringify(draft)) draft = copy(next)
    // No HDR left (turned off, or reverted): Night Shift back, if paused.
    if (!anyHdr && !confirming) resumeNight()
    loaded = true
    if (!find(draft, selected)) {
      var focused = next.filter(function(e) { return e.focused })[0]
      selected = focused ? focused.name : next.length ? next[0].name : ""
    }
  }

  // A monitor from hyprctl: its connector name, a title (the model, as
  // macOS names displays), its mode (rate as hyprctl lists it, "359.98"),
  // scale, transform, layout position, and the modes it offers.
  function entryFrom(m) {
    var modes = []
    var seen = {}
    ;(m.availableModes || []).forEach(function(text) {
      var r = /^(\d+)x(\d+)@([\d.]+)Hz$/.exec(text)
      if (!r || seen[text]) return
      seen[text] = true
      modes.push({ width: Number(r[1]), height: Number(r[2]), rate: r[3] })
    })
    var width = m.width, height = m.height
    // A monitor that's off may report no mode: its largest then.
    if (!(width > 0 && height > 0) && modes.length) {
      var largest = resolutionsOf(modes)[0]
      width = largest.width
      height = largest.height
    }
    return {
      name: String(m.name),
      title: String(m.model || m.name),
      maker: String(m.make || ""),
      width: width, height: height,
      rate: nearestRate(modes, width, height, m.refreshRate),
      scale: Number(Number(m.scale || 1).toFixed(6)),
      transform: Number(m.transform || 0),
      x: Math.round(m.x || 0), y: Math.round(m.y || 0),
      disabled: !!m.disabled,
      focused: !!m.focused,
      physicalWidth: Number(m.physicalWidth || 0), physicalHeight: Number(m.physicalHeight || 0),
      // Colour: 10 bits a channel when its format packs 2-10-10-10, the
      // colour management preset ("srgb", "wide", "hdr"…), and SDR's
      // brightness and saturation under HDR.
      bitdepth: /2101010/.test(String(m.currentFormat || "")) ? 10 : 8,
      cm: String(m.colorManagementPreset || "srgb"),
      sdrBrightness: Number(Number(m.sdrBrightness === undefined ? 1 : m.sdrBrightness).toFixed(2)),
      sdrSaturation: Number(Number(m.sdrSaturation === undefined ? 1 : m.sdrSaturation).toFixed(2)),
      modes: modes
    }
  }
  function nearestRate(modes, width, height, rate) {
    var best = "", gap = Infinity
    modes.forEach(function(mode) {
      if (mode.width !== width || mode.height !== height) return
      var d = Math.abs(Number(mode.rate) - rate)
      if (d < gap) { gap = d; best = mode.rate }
    })
    if (best !== "") return best
    var all = ratesOf(modes, width, height)
    return all.length && !(rate > 0) ? all[0] : Number(rate || 60).toFixed(2)
  }

  // ---------- Modes and scales ----------

  // The distinct resolutions, largest first.
  function resolutionsOf(modes) {
    var result = [], seen = {}
    modes.forEach(function(mode) {
      var key = mode.width + "x" + mode.height
      if (seen[key]) return
      seen[key] = true
      result.push({ width: mode.width, height: mode.height })
    })
    return result.sort(function(a, b) { return b.width * b.height - a.width * a.height || b.width - a.width })
  }
  // A resolution's refresh rates, fastest first.
  function ratesOf(modes, width, height) {
    var result = []
    modes.forEach(function(mode) {
      if (mode.width === width && mode.height === height && result.indexOf(mode.rate) === -1) result.push(mode.rate)
    })
    return result.sort(function(a, b) { return Number(b) - Number(a) })
  }
  // Scales Hyprland takes for a resolution: whole logical pixels, in the
  // 1/120 steps of fractional scaling, from 1 up to 3 or a logical width of
  // 1024, whichever is less.
  function validScales(width, height) {
    var result = []
    var most = Math.max(1, Math.min(3, width / 1024))
    for (var k = 120; k <= 360 && k / 120 <= most + 1e-9; k++)
      if ((width * 120) % k === 0 && (height * 120) % k === 0) result.push(Number((k / 120).toFixed(6)))
    return result.length ? result : [1]
  }
  function nearest(list, value) {
    var best = list[0]
    list.forEach(function(v) { if (Math.abs(v - value) < Math.abs(best - value)) best = v })
    return best
  }
  // Hyprland's own pick when no scale is set: 2 over 200 pixels per inch,
  // 1.5 over 140, else 1; here snapped to the scales it takes.
  function defaultScale(entry, width, height) {
    var inches = Math.sqrt(Math.pow(entry.physicalWidth, 2) + Math.pow(entry.physicalHeight, 2)) / 25.4
    var ppi = inches > 0 ? Math.sqrt(width * width + height * height) / inches : 0
    return nearest(validScales(width, height), ppi > 200 ? 2 : ppi > 140 ? 1.5 : 1)
  }
  // Up to five scales from Larger Text (largest) to More Space, spread
  // evenly (in ratio) over the ones it takes, with the default and the
  // current scale always among them.
  function scaleChoices(entry, width, height) {
    var valid = validScales(width, height)
    var fallback = defaultScale(entry, width, height)
    var picks = []
    if (valid.length <= 5) picks = valid.slice()
    else {
      var lo = valid[0], hi = valid[valid.length - 1]
      for (var i = 0; i < 5; i++) {
        var pick = nearest(valid, lo * Math.pow(hi / lo, i / 4))
        if (picks.indexOf(pick) === -1) picks.push(pick)
      }
    }
    var must = [fallback]
    if (entry.width === width && entry.height === height) must.push(Number(entry.scale.toFixed(6)))
    must.forEach(function(scale) {
      if (picks.some(function(p) { return Math.abs(p - scale) < 1e-4 })) return
      if (picks.length < 5) { picks.push(scale); return }
      // In place of the nearest pick that isn't also a must.
      var at = -1
      picks.forEach(function(p, j) {
        if (must.some(function(m) { return Math.abs(m - p) < 1e-4 })) return
        if (at < 0 || Math.abs(p - scale) < Math.abs(picks[at] - scale)) at = j
      })
      if (at >= 0) picks[at] = scale
    })
    return picks.sort(function(a, b) { return b - a }).map(function(scale) {
      return { scale: scale, width: Math.round(width / scale), height: Math.round(height / scale),
               isDefault: Math.abs(scale - fallback) < 1e-4 }
    })
  }

  // A monitor's box in the layout, in logical pixels, turned with it.
  function box(entry) {
    var w = Math.round(entry.width / entry.scale), h = Math.round(entry.height / entry.scale)
    if (entry.transform % 2 === 1) { var t = w; w = h; h = t }
    return { x: entry.x, y: entry.y, w: w, h: h }
  }

  // ---------- Editing ----------

  function edit(name, change) {
    var next = copy(draft)
    var entry = find(next, name)
    if (!entry) return
    var before = box(entry)
    var wasOn = !entry.disabled
    change(entry)
    if (!entry.disabled && wasOn) {
      // Neighbours right of or below a box that grew or shrank move with
      // its edge, as macOS keeps the arrangement.
      var after = box(entry)
      next.forEach(function(other) {
        if (other === entry || other.disabled) return
        if (other.x >= before.x + before.w) other.x += after.w - before.w
        if (other.y >= before.y + before.h) other.y += after.h - before.h
      })
    }
    draft = settle(next, entry.disabled ? "" : name)
  }
  function setResolution(name, width, height) {
    edit(name, function(entry) {
      var rates = ratesOf(entry.modes, width, height)
      entry.rate = rates.indexOf(entry.rate) !== -1 ? entry.rate : rates[0] || entry.rate
      if (!validScales(width, height).some(function(s) { return Math.abs(s - entry.scale) < 1e-4 }))
        entry.scale = defaultScale(entry, width, height)
      entry.width = width
      entry.height = height
    })
  }
  function setRate(name, rate) { edit(name, function(entry) { entry.rate = rate }) }
  function setScale(name, scale) { edit(name, function(entry) { entry.scale = scale }) }
  // A flipped monitor (transforms 4–7) stays flipped.
  function setRotation(name, quarter) {
    edit(name, function(entry) { entry.transform = quarter + (entry.transform >= 4 ? 4 : 0) })
  }
  // The last monitor on stays on.
  function setEnabled(name, on) {
    var entry = find(draft, name)
    if (!entry || (!on && !entry.disabled && enabledCount <= 1)) return
    edit(name, function(e) { e.disabled = !on })
  }
  // HDR is the "hdr" preset (or "hdredid", over the display's own
  // primaries), at 10 bits; turned off, the preset it had before comes back.
  function isHdr(entry) { return !!entry && /^hdr/.test(entry.cm) }
  property var sdrPresets: ({})
  function setHdr(name, on) {
    edit(name, function(entry) {
      if (on === isHdr(entry)) return
      if (on) {
        var kept = Object.assign({}, sdrPresets)
        kept[name] = { cm: entry.cm, bitdepth: entry.bitdepth }
        sdrPresets = kept
        entry.cm = entry.cm === "edid" ? "hdredid" : "hdr"
        entry.bitdepth = 10
      } else {
        var was = sdrPresets[name] || { cm: entry.cm === "hdredid" ? "edid" : "srgb", bitdepth: entry.bitdepth }
        entry.cm = was.cm
        entry.bitdepth = was.bitdepth
      }
    })
  }
  function setColorMode(name, cm) { edit(name, function(entry) { entry.cm = cm }) }
  function setBitDepth(name, bits) { edit(name, function(entry) { entry.bitdepth = bits }) }
  function setSdrBrightness(name, v) { edit(name, function(entry) { entry.sdrBrightness = v }) }
  function setSdrSaturation(name, v) { edit(name, function(entry) { entry.sdrSaturation = v }) }
  function move(name, x, y) {
    edit(name, function(entry) { entry.x = Math.round(x); entry.y = Math.round(y) })
  }
  function discard() { draft = copy(original) }

  // The layout made whole: no box overlapping another, and each touching
  // one along an edge. Boxes are placed nearest the origin first, `last`
  // after the rest; one that doesn't fit where it is goes to the nearest
  // spot against an edge of one already placed.
  function settle(list, last) {
    var on = list.filter(function(e) { return !e.disabled })
    on.sort(function(a, b) {
      if (a.name === last) return 1
      if (b.name === last) return -1
      return Math.abs(a.x) + Math.abs(a.y) - Math.abs(b.x) - Math.abs(b.y)
    })
    var placed = []
    on.forEach(function(entry) {
      var b = box(entry)
      if (placed.length && !(touchesAny(b, placed) && !overlapsAny(b, placed))) {
        var spot = attach(b, placed)
        entry.x = spot.x
        entry.y = spot.y
        b = box(entry)
      }
      placed.push(b)
    })
    return list
  }
  function overlaps(a, b) { return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h }
  function overlapsAny(b, boxes) { return boxes.some(function(o) { return overlaps(b, o) }) }
  function touches(a, b) {
    var sideBySide = (a.x + a.w === b.x || b.x + b.w === a.x) && a.y < b.y + b.h && b.y < a.y + a.h
    var stacked = (a.y + a.h === b.y || b.y + b.h === a.y) && a.x < b.x + b.w && b.x < a.x + a.w
    return sideBySide || stacked
  }
  function touchesAny(b, boxes) { return boxes.some(function(o) { return touches(b, o) }) }
  function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)) }
  function attach(b, boxes) {
    var best = null, gap = Infinity
    boxes.forEach(function(o) {
      var alongY = clamp(b.y, o.y - b.h + 1, o.y + o.h - 1)
      var alongX = clamp(b.x, o.x - b.w + 1, o.x + o.w - 1)
      ;[{ x: o.x + o.w, y: alongY }, { x: o.x - b.w, y: alongY },
        { x: alongX, y: o.y + o.h }, { x: alongX, y: o.y - b.h }].forEach(function(spot) {
        var moved = { x: spot.x, y: spot.y, w: b.w, h: b.h }
        if (overlapsAny(moved, boxes)) return
        var d = Math.hypot(spot.x - b.x, spot.y - b.y)
        if (d < gap) { gap = d; best = spot }
      })
    })
    if (best) return best
    // Boxed in on every side: to the right of everything.
    var right = Math.max.apply(null, boxes.map(function(o) { return o.x + o.w }))
    var top = Math.min.apply(null, boxes.map(function(o) { return o.y }))
    return { x: right, y: top }
  }

  // ---------- Applying ----------

  function monitorSpec(entry) {
    return {
      output: entry.name,
      mode: entry.width + "x" + entry.height + "@" + entry.rate,
      position: entry.x + "x" + entry.y,
      scale: entry.scale,
      transform: entry.transform,
      disabled: entry.disabled,
      bitdepth: entry.bitdepth,
      cm: entry.cm,
      sdrbrightness: entry.sdrBrightness,
      sdrsaturation: entry.sdrSaturation
    }
  }
  function changedNames() {
    return draft.filter(function(entry) {
      var was = find(original, entry.name)
      return !was || JSON.stringify(monitorSpec(was)) !== JSON.stringify(monitorSpec(entry))
    }).map(function(entry) { return entry.name })
  }
  function specs(list, names) {
    return list.filter(function(e) { return names.indexOf(e.name) !== -1 }).map(monitorSpec)
  }

  // Set while the Keep dialog is up: the monitors as they were, and as
  // applied.
  property var previous: []
  property var applied: []
  readonly property bool confirming: applied.length > 0
  property int secondsLeft: 0

  function apply() {
    var names = changedNames()
    if (!names.length || confirming) return
    previous = specs(original, names)
    applied = specs(draft, names)
    // Night Shift off before HDR comes on, so it never flashes yellow.
    if (applied.some(function(m) { return !m.disabled && /^hdr/.test(m.cm) })) pauseNight()
    // The island leaves Settings to ask, at rest; it comes back to this pane
    // once answered.
    host.view = "rest"
    send(applied)
    secondsLeft = 10
    countdown.restart()
  }
  function keep() {
    if (!confirming) return
    countdown.stop()
    // Also saved for the physical monitor, as the scaling keys do: that copy
    // loads last, and follows the monitor when a dock renames its port.
    saver.command = ["bash", "-c",
      'python3 "$1" save "$2" "$3"\n' +
      'jq -r \'.[] | select(.disabled | not) | [.output, .scale, .mode, .position, .transform // 0] | @tsv\' <<<"$3" |\n' +
      'while IFS=$\'\\t\' read -r output scale mode position transform; do\n' +
      '  eshos-hyprland-monitor-persist "$output" "$scale" "$mode" "$position" "$transform"\n' +
      'done',
      "bash", helper, configPath, JSON.stringify(applied)]
    saver.running = true
    previous = []
    applied = []
    host.openSettings("Displays")
  }
  function revert() {
    if (!confirming) return
    countdown.stop()
    send(previous)
    previous = []
    applied = []
    host.openSettings("Displays")
  }
  Timer {
    id: countdown
    interval: 1000
    repeat: true
    onTriggered: {
      displaysAddon.secondsLeft--
      if (displaysAddon.secondsLeft <= 0) displaysAddon.revert()
    }
  }
  // The hl.monitor calls, each keeping its line's extra fields, run in
  // Hyprland; a reset read follows.
  property var queued: null
  function send(list) {
    if (sender.running) { queued = list; return }
    sender.command = ["bash", "-c", 'lua=$(python3 "$1" lua "$2" "$3") && hyprctl eval "$lua"', "bash",
                      helper, configPath, JSON.stringify(list)]
    sender.running = true
  }
  Process {
    id: sender
    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("displays addon:", text.trim())
    }
    onExited: {
      if (displaysAddon.queued) { var list = displaysAddon.queued; displaysAddon.queued = null; displaysAddon.send(list); return }
      settleRead.restart()
    }
  }
  // A moment for Hyprland to set the new modes before reading them back.
  Timer { id: settleRead; interval: 400; onTriggered: displaysAddon.refresh(true) }
  Process {
    id: saver
    stderr: StdioCollector {
      onStreamFinished: if (text.trim() !== "") console.warn("displays addon:", text.trim())
    }
  }

  // ---------- Night Shift under HDR ----------

  // Night Shift's warm filter turns the screen yellow under HDR, so while
  // any monitor is in HDR hyprsunset is stopped (its socket can't be relied
  // on to set it to neutral), and once none is (on the next read of the
  // monitors) it's started again, if this addon stopped it. A file in the
  // runtime directory remembers that across restarts of the shell, and is
  // gone by the next login.
  readonly property bool anyHdr: original.some(function(e) { return !e.disabled && isHdr(e) })
  onAnyHdrChanged: if (anyHdr) pauseNight()
  readonly property string nightMark: '"${XDG_RUNTIME_DIR:-/tmp}/island-displays-night-paused"'
  function pauseNight() {
    Quickshell.execDetached(["bash", "-c", "pgrep -x hyprsunset >/dev/null || exit 0; pkill -x hyprsunset && touch " + nightMark])
  }
  function resumeNight() {
    Quickshell.execDetached(["bash", "-c", "[ -e " + nightMark + " ] || exit 0; rm -f " + nightMark + "; eshos-restart-hyprsunset"])
  }

  // ---------- Brightness and text size ----------

  property bool ultradim: false
  readonly property int dimMinimum: -50
  property var dimLevels: ({})
  onUltradimChanged: {
    if (!ultradim) dimLevels = ({})
    saveDim()
  }
  onDimLevelsChanged: saveDim()

  // Kept across shell restarts and reboots in the user's state folder.
  readonly property string dimFile: Quickshell.env("HOME") + "/.local/state/eshos/ultradim.json"
  property bool dimRestored: false
  function saveDim() {
    if (!dimRestored) return
    Quickshell.execDetached(["bash", "-c",
      "mkdir -p \"${2%/*}\" && printf '%s' \"$1\" > \"$2.new\" && mv -f \"$2.new\" \"$2\"",
      "_", JSON.stringify({ enabled: ultradim, levels: dimLevels }), dimFile])
  }
  FileView {
    path: displaysAddon.dimFile
    blockLoading: true
    printErrors: false
    onLoaded: {
      try {
        var saved = JSON.parse(String(text() || "{}"))
        if (saved.enabled === true) {
          displaysAddon.ultradim = true
          var levels = {}
          for (var name in (saved.levels || {})) {
            var level = Number(saved.levels[name])
            if (Number.isFinite(level) && level < 0) levels[name] = Math.max(displaysAddon.dimMinimum, Math.round(level))
          }
          displaysAddon.dimLevels = levels
        }
      } catch (e) {}
      displaysAddon.dimRestored = true
    }
    onLoadFailed: displaysAddon.dimRestored = true
  }
  readonly property int displayBrightness: dimLevels[selected] || brightness

  ShellIpc {
    target: "eshos.ultradim"
    function isActive(): string { return displaysAddon.ultradim ? "yes" : "no" }
    function step(monitor: string, hardware: string, delta: string): string {
      return displaysAddon.stepDim(monitor, Number(hardware), Number(delta))
    }
  }

  function stepDim(monitor, hardware, delta) {
    if (!ultradim || !monitor || !Number.isFinite(hardware) || ![1, 5, -1, -5].includes(delta))
      return "fallback"
    var current = dimLevels[monitor] || 0
    if (current === 0 && (hardware > 1 || delta > 0)) return "fallback"
    var next = Math.max(dimMinimum, Math.min(0, current + delta))
    var levels = Object.assign({}, dimLevels)
    if (next < 0) levels[monitor] = next
    else delete levels[monitor]
    dimLevels = levels
    if (monitor === selected) brightness = Math.max(1, hardware)
    host.showOsd(JSON.stringify({
      icon: "brightness", value: String(next - dimMinimum), max: String(100 - dimMinimum),
      progressText: next + "%", duration: "1200"
    }))
    return "handled"
  }

  function setDisplayBrightness(percent) {
    var level = Math.round(percent)
    var dim = ultradim ? Math.min(0, Math.max(dimMinimum, level)) : 0
    if (dim !== (dimLevels[selected] || 0)) {
      var levels = Object.assign({}, dimLevels)
      if (dim < 0) levels[selected] = dim
      else delete levels[selected]
      dimLevels = levels
    }
    var backlight = Math.max(1, Math.min(100, level))
    if (backlight !== brightness) setBrightness(backlight)
  }

  // Keep the backlight at its minimum in the negative range. Cap the
  // overlay below fully black so the slider stays usable at minimum.
  Variants {
    model: displaysAddon.ultradim
      ? Quickshell.screens.filter(screen => displaysAddon.dimLevels[screen.name] < 0)
      : []
    PanelWindow {
      required property var modelData
      screen: modelData
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "eshos-ultradim"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      mask: Region {}
      color: Qt.rgba(0, 0, 0, -0.85 * (displaysAddon.dimLevels[modelData.name] || 0) / 100)
    }
  }

  // Both set at once, as macOS's sliders, not held for Apply. Brightness is
  // the picked monitor's, through eshOS (a backlight, an Apple display,
  // or DDC/CI), or -1 when it has none to set.
  property int brightness: -1
  onSelectedChanged: readBrightness()
  function readBrightness() {
    if (!selected) { brightness = -1; return }
    brightnessRead.command = ["eshos-brightness-display", "--monitor", selected]
    brightnessRead.running = true
  }
  Process {
    id: brightnessRead
    stdout: StdioCollector {
      onStreamFinished: {
        var v = parseInt(String(text).trim(), 10)
        displaysAddon.brightness = isNaN(v) ? -1 : Math.max(1, Math.min(100, v))
      }
    }
    onExited: function(code) { if (code !== 0) displaysAddon.brightness = -1 }
  }
  // Set while dragging: the latest value waits for the one before to land.
  property int brightnessWanted: -1
  function setBrightness(percent) {
    brightness = Math.max(1, Math.min(100, Math.round(percent)))
    brightnessWanted = brightness
    if (!brightnessWrite.running) writeBrightness()
  }
  function writeBrightness() {
    brightnessWrite.command = ["eshos-brightness-display", "--no-osd", "--monitor", selected, brightnessWanted + "%"]
    brightnessWanted = -1
    brightnessWrite.running = true
  }
  Process {
    id: brightnessWrite
    onExited: if (displaysAddon.brightnessWanted >= 0) displaysAddon.writeBrightness()
  }

  // Text size, in px, across the shell, GTK apps, and terminals (eshOS's
  // eshos-display-text-size), snapped to its panel's stops.
  readonly property var textStops: [9, 10, 11, 12, 14, 16, 20]
  property int textSize: 12
  function readTextSize() { textRead.running = true }
  Process {
    id: textRead
    command: ["eshos-display-text-size"]
    stdout: StdioCollector {
      onStreamFinished: {
        var r = /text size:\s*(\d+)/.exec(text)
        if (r) displaysAddon.textSize = Number(r[1])
      }
    }
  }
  property int textWanted: 0
  function setTextSize(px) {
    if (px === textSize && !textWrite.running) return
    textSize = px
    textWanted = px
    if (!textWrite.running) writeTextSize()
  }
  function writeTextSize() {
    textWrite.command = ["eshos-display-text-size", String(textWanted)]
    textWanted = 0
    textWrite.running = true
  }
  Process {
    id: textWrite
    onExited: displaysAddon.textWanted ? displaysAddon.writeTextSize() : displaysAddon.readTextSize()
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/GlanceBar.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/GlanceBar.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Widgets
import "../addons/weather"

// The left and right accessory slots revealed when hovering over the resting island.
// Both sides are modular, customizable from Settings, and interactive:
// - Clicking Media opens the full Player view.
// - Clicking Weather opens the Weather forecast view.
// - Clicking Network opens Wi-Fi settings.
// - Clicking Volume or Battery opens Control Center.
// - Clicking Workspace switches or shows workspace HUD.
//
// Guaranteed clock clearance: Left and right containers are strictly bounded
// against a central exclusion reserve around the clock label, and variable-length
// items (media title, network SSID) dynamically compute their max text width
// to elide cleanly with ellipsis instead of colliding with the clock.
Item {
  id: glanceBar
  required property var host
  property bool shown: false
  property real clockWidth: 70

  opacity: shown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity {
    MotionAnimation { theme: glanceBar.host.theme; pace: glanceBar.shown ? "fade" : "exit"; curve: "fade" }
  }

  readonly property var settings: glanceBar.host.settings
  readonly property string left1Kind: settings.glanceLeft1 || "workspace"
  readonly property string left2Kind: settings.glanceLeft2 || "battery"
  readonly property string right1Kind: settings.glanceRight1 || "weather"
  readonly property string right2Kind: settings.glanceRight2 || "volume"

  readonly property bool hasLeftItems: (left1Kind !== "none" && left1Kind !== "") || (left2Kind !== "none" && left2Kind !== "")
  readonly property bool hasRightItems: (right1Kind !== "none" && right1Kind !== "") || (right2Kind !== "none" && right2Kind !== "")
  readonly property bool hasItems: hasLeftItems || hasRightItems

  function slotNaturalWidth(kind) {
    var scale = (glanceBar.host.settings && glanceBar.host.settings.textScale) ? glanceBar.host.settings.textScale : 1.0
    switch (kind) {
    case "workspace": return Math.round(28 * scale)
    case "battery": return Math.round(64 * scale)
    case "volume": return Math.round(58 * scale)
    case "weather": return Math.round(58 * scale)
    case "network": {
      var net = glanceBar.host.activities.netConnected
      if (net && net.length > 0 && net[0].name) {
        return Math.min(Math.round(95 * scale), Math.max(Math.round(50 * scale), Math.round((net[0].name.length * 7 + 22) * scale)))
      }
      return Math.round(60 * scale)
    }
    case "media": {
      var title = (glanceBar.host.nowPlaying && glanceBar.host.nowPlaying.title) ? glanceBar.host.nowPlaying.title : ""
      if (!title) return Math.round(60 * scale)
      return Math.min(Math.round(140 * scale), Math.max(Math.round(60 * scale), Math.round((title.length * 7 + 26) * scale)))
    }
    default: return 0
    }
  }

  readonly property real leftSideWidth: {
    var w = 0
    var c1 = left1Kind !== "none" && left1Kind !== ""
    var c2 = left2Kind !== "none" && left2Kind !== ""
    if (c1) w += slotNaturalWidth(left1Kind)
    if (c2) w += slotNaturalWidth(left2Kind)
    if (c1 && c2) w += 17
    return w
  }

  readonly property real rightSideWidth: {
    var w = 0
    var c1 = right1Kind !== "none" && right1Kind !== ""
    var c2 = right2Kind !== "none" && right2Kind !== ""
    if (c1) w += slotNaturalWidth(right1Kind)
    if (c2) w += slotNaturalWidth(right2Kind)
    if (c1 && c2) w += 17
    return w
  }

  readonly property real maxSideWidth: Math.max(leftSideWidth, rightSideWidth)
  readonly property real neededWidth: hasItems
    ? (sideMargin * 2 + Math.max(30, maxSideWidth) * 2 + Math.max(clockWidth, 60) + 48)
    : 0

  readonly property real sideMargin: glanceBar.host.settings.notch ? 18 : 16

  function componentFor(kind) {
    switch (kind) {
    case "workspace": return compWorkspace
    case "battery": return compBattery
    case "network": return compNetwork
    case "weather": return compWeather
    case "media": return compMedia
    case "volume": return compVolume
    default: return null
    }
  }

  // --- Center Clock Exclusion Zone ---
  Item {
    id: centerReserve
    anchors.centerIn: parent
    width: Math.max(glanceBar.clockWidth, 60) + 24
    height: parent.height
  }

  // --- Module Component Definitions ---

  Component {
    id: compWorkspace
    Item {
      id: wsItem
      anchors.verticalCenter: parent.verticalCenter
      implicitWidth: wsRow.implicitWidth
      implicitHeight: wsRow.implicitHeight
      width: implicitWidth
      height: implicitHeight

      Row {
        id: wsRow
        spacing: 4
        anchors.verticalCenter: parent.verticalCenter
        Text {
          text: "󱂬"
          color: glanceBar.host.theme.accent
          font.family: glanceBar.host.theme.fontFamily
          font.pixelSize: glanceBar.host.theme.px(13)
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          text: String(glanceBar.host.shownWorkspaceId > 0 ? glanceBar.host.workspaceSlot(glanceBar.host.shownWorkspaceId) : 1)
          color: glanceBar.host.theme.text
          font.family: glanceBar.host.theme.textFontFamily
          font.pixelSize: glanceBar.host.theme.size.callout
          font.weight: Font.DemiBold
          anchors.verticalCenter: parent.verticalCenter
        }
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          mouse.accepted = true
          glanceBar.host.showFeedback("", 1200, "workspaces")
        }
      }
    }
  }

  Component {
    id: compBattery
    Item {
      id: battItem
      anchors.verticalCenter: parent.verticalCenter
      implicitWidth: battRow.implicitWidth
      implicitHeight: battRow.implicitHeight
      width: implicitWidth
      height: implicitHeight
      readonly property bool hasBattery: glanceBar.host.activities.hasBattery
      readonly property int level: glanceBar.host.activities.batteryLevel
      readonly property bool onPower: glanceBar.host.activities.onPower

      Row {
        id: battRow
        spacing: 4
        anchors.verticalCenter: parent.verticalCenter
        BatteryIcon {
          visible: battItem.hasBattery
          level: battItem.level
          charging: battItem.onPower
          color: glanceBar.host.theme.text
          implicitWidth: 20
          implicitHeight: 11
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          text: battItem.hasBattery ? battItem.level + "%" : "AC"
          color: glanceBar.host.theme.withAlpha(glanceBar.host.theme.text, 0.8)
          font.family: glanceBar.host.theme.textFontFamily
          font.pixelSize: glanceBar.host.theme.size.subheadline
          font.weight: Font.Medium
          anchors.verticalCenter: parent.verticalCenter
        }
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          mouse.accepted = true
          glanceBar.host.view = "controls"
        }
      }
    }
  }

  Component {
    id: compNetwork
    Item {
      id: netItem
      anchors.verticalCenter: parent.verticalCenter
      implicitWidth: netRow.implicitWidth
      implicitHeight: netRow.implicitHeight
      width: implicitWidth
      height: implicitHeight
      readonly property var net: glanceBar.host.activities.netConnected
      readonly property bool online: net && net.length > 0
      readonly property bool wired: online && net[0].wired

      readonly property real containerWidth: netItem.parent && (netItem.parent === leftL1 || netItem.parent === leftL2)
        ? leftContainer.width : rightContainer.width
      readonly property real otherWidth: {
        if (netItem.parent === rightL1) return rightL2.item ? (rightL2.item.implicitWidth + 17) : 0
        if (netItem.parent === rightL2) return rightL1.item ? (rightL1.item.implicitWidth + 17) : 0
        if (netItem.parent === leftL1) return leftL2.item ? (leftL2.item.implicitWidth + 17) : 0
        if (netItem.parent === leftL2) return leftL1.item ? (leftL1.item.implicitWidth + 17) : 0
        return 45
      }
      readonly property real maxNetTextWidth: Math.max(30, Math.min(80, containerWidth - otherWidth - 20))

      Row {
        id: netRow
        spacing: 4
        anchors.verticalCenter: parent.verticalCenter
        Text {
          text: !netItem.online ? "󰖪" : netItem.wired ? "󰈀" : "󰤨"
          color: !netItem.online ? glanceBar.host.theme.system.orange : glanceBar.host.theme.system.blue
          font.family: glanceBar.host.theme.fontFamily
          font.pixelSize: glanceBar.host.theme.px(13)
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          text: !netItem.online ? "Offline" : netItem.net[0].name || (netItem.wired ? "Ethernet" : "Wi-Fi")
          color: glanceBar.host.theme.withAlpha(glanceBar.host.theme.text, 0.8)
          font.family: glanceBar.host.theme.textFontFamily
          font.pixelSize: glanceBar.host.theme.size.subheadline
          font.weight: Font.Medium
          elide: Text.ElideRight
          width: Math.min(implicitWidth, netItem.maxNetTextWidth)
          anchors.verticalCenter: parent.verticalCenter
        }
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          mouse.accepted = true
          glanceBar.host.view = "wifi"
        }
      }
    }
  }

  Component {
    id: compWeather
    Item {
      id: weatherItem
      anchors.verticalCenter: parent.verticalCenter
      implicitWidth: weatherRow.implicitWidth
      implicitHeight: weatherRow.implicitHeight
      width: implicitWidth
      height: implicitHeight
      readonly property var weatherAddon: glanceBar.host.addons.root("weather")
      readonly property bool ready: !!(weatherAddon && weatherAddon.status === "ready" && weatherAddon.current)

      Row {
        id: weatherRow
        spacing: 5
        anchors.verticalCenter: parent.verticalCenter
        WeatherIcon {
          visible: weatherItem.ready
          code: weatherItem.ready ? weatherItem.weatherAddon.current.code : 0
          day: weatherItem.ready ? weatherItem.weatherAddon.current.day : true
          fontFamily: glanceBar.host.theme.fontFamily
          size: 16
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          text: weatherItem.ready ? Math.round(weatherItem.weatherAddon.current.temperature) + "°" : "󰖐 --°"
          color: glanceBar.host.theme.text
          font.family: glanceBar.host.theme.textFontFamily
          font.pixelSize: glanceBar.host.theme.size.callout
          font.weight: Font.DemiBold
          anchors.verticalCenter: parent.verticalCenter
        }
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          mouse.accepted = true
          if (weatherItem.ready) glanceBar.host.view = "weather"
          else glanceBar.host.view = "controls"
        }
      }
    }
  }

  Component {
    id: compMedia
    Item {
      id: mediaItem
      anchors.verticalCenter: parent.verticalCenter
      implicitWidth: mediaRow.implicitWidth
      implicitHeight: mediaRow.implicitHeight
      width: implicitWidth
      height: implicitHeight

      readonly property var nowPlaying: glanceBar.host.nowPlaying
      readonly property var player: nowPlaying ? nowPlaying.player : null
      readonly property bool playing: !!(nowPlaying && nowPlaying.playing)
      readonly property string track: nowPlaying && nowPlaying.title ? nowPlaying.title : ""
      readonly property string artist: nowPlaying && nowPlaying.artist ? nowPlaying.artist : (player && player.trackArtist ? String(player.trackArtist) : "")
      readonly property string artUrl: nowPlaying && nowPlaying.art ? nowPlaying.art : ""

      readonly property real containerWidth: mediaItem.parent && (mediaItem.parent === leftL1 || mediaItem.parent === leftL2)
        ? leftContainer.width : rightContainer.width
      readonly property real otherWidth: {
        if (mediaItem.parent === rightL1) return rightL2.item ? (rightL2.item.implicitWidth + 17) : 0
        if (mediaItem.parent === rightL2) return rightL1.item ? (rightL1.item.implicitWidth + 17) : 0
        if (mediaItem.parent === leftL1) return leftL2.item ? (leftL2.item.implicitWidth + 17) : 0
        if (mediaItem.parent === leftL2) return leftL1.item ? (leftL1.item.implicitWidth + 17) : 0
        return 45
      }
      readonly property real maxTextWidth: Math.max(30, containerWidth - otherWidth - 21)

      Row {
        id: mediaRow
        spacing: 5
        anchors.verticalCenter: parent.verticalCenter

        ClippingRectangle {
          id: miniCoverClip
          width: 16
          height: 16
          radius: glanceBar.host.settings.notch ? 4 : width / 2  // caelestia: round in pill style
          color: "transparent"
          anchors.verticalCenter: parent.verticalCenter
          visible: miniCover.status === Image.Ready

          Image {
            id: miniCover
            anchors.fill: parent
            source: mediaItem.artUrl
            sourceSize.width: 32
            sourceSize.height: 32
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
          }
        }

        Text {
          visible: !miniCoverClip.visible
          text: mediaItem.playing ? "󰝚" : (mediaItem.track !== "" ? "󰐊" : "󰝚")
          color: mediaItem.playing && mediaItem.nowPlaying && mediaItem.nowPlaying.tint ? mediaItem.nowPlaying.tint : glanceBar.host.theme.accent
          font.family: glanceBar.host.theme.fontFamily
          font.pixelSize: glanceBar.host.theme.px(13)
          anchors.verticalCenter: parent.verticalCenter
        }

        Text {
          text: mediaItem.track !== "" ? (mediaItem.artist ? mediaItem.track + " · " + mediaItem.artist : mediaItem.track) : "Player"
          color: mediaItem.track !== "" ? glanceBar.host.theme.withAlpha(glanceBar.host.theme.text, 0.9) : glanceBar.host.theme.withAlpha(glanceBar.host.theme.text, 0.45)
          font.family: glanceBar.host.theme.textFontFamily
          font.pixelSize: glanceBar.host.theme.size.subheadline
          font.weight: Font.Medium
          elide: Text.ElideRight
          width: Math.min(implicitWidth, mediaItem.maxTextWidth)
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          mouse.accepted = true
          glanceBar.host.view = "player"
        }
      }
    }
  }

  Component {
    id: compVolume
    Item {
      id: volumeItem
      anchors.verticalCenter: parent.verticalCenter
      implicitWidth: volumeRow.implicitWidth
      implicitHeight: volumeRow.implicitHeight
      width: implicitWidth
      height: implicitHeight

      Row {
        id: volumeRow
        spacing: 4
        anchors.verticalCenter: parent.verticalCenter
        Text {
          text: glanceBar.host.muted || glanceBar.host.volume <= 0 ? "󰖁" : glanceBar.host.volume < 0.5 ? "󰖀" : "󰕾"
          color: glanceBar.host.muted ? glanceBar.host.theme.system.orange : glanceBar.host.theme.text
          font.family: glanceBar.host.theme.fontFamily
          font.pixelSize: glanceBar.host.theme.px(13)
          anchors.verticalCenter: parent.verticalCenter
        }
        Text {
          text: glanceBar.host.muted ? "Muted" : Math.round(glanceBar.host.volume * 100) + "%"
          color: glanceBar.host.theme.withAlpha(glanceBar.host.theme.text, 0.8)
          font.family: glanceBar.host.theme.textFontFamily
          font.pixelSize: glanceBar.host.theme.size.subheadline
          font.weight: Font.Medium
          anchors.verticalCenter: parent.verticalCenter
        }
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: function(mouse) {
          mouse.accepted = true
          glanceBar.host.view = "controls"
        }
      }
    }
  }

  // --- Left Container: Strictly bounded between parent.left and centerReserve.left ---
  Item {
    id: leftContainer
    visible: glanceBar.hasLeftItems
    anchors.left: parent.left
    anchors.leftMargin: glanceBar.sideMargin
    anchors.right: centerReserve.left
    anchors.rightMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    height: parent.height
    clip: true

    Row {
      id: leftSlot
      anchors.centerIn: parent
      spacing: 7

      Loader {
        id: leftL1
        visible: !!item
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: glanceBar.componentFor(glanceBar.left1Kind)
      }

      Rectangle {
        width: 3
        height: 3
        radius: 1.5
        color: Qt.rgba(1, 1, 1, 0.25)
        anchors.verticalCenter: parent.verticalCenter
        visible: !!leftL1.item && !!leftL2.item
      }

      Loader {
        id: leftL2
        visible: !!item
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: glanceBar.componentFor(glanceBar.left2Kind)
      }
    }
  }

  // --- Right Container: Strictly bounded between centerReserve.right and parent.right ---
  Item {
    id: rightContainer
    visible: glanceBar.hasRightItems
    anchors.right: parent.right
    anchors.rightMargin: glanceBar.sideMargin
    anchors.left: centerReserve.right
    anchors.leftMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    height: parent.height
    clip: true

    Row {
      id: rightSlot
      anchors.centerIn: parent
      spacing: 7

      Loader {
        id: rightL1
        visible: !!item
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: glanceBar.componentFor(glanceBar.right1Kind)
      }

      Rectangle {
        width: 3
        height: 3
        radius: 1.5
        color: Qt.rgba(1, 1, 1, 0.25)
        anchors.verticalCenter: parent.verticalCenter
        visible: !!rightL1.item && !!rightL2.item
      }

      Loader {
        id: rightL2
        visible: !!item
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: glanceBar.componentFor(glanceBar.right2Kind)
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/HoverCapsules.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/HoverCapsules.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import "../views/control-center"
import "../addons/weather"

// Hovering the resting island splits what a bar shows into black capsules
// beside it. Out from the island, the next event, tray apps with pending
// eshOS updates, workspaces and what's playing on the left; the
// weather, notifications, and Bluetooth, network, sound and battery on the
// right. Each can be turned
// off in Settings, and one with nothing to show stays away. The connections,
// sound and battery come from the control center's Controls, so both agree.
Item {
  id: capsules
  required property var host
  // The island the capsules flank and follow.
  required property Item island
  property bool shown: false
  readonly property bool hovered: leftHover.hovered || rightHover.hovered
  // For the window's input mask.
  readonly property Item leftGroup: leftRow
  readonly property Item rightGroup: rightRow

  readonly property var theme: host.theme
  readonly property var settings: host.settings
  readonly property real gap: 6
  // The island's height, up to a live activity's, so they match the clock
  // and those pills and stay capsules beside the taller ones.
  readonly property real capsuleHeight: Math.min(island.height, host.pillHeight)
  readonly property bool notch: settings.notch
  // Centred on the island, or hanging from the top edge with the notch.
  readonly property real capsuleY: notch ? island.y : island.y + (island.height - capsuleHeight) / 2
  // One size for every icon and one for every label, across all capsules.
  readonly property int glyphSize: theme.px(18)
  readonly property int traySize: 16
  readonly property int textSize: theme.px(13)
  readonly property color ink: capsules.host.theme.text
  readonly property color faint: Qt.rgba(0.89, 0.90, 0.87, 0.4)

  Controls { id: controls; host: capsules.host }
  // The history is only read while it's on screen; the count needs it fresh.
  onShownChanged: if (shown) host.notifications.refreshHistory()

  // --- Now playing: while a player has a track, playing or paused ---
  readonly property var media: host.nowPlaying
  readonly property bool showMedia: settings.capsuleMedia && !!media.player && media.title !== ""

  // --- Next event: today's, from an hour before it starts until it ends ---
  readonly property var calendar: host.addons.isEnabled("calendar") ? host.addons.root("calendar") : null
  readonly property var nextEvent: calendar ? calendar.nextToday : null
  readonly property real eventIn: nextEvent ? nextEvent.start - host.clockDate.getTime() : 0
  readonly property string eventWhen: eventIn <= 0 ? "now"
    : "in " + Math.max(1, Math.round(eventIn / 60000)) + " min"
  readonly property bool showEvent: settings.capsuleEvent && !!nextEvent && eventIn <= 60 * 60000

  // --- Tray apps, straight from the system tray, and pending updates ---
  readonly property var trayItems: settings.capsuleTray
    ? SystemTray.items.values.filter(function(item) { return item.status !== Status.Passive })
    : []
  property bool updateAvailable: false
  readonly property bool showUpdate: settings.capsuleTray && updateAvailable
  readonly property bool showTray: trayItems.length > 0 || showUpdate
  // Checked like eshOS's bar does: on start and every six hours.
  Process {
    id: updateCheck
    command: ["eshos-update-available"]
    onExited: function(code) { capsules.updateAvailable = code === 0 }
  }
  Timer {
    interval: 6 * 3600 * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!updateCheck.running) updateCheck.running = true
  }
  // A tray app's own menu in the tray view; an app without one opens nothing.
  function openTrayMenu(item) {
    if (!item.hasMenu || !item.menu) return
    host.trayMenuFor = item
    host.view = "trayMenu"
  }

  // --- Workspaces ---
  readonly property bool showWorkspaces: settings.capsuleWorkspaces
  function workspaceById(id) {
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) if (values[i].id === id) return values[i]
    return null
  }

  // --- Weather: the weather addon's current conditions ---
  readonly property var weather: host.addons.isEnabled("weather") ? host.addons.root("weather") : null
  readonly property bool weatherReady: !!(weather && weather.status === "ready" && weather.current)
  readonly property bool showWeather: settings.capsuleWeather && weatherReady

  // --- Notifications: how many the history holds (Clear All empties it) ---
  readonly property int notificationCount: host.notifications.history.length
  readonly property bool showNotifications: settings.capsuleNotifications && notificationCount > 0

  // --- System: Bluetooth and battery only where there are any ---
  readonly property bool showSystem: settings.capsuleSystem
  readonly property bool bluetoothOn: !!(controls.btAdapter && controls.btAdapter.enabled)
  readonly property bool wired: !!(controls.wiredDevice && controls.wiredDevice.connected)

  // A black capsule that splits off the island like the iPhone's: it starts
  // tucked under the island's side, squashed, and springs out to its place
  // with a little overshoot, its content fading in once there's room. Each
  // one further out leaves a beat later, from under the ones before it.
  // Hiding springs them all back under the island without the bounce.
  component Capsule: Rectangle {
    id: capsule
    property bool present: true
    property real side: -1
    // The capsules between it and the island; it starts under them, and
    // leaves after them.
    property var before: []
    readonly property var ahead: before.filter(function(c) { return c.present })
    readonly property real lead: ahead.reduce(function(sum, c) { return sum + c.width + capsules.gap }, 0)
    default property alias content: row.data
    // Space either side of the content, and between its items.
    property real padding: 12
    property real spacing: 11
    property bool open: false
    readonly property real travel: capsules.gap + width / 2 + lead
    readonly property real progress: spring.value / 100
    readonly property real settled: Math.max(0, Math.min(1, progress))

    Timer {
      id: stagger
      interval: capsules.theme.scaled(40) * capsule.ahead.length
      onTriggered: capsule.open = capsules.shown
    }
    Component.onCompleted: open = capsules.shown
    Connections {
      target: capsules
      function onShownChanged() {
        if (!capsules.shown) { stagger.stop(); capsule.open = false }
        else if (capsule.ahead.length > 0) stagger.restart()
        else capsule.open = true
      }
    }
    MotionSpring {
      id: spring
      theme: capsules.theme
      pace: capsule.open ? "morph" : "standard"
      bounce: capsule.open ? 0.3 : 0
      target: capsule.open ? 100 : 0
    }

    visible: present
    width: row.implicitWidth + padding * 2
    height: capsules.capsuleHeight
    radius: height / 2
    topLeftRadius: capsules.notch ? 0 : radius
    topRightRadius: capsules.notch ? 0 : radius
    color: capsules.theme.background
    opacity: Math.min(1, settled * 3)
    transform: [
      Scale {
        origin.x: capsule.side < 0 ? capsule.width : 0
        origin.y: capsules.notch ? 0 : capsule.height / 2
        xScale: 0.3 + 0.7 * capsule.progress
        yScale: Math.min(1.03, 0.62 + 0.38 * capsule.progress)
      },
      Translate { x: -capsule.side * (1 - capsule.progress) * capsule.travel }
    ]
    Row {
      id: row
      anchors.centerIn: parent
      spacing: capsule.spacing
      opacity: Math.max(0, Math.min(1, (capsule.progress - 0.45) / 0.4))
      scale: 0.82 + 0.18 * capsule.settled
    }
  }

  // A bar glyph: one size for all, dimmed while its thing is off.
  component Glyph: Text {
    id: glyph
    property bool on: true
    property color tint: capsules.ink
    signal clicked()
    signal rightClicked()
    signal scrolled(int delta)
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    color: on ? tint : capsules.faint
    font.family: capsules.theme.fontFamily
    font.pixelSize: capsules.glyphSize
    MouseArea {
      anchors.fill: parent
      anchors.margins: -5
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: function(mouse) {
        if (mouse.button === Qt.RightButton) glyph.rightClicked()
        else glyph.clicked()
      }
      onWheel: function(wheel) { glyph.scrolled(wheel.angleDelta.y) }
    }
  }

  // A capsule's text: one size and weight for all, with steady digits.
  component Label: Text {
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    color: capsules.ink
    font.family: capsules.theme.textFontFamily
    font.pixelSize: capsules.textSize
    font.weight: Font.DemiBold
    font.features: { "tnum": 1 }
  }

  // ---------- Left: next event, tray apps and updates, workspaces, now playing ----------

  Row {
    id: leftRow
    layoutDirection: Qt.RightToLeft
    spacing: capsules.gap
    x: capsules.island.x - capsules.gap - width
    y: capsules.capsuleY
    HoverHandler { id: leftHover }

    // Laid right to left: the one by the island first.
    Capsule {
      id: eventCapsule
      present: capsules.showEvent
      side: -1
      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 3
        height: 16
        radius: 1.5
        color: capsules.nextEvent ? capsules.nextEvent.color || capsules.theme.accent : "transparent"
      }
      Label {
        width: Math.min(implicitWidth, 160)
        elide: Text.ElideRight
        text: capsules.nextEvent ? capsules.nextEvent.title : ""
      }
      Label {
        text: capsules.eventWhen
        color: capsules.faint
      }
      TapHandler {
        onTapped: {
          capsules.calendar.selectToday()
          capsules.host.view = "calendar"
        }
      }
    }

    Capsule {
      id: trayCapsule
      present: capsules.showTray
      side: -1
      before: [eventCapsule]
      Repeater {
        model: capsules.trayItems
        delegate: IconImage {
          id: trayIcon
          required property var modelData
          anchors.verticalCenter: parent.verticalCenter
          implicitSize: capsules.traySize
          source: String(modelData.icon || "")
          // Left opens the app (or its menu, for menu-only apps), right its
          // menu in the tray view, middle its secondary action; scrolling
          // goes to the app.
          MouseArea {
            anchors.fill: parent
            anchors.margins: -5
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onClicked: function(mouse) {
              var item = trayIcon.modelData
              if (mouse.button === Qt.MiddleButton) item.secondaryActivate()
              else if (mouse.button === Qt.RightButton || (item.onlyMenu && item.hasMenu)) capsules.openTrayMenu(item)
              else item.activate()
            }
            onWheel: function(wheel) {
              var horizontal = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y)
              trayIcon.modelData.scroll(horizontal ? wheel.angleDelta.x : wheel.angleDelta.y, horizontal)
            }
          }
        }
      }
      Glyph {
        visible: capsules.showUpdate
        text: "\uf021"
        onClicked: Quickshell.execDetached(["eshos-launch-floating-terminal-with-presentation", "eshos-update"])
      }
    }

    Capsule {
      id: workspaceCapsule
      present: capsules.showWorkspaces
      side: -1
      before: [eventCapsule, trayCapsule]
      padding: 14
      // A number per workspace on a grey tile for the current one, faint
      // when empty.
      Row {
        spacing: 6
        anchors.verticalCenter: parent.verticalCenter
        Repeater {
          model: capsules.host.workspaceIds
          delegate: Rectangle {
            id: tile
            required property int modelData
            readonly property bool current: modelData === capsules.host.shownWorkspaceId
            readonly property var workspace: capsules.workspaceById(modelData)
            readonly property bool occupied: !!workspace && workspace.toplevels.values.length > 0
            width: capsules.capsuleHeight - 16
            height: width
            radius: 8
            color: current ? "#5c5c5e" : "transparent"
            Behavior on color { MotionColorAnimation { theme: capsules.theme } }
            Label {
              anchors.horizontalCenter: parent.horizontalCenter
              text: capsules.host.workspaceSlot(tile.modelData)
              color: tile.current || tile.occupied ? "#ffffff" : capsules.faint
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: capsules.host.focusWorkspace(tile.modelData)
            }
          }
        }
      }
    }

    Capsule {
      id: mediaCapsule
      present: capsules.showMedia
      side: -1
      before: [eventCapsule, trayCapsule, workspaceCapsule]
      padding: 8
      spacing: 8
      // Like macOS's Now Playing: the cover, the title over the artist, and
      // play or pause.
      ClippingRectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: capsules.capsuleHeight - 18
        height: width
        radius: capsules.host.settings.notch ? 5 : width / 2  // caelestia: round in pill style
        color: "#2a2a2c"
        Glyph {
          anchors.horizontalCenter: parent.horizontalCenter
          visible: cover.status !== Image.Ready
          text: "󰝚"
          font.pixelSize: capsules.textSize
        }
        Image {
          id: cover
          anchors.fill: parent
          source: capsules.media.art
          sourceSize.width: 64
          sourceSize.height: 64
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
        }
      }
      Column {
        anchors.verticalCenter: parent.verticalCenter
        spacing: -1
        Label {
          anchors.verticalCenter: undefined
          width: Math.min(implicitWidth, 140)
          elide: Text.ElideRight
          text: capsules.media.title
          font.pixelSize: capsules.theme.px(12)
        }
        Label {
          anchors.verticalCenter: undefined
          visible: capsules.media.artist !== ""
          width: Math.min(implicitWidth, 140)
          elide: Text.ElideRight
          text: capsules.media.artist
          color: capsules.faint
          font.pixelSize: capsules.theme.px(11)
          font.weight: Font.Medium
        }
      }
      // Play or pause, set off from the text and in from the edge.
      Item {
        anchors.verticalCenter: parent.verticalCenter
        width: playPause.implicitWidth + 10
        height: playPause.implicitHeight
        Glyph {
          id: playPause
          anchors.centerIn: parent
          anchors.verticalCenter: undefined
          text: capsules.media.playing ? "󰏤" : "󰐊"
          onClicked: capsules.media.player.togglePlaying()
        }
      }
      TapHandler { onTapped: capsules.host.view = "player" }
    }

  }

  // ---------- Right: weather, notifications, connections and power ----------

  Row {
    id: rightRow
    spacing: capsules.gap
    x: capsules.island.x + capsules.island.width + capsules.gap
    y: capsules.capsuleY
    HoverHandler { id: rightHover }

    Capsule {
      id: weatherCapsule
      present: capsules.showWeather
      side: 1
      spacing: 6
      WeatherIcon {
        anchors.verticalCenter: parent.verticalCenter
        size: 22
        fontFamily: capsules.theme.fontFamily
        code: capsules.weatherReady ? capsules.weather.current.code : 0
        day: capsules.weatherReady ? capsules.weather.current.day : true
      }
      Label { text: (capsules.weatherReady ? Math.round(capsules.weather.current.temperature) : "--") + "°" }
      TapHandler { onTapped: capsules.host.view = "weather" }
    }

    Capsule {
      id: notificationCapsule
      present: capsules.showNotifications
      side: 1
      before: [weatherCapsule]
      spacing: 6
      // A Glyph's own click area takes the press, so the capsule's TapHandler
      // never saw a click on the bell: it opens the view itself.
      Glyph { text: "󰂚"; onClicked: capsules.host.view = "notifications" }
      // Anything over nine reads 9+.
      Label { text: capsules.notificationCount >= 10 ? "9+" : capsules.notificationCount }
      TapHandler { onTapped: capsules.host.view = "notifications" }
    }

    Capsule {
      present: capsules.showSystem
      side: 1
      before: [weatherCapsule, notificationCapsule]
      Glyph {
        visible: !!controls.btAdapter
        text: capsules.bluetoothOn ? "󰂯" : "󰂲"
        on: capsules.bluetoothOn
        onClicked: capsules.host.view = "bluetooth"
        onRightClicked: controls.toggleControl("bluetooth")
      }
      Glyph {
        text: controls.wifiNetwork ? "󰤨" : capsules.wired ? "󰈀" : "󰤮"
        on: !!controls.wifiNetwork || capsules.wired
        onClicked: capsules.host.view = "wifi"
      }
      Glyph {
        text: controls.muted || controls.volume <= 0 ? "󰖁" : controls.volume < 0.34 ? "󰕿" : controls.volume < 0.67 ? "󰖀" : "󰕾"
        tint: controls.muted ? capsules.theme.system.orange : capsules.ink
        onClicked: capsules.host.view = "controls"
        onRightClicked: if (controls.sink && controls.sink.audio) controls.sink.audio.muted = !controls.muted
        onScrolled: function(delta) {
          if (!controls.sink || !controls.sink.audio) return
          controls.sink.audio.volume = Math.max(0, Math.min(1, controls.volume + (delta > 0 ? 0.05 : -0.05)))
        }
      }
      Row {
        visible: controls.hasBattery
        spacing: 5
        anchors.verticalCenter: parent.verticalCenter
        Label { text: controls.batteryPercent + "%" }
        BatteryIcon {
          anchors.verticalCenter: parent.verticalCenter
          level: controls.batteryPercent
          charging: controls.charging
          low: controls.batteryPercent <= 20
          color: capsules.ink
          implicitWidth: 25
          implicitHeight: 12
        }
        TapHandler { onTapped: capsules.host.view = "controls" }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/WorkspacePill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/WorkspacePill.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Hyprland

// Shown for a moment when the workspace changes: a dot for each workspace
// (solid with windows, faint when empty), and a white capsule with the current
// workspace's number that slides from the one you left. Its neutral accent
// follows the appearance preference. The workspaces are
// eshOS's bar's, for this monitor (see Island.workspaceIds).
IslandPill {
  id: pill
  readonly property int slot: 18
  readonly property int gap: 6
  readonly property int focusedIndex: host.workspaceIds.indexOf(host.shownWorkspaceId)
  shown: host.workspacesPill
  // caelestia: as a pill, the dots get the same snug margin as the clock.
  pillWidth: Math.max(host.workspaceIds.length * (slot + gap) + (host.settings.notch ? 42 : 30), host.restingWidth)
  pillHeight: host.clockHeight
  caelestiaNoInset: true

  function workspaceById(id) {
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) if (values[i].id === id) return values[i]
    return null
  }

  Item {
    anchors.centerIn: parent
    width: pill.host.workspaceIds.length * (pill.slot + pill.gap) - pill.gap
    height: pill.slot

    Row {
      spacing: pill.gap
      Repeater {
        model: pill.host.workspaceIds
        delegate: Item {
          id: workspaceSlot
          required property int modelData
          readonly property var workspace: pill.workspaceById(modelData)
          readonly property bool occupied: !!workspace && workspace.toplevels.values.length > 0
          width: pill.slot
          height: pill.slot
          Rectangle {
            anchors.centerIn: parent
            width: 7
            height: 7
            radius: 3.5
            color: Qt.rgba(1, 1, 1, workspaceSlot.occupied ? 0.7 : 0.22)
          }
        }
      }
    }

    // The capsule over the current workspace; it keeps its place while
    // hidden, so the next switch slides it from the last one.
    Rectangle {
      visible: pill.focusedIndex >= 0
      x: Math.max(0, pill.focusedIndex) * (pill.slot + pill.gap) - 5
      anchors.verticalCenter: parent.verticalCenter
      width: pill.slot + 10
      height: pill.slot
      radius: height / 2
      color: pill.host.settings.colorfulLiveActivities ? "#ffffff" : pill.host.theme.accent
      Behavior on x { MotionAnimation { theme: pill.host.theme; pace: "expressive" } }
      Text {
        anchors.centerIn: parent
        text: pill.host.workspaceSlot(pill.host.shownWorkspaceId)
        color: pill.host.settings.colorfulLiveActivities ? "#000000" : pill.host.theme.accentText
        font.family: pill.host.theme.textFontFamily
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.callout)
        font.pixelSize: pill.host.theme.size.callout
        font.weight: Font.Bold
        font.features: { "tnum": 1 }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/skel/.config/hypr/monitors.lua
put 644 /etc/skel/.config/hypr/monitors.lua <<'ESHOS_FILE'
-- Your monitors. Settings > Displays in the island writes here, and you can too.
-- With no line of its own a monitor runs at its preferred mode, next to the
-- others. Run `hyprctl monitors` for the names. For example:
--
-- hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = 1.6 })
-- hl.monitor({ output = "HDMI-A-1", mode = "preferred", position = "auto-right", scale = 1 })
ESHOS_FILE

# hyprmoncfg, as the package its author publishes (scripts run as root, where
# the AUR cannot be built). Later versions arrive from the AUR with every update.
if [[ ! -e /usr/bin/hyprmoncfg ]]; then
  pkg=hyprmoncfg-1.31.1-1-x86_64.pkg.tar.zst
  curl --disable -fsSL --retry 3 --max-time 120 -o "$pkg" \
    "https://github.com/crmne/hyprmoncfg/releases/download/v1.31.1/$pkg"
  echo "a5b41f7b3bc1560385286ec3a344084e9791db21599be58cae0661ae0b00c41e  $pkg" | sha256sum --check --quiet
  pacman -Syu --needed --noconfirm xdg-terminal-exec
  pacman -U --needed --noconfirm "$PWD/$pkg"
fi

# Accounts started with two screens placed on the same spot. The owner allowed
# moving the laptop's screen beside the other, only where the file is still
# eshOS's untouched one. The old file is kept beside it.
while IFS=: read -r user _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home ]] || continue
  runuser -u "$user" -- env HOME="$home" bash -euo pipefail -s <<'AS_USER' ||
conf=$HOME/.config/hypr/monitors.lua
[[ -f $conf && ! -L $conf ]] || exit 0
[[ $(sha256sum <"$conf" | cut -d' ' -f1) == ca0990d7b68299c0dacc5a1bebd4ab27888001a5e98aa5eede987d32645f7d02 ]] || exit 0
cp -n "$conf" "$conf.bak-overlap"
sed -i '/output = "eDP-1"/s/position = "0x0"/position = "auto-right"/' "$conf"
AS_USER
    echo "Could not move $user's screens apart; Settings, Displays can."
done < <(getent passwd)
