#!/usr/bin/bash
# eshOS 4.3
# - Add Ultradim in Displays to extend the brightness slider and keys down to −50%.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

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
    saver.command = ["python3", helper, "save", configPath, JSON.stringify(applied)]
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
  onUltradimChanged: if (!ultradim) dimLevels = ({})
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

# source: desktop/shell/addons/guilhermerisu.island/addons/displays/DisplaysPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/displays/DisplaysPage.qml <<'ESHOS_FILE'
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../views/settings/controls"

// The Displays pane, as macOS's: the monitors at the top, arranged as
// they are (drag one to move it, click to pick it), then the picked
// monitor's scale cards, brightness (when it has one), resolution,
// refresh rate, rotation and the text size everywhere, then colour (HDR,
// profile, 10-bit). Edits stay pending until Apply (see DisplaysAddon),
// except brightness and text size, set at once.
ColumnLayout {
  id: page
  required property var view
  required property var displays
  property bool shown: false
  spacing: 20

  readonly property var entry: displays.selectedEntry
  readonly property bool on: !!entry && !entry.disabled
  readonly property bool busy: displays.confirming

  readonly property var rotations: ["Standard", "90°", "180°", "270°"]
  readonly property bool hdr: displays.isHdr(entry)
  // Hyprland's colour management presets, by macOS's names where it has one.
  readonly property var profiles: [
    { label: "Automatic", value: "auto" },
    { label: "sRGB", value: "srgb" },
    { label: "Display P3", value: "dp3" },
    { label: "DCI-P3", value: "dcip3" },
    { label: "Adobe RGB", value: "adobe" },
    { label: "Wide Gamut (BT.2020)", value: "wide" },
    { label: "From Display (EDID)", value: "edid" }
  ]
  // "60 Hz": whole while it's within 0.1 of one and no other rate on offer
  // rounds to it too ("59.94 Hz" beside "60 Hz").
  function hz(rate, rates) {
    var n = Number(rate), r = Math.round(n)
    var clash = rates.some(function(o) { return Number(o) !== n && Math.round(Number(o)) === r })
    return (Math.abs(n - r) < 0.1 && !clash ? r : n) + " Hz"
  }
  readonly property var rates: entry ? displays.ratesOf(entry.modes, entry.width, entry.height) : []
  // The panel's own resolution: the largest it offers.
  readonly property var nativeSize: entry ? displays.resolutionsOf(entry.modes)[0] : null
  // What each profile is for, under its row.
  readonly property var profileDetails: ({
    auto: "Picked by Hyprland for this display",
    srgb: "Accurate color for the web and most apps",
    dp3: "Wider color, as on Apple's displays",
    dcip3: "Cinema color, for video work",
    adobe: "Wide color for photo editing",
    wide: "The widest range, made for HDR",
    edid: "The range the display reports",
    hdr: "The widest range, made for HDR",
    hdredid: "The range the display reports"
  })
  // Each text size's name, under its row.
  readonly property var textNames: ({ 9: "Smallest", 10: "Smaller", 11: "Small", 12: "Default", 14: "Large", 16: "Larger", 20: "Largest" })

  Text {
    visible: page.displays.loaded && page.displays.draft.length === 0
    Layout.fillWidth: true
    Layout.leftMargin: 14
    text: "No displays found."
    color: page.view.textMuted
    font.family: page.view.host.theme.textFontFamily
    font.letterSpacing: page.view.host.theme.tracking(page.view.host.theme.textFontFamily, page.view.detailFontSize)
    font.pixelSize: page.view.detailFontSize
  }

  // ---------- The monitors, arranged in place ----------
  DisplayHero {
    visible: page.displays.draft.length > 0
    Layout.fillWidth: true
    view: page.view
    displays: page.displays
  }
  // ---------- Whether the picked monitor is on ----------
  SettingsGroup {
    view: page.view
    visible: !!page.entry && page.displays.draft.length >= 2
    SettingsRow {
      view: page.view
      label: "Use as"
      last: true
      SettingsPopUp {
        view: page.view
        enabled: !page.busy && !(page.on && page.displays.enabledCount <= 1)
        options: [{ label: "Extended display", value: true }, { label: "Off", value: false }]
        value: page.on
        onPicked: function(value) { page.displays.setEnabled(page.entry.name, value) }
      }
    }
  }

  // ---------- Its scale, resolution, refresh rate, and rotation ----------
  // Text size is for every display, so the group (with only it) stays for
  // one that's off.
  SettingsGroup {
    view: page.view
    visible: page.displays.draft.length > 0
    title: "Display"
    ScaleCards {
      visible: page.on
      Layout.fillWidth: true
      view: page.view
      displays: page.displays
      entry: page.entry
    }
    Rectangle {
      visible: page.on
      Layout.fillWidth: true
      Layout.preferredHeight: 1
      color: page.view.divider
    }
    SettingsRow {
      view: page.view
      visible: page.on
      label: "Resolution"
      detail: page.nativeSize ? "Panel native is " + (page.entry.transform % 2 === 1 ? page.nativeSize.height + " × " + page.nativeSize.width : page.nativeSize.width + " × " + page.nativeSize.height) : ""
      SettingsPopUp {
        view: page.view
        enabled: !page.busy
        options: page.entry ? page.displays.resolutionsOf(page.entry.modes).map(function(r) {
          // Written as it stands, as the screens above: turned, height first.
          var turned = page.entry.transform % 2 === 1
          return { label: turned ? r.height + " × " + r.width : r.width + " × " + r.height, value: r.width + "x" + r.height }
        }) : []
        value: page.entry ? page.entry.width + "x" + page.entry.height : ""
        onPicked: function(value) {
          var size = String(value).split("x")
          page.displays.setResolution(page.entry.name, Number(size[0]), Number(size[1]))
        }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.on
      label: "Refresh rate"
      detail: "Higher is smoother; uses more power"
      SettingsPopUp {
        view: page.view
        enabled: !page.busy
        options: page.rates.map(function(rate) { return { label: page.hz(rate, page.rates), value: rate } })
        value: page.entry ? page.entry.rate : ""
        onPicked: function(value) { page.displays.setRate(page.entry.name, value) }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.on
      label: "Rotation"
      detail: "Turn the picture for a vertical monitor"
      SettingsPopUp {
        view: page.view
        enabled: !page.busy
        options: page.rotations.map(function(label, i) { return { label: label, value: String(i) } })
        value: page.entry ? String(page.entry.transform % 4) : "0"
        onPicked: function(value) { page.displays.setRotation(page.entry.name, Number(value)) }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.on
      label: "Ultradim"
      detail: "Extend the brightness slider down to −50%"
      SettingsSwitch {
        view: page.view
        checked: page.displays.ultradim
        onToggled: function(checked) { page.displays.ultradim = checked }
      }
    }
    // Brightness only when the monitor's on and its brightness can be set.
    SettingsRow {
      view: page.view
      visible: page.on && page.displays.brightness >= 0
      label: "Brightness"
      detail: page.displays.ultradim ? page.displays.displayBrightness + "%" : ""
      PaneSlider {
        view: page.view
        implicitWidth: 330
        value: page.displays.ultradim
          ? (page.displays.displayBrightness - page.displays.dimMinimum) / (100 - page.displays.dimMinimum)
          : (page.displays.brightness - 1) / 99
        // sun.min and sun.max, as macOS's.
        leading: "󰃠"
        trailing: "󰃠"
        leadingSize: 10
        trailingSize: 15
        onMoved: function(v) {
          var minimum = page.displays.ultradim ? page.displays.dimMinimum : 1
          page.displays.setDisplayBrightness(minimum + v * (100 - minimum))
        }
      }
    }
    // Text size, set at once, last.
    SettingsRow {
      view: page.view
      label: "Text size"
      detail: page.textNames[page.displays.textSize] || page.displays.textSize + " px"
      last: true
      PaneSlider {
        view: page.view
        implicitWidth: 330
        readonly property var stopsList: page.displays.textStops
        stops: stopsList.length
        live: false
        value: Math.max(0, stopsList.indexOf(page.displays.textSize)) / (stopsList.length - 1)
        leading: "A"
        trailing: "A"
        leadingSize: 10
        trailingSize: 16
        onMoved: function(v) { page.displays.setTextSize(stopsList[Math.round(v * (stopsList.length - 1))]) }
      }
    }
  }

  // ---------- Its colour: HDR, the profile, 10-bit ----------
  SettingsGroup {
    view: page.view
    visible: page.on
    title: "Color"
    footer: page.hdr ? "HDR is experimental in Hyprland, and Night Shift is off while it's on. SDR brightness and saturation set how everything that isn't HDR looks." : ""
    SettingsRow {
      view: page.view
      label: "High Dynamic Range"
      detail: "Show HDR video and games in full brightness"
      SettingsSwitch {
        view: page.view
        enabled: !page.busy
        checked: page.hdr
        onToggled: function(checked) { page.displays.setHdr(page.entry.name, checked) }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.hdr
      indent: 12
      label: "SDR brightness"
      SettingsPopUp {
        view: page.view
        enabled: !page.busy
        options: [1, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.8, 2].map(function(v) { return { label: Math.round(v * 100) + "%", value: String(v) } })
        value: page.entry ? String(page.entry.sdrBrightness) : "1"
        onPicked: function(value) { page.displays.setSdrBrightness(page.entry.name, Number(value)) }
      }
    }
    SettingsRow {
      view: page.view
      visible: page.hdr
      indent: 12
      label: "SDR saturation"
      SettingsPopUp {
        view: page.view
        enabled: !page.busy
        options: [0.8, 0.9, 0.95, 1, 1.05, 1.1, 1.2].map(function(v) { return { label: Math.round(v * 100) + "%", value: String(v) } })
        value: page.entry ? String(page.entry.sdrSaturation) : "1"
        onPicked: function(value) { page.displays.setSdrSaturation(page.entry.name, Number(value)) }
      }
    }
    SettingsRow {
      view: page.view
      label: "Color profile"
      detail: page.entry ? page.profileDetails[page.entry.cm] || "" : ""
      SettingsPopUp {
        view: page.view
        enabled: !page.busy
        // Under HDR, only its primaries: BT.2020 or the display's own.
        options: page.hdr ? [{ label: "Wide Gamut (BT.2020)", value: "hdr" }, { label: "From Display (EDID)", value: "hdredid" }]
          : page.profiles
        value: page.entry ? page.entry.cm : "srgb"
        onPicked: function(value) { page.displays.setColorMode(page.entry.name, value) }
      }
    }
    SettingsRow {
      view: page.view
      label: "10-bit color"
      detail: "Smoother gradients. Some apps can't capture the screen in 10-bit."
      last: true
      SettingsSwitch {
        view: page.view
        // HDR needs it.
        enabled: !page.busy && !page.hdr
        opacity: enabled ? 1 : 0.5
        checked: !!page.entry && page.entry.bitdepth === 10
        onToggled: function(checked) { page.displays.setBitDepth(page.entry.name, checked ? 10 : 8) }
      }
    }
  }

  // ---------- Revert, Apply: only while there's something to apply ----------
  RowLayout {
    Layout.fillWidth: true
    visible: page.displays.dirty
    spacing: 8
    Item { Layout.fillWidth: true }
    SettingsButton {
      view: page.view
      label: "Revert"
      visible: page.displays.dirty
      enabled: !page.busy
      opacity: enabled ? 1 : 0.5
      onClicked: page.displays.discard()
    }
    SettingsButton {
      view: page.view
      label: "Apply"
      primary: true
      visible: page.displays.dirty
      enabled: !page.busy
      opacity: enabled ? 1 : 0.5
      onClicked: page.displays.apply()
    }
  }
}
ESHOS_FILE

# source: desktop/shell/services/BrightnessKeys.qml
put 644 /usr/share/eshos/shell/services/BrightnessKeys.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import "BrightnessModel.js" as BrightnessModel

// The display brightness keys, arriving as global shortcuts. On the internal
// panel they step the backlight here: one brightnessctl write and the OSD in
// process, instead of eshos-brightness-display resolving the monitor and
// device, reading, writing and reading back, then an IPC client for the OSD.
// They step, clamp and read back the way that script does, so either path
// lands on the same level and OSD. External and Apple displays go through the
// script, which drives them over DDC or their own helper.
Item {
  id: root

  // The shell host, for summoning the OSD.
  property var host: null
  // The backlight eshos-hw-display picks. Devices do not come and go at
  // runtime, so maxBrightness is cached per device and eshos-hw-display is
  // only re-probed if reading the sysfs files fails.
  property string device: ""
  property int maxBrightness: 0
  readonly property string devicePath: device ? "/sys/class/backlight/" + device : ""

  onDeviceChanged: maxBrightness = 0

  function ensureMax() {
    if (root.maxBrightness > 0) return root.maxBrightness
    var max = readNumber(maxFile)
    if (max > 0) root.maxBrightness = max
    return root.maxBrightness
  }

  // Returns false when the focused display is not one to handle here, so the
  // caller falls back to the script.
  function handle(action) {
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? String(monitor.name || "") : ""
    if (!/^(eDP|LVDS|DSI)-/.test(name) || !device) return false
    if (action !== "raise" && action !== "lower") return false

    // The script drops a press that overlaps one still being applied, so key
    // repeat cannot race the writes.
    if (setProc.running) return true

    var max = ensureMax()
    if (!(max > 0)) {
      if (!deviceProc.running) deviceProc.running = true
      return false
    }
    var level = readNumber(brightnessFile)
    if (!(level >= 0)) {
      root.maxBrightness = 0
      if (!deviceProc.running) deviceProc.running = true
      return false
    }
    var current = Math.round(100 * level / max)
    var dimStep = IpcRegistry.call("eshos.ultradim", "step",
      [name, String(current), action === "raise" ? "5" : "-5"])
    if (dimStep.ran && dimStep.output === "handled") return true

    setProc.command = ["brightnessctl", "-q", "-d", device, "set", BrightnessModel.brightnessKeyTarget(action, current) + "%"]
    setProc.running = true
    return true
  }

  // reload() reads in the background, so wait for it: text() would otherwise
  // still hold the previous reading, and a level changed elsewhere (the
  // monitor panel, a script) would step from the wrong place.
  function readNumber(file) {
    file.failed = false
    file.reload()
    file.waitForJob()
    if (file.failed) return NaN
    var raw = String(file.text() || "").trim()
    if (!raw) return NaN
    return Number(raw)
  }

  // The payload eshos-osd builds, from the level read back after the write.
  function showOsd() {
    var max = ensureMax()
    if (!host || !(max > 0)) return
    var level = readNumber(brightnessFile)
    if (!(level >= 0)) return
    var percent = Math.round(100 * level / max)
    host.summon("eshos.osd", JSON.stringify({
      icon: "brightness",
      message: "",
      value: String(percent),
      progressText: I18n.formatNumber(percent) + "%",
      max: "100",
      duration: ""
    }))
  }

  FileView {
    id: brightnessFile
    property bool failed: false
    path: root.devicePath ? root.devicePath + "/brightness" : ""
    blockLoading: true
    printErrors: false
    onLoadFailed: failed = true
  }

  FileView {
    id: maxFile
    property bool failed: false
    path: root.devicePath ? root.devicePath + "/max_brightness" : ""
    blockLoading: true
    printErrors: false
    onLoadFailed: failed = true
  }

  Process {
    id: setProc
    onExited: root.showOsd()
  }

  Process {
    id: deviceProc
    command: ["eshos-hw-display"]
    running: true
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.device = String(text || "").trim()
    }
  }
}
ESHOS_FILE

# source: desktop/bin/eshos-brightness-display
put 755 /usr/share/eshos/bin/eshos-brightness-display <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Show or adjust brightness on the focused display.
# eshos:args=[--no-osd] [--monitor name] [+N%|N%-|N%|off|on]
# eshos:examples=eshos brightness display | eshos brightness display +5% | eshos brightness display --monitor DP-1 50% | eshos brightness display off | eshos brightness display on

no_osd=0
monitor=""

while (( $# > 0 )); do
  case "$1" in
  --no-osd)
    no_osd=1
    shift
    ;;
  --monitor)
    (( $# >= 2 )) || exit 1
    monitor="$2"
    shift 2
    ;;
  *)
    break
    ;;
  esac
done

# Parse percentage from `brightnessctl -m` output ("dev,class,cur,pct%,max").
parse_brightnessctl_percent() {
  local line="${1%%$'\n'*}" pct
  IFS=, read -r _ _ _ pct _ <<<"$line"
  pct=${pct%\%}
  [[ $pct =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$pct"
}

# Get the brightness of the passed display
backlight_brightness() {
  local out
  out=$(brightnessctl -d "$1" -m 2>/dev/null) || return 1
  parse_brightnessctl_percent "$out"
}

[[ -n $monitor ]] || monitor="$(eshos-hyprland-monitor-focused 2>/dev/null || true)"

monitor_is_internal() {
  [[ $monitor =~ ^(eDP|LVDS|DSI)- ]]
}

use_apple_display() {
  ! monitor_is_internal && eshos-hyprland-monitor-focused-apple "$monitor"
}

use_ddc_display() {
  [[ -n $monitor ]] && ! monitor_is_internal && monitor_may_have_ddc
}

# A platform whose display driver registers no DDC channel says so in its
# displays.conf (see docs/file-layout.md): there a probe finds only unrelated
# I2C buses, slowly, so only a connector with a ddc node is probed. Everywhere
# else every external monitor is.
monitor_may_have_ddc() {
  local displays_conf=/usr/share/eshos-platform/displays.conf directive argument
  [[ -r $displays_conf ]] || return 0

  while IFS=$' \t\r' read -r directive argument || [[ -n $directive ]]; do
    if [[ $directive == "ddc-require-connector-ddc" && -z $argument ]]; then
      compgen -G "/sys/class/drm/card*-$monitor/ddc" >/dev/null
      return
    fi
  done <"$displays_conf"
  return 0
}

# The kernel backlight is the built-in panel's, so an external monitor without
# DDC fails rather than dimming the panel.
use_backlight_display() {
  [[ -z $monitor ]] || monitor_is_internal
}

if (( $# == 0 )); then
  if use_apple_display; then
    eshos-brightness-display-apple
    exit
  elif use_ddc_display; then
    eshos-brightness-display-ddc "$monitor"
    exit
  elif ! use_backlight_display; then
    exit 1
  fi

  device="$(eshos-hw-display)" || exit 1
  backlight_brightness "$device"
  exit
fi

step="$1"

if [[ $step == "off" ]]; then
  hyprctl dispatch 'hl.dsp.dpms({ action = "disable" })' >/dev/null 2>&1
  exit 0
elif [[ $step == "on" ]]; then
  # Skip the dispatch when every active display is already lit: a redundant
  # DPMS enable right after system resume forces another modeset, which blanks
  # the panel for a beat (visible flash at the unlock screen).
  hyprctl monitors -j 2>/dev/null | jq -e '[.[] | select(.disabled == false)] | length > 0 and all(.dpmsStatus)' >/dev/null 2>&1 && exit 0
  hyprctl dispatch 'hl.dsp.dpms({ action = "enable" })' >/dev/null 2>&1
  exit 0
fi

# Drop overlapping brightness key events so concurrent invocations do not race.
# Hardware key repeat present on some devices can otherwise glitch OSD rendering.
exec {lock_fd}>"${XDG_RUNTIME_DIR:-/tmp}/eshos-brightness-display.lock"
flock -n "$lock_fd" || exit 0

# The settings slider writes absolute hardware levels. Relative shortcuts
# can also step through the shell's software dimming range.
case "$step" in
  +1%|+5%) dim_delta=${step:1:1} ;;
  1%-|5%-) dim_delta="-${step:0:1}" ;;
  *) dim_delta="" ;;
esac
if [[ -n $monitor && -n $dim_delta ]] &&
   [[ $(eshos-shell eshos.ultradim isActive 2>/dev/null) == yes ]] &&
   dim_hardware=$("$0" --monitor "$monitor" 2>/dev/null) &&
   [[ $(eshos-shell eshos.ultradim step "$monitor" "$dim_hardware" "$dim_delta" 2>/dev/null) == handled ]]; then
  exit 0
fi

if use_apple_display; then
  if (( no_osd )); then
    eshos-brightness-display-apple --no-osd "$step"
  else
    eshos-brightness-display-apple "$step"
  fi
elif use_ddc_display; then
  brightness="$(eshos-brightness-display-ddc "$monitor" "$step")" || exit 1
  (( no_osd )) || eshos-osd -i brightness -p "$brightness"
elif ! use_backlight_display; then
  exit 1
else
  # Current device highlighted
  device="$(eshos-hw-display)" || exit 1

  # Current brightness percentage
  current=$(backlight_brightness "$device") || exit 1

  # Apply non-uniform step size: 1% steps if at or below 5%, otherwise set an
  # absolute target percentage to avoid raw backlight rounding causing uneven OSD steps.
  if [[ $step == "+5%" ]]; then
    if (( current < 5 )); then
      (( target = current + 1 ))
    else
      (( target = current + 5 ))
    fi

    (( target > 100 )) && target=100
    step="$target%"
  elif [[ $step == "5%-" ]]; then
    if (( current <= 5 )); then
      (( target = current - 1 ))
    else
      (( target = current - 5 ))
    fi

    (( target < 1 )) && target=1
    step="$target%"
  fi

  # Set brightness of the display device and parse the new percentage directly
  # from `-m` output rather than calling brightnessctl a second time.
  set_out=$(brightnessctl -d "$device" -m set "$step" 2>/dev/null)

  # Show the new brightness in OSD
  if (( !no_osd )); then
    new_percent=$(parse_brightnessctl_percent "$set_out") || new_percent=$(backlight_brightness "$device")
    eshos-osd -i brightness -p "$new_percent"
  fi
fi
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-brightness-display /usr/bin/eshos-brightness-display
