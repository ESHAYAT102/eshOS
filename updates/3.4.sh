#!/usr/bin/bash
# eshOS 3.4
# - btop follows the active eshOS theme.
# - Super+Shift+T opens T3 Code. Super+Shift+R still opens btop.
# - Right Alt and Alt+Space no longer trigger dictation.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# Preserve a locally installed btop wrapper.
if [[ ! -e /usr/local/bin/btop && ! -L /usr/local/bin/btop ]]; then
# source: desktop/root/usr/local/bin/btop
put 755 /usr/local/bin/btop <<'ESHOS_FILE'
#!/bin/bash

for arg in "$@"; do
  case $arg in
    --themes-dir|--themes-dir=*|--config|-c) exec /usr/bin/btop "$@" ;;
  esac
done

theme="$HOME/.local/state/eshos/current/theme/btop.theme"
user_theme="${XDG_CONFIG_HOME:-$HOME/.config}/btop/themes/current.theme"
runtime=${XDG_RUNTIME_DIR:-/run/user/$UID}
themes_dir="$runtime/eshos-btop"

# btop's shipped config selects "current". Expose the generated palette
# under that name without replacing a theme the user already has.
if [[ -r $theme && ! -e $user_theme && ! -L $user_theme && -d $runtime && -O $runtime ]] &&
   /usr/bin/btop --help | grep -q -- '--themes-dir'; then
  if mkdir -p -m700 "$themes_dir"; then
    if [[ ! -L $themes_dir/current.theme ]]; then
      ln -s -- "$theme" "$themes_dir/current.theme" 2>/dev/null || true
    fi
    if [[ $(readlink -- "$themes_dir/current.theme") == "$theme" ]]; then
      exec /usr/bin/btop --themes-dir "$themes_dir" "$@"
    fi
  fi
fi

exec /usr/bin/btop "$@"
ESHOS_FILE
fi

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
o.bind("SUPER + SHIFT + T", "T3 Code", "uwsm-app -- gtk-launch t3code")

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

# source: desktop/default/hypr/bindings/dictation.lua
put 644 /usr/share/eshos/default/hypr/bindings/dictation.lua <<'ESHOS_FILE'
-- Personal bindings can check whether the selected dictation backend is installed.
local paths = require("default.hypr.paths")

local function default_dictation()
  local file = io.open(paths.config_home .. "/eshos/defaults/dictation", "r")
  if not file then
    return nil
  end

  local backend = file:read("*l")
  file:close()

  if backend and backend:match("^[a-z0-9][a-z0-9-]*$") then
    return backend
  end

  return nil
end

function o.dictation_installed()
  local backend = default_dictation()
  return backend ~= nil and not o.cmd_missing(backend)
end
ESHOS_FILE

# source: desktop/default/voxtype/config.toml
put 644 /usr/share/eshos/default/voxtype/config.toml <<'ESHOS_FILE'
# Voxtype Configuration
#
# Location: ~/.config/voxtype/config.toml
# All settings can be overridden via CLI flags
#
# State file for external integrations (Waybar, polybar, etc.)
# Use "auto" for default location ($XDG_RUNTIME_DIR/voxtype/state),
# a custom path, or "disabled" to turn off. The daemon writes state
# ("idle", "recording", "transcribing") to this file whenever it changes.
# Required for `voxtype record toggle` and `voxtype status` commands.
state_file = "auto"

[hotkey]
# Dictation toggles with Super + X in Hyprland.
enabled = false

[audio]
# Audio input device ("default" uses system default)
# List devices with: pactl list sources short
device = "default"

# Sample rate in Hz (whisper expects 16000)
sample_rate = 16000

# Maximum recording duration in seconds (safety limit)
max_duration_secs = 60

# Pause MPRIS media players during recording
pause_media = true

# [audio.feedback]
# Enable audio feedback sounds (beeps when recording starts/stops)
# enabled = true
#
# Sound theme: "default", "subtle", "mechanical", or path to custom theme directory
# theme = "default"
#
# Volume level (0.0 to 1.0)
# volume = 0.7

[whisper]
# Model to use for transcription
# Options: tiny, tiny.en, base, base.en, small, small.en, medium, medium.en, large-v3, large-v3-turbo
# .en models are English-only but faster and more accurate for English
# large-v3-turbo is faster than large-v3 with minimal accuracy loss (recommended for GPU)
# Or provide absolute path to a custom .bin model file
model = "base.en"

