.pragma library

// A pressed shortcut written as Hyprland's binds want it, for PilotView's
// recorder.

var order = ["SUPER", "CTRL", "ALT", "SHIFT"]

function modifierOf(key) {
  if (key === Qt.Key_Meta || key === Qt.Key_Super_L || key === Qt.Key_Super_R) return "SUPER"
  if (key === Qt.Key_Control) return "CTRL"
  if (key === Qt.Key_Alt) return "ALT"
  if (key === Qt.Key_Shift) return "SHIFT"
  return ""
}

// What is held: the event's own flags, and the modifier keys seen go down
// (a modifier's own press doesn't carry its flag).
function modifiers(event, seen) {
  var on = {
    SUPER: !!(event.modifiers & Qt.MetaModifier),
    CTRL: !!(event.modifiers & Qt.ControlModifier),
    ALT: !!(event.modifiers & Qt.AltModifier),
    SHIFT: !!(event.modifiers & Qt.ShiftModifier)
  }
  for (var i = 0; i < seen.length; i++) on[seen[i]] = true
  var own = modifierOf(event.key)
  if (own) on[own] = true
  return order.filter(function(m) { return on[m] })
}

function name(event) {
  var key = event.key
  var keypad = !!(event.modifiers & Qt.KeypadModifier)
  if (!keypad) {
    if (key >= Qt.Key_A && key <= Qt.Key_Z) return String.fromCharCode(key)
    if (key >= Qt.Key_0 && key <= Qt.Key_9) return String.fromCharCode(key)
  }
  if (key >= Qt.Key_F1 && key <= Qt.Key_F35) return "F" + (key - Qt.Key_F1 + 1)

  var named = {}
  named[Qt.Key_Space] = "SPACE"
  named[Qt.Key_Return] = "Return"
  named[Qt.Key_Escape] = "Escape"
  named[Qt.Key_Tab] = "Tab"
  named[Qt.Key_Backtab] = "Tab"
  named[Qt.Key_Backspace] = "BackSpace"
  named[Qt.Key_Delete] = "Delete"
  named[Qt.Key_Insert] = "Insert"
  named[Qt.Key_Home] = "Home"
  named[Qt.Key_End] = "End"
  named[Qt.Key_PageUp] = "Page_Up"
  named[Qt.Key_PageDown] = "Page_Down"
  named[Qt.Key_Left] = "left"
  named[Qt.Key_Right] = "right"
  named[Qt.Key_Up] = "up"
  named[Qt.Key_Down] = "down"
  named[Qt.Key_Print] = "Print"
  named[Qt.Key_Period] = "period"
  named[Qt.Key_Comma] = "comma"
  named[Qt.Key_Slash] = "slash"
  named[Qt.Key_Semicolon] = "semicolon"
  named[Qt.Key_Apostrophe] = "apostrophe"
  named[Qt.Key_BracketLeft] = "bracketleft"
  named[Qt.Key_BracketRight] = "bracketright"
  named[Qt.Key_Backslash] = "backslash"
  named[Qt.Key_Minus] = "minus"
  named[Qt.Key_Equal] = "equal"
  named[Qt.Key_QuoteLeft] = "grave"
  if (!keypad && named[key]) return named[key]

  // Shift turns a key into its other symbol, and binds want the plain one.
  // Named only where the key sits where a US keyboard has it; elsewhere the
  // guess could be wrong, so the key's own number is used.
  var shifted = [
    [Qt.Key_Exclam, 10, "1"], [Qt.Key_At, 11, "2"], [Qt.Key_NumberSign, 12, "3"],
    [Qt.Key_Dollar, 13, "4"], [Qt.Key_Percent, 14, "5"], [Qt.Key_AsciiCircum, 15, "6"],
    [Qt.Key_Ampersand, 16, "7"], [Qt.Key_Asterisk, 17, "8"], [Qt.Key_ParenLeft, 18, "9"],
    [Qt.Key_ParenRight, 19, "0"], [Qt.Key_Underscore, 20, "minus"], [Qt.Key_Plus, 21, "equal"],
    [Qt.Key_BraceLeft, 34, "bracketleft"], [Qt.Key_BraceRight, 35, "bracketright"],
    [Qt.Key_Colon, 47, "semicolon"], [Qt.Key_QuoteDbl, 48, "apostrophe"],
    [Qt.Key_AsciiTilde, 49, "grave"], [Qt.Key_Bar, 51, "backslash"],
    [Qt.Key_Less, 59, "comma"], [Qt.Key_Greater, 60, "period"], [Qt.Key_Question, 61, "slash"]
  ]
  for (var i = 0; i < shifted.length; i++)
    if (!keypad && shifted[i][0] === key && shifted[i][1] === event.nativeScanCode) return shifted[i][2]

  return "code:" + event.nativeScanCode
}

// "SUPER + period" → "Super + ."
function pretty(keys) {
  var words = { SUPER: "Super", CTRL: "Ctrl", ALT: "Alt", SHIFT: "Shift", SPACE: "Space",
    period: ".", comma: ",", slash: "/", semicolon: ";", apostrophe: "'", bracketleft: "[",
    bracketright: "]", backslash: "\\", minus: "-", equal: "=", grave: "`" }
  return String(keys).split(" + ").map(function(part) {
    return words.hasOwnProperty(part) ? words[part] : part.replace(/^code:/, "Key ")
  }).join(" + ")
}
