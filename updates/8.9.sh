#!/usr/bin/bash
# eshOS 8.9
# - The island uses animated dots for agent work, Pilot, music, recording, charging, volume, brightness, timers, downloads and installs. Claude Code is orange, Codex soft blue and OpenCode white.
# - Timers open at five minutes. Up adds a minute and Down removes one.
# - Search for Taildrop to send and receive files. If Tailscale denies file access, approve the operator change to retry once.
# - Follow longer file operations in the island the next time you start Files.
set -euo pipefail

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
put() {
  case "$2" in
    */default/nautilus/eshos-progress.c|*/default/taildrop.sh|*/AgentDots.qml|*/TaildropView.qml|*/DotBackdrop.qml|*/DotField.qml)
      if [[ -e $2 || -L $2 ]]; then
        if [[ ! -L $2 && -f $2 ]] && cmp -s - "$2"; then return; fi
        echo "Leaving existing file in place: $2" >&2
        exit 1
      fi ;;
  esac
  install -Dm"$1" /dev/stdin "$2"
}

# source: desktop/default/nautilus/eshos-progress.c
put 644 /usr/share/eshos/default/nautilus/eshos-progress.c <<'ESHOS_FILE'
// Observe jobs on Nautilus's main loop without publishing names or paths.
#include <glib-object.h>

static GSList *jobs;
static guint tick;
static char *path;

static gboolean publish(gpointer unused) {
    guint count = g_slist_length(jobs);
    double fraction = -1;
    if (count == 1) g_object_get(jobs->data, "progress", &fraction, NULL);
    // A heartbeat lets the shell clear the pill even after a crash.
    g_autofree char *state = g_strdup_printf(
        "{\"jobs\":%u,\"percent\":%d,\"at\":%" G_GINT64_FORMAT "}\n",
        count, count == 1 && fraction >= 0 ? (int)(fraction * 100) : -1,
        g_get_real_time() / 1000);
    g_file_set_contents(path, state, -1, NULL);
    return G_SOURCE_CONTINUE;
}

static void finished(GObject *job, gpointer unused) {
    if (!g_slist_find(jobs, job)) return;
    jobs = g_slist_remove(jobs, job);
    g_object_unref(job);
    if (!jobs) g_clear_handle_id(&tick, g_source_remove);
    publish(NULL);
}

static void added(GObject *manager, GObject *job, gpointer unused) {
    // Internal properties can change between Nautilus versions.
    GObjectClass *cls = G_OBJECT_GET_CLASS(job);
    if (!G_IS_PARAM_SPEC_DOUBLE(g_object_class_find_property(cls, "progress")) ||
        !g_signal_lookup("finished", G_OBJECT_TYPE(job))) return;
    jobs = g_slist_prepend(jobs, g_object_ref(job));
    g_signal_connect(job, "finished", G_CALLBACK(finished), NULL);
    if (g_signal_lookup("cancelled", G_OBJECT_TYPE(job)))
        g_signal_connect(job, "cancelled", G_CALLBACK(finished), NULL);
    // Avoid flashing the island for instantaneous operations.
    if (!tick) tick = g_timeout_add(300, publish, NULL);
}

static gboolean attach(gpointer unused) {
    GType type = g_type_from_name("NautilusProgressInfoManager");
    if (!type || !g_signal_lookup("new-progress-info", type)) return G_SOURCE_REMOVE;
    g_autoptr(GObject) manager = g_object_new(type, NULL);
    g_signal_connect(manager, "new-progress-info", G_CALLBACK(added), NULL);
    return G_SOURCE_REMOVE;
}

void nautilus_module_initialize(GTypeModule *module) {
    path = g_build_filename(g_get_user_runtime_dir(), "eshos-files.json", NULL);
    g_idle_add(attach, NULL);
}

void nautilus_module_list_types(const GType **types, int *count) {
    *types = NULL;
    *count = 0;
}

void nautilus_module_shutdown(void) {
    g_clear_handle_id(&tick, g_source_remove);
    g_slist_free_full(jobs, g_object_unref);
    g_free(path);
}
ESHOS_FILE

# source: desktop/default/taildrop.sh
put 644 /usr/share/eshos/default/taildrop.sh <<'ESHOS_FILE'
#!/bin/bash
# Interactive transfers only. Never prompt from the background receiver.
set -eu
case ${1:-} in
  cp|get) ;;
  *) exit 2 ;;
esac

# A denied get can also print "moved 0/0 files". Discard that stale summary
# before retrying so the island only reports the successful attempt.
if output=$(tailscale file "$@" 2>&1); then
  printf '%s\n' "$output"
  exit 0
else
  status=$?
fi
case $'\n'$output$'\n' in
  *$'\nAccess denied: file access denied\n'*|*": Access denied: file access denied"$'\n'*) ;;
  *) printf '%s\n' "$output" >&2; exit "$status" ;;
esac

# Only the operator change needs root. Retry as the original user, once.
if ! sudo /usr/bin/tailscale set --operator="$(id -un)"; then
  echo "Taildrop authorization cancelled or denied." >&2
  exit 1
fi
exec tailscale file "$@"
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/AgentDots.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/AgentDots.qml <<'ESHOS_FILE'
import QtQuick

