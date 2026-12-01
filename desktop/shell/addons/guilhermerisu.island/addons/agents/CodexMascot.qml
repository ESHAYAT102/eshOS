import QtQuick

// Codex's counterpart to Clawd: its cloud with a terminal prompt for a face,
// in pixels on the same 24 × 15 grid of `unit` pixels, and with the same
// moods, moving in steps of 150 ms while `running`. "think": it floats, the
// cursor blinking and the prompt glancing about; "walk" (a step is running):
// it types, the cursor running along; "wave": it bounces to call you over;
// "done": a hop and happy eyes; "rest" holds still.
Item {
  id: codex
  property color color: "#cba6f7"
  property color faceColor: "#000000"
  property string mood: "rest"
  property bool running: true
  property real unit: 1
  implicitWidth: 24 * unit
  implicitHeight: 15 * unit

  property int tick: 0
  onMoodChanged: tick = 0
  Timer {
    interval: 150
    repeat: true
    // Done, it hops once and settles.
    running: codex.running && (codex.mood !== "done" || codex.tick < 6)
    onTriggered: codex.tick++
  }

  // The cloud, a row of the grid per line.
  readonly property var shape: [
    "........######..........",
    "......##########........",
    ".....############.####..",
    "....###################.",
    "...####################.",
    ".######################.",
    "########################",
    "########################",
    "########################",
    "########################",
    ".######################.",
    ".######################.",
    "..####################..",
    "...########..########...",
    ".....####......####.....",
  ]
  readonly property var runs: {
    var out = []
    for (var y = 0; y < shape.length; y++) {
      var match, filled = /#+/g
      while ((match = filled.exec(shape[y])) !== null) out.push({ x: match.index, y: y, w: match[0].length })
    }
    return out
  }

  readonly property real lift: mood === "think" ? [0, 0, 0, 0, 1, 1, 1, 1][tick % 8]
    : mood === "walk" ? [0, 1, 1, 0][tick % 4]
    : mood === "wave" ? [0, 2, 3, 2][tick % 4]
    : mood === "done" ? [0, 2, 3, 2, 0, 0][Math.min(tick, 5)] : 0
  // Thinking, a look to the side now and then.
  readonly property int glance: mood === "think" ? [0, 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, -1, -1, -1, 0, 0][Math.floor(tick / 2) % 16] : 0
  readonly property bool happy: mood === "done"
  readonly property int cursorWidth: mood === "walk" ? [2, 4, 6, 6][tick % 4] : 6
  readonly property bool cursorOn: mood === "think" ? tick % 8 < 5 : mood === "wave" ? tick % 2 === 0 : true

  Item {
    width: parent.width
    height: parent.height
    y: -codex.lift * codex.unit

    Repeater {
      model: codex.runs
      delegate: Pixel {
        required property var modelData
        gx: modelData.x; gy: modelData.y; w: modelData.w; h: 1
      }
    }

    // The prompt: ">" ...
    Item {
      visible: !codex.happy
      x: codex.glance * codex.unit
      Face { gx: 5; gy: 5 }
      Face { gx: 7; gy: 6 }
      Face { gx: 9; gy: 7 }
      Face { gx: 7; gy: 8 }
      Face { gx: 5; gy: 9 }
    }
    // ... and "_".
    Face { visible: !codex.happy && codex.cursorOn; gx: 13; gy: 9; w: codex.cursorWidth; h: 2 }

    // Done: ^ ^
    Item {
      visible: codex.happy
      Face { gx: 5; gy: 8 }
      Face { gx: 7; gy: 6 }
      Face { gx: 9; gy: 8 }
      Face { gx: 13; gy: 8 }
      Face { gx: 15; gy: 6 }
      Face { gx: 17; gy: 8 }
    }
  }

  component Face: Pixel {
    w: 2
    h: 2
    color: codex.faceColor
  }

  // A block of the grid's pixels, placed and sized in grid units.
  component Pixel: Rectangle {
    property real gx: 0
    property real gy: 0
    property real w: 1
    property real h: 1
    x: gx * codex.unit
    y: gy * codex.unit
    width: w * codex.unit
    height: h * codex.unit
    antialiasing: false
    color: codex.color
  }
}
