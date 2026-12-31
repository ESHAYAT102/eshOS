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