// A dim dot scope behind the agent's live activity, after Hex's HUD: two
// braided waves drifting through a field of dots. It redraws at 20 Hz, as an
// agent can work for hours.
Canvas {
  id: field
  property color ink: "white"
  property bool running: false
  property bool moving: true
  property real time: 0

  renderStrategy: Canvas.Cooperative
  onVisibleChanged: requestPaint()
  onAvailableChanged: requestPaint()
  onHeightChanged: requestPaint()
  Component.onCompleted: requestPaint()
  onInkChanged: requestPaint()
  onWidthChanged: requestPaint()

  Timer {
    interval: 50
    repeat: true
    running: field.running && field.moving && field.visible
    onTriggered: { field.time += 0.05; field.requestPaint() }
  }

  onPaint: {
    var c = getContext("2d")
    c.reset()
    var pitch = 4, cols = Math.floor(width / pitch), rows = Math.floor(height / pitch)
    var x0 = (width - (cols - 1) * pitch) / 2, mid = (rows - 1) / 2
    var y0 = height / 2 - mid * pitch, half = height / 2
    c.fillStyle = ink
    for (var i = 0; i < cols; i++) {
      var x = x0 + i * pitch, xn = x / width
      var swell = 0.55 + 0.45 * Math.sin(xn * 5 - time * 0.9)
      var a = mid + mid * 0.8 * swell * Math.sin(xn * 10 - time * 2.2)
      var b = mid - mid * 0.7 * (1 - 0.4 * swell) * Math.sin(xn * 13 - time * 1.4)
      // Quieter behind the mascot, the clock and the time, so they stay
      // easy to read.
      var quiet = function(at, spread) { return Math.exp(-Math.pow((x - at) / spread, 4)) }
      var calm = 1 - 0.75 * Math.max(quiet(24, 17), quiet(width / 2, 46), quiet(width - 28, 23))
      for (var j = 0; j < rows; j++) {
        var y = y0 + j * pitch
        // Dots dissolve before the pill's rounded edge.
        var qx = Math.max(Math.abs(x - width / 2) - width / 2 + half, 0), qy = y - half
        var edge = Math.min(Math.max((half - Math.sqrt(qx * qx + qy * qy) - 1) / 5, 0), 1)
        if (edge <= 0) continue
        var light = Math.max(Math.exp(-(j - a) * (j - a) / 0.5), 0.7 * Math.exp(-(j - b) * (j - b) / 0.5))
        c.globalAlpha = (0.13 * (0.5 + 0.5 * calm) + 0.72 * light * calm) * edge
        c.beginPath()
        c.arc(x, y, pitch * (0.24 + 0.17 * light), 0, Math.PI * 2)
        c.fill()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/tailscale/TaildropView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/tailscale/TaildropView.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell

Item {
  id: drop
  required property var addon
  readonly property var host: addon.host
  readonly property bool active: host.view === "taildrop"
  onActiveChanged: if (active && !addon.receiving) addon.result = ""
  implicitHeight: devices.implicitHeight + 62

  TailscaleView {
    id: devices
    host: drop.host
    active: drop.active
    taildrop: true
    width: parent.width
    height: implicitHeight
    visibleRows: 6
  }
  Rectangle {
    anchors.top: devices.bottom
    anchors.topMargin: 10
    width: parent.width
    height: 1
    color: drop.host.theme.fill("strong")
  }
  component Action: Rectangle {
    id: action
    required property string label
    signal clicked()
    width: caption.implicitWidth + 24
    height: 36
    radius: 10
    color: drop.host.theme.fill(mouse.containsMouse ? "strong" : "raised")
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: clicked()
    Text {
      id: caption
      anchors.centerIn: parent
      text: action.label
      color: drop.host.theme.text
      font.family: drop.host.theme.textFontFamily
      font.pixelSize: drop.host.theme.size.callout
      font.weight: Font.Medium
    }
    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: action.clicked()
    }
  }
  Action {
    id: receive
    anchors.bottom: parent.bottom
    label: "Receive files"
    enabled: !drop.addon.receiving && devices.sharing && !devices.statusError
    opacity: enabled || drop.addon.receiving ? 1 : 0.45
    onClicked: drop.addon.receiveFiles()
  }
  Action {
    id: folder
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    label: "Downloads"
    onClicked: {
      Quickshell.execDetached(["xdg-open", drop.host.downloads.folder])
      drop.host.view = "rest"
    }
  }
  Item {
    anchors.left: receive.right
    anchors.right: folder.left
    anchors.margins: 10
    anchors.verticalCenter: receive.verticalCenter
    height: receive.height
    readonly property bool busy: drop.addon.receiving || drop.host.downloads.sending
    Rectangle {
      anchors.centerIn: parent
      visible: parent.busy
      height: drop.host.theme.size.footnote
      width: Math.min(parent.width, height * 9)
      radius: height / 3
      color: drop.host.theme.fill("strong")
      Accessible.role: Accessible.StaticText
      Accessible.name: drop.addon.receiving ? "Receiving files" : "Sending files"
    }
    Text {
      anchors.centerIn: parent
      width: parent.width
      visible: !parent.busy
      text: drop.addon.result
      wrapMode: Text.WordWrap
      horizontalAlignment: Text.AlignHCenter
      color: drop.host.theme.muted
      font.family: drop.host.theme.textFontFamily
      font.pixelSize: drop.host.theme.size.footnote
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/DotBackdrop.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/DotBackdrop.qml <<'ESHOS_FILE'
import QtQuick

// A DotField behind a pill's content. It keeps the size the pill settles at
// and stretches with the island, so it's there all through the island's
// animations instead of being redrawn at every step of them.
Item {
  id: backdrop
  required property var host
  property alias mode: field.mode
  property alias value: field.value
  property alias level: field.level
  property alias ink: field.ink
  property alias running: field.running
  property alias strength: field.strength
  // Keep clear: the leading icon, the clock and the trailing text.
  property bool clock: true
  property real trailing: 28
  property real rowHeight: host.pillHeight

  property Item island: null
  property real settledWidth: 260
  function settle() {
    if (island && width > 0 && Math.abs(island.width - island.targetWidth) < 0.5) settledWidth = width
  }
  Component.onCompleted: {
    var p = parent
    while (p && p.targetHeight === undefined) p = p.parent
    island = p
  }
  onWidthChanged: settle()

  DotField {
    id: field
    width: backdrop.settledWidth
    height: backdrop.rowHeight
    calm: [[24, 18], [width - backdrop.trailing, backdrop.trailing]].concat(backdrop.clock ? [[width / 2, 46]] : [])
    transform: Scale { xScale: backdrop.width / backdrop.settledWidth; yScale: backdrop.island ? Math.min(1, backdrop.island.height / Math.max(1, backdrop.island.targetHeight)) : 1 }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/DotField.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/DotField.qml <<'ESHOS_FILE'
import QtQuick

// The island's live dot field: two braided traces, as Hex's HUD. "fill" draws
// them left to right up to `value` (below 0, all the way: size unknown);
// "wave" swells them with `level`.
Canvas {
  id: field
  property string mode: "fill"
  property real value: -1
  property real level: 0
  property color ink: "white"
  property bool running: true
  // Ranges to dim, as [centre, half width], so text over them stays readable.
  property var calm: []
  // How bright lit dots get, 0 to 1.
  property real strength: 1
  property real time: 0
  property real shown: 0
  readonly property bool countdown: mode === "countdown"
  readonly property int lastColumn: Math.max(1, Math.floor(width / 4) - 1)
  readonly property real fraction: Math.max(0, Math.min(1, value))
  property real end: countdown ? fraction : Math.ceil(fraction * lastColumn - 0.001) / lastColumn
  // Ease toward each countdown sample without snapping to a whole column.
  Behavior on end {
    enabled: field.mode !== "level"
    NumberAnimation {
      duration: field.countdown ? 750 : 300
      easing.type: field.countdown ? Easing.OutCubic : Easing.InOutQuad
    }
  }
  onEndChanged: requestPaint()

  renderStrategy: Canvas.Cooperative
  onVisibleChanged: requestPaint()
  onAvailableChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()
  onValueChanged: requestPaint()
  onModeChanged: requestPaint()
  onInkChanged: requestPaint()
  Component.onCompleted: requestPaint()

  FrameAnimation {
    running: field.countdown && field.running && field.visible
    onTriggered: {
      field.time += Math.min(frameTime, 0.05) * 0.4
      field.requestPaint()
    }
  }

  Timer {
    interval: field.mode === "fill" ? 50 : 33
    repeat: true
    running: !field.countdown && field.running && field.visible
    onTriggered: {
      field.time += interval / 1000
      // Quick to rise, slower to fall, as a voice meter.
      field.shown += (field.level - field.shown) * (field.level > field.shown ? 0.6 : 0.18)
      field.requestPaint()
    }
  }

  onPaint: {
    var c = getContext("2d")
    c.reset()
    var pitch = 4, cols = Math.floor(width / pitch), rows = Math.floor(height / pitch)
    if (cols < 2 || rows < 1) return
    var x0 = (width - (cols - 1) * pitch) / 2, mid = (rows - 1) / 2
    var y0 = height / 2 - mid * pitch, half = height / 2
    var voice = Math.sqrt(Math.max(0, Math.min(1, shown)))
    var head = (time * 0.55) % 1.4 - 0.2
    var stream = mode === "incoming" || mode === "outgoing"
    c.fillStyle = ink
    for (var i = 0; i < cols; i++) {
      var x = x0 + i * pitch, xn = i / (cols - 1)
      var quiet = 0
      for (var k = 0; k < calm.length; k++)
        quiet = Math.max(quiet, Math.exp(-Math.pow((x - calm[k][0]) / calm[k][1], 4)))
      var dim = 1 - 0.55 * quiet
      // Waves follow the voice; progress swells on its own.
      var wave = mode === "wave"
      var swell = 0.6 + 0.4 * Math.sin(xn * 5 - time * 0.9)
      var a = mid + mid * (wave ? 0.12 + 0.88 * voice : 0.85 * swell) * Math.sin(xn * 11 - time * (wave ? 5 : 3))
      var b = mid - mid * (wave ? 0.1 + 0.7 * voice : 0.75 * (1 - 0.4 * swell)) * Math.sin(xn * 15 - time * (wave ? 3.4 : 2))
      var flow = running ? Math.exp(-Math.pow((xn - head) / 0.09, 2)) : 0
      // Feather the countdown across three columns, including the end dots.
      var cover = wave || value < 0 ? 1 : Math.max(0, Math.min(1, end * (cols - 1) - i + 1))
      if (countdown) {
        var t = Math.max(0, Math.min(1, (end * (cols + 2) - i) / 3))
        cover = t * t * (3 - 2 * t)
      }
      for (var j = 0; j < rows; j++) {
        var y = y0 + j * pitch
        // Dots dissolve before rounded ends.
        var qx = Math.max(Math.abs(x - width / 2) - width / 2 + half, 0), qy = y - half
        var edge = Math.min(Math.max((half - Math.sqrt(qx * qx + qy * qy) - 0.5) / 4, 0), 1)
        if (edge <= 0) continue
        var row = 1 - 0.35 * Math.abs(j - mid) / Math.max(mid, 1)
        // Braided traces, as Hex's. Too few rows for them make a plain bar.
        var bolt = Math.max(Math.exp(-(j - a) * (j - a) / 0.5), 0.65 * Math.exp(-(j - b) * (j - b) / 0.5))
        var light
        if (mode === "level")
          light = Math.max(0, Math.min(1, fraction * cols - i))
        else if (stream) {
          // Stagger short trails on three lanes. The bright end leads.
          var lane = Math.abs(j - Math.round(mid))
          var along = mode === "incoming" ? xn : 1 - xn
          var tail = (along + time * (0.46 + 0.04 * lane) + j * 0.21) % 0.64
          var trail = lane === 0 || lane === 2 ? Math.exp(-tail * 13) : 0
          light = Math.max(trail, value >= 0 ? cover * row * 0.38 : 0)
        } else if (mode === "wave")
          light = bolt
        else if (rows < 5)
          light = cover * (value >= 0 ? row * (0.7 + 0.3 * flow) : row * flow)
        else
          light = cover * bolt * (0.8 + 0.2 * flow)
        // Above 1 the canvas would ignore it and keep the last dot's.
        c.globalAlpha = Math.min(1, 0.14 * (0.5 + 0.5 * dim) + strength * light * dim) * edge
        c.beginPath()
        c.arc(x, y, pitch * (0.24 + 0.16 * light), 0, Math.PI * 2)
        c.fill()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/bin/eshos-tailscale-send
put 755 /usr/share/eshos/bin/eshos-tailscale-send <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Send files to a machine on your tailnet with Taildrop
# eshos:args=<machine> [file...]
# eshos:examples=eshos tailscale send dhh-fd | eshos tailscale send dhh-fd ~/Downloads/notes.pdf

set -euo pipefail

if [[ ${1:-} == "-h" || ${1:-} == "--help" ]]; then
  echo "Usage: eshos-tailscale-send <machine> [file...]"
  exit 0
fi

if (($# < 1)); then
  echo "Usage: eshos-tailscale-send <machine> [file...]" >&2
  exit 1
fi

machine="$1"
shift

# Address the machine by whatever name we were handed, but talk about it by
# its short name, so a MagicDNS name does not spill into every message.
if [[ $machine =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  name=$(tailscale file cp --targets 2>/dev/null | awk -v ip="$machine" '$1 == ip {print $2}') || name=""
  name=${name:-$machine}
else
  name="${machine%%.*}"
fi

files=("$@")

if ((${#files[@]} == 0)); then
  # Command substitution so the chooser's exit status survives: reading it
  # through a process substitution reports success for a chooser that never
  # opened, which is indistinguishable here from someone deciding not to send.
  picked=$(eshos-file-select --title "$(eshos-i18n tailscale.sendToTitle "$name")" --multiple) || status=$?

  if ((${status:-0} > 1)); then
    eshos-notification-send -g "󰒊" -u critical "$(eshos-i18n tailscale.sendFailed "$name")" \
      "$(eshos-i18n share.chooserClosed)"
    exit 1
  fi

  readarray -t files <<<"$picked"
  [[ -n $picked ]] || exit 0
fi

if ((${#files[@]} == 1)); then
  what=$(basename "${files[0]}")
else
  what=$(eshos-i18n --count "${#files[@]}" tailscale.fileCount "${#files[@]}")
fi

# One empty marker per send. The island never needs the file or peer name.
if [[ -n ${XDG_RUNTIME_DIR:-} ]] && marker=$(mktemp "$XDG_RUNTIME_DIR/eshos-sending.XXXXXXXX"); then
  trap 'rm -f -- "$marker"' EXIT
fi

if error=$(bash /usr/share/eshos/default/taildrop.sh cp --update-interval=0 -- "${files[@]}" "$machine:" 2>&1); then
  eshos-notification-send -g "󰒊" "$(eshos-i18n tailscale.sent "$name")" "$what"
else
  eshos-notification-send -g "󰒊" -u critical "$(eshos-i18n tailscale.sendFailed "$name")" "${error:-$(eshos-i18n tailscale.transferFailed)}"
  exit 1
fi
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
  "setup.recall": {"icon":"󰁯","label":"Desktop Recall","aliases":["recall","restore session"],"description":"Reopen apps and terminals on their workspaces after a reboot","checked":"eshos-desktop-recall enabled","action":"eshos-desktop-recall toggle"},
  "setup.pilot": {"icon":"󰚩","label":"Pilot","aliases":["pilot","computer use","agent","assistant"],"description":"Ask for things to be done on the screen","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.turn-off": {"icon":"󰐥","label":"Turn Off Pilot","when":"eshos-cmd-present eshos-pilot && [[ $(eshos-pilot get enabled 2>/dev/null) == on ]]","action":"eshos-pilot off && hyprctl reload && eshos-notification-send 'Pilot is off' || eshos-notification-send 'Could not turn Pilot off'"},
  "setup.pilot.turn-on": {"icon":"󰐥","label":"Turn On Pilot","when":"eshos-cmd-present eshos-pilot && [[ $(eshos-pilot get enabled 2>/dev/null) == off ]]","action":"e=$(eshos-pilot on 2>&1); s=$?; hyprctl reload; if ((s)); then eshos-notification-send 'Could not turn Pilot on' \"$e\"; else eshos-notification-send 'Pilot is on'; fi"},
  "setup.pilot.provider": {"icon":"󰅟","label":"Provider","description":"The signed-in agent that does the thinking","when":"eshos-cmd-present eshos-pilot","provider":"pilot-providers"},
  "setup.pilot.model": {"icon":"󰘚","label":"Model","when":"eshos-cmd-present eshos-pilot","provider":"pilot-models"},
  "setup.pilot.effort": {"icon":"󰧑","label":"Reasoning Effort","description":"More effort is slower","when":"eshos-cmd-present eshos-pilot","provider":"pilot-efforts"},
  "setup.pilot.continuous": {"icon":"󰍬","label":"Keep Listening","description":"Follow up without reopening. Say “stop listening” to end","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get continuous 2>/dev/null) == on ]]","action":"eshos-pilot set continuous toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.quiet": {"icon":"󰖁","label":"Ignore Voice While Audio Plays","description":"Stricter. Follow-ups are not heard while music or video plays","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get ignore_while_playing 2>/dev/null) == on ]]","action":"eshos-pilot set ignore_while_playing toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.echo": {"icon":"󰓃","label":"Cancel Speaker Echo","description":"Hears you, not the video or music coming out of the speakers","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get echo_cancel 2>/dev/null) == on ]]","action":"eshos-pilot set echo_cancel toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.new-chat": {"icon":"󰐕","label":"New Chat","description":"Forget the previous conversation and start fresh","action":"eshos-pilot new-chat"},
  "setup.pilot.voice": {"icon":"󰍬","label":"Voice","aliases":["dictation","microphone"],"when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.voice.listen": {"icon":"󰍬","label":"Listen When Pilot Opens","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get voice 2>/dev/null) == on ]]","action":"eshos-pilot set voice toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.send": {"icon":"󰒊","label":"Send When You Stop Talking","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get auto_submit 2>/dev/null) == on ]]","action":"eshos-pilot set auto_submit toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause": {"icon":"󰔛","label":"Pause Length","description":"How long you stop before it is sent","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.voice.pause.short": {"icon":"󰔛","label":"Short (0.6 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 600 ]]","action":"eshos-pilot set silence_ms 600 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.normal": {"icon":"󰔛","label":"Normal (0.9 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 900 ]]","action":"eshos-pilot set silence_ms 900 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.long": {"icon":"󰔛","label":"Long (1.5 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 1500 ]]","action":"eshos-pilot set silence_ms 1500 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.longest": {"icon":"󰔛","label":"Very Long (2.5 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 2500 ]]","action":"eshos-pilot set silence_ms 2500 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.dictation": {"icon":"󰗊","label":"Dictation","description":"What turns speech into text","when":"eshos-cmd-present eshos-pilot","provider":"pilot-dictation"},
  "setup.pilot.voice.mic": {"icon":"󰍬","label":"Microphone","when":"eshos-cmd-present eshos-pilot","provider":"pilot-mics"},
  "setup.pilot.confirm": {"icon":"󰒃","label":"Confirmations","aliases":["safety"],"description":"When Pilot asks before it acts","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.confirm.always": {"icon":"󰒃","label":"Always Ask","description":"Before every change on the screen","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == always ]]","action":"eshos-pilot set confirm always || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.risky": {"icon":"󰒃","label":"Ask Before Risky Actions","description":"Before sending, buying, deleting, closing or running a command","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == risky ]]","action":"eshos-pilot set confirm risky || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.minimal": {"icon":"󰒃","label":"Ask Only Before Losing Work or Running Commands","description":"Minimal: the fewest questions","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == minimal ]]","action":"eshos-pilot set confirm minimal || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.never": {"icon":"󰒃","label":"Never Ask (Full Bypass)","description":"Runs commands, deletes, sends and buys without asking","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == never ]]","action":"eshos-pilot set confirm never || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.shortcuts": {"icon":"󰌌","label":"Shortcuts","description":"The keys that open and stop Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-shortcuts"},
  "setup.pilot.shortcuts.add": {"icon":"󰐕","label":"Record a New Shortcut","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys add || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"},
  "setup.pilot.shortcuts.reset": {"icon":"󰕌","label":"Back to Default Shortcuts","description":"Super + . and the AI key; stop with Super + Shift + .","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys reset && hyprctl reload || eshos-notification-send 'Could not reset the shortcuts'"},
  "setup.pilot.marker": {"icon":"󰓾","label":"Show Target on Screen","description":"Mark what is about to be clicked","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get show_target 2>/dev/null) == on ]]","action":"eshos-pilot set show_target toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.pictures": {"icon":"󰋩","label":"Let Pilot See Pictures","description":"When the model gets a picture of the window","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.pictures.always": {"icon":"󰋩","label":"Always","description":"With each request, and when the window changes","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == always ]]","action":"eshos-pilot set screen_pictures always"},
  "setup.pilot.pictures.needed": {"icon":"󰋩","label":"Only When Needed","description":"Only when the text is not enough","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == needed ]]","action":"eshos-pilot set screen_pictures needed"},
  "setup.pilot.pictures.never": {"icon":"󰋩","label":"Never","description":"Text only","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == never ]]","action":"eshos-pilot set screen_pictures never"},
  "setup.pilot.cursor": {"icon":"󰇀","label":"Cursor Speed","description":"How fast Pilot's cursor moves to what it clicks","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.cursor.slow": {"icon":"󰇀","label":"Slow","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == slow ]]","action":"eshos-pilot set cursor_speed slow"},
  "setup.pilot.cursor.normal": {"icon":"󰇀","label":"Normal","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == normal ]]","action":"eshos-pilot set cursor_speed normal"},
  "setup.pilot.cursor.fast": {"icon":"󰇀","label":"Fast","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == fast ]]","action":"eshos-pilot set cursor_speed fast"},
  "setup.pilot.cursor.off": {"icon":"󰇀","label":"Hidden","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == off ]]","action":"eshos-pilot set cursor_speed off"},
  "setup.pilot.agents": {"icon":"󰌘","label":"Agents","aliases":["mcp"],"description":"Which agents can use Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-agents"},
  "setup.pilot.agents.all": {"icon":"󰐕","label":"Connect All","when":"eshos-cmd-present eshos-pilot","action":"if e=$(eshos-pilot connect all 2>&1); then eshos-notification-send 'Pilot' \"$e\"; else eshos-notification-send 'Could not connect every agent' \"$e\"; fi"},
  "setup.pilot.agents.other": {"icon":"󰋼","label":"Other Agents","description":"Copy what to add to them","when":"eshos-cmd-present eshos-pilot","action":"wl-copy 'eshos-pilot mcp'; eshos-notification-send 'Copied: eshos-pilot mcp' 'Add an MCP server that runs this command'"},
  "setup.pilot.test": {"icon":"󰐊","label":"Test Pilot","when":"eshos-cmd-present eshos-pilot","action":"e=$(eshos-pilot test 2>&1) || eshos-pilot status --json | grep -q '\"running\":true' || eshos-notification-send 'Pilot test failed' \"$e\""},
  "setup.pilot.bench": {"icon":"󰓅","label":"Speed Test","description":"Time how fast Pilot reads and answers","when":"eshos-cmd-present eshos-pilot","action":"eshos-launch-floating-terminal-with-presentation 'eshos-pilot bench'"},
  "setup.pilot.status": {"icon":"󰋼","label":"Status","when":"eshos-cmd-present eshos-pilot","action":"eshos-notification-send 'Pilot status' \"$(eshos-pilot status 2>&1)\""},
  "setup.pilot.restart": {"icon":"󰜉","label":"Restart Pilot","when":"eshos-cmd-present eshos-pilot","action":"if e=$(eshos-pilot restart 2>&1); then eshos-notification-send 'Pilot restarted'; else eshos-notification-send 'Could not restart Pilot' \"$e\"; fi"},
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
  "setup.security.glance": {"icon":"󰱻","label":"Set Up Face Unlock (Glance)","aliases":["face","glance","enable face unlock"],"when":"! grep -q pam_glance /etc/pam.d/sudo","action":"eshos-setup-security-glance"},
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
  "install.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-install"},
  "install.aur": {"icon":"󰣇","label":"AUR","action":"eshos-launch-on-notch eshos-pkg-aur-install"},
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
  "install.gaming": {"icon":"","label":"Gaming"},
  "install.gaming.steam": {"icon":"","label":"Steam","disabled":"eshos-pkg-present steam","action":"eshos-launch-floating-terminal-with-presentation eshos-install-gaming-steam"},
  "install.gaming.heroic": {"icon":"","label":"Heroic (Epic, GOG)","disabled":"eshos-pkg-present heroic-games-launcher-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install heroic-games-launcher-bin'"},
  "install.gaming.lutris": {"icon":"","label":"Lutris","disabled":"eshos-pkg-present lutris","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install lutris'"},
  "install.gaming.retroarch": {"icon":"","label":"RetroArch","disabled":"eshos-pkg-present retroarch","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install retroarch'"},
  "install.gaming.minecraft": {"icon":"","label":"Minecraft (Prism Launcher)","disabled":"eshos-pkg-present prismlauncher","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install prismlauncher'"},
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
  "install.ai.cli.e3code": {"icon":"","iconFont":"eshos","label":"E3 Code","disabled":"command -v e3code || [[ -x ~/.local/bin/e3code ]]","action":"xdg-terminal-exec --app-id=org.eshos.terminal --title=eshOS -e bash -c 'eshos-show-logo; curl -fsSL https://get.eshayat.com/e3code/scripts/install.sh | sh; eshos-show-done $?'"},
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
  "remove.security.glance": {"icon":"󰱻","label":"Turn Off Face Unlock (Glance)","aliases":["face","glance","disable face unlock"],"when":"grep -q pam_glance /etc/pam.d/sudo","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-security-glance --keep-enrollment'"},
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
  "trigger.recall": {"icon":"󰁯","label":"Restore Last Desktop","when":"eshos-desktop-recall enabled","action":"eshos-desktop-recall restore"},
  "trigger.agents": {"icon":"󰚩","label":"Agent Center","aliases":["agents","claude","codex","opencode","sessions"],"action":"eshos-shell guilhermerisu.island show agent-center"},
  "trigger.tailscale": {"icon":"󰌷","label":"Tailscale","aliases":["tailscale","tailnet","devices","vpn"],"action":"eshos-shell guilhermerisu.island show tailscale"},
  "trigger.taildrop": {"icon":"󰒊","label":"Taildrop","aliases":["taildrop","send files","receive files","tailscale files"],"action":"eshos-shell guilhermerisu.island show taildrop"},
  "remove.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","when":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove herdr-app-bin'"},
  "urls.add": {"icon":"+","label":"Add shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut add'"},
  "urls.remove": {"icon":"-","label":"Remove shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut remove'"},
  "urls.edit": {"icon":"󰄟","label":"Edit shortcuts file","action":"eshos-launch-editor ~/.config/eshos/url-shortcuts.json"}
}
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

# source: desktop/shell/addons/guilhermerisu.island/addons/agents/AgentsPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/agents/AgentsPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Shapes
import "../../components"

// Claude Code at work, as Apple's live activities: Clawd leading and the
// turn's time trailing, the clock between them; once the turn's done, a
// green check and "Done" in the time's place. `agents` is the AgentsAddon.
Item {
  id: pill
  required property var agents
  readonly property var host: agents.host
  readonly property var theme: host.theme
  readonly property color ink: codex ? "#92c5ff" : opencode ? "#ffffff" : "#d97757"
  readonly property color doneInk: pill.theme.system.green
  readonly property string phase: agents.live ? agents.live.state : ""
  readonly property bool done: phase === "done"
  readonly property bool codex: !!agents.live && agents.live.agent === "codex"  // eshos
  readonly property bool opencode: !!agents.live && agents.live.agent === "opencode"  // eshos
  readonly property string mood: ({ done: "done", asking: "wave", tool: "walk" })[phase] || "think"

  opacity: agents.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  // Clawd and the time come in from a blur in turn, as the other pills.
  PillReveal { id: reveal; theme: pill.theme; shown: pill.agents.pillShown }

  HoverHandler {
    enabled: pill.agents.pillShown
    onHoveredChanged: pill.agents.hovered = hovered
  }

  // The work going on, behind everything else. It keeps the size the pill
  // settles at and stretches with the island, so it's there all through the
  // island's animations instead of being redrawn at every step of them.
  property Item island: null
  property real settledWidth: 275
  Component.onCompleted: {
    var p = parent
    while (p && p.targetHeight === undefined) p = p.parent
    island = p
  }
  onWidthChanged: if (agents.pillShown && island && Math.abs(island.width - island.targetWidth) < 0.5) settledWidth = width
  AgentDots {
    width: pill.settledWidth
    height: pill.host.pillHeight
    transform: Scale { xScale: pill.width / pill.settledWidth; yScale: pill.height / Math.max(1, pill.host.pillHeight) }
    ink: pill.ink
    running: pill.agents.pillShown && !pill.done
    moving: pill.phase !== "asking"
  }

  // Clawd, walking while it takes a step, thinking between them, and
  // hopping once it's done. Whole pixels, so it stays crisp.
  AgentsMascot {
    anchors.left: parent.left
    anchors.leftMargin: 14
    y: Math.round((parent.height - height) / 2) + 1
    color: pill.ink
    visible: !pill.codex && !pill.opencode
    mood: pill.mood
    running: pill.agents.pillShown && !pill.codex && !pill.opencode
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  // Codex, in the same place and moods.
  CodexMascot {
    anchors.left: parent.left
    anchors.leftMargin: 14
    y: Math.round((parent.height - height) / 2)
    color: pill.ink
    visible: pill.codex
    mood: pill.mood
    running: pill.agents.pillShown && pill.codex
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  // And OpenCode.
  OpenCodeMascot {
    anchors.left: parent.left
    anchors.leftMargin: 20
    y: Math.round((parent.height - height) / 2)
    color: pill.ink
    visible: pill.opencode
    mood: pill.mood
    running: pill.agents.pillShown && pill.opencode
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  // The turn's time, as the other pills give theirs. Done, it gives way
  // to a green check filling in, then "Done" sliding in after it.
  Row {
    id: restRow
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    opacity: reveal.trailingIn
    PillPart { progress: reveal.trailingIn }
    // Folding away as the turn ends.
    Item {
      anchors.verticalCenter: parent.verticalCenter
      property real shown: pill.done ? 0 : 1
      Behavior on shown { MotionAnimation { theme: pill.theme; pace: "morph" } }
      width: restTime.implicitWidth * shown
      height: restTime.implicitHeight
      clip: true
      opacity: shown
      RollingText {
        theme: pill.theme
        id: restTime
        anchors.right: parent.right
        text: pill.agents.timeText(pill.agents.turnTime)
        color: "#ffffff"
        font.family: pill.theme.textFontFamily
        font.pixelSize: pill.theme.size.body
        font.weight: Font.DemiBold
        font.features: { "tnum": 1, "case": 1 }
        font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
      }
    }
    // Opening in the time's place.
    Item {
      id: doneLabel
      anchors.verticalCenter: parent.verticalCenter
      property real shown: pill.done ? 1 : 0
      Behavior on shown { MotionAnimation { theme: pill.theme; pace: "morph" } }
      width: doneContent.implicitWidth * shown
      height: doneContent.implicitHeight
      clip: true
      Row {
        id: doneContent
        anchors.right: parent.right
        spacing: 5
        // A filled green circle growing in, its tick drawing its two
        // strokes in turn, as SF Symbols' checkmark.circle.fill.
        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: 14
          height: 14
          radius: 7
          color: pill.doneInk
          scale: 0.4 + 0.6 * Math.min(1, doneTick.draw * 2)
          opacity: Math.min(1, doneTick.draw * 3)
          Shape {
            id: doneTick
            anchors.fill: parent
            property real draw: pill.done ? 1 : 0
            Behavior on draw {
              SequentialAnimation {
                PauseAnimation { duration: doneTick.draw > 0 ? 0 : pill.theme.contentRevealDelay + pill.theme.scaled(40) }
                MotionAnimation { theme: pill.theme; pace: "morph" }
              }
            }
            preferredRendererType: Shape.CurveRenderer
            Tick {
              strokeColor: doneTick.draw > 0.01 ? "#000000" : "transparent"
              strokeWidth: 1.8
              startX: 4
              startY: 7.3
              corner: Qt.point(6.2, 9.5)
              end: Qt.point(10.2, 4.7)
              draw: doneTick.draw
            }
          }
        }
        // "Done", sliding in from the right after the tick.
        Text {
          id: doneWord
          anchors.verticalCenter: parent.verticalCenter
          text: "Done"
          color: pill.doneInk
          property real shown: pill.done ? 1 : 0
          Behavior on shown {
            SequentialAnimation {
              PauseAnimation { duration: doneWord.shown > 0 ? 0 : pill.theme.contentRevealDelay + pill.theme.scaled(93) }
              MotionAnimation { theme: pill.theme; pace: "morph" }
            }
          }
          opacity: shown
          transform: Translate { x: 10 * (1 - doneWord.shown) }
          font.family: pill.theme.textFontFamily
          font.pixelSize: pill.theme.size.body
          font.weight: Font.DemiBold
          font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
        }
      }
    }
  }

  // A tick drawing itself in as `draw` runs 0 → 1: from the start down to
  // `corner`, then up to `end`, one stroke after the other.
  component Tick: ShapePath {
    id: tick
    fillColor: "transparent"
    capStyle: ShapePath.RoundCap
    joinStyle: ShapePath.RoundJoin
    property real draw: 1
    property point corner
    property point end
    readonly property real first: Math.min(1, draw * 2)
    readonly property real second: Math.max(0, draw * 2 - 1)
    PathLine { x: tick.startX + (tick.corner.x - tick.startX) * tick.first; y: tick.startY + (tick.corner.y - tick.startY) * tick.first }
    PathLine { x: tick.corner.x + (tick.end.x - tick.corner.x) * tick.second; y: tick.corner.y + (tick.end.y - tick.corner.y) * tick.second }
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

  // The voice while listening, light flowing through while it works.
  DotBackdrop {
    anchors.fill: parent
    host: pill.host
    rowHeight: pill.pilot.restHeight
    clock: false
    ink: pill.theme.accent
    mode: pill.compact ? "wave" : "fill"
    level: pill.pilot.voiceState === "listening" ? pill.pilot.level : 0
    running: pill.shown && (pill.compact || pill.working)
    strength: pill.compact ? 0.4 : 0.3
    opacity: pill.compact || pill.working ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }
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

# source: desktop/shell/addons/guilhermerisu.island/addons/tailscale/TailscaleAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/tailscale/TailscaleAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import ".."

// Tailscale devices as an island view (see TailscaleView): `show tailscale`.
Addon {
  id: tsAddon
  views: [{ name: "tailscale", width: 480, component: tsView },
          { name: "taildrop", width: 480, component: dropView }]
  Component {
    id: dropView
    TaildropView { addon: tsAddon }
  }
  // Keep receiving even if the island closes.
  readonly property bool receiving: receive.running
  property string result: ""
  function receiveFiles() {
    if (receive.running) return
    result = ""
    receive.running = true
  }
  Process {
    id: receive
    command: ["bash", "/usr/share/eshos/default/taildrop.sh", "get", "--verbose", "--conflict=rename", tsAddon.host.downloads.folder]
    stdout: StdioCollector { id: output; waitForEnd: true }
    stderr: StdioCollector { id: errors; waitForEnd: true }
    onExited: function(code) {
      var empty = /moved 0\/0 files/.test(output.text + errors.text)
      tsAddon.result = errors.text.includes("Taildrop authorization cancelled or denied.") ? "Authorization cancelled or denied"
        : code !== 0 ? "Couldn’t receive files. Check Tailscale."
        : empty ? "No files waiting" : "Saved to Downloads"
      if (tsAddon.host.view === "rest") tsAddon.host.showFeedback(tsAddon.result, 2600, "system")
    }
  }
  Component {
    id: tsView
    TailscaleView { host: tsAddon.host; active: tsAddon.host.view === "tailscale" }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/tailscale/TailscaleView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/tailscale/TailscaleView.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"
import "file:///usr/share/eshos/shell/plugins/panels/tailscale/Model.js" as Tailnet

// Your tailnet: every device with its name, IP, system and whether it is
// online. Enter or a click copies the device's IP, → copies its MagicDNS
// name. Type to filter by name, IP or system. Refreshes while open.
ListPicker {
  id: ts
  property bool taildrop: false
  property bool sharing: false
  placeholder: taildrop ? "Taildrop · Search your devices" : "Search devices · Ctrl+S send clipboard · Ctrl+G get"
  emptyText: statusError !== "" ? statusError : !loaded ? "Asking Tailscale…"
    : taildrop && !sharing ? "File sharing is off on this tailnet"
    : taildrop && !query ? "No eligible devices online" : "No devices match"
  rowHeight: 52
  visibleRows: 7
  items: rows
  onChosen: function(entry) { if (taildrop) sendFiles(entry); else copy(entry, false) }
  onKeyFilter: function(event) {
    if (taildrop) return
    if (event.modifiers === Qt.ControlModifier && selected && (event.key === Qt.Key_S || event.key === Qt.Key_G)) {
      event.accepted = true
      transfer(selected, event.key === Qt.Key_S ? "send" : "fetch")
      return
    }
    if (event.key === Qt.Key_Right && query === "" && selected) { copy(selected, true); event.accepted = true }
  }
  function sendFiles(entry) {
    if (!entry || !entry.canSend) return
    Quickshell.execDetached(["eshos-tailscale-send", entry.ip])
    host.view = "rest"
  }
  onActiveChanged: { if (active) refresh() }

  property var devices: []
  property bool loaded: false
  property string statusError: ""

  Timer { interval: 5000; repeat: true; running: ts.active; onTriggered: ts.refresh() }
  Process {
    id: statusProc
    command: ["tailscale", "status", "--json"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: ts.parse(text) }
    stderr: StdioCollector { id: statusErr; waitForEnd: true }
  }
  function refresh() { if (!statusProc.running) statusProc.running = true }

  function ago(iso) {
    var t = Date.parse(iso)
    if (!t || t < 86400000) return ""
    var s = Math.max(0, (Date.now() - t) / 1000)
    if (s < 90) return "just now"
    if (s < 5400) return Math.round(s / 60) + "m ago"
    if (s < 129600) return Math.round(s / 3600) + "h ago"
    return Math.round(s / 86400) + "d ago"
  }
  function parse(raw) {
    var data
    try { data = JSON.parse(raw) } catch (e) {
      statusError = String(statusErr.text || "").trim() || "Tailscale isn't running"
      devices = []; loaded = true; return
    }
    if (data.BackendState && data.BackendState !== "Running") {
      statusError = "Tailscale is " + String(data.BackendState).toLowerCase()
      devices = []; loaded = true; return
    }
    statusError = ""
    sharing = Tailnet.hasFileSharing(data.Self)
    var list = []
    function add(p, self) {
      var ips = p.TailscaleIPs || []
      var v4 = ips.filter(function(a) { return a.indexOf(":") < 0 })[0] || ips[0] || ""
      var dns = String(p.DNSName || "").replace(/\.$/, "")
      list.push({ name: String(p.HostName || dns), dns: dns, ip: v4, ips: ips, os: String(p.OS || ""),
        canSend: !self && !!v4 && !!p.Online && ts.sharing && Tailnet.isTaildropTarget(p, data.Self.UserID),
        online: !!p.Online || self, self: self, exit: !!p.ExitNode, seen: ago(p.LastSeen) })
    }
    if (data.Self) add(data.Self, true)
    var peers = data.Peer || {}
    Object.keys(peers).forEach(function(k) { add(peers[k], false) })
    list.sort(function(a, b) {
      if (a.self !== b.self) return a.self ? -1 : 1
      if (a.online !== b.online) return a.online ? -1 : 1
      return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
    })
    devices = list
    loaded = true
  }

  readonly property var rows: {
    var q = query.trim().toLowerCase()
    return devices.filter(function(d) {
      if (ts.taildrop && !d.canSend) return false
      return !q || (d.name + " " + d.dns + " " + d.ip + " " + d.os).toLowerCase().indexOf(q) >= 0
    }).map(function(d) {
      var detail = d.ip + "  ·  " + d.os + (d.self ? "  ·  this device" : d.online ? "" : (d.seen ? "  ·  seen " + d.seen : "  ·  offline"))
      if (d.exit) detail += "  ·  exit node"
      return { key: d.dns || d.name, label: d.name, detail: detail, online: d.online, ip: d.ip, dns: d.dns, self: d.self, canSend: d.canSend }
    })
  }

  Process { id: copier }
  property string transferResult: ""
  function transfer(row, mode) {
    if (!row.online || row.self || clip.running) return
    transferResult = mode === "send" ? "Clipboard sent to " : "Clipboard copied from "
    transferResult += row.label
    clip.command = ["eshos-universal-clipboard", mode, row.ip]
    clip.running = true
  }
  Process {
    id: clip
    onExited: function(code) {
      if (!ts.active) return
      ts.host.view = "rest"
      ts.host.showFeedback(code === 0 ? ts.transferResult : "Transfer failed · check SSH and clipboard", 2800, "system")
    }
  }
  function copy(row, name) {
    if (!row) return
    var value = name ? row.dns : row.ip
    if (!value) return
    copier.command = ["bash", "-c", "printf '%s' \"$1\" | wl-copy", "--", value]
    copier.startDetached()
    host.view = "rest"
    host.showFeedback("Copied " + value, 1800, "system")
  }

  row: Component {
    Item {
      id: tsRow
      property var entry: ({})
      property bool selected: false
      function clickAt(x, y) {
        if (!send.visible || x < send.x) return false
        ts.sendFiles(entry)
        return true
      }
      Text {
        id: send
        visible: !!tsRow.entry.canSend
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: "Send files…"
        color: tsRow.selected ? ts.host.theme.text : ts.host.theme.secondary
        font.family: ts.host.theme.textFontFamily
        font.pixelSize: ts.host.theme.size.callout
        font.weight: Font.Medium
      }
      Rectangle {
        id: dot
        anchors.left: parent.left
        anchors.leftMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 10; height: 10; radius: 5
        color: tsRow.entry.online ? "#34c759" : ts.host.theme.muted
        opacity: tsRow.entry.online ? 1 : 0.5
      }
      Column {
        anchors.left: dot.right
        anchors.leftMargin: 14
        anchors.right: parent.right
        anchors.rightMargin: send.visible ? send.width + 12 : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text {
          width: parent.width
          text: String(tsRow.entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: tsRow.entry.online ? ts.host.theme.text : ts.host.theme.muted
          font.family: ts.host.theme.textFontFamily
          font.pixelSize: ts.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          text: String(tsRow.entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: ts.host.theme.muted
          font.family: ts.host.theme.textFontFamily
          font.pixelSize: ts.host.theme.size.subheadline
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/terminal/ActivityView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/terminal/ActivityView.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"

// A command at work, and how it ended: what it's doing and how far along, and
// nothing else. Its output is only offered when it fails; the terminal itself
// comes out only when something has to be answered there.
Item {
  id: activity
  required property var view_
  readonly property var theme: view_.theme
  readonly property var terminal: view_.terminal
  readonly property bool done: terminal.finished
  readonly property bool failed: done && terminal.exitCode !== 0
  readonly property bool raw: terminal.showTerminal
  property bool details: false
  onFailedChanged: details = false

  implicitHeight: raw ? view_.roomy : status.height + (output.visible ? 12 + output.height : 0) + 12 + 32

  function takeFocus() { keys.forceActiveFocus() }
  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier)) { activity.terminal.stop(); event.accepted = true }
      else if (activity.done && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Escape)) {
        activity.terminal.close(); event.accepted = true
      } else if (event.key === Qt.Key_Escape) { activity.view_.host.view = "rest"; event.accepted = true }
    }
  }

  function sentence(text) { return text.charAt(0).toUpperCase() + text.slice(1) }

  Item {
    id: status
    visible: !activity.raw
    width: parent.width
    height: 52

    ActivityRing {
      id: badge
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      size: 44
      host: activity.view_.host
      working: !activity.done
      failed: activity.failed
    }
    Column {
      anchors.left: badge.right
      anchors.leftMargin: 14
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: 4
      Text {
        width: parent.width
        text: activity.failed ? "Something went wrong" : activity.done ? "All done"
          : activity.sentence(activity.terminal.step || "Working…")
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: activity.theme.text
        font.family: activity.theme.textFontFamily
        font.pixelSize: activity.theme.size.title3
        font.weight: Font.DemiBold
      }
      Text {
        width: parent.width
        visible: activity.done && !activity.failed && activity.terminal.title === "Update"
        text: "View changelog ↗"
        color: activity.theme.accent
        font.family: activity.theme.textFontFamily
        font.pixelSize: activity.theme.size.callout
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: Qt.openUrlExternally("https://eshos.eshayat.com/changelog")
        }
      }
      Text {
        width: parent.width
        visible: activity.failed
        text: "It ended with code " + activity.terminal.exitCode + "."
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: activity.theme.muted
        font.family: activity.theme.textFontFamily
        font.pixelSize: activity.theme.size.callout
      }
      // How far along; light running through while nothing says.
      DotField {
        width: parent.width
        height: 12
        visible: !activity.done
        ink: badge.tint
        value: activity.terminal.progress >= 0 ? activity.terminal.progress : -1
        running: visible && !activity.failed
        strength: 1
      }
    }
  }

  Rectangle {
    id: output
    visible: !activity.raw && activity.failed && activity.details
    anchors.top: status.bottom
    anchors.topMargin: 12
    width: parent.width
    height: Math.min(230, Math.max(40, text.implicitHeight + 24))
    radius: activity.theme.radii.card
    color: activity.theme.fill("quiet")
    border.width: 1
    border.color: activity.theme.hairline
    Flickable {
      id: scroll
      anchors.fill: parent
      anchors.margins: 12
      clip: true
      contentWidth: width
      contentHeight: text.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      // Follows the newest line.
      onContentHeightChanged: contentY = Math.max(0, contentHeight - height)
      onHeightChanged: contentY = Math.max(0, contentHeight - height)
      Text {
        id: text
        width: scroll.width
        text: activity.terminal.lines.length ? activity.terminal.lines.slice(-80).join("\n") : "Starting…"
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        color: activity.theme.muted
        font.family: "JetBrainsMono Nerd Font"
        font.pixelSize: activity.theme.size.subheadline
      }
    }
    OverlayScrollbar { flickable: scroll; parent: scroll; theme: activity.theme }
  }

  Row {
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    spacing: 8
    PanelButton {
      theme: activity.theme
      visible: activity.failed
      label: activity.details ? "Hide details" : "Details"
      onClicked: activity.details = !activity.details
    }
    PanelButton {
      theme: activity.theme
      visible: !activity.done
      label: "Stop"
      onClicked: activity.terminal.stop()
    }
    PanelButton {
      theme: activity.theme
      visible: activity.done
      primary: true
      label: "Done"
      onClicked: activity.terminal.close()
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/terminal/TerminalPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/terminal/TerminalPill.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"

// A command at work while the island shows something else (see
// TerminalAddon). The island keeps the clock in the middle, so this only draws
// the two ends, as its update pill does: the loading ring leading, and one
// short word or the percentage trailing. Click to go back.
Item {
  id: pill
  required property var terminal
  readonly property var theme: terminal.host.theme
  readonly property string title: terminal.title

  readonly property string word: terminal.finished ? (terminal.exitCode === 0 ? "Done" : "Failed")
    : terminal.request ? "Waiting"
    : terminal.progress >= 0 ? Math.round(terminal.progress * 100) + "%"
    : /remov|uninstall/i.test(title) ? "Removing"
    : /install/i.test(title) ? "Installing"
    : /updat/i.test(title) ? "Updating"
    : "Working"

  opacity: terminal.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  DotBackdrop {
    anchors.fill: parent
    host: pill.terminal.host
    ink: pill.theme.accent
    value: pill.terminal.finished ? 1 : pill.terminal.progress >= 0 ? pill.terminal.progress : -1
    running: pill.terminal.pillShown
    strength: 0.95
    trailing: 40
  }

  ActivityRing {
    anchors.left: parent.left
    anchors.leftMargin: (pill.terminal.host.pillHeight - height) / 2
    anchors.verticalCenter: parent.verticalCenter
    host: pill.terminal.host
    working: !pill.terminal.finished
    failed: pill.terminal.finished && pill.terminal.exitCode !== 0
    visible: pill.visible
  }

  Text {
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    text: pill.word
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.DemiBold
    font.features: { "tnum": 1 }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/timer/TimerPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/timer/TimerPill.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"

// The timer on the resting island while it's set, as iOS's live activity:
// its ring leading and the time left trailing, both dimmed while it's
// paused, the clock between them. `timer` is the TimerAddon.
Item {
  id: pill
  required property var timer
  readonly property var host: timer.host
  // Dims and brightens with a short fade on pause and resume.
  property color ink: timer.phase === "paused" ? timer.tintDim : timer.tint
  Behavior on ink { MotionColorAnimation { theme: pill.host.theme } }

  opacity: timer.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.host.theme; pace: "fade"; curve: "fade" } }

  PillReveal { id: reveal; theme: pill.host.theme; shown: pill.timer.pillShown }

  // The field drains as the time runs out.
  DotBackdrop {
    anchors.fill: parent
    host: pill.host
    ink: pill.ink
    mode: "countdown"
    value: pill.timer.progress
    running: pill.timer.pillShown && pill.timer.phase === "running"
    strength: 0.95
    trailing: 34
  }

  TimerRing {
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
    anchors.left: parent.left
    anchors.leftMargin: (pill.host.pillHeight - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    width: 20
    height: 20
    progress: pill.timer.progress
    color: pill.ink
    track: Qt.rgba(1, 159 / 255, 10 / 255, 0.25)
    thickness: 3
  }
  RollingText {
    theme: pill.host.theme
    opacity: reveal.trailingIn
    PillPart { progress: reveal.trailingIn }
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    text: pill.timer.timeText(pill.timer.remaining)
    color: pill.ink
    font.family: pill.host.theme.textFontFamily
    font.pixelSize: pill.host.theme.size.body
    font.weight: Font.Medium
    font.features: { "tnum": 1, "case": 1 }
    font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/timer/TimerView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/timer/TimerView.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"

// The timer view. Unset, play and cancel buttons, and after a "Timer"
// label, as the countdown has, how long it's set to ("5 min", each time it
// opens), turned a minute at a time like one of iOS's picker wheels:
// scrolled, dragged up or down, or with ↑/↓, the new length rolling in as on
// a drum. Play or Enter starts it and folds the island back to its pill;
// cancel closes the view. Once set, its controls (see TimerControls): Space
// pauses or resumes. Esc closes. `timer` is the TimerAddon.
Item {
  id: view
  required property var timer
  property bool active: false
  // In a control center zone: it doesn't take the keyboard, which stays with
  // the control center (Esc closes that), and starting leaves it open.
  property bool inZone: false
  readonly property var host: timer.host
  readonly property bool picking: timer.phase === "idle"
  readonly property int defaultMinutes: 5
  readonly property int maxMinutes: 24 * 60 - 1
  property int minutes: defaultMinutes

  implicitHeight: 52

  onActiveChanged: if (active) reset()
  onPickingChanged: if (active) reset()
  function reset() {
    minutes = defaultMinutes
    roller.stop()
    roller.roll = 0
    if (!inZone) Qt.callLater(function() { view.forceActiveFocus() })
  }
  Keys.onEscapePressed: host.view = "rest"
  Keys.onSpacePressed: if (timer.phase === "running" || timer.phase === "paused") timer.togglePause()
  Keys.onReturnPressed: if (picking) start()
  Keys.onEnterPressed: if (picking) start()
  Keys.onUpPressed: if (picking) turn(1)
  Keys.onDownPressed: if (picking) turn(-1)

  // Larger numbers enter from above, smaller ones from below.
  property string leaving: ""
  property int direction: 1
  function turn(by) {
    var next = Math.max(1, Math.min(maxMinutes, minutes + by))
    if (next === minutes) return
    leaving = timer.durationText(minutes * 60000)
    direction = by > 0 ? -1 : 1
    minutes = next
    roller.restart()
  }
  function start() {
    timer.start(minutes * 60000)
    if (!inZone) host.view = "rest"
  }

  component Fade: Item {
    property bool on: false
    anchors.fill: parent
    opacity: on ? 1 : 0
    visible: opacity > 0.01
    enabled: on
    Behavior on opacity { MotionAnimation { theme: view.host.theme; pace: "fade"; curve: "fade" } }
  }

  Fade {
    on: view.picking

    Rectangle {
      id: startButton
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: 52
      height: width
      radius: width / 2
      color: view.timer.tintWell
      scale: startMouse.pressed ? 0.92 : 1
      Behavior on scale { MotionAnimation { theme: view.host.theme; pace: startMouse.pressed ? "press" : "standard" } }
      Text {
        anchors.centerIn: parent
        text: "󰐊"
        color: view.timer.tint
        font.family: view.host.theme.fontFamily
        font.pixelSize: Math.round(parent.width * 0.7)
      }
      MouseArea {
        id: startMouse
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: view.start()
      }
    }

    // Beside it, one that closes the view without starting (none in a zone,
    // which isn't this view to close).
    Rectangle {
      id: cancelButton
      visible: !view.inZone
      anchors.left: startButton.right
      anchors.leftMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      width: 52
      height: width
      radius: width / 2
      color: "#48484a"
      scale: cancelMouse.pressed ? 0.92 : 1
      Behavior on scale { MotionAnimation { theme: view.host.theme; pace: cancelMouse.pressed ? "press" : "standard" } }
      Text {
        anchors.centerIn: parent
        text: "󰅖"
        color: "#ffffff"
        font.family: view.host.theme.fontFamily
        font.pixelSize: Math.round(parent.width * 0.7)
      }
      MouseArea {
        id: cancelMouse
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: view.host.view = "rest"
      }
    }

    // As in the running view, a small label on the length's baseline.
    Text {
      id: timerLabel
      anchors.right: well.left
      anchors.rightMargin: -2
      y: well.y + (drum.height - current.height) / 2 + current.baselineOffset - baselineOffset
      text: "Timer"
      color: view.timer.tint
      font.family: view.host.theme.textFontFamily
      font.letterSpacing: view.host.theme.tracking(view.host.theme.textFontFamily, Math.round(view.host.theme.px(46) * 0.4))
      font.features: { "tnum": 1 }
      font.pixelSize: Math.round(view.host.theme.px(46) * 0.4)
      font.weight: Font.Medium
    }

    // The length, on a faint well while hovered: the old one turning away
    // and fading as the new one comes in.
    Rectangle {
      id: well
      anchors.right: parent.right
      anchors.rightMargin: -10
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(current.implicitWidth, previous.implicitWidth * roller.roll) + 20
      height: 56
      radius: 14
      color: view.timer.tintWell
      opacity: wheelMouse.containsMouse || wheelMouse.pressed ? 0.4 : 0
      Behavior on opacity { MotionAnimation { theme: view.host.theme; pace: "fade"; curve: "fade" } }
    }
    Item {
      id: drum
      anchors.fill: well
      clip: true
      NumberAnimation {
        id: roller
        target: roller
        property real roll: 0
        property: "roll"
        from: 1
        to: 0
        duration: view.host.theme.motionDuration("expressive")
        easing.type: Easing.BezierSpline
        easing.bezierCurve: view.host.theme.motionCurve("settle")
      }
      component Face: Text {
        property real shift: 0
        // A long length ("23 h 59 min") shrinks to fit between the label
        // and the buttons.
        width: Math.min(implicitWidth, view.width - 2 * 52 - 12 - 16 - timerLabel.implicitWidth - 20)
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: 22
        anchors.right: parent.right
        anchors.rightMargin: 10
        y: (drum.height - height) / 2 + shift * drum.height * 0.8
        color: view.timer.tint
        font.family: view.host.theme.textFontFamily
        font.pixelSize: view.host.theme.px(46)
        font.weight: Font.Light
        font.features: { "tnum": 1, "case": 1 }
        font.letterSpacing: view.host.theme.tracking(view.host.theme.textFontFamily, view.host.theme.px(46))
        transform: Scale {
          origin.y: height / 2
          yScale: Math.max(0, 1 - Math.abs(shift) * 0.6)
        }
      }
      Face {
        id: previous
        visible: roller.roll > 0
        text: view.leaving
        shift: -view.direction * (1 - roller.roll)
        opacity: roller.roll
      }
      Face {
        id: current
        text: view.timer.durationText(view.minutes * 60000)
        shift: view.direction * roller.roll
        opacity: 1 - roller.roll * 0.8
      }
    }
    // A notch of the wheel (or a touchpad's worth of one), or a drag of a
    // row's height, is a minute.
    MouseArea {
      id: wheelMouse
      anchors.fill: well
      hoverEnabled: true
      cursorShape: Qt.SizeVerCursor
      property real held: 0
      property real lastY: 0
      onWheel: function(wheel) {
        held += wheel.angleDelta.y
        while (held >= 120) { view.turn(1); held -= 120 }
        while (held <= -120) { view.turn(-1); held += 120 }
      }
      onPressed: function(mouse) { lastY = mouse.y }
      onPositionChanged: function(mouse) {
        if (!pressed) return
        var rows = Math.trunc((mouse.y - lastY) / 18)
        if (rows === 0) return
        view.turn(rows)
        lastY += rows * 18
      }
    }
  }

  Fade {
    on: !view.picking
    TimerControls {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      timer: view.timer
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/DevicePill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/DevicePill.qml <<'ESHOS_FILE'
import QtQuick

// Device live activities. Battery and network are laid out like the clipboard
// pill on one line: the battery or network mark leading, what's happening in
// the middle, the level or status trailing. Bluetooth devices are laid out like iOS's AirPods activity: the
// device's picture, its status over its name, and a battery ring when the
// device reports one. Fed by Island.qml's showActivity():
//   { kind: "charging" | "lowBattery" | "bluetooth" | "network",
//     title, status, connected, battery (-1 when unknown), icon (BlueZ's),
//     wired (network only) }
IslandPill {
  id: pill
  readonly property var activity: host.activities.current || ({})
  readonly property bool isBattery: activity.kind === "charging" || activity.kind === "lowBattery"
  readonly property bool isDevice: activity.kind === "bluetooth"
  readonly property bool colorfulActivities: !!host.settings.colorfulLiveActivities
  readonly property color statusColor: activity.kind === "charging" && colorfulActivities ? pill.host.theme.system.green
    : activity.kind === "lowBattery" && colorfulActivities ? pill.host.theme.system.red
    : activity.connected ? host.theme.accent : Qt.rgba(1, 1, 1, 0.55)
  readonly property color connectedColor: colorfulActivities ? pill.host.theme.system.green : host.theme.accent
  readonly property color lowBatteryColor: colorfulActivities ? pill.host.theme.system.red : host.theme.accent
  // The leading glyph for the single-line kinds: Bluetooth's mark, or the
  // network's, on (solid) or off (slashed) and wired when it is.
  readonly property string leadingGlyph: activity.kind !== "network" ? "󰂯"
    : activity.wired ? "󰌗"
    : activity.connected ? "󰤨" : "󰤭"

  shown: host.activityPill
  pillWidth: isDevice ? 360 : 320
  pillHeight: isDevice ? 64 : host.pillHeight
  // To the device's own view: Bluetooth's, or Wi-Fi's.
  function clicked(mouse) {
    host.view = isDevice ? "bluetooth" : activity.kind === "network" && !activity.wired ? "wifi" : "controls"
  }

  PillReveal { id: reveal; theme: pill.host.theme; shown: pill.shown }

  DotBackdrop {
    anchors.fill: parent
    host: pill.host
    visible: pill.activity.kind === "charging"
    running: pill.shown && visible
    mode: "incoming"
    ink: pill.connectedColor
    strength: 0.8
  }

  // Leading: the battery, or the device's symbol, settling gently into place.
  Item {
    id: leading
    visible: !pill.isDevice
    anchors.left: parent.left
    anchors.leftMargin: (pill.host.pillHeight - (pill.isBattery ? 14 : height)) / 2
    anchors.verticalCenter: parent.verticalCenter
    width: pill.isBattery ? 30 : 26
    height: 26
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
    BatteryIcon {
      visible: pill.isBattery
      anchors.centerIn: parent
      width: 30
      height: 14
      level: pill.activity.battery || 0
      charging: pill.activity.kind === "charging"
      chargingColor: pill.colorfulActivities ? pill.host.theme.system.green : pill.host.theme.accent
      lowColor: pill.lowBatteryColor
      low: pill.activity.kind === "lowBattery"
    }
    Text {
      anchors.centerIn: parent
      visible: !pill.isBattery
      text: pill.leadingGlyph
      color: pill.activity.connected ? pill.connectedColor : Qt.rgba(1, 1, 1, 0.55)
      font.family: pill.host.theme.fontFamily
      font.pixelSize: pill.host.theme.px(19)
    }
  }

  // Middle: what it's about.
  Text {
    visible: !pill.isDevice
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 0.94 }
    anchors.left: leading.right
    anchors.leftMargin: 10
    anchors.right: trailing.left
    anchors.rightMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    text: pill.activity.title || ""
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.host.theme.text
    font.family: pill.host.theme.textFontFamily
    font.features: { "tnum": 1 }
    font.pixelSize: pill.host.theme.size.body
    font.weight: Font.Medium
    font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
  }

  // Trailing: the status (with a device's battery), a beat after the rest.
  Row {
    id: trailing
    PillPart { progress: reveal.trailingIn }
    visible: !pill.isDevice
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    spacing: 7
    opacity: reveal.trailingIn
    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: pill.activity.status || ""
      color: pill.statusColor
      font.family: pill.host.theme.textFontFamily
      font.pixelSize: pill.host.theme.size.body
      font.weight: Font.DemiBold
      font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
      font.features: { "tnum": 1 }
    }
    BatteryIcon {
      visible: !pill.isBattery && !!pill.activity.connected && (pill.activity.battery ?? -1) >= 0
      anchors.verticalCenter: parent.verticalCenter
      level: pill.activity.battery || 0
      chargingColor: pill.connectedColor
      lowColor: pill.lowBatteryColor
      low: (pill.activity.battery ?? 100) <= 20
    }
  }

  // ---------- Bluetooth, like iOS's AirPods activity ----------

  // BlueZ's device icon names to pictures.
  readonly property string deviceGlyph: {
    var icon = String(activity.icon || "")
    if (/headset|headphone/.test(icon)) return "󰋋"
    if (/speaker|audio-card/.test(icon)) return "󰓃"
    if (/keyboard/.test(icon)) return "󰌌"
    if (/mouse|tablet/.test(icon)) return "󰍽"
    if (/gaming|joystick/.test(icon)) return "󰊴"
    if (/phone/.test(icon)) return "󰏲"
    if (/computer/.test(icon)) return "󰇄"
    return "󰂯"
  }
  readonly property int deviceBattery: activity.connected && (activity.battery ?? -1) >= 0 ? activity.battery : -1
  readonly property color ringColor: deviceBattery >= 0 && deviceBattery <= 20 && pill.colorfulActivities ? pill.host.theme.system.red : pill.connectedColor

  Text {
    id: devicePicture
    visible: pill.isDevice
    anchors.left: parent.left
    anchors.leftMargin: (pill.pillHeight - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    text: pill.deviceGlyph
    color: pill.activity.connected ? "#ffffff" : Qt.rgba(1, 1, 1, 0.55)
    font.family: pill.host.theme.fontFamily
    font.pixelSize: pill.host.theme.px(32)
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }
  Column {
    visible: pill.isDevice
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 0.94 }
    anchors.left: devicePicture.right
    anchors.leftMargin: 16
    anchors.right: ring.left
    anchors.rightMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    spacing: 1
    Text {
      width: parent.width
      text: pill.activity.status || ""
      color: "#888888"
      font.family: pill.host.theme.textFontFamily
      font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
      font.features: { "tnum": 1 }
      font.pixelSize: pill.host.theme.size.body
      font.weight: Font.Medium
    }
    Text {
      width: parent.width
      text: pill.activity.title || ""
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: pill.host.theme.text
      font.family: pill.host.theme.textFontFamily
      font.features: { "tnum": 1 }
      font.pixelSize: pill.host.theme.size.title3
      font.weight: Font.Medium
      font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.title3)
    }
  }
  // Battery ring: a dim track, the level around it, the percentage inside.
  // Some devices only report their battery a moment after connecting, so the
  // ring opens its slot and fades in rather than shoving the name aside.
  Item {
    id: ring
    visible: pill.isDevice
    readonly property bool reporting: pill.deviceBattery >= 0
    property real present: reporting ? 1 : 0
    Behavior on present { MotionAnimation { theme: pill.host.theme; pace: ring.reporting ? "fade" : "exit"; curve: "fade" } }
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    width: reporting ? 42 : 0
    Behavior on width { MotionAnimation { theme: pill.host.theme; pace: "standard" } }
    height: 42
    opacity: present * reveal.trailingIn
    PillPart { progress: reveal.trailingIn }
    // Drawn at full size against the right edge while the slot opens.
    Item {
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: 42
      height: 42
      Canvas {
        id: ringCanvas
        anchors.fill: parent
        onPaint: {
          var ctx = getContext("2d")
          ctx.reset()
          var r = width / 2 - 2.5, c = pill.ringColor
          ctx.lineWidth = 3.5
          ctx.lineCap = "round"
          ctx.strokeStyle = Qt.rgba(c.r, c.g, c.b, 0.28)
          ctx.beginPath()
          ctx.arc(width / 2, height / 2, r, 0, Math.PI * 2)
          ctx.stroke()
          var level = Math.max(0, Math.min(100, pill.deviceBattery)) / 100
          if (level <= 0) return
          ctx.strokeStyle = c
          ctx.beginPath()
          ctx.arc(width / 2, height / 2, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * level)
          ctx.stroke()
        }
        Connections {
          target: pill
          function onDeviceBatteryChanged() { ringCanvas.requestPaint() }
          function onRingColorChanged() { ringCanvas.requestPaint() }
        }
      }
      Text {
        anchors.centerIn: parent
        text: ring.reporting ? pill.deviceBattery : ""
        color: pill.ringColor
        font.family: pill.host.theme.textFontFamily
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
        font.pixelSize: pill.host.theme.size.body
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/DownloadPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/DownloadPill.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell

// Download live activity, as iOS's, fed by DownloadTracker.qml (browser
// downloads) and PackageUpdateTracker.qml (system updates). While running:
// an arrow in a ring left of the clock, filling as it goes (spinning when
// the size is unknown), and the time left, speed or phase on the right.
// When done, it opens straight into a card: the file's icon, its name over
// its size and folder, and an outlined check, each coming in from a blur in
// turn.
IslandPill {
  id: pill
  readonly property var tracker: host.downloads
  // Package updates share this pill; file downloads take precedence.
  readonly property var packages: host.packages
  readonly property bool files: tracker.localTransfer && !tracker.active && !done
  readonly property bool sending: tracker.sending && !tracker.active && !files && !done
  readonly property bool packageMode: !files && !sending && !tracker.active && tracker.finishedName === ""
  readonly property real fraction: files ? tracker.fileProgress : tracker.active ? tracker.progress : -1
  readonly property bool downloading: host.downloadActive
  readonly property bool done: host.downloadDone
  readonly property color activityAccent: host.settings.colorfulLiveActivities ? pill.host.theme.system.green : host.theme.accent

  shown: host.downloadPill
  pillWidth: done ? 380 : tracker.active ? 240 : 280
  pillHeight: done ? 76 : host.pillHeight
  keepsClock: !done
  // The finished file, or while downloading either side, opens it (or its
  // folder); a successful eshOS update opens the changelog.
  function clicked(mouse) {
    if (files) Quickshell.execDetached(["nautilus"])
    else if (sending) host.view = host.addons.root("tailscale") ? "taildrop" : "controls"
    else if (done || mouse.x < 56 || mouse.x > width - 90) host.openDownloads()
    else host.view = "controls"
  }

  function formatBytes(n) {
    if (n >= 1073741824) return (n / 1073741824).toFixed(2) + " GB"
    if (n >= 1048576) return (n / 1048576).toFixed(1) + " MB"
    if (n >= 1024) return Math.round(n / 1024) + " KB"
    return Math.round(n) + " B"
  }
  function formatTimeLeft(s) {
    if (s < 60) return Math.max(1, Math.ceil(s)) + " sec"
    if (s < 3600) return Math.ceil(s / 60) + " min"
    return Math.ceil(s / 3600) + " hr"
  }
  function folderName(path) {
    var parts = String(path || "").split("/").filter(function(p) { return p !== "" })
    return parts.length ? parts[parts.length - 1] : ""
  }

  // ---------- Downloading ----------

  DotBackdrop {
    anchors.fill: parent
    host: pill.host
    ink: pill.activityAccent
    mode: pill.packageMode ? "fill" : pill.sending || pill.files ? "outgoing" : "incoming"
    value: pill.fraction
    running: pill.downloading
    trailing: 40
    opacity: pill.downloading ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: pill.host.theme; pace: "fade"; curve: "fade" } }
  }

  Item {
    anchors.fill: parent
    opacity: pill.downloading ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: pill.host.theme; pace: "fade"; curve: "fade" } }

    // A still arrow inside a ring that fills with the progress, or spins
    // when there's no size to measure against.
    Item {
      id: badge
      anchors.left: parent.left
      anchors.leftMargin: (pill.host.pillHeight - height) / 2
      anchors.verticalCenter: parent.verticalCenter
      width: 24; height: 24
      readonly property bool measured: pill.fraction >= 0
      property real sweep: measured ? Math.max(0.03, pill.fraction) : 0.7
      Behavior on sweep { MotionAnimation { theme: pill.host.theme; pace: "expressive" } }
      onSweepChanged: progressArc.requestPaint()
      Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: 2.5
        border.color: pill.host.theme.withAlpha(pill.activityAccent, 0.25)
      }
      Canvas {
        id: progressArc
        anchors.fill: parent
        onPaint: {
          var ctx = getContext("2d")
          ctx.reset()
          ctx.strokeStyle = pill.activityAccent
          ctx.lineWidth = 2.5
          ctx.lineCap = "round"
          ctx.beginPath()
          ctx.arc(width / 2, height / 2, width / 2 - 1.25, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * badge.sweep)
          ctx.stroke()
        }
        Connections {
          target: pill
          function onActivityAccentChanged() { progressArc.requestPaint() }
        }
        AmbientRotation {
          target: progressArc
          running: pill.downloading && !badge.measured && pill.visible
          // Once there's a size, carry on round to 12 o'clock rather than
          // snapping back there.
          onRunningChanged: {
            if (running) unwind.stop()
            else if (pill.visible) unwind.start()
            else progressArc.rotation = 0
          }
        }
        MotionAnimation {
          id: unwind
          target: progressArc
          property: "rotation"
          to: 360
          theme: pill.host.theme
          pace: "standard"
          onFinished: progressArc.rotation = 0
        }
      }
      Text {
        anchors.centerIn: parent
        text: pill.files ? "󰉋" : pill.packageMode ? "󰏗" : "󰁅"
        rotation: pill.sending ? 180 : 0
        color: pill.activityAccent
        font.family: pill.host.theme.fontFamily
        font.pixelSize: pill.host.theme.px(13)
        font.weight: Font.Bold
      }
    }

    Row {
      anchors.right: parent.right
      anchors.rightMargin: 16
      anchors.verticalCenter: parent.verticalCenter
      spacing: 5
      Text {
        visible: !pill.packageMode && pill.tracker.items.length > 1
        text: pill.tracker.items.length
        color: Qt.rgba(1, 1, 1, 0.5)
        font.family: pill.host.theme.textFontFamily
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
        font.pixelSize: pill.host.theme.size.body
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
      }
      Text {
        text: pill.files ? (pill.fraction >= 0 ? Math.round(pill.fraction * 100) + "%"
          : pill.tracker.fileJobs > 1 ? pill.tracker.fileJobs + " jobs" : "Files")
          : pill.sending ? "Sending" : pill.packageMode ? pill.packages.status
          : pill.tracker.timeLeft >= 0 ? pill.formatTimeLeft(pill.tracker.timeLeft)
          : pill.tracker.awaitingSize || pill.tracker.bytes === 0 ? "0 sec"
          : pill.tracker.speed > 0 ? pill.formatBytes(pill.tracker.speed) + "/s"
          : pill.formatBytes(pill.tracker.bytes)
        textFormat: Text.PlainText
        color: pill.host.theme.text
        font.family: pill.host.theme.textFontFamily
        font.pixelSize: pill.host.theme.size.body
        font.weight: Font.DemiBold
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
        font.features: { "tnum": 1 }
      }
    }
  }

  // ---------- Finished ----------

  PillReveal { id: reveal; theme: pill.host.theme; shown: pill.done }

  Item {
    anchors.fill: parent
    opacity: pill.done ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: pill.host.theme; pace: "fade"; curve: "fade" } }

    // The file type's icon on a faint tile, as Finder's.
    Rectangle {
      id: fileTile
      anchors.left: parent.left
      anchors.leftMargin: 14
      anchors.verticalCenter: parent.verticalCenter
      width: 46; height: 46; radius: pill.host.theme.radii.large
      color: Qt.rgba(1, 1, 1, 0.06)
      border.width: 1
      border.color: Qt.rgba(1, 1, 1, 0.08)
      opacity: reveal.leadingIn
      PillPart { progress: reveal.leadingIn }
      readonly property string iconSource: pill.packageMode ? ""
        : Quickshell.iconPath(pill.tracker.finishedIcon || "text-x-generic", "text-x-generic")
      Image {
        anchors.centerIn: parent
        visible: !pill.packageMode && status === Image.Ready
        source: fileTile.iconSource
        sourceSize: Qt.size(34, 34)
        width: 34; height: 34
        asynchronous: true
      }
      Text {
        anchors.centerIn: parent
        visible: pill.packageMode
        text: "󰏗"
        color: pill.host.theme.text
        font.family: pill.host.theme.fontFamily
        font.pixelSize: pill.host.theme.px(22)
      }
    }
    Column {
      id: details
      anchors.left: fileTile.right
      anchors.leftMargin: 14
      anchors.right: bigCheck.left
      anchors.rightMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      spacing: 2
      opacity: reveal.middleIn
      PillPart { progress: reveal.middleIn; scaleFrom: 1 }
      Text {
        width: parent.width
        text: pill.packageMode ? pill.packages.finishedTitle : pill.tracker.finishedName
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
        color: pill.host.theme.text
        font.family: pill.host.theme.textFontFamily
        font.features: { "tnum": 1 }
        font.pixelSize: pill.host.theme.size.title3
        font.weight: Font.DemiBold
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.title3)
      }
      Text {
        width: parent.width
        text: pill.packageMode ? pill.packages.finishedDetail
          : (pill.tracker.finishedBytes > 0 ? pill.formatBytes(pill.tracker.finishedBytes) + " · " : "")
            + pill.folderName(pill.tracker.folder)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: pill.packageMode && pill.packages.showChangelog ? pill.host.theme.accent : Qt.rgba(1, 1, 1, 0.55)
        font.family: pill.host.theme.textFontFamily
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.callout)
        font.features: { "tnum": 1 }
        font.pixelSize: pill.host.theme.size.callout
      }
    }
    // Outlined, its tick drawn in once it's there; the whole pill opens the
    // file.
    CheckCircle {
      id: bigCheck
      anchors.right: parent.right
      anchors.rightMargin: Math.max(0, (parent.height - height) / 2)
      anchors.verticalCenter: parent.verticalCenter
      width: 32; height: 32
      ink: "#ffffff"
      lineWidth: 2.2
      drawn: reveal.trailingIn
      opacity: Math.min(1, reveal.trailingIn * 2)
      PillPart { progress: reveal.trailingIn; scaleFrom: 1 }
    }
  }

  // A thin ring with a tick in it; `drawn` (0 to 1) draws the tick in.
  component CheckCircle: Canvas {
    id: check
    property color ink: "#ffffff"
    property real lineWidth: 1.6
    property real drawn: 1
    onInkChanged: requestPaint()
    onDrawnChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      ctx.strokeStyle = ink
      ctx.lineWidth = lineWidth
      ctx.lineCap = "round"
      ctx.lineJoin = "round"
      var r = width / 2 - lineWidth / 2
      ctx.beginPath()
      ctx.arc(width / 2, height / 2, r, 0, Math.PI * 2)
      ctx.stroke()
      // The tick: a short stroke down, then a long one up, drawn in order.
      var a = [width * 0.3, height * 0.52], b = [width * 0.44, height * 0.66], c = [width * 0.7, height * 0.36]
      var first = Math.hypot(b[0] - a[0], b[1] - a[1]), second = Math.hypot(c[0] - b[0], c[1] - b[1])
      var length = (first + second) * Math.max(0, Math.min(1, drawn))
      if (length <= 0) return
      ctx.beginPath()
      ctx.moveTo(a[0], a[1])
      if (length <= first) {
        var t = length / first
        ctx.lineTo(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
      } else {
        var u = (length - first) / second
        ctx.lineTo(b[0], b[1])
        ctx.lineTo(b[0] + (c[0] - b[0]) * u, b[1] + (c[1] - b[1]) * u)
      }
      ctx.stroke()
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/OsdPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/OsdPill.qml <<'ESHOS_FILE'
import QtQuick

// The island's take on eshOS's on-screen display: an icon with either a
// progress bar and its reading, or a message. Fed by `host.showOsd` — the
// `osd` IPC target and the backlight watch in OsdBridge — so the stock OSD
// plugin can stay off and nothing pops up twice.
IslandPill {
  id: osd
  shown: host.osdPill
  pillWidth: host.osdProgress ? 240 : host.osdMessage.length > 26 ? 340 : 280
  function clicked(mouse) { host.dismissFeedback() }

  readonly property real level: host.osdMaxValue > 0
    ? Math.max(0, Math.min(1, host.osdValue / host.osdMaxValue)) : 0
  // Glides between steps, as the volume bar's.
  property real shownLevel: level
  Behavior on shownLevel { MotionAnimation { theme: osd.host.theme; pace: "standard" } }

  // The icon, then the bar or message, then the reading come in from a blur
  // in turn, as the other pills.
  PillReveal { id: reveal; theme: osd.host.theme; shown: osd.shown }

  Text {
    id: glyph
    anchors.left: parent.left
    anchors.leftMargin: (osd.host.pillHeight - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    width: 24
    horizontalAlignment: Text.AlignHCenter
    text: osd.host.osdIcon
    color: osd.host.theme.text
    font.family: osd.host.theme.fontFamily
    font.pixelSize: osd.host.theme.px(21)
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }
  }

  DotField {
    id: track
    visible: osd.host.osdProgress
    anchors.left: glyph.right
    anchors.leftMargin: 12
    anchors.right: reading.left
    anchors.rightMargin: 14
    anchors.verticalCenter: parent.verticalCenter
    height: 14
    mode: "level"
    running: false
    value: osd.shownLevel
    ink: osd.host.theme.accent
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 0.94 }
  }

  Text {
    id: reading
    visible: osd.host.osdProgress
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    width: Math.max(36, implicitWidth)
    horizontalAlignment: Text.AlignRight
    text: osd.host.osdMessage
    color: osd.host.theme.text
    font.family: osd.host.theme.textFontFamily
    font.letterSpacing: osd.host.theme.tracking(osd.host.theme.textFontFamily, osd.host.theme.size.callout)
    font.pixelSize: osd.host.theme.size.callout
    font.weight: Font.DemiBold
    font.features: { "tnum": 1 }
    opacity: reveal.trailingIn
    PillPart { progress: reveal.trailingIn }
  }

  Text {
    visible: !osd.host.osdProgress
    anchors.left: glyph.right
    anchors.leftMargin: 12
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    text: osd.host.osdMessage
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: osd.host.theme.text
    font.family: osd.host.theme.textFontFamily
    font.letterSpacing: osd.host.theme.tracking(osd.host.theme.textFontFamily, osd.host.theme.size.body)
    font.features: { "tnum": 1 }
    font.pixelSize: osd.host.theme.size.body
    font.weight: Font.Medium
    opacity: reveal.middleIn
    transformOrigin: Item.Left
    PillPart { progress: reveal.middleIn; scaleFrom: 0.94 }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/RecordingPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/RecordingPill.qml <<'ESHOS_FILE'
import QtQuick

// Screen recording live activity, fed by ScreenRecorder.qml: a pulsing red
// dot left of the clock and the time recorded on the right, then "Saving…"
// while eshOS finishes the video. Clicking it stops the recording.
IslandPill {
  id: pill
  readonly property var recorder: host.recorder
  readonly property color ink: host.settings.colorfulLiveActivities ? pill.host.theme.system.red : host.theme.accent
  shown: host.recordingPill
  pillWidth: 240
  keepsClock: true
  function clicked(mouse) { recorder.stop() }

  PillReveal { id: reveal; theme: pill.host.theme; shown: pill.shown }

  DotBackdrop {
    anchors.fill: parent
    host: pill.host
    ink: pill.host.theme.system.red
    running: pill.shown && pill.recorder.recording
    strength: 0.9
    trailing: 38
  }

  Rectangle {
    id: dot
    PillPart { progress: reveal.leadingIn }
    anchors.left: parent.left
    anchors.leftMargin: (pill.host.pillHeight - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    width: 12; height: 12; radius: 6
    color: pill.ink
    property real pulse: 1
    opacity: (pill.recorder.recording ? pulse : 0.35) * reveal.leadingIn
    SequentialAnimation on pulse {
      running: pill.shown && pill.recorder.recording
      // Stops with the pill rather than finishing its swing (up to 1.4 s on).
      loops: Animation.Infinite
      NumberAnimation { to: 0.35; duration: pill.host.theme.scaled(467); easing.type: Easing.InOutSine }
      NumberAnimation { to: 1; duration: pill.host.theme.scaled(467); easing.type: Easing.InOutSine }
    }
  }
  RollingText {
    theme: pill.host.theme
    opacity: reveal.trailingIn
    PillPart { progress: reveal.trailingIn }
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    text: pill.recorder.recording ? pill.recorder.timeText(pill.recorder.elapsed) : "Saving…"
    color: pill.ink
    font.family: pill.host.theme.textFontFamily
    font.pixelSize: pill.host.theme.size.body
    font.weight: Font.Medium
    font.features: { "tnum": 1, "case": 1 }
    font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/SoundWave.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/SoundWave.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

// "Now playing" as columns of dots that move with what the speakers play.
// Shared by the media pill and the player view. ~30 redraws a second.
Canvas {
  id: wave
  property color color: "white"
  property bool playing: false
  property int bars: 5
  property real barWidth: 3
  property real maxHeight: 18

  width: (bars * 2 - 1) * barWidth + barWidth
  height: maxHeight
  implicitWidth: width
  implicitHeight: height
  Layout.preferredWidth: width
  Layout.preferredHeight: maxHeight

  property var levels: []
  property var targets: []
  property real time: 0
  property bool settling: true
  onPlayingChanged: settling = true
  onColorChanged: requestPaint()
  onAvailableChanged: requestPaint()

  PwNodePeakMonitor {
    id: meter
    node: Pipewire.defaultAudioSink
    enabled: wave.playing && wave.visible
  }

  Timer {
    interval: 33
    repeat: true
    running: wave.visible && (wave.playing || wave.settling)
    onTriggered: {
      wave.time += interval / 1000
      var loud = wave.playing ? Math.sqrt(Math.max(0, Math.min(1, meter.peak))) : 0
      var moving = false, next = []
      for (var i = 0; i < wave.bars; i++) {
        var old = wave.levels[i] || 0
        // Each column takes its own share of the loudness; the middle ones more.
        var middle = (wave.bars - 1) / 2
        var reach = 1 - Math.abs(i - middle) / (middle + 1) * 0.45
        var share = 0.55 + 0.45 * Math.sin(wave.time * (7 + i * 1.9) + i * 2.3)
        var target = loud * reach * share
        var level = old + (target - old) * (target > old ? 0.6 : 0.2)
        if (level > 0.005) moving = true
        next.push(level)
      }
      wave.levels = next
      wave.settling = moving
      wave.requestPaint()
    }
  }

  onPaint: {
    var c = getContext("2d")
    c.reset()
    c.fillStyle = color
    var pitch = barWidth * 1.25, rows = Math.max(3, Math.floor(height / pitch))
    if (rows % 2 === 0) rows -= 1
    var mid = (rows - 1) / 2, y0 = height / 2 - mid * pitch
    for (var i = 0; i < bars; i++) {
      var reach = (levels[i] || 0) * mid
      for (var j = 0; j < rows; j++) {
        var away = Math.abs(j - mid)
        var lit = Math.max(0, Math.min(1, reach - away + 1))
        c.globalAlpha = 0.16 + 0.84 * lit
        c.beginPath()
        c.arc(barWidth / 2 + i * barWidth * 2, y0 + j * pitch, barWidth * (0.42 + 0.12 * lit), 0, Math.PI * 2)
        c.fill()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/VolumeLevel.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/VolumeLevel.qml <<'ESHOS_FILE'
import QtQuick

// Shared by the live HUD and its static settings preview.
Item {
  id: volume
  required property var theme
  property real level: 0
  property bool muted: false
  // Overrides the speaker glyph (the brightness preview uses the display one).
  property string icon: ""
  property bool animateLevel: true
  readonly property real effectiveLevel: muted ? 0 : Math.max(0, Math.min(1, level))
  property real shownLevel: effectiveLevel
  Behavior on shownLevel {
    enabled: volume.animateLevel
    MotionAnimation { theme: volume.theme; pace: "standard" }
  }

  Text {
    id: speaker
    anchors.left: parent.left
    anchors.leftMargin: 14
    anchors.verticalCenter: parent.verticalCenter
    width: 24
    horizontalAlignment: Text.AlignHCenter
    text: volume.icon !== "" ? volume.icon
      : volume.effectiveLevel <= 0 ? "󰖁" : volume.effectiveLevel < 0.34 ? "󰕿" : volume.effectiveLevel < 0.67 ? "󰖀" : "󰕾"
    color: volume.theme.text
    font.family: volume.theme.fontFamily
    font.pixelSize: volume.theme.px(21)
  }

  DotField {
    id: track
    anchors.left: speaker.right
    anchors.leftMargin: 12
    anchors.right: percentage.left
    anchors.rightMargin: 14
    anchors.verticalCenter: parent.verticalCenter
    height: 14
    mode: "level"
    running: false
    value: volume.shownLevel
    ink: volume.theme.accent
  }

  RollingText {
    theme: volume.theme
    id: percentage
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    width: 36
    text: Math.round(volume.effectiveLevel * 100) + "%"
    color: volume.theme.text
    font.family: volume.theme.textFontFamily
    font.letterSpacing: volume.theme.tracking(volume.theme.textFontFamily, volume.theme.size.callout)
    font.pixelSize: volume.theme.size.callout
    font.weight: Font.DemiBold
    font.features: { "tnum": 1 }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/services/DownloadTracker.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/services/DownloadTracker.qml <<'ESHOS_FILE'
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io

// Downloads in progress, for the download live activity. Browsers (and
// yt-dlp) write to a temporary file (.part, .crdownload) in the Downloads
// folder and rename it when it's done. Firefox-based browsers (Zen, Firefox,
// LibreWolf) also list their downloads in progress, with the final name and
// size, in the profile's downloads.json, which gives progress and time left;
// for the rest this reports bytes so far and speed. The folder is only polled
// while something is downloading.
Item {
  id: tracker
  property bool enabled: true
  property int fileJobs: 0
  property real fileProgress: -1
  readonly property bool localTransfer: enabled && fileJobs > 0
  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/eshos-files.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var state
      try { state = JSON.parse(text()) } catch (e) { return }
      if (Math.abs(Date.now() - state.at) > 3000) return
      tracker.fileProgress = state.percent / 100
      tracker.fileJobs = state.jobs
      if (state.jobs) expiry.restart()
      else expiry.stop()
    }
  }
  Timer {
    id: expiry
    interval: 3000
    onTriggered: tracker.fileJobs = 0
  }
  readonly property bool sending: enabled && sends.count > 0
  FolderListModel {
    id: sends
    folder: "file://" + Quickshell.env("XDG_RUNTIME_DIR")
    nameFilters: ["eshos-sending.*"]
    showDirs: false
  }
  property string folder: Quickshell.env("HOME") + "/Downloads"

  // [{ name, part, bytes, speed, total }] for each download in progress
  // (total 0 when unknown).
  property var items: []
  // Also while a file that just vanished is checked under its final name,
  // so the pill doesn't blink before the finished card.
  readonly property bool active: enabled && (items.length > 0 || pendingFinals.length > 0)
  readonly property real speed: items.reduce(function(sum, d) { return sum + d.speed }, 0)
  readonly property real bytes: items.reduce(function(sum, d) { return sum + d.bytes }, 0)
  readonly property bool sized: items.length > 0 && items.every(function(d) { return d.total > 0 })
  // 0 to 1, or -1 when a size is unknown.
  readonly property real progress: sized
    ? Math.min(1, bytes / items.reduce(function(sum, d) { return sum + d.total }, 0)) : -1
  // Seconds, or -1 when unknown.
  readonly property real timeLeft: sized && speed > 0
    ? items.reduce(function(sum, d) { return sum + Math.max(0, d.total - d.bytes) }, 0) / speed : -1
  // True in a download's first seconds while its size may still come:
  // Firefox writes downloads.json a moment after a download starts.
  property bool awaitingSize: false
  // The download that just finished, for a few seconds.
  property string finishedName: ""
  property real finishedBytes: 0
  readonly property string finishedPath: finishedName ? folder + "/" + finishedName : ""
  // Its type's icon name (application/zip → application-zip).
  property string finishedIcon: ""
  onFinishedPathChanged: {
    finishedIcon = ""
    if (!finishedPath) return
    mimeQuery.command = ["xdg-mime", "query", "filetype", finishedPath]
    mimeQuery.running = true
  }
  Process {
    id: mimeQuery
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: tracker.finishedIcon = String(text || "").trim().replace("/", "-")
    }
  }

  property var previous: ({})
  property var lastBytes: ({})
  property var pendingFinals: []
  // Each temporary file's final name and size, from downloads.json, kept
  // after the browser drops it from there: { part: { name, total } }.
  property var known: ({})

  Process {
    running: true
    command: ["xdg-user-dir", "DOWNLOAD"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: { var dir = String(text || "").trim(); if (dir) tracker.folder = dir }
    }
  }

  FolderListModel {
    id: partials
    folder: "file://" + tracker.folder
    nameFilters: ["*.part", "*.crdownload"]
    showDirs: false
    showHidden: true
    onCountChanged: if (tracker.enabled) tracker.poll()
  }

  Timer {
    interval: 1000
    repeat: true
    running: tracker.enabled && (partials.count > 0 || tracker.pendingFinals.length > 0 || tracker.items.length > 0)
    onTriggered: tracker.poll()
  }

  // Lists each temporary file with its size ("P"), and which of the files
  // that just disappeared now exist under their final name ("D"), and each
  // Firefox-based profile's downloads.json ("J").
  Process {
    id: scan
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: tracker.apply(String(text || ""))
    }
  }
  function poll() {
    if (scan.running) return
    scan.command = ["sh", "-c",
      'cd "$1" || exit 0; shift; '
      + 'for f in *.part *.crdownload; do [ -f "$f" ] && printf "P\\t%s\\t%s\\n" "$(stat -c %s -- "$f")" "$f"; done; '
      + 'for f; do [ -s "$f" ] && printf "D\\t%s\\n" "$f"; done; '
      + 'for j in "$HOME"/.config/zen/*/downloads.json "$HOME"/.zen/*/downloads.json '
      + '"$HOME"/.mozilla/firefox/*/downloads.json "$HOME"/.config/mozilla/firefox/*/downloads.json '
      + '"$HOME"/.librewolf/*/downloads.json; do [ -f "$j" ] && printf "J\\t%s\\n" "$(tr -d "\\n" < "$j")"; done',
      "sh", folder].concat(pendingFinals)
    scan.running = true
  }

  function finalName(part) {
    return known[part] ? known[part].name : part.replace(/\.(part|crdownload)$/, "")
  }
  function baseName(path) { return String(path || "").replace(/^.*\//, "") }
  function learn(json) {
    var list = []
    try { list = JSON.parse(json).list || [] } catch (e) { return }
    list.forEach(function(d) {
      var t = d.target || {}
      if (!t.partFilePath || !t.path || t.partFilePath.replace(/\/[^/]*$/, "") !== folder) return
      known[baseName(t.partFilePath)] = { name: baseName(t.path), total: Number(d.totalBytes) || 0 }
    })
  }

  function apply(output) {
    var now = Date.now()
    var current = {}, rows = [], done = [], waiting = false
    output.split("\n").forEach(function(line) {
      var cols = line.split("\t")
      if (cols[0] === "P" && cols.length >= 3) current[cols.slice(2).join("\t")] = Number(cols[1]) || 0
      else if (cols[0] === "D" && cols.length >= 2) done.push(cols.slice(1).join("\t"))
      else if (cols[0] === "J" && cols.length >= 2) tracker.learn(cols.slice(1).join("\t"))
    })
    for (var part in current) {
      var before = previous[part]
      var bytes = current[part]
      var speed = 0
      if (before && now > before.time) {
        var instant = Math.max(0, (bytes - before.bytes) * 1000 / (now - before.time))
        speed = before.speed ? before.speed * 0.6 + instant * 0.4 : instant
      }
      var since = before ? before.since : now
      current[part] = { bytes: bytes, time: now, speed: speed, since: since }
      var total = known[part] ? known[part].total : 0
      if (!total && now - since < 3000) waiting = true
      rows.push({ name: finalName(part), part: part, bytes: bytes, speed: speed, total: total })
    }
    var vanished = []
    for (var old in previous) {
      if (old in current) continue
      vanished.push(finalName(old))
      lastBytes[finalName(old)] = known[old] && known[old].total ? known[old].total : previous[old].bytes
    }
    for (var k in known) if (!(k in current) && !(k in previous)) delete known[k]
    previous = current
    items = rows
    awaitingSize = waiting
    pendingFinals = vanished
    if (done.length) {
      finishedName = done[done.length - 1]
      finishedBytes = lastBytes[finishedName] || 0
      lastBytes = ({})
      finishedTimer.restart()
    }
    if (vanished.length) Qt.callLater(poll)
  }

  Timer {
    id: finishedTimer
    interval: 4500
    onTriggered: tracker.finishedName = ""
  }
  function dismissFinished() {
    finishedTimer.stop()
    finishedName = ""
  }
}
ESHOS_FILE

# 7.4 installed gcc and pkgconf. Keep a machine without Files usable.
module=/usr/lib/nautilus/extensions-4/libeshos-progress.so
if [[ -d ${module%/*} && ! -e $module && ! -L $module ]]; then
  if gcc -O2 -shared -fPIC /usr/share/eshos/default/nautilus/eshos-progress.c \
      -o "$work/files.so" $(pkg-config --cflags --libs gobject-2.0); then
    install -m755 "$work/files.so" "$module"
  else
    echo 'Skipped the optional Files progress indicator: compilation failed.' >&2
  fi
fi
if [[ ! -e /usr/bin/eshos-tailscale-send && ! -L /usr/bin/eshos-tailscale-send ]]; then
  ln -s ../share/eshos/bin/eshos-tailscale-send /usr/bin/eshos-tailscale-send
fi
