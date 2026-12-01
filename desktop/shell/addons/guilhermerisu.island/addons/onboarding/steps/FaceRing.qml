import QtQuick

// Glance's enrolment view (its gui/enroll_window.py), drawn in the island: the
// mirrored camera disc inside eighty ticks, twenty for each direction. A
// direction's ticks grow and turn blue in a sweep once it is captured, looking
// straight ahead pulses them all, and the end turns them into a ring with a
// check mark. Sizes, colours and timings are Glance's.
Item {
  id: ring
  property url source: ""
  property var captured: []      // pose names
  property bool holding: false   // the asked pose is being held
  property bool complete: false
  property color backdrop: "black"   // the card behind the view

  readonly property color accent: "#cba6f7"
  readonly property real inner: 130        // where the ticks start

  property real pulse: 0
  property real completion: 0
  property real checkmark: 0

  width: 320
  height: 320

  readonly property bool centred: !!captured && captured.indexOf("centre") !== -1
  onCentredChanged: if (centred) pulsing.restart()
  NumberAnimation { id: pulsing; target: ring; property: "pulse"; from: 1; to: 0; duration: 440; easing.type: Easing.OutCubic }

  function finishUp() {
    if (complete) { finishing.restart(); return }
    finishing.stop()
    completion = 0
    checkmark = 0
  }
  onCompleteChanged: finishUp()
  Component.onCompleted: finishUp()
  ParallelAnimation {
    id: finishing
    NumberAnimation { target: ring; property: "completion"; from: 0; to: 1; duration: 450; easing.type: Easing.InOutCubic }
    SequentialAnimation {
      PauseAnimation { duration: 320 }
      NumberAnimation { target: ring; property: "checkmark"; from: 0; to: 1; duration: 420; easing.type: Easing.OutCubic }
    }
  }

  // The camera picture, its corners painted over to make it a disc.
  Item {
    anchors.centerIn: parent
    width: 232
    height: 232
    Rectangle { anchors.fill: parent; radius: width / 2; color: "#1e1e1e" }
    Image {
      anchors.fill: parent
      source: ring.source
      cache: false
      asynchronous: false
      smooth: true
      mipmap: true
    }
    Canvas {
      anchors.fill: parent
      readonly property color around: ring.backdrop
      onAroundChanged: requestPaint()
      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        var c = width / 2
        ctx.fillStyle = around
        ctx.beginPath()
        ctx.rect(0, 0, width, height)
        ctx.arc(c, c, c - 0.5, 0, Math.PI * 2, true)
        ctx.fill()
      }
    }
  }

  Item {
    anchors.fill: parent
    visible: ring.completion < 1
    Repeater {
      model: 80
      delegate: Item {
        id: tick
        required property int index
        // 0 is up, clockwise.
        readonly property string sector: ["top", "right", "bottom", "left"][Math.floor((index * 4.5 + 45) / 90) % 4]
        readonly property bool taken: !!ring.captured && ring.captured.indexOf(sector) !== -1
        property real lit: 0
        readonly property real fill: ring.complete ? 1 : Math.max(lit, ring.pulse)
        readonly property real stretch: 15 + 11 * fill
        x: ring.width / 2
        y: ring.height / 2
        rotation: index * 4.5
        transformOrigin: Item.TopLeft

        function follow() {
          if (taken) sweep.restart()
          else { sweep.stop(); lit = 0 }
        }
        onTakenChanged: follow()
        Component.onCompleted: follow()
        SequentialAnimation {
          id: sweep
          PauseAnimation { duration: (tick.index % 20 + 1) * 12 }
          PropertyAction { target: tick; property: "lit"; value: 1 }
        }

        Rectangle {
          x: -1.5
          y: -(ring.inner + tick.stretch + 1.5)
          width: 3
          height: tick.stretch + 3
          radius: 1.5
          antialiasing: true
          opacity: 1 - ring.completion
          color: tick.fill > 0 ? ring.accent : Qt.rgba(1, 1, 1, (ring.holding ? 190 : 120) / 255)
        }
      }
    }
  }

  Rectangle {
    anchors.centerIn: parent
    visible: ring.completion > 0
    width: 2 * (139 * (0.92 + 0.08 * ring.completion) + 8)
    height: width
    radius: width / 2
    color: "transparent"
    border.width: 16
    border.color: ring.accent
    opacity: ring.completion
    antialiasing: true
  }

  Canvas {
    anchors.fill: parent
    readonly property real drawn: ring.checkmark
    onDrawnChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      if (drawn <= 0) return
      var x = width / 2, y = height / 2
      var a = [x - 34, y + 2], b = [x - 10, y + 26], c = [x + 36, y - 24]
      var first = Math.hypot(b[0] - a[0], b[1] - a[1]), second = Math.hypot(c[0] - b[0], c[1] - b[1])
      var travelled = drawn * (first + second)
      ctx.strokeStyle = "white"
      ctx.lineWidth = 9
      ctx.lineCap = "round"
      ctx.lineJoin = "round"
      ctx.beginPath()
      ctx.moveTo(a[0], a[1])
      if (travelled <= first) {
        var t = travelled / first
        ctx.lineTo(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
      } else {
        var u = (travelled - first) / second
        ctx.lineTo(b[0], b[1])
        ctx.lineTo(b[0] + (c[0] - b[0]) * u, b[1] + (c[1] - b[1]) * u)
      }
      ctx.stroke()
    }
  }
}
