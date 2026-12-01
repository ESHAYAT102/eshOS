import QtQuick

// What every step's controls offer the setup card (see OnboardingView).
Column {
  property var view_: null
  readonly property var setup: view_ ? view_.setup : null
  readonly property var theme: view_ ? view_.theme : null

  // The main button's label, and whether it can be pressed.
  property string primary: "Continue"
  property bool ready: true
  // A step drawing its own picture hides the card's icon.
  property bool ownsPicture: false
  function activate() { setup.forward() }
  // True when a field here took the keyboard.
  function takeFocus() { return false }

  width: parent ? parent.width : 0
  spacing: 12
}
