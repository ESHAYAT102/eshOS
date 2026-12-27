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
