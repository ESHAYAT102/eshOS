#!/usr/bin/bash
# eshOS 9.6
# - Pilot can start, show, pause, resume and cancel the island countdown without changing reminders. Enable Timer in island settings to use it.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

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
  readonly property bool updateResult: packages.showChangelog && !downloads.active && downloads.finishedName === ""
  readonly property bool restingFree: resting && !pilotStopPill && !recordingPill && (!addons.ongoing || updateResult)
  readonly property bool downloadDone: restingFree
    && (downloads.finishedName !== "" || packages.finishedTitle !== "")
  readonly property bool downloadActive: restingFree && (downloads.active || downloads.localTransfer
    || downloads.sending || packages.active) && !downloadDone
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
      if (packages.showChangelog) Qt.openUrlExternally("https://eshos.eshayat.com/changelog")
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
    : resting && !recordingPill && !updateResult ? addons.ongoing : null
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

  // A reply being typed in the notification pill holds it, and the keyboard.
  property bool pillReplying: false
  function holdPill(on) {
    pillReplying = on
    if (on) feedbackTimer.stop()
  }
  function showFeedback(message, duration, kind) {
    if (pillReplying || surfaceOpen || pilotStopPill || view === "polkit") return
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
    function updateFinished(): string {
      packageTracker.updateFinished()
      return "ok"
    }
    function lockGeometry(): string { return caelestiaIslandIpc.lockGeometry() }
  }

  IpcHandler {
    id: caelestiaIslandIpc
    target: "guilhermerisu.island"
    function timer(action: string, label: string): string {
      var clock = root.addons.root("timer")
      if (!clock) return "Enable Timer in island settings first"
      if (action === "show") {
        root.view = "timer"
        return "ok:" + (clock.phase === "idle" ? "No active timer" :
          clock.timeText(clock.remaining) + " left (" + clock.phase + ")")
      }
      if (/^[0-9]+$/.test(action) && Number(action) >= 1 && Number(action) <= 10080) {
        if (clock.phase !== "idle") return "A timer is already " + clock.phase
        clock.start(Number(action) * 60000, label.replace(/^label:/, ""))
        return "ok:Timer set for " + action + " min"
      }
      if (clock.phase === "idle") return "No active timer"
      if (action === "cancel") {
        clock.cancel()
        return "ok:Timer cancelled"
      }
      if (action === "pause" && clock.phase === "running") clock.pause()
      else if (action === "resume" && clock.phase === "paused") clock.resume()
      else return "Timer is " + clock.phase
      return "ok:Timer " + clock.phase
    }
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
    // For eshos-menu: the same route again closes it.
    function toggleMenu(route: string): string {
      var wanted = String(route || "root")
      if (root.view !== "menu") return openMenu(wanted)
      var same = root.menuRoute === wanted
      root.view = "rest"
      return same ? root.view : openMenu(wanted)
    }
    function closeMenu(): string {
      if (root.view === "menu") root.view = "rest"
      return root.view
    }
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
            || (root.pilot && root.pilot.receiving) || (root.pillReplying && root.notificationPill)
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
          && !(root.updateResult && root.downloadDone && !hasScreensaver && !root.barHidden && !root.forceHidden)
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
            // A password prompt hidden this way could not be got back:
            // it stays until it is answered, or closed with its button or Esc.
            if (root.view !== "polkit" && !island.contains(mapToItem(island, mouse.x, mouse.y))) root.view = "rest"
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

# source: desktop/shell/addons/guilhermerisu.island/addons/timer/TimerAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/timer/TimerAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import ".."

// A countdown timer, as iOS's: set in the timer view (see TimerView), then
// counting down on the resting island (see TimerPill), and a notification
// when it ends. A control center tile (see TimerTile) shows it and opens
// the view. Kept in memory only: a restart of the shell drops it.
Addon {
  id: timerAddon
  views: [{ name: "timer", width: 440, padding: 20, component: timerView }]
  tiles: [{ key: "timer", title: "Timer", component: timerTile }]
  pill: Component { TimerPill { timer: timerAddon } }
  ongoing: phase !== "idle"
  pillWidth: 240
  function pillClicked() { host.view = "timer" }

  Component {
    id: timerView
    TimerView { timer: timerAddon; active: timerAddon.host.view === "timer" }
  }
  Component {
    id: timerTile
    TimerTile { timer: timerAddon; center: parent.center }
  }

  // iOS's timer orange, on the dark island whatever the theme.
  readonly property color tint: host.theme.system.orange
  readonly property color tintDim: Qt.rgba(1, 159 / 255, 10 / 255, 0.35)
  readonly property color tintWell: Qt.rgba(1, 159 / 255, 10 / 255, 0.22)

  // "idle", "running", or "paused"
  property string phase: "idle"
  // The length it was set to, when a running one ends, and what a paused
  // one has left (ms).
  property real duration: 0
  property real endsAt: 0
  property real pausedLeft: 0
  property real now: Date.now()
  readonly property real remaining: phase === "running" ? Math.max(0, endsAt - now)
    : phase === "paused" ? pausedLeft : 0
  // How much is left, 1 to 0.
  readonly property real progress: duration > 0 ? remaining / duration : 0

  // Ticks smoothly while the countdown is on screen (the pill, the view,
  // or the control center's tile), and only once a second otherwise.
  readonly property bool onScreen: pillShown || host.view === "timer" || host.view === "controls"
  Timer {
    interval: timerAddon.onScreen ? 100 : 1000
    repeat: true
    running: timerAddon.phase === "running"
    onTriggered: {
      timerAddon.now = Date.now()
      if (timerAddon.now >= timerAddon.endsAt) timerAddon.finish()
    }
  }
  // Ends right on time, whatever the tick.
  Timer {
    running: timerAddon.phase === "running"
    interval: Math.max(1, timerAddon.endsAt - Date.now())
    onTriggered: timerAddon.finish()
  }

  property string timerLabel: ""
  function start(ms, label) {
    timerLabel = label || ""
    duration = ms
    now = Date.now()
    endsAt = now + ms
    phase = "running"
  }
  function pause() {
    if (phase !== "running") return
    pausedLeft = Math.max(0, endsAt - Date.now())
    phase = "paused"
  }
  function resume() {
    if (phase !== "paused") return
    now = Date.now()
    endsAt = now + pausedLeft
    phase = "running"
  }
  function togglePause() { phase === "running" ? pause() : resume() }
  function cancel() { phase = "idle" }

  // Ended: unset, and said so in a notification ("Timer", "Your 15 min timer
  // is up"), which the island draws with the timer's own orange icon (see
  // NotificationClient).
  Process { id: notifier }
  function finish() {
    // Both timers can see the end in the same moment; say so once.
    if (phase !== "running") return
    phase = "idle"
    notifier.command = ["notify-send", "-a", "Island Timer", "--", "Timer",
      (timerLabel ? timerLabel + ": " : "") + "Your " + durationText(duration) + " timer is up"]
    notifier.startDetached()
  }

  // "08:30", "48:54", or "1:30:00", whole seconds rounded up, as iOS
  // counts down.
  function timeText(ms) {
    var total = Math.ceil(ms / 1000)
    var h = Math.floor(total / 3600), m = Math.floor(total / 60) % 60, s = total % 60
    var two = function(n) { return (n < 10 ? "0" : "") + n }
    return h > 0 ? h + ":" + two(m) + ":" + two(s) : two(m) + ":" + two(s)
  }

  // A length as said: "15 min", "1 h 30 min", "1 min 30 sec", "45 sec".
  function parts(ms) {
    var total = Math.round(ms / 1000)
    return { h: Math.floor(total / 3600), m: Math.floor(total / 60) % 60, s: total % 60 }
  }
  function durationText(ms) {
    var p = parts(ms), said = []
    if (p.h) said.push(p.h + " h")
    if (p.m) said.push(p.m + " min")
    if (p.s) said.push(p.s + " sec")
    return said.join(" ")
  }
}
ESHOS_FILE

pin=4587a47dbbb8b9a18497ef5d2fc2883f9aa21fec
sum=f50a9482a0afba6930583093470d734edee8e4cf3df4ffc87a1c774e2c6226ca
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot
