import QtQuick

// Three dots that rise one after another: the one loading mark of eshOS. The
// timer only runs while `running`. `dot` is the size of a dot; the rest follows.
Row {
  id: wave
  property color color: "white"
  property bool running: true
  property real dot: 5
  property real turn: 0
  property real lastTick: 0
  spacing: dot * 0.6
  height: dot * 4.8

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
      width: wave.dot
      height: wave.dot
      radius: wave.dot / 2
      y: (wave.height - height) / 2 - wave.dot * 0.8 * lift
      color: wave.color
      opacity: 0.4 + 0.6 * lift
    }
  }
}
