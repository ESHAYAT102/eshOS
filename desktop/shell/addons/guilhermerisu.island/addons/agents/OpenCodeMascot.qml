import QtQuick

// OpenCode's counterpart to Clawd: its mark, a tall frame with a block in the
// lower part, on a 10 × 14 grid of `unit` pixels. It moves in steps, a frame
// every 150 ms while `running`. `mood` as AgentsMascot's: the block rises and
// falls while thinking, runs faster on a step, blinks to call you over, and
// fills the frame once done.
Item {
  id: mark
  property color color: "#ffffff"
  property string mood: "rest"
  property bool running: true
  property real unit: 1.25
  implicitWidth: 10 * unit
  implicitHeight: 14 * unit

  property int tick: 0
  onMoodChanged: tick = 0
  Timer {
    interval: 150
    repeat: true
    running: mark.running && mark.mood !== "done" && mark.mood !== "rest"
    onTriggered: mark.tick++
  }

  readonly property var steps: [0, 0, 0, 1, 2, 3, 4, 4, 4, 3, 2, 1]
  readonly property int rise: mood === "think" ? steps[tick % steps.length]
    : mood === "walk" ? steps[(tick * 2) % steps.length] : 0
  readonly property bool lit: mood !== "wave" || tick % 6 < 3

  Block { gx: 0; gy: 0; w: 10; h: 2 }
  Block { gx: 0; gy: 12; w: 10; h: 2 }
  Block { gx: 0; gy: 2; w: 2; h: 10 }
  Block { gx: 8; gy: 2; w: 2; h: 10 }
  Block {
    gx: 2
    gy: mark.mood === "done" ? 2 : 6 - mark.rise
    w: 6
    h: mark.mood === "done" ? 10 : 6
    opacity: mark.lit ? 0.45 : 0
  }

  component Block: Rectangle {
    required property real gx
    required property real gy
    required property real w
    required property real h
    x: gx * mark.unit
    y: gy * mark.unit
    width: w * mark.unit
    height: h * mark.unit
    color: mark.color
  }
}
