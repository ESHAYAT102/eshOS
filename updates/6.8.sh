#!/usr/bin/bash
# eshOS 6.8
# - Fixes GPT-6.1 Terra reporting that desktop actions are unavailable. Run eshos-pilot timings to see where time goes.
# - Speak or type to steer Pilot while it works. Say stop to halt the action and keep listening. VoxType previews words as you speak. Temporary passwordless sudo now has the required cleanup files.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() {
  case "$2" in
    /etc/tmpfiles.d/eshos-nopasswd-sudo.conf|/usr/share/libalpm/hooks/05-eshos-passwordless-revoke.hook)
      if [[ -e $2 || -L $2 ]]; then
        cmp -s /dev/stdin "$2" || echo "Keeping existing $2; temporary sudo requires the standard cleanup files." >&2
        return 0
      fi ;;
  esac
  install -Dm"$1" /dev/stdin "$2"
}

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
  function pilotKeyboardWindow() {
    var island = caelestiaIslands[outputName]
    return island ? island.Window.window : null
  }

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

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."

// Pilot, eshOS's computer use, on the island. The daemon (eshos-pilot) decides
// everything; this draws the state it sends over its socket and sends back
// what was typed, clicked and pressed (see pilot/DESIGN.md). The view is the
// field, a confirmation, a shortcut being recorded or a long answer (PilotView);
// closed, its work and result are a pill (PilotPill); and the element being
// worked on is outlined on the screen (PilotTarget).
Addon {
  id: pilotAddon
  views: [{ name: "pilot", component: pilotView }]
  pill: Component { PilotPill { pilot: pilotAddon } }

  Component {
    id: pilotView
    PilotView { host: pilotAddon.host; pilot: pilotAddon; active: pilotAddon.host.view === "pilot" }
  }

  readonly property var theme: host.theme
  readonly property bool open: host.view === "pilot"

  // ---------- What the daemon says ----------

  property string phase: "idle"
  property bool continuous: false
  property bool compact: false
  property bool stopping: false
  onContinuousChanged: if (!continuous) stopping = false
  property string by: ""
  property string voiceState: "off"
  property string transcript: ""
  property string step: ""
  property string request: ""
  property string answer: ""
  property string error: ""
  property var confirm: null
  property var target: null
  property real level: 0

  readonly property bool working: phase === "thinking" || phase === "acting"
  readonly property bool finished: phase === "done" || phase === "error"

  // ---------- The field ----------

  // What has been typed or pasted. The words heard are shown in its place
  // while it is empty.
  property string draft: ""
  // The person took over from their voice: what was heard is not wanted.
  property bool dropped: false
  // A key was pressed and the daemon has not answered yet.
  property bool opening: false
  // The long answer was asked for from the pill.
  property bool reading: false
  // The person opened the field over a running task.
  property bool steeringOpen: false
  property bool editing: false
  property bool editRequested: false
  property bool openingEdit: false
  property var keyboardWindow: null
  readonly property bool keyboardActive: !!keyboardWindow && keyboardWindow.active
  property var afterHandoff: null
  property bool showAfterHandoff: false

  function openSteering() {
    if (stopping || editRequested || editing || afterHandoff || host.view !== "rest") return
    keyboardWindow = host.pilotKeyboardWindow()
    if (!keyboardWindow) return
    openingEdit = true
    editRequested = true
    editTimeout.restart()
    send({ op: "edit", open: true })
  }
  Timer {
    id: editTimeout
    interval: 2000
    onTriggered: {
      pilotAddon.openingEdit = false
      pilotAddon.finishHandoff()
      if (pilotAddon.waiting && pilotAddon.host.view === "rest") pilotAddon.show()
    }
  }

  // Hold the daemon's edit gate until the compositor returns the keyboard.
  // A submitted correction must cancel the old task before releasing that gate.
  function handoff(window, action) {
    if (!open || afterHandoff) return
    keyboardWindow = window
    afterHandoff = action
    handoffTimeout.restart()
    closeQuietly()
    Qt.callLater(finishHandoff)
  }
  function finishHandoff() {
    if (keyboardActive || open || openingEdit) return
    var action = afterHandoff
    afterHandoff = null
    handoffTimeout.stop()
    if (action && host.view === "rest") action()
    if (editRequested) {
      editRequested = false
      send({ op: "edit", open: false })
    }
    keyboardWindow = null
    if (showAfterHandoff && waiting && host.view === "rest") show()
    showAfterHandoff = false
  }
  onKeyboardActiveChanged: if (!keyboardActive) Qt.callLater(finishHandoff)
  Timer {
    id: handoffTimeout
    interval: 1500
    onTriggered: {
      pilotAddon.afterHandoff = null
      pilotAddon.finishHandoff()
    }
  }

  readonly property string mode: !link.connected ? "offline"
    : phase === "confirm" && confirm ? "confirm"
    : phase === "keys" ? "keys"
    : reading && finished ? "answer"
    : "field"

  function openField() {
    draft = ""
    dropped = false
    reading = false
    startFailed = false
    host.view = "pilot"
  }

  // The person typed, pasted or clicked in the field.
  function edited(text, how) {
    draft = text
    if (working || waiting) return
    if (how !== "paste") {
      dropped = true
      transcript = ""
    }
    send({ op: "field", text: text, how: how })
  }

  function submit(window) {
    var steering = working || waiting
    var questionId = waiting ? confirm.id : -1
    var text = steering || draft !== "" ? draft : transcript
    if (text.trim() === "") {
      if (!steering) send({ op: "submit", text: text })
      return
    }
    handoff(window, function() {
      if (questionId !== -1 && (!waiting || confirm.id !== questionId)) return
      if (steering ? !(working || waiting) : phase !== "input") return
      if (!steering) {
        sent.restart()
        step = ""
        by = ""
        phase = "thinking"
      }
      send({ op: "submit", text: text })
    })
  }
  // A state sent before the daemon read the request must not reopen the field.
  Timer { id: sent; interval: 500 }

  function listen() {
    dropped = false
    draft = ""
    send({ op: "listen" })
  }

  property int answeredId: -1
  function reply(allow, window) {
    if (!confirm || confirm.id === answeredId) return
    var id = confirm.id
    handoff(window, function() {
      if (!confirm || confirm.id !== id) return
      answeredId = id
      send({ op: "answer", id: id, allow: allow })
    })
  }

  // ---------- Keys and clicks ----------

  function trigger() {
    if (host.view === "polkit" || afterHandoff) return
    if (!link.connected) {
      if (open) { closeQuietly(); return }
      wantTrigger = true
      openField()
      probe()
      return
    }
    // Working, asking or recording: the daemon decides what the key means.
    if (continuous || working || phase === "confirm" || phase === "keys") {
      send({ op: "trigger" })
      return
    }
    if (open && mode === "field") {
      opening = false
      send({ op: "trigger" })
      closeQuietly()
      return
    }
    // The field opens in this frame; the daemon catches up.
    opening = true
    openingTimeout.restart()
    showing = false
    openField()
    send({ op: "trigger" })
  }
  Timer { id: openingTimeout; interval: 1500; onTriggered: pilotAddon.opening = false }

  function stop() {
    wantTrigger = false
    if (continuous) {
      if (stopping) return
      stopping = true
    }
    send({ op: "stop" })
  }

  // Escape. With another view open it is for that view, not for Pilot. While
  // Pilot listens, Wispr Flow takes the key for itself and the view never
  // gets it, so it is closed from here.
  function endSession() {
    if (host.surfaceOpen && host.view !== "pilot") {
      // A password prompt is only answered by the prompt itself.
      if (voiceState === "listening" && host.view !== "polkit") host.view = "rest"
      return
    }
    if (!continuous) return
    stop()
    closeQuietly()
  }

  function settings() { host.openSettings("Pilot") }

  GlobalShortcut {
    appid: "eshos"
    name: "pilot.trigger"
    description: "Tell Pilot what to do"
    onPressed: pilotAddon.trigger()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.stop"
    description: "Stop Pilot"
    onPressed: pilotAddon.stop()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.escape"
    description: "End the ongoing Pilot session"
    onPressed: pilotAddon.endSession()
  }
  IpcHandler {
    target: "eshos.pilot"
    function settings(): void { pilotAddon.settings() }
    function trigger(): void { pilotAddon.trigger() }
    function stop(): void { pilotAddon.stop() }
    function state(): string {
      return JSON.stringify({ connected: link.connected, phase: pilotAddon.phase, view: pilotAddon.host.view, mode: pilotAddon.mode })
    }
  }

  // ---------- Closing ----------

  // Every way out of the view reaches the daemon, as that stops the
  // microphone. closeQuietly() is for when it already knows.
  property bool quiet: false
  property string shownMode: ""
  onModeChanged: if (open) shownMode = mode
  function closeQuietly() {
    if (!open) return
    quiet = true
    host.view = "rest"
    quiet = false
  }
  Connections {
    target: pilotAddon.host
    function onViewChanged() {
      if (pilotAddon.host.view !== "rest") {
        pilotAddon.afterHandoff = null
        if (pilotAddon.openingEdit) {
          pilotAddon.openingEdit = false
          editTimeout.stop()
          Qt.callLater(pilotAddon.finishHandoff)
        }
      }
      if (pilotAddon.host.view === "pilot") {
        pilotAddon.shownMode = pilotAddon.mode
        pilotAddon.wasOpen = true
        return
      }
      if (!pilotAddon.wasOpen) return
      var steering = pilotAddon.steeringOpen
      pilotAddon.steeringOpen = false
      pilotAddon.wasOpen = false
      pilotAddon.reading = false
      pilotAddon.wantTrigger = false
      if (steering) Qt.callLater(pilotAddon.finishHandoff)
      if (pilotAddon.quiet) return
      var to = pilotAddon.host.view
      var mode = pilotAddon.shownMode
      pilotAddon.opening = false
      if (mode === "field" && !steering) pilotAddon.send({ op: "close" })
      else if (mode === "keys") pilotAddon.send({ op: "keys", keys: "" })
      else if (mode === "answer" && !pilotAddon.continuous) pilotAddon.send({ op: "dismiss" })
      // A question another view covers (a password prompt) stays asked, and
      // waits on the pill.
      else if (mode === "confirm" && to === "polkit") pilotAddon.covered = true
      else if (mode === "confirm" && to === "rest") pilotAddon.send({ op: "close" })
    }
  }
  property bool wasOpen: false

  // A question waiting behind a password prompt comes back after it.
  readonly property string hostView: host.view
  onHostViewChanged: if (hostView === "rest" && covered) Qt.callLater(reask)
  property bool covered: false
  function reask() {
    if (host.view !== "rest") return
    if (covered && (waiting || phase === "keys")) host.view = "pilot"
    covered = false
  }

  // ---------- Following the daemon ----------

  function take(s) {
    var was = phase
    var wasCompact = compact
    var wasContinuous = continuous
    var voiceWas = voiceState
    var asked = confirm ? confirm.id : -1
    var said = answer + error
    var next = String(s.phase || "idle")
    var nextCompact = next === "input" && s.compact === true
    var nextContinuous = s.continuous === true
    var ended = wasContinuous && !nextContinuous
    editing = s.editing === true
    if (ended || next === "thinking" || next === "acting" || next === "confirm") kept = ""
    if (sent.running && next === "input" && !nextCompact && nextContinuous === wasContinuous) return
    if (next !== "input") sent.stop()

    continuous = nextContinuous
    compact = nextCompact
    if (compact && !wasCompact) {
      draft = ""
      dropped = false
    }
    by = String(s.by || "")
    voiceState = String(s.voice_state || "off")
    if (voiceState === "starting" && voiceWas !== "starting") dropped = false
    if (voiceState !== "listening") level = 0
    transcript = dropped ? "" : String(s.transcript || "")
    step = String(s.step || "")
    request = String(s.request || "")
    answer = String(s.answer || "")
    error = String(s.error || "")
    confirm = s.confirm || null
    if (!confirm) answeredId = -1
    target = s.target || null
    phase = next
    if (openingEdit && editing) {
      openingEdit = false
      editTimeout.stop()
      if ((working || waiting) && host.view === "rest" && !stopping) {
        steeringOpen = true
        openField()
      } else {
        Qt.callLater(finishHandoff)
      }
    } else if (steeringOpen && !editing) {
      closeQuietly()
    }
    if (continuous && (next === "done" || next === "error") && (next !== was || answer + error !== said)) keep()

    // Listening is over and nothing was sent by itself: what was heard is
    // now ordinary text to fix and send.
    if (voiceState === "off" && voiceWas !== "off" && next === "input" && !compact && draft === "" && transcript !== "")
      draft = transcript

    if (next !== "idle" && next !== "done" && next !== "error") opening = false
    if (next !== was || compact !== wasCompact || (ended && next === "input")) moved(next, ended)
    else if (next === "confirm" && confirm && confirm.id !== asked) show()
    else if (finished && !open && answer + error !== said) announce()
  }

  function moved(next, ended) {
    if (next === "confirm") {
      show()
    } else if (next === "keys") {
      show()
    } else if (next === "input") {
      showing = false
      if (compact || ended) closeQuietly()
      else if (host.view === "polkit") send({ op: "close" })
      else if (!open) openField()
    } else if (next === "idle") {
      showing = false
      // A key just opened the field, and the daemon is still putting the
      // last result away.
      if (!opening) closeQuietly()
    } else if (next === "thinking" || next === "acting") {
      showing = false
      if (!steeringOpen) closeQuietly()
    } else if (next === "done" || next === "error") {
      if (!opening) {
        closeQuietly()
        announce()
      }
    }
  }

  function show() {
    reading = false
    covered = host.view === "polkit"
    if (openingEdit) return
    if (afterHandoff) {
      showAfterHandoff = true
      return
    }
    if (!covered && !open) openField()
  }

  // ---------- The result on the pill ----------

  // Lines as the daemon made them: a headline, then rows.
  readonly property string message: {
    var text = phase === "error" ? error : answer
    text = String(text).replace(/[ \t]+/g, " ").trim()
    return text !== "" ? text : phase === "error" ? "Something went wrong" : "Done"
  }
  onMessageChanged: if (showing) stay.restart()

  // While it listens for a follow-up, the last reply stays under the pill.
  property string kept: ""
  Timer {
    id: forget
    interval: pilotAddon.readingTime(pilotAddon.kept)
    onTriggered: if (pilotAddon.hovered) restart(); else pilotAddon.kept = ""
  }
  function keep() {
    kept = message
    forget.restart()
  }
  // Long enough to read: longer for rows and for a question.
  function readingTime(text) {
    return /\?\s*$/.test(text) ? 25000 : Math.max(6000, Math.min(30000, 4000 + text.length * 100))
  }

  // Sized here, once for every screen's copy of the pill. Past replyHeight
  // the reply scrolls.
  readonly property real messageLimit: 360
  readonly property real replyHeight: 320
  readonly property alias messageWidth: measure.contentWidth
  readonly property alias messageHeight: measure.implicitHeight
  readonly property bool more: messageHeight > replyHeight
  PilotReply {
    id: measure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.message
  }
  PilotReply {
    id: keptMeasure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.kept
  }

  property bool showing: false
  property bool hovered: false
  function announce() {
    showing = true
    stay.restart()
  }
  Timer {
    id: stay
    interval: pilotAddon.readingTime(pilotAddon.message)
    onTriggered: {
      if (pilotAddon.continuous) return
      if (pilotAddon.hovered) { restart(); return }
      pilotAddon.showing = false
      pilotAddon.send({ op: "dismiss" })
    }
  }

  readonly property bool waiting: phase === "confirm" && !!confirm
  // Words are on their way from Wispr Flow, which types them, and the field is
  // not there to take them: the island holds the keyboard for that moment (see
  // PilotSink).
  readonly property bool receiving: voiceState === "pasting" && !(phase === "input" && !compact)
    && (host.view === "pilot" || host.view === "rest")
  readonly property string hearing: voiceState === "failed" ? "Can’t listen: " + transcript
    : voiceState === "listening" && transcript.trim() !== "" ? transcript.replace(/\s+/g, " ").trim()
    : voiceState === "pasting" || voiceState === "transcribing" ? "Transcribing…"
    : voiceState === "listening" ? "Listening… say “stop”" : "Starting the microphone…"
  readonly property bool pillCanStop: working || continuous
  ongoing: !open && link.connected && (compact || working || waiting || (finished && (continuous || showing)))
  // Ahead of the other addons' pills, and in the clock's place: the middle
  // is where it says what it is doing.
  pillAsks: ongoing
  readonly property bool revealIsland: true
  pillWidth: compact ? (kept === "" ? 248 : Math.max(248, keptMeasure.contentWidth + 60)) : working ? (continuous ? 360 : 320) : waiting ? 280
    : Math.max(200, messageWidth + (pillCanStop ? 92 : 76))
  pillHeight: compact ? (kept === "" ? restHeight : restHeight + Math.min(replyHeight, keptMeasure.implicitHeight) + 14)
    : working && continuous ? restHeight + 20
    : working || waiting ? restHeight : Math.max(restHeight, Math.min(replyHeight, messageHeight) + 26)
  pillRadius: pillHeight > restHeight ? 24 : 0
  function pillClicked() {
    if (compact) { send({ op: "expand" }); return }
    if (working) { openSteering(); return }
    if (waiting) { show(); return }
    showing = false
    if (more) {
      reading = true
      host.view = "pilot"
    } else if (!continuous) {
      send({ op: "dismiss" })
    }
  }

  // ---------- The outline on screen ----------

  readonly property bool marking: !!target && phase !== "idle" && link.connected
  onMarkingChanged: if (marking) { marked = true; unmark.stop() } else unmark.restart()
  // The windows last just long enough to fade out, then go.
  property bool marked: false
  Timer { id: unmark; interval: 140; onTriggered: pilotAddon.marked = false }
  Variants {
    model: pilotAddon.marked ? Quickshell.screens : []
    delegate: Component { PilotTarget { pilot: pilotAddon } }
  }

  // ---------- The socket ----------

  readonly property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/eshos-pilot.sock"
  readonly property bool connected: link.connected
  // A key pressed while the daemon was away, to send once it is back.
  property bool wantTrigger: false

  function send(line) {
    if (!link.connected) return
    link.write(JSON.stringify(line) + "\n")
    link.flush()
  }

  Socket {
    id: link
    path: pilotAddon.socketPath
    parser: SplitParser {
      onRead: function(line) {
        var message
        try { message = JSON.parse(line) } catch (e) { return }
        if (message.type === "level") pilotAddon.level = Math.max(0, Math.min(1, Number(message.level) || 0))
        else if (message.type === "state") pilotAddon.take(message)
      }
    }
    onConnectionStateChanged: {
      if (connected) {
        starting = false
        pilotAddon.startFailed = false
        pilotAddon.send({ op: "watch" })
        if (pilotAddon.wantTrigger || pilotAddon.open) {
          pilotAddon.wantTrigger = false
          pilotAddon.opening = true
          openingTimeout.restart()
          pilotAddon.send({ op: "trigger" })
        }
      } else {
        pilotAddon.lost()
      }
    }
  }
  function lost() {
    editTimeout.stop()
    handoffTimeout.stop()
    afterHandoff = null
    showAfterHandoff = false
    openingEdit = false
    editRequested = false
    editing = false
    keyboardWindow = null
    if (steeringOpen) closeQuietly()
    phase = "idle"
    kept = ""
    continuous = false
    compact = false
    voiceState = "off"
    transcript = ""
    confirm = null
    target = null
    showing = false
    opening = false
    level = 0
  }

  // Connecting to a socket that isn't there logs a warning each time, so it
  // is looked for first (a FileView takes a socket for a missing file).
  Process {
    id: seek
    command: ["test", "-S", pilotAddon.socketPath]
    onExited: function(code) { if (code === 0 && !link.connected) pilotAddon.dial() }
  }
  function probe() { if (!link.connected) seek.running = true }
  function dial() {
    link.connected = false
    link.connected = true
  }
  property bool starting: false
  property bool startFailed: false
  Timer {
    interval: pilotAddon.starting ? 200 : 2000
    repeat: true
    running: !link.connected
    triggeredOnStart: true
    onTriggered: pilotAddon.probe()
  }

  function start() {
    if (starting) return
    starting = true
    startFailed = false
    wantTrigger = true
    starter.running = true
    giveUp.restart()
  }
  Process {
    id: starter
    command: ["systemctl", "--user", "start", "eshos-pilot"]
    onExited: function(code) {
      if (code !== 0) { pilotAddon.starting = false; pilotAddon.startFailed = true }
    }
  }
  Timer {
    id: giveUp
    interval: 6000
    onTriggered: if (!link.connected && pilotAddon.starting) { pilotAddon.starting = false; pilotAddon.startFailed = true }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import "../../components"
import qs.Ui as Ui

// Pilot on the island while its view is closed (see PilotAddon): thinking or
// acting, listening, or showing a result. It never takes the keyboard.
Item {
  id: pill
  required property var pilot
  readonly property var host: pilot.host
  readonly property var theme: host.theme
  readonly property bool working: pilot.working
  readonly property bool waiting: pilot.waiting
  readonly property bool compact: pilot.compact
  readonly property bool failed: pilot.phase === "error"
  readonly property bool shown: pilot.pillShown

  opacity: shown ? 1 : 0
  visible: opacity > 0.01
  enabled: shown
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  PillReveal { id: reveal; theme: pill.theme; shown: pill.shown }
  HoverHandler {
    enabled: pill.shown
    onHoveredChanged: pill.pilot.hovered = hovered
  }

  PilotSink {
    pilot: pill.pilot
    wanted: pill.pilot.receiving && !pill.pilot.open
  }

  // Leading: Siri's dots while thinking; a wave of dots while acting; then the
  // check or the mark.
  Item {
    id: lead
    anchors.left: parent.left
    anchors.leftMargin: 12
    y: (pill.pilot.restHeight - height) / 2
    width: 24
    height: 24
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }

    Row {
      height: 20
      anchors.centerIn: parent
      spacing: 2
      visible: pill.compact
      Repeater {
        model: [0.45, 0.75, 1, 0.65, 0.4]
        delegate: Rectangle {
          required property real modelData
          anchors.verticalCenter: parent.verticalCenter
          width: 2.5
          radius: 1.25
          color: pill.theme.accent
          height: 3 + 15 * modelData * Math.sqrt(pill.pilot.voiceState === "listening" ? pill.pilot.level : 0)
          Behavior on height { NumberAnimation { duration: 70 } }
        }
      }
    }

    Ui.WaveDots {
      anchors.centerIn: parent
      visible: pill.pilot.phase === "thinking" || pill.pilot.phase === "acting"
      running: visible && pill.shown
      color: pill.theme.accent
    }

    Rectangle {
      anchors.fill: parent
      radius: width / 2
      visible: !pill.working && !pill.compact
      color: pill.waiting ? pill.theme.withAlpha(pill.theme.urgent, 0.22)
        : pill.failed ? pill.theme.system.red : pill.theme.system.green
      Text {
        anchors.centerIn: parent
        text: pill.waiting ? "?" : pill.failed ? "!" : "󰄬"
        color: pill.waiting ? pill.theme.urgent : "#000000"
        font.family: pill.waiting || pill.failed ? pill.theme.textFontFamily : pill.theme.fontFamily
        font.pixelSize: 14
        font.weight: Font.Bold
      }
    }

    MouseArea {
      anchors.fill: parent
      anchors.margins: -6
      enabled: pill.working
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.pilot.settings()
    }
  }

  // Working: who asked for it, when not the person, over the step; under it,
  // in an ongoing session, what it hears.
  Column {
    id: doing
    anchors.left: lead.right
    anchors.leftMargin: 10
    anchors.right: stop.left
    anchors.rightMargin: 10
    y: pill.pilot.continuous ? 6 : (pill.height - height) / 2
    visible: pill.working
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 1 }
    Text {
      width: parent.width
      visible: pill.pilot.by !== ""
      text: pill.pilot.by
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: pill.theme.secondary
      font.family: pill.theme.textFontFamily
      font.pixelSize: pill.theme.size.footnote
      font.weight: Font.Medium
      font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.footnote)
    }

    // The step changes by the old one rising out as the new one comes in.
    // Steps arriving faster than that wait their turn, and only the latest
    // is shown, so it doesn't flicker.
    Item {
      id: steps
      width: parent.width
      height: current.implicitHeight
      clip: true
      // Never the request itself: others may see the screen.
      readonly property string next: pill.pilot.step !== "" ? pill.pilot.step
        : pill.pilot.phase === "acting" ? "Working" : "Thinking"
      property string now: ""
      property string before: ""
      property real progress: 1
      function swap() {
        if (next === now || change.running || hold.running) return
        before = now
        now = next
        hold.restart()
        change.restart()
      }
      onNextChanged: swap()
      Component.onCompleted: { now = next }
      Timer { id: hold; interval: 280; onTriggered: steps.swap() }
      MotionAnimation { id: change; theme: pill.theme; target: steps; property: "progress"; from: 0; to: 1; pace: "standard" }
      StepText {
        id: current
        text: steps.now
        y: (1 - steps.progress) * height * 0.6
        opacity: steps.progress
      }
      StepText {
        text: steps.before
        visible: change.running
        y: -steps.progress * height * 0.6
        opacity: 1 - steps.progress
      }
    }
    Line {
      visible: pill.pilot.continuous
      text: pill.pilot.hearing
    }
  }
  MouseArea {
    anchors.left: doing.left
    anchors.right: stop.left
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    enabled: pill.working && !pill.pilot.stopping
    cursorShape: Qt.PointingHandCursor
    Accessible.role: Accessible.Button
    Accessible.name: "Type to steer Pilot"
    Accessible.onPressAction: pill.pilot.pillClicked()
    onClicked: pill.pilot.pillClicked()
  }

  // Listening, or waiting on an answer: one line.
  Text {
    anchors.left: lead.right
    anchors.leftMargin: 12
    anchors.verticalCenter: lead.verticalCenter
    width: stop.visible ? Math.max(0, stop.x - x - 8) : parent.width - x - 16
    visible: pill.compact || pill.waiting
    text: pill.compact ? (pill.pilot.transcript.replace(/\s+/g, " ").trim() || "Listening…")
      : (pill.pilot.confirm ? pill.pilot.confirm.title : "")
    textFormat: Text.PlainText
    elide: pill.compact ? Text.ElideLeft : Text.ElideRight
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.Medium
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 1 }
  }

  // The reply, whole. While listening again it sits under that line.
  Flickable {
    id: said
    readonly property bool below: pill.compact
    x: below ? 24 : lead.x + lead.width + 12
    y: below ? pill.pilot.restHeight : Math.max(0, (pill.height - height) / 2)
    width: pill.pilot.messageLimit
    height: Math.min(pill.pilot.replyHeight, body.implicitHeight)
    visible: !pill.working && !pill.waiting && (!below || pill.pilot.kept !== "")
    contentHeight: body.implicitHeight
    clip: true
    interactive: contentHeight > height
    boundsBehavior: Flickable.StopAtBounds
    opacity: reveal.middleIn
    OverlayScrollbar { flickable: said; parent: said; theme: pill.theme }
    PilotReply {
      id: body
      width: said.width
      theme: pill.theme
      text: said.below ? pill.pilot.kept : pill.pilot.message
    }
    TapHandler { onTapped: pill.pilot.pillClicked() }
  }

  Rectangle {
    id: stop
    anchors.right: parent.right
    anchors.rightMargin: 10
    y: (pill.pilot.restHeight - height) / 2
    width: 26
    height: 26
    radius: 13
    visible: pill.pilot.pillCanStop
    Accessible.role: Accessible.Button
    Accessible.name: "Stop Pilot"
    Accessible.onPressAction: pill.pilot.stop()
    color: stopMouse.containsMouse ? pill.theme.fill("stronger") : pill.theme.fill("strong")
    Behavior on color { MotionColorAnimation { theme: pill.theme } }
    opacity: reveal.trailingIn
    scale: stopMouse.pressed ? 0.92 : 1
    Behavior on scale { MotionAnimation { theme: pill.theme; pace: stopMouse.pressed ? "press" : "standard" } }
    Rectangle {
      anchors.centerIn: parent
      width: 9
      height: 9
      radius: 2
      color: pill.theme.urgent
    }
    MouseArea {
      id: stopMouse
      anchors.fill: parent
      anchors.margins: -6
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.pilot.stop()
    }
    TapHandler {
      acceptedDevices: PointerDevice.TouchScreen
      gesturePolicy: TapHandler.ReleaseWithinBounds
      onTapped: pill.pilot.stop()
    }
  }

  component Line: Text {
    width: parent.width
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.theme.secondary
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.footnote
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.footnote)
  }

  component StepText: Text {
    width: steps.width
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.DemiBold
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import "../../components"
import "../terminal"
import "Keys.js" as KeyNames
import qs.Ui as Ui

// Pilot's open view (see PilotAddon), one of: the field with the microphone
// beside it, a confirmation, a new shortcut being pressed, a long answer, or
// the daemon being away.
Item {
  id: view
  required property var host
  required property var pilot
  property bool active: false
  readonly property var theme: host.theme
  readonly property string mode: pilot.mode
  readonly property bool steering: pilot.working || pilot.waiting

  // The island takes each mode's shape.
  readonly property int surfaceWidth: mode === "answer" ? 580 : mode === "field" ? 460 : 420
  readonly property int surfacePadding: mode === "answer" ? 28 : mode === "field" ? 14 : 18
  readonly property int surfaceRadius: mode === "answer" ? 44 : mode === "field" ? 36 : 30

  implicitHeight: mode === "field" ? field.height
    : mode === "confirm" ? question.implicitHeight
    : mode === "keys" ? recorder.implicitHeight
    : mode === "answer" ? reader.implicitHeight
    : away.implicitHeight

  // The keyboard is taken as the view opens and whenever its mode changes.
  function takeFocus() {
    if (!active || pilot.compact) return
    if (voiceSink.wanted) voiceSink.forceActiveFocus()
    else if (mode === "field" || mode === "confirm") input.forceActiveFocus()
    else if (mode === "keys") recorder.forceActiveFocus()
    else if (mode === "answer") reader.forceActiveFocus()
    else away.forceActiveFocus()
  }
  onActiveChanged: {
    takeFocus()
    Qt.callLater(takeFocus)
  }
  onModeChanged: Qt.callLater(takeFocus)

  Keys.onEscapePressed: {
    if (pilot.continuous) pilot.endSession()
    else if (mode === "confirm") pilot.reply(false, view.Window.window)
    else host.view = "rest"
  }

  // ---------- The field ----------

  Rectangle {
    id: field
    parent: view.mode === "confirm" ? steeringSlot : view
    width: parent.width
    height: 44
    radius: 22
    visible: view.mode === "field" || view.mode === "confirm"
    color: view.theme.well

    // Set while the text is changed from here, so it isn't reported as the
    // person's.
    property bool setting: false
    property bool pasting: false
    // Wispr Flow may also hand its words over through the input method: they
    // then arrive with no key pressed.
    property bool keyed: false
    readonly property string voice: view.pilot.voiceState
    property bool reportedFocus: false
    readonly property bool readyForPaste: view.active && view.mode === "field" && view.pilot.phase === "input"
      && !view.pilot.compact && voice === "pasting" && input.activeFocus && input.Window.active
    onVoiceChanged: if (voice !== "pasting") {
      keyed = false
      reportedFocus = false
    }
    onReadyForPasteChanged: {
      if (!readyForPaste || reportedFocus) return
      reportedFocus = true
      view.pilot.send({ op: "focused" })
    }
    function delivered() { return voice === "pasting" && !keyed }
    function put(text) {
      if (input.text === text) return
      setting = true
      input.text = text
      input.cursorPosition = input.length
      setting = false
    }
    Connections {
      target: view.pilot
      function onDraftChanged() { field.put(view.pilot.draft) }
    }
    Component.onCompleted: put(view.pilot.draft)

    Item {
      anchors.left: parent.left
      anchors.leftMargin: 18
      anchors.right: mic.visible ? mic.left : parent.right
      anchors.rightMargin: mic.visible ? 10 : 18
      height: parent.height

      TextInput {
        id: input
        anchors.fill: parent
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        color: view.theme.text
        selectionColor: view.theme.accentFill("ring")
        selectedTextColor: view.theme.text
        selectByMouse: true
        // The words heard stand where the text would, so no caret over them.
        cursorVisible: activeFocus && heard.text === ""
        cursorDelegate: Rectangle {
          width: 1.5
          color: view.theme.accent
          visible: input.cursorVisible
        }
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.title3
        font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.title3)
        onTextChanged: if (view.active && field.visible && !field.setting)
          view.pilot.edited(text, field.pasting || field.delivered() ? "paste" : "type")
        // Composition is typing. A direct input-method commit during
        // Wispr's paste window has no key or preedit.
        onPreeditTextChanged: {
          if (!view.active || !field.visible || preeditText === "") return
          field.keyed = true
          if (!view.pilot.dropped) view.pilot.edited(text, "type")
        }
        onAccepted: if (view.active && !inputMethodComposing) view.pilot.submit(view.Window.window)
        // A paste (yours, or Wispr Flow's Ctrl+V) is not typing.
        Keys.onPressed: function(event) {
          if (event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            event.accepted = true
          } else if (view.mode === "confirm" && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            if (!event.isAutoRepeat) question.chooseButton(event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier))
            event.accepted = true
          } else if (view.mode === "confirm" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
            question.scroll(event.key === Qt.Key_Down ? 45 : -45)
            event.accepted = true
          } else if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) {
            field.pasting = true
            input.paste()
            field.pasting = false
            event.accepted = true
          } else if (event.text !== "" || event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete
              || event.matches(StandardKey.Cut) || event.matches(StandardKey.Undo) || event.matches(StandardKey.Redo)) {
            field.keyed = true
          }
        }
        TapHandler {
          onPressedChanged: if (pressed) view.pilot.edited(input.text, "click")
        }
      }

      // What was heard, the newest words kept in sight.
      Text {
        id: heard
        anchors.fill: parent
        verticalAlignment: Text.AlignVCenter
        visible: text !== ""
        text: input.text === "" && !view.steering ? view.pilot.transcript.replace(/\s+/g, " ") : ""
        textFormat: Text.PlainText
        elide: Text.ElideLeft
        color: view.theme.text
        font: input.font
      }

      Text {
        anchors.fill: parent
        anchors.leftMargin: 3
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && heard.text === ""
        readonly property string voice: view.pilot.voiceState
        text: view.steering ? "Type to change course"
          : voice === "listening" ? "Listening… or type"
          : voice === "transcribing" || voice === "pasting" ? "Transcribing…"
          : voice === "failed" ? (view.pilot.error || "Type what to do")
          : "Say or type what to do"
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: view.theme.placeholder
        font: input.font
      }
    }

    // The microphone: bars moving with your voice while it listens.
    Rectangle {
      id: mic
      anchors.right: parent.right
      anchors.rightMargin: 6
      anchors.verticalCenter: parent.verticalCenter
      width: 32
      height: 32
      radius: 16
      readonly property string voice: view.pilot.voiceState
      readonly property bool listening: voice === "listening"
      readonly property bool busy: voice === "transcribing" || voice === "pasting"
      color: listening ? view.theme.accentFill(micMouse.containsMouse ? "medium" : "soft")
        : micMouse.containsMouse ? view.theme.fill("strong") : "transparent"
      visible: !view.steering
      Behavior on color { MotionColorAnimation { theme: view.theme } }

      Row {
        anchors.centerIn: parent
        spacing: 2
        visible: mic.listening
        Repeater {
          model: [0.45, 0.75, 1, 0.65, 0.4]
          delegate: Rectangle {
            required property real modelData
            anchors.verticalCenter: parent.verticalCenter
            width: 2.5
            radius: 1.25
            color: view.theme.accent
            // Speech is quiet on a 0 to 1 scale, so the root of it moves more.
            height: 3 + 15 * modelData * Math.sqrt(view.pilot.level)
            Behavior on height { NumberAnimation { duration: 70 } }
          }
        }
      }
      Ui.WaveDots {
        anchors.centerIn: parent
        visible: mic.busy
        running: visible && view.active
        color: view.theme.accent
      }
      Text {
        anchors.centerIn: parent
        visible: !mic.listening && !mic.busy
        text: mic.voice === "failed" ? "󰍭" : "󰍬"
        color: mic.voice === "failed" ? view.theme.urgent : view.theme.secondary
        opacity: mic.voice === "starting" ? 0.5 : 1
        font.family: view.theme.fontFamily
        font.pixelSize: 17
      }
      MouseArea {
        id: micMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          view.pilot.listen()
          view.takeFocus()
        }
      }
    }
  }

  // A spoken answer typed by Wispr Flow while the field is not the view's.
  PilotSink {
    id: voiceSink
    pilot: view.pilot
    wanted: view.active && view.pilot.receiving
    onReleased: Qt.callLater(view.takeFocus)
  }

  // ---------- A confirmation ----------

  FocusScope {
    id: question
    width: parent.width
    visible: view.mode === "confirm"
    implicitHeight: asking.implicitHeight
    readonly property var ask: view.pilot.confirm || ({})
    property bool yes: false
    // Enter waits a moment, so a key meant for something else cannot approve.
    property bool armed: false
    function arm() {
      yes = false
      armed = false
      arming.restart()
      Qt.callLater(view.takeFocus)
    }
    function chooseButton(allow) {
      yes = allow
      buttonKeys.forceActiveFocus()
    }
    function scroll(by) {
      details.contentY = Math.max(0, Math.min(details.contentHeight - details.height, details.contentY + by))
    }
    onVisibleChanged: if (visible) arm()
    readonly property var askId: ask.id
    onAskIdChanged: { arm(); details.contentY = 0 }
    Timer { id: arming; interval: 400; onTriggered: question.armed = true }
    Item { id: buttonKeys }

    Keys.onPressed: function(event) {
      var key = event.key
      if (!buttonKeys.activeFocus) return
      if (key === Qt.Key_Down || key === Qt.Key_Up) scroll(key === Qt.Key_Down ? 45 : -45)
      else if (key === Qt.Key_Left || key === Qt.Key_Right) {
        if (!event.isAutoRepeat) yes = key === Qt.Key_Right
      }
      else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
        if (!event.isAutoRepeat) {
          var back = key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) !== 0
          if (yes !== back) input.forceActiveFocus()
          else yes = !yes
        }
      }
      else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
        if (armed && !event.isAutoRepeat) view.pilot.reply(yes, view.Window.window)
      } else if (event.matches(StandardKey.Paste)) {
        input.forceActiveFocus()
        input.paste()
      } else if (event.text !== "" && !/[\x00-\x1f\x7f]/.test(event.text)
          && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
        input.forceActiveFocus()
        input.insert(input.cursorPosition, event.text)
      }
      else return
      event.accepted = true
    }

    ColumnLayout {
      id: asking
      width: parent.width
      spacing: 14
      RowLayout {
        Layout.fillWidth: true
        spacing: 12
        Rectangle {
          Layout.preferredWidth: 40
          Layout.preferredHeight: 40
          Layout.alignment: Qt.AlignTop
          radius: 20
          color: view.theme.withAlpha(view.theme.urgent, 0.22)
          Text {
            anchors.centerIn: parent
            text: "󰇀"
            color: view.theme.urgent
            font.family: view.theme.fontFamily
            font.pixelSize: 20
          }
        }
        Column {
          Layout.fillWidth: true
          spacing: 2
          Text {
            width: parent.width
            text: question.ask.title || ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: view.theme.text
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.body + 1
            font.weight: Font.DemiBold
          }
          Text {
            width: parent.width
            visible: view.pilot.by !== ""
            text: "Asked by " + view.pilot.by
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: view.theme.secondary
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.footnote
          }
          // All of it can be read before approving: long ones scroll.
          Flickable {
            id: details
            width: parent.width
            height: Math.min(detail.implicitHeight, 180)
            visible: detail.text !== ""
            contentHeight: detail.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            OverlayScrollbar { flickable: details; parent: details; theme: view.theme }
            Text {
              id: detail
              width: parent.width
              text: question.ask.detail || ""
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: view.theme.secondary
              font.family: view.theme.textFontFamily
              font.pixelSize: view.theme.size.callout
            }
          }
          Text {
            visible: details.visible && details.contentHeight - details.contentY > details.height + 1
            text: "Scroll for the rest"
            color: view.theme.text
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.footnote
            font.weight: Font.DemiBold
          }
        }
      }
      Text {
        Layout.fillWidth: true
        visible: view.pilot.continuous
        text: view.pilot.transcript !== "" ? "Heard: " + view.pilot.transcript
          : "Say “confirm " + String(question.ask.action || "").toLowerCase() + "” or “no”"
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: view.theme.secondary
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.footnote
      }
      Item {
        id: steeringSlot
        Layout.fillWidth: true
        implicitHeight: field.height
      }
      RowLayout {
        Layout.alignment: Qt.AlignRight
        spacing: 8
        PanelButton {
          theme: view.theme
          label: "Cancel"
          focused: buttonKeys.activeFocus && !question.yes
          onClicked: view.pilot.reply(false, view.Window.window)
        }
        PanelButton {
          theme: view.theme
          primary: true
          label: question.ask.action || "Allow"
          focused: buttonKeys.activeFocus && question.yes
          onClicked: view.pilot.reply(true, view.Window.window)
        }
      }
    }
  }

  // ---------- A new shortcut ----------

  FocusScope {
    id: recorder
    width: parent.width
    visible: view.mode === "keys"
    implicitHeight: recording.implicitHeight
    property var mods: []
    property string pressed: ""
    onVisibleChanged: { mods = []; pressed = "" }

    Keys.onPressed: function(event) {
      event.accepted = true
      if (event.isAutoRepeat) return
      var held = KeyNames.modifiers(event, mods)
      if (KeyNames.modifierOf(event.key)) {
        mods = held
        pressed = held.join(" + ")
        return
      }
      if (event.key === Qt.Key_Escape && held.length === 0) {
        view.pilot.send({ op: "keys", keys: "" })
        view.pilot.closeQuietly()
        return
      }
      pressed = held.concat([KeyNames.name(event)]).join(" + ")
      view.pilot.send({ op: "keys", keys: pressed })
    }
    Keys.onReleased: function(event) {
      var gone = KeyNames.modifierOf(event.key)
      if (!gone) return
      mods = mods.filter(function(m) { return m !== gone })
      // Let go without a key: start over.
      if (pressed.split(" + ").every(function(p) { return KeyNames.order.indexOf(p) !== -1 })) pressed = mods.join(" + ")
      event.accepted = true
    }

    Column {
      id: recording
      width: parent.width
      spacing: 10
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: "Press the new shortcut"
        color: view.theme.secondary
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.callout
      }
      Rectangle {
        width: parent.width
        height: 44
        radius: 22
        color: view.theme.well
        Text {
          anchors.fill: parent
          anchors.leftMargin: 16
          anchors.rightMargin: 16
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: KeyNames.pretty(recorder.pressed) || "Esc to cancel"
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: recorder.pressed ? view.theme.text : view.theme.placeholder
          font.family: view.theme.textFontFamily
          font.pixelSize: view.theme.size.title3
          font.weight: recorder.pressed ? Font.DemiBold : Font.Normal
        }
      }
    }
  }

  // ---------- A long answer ----------

  FocusScope {
    id: reader
    width: parent.width
    visible: view.mode === "answer"
    implicitHeight: scroller.height + (stopReading.visible ? stopReading.implicitHeight + 10 : 0)
    readonly property string text: view.pilot.phase === "error" ? view.pilot.error : view.pilot.answer
    function copy() { Quickshell.execDetached(["wl-copy", "--", text]) }
    HoverHandler { id: hover }
    Keys.onPressed: function(event) {
      if (event.matches(StandardKey.Copy)) copy()
      else if (event.key === Qt.Key_Down) scroller.scroll(40)
      else if (event.key === Qt.Key_Up) scroller.scroll(-40)
      else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_Space) scroller.scroll(scroller.height - 40)
      else if (event.key === Qt.Key_PageUp) scroller.scroll(40 - scroller.height)
      else return
      event.accepted = true
    }

    Flickable {
      id: scroller
      OverlayScrollbar { flickable: scroller; parent: scroller; theme: view.theme }
      width: parent.width
      height: Math.min(body.implicitHeight, 460)
      contentHeight: body.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      function scroll(by) { contentY = Math.max(0, Math.min(contentHeight - height, contentY + by)) }
      PilotReply {
        id: body
        width: scroller.width
        theme: view.theme
        size: view.theme.size.title2
        text: reader.text
        color: view.pilot.phase === "error" ? view.theme.urgent : view.theme.text
      }
    }
    Rectangle {
      anchors.right: parent.right
      anchors.bottom: scroller.bottom
      anchors.bottomMargin: -4
      visible: opacity > 0.01
      width: copyButton.implicitWidth + 12
      height: copyButton.implicitHeight + 12
      radius: height / 2
      color: view.theme.background
      opacity: hover.hovered ? 1 : 0
      Behavior on opacity { MotionAnimation { theme: view.theme; pace: "fade"; curve: "fade" } }
      PanelButton {
        id: copyButton
        anchors.centerIn: parent
        theme: view.theme
        label: "Copy"
        onClicked: reader.copy()
      }
    }
    PanelButton {
      id: stopReading
      anchors.right: parent.right
      anchors.top: scroller.bottom
      anchors.topMargin: 10
      theme: view.theme
      label: "Stop Pilot"
      visible: view.pilot.continuous
      onClicked: view.pilot.endSession()
    }
  }

  // ---------- The daemon is away ----------

  FocusScope {
    id: away
    width: parent.width
    visible: view.mode === "offline"
    implicitHeight: row.implicitHeight
    Keys.onPressed: function(event) {
      if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter) return
      if (!event.isAutoRepeat) view.pilot.start()
      event.accepted = true
    }
    RowLayout {
      id: row
      width: parent.width
      spacing: 12
      Text {
        Layout.fillWidth: true
        text: view.pilot.starting ? "Starting Pilot…"
          : view.pilot.startFailed ? "Pilot didn't start" : "Pilot isn't running"
        elide: Text.ElideRight
        color: view.theme.text
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body + 1
        font.weight: Font.DemiBold
      }
      PanelButton {
        theme: view.theme
        primary: true
        enabled: !view.pilot.starting
        label: view.pilot.startFailed ? "Try again" : "Start Pilot"
        onClicked: view.pilot.start()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/root/etc/tmpfiles.d/eshos-nopasswd-sudo.conf
put 644 /etc/tmpfiles.d/eshos-nopasswd-sudo.conf <<'ESHOS_FILE'
r! /etc/sudoers.d/99-eshos-nopasswd-*
ESHOS_FILE

# source: desktop/root/usr/share/libalpm/hooks/05-eshos-passwordless-revoke.hook
put 644 /usr/share/libalpm/hooks/05-eshos-passwordless-revoke.hook <<'ESHOS_FILE'
[Trigger]
Operation = Upgrade
Operation = Remove
Type = Package
Target = eshos-settings
Target = eshos-settings-dev

[Action]
Description = Revoking temporary eshOS sudo grants before settings changes...
When = PreTransaction
Exec = /usr/bin/eshos-sudo-passwordless __package-removing
AbortOnFail
ESHOS_FILE

pin=094e79d1b1e8bbfc309f6c371b15a68a47907eff
sum=b1d64477c2534f144355b729e8ae897da0e600fd1c8bfd51b78f4562e11fd1de
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot
