import QtQuick

// The ESH wordmark from fastfetch, drawn in place of the eshOS logo on the
// boot splash, the login screen and the startup cover. Each sets width and
// height, so the art scales to whole pixels inside that box and centres itself.
// Its underline is their progress bar.
Item {
  id: logo

  property color color
  // From 0 to 1, how much of the underline is filled over its track. Below 0,
  // there is no progress to show and the underline is whole.
  property real progress: -1
  property color trackColor: Qt.alpha(color, 0.2)

  width: 810
  height: 190

  // One string per terminal row. A terminal cell is twice as tall as it is
  // wide, so each character is drawn as a unit x 2*unit block.
  readonly property var rows: [
    "########  ########  ##    ##",
    "##        ##        ##    ##",
    "######    ########  ########",
    "##              ##  ##    ##",
    "########  ########  ##    ##",
    "",
    "############################"
  ]
  readonly property int columns: 28
  readonly property int unit: Math.max(1, Math.floor(Math.min(width / columns, height / (rows.length * 2))))

  // Runs of filled characters, one rectangle each, so no seams show between
  // neighbouring cells.
  readonly property var blocks: {
    const found = []
    rows.forEach((row, line) => {
      const runs = /#+/g
      let run
      while ((run = runs.exec(row)) !== null) found.push({ column: run.index, line: line, length: run[0].length })
    })
    return found
  }

  Item {
    x: Math.round((logo.width - width) / 2)
    y: Math.round((logo.height - height) / 2)
    width: logo.columns * logo.unit
    height: logo.rows.length * 2 * logo.unit

    Repeater {
      model: logo.blocks

      Rectangle {
        id: block

        required property var modelData
        readonly property bool bar: logo.progress >= 0 && modelData.line === logo.rows.length - 1
        x: modelData.column * logo.unit
        y: modelData.line * 2 * logo.unit
        width: modelData.length * logo.unit
        height: 2 * logo.unit
        color: bar ? logo.trackColor : logo.color

        Rectangle {
          visible: block.bar
          width: Math.round(parent.width * Math.min(1, logo.progress))
          height: parent.height
          color: logo.color
        }
      }
    }
  }
}
