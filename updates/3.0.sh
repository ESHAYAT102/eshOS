#!/usr/bin/bash
# eshOS 3.0
# - The power button opens the same power menu as SUPER + Escape.
# - The LocalSend window is a little taller, so it no longer scrolls. A size you changed yourself is left alone.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/hypr/bindings/utilities.lua
put 644 /usr/share/eshos/default/hypr/bindings/utilities.lua <<'ESHOS_FILE'
local keyboard = require("default.hypr.keyboard")

o.bind("SUPER + SPACE", "eshOS menu", { menu = "root" })
o.bind("SUPER + CTRL + E", "Emojis", { panel = "eshos.emojis" })
o.bind("SUPER + CTRL + C", "Capture menu", { menu = "capture" })
o.bind("SUPER + CTRL + O", "Toggle menu", { menu = "toggle" })
o.bind("SUPER + CTRL + H", "Hardware menu", { menu = "hardware" })
o.bind("SUPER + SHIFT + code:201", "eshOS menu", { menu = "root" })
o.bind("SUPER + ESCAPE", "System menu", { menu = "system" })
-- The same menu as SUPER + ESCAPE (see island-bindings.lua).
o.bind("XF86PowerOff", "Power menu", "eshos-shell guilhermerisu.island power", { locked = true })
o.bind("SUPER + K", "Keybindings", { menu = "learn.keybindings" })
o.bind("SUPER + G", "Contribution graph", "eshos-shell guilhermerisu.island show github")
o.bind("SUPER + ALT + K", "Tmux keybindings", "eshos-menu-tmux-keybindings")
o.bind("SUPER + CTRL + K", "Herdr keybindings", "eshos-menu-herdr-keybindings")
o.bind("SUPER + CTRL + SPACE", "Background switcher", { menu = "background" })
o.bind("SUPER + CTRL + W", "Background switcher", { menu = "background" })
o.bind("SUPER + SHIFT + CTRL + SPACE", "Theme menu", { menu = "theme" })
o.bind("SUPER + CTRL + T", "Theme menu", { menu = "theme" })
o.bind("SUPER + BACKSPACE", "Toggle transparency on a window", "eshos-hyprland-window-transparency-toggle")
o.bind("SUPER + SHIFT + BACKSPACE", "Toggle window gaps", "eshos-hyprland-window-gaps-toggle")
o.bind("SUPER + CTRL + BACKSPACE", "Toggle single-window square aspect", "eshos-hyprland-window-single-square-aspect-toggle")
o.bind_toggle("SUPER + CTRL + ALT + F", "Toggle full screen desktop", "fullscreen-desktop")

-- xkbcommon names the comma keysym "comma"; the upper-case "COMMA" does not match.
o.bind("SUPER + comma", "Dismiss, invoke, or focus last notification", { ipc = "notifications.act" })
o.bind("SUPER + SHIFT + comma", "Dismiss all notifications", { ipc = "notifications.dismissAll" })
o.bind("SUPER + CTRL + comma", "Control notifications with the keyboard", { ipc = "notifications.keyboard" })
o.bind("SUPER + ALT + comma", "Dismiss last notification", { ipc = "notifications.dismissOne" })
o.bind("SUPER + SHIFT + ALT + comma", "Open notification history", { ipc = "notifications.showHistory" })
o.bind("SUPER + CTRL + ALT + comma", "Toggle silencing notifications", { ipc = "notifications.toggleDnd" })

o.bind_toggle("SUPER + CTRL + I", "Toggle locking on idle", "idle")
o.bind("SUPER + CTRL + Delete", "Toggle laptop display", "eshos-hyprland-monitor-internal toggle")
o.bind("SUPER + CTRL + ALT + Delete", "Toggle laptop display mirroring", "eshos-hyprland-monitor-internal-mirror toggle")
o.bind("switch:on:Lid Switch", nil, "eshos-system-lid-close", { locked = true })
o.bind("switch:off:Lid Switch", nil, "eshos-hyprland-monitor-clamshell", { locked = true })
-- Apple Silicon reports its lid through the SMC, under its own switch name.
o.bind("switch:on:Apple SMC power/lid events", nil, "eshos-system-lid-close", { locked = true })
o.bind("switch:off:Apple SMC power/lid events", nil, "eshos-hyprland-monitor-clamshell", { locked = true })
-- ChromeOS EC laptops (Googlebooks, Chromebooks) report their lid through cros_ec_buttons.
o.bind("switch:on:cros_ec_buttons", nil, "eshos-system-lid-close", { locked = true })
o.bind("switch:off:cros_ec_buttons", nil, "eshos-hyprland-monitor-clamshell", { locked = true })

o.bind("PRINT", "Screenshot", "eshos-capture-screenshot")
o.bind("SUPER + CTRL + ALT + C", "Screenshot", "eshos-capture-screenshot")
o.bind("SUPER + SHIFT + CTRL + ALT + C", "Screenrecording with no audio", "eshos-capture-screenrecording")
o.bind("ALT + PRINT", "Screenrecording", "eshos-capture-screenrecording --stop-recording || eshos-menu toggle trigger.capture.screenrecord")
o.bind("SUPER + ALT + code:34", "Make webcam overlay smaller", "eshos-capture-webcam-resize smaller")
o.bind("SUPER + ALT + code:35", "Make webcam overlay larger", "eshos-capture-webcam-resize larger")
o.bind("SUPER + PRINT", "Color picker", "pkill hyprpicker || hyprpicker -a")
o.bind("SUPER + CTRL + PRINT", "Extract text (OCR) from screenshot", "eshos-capture-text")

