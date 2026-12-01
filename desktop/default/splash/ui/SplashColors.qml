import QtQuick
import Quickshell

// Catppuccin Mocha for the boot splash and the login screen. It takes the place
// of the packaged file, which reads the current theme's colors from `path`:
// these stay the same whatever the theme.
Scope {
  required property string path

  readonly property var colors: ({
    background: "#1e1e2e", // base
    foreground: "#cdd6f4", // text
    accent: "#cba6f7",     // mauve
    error: "#f38ba8"       // red
  })
}
