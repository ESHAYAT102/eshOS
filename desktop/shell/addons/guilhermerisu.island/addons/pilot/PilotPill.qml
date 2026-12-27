import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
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

  // Leading: Siri's dots while thinking; while acting, a pointer in a ring
  // with an arc going slowly round it; then the check or the mark.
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

    Item {
      anchors.fill: parent
      visible: pill.pilot.phase === "acting"
      Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: 2
        border.color: pill.theme.accentFill("medium")
      }
      Shape {
        id: arc
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: pill.theme.accent
          strokeWidth: 2
          capStyle: ShapePath.RoundCap
          PathAngleArc { centerX: 12; centerY: 12; radiusX: 11; radiusY: 11; startAngle: -90; sweepAngle: 100 }
        }
      }
      AmbientRotation { target: arc; period: 2200; running: pill.shown && pill.pilot.phase === "acting" }
      Text {
        anchors.centerIn: parent
        text: "󰇀"
        color: pill.theme.text
        font.family: pill.theme.fontFamily
        font.pixelSize: 13
      }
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
      // Never a bare "Waiting": say what for.
      readonly property string next: pill.pilot.step.startsWith("Waiting for the screen") ? "Waiting · " + pill.pilot.task
        : pill.pilot.step !== "" ? pill.pilot.step
        : (pill.pilot.phase === "acting" ? "Working" : "Thinking") + (pill.pilot.task !== "" ? " · " + pill.pilot.task : "")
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
      text: "Next: " + pill.pilot.queued.join(" · ")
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
