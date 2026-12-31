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