# Language for transcription
# Use "en" for English, "auto" for auto-detection
# See: https://github.com/openai/whisper#available-models-and-languages
language = "en"

# Translate non-English speech to English
translate = false

# Number of CPU threads for inference (omit for auto-detection)
# threads = 4

[output]
# Primary output mode: "type" or "clipboard"
# - type: Simulates keyboard input at cursor position (requires ydotool)
# - clipboard: Copies text to clipboard (requires wl-copy)
mode = "type"

# Fall back to clipboard if typing fails
fallback_to_clipboard = true

# Delay between typed characters in milliseconds
# 0 = fastest possible, increase if characters are dropped
type_delay_ms = 1

# Post-processing command (optional)
# Pipe transcribed text through an external command for cleanup before output.
# The command receives text on stdin and outputs processed text on stdout.
# Useful for LLM-based text cleanup, grammar correction, filler word removal.
# On any failure (timeout, error), falls back to original transcription.
#
# [output.post_process]
# command = "ollama run llama3.2:1b 'Clean up this dictation. Fix grammar, remove filler words. Output only the cleaned text:'"
# timeout_ms = 30000  # 30 second timeout (generous for LLM)

[output.notification]
# Show notification when recording starts (hotkey pressed)
on_recording_start = false

# Show notification when recording stops (transcription beginning)
on_recording_stop = false

# Show notification with transcribed text after transcription completes
on_transcription = false

# [text]
# Text processing options (word replacements, spoken punctuation)
#
# Enable spoken punctuation conversion (e.g., say "period" to get ".")
# spoken_punctuation = false
#
# Custom word replacements (case-insensitive)
# replacements = { "hyperwhisper" = "hyprwhspr" }
ESHOS_FILE

# source: desktop/bin/eshos-install-dictation-hex
put 755 /usr/share/eshos/bin/eshos-install-dictation-hex <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Install and configure Hex dictation
# eshos:requires-sudo=true

set -e

echo "Installing Hex dictation..."
eshos-pkg-add hex-bin
# Download the speech model here, with progress, instead of silently on first launch.
hex model install
systemctl --user enable hex.service
# Launching through the CLI saves this session's display environment for the unit before starting it.
hex start
eshos-dictation-use hex
eshos-restart-hyprctl
eshos-notification-send -g  "$(eshos-i18n dictation.hexReady)" "Super + X" -t 10000
ESHOS_FILE

# source: desktop/bin/eshos-install-dictation-voxtype
put 755 /usr/share/eshos/bin/eshos-install-dictation-voxtype <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Install and configure Voxtype dictation
# eshos:requires-sudo=true

set -e

voxtype_lib_path="${ESHOS_VOXTYPE_LIB_PATH:-/usr/lib/voxtype}"

if eshos-cmd-missing voxtype; then
  if gum confirm --affirmative "$(eshos-i18n common.yes)" --negative "$(eshos-i18n common.no)" "$(eshos-i18n dictation.installVoxtype)"; then
    eshos-pkg-add wtype voxtype-bin
  else
    exit 0
  fi
fi

config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
mkdir -p "$config_home/voxtype"
if [[ ! -e $config_home/voxtype/config.toml ]]; then
  cp "$ESHOS_PATH/default/voxtype/config.toml" "$config_home/voxtype/"
  # A Vulkan runtime is not enough: aarch64 voxtype-bin ships no Vulkan backend.
  if eshos-hw-vulkan && [[ -x $voxtype_lib_path/voxtype-vulkan ]]; then
    voxtype setup gpu --enable || true
  fi
fi

# Setup reuses the configured model and downloads it only when missing.
# Retry these steps even when an earlier attempt already installed the binary.
voxtype setup --download --no-post-install
voxtype setup systemd
systemctl --user enable --now voxtype.service

eshos-dictation-use voxtype
eshos-restart-hyprctl
eshos-notification-send -g  "$(eshos-i18n dictation.voxtypeReady)" "Super + X" -t 10000
ESHOS_FILE

ln -sfn ../share/eshos/bin/eshos-install-dictation-hex /usr/bin/eshos-install-dictation-hex

ln -sfn ../share/eshos/bin/eshos-install-dictation-voxtype /usr/bin/eshos-install-dictation-voxtype
