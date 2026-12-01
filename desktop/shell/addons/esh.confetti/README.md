# Confetti for eshOS

A native eshOS shell plugin for Raycast-style confetti on Linux.

## Features

- Fires 320 colorful particles from both bottom corners of every monitor.
- Uses a transparent, click-through Wayland overlay.
- Allows repeated commands to add particles to a running burst.
- Honors `org.gnome.desktop.interface enable-animations`.
- Runs inside eshOS's existing Quickshell process with no Python or GTK
  dependencies.

## Install

Add and enable the plugin through eshOS:

```sh
eshos plugin add <repository-url> --enable
```

Bind a key to its IPC command in `~/.config/hypr/bindings.lua`:

```lua
bind(
  "SUPER + ALT + SPACE",
  "Confetti",
  "eshos-shell esh.confetti fire"
)
```

Hyprland reloads the binding automatically. Fire the effect directly with:

```sh
eshos-shell esh.confetti fire
```

## Development

Validate the plugin and lint its QML:

```sh
eshos plugin validate .
/usr/lib/qt6/bin/qmllint -I "$ESHOS_PATH/shell" Service.qml
```

## Remove

```sh
eshos plugin remove esh.confetti
```

## License

MIT. See [LICENSE](LICENSE).
