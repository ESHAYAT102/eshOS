#!/usr/bin/bash
# eshOS 6.4
# - Pilot no longer shows Wispr Flow's bar; the island is enough. Your own dictation keeps it.
# - A wave of three dots while Pilot works.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/root/usr/lib/systemd/user/eshos-pilot.service
put 644 /usr/lib/systemd/user/eshos-pilot.service <<'ESHOS_FILE'
[Unit]
Description=Pilot, which works the screen for you and your agents
# Needs the compositor and the sound server, and the PATH of the session, where
# the agents' commands are.
After=graphical-session.target pipewire.service
PartOf=graphical-session.target
ConditionEnvironment=WAYLAND_DISPLAY

[Service]
Type=simple
ExecStart=/usr/bin/eshos-pilot daemon
# Gives Wispr Flow its bar back if Pilot was hiding it.
ExecStopPost=-/usr/bin/eshos-pilot restore-hud
Restart=always
RestartSec=1
# The agents it starts go with it.
KillMode=control-group
TimeoutStopSec=3

[Install]
WantedBy=graphical-session.target
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/WaveDots.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/WaveDots.qml <<'ESHOS_FILE'
import QtQuick

// Three dots that rise one after another: something is being done. The timer
// only runs while `running`.
Row {
  id: wave
  property color color: "white"
  property bool running: true
  property real turn: 0
  property real lastTick: 0
  spacing: 3
  height: 24

  Timer {
    interval: 16
    repeat: true
    running: wave.running
    onRunningChanged: wave.lastTick = Date.now()
    onTriggered: {
      var now = Date.now()
      wave.turn = (wave.turn + Math.min(64, Math.max(0, now - wave.lastTick)) / 1100) % 1
      wave.lastTick = now
    }
  }

  Repeater {
    model: 3
    delegate: Rectangle {
      required property int index
      readonly property real lift: Math.max(0, Math.sin((wave.turn - index * 0.16) * Math.PI * 2))
      width: 5
      height: 5
      radius: 2.5
      y: (wave.height - height) / 2 - 4 * lift
      color: wave.color
      opacity: 0.4 + 0.6 * lift
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import "../../components"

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

    SiriDots {
      anchors.centerIn: parent
      width: implicitWidth
      height: implicitHeight
      scale: 0.68
      visible: pill.pilot.phase === "thinking"
      running: visible && pill.shown
      // The dots are white; on a light fill they are darkened to be seen.
      layer.enabled: pill.theme.luminance(pill.theme.background) > 0.45
      layer.effect: MultiEffect { brightness: -0.85 }
    }

    WaveDots {
      anchors.centerIn: parent
      visible: pill.pilot.phase === "acting"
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
  // in an ongoing session, what it hears and what comes next.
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
    Line {
      visible: pill.pilot.queued.length > 0
      text: pill.pilot.queued.length === 1 ? "1 more waiting" : pill.pilot.queued.length + " more waiting"
    }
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

# Pilot is one program, too large for this script: fetched from the commit that
# holds it and checked before it is installed.
pin=d6bd18f07e77f504683c3cd57236af6b796db4d0
sum=15f080cc1bd6080df9fabbca85ffa7b74a5f66eaf45a68319772d1c6dc54b8c9
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot

# Start the newer one for whoever is signed in. Otherwise the next sign-in does.
for user in $(loginctl list-users --no-legend | awk '$1 >= 1000 { print $2 }'); do
  systemctl --user -M "$user@" daemon-reload &&
    systemctl --user -M "$user@" try-restart eshos-pilot.service ||
    echo "Pilot starts the next time $user signs in."
done