-- Keyboard control for the slurp region picker (see eshos-capture-region).
-- The binds are enabled exactly as long as a selection layer is on screen
-- (slurp opens one per monitor), so they cannot leak or get stuck.
-- They are disabled rather than unbound, since Hyprland's unbind() removes every
-- bind on the chord, the user's own included. Without descriptions, the
-- keybindings menu leaves them out.
local selection_layers = 0
local selection_keys = {
  ["RETURN"] = "--take-window",
  ["CTRL + RETURN"] = "--take-fullscreen",
  ["TAB"] = "--select-window next",
  ["CTRL + TAB"] = "--select-window prev",
  ["LEFT"] = "--select-window left",
  ["RIGHT"] = "--select-window right",
  ["UP"] = "--select-window up",
  ["DOWN"] = "--select-window down",
}
local selection_binds = {}

-- Any unbind of the chord expires the handle, and Hyprland 0.56 dereferences an
-- expired handle in every method but tostring().
local function selection_bind_alive(keybind)
  return keybind ~= nil and tostring(keybind) ~= "HL.Keybind(expired)"
end

hl.on("layer.opened", function(layer)
  if layer.namespace == "selection" then
    selection_layers = selection_layers + 1
    if selection_layers == 1 then
      for keys, mode in pairs(selection_keys) do
        if not selection_bind_alive(selection_binds[keys]) then
          selection_binds[keys] = hl.bind(keys, hl.dsp.exec_cmd("eshos-capture-region " .. mode))
        end
        selection_binds[keys]:set_enabled(true)
      end
    end
  end
end)

hl.on("layer.closed", function(layer)
  if layer.namespace == "selection" and selection_layers > 0 then
    selection_layers = selection_layers - 1
    if selection_layers == 0 then
      for _, keybind in pairs(selection_binds) do
        if selection_bind_alive(keybind) then
          keybind:set_enabled(false)
        end
      end
    end
  end
end)

o.bind("SUPER + CTRL + S", "Share", { menu = "share" })

o.bind("SUPER + CTRL + " .. keyboard.key("PERIOD"), "Transcode", "eshos-transcode")

o.bind("SUPER + CTRL + R", "Set reminder", { menu = "reminder-set" })
o.bind("SUPER + CTRL + ALT + R", "Show reminders", "eshos-reminder show")
o.bind("SUPER + SHIFT + CTRL + R", "Clear reminders", "eshos-reminder clear")

o.bind("SUPER + CTRL + ALT + T", "Show time", "eshos-notification-time")
o.bind("SUPER + CTRL + ALT + B", "Show battery remaining", "eshos-notification-battery")
o.bind("SUPER + CTRL + ALT + W", "Toggle weather", "eshos-notification-weather")

o.bind("SUPER + SHIFT + CTRL + A", "Agent", "eshos-agent --pick")
o.bind("SUPER + CTRL + A", "Audio", { panel = "eshos.audio" })
o.bind("SUPER + CTRL + B", "Bluetooth", { panel = "eshos.bluetooth" })
o.bind("SUPER + CTRL + D", "Display", { panel = "eshos.monitor" })
o.bind("SUPER + CTRL + ALT + D", "Calendar", { panel = "eshos.clock" })
o.bind("SUPER + CTRL + ALT + E", "World clock", { panel = "eshos.elsewhen" })
o.bind("SUPER + CTRL + N", "Network", { panel = "eshos.network" })
o.bind("SUPER + CTRL + P", "Power", { panel = "eshos.power" })
o.bind("SUPER + CTRL + X", "Agents", { panel = "eshos.agents" })
o.bind("SUPER + SHIFT + T", "Activity", { tui = "btop" })

-- The letters above name a panel; the numbers count them. 1 is the leftmost
-- panel in the bar's right section, and a widget with no panel of its own (the
-- tray) is not counted, so the number matches the icon a user would point at.
-- A bar with fewer panels than this leaves the tail of the range doing nothing.
for panel = 1, 9 do
  o.bind(
    "SUPER + CTRL + code:" .. tostring(panel + 9),
    "Bar panel " .. panel,
    { panel_at = "right:" .. panel }
  )
end

o.bind("SUPER + CTRL + Z", "Zoom in", function()
  local zoom = hl.get_config("cursor.zoom_factor") or 1
  hl.config({ cursor = { zoom_factor = zoom + 1 } })
end)

o.bind("SUPER + CTRL + ALT + Z", "Reset zoom", function()
  hl.config({ cursor = { zoom_factor = 1 } })
end)

o.bind("SUPER + CTRL + L", "Lock system", "eshos-system-lock")
ESHOS_FILE

# A taller LocalSend window: only eshOS's own line, and only at its old size.
old='^(o\.window\("org\.localsend\.localsend_app", \{ float = true, size = \{ 450, )500( \}, center = true \}\))$'
new='\1540\2'
sed -i -E "s/$old/$new/" /etc/skel/.config/hypr/looknfeel.lua
# The owner allowed the same change in home folders.
while IFS=: read -r user _ uid _ _ home _; do
  ((uid >= 1000 && uid < 60000)) || continue
  conf=$home/.config/hypr/looknfeel.lua
  [[ -f $conf ]] || continue
  runuser -u "$user" -- sed -i --follow-symlinks -E "s/$old/$new/" "$conf" ||
    echo "Could not update $conf; leaving it as it is."
done < <(getent passwd)
