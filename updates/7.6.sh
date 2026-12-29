#!/usr/bin/bash
# eshOS 7.6
# - Transcode opens the file picker, then asks for format and size on the island.
# - Menus that did nothing now appear: screen recording (Alt+Print), timezone, region formats, removing themes and more.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-file-select
put 755 /usr/share/eshos/bin/eshos-file-select <<'ESHOS_FILE'
#!/usr/bin/python3

# eshos:summary=Pick files with the desktop file chooser
# eshos:args=[--title <title>] [--multiple] [--directory] [--extensions "<ext ext...>"] [--folder <dir>]
# eshos:examples=eshos file select --title "Send with Tailscale" --multiple | eshos file select --title "Pick image" --extensions "png svg" | eshos file select --title "Share folder" --directory

# Python rather than bash, alone among the commands here, because the portal
# answers a request with a Response signal addressed to the connection that
# asked, and D-Bus delivers a directed signal only to that connection. Every
# shell-callable client — gdbus call, busctl call, dbus-send — opens its own
# connection and exits before the answer arrives, and gdbus monitor registers
# with AddMatch rather than BecomeMonitor, so it never sees one either. Holding
# a single connection across both the call and the wait is the whole job, and
# bash has no way to hold one.

import argparse
import os
import subprocess
import sys

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

# A dialog nobody ever answers would otherwise keep this process, and whatever
# waits on its output, alive forever.
ANSWER_TIMEOUT_SEC = 600

# Callers act on these: nothing picked is a decision, a chooser that never ran
# is a fault, and the two want different handling.
EXIT_NOTHING_PICKED = 1
EXIT_CHOOSER_FAILED = 2


# The dialog's own title when the caller names none, in the eshOS language.
def default_title():
    try:
        title = subprocess.run("eshos-i18n files.selectFile".split(), capture_output=True, text=True).stdout
    except OSError:
        title = ""
    if not title or title == "files.selectFile":
        title = "Select file"
    return title


def main():
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--title", default=None)
    parser.add_argument("--multiple", action="store_true")
    parser.add_argument("--directory", action="store_true")
    parser.add_argument("--folder", default=None)
    parser.add_argument("--extensions", default="")
    args, unknown = parser.parse_known_args()

    if unknown:
        print("eshos-file-select: unknown option %s" % unknown[0], file=sys.stderr)
        return EXIT_CHOOSER_FAILED

    if args.title is None:
        args.title = default_title()

    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    loop = GLib.MainLoop()
    uris = []

    def on_response(connection, sender, path, interface, signal, params):
        code, results = params.unpack()
        if code == 0:
            uris.extend(results.get("uris", []))
        loop.quit()

    def subscribe(path):
        bus.signal_subscribe(
            "org.freedesktop.portal.Desktop",
            "org.freedesktop.portal.Request",
            "Response",
            path,
            None,
            Gio.DBusSignalFlags.NONE,
            on_response,
        )

    # The request path is derived from our bus name and the token we pass, so it
    # can be subscribed to up front. Asking first would race a dialog that gets
    # answered immediately.
    token = "eshos%d" % os.getpid()
    sender = bus.get_unique_name()[1:].replace(".", "_")
    predicted = "/org/freedesktop/portal/desktop/request/%s/%s" % (sender, token)
    subscribe(predicted)

    options = {
        "handle_token": GLib.Variant("s", token),
        "multiple": GLib.Variant("b", args.multiple),
    }

    if args.folder:
        options["current_folder"] = GLib.Variant("ay", os.fsencode(os.path.abspath(args.folder)) + b"\0")

    if args.directory:
        options["directory"] = GLib.Variant("b", True)

    # Filters name file formats, which a directory chooser has no use for.
    if args.extensions and not args.directory:
        # Glob matching in the chooser is case-sensitive, so cover both cases.
        exts = [ext.lstrip(".").lower() for ext in args.extensions.split()]
        patterns = [(0, "*." + ext) for ext in exts] + [(0, "*." + ext.upper()) for ext in exts]
        label = " ".join("*." + ext for ext in exts)
        filters = GLib.Variant("a(sa(us))", [(label, patterns)])
        options["filters"] = filters
        options["current_filter"] = GLib.Variant("(sa(us))", (label, patterns))

    handle = bus.call_sync(
        "org.freedesktop.portal.Desktop",
        "/org/freedesktop/portal/desktop",
        "org.freedesktop.portal.FileChooser",
        "OpenFile",
        GLib.Variant("(ssa{sv})", ("", args.title, options)),
        None,
        Gio.DBusCallFlags.NONE,
        -1,
        None,
    ).unpack()[0]

    # Portals predating the token convention answer on a path of their choosing.
    if handle != predicted:
        subscribe(handle)

    GLib.timeout_add_seconds(ANSWER_TIMEOUT_SEC, loop.quit)
    loop.run()

    for uri in uris:
        print(GLib.filename_from_uri(uri)[0])

    return 0 if uris else EXIT_NOTHING_PICKED


if __name__ == "__main__":
    try:
        sys.exit(main())
    except GLib.Error as error:
        print("eshos-file-select: %s" % error.message, file=sys.stderr)
        sys.exit(EXIT_CHOOSER_FAILED)
ESHOS_FILE

# source: desktop/bin/eshos-icons-remove
put 755 /usr/share/eshos/bin/eshos-icons-remove <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Remove a user-installed icon set
# eshos:args=[icon-set-name]
# eshos:examples=eshos icons remove "Example"

SETS_DIR="$HOME/.config/eshos/icons"

if [[ -z $1 ]]; then
  mapfile -t extra_sets < <(find "$SETS_DIR" -mindepth 1 -maxdepth 1 -type d ! -xtype l -printf '%f\n' 2>/dev/null)

  if (( ${#extra_sets[@]} > 0 )); then
    mapfile -t extra_sets < <(printf '%s\n' "${extra_sets[@]}" | sort)
    SET_NAME=$(eshos-menu-select "$(eshos-i18n icons.removeExtraTitle)" "${extra_sets[@]}" -- --width 520 --maxheight 520)
  else
    echo "No extra icon sets installed."
    [[ -t 1 ]] || eshos-notification-send "No extra icon sets installed."
    exit 1
  fi
else
  SET_NAME=$(tr '[:upper:]' '[:lower:]' <<<"$1" | tr ' ' '-')
fi

SET_PATH="$SETS_DIR/$SET_NAME"

# Ensure a set was named, and that the name cannot climb out of SETS_DIR on
# its way into the rm below.
if [[ -z $SET_NAME || $SET_NAME == .* || $SET_NAME == */* ]]; then
  exit 1
fi

if [[ ! -d $SET_PATH ]]; then
  echo "Error: Icon set '$SET_NAME' not found."
  exit 1
fi

# The set goes, and the selection is checked and cleared, under the lock
# eshos-icons-set picks under and eshos-theme-set-icons draws under. A pick
# made at the same moment then lands before this or after it, never between
# the check and the clear, where it would be wiped. The lock is let go before
# the draw below takes it.
CURRENT="$HOME/.local/state/eshos/current"
mkdir -p "$CURRENT"
exec 7>"$CURRENT/.icons.lock"
flock 7

rm -rf "$SET_PATH"

# The set in use is drawn again without what was removed. A set of the user's
# own is gone, so the default takes over; one laid over a built-in set leaves
# that set as eshOS ships it.
redraw=false
if [[ $(eshos-icons-current --id) == "$SET_NAME" ]]; then
  [[ -d $ESHOS_PATH/icons/$SET_NAME ]] || rm -f "$CURRENT/icons.name"
  redraw=true
fi

exec 7>&-

if [[ $redraw == "true" ]]; then
  eshos-theme-set-icons
fi

eshos-notification-send "$(eshos-i18n icons.removed)" "$SET_NAME" || true
echo "Removed $SET_NAME"
ESHOS_FILE

# source: desktop/bin/eshos-menu
put 755 /usr/share/eshos/bin/eshos-menu <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Control the eshOS menu (toggle / summon / close / refresh)
# eshos:args=[toggle|summon|close|refresh|ping] [route]
# eshos:examples=eshos menu | eshos menu toggle system | eshos menu summon appearance.theme | eshos menu refresh

# Thin wrapper around the standard plugin IPC surface. The menu is the
# first-party `eshos.menu` plugin; routes are passed as JSON payload.

set -euo pipefail

verb="${1-toggle}"
route="${2-root}"

menu_payload() {
  jq -nc --arg menu "$1" '{ menu: $menu }'
}

# The island draws the menu in place of eshos.menu, which is then switched off.
island() {
  eshos-shell guilhermerisu.island "$@" >/dev/null 2>&1
}

case "$verb" in
  toggle) island toggleMenu "$route" && exit 0 ;;
  summon) island openMenu "$route" && exit 0 ;;
  close) island closeMenu && exit 0 ;;
  # The island reads the menu files afresh by itself.
  refresh | ping) island closeMenu && exit 0 ;;
esac

case "$verb" in
  toggle)
    exec eshos-shell shell toggle eshos.menu "$(menu_payload "$route")"
    ;;
  summon)
    exec eshos-shell shell summon eshos.menu "$(menu_payload "$route")"
    ;;
  close)
    exec eshos-shell shell hide eshos.menu
    ;;
  refresh | ping)
    exec eshos-shell shell call eshos.menu "$verb" "{}"
    ;;
  -h | --help | help)
    cat <<USAGE
Usage: eshos menu [verb] [route]

Verbs:
  toggle [route]   Open the menu at <route>, or close it if already open. Default verb.
  summon [route]   Always open the menu (no close-if-visible toggle).
  close            Close the menu if it is visible.
  refresh          Re-parse the menu JSONC files.
  ping             Health check.

Route is an item id (e.g. setup.power) or alias (e.g. power). Defaults to
"root", which opens the top-level menu.
USAGE
    exit 0
    ;;
  *)
    echo "eshos-menu: unknown verb '$verb'. Try 'eshos menu --help'." >&2
    exit 2
    ;;
esac
ESHOS_FILE

# source: desktop/bin/eshos-menu-input
put 755 /usr/share/eshos/bin/eshos-menu-input <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Prompt for text input from a menu
# eshos:group=menu
# eshos:name=input
# eshos:args=prompt [menu args...]
# eshos:examples=eshos menu input Reminder|eshos-menu-input "Reminder in minutes" --width 400

set -euo pipefail

prompt="${1:-Input}"
if (( $# > 0 )); then
  shift
fi

menu_width=""

while (( $# > 0 )); do
  case "$1" in
    --width)
      shift
      if (( $# == 0 )); then
        echo "eshos-menu-input: --width requires a value" >&2
        exit 1
      fi
      menu_width="$1"
      ;;
  esac
  shift
done

work_dir=$(mktemp -d)
selection_file="$work_dir/selection"
done_file="$work_dir/done"
: >"$selection_file"
trap 'rm -rf "$work_dir"' EXIT

payload=$(jq -nc \
  --arg prompt "$prompt" \
  --arg selectionFile "$selection_file" \
  --arg doneFile "$done_file" \
  --arg width "$menu_width" \
  '
    {
      mode: "input",
      prompt: $prompt,
      selectionFile: $selectionFile,
      doneFile: $doneFile
    }
    + (if ($width | length) > 0 then { width: ($width | tonumber? // 0 | trunc) } else {} end)
  ')

reply=$(eshos-shell shell summon eshos.menu "$payload") || exit 2

# The old menu is off where the island has replaced it: ask on the island.
if [[ $reply != ok ]]; then
  source "$ESHOS_PATH/default/notch-bin/notch-lib.sh"
  : >"$work_dir/in"
  island_answer "$prompt" "$work_dir" "gum input --header $(printf '%q' "$prompt")"
  exit
fi

while [[ ! -e $done_file ]]; do
  sleep 0.05
done

if [[ -s $selection_file ]]; then
  cat "$selection_file"
else
  exit 1
fi
ESHOS_FILE

# source: desktop/bin/eshos-menu-keybindings
put 755 /usr/share/eshos/bin/eshos-menu-keybindings <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Display Hyprland keybindings defined in your configuration using an interactive search menu.

# `hyprctl binds` cannot say what a Lua bind runs: Hyprland 0.56 reports it as
# dispatcher __lua, 0.57 as HL.Dispatcher(<name>) or function: 0x... with a
# display-only number. Keep a lightweight source-derived cache so the menu can
# still show and dispatch those bindings.
declare -A LUA_BIND_KEY_MAP
declare -A LUA_BIND_DISPATCHER_MAP
declare -A LUA_BIND_ARG_MAP

# A platform package can name keys the way its keyboards print them: one
# "<keysym> <name>" per line (on a MacBook, XF86MonBrightnessUp is F2), in the
# fixed platform root, which no environment variable moves.
key_names_file=/usr/share/eshos-platform/key-names

# The leading layout and variant, which Hyprland resolves bindings against.
# Only names XKB could know pass, since they end up on a command line.
leading_keyboard() {
  local option raw value
  for option in kb_layout kb_variant; do
    raw=$(hyprctl -j getoption "input:$option" 2>/dev/null)
    value=""
    if [[ $raw =~ \"str\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]]; then
      value=${BASH_REMATCH[1]}
    fi
    value=${value%%,*}
    [[ $value =~ ^[A-Za-z0-9_-]*$ ]] || value=""
    printf '%s\n' "$value"
  done
}

# Hyprland reports XKB keycodes for code: bindings. Resolve them to symbols
# via the compiled keymap, with a small fallback for common keys so the menu
# remains readable if xkbcli cannot resolve a symbol.
parse_keycodes() {
  local layout variant
  { read -r layout; read -r variant; } < <(leading_keyboard)

  awk -v key_names="$key_names_file" -v layout="$layout" -v variant="$variant" '
    BEGIN {
      while ((getline line < key_names) > 0) {
        # Blanks around a line and a CRLF line end read the same, as in
        # displays.conf.
        gsub(/^[ \t\r]+|[ \t\r]+$/, "", line)
        if (split(line, name_parts, /[ \t]+/) == 2 && name_parts[1] ~ /^[A-Za-z0-9_]+$/ && name_parts[2] ~ /^[A-Za-z0-9_]+$/) key_name[name_parts[1]] = name_parts[2]
      }
      close(key_names)

      split("10=1 11=2 12=3 13=4 14=5 15=6 16=7 17=8 18=9 19=0 20=MINUS 21=EQUAL 59=COMMA 60=PERIOD 61=SLASH", fallbacks, " ")
      for (i in fallbacks) {
        separator = index(fallbacks[i], "=")
        keycode_symbol[substr(fallbacks[i], 1, separator - 1)] = substr(fallbacks[i], separator + 1)
      }

      # Name each key by what the leading layout prints on it: on JIS the key
      # right of 0 is ^, not =. </dev/null keeps xkbcli from consuming the
      # binding records on stdin.
      keymap_cmd = "xkbcli compile-keymap"
      if (layout != "") keymap_cmd = keymap_cmd " --layout " layout
      if (layout != "" && variant != "") keymap_cmd = keymap_cmd " --variant " variant
      keymap_cmd = keymap_cmd " </dev/null"
      section = ""
      while ((keymap_cmd | getline line) > 0) {
        if (line ~ /xkb_keycodes/) { section = "codes"; continue }
        if (line ~ /xkb_symbols/)  { section = "syms";  continue }
        if (section == "codes" && match(line, /<([A-Za-z0-9_]+)>\s*=\s*([0-9]+)\s*;/, m)) code_by_name[m[1]] = m[2]

        # A key whose type xkbcli spells out puts its symbols on a line of
        # their own, so remember the key the block opened on and read them off
        # when they arrive: the German ß right of 0 is written that way.
        if (section == "syms") {
          if (match(line, /key\s*<([A-Za-z0-9_]+)>\s*\{\s*\[\s*([^, \]]+)/, m)) {
            sym_by_name[m[1]] = m[2]
            open_key = ""
          } else if (match(line, /key\s*<([A-Za-z0-9_]+)>\s*\{/, m)) {
            open_key = m[1]
          } else if (open_key != "" && match(line, /symbols\[[^\]]*\]\s*=\s*\[\s*([^, \]]+)/, m)) {
            sym_by_name[open_key] = m[1]
            open_key = ""
          }
        }
      }
      close(keymap_cmd)

      for (name in code_by_name) {
        code = code_by_name[name]
        symbol = sym_by_name[name]
        if (code != "" && symbol != "" && symbol != "NoSymbol") keycode_symbol[code] = toupper(symbol)
      }

      # Read off the keysym rather than the keycode, so the key left of 1 reads
      # as the symbol printed on it whichever key the active layout puts it on.
      # Plain punctuation words like MINUS stay; keysym names nobody would
      # recognize on their keyboard, like TWOSUPERIOR, read as the symbol.
      split("GRAVE=~ DEAD_GRAVE=~ ASCIICIRCUM=^ DEAD_CIRCUMFLEX=^ ONEHALF=½ SECTION=§ TWOSUPERIOR=² MASCULINE=º BAR=| PLUS=+ ASTERISK=* PARENRIGHT=) DEAD_ACUTE=´ EXCLAMDOWN=¡ GUILLEMOTLEFT=« SSHARP=ß IGRAVE=Ì UDIAERESIS=Ü OACUTE=Ó EXCLAM=!", printed_symbols, " ")
      for (i in printed_symbols) {
        separator = index(printed_symbols[i], "=")
        printed[substr(printed_symbols[i], 1, separator - 1)] = substr(printed_symbols[i], separator + 1)
      }
      for (code in keycode_symbol) {
        if (keycode_symbol[code] in printed) keycode_symbol[code] = printed[keycode_symbol[code]]
      }

      mouse_symbol["272"] = "LEFT MOUSE BUTTON"
      mouse_symbol["273"] = "RIGHT MOUSE BUTTON"
      mouse_symbol["274"] = "MIDDLE MOUSE BUTTON"
    }
    {
      if (match($0, /code:([0-9]+)/, match_parts)) {
        code = match_parts[1]
        symbol = keycode_symbol[code]
        if (symbol == "") symbol = "code:" code
        sub("code:" code, symbol)
      } else if (match($0, /mouse:([0-9]+)/, match_parts)) {
        code = match_parts[1]
        symbol = mouse_symbol[code]
        if (symbol == "") symbol = "mouse:" code
        sub("mouse:" code, symbol)
      } else if ((first = index($0, "\x1f")) > 0) {
        # Only the key (the second field) is renamed: the description, the
        # dispatcher and its argument are left as they are.
        rest = substr($0, first + 1)
        second = index(rest, "\x1f")
        key = second > 0 ? substr(rest, 1, second - 1) : rest
        if (key in key_name) $0 = substr($0, 1, first) key_name[key] (second > 0 ? substr(rest, second) : "")
      }

      print
    }
  '
}

# Supplement `hyprctl binds` for Lua-only binds that Hyprland currently
# reports as dispatcher __lua and without their original key for code: binds.
build_lua_bind_cache() {
  local modmask description key dispatcher arg cache_key

  eshos-cmd-present lua || return 0

  while IFS=$'\t' read -r modmask description key dispatcher arg; do
    [[ -z $modmask || -z $description || -z $key ]] && continue

    LUA_BIND_KEY_MAP["$modmask,$description"]="$key"
    cache_key="$modmask,$description,$key"
    LUA_BIND_DISPATCHER_MAP["$cache_key"]="$dispatcher"
    LUA_BIND_ARG_MAP["$cache_key"]="$arg"
  done < <(
    # A config the stub cannot satisfy must not leave a runaway lua behind after
    # the menu closes, so the scan is time-boxed. -E keeps LUA_INIT and LUA_PATH
    # from the environment out of the scan, which loads the user's config.
    timeout 10 lua -E - <<'LUA'
local modifiers = { SHIFT = 1, CTRL = 4, CONTROL = 4, ALT = 8, SUPER = 64 }

local function split_keys(keys)
  local modmask = 0
  local key = ""

  for part in string.gmatch(tostring(keys or ""), "[^+]+") do
    local value = part:gsub("^%s+", ""):gsub("%s+$", "")
    local modifier = modifiers[string.upper(value)]

    if modifier then
      modmask = modmask + modifier
    else
      key = value
    end
  end

  return modmask, key
end

local function lua_literal(value)
  local value_type = type(value)

  if value_type == "string" then
    return string.format("%q", value)
  elseif value_type == "number" or value_type == "boolean" then
    return tostring(value)
  elseif value_type == "table" then
    local parts = {}
    local keys = {}
    local array_length = #value

    for index = 1, array_length do
      parts[#parts + 1] = lua_literal(value[index])
    end

    for key in pairs(value) do
      if not (type(key) == "number" and key >= 1 and key <= array_length and math.floor(key) == key) then
        keys[#keys + 1] = key
      end
    end

    table.sort(keys, function(left, right)
      return tostring(left) < tostring(right)
    end)

    for _, key in ipairs(keys) do
      local key_prefix
      if type(key) == "string" and key:match("^[%a_][%w_]*$") then
        key_prefix = key .. " = "
      else
        key_prefix = "[" .. lua_literal(key) .. "] = "
      end

      parts[#parts + 1] = key_prefix .. lua_literal(value[key])
    end

    return "{ " .. table.concat(parts, ", ") .. " }"
  elseif value_type == "nil" then
    return "nil"
  else
    return "nil"
  end
end

local function call_expression(path, ...)
  local args = {}

  for index = 1, select("#", ...) do
    args[index] = lua_literal(select(index, ...))
  end

  return path .. "(" .. table.concat(args, ", ") .. ")"
end

local function dispatcher(kind, arg, expr)
  return {
    __eshos_dispatcher = true,
    kind = kind or "",
    arg = arg or "",
    expr = expr or "",
  }
end

local function dsp_proxy(path)
  return setmetatable({ path = path }, {
    __index = function(self, key)
      return dsp_proxy(self.path .. "." .. tostring(key))
    end,
    __call = function(self, ...)
      local first_arg = ...
      local expr = call_expression(self.path, ...)

      if self.path == "hl.dsp.exec_cmd" and type(first_arg) == "string" then
        return dispatcher("exec", first_arg, expr)
      end

      return dispatcher("lua", expr, expr)
    end,
  })
end

-- Stand-in for every Hyprland value the config reads while we only want its
-- binds. It has to be safe for the loops and comparisons user configs run at
-- load time: `ipairs` over it yields nothing (below), and comparisons,
-- arithmetic, and concatenation degrade to harmless values instead of raising
-- and aborting the scan halfway through the config.
local noop
noop = setmetatable({}, {
  -- A collection answers its first index and `list[#list]` (which is 0) with a
  -- stand-in and every other number with nil, so `while list[i] do` ends.
  __index = function(_, key)
    if type(key) == "number" and key ~= 1 and key ~= 0 then
      return nil
    end

    return noop
  end,
  __call = function()
    return noop
  end,
  __len = function()
    return 0
  end,
  __lt = function()
    return false
  end,
  __le = function()
    return false
  end,
  __unm = function()
    return 0
  end,
  __add = function()
    return 0
  end,
  __sub = function()
    return 0
  end,
  __mul = function()
    return 0
  end,
  __div = function()
    return 0
  end,
  __mod = function()
    return 0
  end,
  __idiv = function()
    return 0
  end,
  __pow = function()
    return 0
  end,
  __concat = function(left, right)
    if rawequal(left, noop) then
      return tostring(right)
    end

    return tostring(left)
  end,
  __tostring = function()
    return ""
  end,
})

-- A stub collection is empty to `ipairs`, so a loop over it never runs its
-- body against stand-in values.
local raw_ipairs = ipairs
function ipairs(list)
  if rawequal(list, noop) then
    return function() end, list, 0
  end

  return raw_ipairs(list)
end

hl = setmetatable({
  dsp = dsp_proxy("hl.dsp"),
  bind = function(keys, bind_dispatcher, opts)
    opts = opts or {}

    if opts.description and opts.description ~= "" then
      local modmask, key = split_keys(keys)
      local kind = ""
      local arg = ""

      if type(bind_dispatcher) == "table" and bind_dispatcher.__eshos_dispatcher then
        kind = bind_dispatcher.kind or ""
        arg = bind_dispatcher.arg or bind_dispatcher.expr or ""
      elseif type(bind_dispatcher) == "string" and bind_dispatcher ~= "" then
        kind = "exec"
        arg = bind_dispatcher
      elseif o and o.bind_commands and o.bind_commands[bind_dispatcher] then
        kind = "exec"
        arg = o.bind_commands[bind_dispatcher]
      elseif o and o.bind_expressions and o.bind_expressions[bind_dispatcher] then
        kind = "lua"
        arg = o.bind_expressions[bind_dispatcher]
      end

      print(table.concat({ tostring(modmask), opts.description, key, kind, arg }, "\t"))
    end

    return noop
  end,
  get_config = function()
    return nil
  end,
}, {
  __index = function()
    return noop
  end,
})

local config = os.getenv("HOME") .. "/.config/hypr/hyprland.lua"
local file = io.open(config, "r")

if file then
  file:close()
  -- Stops a runaway loop in the config long before the timeout above, which
  -- stays the backstop for one the hook cannot reach, such as in a coroutine.
  debug.sethook(function()
    error("instruction limit exceeded")
  end, "", 50000000)
  local ok, err = pcall(dofile, config)
  debug.sethook()
  if not ok and os.getenv("DEBUG") == "1" then
    io.stderr:write("[DEBUG] lua bind scan failed: " .. tostring(err) .. "\n")
  end
end
LUA
  )
}

declare -A MODMASK_TEXT=(
  [0]=""
  [1]="SHIFT"
  [4]="CTRL"
  [5]="SHIFT CTRL"
  [8]="ALT"
  [9]="SHIFT ALT"
  [12]="CTRL ALT"
  [13]="SHIFT CTRL ALT"
  [64]="SUPER"
  [65]="SUPER SHIFT"
  [68]="SUPER CTRL"
  [69]="SUPER SHIFT CTRL"
  [72]="SUPER ALT"
  [73]="SUPER SHIFT ALT"
  [76]="SUPER CTRL ALT"
  [77]="SUPER SHIFT CTRL ALT"
)

modmask_to_text() {
  printf '%s' "${MODMASK_TEXT[$1]-$1}"
}

# Fetch dynamic keybindings from Hyprland.
#
# Also do some pre-processing:
# - Fill missing Lua code:... keys and __lua dispatch metadata from the Lua source cache
# - Remove standard eshOS bin path prefix
# - Map numeric modifier key mask to a textual rendition
# - Output unit-separated values that the parser can understand
dynamic_bindings() {
  local modmask key keycode description dispatcher arg modifiers cache_key lua_bind

  # Parse the plain `hyprctl binds` output rather than `hyprctl -j binds`:
  # Hyprland 0.56.0 emits invalid JSON for binds (misaligned fields in
  # bindsRequest), and older versions broke on quotes in bind args.
  hyprctl binds | awk '
    function emit() {
      if (!seen) return
      seen = 0
      printf "%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n", f["modmask"], f["key"], f["keycode"], f["description"], f["dispatcher"], f["arg"]
    }
    /^bind/ { emit(); seen = 1; delete f; next }
    seen && match($0, /^\t[a-z]+: /) { f[substr($0, 2, RLENGTH - 3)] = substr($0, RLENGTH + 1) }
    END { emit() }
  ' |
    while IFS=$'\x1f' read -r modmask key keycode description dispatcher arg; do
      # Lua binds report their full display key ("SUPER + code:20"); the
      # modifiers are already carried separately in modmask.
      key="${key##* + }"

      if [[ -z $key && $keycode != "0" ]]; then
        key="code:$keycode"
      fi

      if [[ -z $key && -n $description ]]; then
        key="${LUA_BIND_KEY_MAP["$modmask,$description"]}"
      fi

      lua_bind=false
      [[ $dispatcher == "__lua" || $dispatcher == HL.Dispatcher\(*\) || $dispatcher == "function: 0x"* ]] && lua_bind=true

      # A Lua bind the source does not explain runs nothing, never its reported name.
      if [[ $lua_bind == true ]]; then
        cache_key="$modmask,$description,$key"
        dispatcher="${LUA_BIND_DISPATCHER_MAP["$cache_key"]}"
        arg="${LUA_BIND_ARG_MAP["$cache_key"]}"
      fi

      [[ -z $description && $lua_bind == true ]] && continue

      # The Copilot key just duplicates an existing binding, so keep it hidden
      [[ $key == "code:201" ]] && continue

      case "$key" in
        comma) key="COMMA" ;;
        grave) key="~" ;;
        period) key="PERIOD" ;;
        minus) key="MINUS" ;;
        equal) key="EQUAL" ;;
        slash) key="SLASH" ;;
      esac

      modifiers=${MODMASK_TEXT[$modmask]-$modmask}
      arg="${arg//~\/.local\/share\/eshos\/bin\//}"

      printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\n' "$modifiers" "$key" "$description" "$dispatcher" "$arg"
    done
}

# Hardcoded bindings, like the copy-url extension and such
static_bindings() {
  printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\n' "SHIFT ALT" "L" "Copy URL from Web App" "sendshortcut" "SHIFT ALT,L,"
  printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\n' "SHIFT ALT" "D" "Download Video from Web App" "sendshortcut" "SHIFT ALT,D,"
}

# Actions eshOS binds to a second chord meant as an alternative, named one at
# a time. A rule would be wrong here: Alt + Tab and Shift + Alt + Tab both say
# "Reveal active window on top" while cycling opposite ways, and a media key is
# nobody's idea of an alternative to a Super chord. Only chords a user reaches
# for interchangeably belong on one row.
alternative_chord_actions() {
  cat <<'ACTIONS'
Close window
Calculator
ACTIONS
}

# Parse and format keybindings
#
# `awk` does the heavy lifting:
# - Set the field separator to the unit separator, so commas stay in descriptions.
# - Joins the key combination (e.g., "SUPER + Q").
# - Joins the command that the key executes.
# - Puts an action's alternative chord on the row with the first one.
# - Prints display text and dispatch metadata as tab-separated fields.
parse_binding_records() {
  awk -F $'\x1f' -v alternatives="$(alternative_chord_actions)" '
BEGIN {
    # The column every row pads its chords to. Nothing is allowed past it: the
    # menu renders in monospace, and a row that overruns pushes its arrow out
    # of a column the eye reads straight down.
    column = 35;

    split(alternatives, named, "\n");
    for (i in named) {
        if (named[i] != "") shares_a_row[named[i]] = 1;
    }
}
{
    # Combine the modifier and key (first two fields)
    key_combo = $1 " + " $2;

    # Clean up: strip leading "+" if present, trim spaces
    gsub(/^[ \t]*\+?[ \t]*/, "", key_combo);
    gsub(/[ \t]+$/, "", key_combo);

    # Use description, if set
    action = $3;
    dispatcher = $4;

    arg = $5;

    if (action == "") {
        # Reconstruct the command from the remaining fields
        for (i = 4; i <= NF; i++) {
            action = action $i (i < NF ? "," : "");
        }

        # Clean up trailing commas, remove leading "exec, ", and trim
        sub(/,$/, "", action);
        gsub(/(^|,)[[:space:]]*exec[[:space:]]*,?/, "", action);
        gsub(/(^|[[:space:]])uwsm(-app| app)[[:space:]]+--[[:space:]]+/, "", action);
        gsub(/^[ \t]+|[ \t]+$/, "", action);
        gsub(/[ \t]+/, " ", key_combo);  # Collapse multiple spaces to one
    }

    # An alternative chord joins the row the first one opened: "SUPER + W /
    # SUPER + Q -> Close window". Both halves have to agree on what they run,
    # since a label is only what a chord is called; an unresolved dispatcher
    # says nothing at all, so it never counts as agreement.
    if (action != "") {
        action_key = action SUBSEP dispatcher SUBSEP arg;
        together = "";

        if (action in shares_a_row && dispatcher != "" && action_key in leads) {
            together = chords[leads[action_key]] " / " key_combo;
        }

        if (together != "" && length(together) <= column) {
            chords[leads[action_key]] = together;
        } else {
            # Also the path a pair too wide for the column takes: two rows in
            # line beat one that juts out of it.
            entries++;
            chords[entries] = key_combo;
            actions[entries] = action;
            dispatchers[entries] = dispatcher;
            args[entries] = arg;
            leads[action_key] = entries;
        }
    }
}
END {
    for (entry = 1; entry <= entries; entry++) {
        printf "%-*s → %s\t%s\t%s\n", column, chords[entry], actions[entry], dispatchers[entry], args[entry];
    }
}'
}

prioritize_entries() {
  awk -F '\t' '
  {
    # Alternative chords are display only. Classifying on them would read
    # "SUPER SHIFT + RETURN / SUPER SHIFT + B" as the alternate browser chord
    # and drop the browser 20 rows down its own list, so match the chord that
    # leads the row and ignore the rest.
    line = $1
    sub(/ \/ [^→]*→/, " →", line)

    prio = 50
    if (match(line, /Keybindings/)) prio = 0
    if (match(line, /eshOS menu/))  prio = 1
    if (match(line, /Terminal/)) prio = 2
    if (match(line, /Browser/) && !match(line, /Browser[[:space:]]*\(/) && !match(line, /SUPER SHIFT.*\+.*B.*→.*Browser/)) prio = 3
    if (match(line, /File manager/) && !match(line, /File manager \(cwd\)/))  prio = 4
    if (match(line, /Launch apps/))  prio = 5
    if (match(line, /System menu/))  prio = 6
    if (match(line, /Theme menu/))  prio = 7
    if (match(line, /Full screen/))  prio = 8
    if (match(line, /Full width/))  prio = 9
    if (match(line, /Close window/))  prio = 10
    if (match(line, /Close all windows/))  prio = 11
    if (match(line, /Lock system/))  prio = 12
    if (match(line, /Toggle window floating/))  prio = 13
    if (match(line, /Toggle window split/))  prio = 14
    if (match(line, /Pop window/))  prio = 15
    if (match(line, /Universal/))  prio = 16
    if (match(line, /Clipboard/))  prio = 17
    if (match(line, /Audio controls/))  prio = 18
    if (match(line, /Bluetooth controls/))  prio = 19
    if (match(line, /Wifi controls/))  prio = 20
    if (match(line, /Emojis/))  prio = 21
    if (match(line, /Color picker/))  prio = 22
    if (match(line, /Screenshot/))  prio = 23
    if (match(line, /Screenrecording/))  prio = 24
    if (match(line, /Tmux/)) prio = 25
    if (match(line, /Herdr/)) prio = 26
    if (match(line, /SUPER SHIFT.*\+.*B.*→.*Browser/)) prio = 27
    if (match(line, /File manager \(cwd\)/))  prio = 28
    if (match(line, /(Switch|Next|Former|Previous).*workspace/))  prio = 29
    if (match(line, /Move window to workspace/))  prio = 30
    if (match(line, /Move window silently to workspace/))  prio = 31
    if (match(line, /Swap window/))  prio = 32
    if (match(line, /Focus/))  prio = 33
    if (match(line, /Move window$/))  prio = 34
    if (match(line, /Resize window/))  prio = 35
    if (match(line, /Expand window/))  prio = 36
    if (match(line, /Shrink window/))  prio = 37
    if (match(line, /scratchpad|Quake console/))  prio = 38
    if (match(line, /notification/))  prio = 39
    if (match(line, /Toggle window transparency/))  prio = 40
    if (match(line, /Toggle workspace gaps/))  prio = 41
    if (match(line, /Toggle nightlight/))  prio = 42
    if (match(line, /Toggle locking/))  prio = 43
    if (match(line, /group/))  prio = 94
    if (match(line, /Scroll active workspace/))  prio = 95
    if (match(line, /Cycle to/))  prio = 96
    if (match(line, /Reveal active/))  prio = 97
    if (match(line, /Apple Display/))  prio = 98
    if (match(line, /XF86/))  prio = 99
    if (match(line, /Tmux keybindings/)) prio = 100
    if (match(line, /Herdr keybindings/)) prio = 101

    # print "priority<TAB>record"
    printf "%d\t%s\n", prio, $0
  }' |
  sort -k1,1n -k2,2 |
  cut -f2-
}

# Drop repeated records while keeping the order Hyprland reported them in, so
# the chord a user declared first is the one that leads a merged entry.
# The bindings describe themselves in English; show the descriptions in the
# eshOS language from default/i18n/<code>/keybindings.json. One with a
# number in it ("Switch to workspace 3") matches its catalog pattern
# ("Switch to workspace %1"). A description the catalog doesn't know, like
# one a user wrote, shows as written. Runs after the English ordering, and
# only touches the text after the arrow, so columns and dispatch hold.
translate_binding_records() {
  local language catalog
  language=$(eshos-language 2>/dev/null) || language=en
  catalog=$ESHOS_PATH/default/i18n/$language/keybindings.json
  if [[ $language == "en" || ! -f $catalog ]]; then
    cat
    return
  fi

  jq -R -r --slurpfile catalog "$catalog" '
    $catalog[0] as $strings
    | split("\t") as $fields
    | ($fields[0] | split(" → ")) as $parts
    | if ($parts | length) < 2 then . else
        ($parts[1:] | join(" → ")) as $action
        | [$action | scan("[0-9]+")] as $numbers
        | (reduce range(0; $numbers | length) as $i ($action; sub("(?<![%0-9])[0-9]+"; "%\($i + 1)"))) as $pattern
        | ($strings[$action] // (if ($numbers | length) > 0 then $strings[$pattern] else null end)) as $found
        | if ($found | type) != "string" or $found == "" then . else
            (reduce range(0; $numbers | length) as $i ($found; gsub("%\($i + 1)"; $numbers[$i]))) as $shown
            | ([$parts[0] + " → " + $shown] + $fields[1:]) | join("\t")
          end
      end
  '
}

dedupe_binding_records() {
  awk '!seen[$0]++'
}

output_binding_records_uncached() {
  local dynamic

  build_lua_bind_cache
  dynamic=$(dynamic_bindings)

  {
    [[ -n $dynamic ]] && printf '%s\n' "$dynamic"
    static_bindings
  } |
    dedupe_binding_records |
    parse_keycodes |
    parse_binding_records |
    prioritize_entries |
    translate_binding_records

  # Fail when Hyprland reported no binds so the fallout of a broken hyprctl
  # is never cached.
  [[ -n $dynamic ]]
}

keybindings_cache_key() {
  local lang hash _ batch f
  lang=$(eshos-language 2>/dev/null) || lang=""

  # Fetch all Hyprland state in one batched IPC call (falls back to separate
  # calls for older Hyprland or test stubs that don't handle --batch).
  batch=$(hyprctl --batch "j/getoption input:kb_layout ; j/getoption input:kb_variant ; devices ; binds" 2>/dev/null || true)

  read -r hash _ < <(
    {
      printf 'v23\n'
      printf '%s\n' "$lang"
      [[ -n $lang ]] && cat "$ESHOS_PATH/default/i18n/$lang/keybindings.json" 2>/dev/null
      cat "$key_names_file" 2>/dev/null
      # Hyprland reports Lua binds only by an opaque dispatcher/number, so
      # editing a Lua bind's command leaves `hyprctl binds` unchanged. Hash the
      # Lua config files (including nested regional bindings) scanned by
      # build_lua_bind_cache() too.
      shopt -s nullglob globstar
      for f in "$HOME/.config/hypr"/**/*.lua "$ESHOS_PATH/default/hypr/bindings.lua" "$ESHOS_PATH/default/hypr/bindings"/**/*.lua; do
        [[ -f $f && -r $f ]] || continue
        printf 'lua:%s\n' "$f"
        cat "$f"
      done
      if [[ -n $batch ]]; then
        printf '%s\n' "$batch"
      else
        leading_keyboard
        hyprctl devices 2>/dev/null | grep -F 'active keymap:'
        hyprctl binds 2>/dev/null
      fi
    } | sha256sum
  )
  printf '%s\n' "$hash"
}

refresh_keybindings_cache() {
  local cache_dir="$1"
  local cache_file="$2"
  local cache_name="$3"
  local tmp_file

  tmp_file=$(mktemp "$cache_dir/keybindings.XXXXXX") || return 1

  if output_binding_records_uncached >"$tmp_file"; then
    mv "$tmp_file" "$cache_file"
    find "$cache_dir" -maxdepth 1 -type f -name 'keybindings-*.records' ! -name "$cache_name" -delete 2>/dev/null || true
  else
    rm -f "$tmp_file"
    return 1
  fi
}

output_binding_records() {
  local cache_dir cache_file cache_name

  cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/eshos"
  cache_name="keybindings-$(keybindings_cache_key).records"
  cache_file="$cache_dir/$cache_name"

  if [[ -s $cache_file ]]; then
    cat "$cache_file"
  elif mkdir -p "$cache_dir" 2>/dev/null && refresh_keybindings_cache "$cache_dir" "$cache_file" "$cache_name"; then
    cat "$cache_file"
  else
    output_binding_records_uncached
  fi
}

output_keybindings() {
  output_binding_records | cut -f1
}

trim() {
  local value="$1"

  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"

  printf '%s\n' "$value"
}

lua_string() {
  jq -Rnr --arg value "$1" '$value | @json'
}

dispatch_lua_expression() {
  local expression="$1"
  local output status

  output=$(hyprctl dispatch "$expression" 2>&1)
  status=$?

  if (( status == 0 )) && [[ -z $output || $output == "ok" ]]; then
    [[ -n $output ]] && printf '%s\n' "$output"
    return 0
  fi

  return 1
}

dispatch_exec_binding() {
  local command="$1"

  dispatch_lua_expression "hl.dsp.exec_cmd($(lua_string "$command"))" || hyprctl dispatch exec "$command"
}

dispatch_sendshortcut_binding() {
  local arg="$1"
  local mods key window rest

  IFS=, read -r mods key window rest <<<"$arg"
  mods=$(trim "$mods")
  key=$(trim "$key")
  window=$(trim "$window")

  [[ -z $window ]] && window="activewindow"

  if [[ -n $key ]] && dispatch_lua_expression "hl.dsp.send_key_state({ mods = $(lua_string "$mods"), key = $(lua_string "$key"), state = \"down\", window = $(lua_string "$window") })"; then
    sleep 0.05
    dispatch_lua_expression "hl.dsp.send_key_state({ mods = $(lua_string "$mods"), key = $(lua_string "$key"), state = \"up\", window = $(lua_string "$window") })"
    return
  fi

  hyprctl dispatch sendshortcut "$arg"
}

dispatch_binding() {
  local dispatcher="$1"
  local arg="$2"

  case "$dispatcher" in
    exec)
      [[ -n $arg ]] && dispatch_exec_binding "$arg"
      ;;
    sendshortcut)
      [[ -n $arg ]] && dispatch_sendshortcut_binding "$arg"
      ;;
    lua)
      [[ -n $arg ]] && hyprctl dispatch "$arg"
      ;;
    "") return 1 ;;
    *)
      if [[ -n $arg ]]; then
        hyprctl dispatch "$dispatcher" "$arg"
      else
        hyprctl dispatch "$dispatcher"
      fi
      ;;
  esac
}

if [[ ${1:-} == "--print" || ${1:-} == "-p" ]]; then
  output_keybindings
elif [[ ${1:-} == "--records" ]]; then
  output_binding_records
elif [[ ${1:-} == "--dispatch" ]]; then
  dispatch_binding "${2:-}" "${3:-}"
elif eshos-shell guilhermerisu.island show keybinds >/dev/null 2>&1; then
  :
elif eshos-shell shell toggle eshos.menu '{"mode":"keybindings"}' >/dev/null 2>&1; then
  :
else
  records=$(output_binding_records)
  selection=$(cut -f1 <<<"$records" |
    eshos-menu-select "$(eshos-i18n keybindings.title)" -- --width 800 --height 500)

  if [[ -n $selection ]]; then
    record=$(awk -F '\t' -v selection="$selection" '$1 == selection { print; exit }' <<<"$records")
    dispatcher=$(cut -f2 <<<"$record")
    arg=$(cut -f3- <<<"$record")

    dispatch_binding "$dispatcher" "$arg"
  fi
fi
ESHOS_FILE

# source: desktop/bin/eshos-menu-select
put 755 /usr/share/eshos/bin/eshos-menu-select <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Pick one or multiple options from a menu
# eshos:group=menu
# eshos:name=select
# eshos:args=prompt [option...] [-- --multiple --selected <value> --on-change <command-json> --change-key <key> --width <pixels> --maxheight <pixels>]
# eshos:examples=eshos menu select Format jpg png|eshos-menu-select Resolution 4k 1080p 720p -- --width 400

# An option may lead with an icon, as "<glyph><TAB><label>", and may trail a
# subtext shown under the label, as "<glyph><TAB><label><TAB><subtext>". The
# menu shows the glyph but never returns it. A plain option returns the label
# alone; an option with a subtext returns "<label><TAB><subtext>", so callers
# with same-named rows get the subtext back as the stable key.

# With --multiple, clicking/Enter toggles rows and Apply returns a JSON array.
# --on-change takes a JSON command array; each toggle runs it with the selection
# JSON appended, applies immediately, and needs no Apply row. A successful
# command may print a JSON array of actual selections to update the checkmarks.
# --selected takes a returned value (label plus any subtext), and can be repeated.

set -euo pipefail

if (( $# < 1 )); then
  echo "Usage: eshos-menu-select <prompt> [option...] [-- menu args...]" >&2
  exit 1
fi

prompt="$1"
shift

options=()
menu_width=""
menu_maxheight=""
multiple=0
on_change="[]"
change_key=""
selected=()

while (( $# > 0 )); do
  if [[ $1 == "--" ]]; then
    shift
    while (( $# > 0 )); do
      case "$1" in
        --on-change)
          shift
          if (( $# == 0 )); then
            echo "eshos-menu-select: --on-change requires a JSON command array" >&2
            exit 1
          fi
          on_change="$1"
          ;;
        --change-key)
          shift
          if (( $# == 0 )); then
            echo "eshos-menu-select: --change-key requires a value" >&2
            exit 1
          fi
          change_key="$1"
          ;;
        --multiple)
          multiple=1
          ;;
        --selected)
          shift
          if (( $# == 0 )); then
            echo "eshos-menu-select: --selected requires a value" >&2
            exit 1
          fi
          selected+=("$1")
          ;;
        --width)
          shift
          if (( $# == 0 )); then
            echo "eshos-menu-select: --width requires a value" >&2
            exit 1
          fi
          menu_width="$1"
          ;;
        --height|--maxheight)
          arg="$1"
          shift
          if (( $# == 0 )); then
            echo "eshos-menu-select: $arg requires a value" >&2
            exit 1
          fi
          menu_maxheight="$1"
          ;;
      esac
      shift
    done
    break
  fi

  options+=("$1")
  shift
done

if (( ${#options[@]} == 0 )) && [[ ! -t 0 ]]; then
  mapfile -t options
fi

if (( ${#options[@]} == 0 )); then
  echo "Usage: eshos-menu-select <prompt> [option...] [-- menu args...]" >&2
  exit 1
fi

work_dir=$(mktemp -d)
selection_file="$work_dir/selection"
done_file="$work_dir/done"
: >"$selection_file"
trap 'rm -rf "$work_dir"' EXIT

payload=$(
  if (( ${#selected[@]} > 0 )); then
    printf '%s\0' "${selected[@]}"
  fi | jq -Rsc \
    --arg prompt "$prompt" \
    --arg selectionFile "$selection_file" \
    --arg doneFile "$done_file" \
    --arg width "$menu_width" \
    --arg maxHeight "$menu_maxheight" \
    --argjson multiple "$( (( multiple )) && echo true || echo false )" \
    --argjson onChange "$on_change" \
    --arg changeKey "$change_key" \
    '
      {
        mode: "select",
        prompt: $prompt,
        options: $ARGS.positional,
        multiple: $multiple,
        selected: (if length == 0 then [] else split("\u0000")[:-1] end),
        onChange: $onChange,
        changeKey: $changeKey,
        selectionFile: $selectionFile,
        doneFile: $doneFile
      }
      + (if ($width | length) > 0 then { width: ($width | tonumber? // 0 | trunc) } else {} end)
      + (if ($maxHeight | length) > 0 then { maxHeight: ($maxHeight | tonumber? // 0 | trunc) } else {} end)
    ' --args -- "${options[@]}"
)

reply=$(eshos-shell shell summon eshos.menu "$payload") || exit 2

# Where the island has replaced the old menu, it is switched off and draws
# nothing: ask on the island instead.
if [[ $reply != ok ]]; then
  source "$ESHOS_PATH/default/notch-bin/notch-lib.sh"
  # An option is shown without its icon; what it returns stays the same.
  shown=() values=()
  for option in "${options[@]}"; do
    IFS=$'\t' read -r first second third <<<"$option"
    if [[ -n $second ]]; then
      shown+=("$second${third:+  ·  $third}")
      values+=("$second${third:+$'\t'$third}")
    else
      shown+=("$first")
      values+=("$first")
    fi
  done
  printf '%s\n' "${shown[@]}" >"$work_dir/in"
  command="fzf --header $(printf '%q' "$prompt")"
  (( multiple )) && command+=" --multi"
  answer=$(island_answer "$prompt" "$work_dir" "$command") || exit 1
  picked=()
  while IFS= read -r line; do
    for i in "${!shown[@]}"; do
      [[ ${shown[i]} == "$line" ]] && { picked+=("${values[i]}"); break; }
    done
  done <<<"$answer"
  (( ${#picked[@]} > 0 )) || exit 1
  if (( multiple )); then
    jq -nc '$ARGS.positional' --args -- "${picked[@]}"
  else
    printf '%s\n' "${picked[0]}"
  fi
  exit 0
fi

while [[ ! -e $done_file ]]; do
  sleep 0.05
done

if [[ -s $selection_file ]]; then
  cat "$selection_file"
else
  exit 1
fi
ESHOS_FILE

# source: desktop/bin/eshos-theme-remove
put 755 /usr/share/eshos/bin/eshos-theme-remove <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Remove a user-installed theme
# eshos:args=[theme-name]
# eshos:examples=eshos theme remove "My Theme"

if [[ -z $1 ]]; then
  mapfile -t extra_themes < <(find ~/.config/eshos/themes -mindepth 1 -maxdepth 1 -type d ! -xtype l -printf '%f\n')

  if (( ${#extra_themes[@]} > 0 )); then
    mapfile -t extra_themes < <(printf '%s\n' "${extra_themes[@]}" | sort)
    THEME_NAME=$(eshos-menu-select "$(eshos-i18n theme.removeExtraTitle)" "${extra_themes[@]}" -- --width 520 --maxheight 520)
  else
    echo "No extra themes installed."
    [[ -t 1 ]] || eshos-notification-send "No extra themes installed."
    exit 1
  fi
else
  THEME_NAME="$1"
fi

THEMES_DIR="$HOME/.config/eshos/themes"

# The name eshos-theme-list shows (My Theme) finds its folder (my-theme) when no folder has that exact name.
if [[ ! -d $THEMES_DIR/$THEME_NAME && ! -d $ESHOS_PATH/themes/$THEME_NAME ]]; then
  THEME_NAME=$(echo "$THEME_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-')
fi
THEME_PATH="$THEMES_DIR/$THEME_NAME"

# Ensure a theme was set, and that the name cannot climb out of THEMES_DIR
# on its way into the rm below.
if [[ -z $THEME_NAME || $THEME_NAME == .* || $THEME_NAME == */* ]]; then
  exit 1
fi

# Check if theme exists before attempting removal
if [[ ! -d $THEME_PATH ]]; then
  if [[ -d $ESHOS_PATH/themes/$THEME_NAME ]]; then
    echo "Error: Theme '$THEME_NAME' comes with eshOS and cannot be removed."
  else
    echo "Error: Theme '$THEME_NAME' not found."
  fi
  exit 1
fi

# Now remove the theme directory for THEME_NAME
rm -rf "$THEME_PATH"
eshos-notification-send "$(eshos-i18n theme.removed)" "$THEME_NAME" || true
echo "Removed $THEME_NAME"
ESHOS_FILE

# source: desktop/bin/eshos-transcode
put 755 /usr/share/eshos/bin/eshos-transcode <<'ESHOS_FILE'
#!/bin/bash

# eshos:group=transcode
# eshos:name=
# eshos:summary=Transcode pictures and videos for sharing
# eshos:args=[--path path] [input] [format] [resolution]
# eshos:examples=eshos transcode|eshos transcode --path ~/Downloads|eshos transcode ~/Videos/demo.mov mp4 1080p|eshos transcode ~/Pictures/background.heic jpg medium

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  eshos transcode [--path path] [input] [format] [resolution]

With no input, pick a picture or video in the file picker, opened in --path
when provided. Then pick the output format and resolution.

Options:
  --path path  Open the file picker in this folder

Formats:
  Pictures: jpg, png
  Videos: mp4, gif

Resolutions:
  Pictures: high, medium, low
  Videos: 4k, 1080p, 720p
EOF
}

media_type() {
  local mime
  mime=$(file -b --mime-type "$1")

  case "$mime" in
  image/*) echo picture ;;
  video/*) echo video ;;
  *)
    echo "Unsupported file type: $mime" >&2
    return 1
    ;;
  esac
}

output_path() {
  local input="$1"
  local format="$2"
  local resolution="$3"
  local dir base stem

  dir=$(dirname -- "$input")
  base=$(basename -- "$input")
  stem="${base%.*}"

  printf '%s/%s-%s.%s' "$dir" "$stem" "$resolution" "$format"
}

transcode_picture() {
  local input="$1" format="$2" resolution="$3" output="$4"
  local resize

  case "$resolution" in
  high) resize='3160x>' ;;
  medium) resize='2160x>' ;;
  low) resize='1080x>' ;;
  *)
    echo "Invalid picture resolution: $resolution" >&2
    return 1
    ;;
  esac

  case "$format" in
  jpg)
    magick "$input" -resize "$resize" -quality 85 -strip "$output"
    ;;
  png)
    magick "$input" -resize "$resize" -strip -define png:compression-filter=5 \
      -define png:compression-level=9 \
      -define png:compression-strategy=1 \
      -define png:exclude-chunk=all \
      "$output"
    ;;
  *)
    echo "Invalid picture format: $format" >&2
    return 1
    ;;
  esac
}

transcode_video() {
  local input="$1" format="$2" resolution="$3" output="$4"
  local scale

  case "$resolution" in
  4k) scale='scale=-2:2160' ;;
  1080p) scale='scale=-2:1080' ;;
  720p) scale='scale=-2:720' ;;
  *)
    echo "Invalid video resolution: $resolution" >&2
    return 1
    ;;
  esac

  case "$format" in
  mp4)
    if [[ $resolution == "4k" ]]; then
      ffmpeg -i "$input" -vf "$scale" -c:v libx265 -preset slow -crf 24 -c:a aac -b:a 192k -movflags +faststart "$output"
    else
      ffmpeg -i "$input" -vf "$scale" -c:v libx264 -preset fast -crf 23 -c:a aac -b:a 192k -movflags +faststart "$output"
    fi
    ;;
  gif)
    ffmpeg -i "$input" -vf "fps=10,$scale:flags=lanczos,split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse" "$output"
    ;;
  *)
    echo "Invalid video format: $format" >&2
    return 1
    ;;
  esac
}

copy_to_clipboard() {
  local output="$1"
  local uri

  uri="file://$(jq -rn --arg path "$(realpath -- "$output")" '$path | split("/") | map(@uri) | join("/")')"
  printf '%s\n' "$uri" | wl-copy --type text/uri-list
}

main() {
  local input="" format="" resolution="" search_path=""
  local type output positional=()

  while (( $# > 0 )); do
    case "$1" in
    --path)
      shift
      (( $# > 0 )) || { echo "Missing value for --path" >&2; return 2; }
      search_path="$1"
      ;;
    --help | -h)
      usage
      return 0
      ;;
    --)
      shift
      positional+=("$@")
      break
      ;;
    --*)
      echo "Unknown option: $1" >&2
      usage >&2
      return 2
      ;;
    *)
      positional+=("$1")
      ;;
    esac
    shift
  done

  input="${positional[0]:-}"
  format="${positional[1]:-}"
  resolution="${positional[2]:-}"

  if [[ -z $input ]]; then
    # The file picker, not a list of names: folders and previews make a file easy to find.
    input=$(eshos-file-select --title "$(eshos-i18n transcode.pickInput)" --extensions "jpg jpeg png webp gif heic avif mp4 mov m4v mkv webm avi" \
      ${search_path:+--folder "$search_path"})
  fi

  [[ -n $input ]] || return 1
  [[ -f $input ]] || { echo "File not found: $input" >&2; return 1; }

  type=$(media_type "$input")

  if [[ -z $format ]]; then
    if [[ $type == "picture" ]]; then
      format=$(eshos-menu-select "$(eshos-i18n transcode.selectFormat)" jpg png)
    else
      format=$(eshos-menu-select "$(eshos-i18n transcode.selectFormat)" mp4 gif)
    fi
  fi

  # Picture qualities are words, so the menu shows them in the eshOS language
  # and maps the pick back to the value the transcoder takes.
  local high medium low choice
  high=$(eshos-i18n transcode.qualityHigh)
  medium=$(eshos-i18n transcode.qualityMedium)
  low=$(eshos-i18n transcode.qualityLow)

  if [[ -z $resolution ]]; then
    if [[ $type == "picture" ]]; then
      choice=$(eshos-menu-select "$(eshos-i18n transcode.selectResolution)" "$high" "$medium" "$low")
      case $choice in
        "$high") resolution=high ;;
        "$medium") resolution=medium ;;
        "$low") resolution=low ;;
      esac
    else
      resolution=$(eshos-menu-select "$(eshos-i18n transcode.selectResolution)" 4k 1080p 720p)
    fi
  fi

  output=$(output_path "$input" "$format" "$resolution")

  local resolution_label=$resolution
  case $resolution in
    high) resolution_label=$high ;;
    medium) resolution_label=$medium ;;
    low) resolution_label=$low ;;
  esac

  if [[ $type == "video" ]]; then
    eshos-notification-send -g  "$(eshos-i18n transcode.working)" "$(eshos-i18n transcode.workingBody "$(basename -- "$input")" "$format" "$resolution")"
    transcode_video "$input" "$format" "$resolution" "$output"
    copy_to_clipboard "$output"
    eshos-notification-send -g  "$(eshos-i18n transcode.done "$resolution" "$format")" "$(eshos-i18n transcode.saved)"
  else
    transcode_picture "$input" "$format" "$resolution" "$output"
    copy_to_clipboard "$output"
    eshos-notification-send -g  "$(eshos-i18n transcode.done "$resolution_label" "$format")" "$(eshos-i18n transcode.saved)"
  fi
}

main "$@"
ESHOS_FILE

# source: desktop/bin/eshos-tui-remove
put 755 /usr/share/eshos/bin/eshos-tui-remove <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Remove a terminal UI desktop launcher
# eshos:args=[name]

set -e

ICON_DIR="$HOME/.local/share/icons/hicolor/256x256/apps"
OLD_ICON_DIR="$HOME/.local/share/applications/icons"
DESKTOP_DIR="$HOME/.local/share/applications/"

TUIS=()
TUI_PATHS=()
while IFS= read -r -d '' file; do
  if grep -qE '^Exec=.*(\$TERMINAL|xdg-terminal-exec).*-e' "$file"; then
    TUIS+=("$(basename -- "${file%.desktop}")")
    TUI_PATHS+=("$file")
  fi
done < <(find "$DESKTOP_DIR" -name '*.desktop' -print0 2>/dev/null)

path_for_tui() {
  local wanted="$1" i
  for i in "${!TUIS[@]}"; do
    if [[ ${TUIS[$i]} == "$wanted" ]]; then
      printf '%s\n' "${TUI_PATHS[$i]}"
      return 0
    fi
  done
}

if (( $# == 0 )); then
  if ((${#TUIS[@]})); then
    mapfile -t SORTED_TUIS < <(printf '%s\n' "${TUIS[@]}" | sort)
    APP_NAME=$(eshos-menu-select "$(eshos-i18n tui.selectRemove)" "${SORTED_TUIS[@]}" -- --width 520 --maxheight 520)
  else
    echo "No TUIs to remove."
    [[ -t 1 ]] || eshos-notification-send "No TUIs to remove."
    exit 1
  fi
else
  APP_NAME="$*"
fi

if [[ -z $APP_NAME ]]; then
  echo "You must select a TUI to remove."
  exit 1
fi

desktop_file=$(path_for_tui "$APP_NAME")
if [[ -z $desktop_file && ( $APP_NAME == */* || $APP_NAME == "." || $APP_NAME == ".." ) ]]; then
  echo "Invalid TUI name: $APP_NAME" >&2
  exit 1
fi

safe_icon_name() {
  local name
  name=$(printf '%s\n' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed 's/[^[:alnum:]]\+/-/g; s/^-//; s/-$//')
  if [[ -n $name ]]; then
    printf '%s\n' "$name"
  else
    printf 'tui-%s\n' "$(printf '%s' "$1" | sha256sum | cut -c1-12)"
  fi
}

icon_name=$(safe_icon_name "$APP_NAME")
rm -f "${desktop_file:-$DESKTOP_DIR/$APP_NAME.desktop}"
rm -f "$ICON_DIR/$icon_name.png"
if [[ $APP_NAME != */* && $APP_NAME != "." && $APP_NAME != ".." ]]; then
  rm -f "$ICON_DIR/$APP_NAME.png" "$OLD_ICON_DIR/$APP_NAME.png"
fi
if [[ ${ESHOS_REMOVE_NOTIFY:-true} != "false" ]]; then
  eshos-notification-send -g  "$(eshos-i18n tui.removed)" "$APP_NAME"
fi
update-desktop-database "$DESKTOP_DIR" &>/dev/null || true
ESHOS_FILE

# source: desktop/default/notch-bin/notch-lib.sh
put 644 /usr/share/eshos/default/notch-bin/notch-lib.sh <<'ESHOS_FILE'
# Shared by eshOS's launchers that run a command on the notch.

# Already on the notch, with its terminal: run it right here.
inside() { [[ -n ${ESHOS_NOTCH:-} && -t 0 && -t 1 ]]; }

# title <command>: a few words for the island's header.
title() {
  local text=$1 word
  # "echo 'Installing X...'; ..." names itself.
  if [[ $text =~ ^echo[[:space:]]+([^\;\&\|]+) ]]; then
    eval "set -- ${BASH_REMATCH[1]}" 2>/dev/null && { printf '%s' "${*%...}"; return; }
  fi
  read -r word _ <<<"$text"
  word=${word##*/}
  case $word in
    eshos-pkg-install) echo "Install packages" ;;
    eshos-pkg-aur-install) echo "Install from the AUR" ;;
    eshos-pkg-remove) echo "Remove packages" ;;
    eshos-update) echo "Update" ;;
    eshos-launch-about) echo "About" ;;
    eshos-url-shortcut) echo "URL shortcuts" ;;
    *)
      word=${word#eshos-}
      word=${word//-/ }
      printf '%s' "${word^}"
      ;;
  esac
}

# island_answer <title> <folder> <command>: runs a command that asks something,
# such as fzf or gum, with the island drawing the question. The command reads
# <folder>/in and its answer is printed. Fails when nothing was picked.
island_answer() {
  local title=$1 dir=$2 line reply=1 checks=0
  rm -f "$dir/out" "$dir/status"
  line="$3 <$(printf '%q' "$dir/in") >$(printf '%q' "$dir/out"); echo \$? >$(printf '%q' "$dir/status")"

  if [[ -n ${NOTCH_DIR:-} ]]; then
    bash -c "$line"
  else
    # The island takes one command at a time: the last may still be closing.
    for _ in {1..30}; do
      eshos-notch --title "$title" "$line" && { reply=0; break; }
      sleep 0.1
    done
    (( reply == 0 )) || { eshos-notification-send "$title" "The island is busy. Try again when it is free."; return 1; }
    while [[ ! -s $dir/status ]]; do
      sleep 0.05
      # Closed without an answer: do not wait for ever.
      (( ++checks % 20 )) || [[ $(eshos-shell eshos.terminal status 2>/dev/null) == running || -s $dir/status ]] || return 1
    done
  fi

  [[ $(<"$dir/status") == 0 && -s $dir/out ]] && cat "$dir/out"
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/Island.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/Island.qml <<'ESHOS_FILE'
import QtQuick
import Qt.labs.folderlistmodel
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import "addons"
import "components"
import "services"
import "views"
import "components/Squircle.js" as Squircle
import qs.Commons as EshosCommons  // caelestia
// eshOS's own OSD payload model, so what the island shows matches it.
import "file:///usr/share/eshos/shell/plugins/osd/OsdModel.js" as OsdModel

Item {
  id: root
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null
  property var barWidgetRegistry: null
  property var barConfig: ({})
  property string eshosPath: ""
  // Overall size of the island and everything it opens.
  readonly property real uiScale: 0.7
  // caelestia: in pill style, how far live activities sit in from each end.
  readonly property real caelestiaPillInset: 0
  // caelestia: each screen's island shape, for lockGeometry().
  property var caelestiaIslands: ({})
  function pilotKeyboardWindow() {
    var island = caelestiaIslands[outputName]
    return island ? island.Window.window : null
  }

  // Pilot's stop button takes precedence. The other resting pills are a
  // screen recording, an ongoing addon, downloads or updates, then media.
  readonly property bool resting: view === "rest" && !setup.needsSetup
  readonly property var pilot: addons.root("pilot")
  readonly property bool pilotStopPill: !!pilot && pilot.ongoing && pilot.pillCanStop
  readonly property bool recordingPill: resting && !pilotStopPill && settings.screenRecordingActivity && recorder.active
  readonly property bool restingFree: resting && !pilotStopPill && !recordingPill && !addons.ongoing
  readonly property bool downloadDone: restingFree
    && (downloads.finishedName !== "" || packages.finishedTitle !== "")
  readonly property bool downloadActive: restingFree && (downloads.active || packages.active) && !downloadDone
  readonly property bool downloadPill: downloadDone || downloadActive
  readonly property bool mediaPill: restingFree && !downloadPill && nowPlaying.playing && settings.mediaPill
  // The live-activity pills' height, and the resting clock's.
  readonly property real pillHeight: settings.notch ? 40 : 44
  // restingWidth: what the idle island measures (see restWider), for pills that match it.
  property real restingWidth: 145
  readonly property real clockHeight: clockStacked ? (settings.notch ? 40 : 42) : (settings.notch ? 36 : 40)

  readonly property var nowPlaying: nowPlayingData
  NowPlaying { id: nowPlayingData; shell: root.shell; theme: root.theme }
  readonly property var recorder: screenRecorder
  ScreenRecorder { id: screenRecorder }
  readonly property var downloads: downloadTracker
  DownloadTracker { id: downloadTracker; enabled: root.settings.downloads }
  readonly property var packages: packageTracker
  PackageUpdateTracker { id: packageTracker; enabled: root.settings.systemUpdates }
  Process { id: downloadOpener }
  function openDownloads() {
    if (!downloads.active && downloads.finishedName === "") {
      packages.dismissFinished()
      return
    }
    var path = downloadDone ? downloads.finishedPath : downloads.folder
    downloads.dismissFinished()
    downloadOpener.command = ["sh", "-c", '[ -e "$1" ] && exec xdg-open "$1"; exec xdg-open "$(dirname "$1")"', "sh", path]
    downloadOpener.startDetached()
  }

  readonly property real volume: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    ? Pipewire.defaultAudioSink.audio.volume : -1
  readonly property bool muted: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    && Pipewire.defaultAudioSink.audio.muted)
  readonly property string wantedOutput: String(barConfig.output || "")
  // A configured output that is connected keeps the island; otherwise it
  // follows the focused monitor, and an open view stays where it was opened.
  property string heldOutput: ""
  readonly property bool outputPinned: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === wantedOutput) return true
    return false
  }
  readonly property string outputName: {
    if (outputPinned) return wantedOutput
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === heldOutput) return heldOutput
    var focused = Hyprland.focusedMonitor
    if (focused && focused.name) return String(focused.name)
    return screens.length ? String(screens[0].name) : ""
  }
  readonly property string home: Quickshell.env("HOME")

  readonly property var theme: themeData
  Theme { id: themeData; settings: root.settings; home: root.home }
  readonly property QtObject settings: islandSettings.values
  IslandSettings { id: islandSettings; home: root.home }

  readonly property var clockDate: clock.date
  // The resting pill's text in the chosen Settings → Clock Format (one of
  // clockFormats), following the 24-hour and AM/PM switches.
  readonly property var clockFormats: [
    "time", "stackedDay", "stackedDate", "stackedFull",
    "day", "date", "short", "weekday", "full", "numeric"
  ]
  function isStackedClock(format) {
    return format === "stackedDay" || format === "stackedDate" || format === "stackedFull"
  }
  readonly property bool clockStacked: isStackedClock(settings.clockFormat)
  function formatClockTime(date) {
    var en = Qt.locale("en_US")
    return settings.clock24h ? en.toString(date, "HH:mm:ss")
      : settings.clockAmPm ? en.toString(date, "h:mm:ss AP")
      : en.toString(date, "h:mm:ss AP").replace(/\s*[AP]M$/i, "")
  }
  function formatClockSub(date, format) {
    var en = Qt.locale("en_US")
    switch (format) {
    case "stackedDay": return en.toString(date, "dddd")
    case "stackedDate": return en.toString(date, "d MMM")
    case "stackedFull": return en.toString(date, "ddd d MMM")
    default: return ""
    }
  }
  readonly property string clockTimeText: formatClockTime(clockDate)
  readonly property string clockSubText: formatClockSub(clockDate, settings.clockFormat)
  readonly property string clockWidestText: clockTimeText.length > clockSubText.length ? clockTimeText : clockSubText
  readonly property string clockText: formatClock(clockDate, settings.clockFormat)
  function formatClock(date, format) {
    var en = Qt.locale("en_US")
    var time = formatClockTime(date)
    switch (format) {
    case "stackedDay":
    case "stackedDate":
    case "stackedFull":
      return time + "\n" + formatClockSub(date, format)
    case "day": return en.toString(date, "ddd") + " " + time
    case "date": return en.toString(date, "d MMM") + " " + time
    case "short": return en.toString(date, "ddd d MMM") + " " + time
    case "weekday": return en.toString(date, "dddd") + " " + time
    case "full": return en.toString(date, "ddd d MMM yyyy") + " " + time
    case "numeric": return en.toString(date, "dd/MM/yyyy") + " " + time
    default: return time
    }
  }
  property string view: "rest"
  // Settings opens on settingsPage (and, on Addons, with settingsAddon's
  // options out) the next time it's shown; both are cleared once taken.
  property string settingsPage: ""
  property string settingsAddon: ""
  function openSettings(page, addonId) {
    settingsPage = page || ""
    settingsAddon = addonId || ""
    view = "settings"
  }
  readonly property bool notificationPill: view === "feedback" && feedbackKind === "notification"
  readonly property bool volumePill: view === "feedback" && feedbackKind === "volume"
  readonly property bool osdPill: view === "feedback" && feedbackKind === "osd"
  readonly property bool clipboardPill: view === "feedback" && feedbackKind === "clipboard"
  readonly property bool activityPill: view === "feedback" && feedbackKind === "activity"
  readonly property bool workspacesPill: view === "feedback" && feedbackKind === "workspaces"
  // The addon whose pill is on the island, if any (see addons/Addon.qml):
  // the one shown for a moment, or at rest an ongoing one's.
  readonly property var addonPill: view === "rest" && pilotStopPill ? pilot
    : view === "feedback" ? addons.pillFor(feedbackKind)
    : resting && !recordingPill ? addons.ongoing : null
  onPilotStopPillChanged: if (pilotStopPill && view === "feedback") dismissFeedback()

  // ---------- Workspace switches ----------

  // eshOS's bar's workspaces, for the monitor the island is on: each monitor
  // has 1–10 of its own, which Hyprland numbers in a block of ten per monitor
  // (see default/hypr/monitor-workspaces.lua). 1–5 always, any other of its
  // block that exists, then visitors from an unplugged monitor. Switching
  // shows them for a moment (see WorkspacePill).
  readonly property var islandMonitor: {
    var values = Hyprland.monitors.values
    for (var i = 0; i < values.length; i++) if (values[i].name === outputName) return values[i]
    return Hyprland.focusedMonitor
  }
  readonly property int shownWorkspaceId: islandMonitor && islandMonitor.activeWorkspace ? islandMonitor.activeWorkspace.id : -1
  // Connector -> block, from the file Hyprland keeps them in.
  property var workspaceBlocks: ({})
  function readWorkspaceBlocks(text) {
    var next = {}
    String(text || "").split("\n").forEach(function(line) {
      var fields = line.split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    })
    workspaceBlocks = next
  }
  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || root.home + "/.local/state") + "/eshos/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readWorkspaceBlocks(text())
    onLoadFailed: root.readWorkspaceBlocks("")
  }
  function blockOf(id) { return Math.floor((id - 1) / 10) }
  function workspaceSlot(id) { return (id - 1) % 10 + 1 }
  readonly property int workspaceBlock: {
    var block = islandMonitor ? workspaceBlocks[islandMonitor.name] : undefined
    if (block !== undefined) return block
    return shownWorkspaceId > 0 ? blockOf(shownWorkspaceId) : 0
  }
  readonly property var workspaceIds: {
    var base = workspaceBlock * 10
    var ids = [base + 1, base + 2, base + 3, base + 4, base + 5]
    var guests = []
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id <= 0) continue
      if (blockOf(id) === workspaceBlock) {
        if (ids.indexOf(id) === -1) ids.push(id)
      } else if (values[i].monitor && islandMonitor && values[i].monitor.name === islandMonitor.name) {
        guests.push(id)
      }
    }
    function ascending(a, b) { return a - b }
    return ids.sort(ascending).concat(guests.sort(ascending))
  }
  function focusWorkspace(id) {
    Hyprland.dispatch(islandMonitor && blockOf(id) === workspaceBlock
      ? "o.workspaces.focus(" + workspaceSlot(id) + ", \"" + islandMonitor.name + "\")"
      : "hl.dsp.focus({ workspace = \"" + id + "\" })")
  }
  readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
  onFocusedWorkspaceIdChanged: {
    // A pinned island says nothing about the other monitors' workspaces.
    var elsewhere = outputPinned && Hyprland.focusedMonitor && Hyprland.focusedMonitor.name !== outputName
    if (activities.ready && settings.workspaceHud && focusedWorkspaceId > 0 && !elsewhere) showFeedback("", 1200, "workspaces")
  }

  // ---------- Device live activities: battery, Bluetooth ----------

  readonly property var activities: deviceActivities
  DeviceActivities {
    id: deviceActivities
    settings: root.settings
    onShow: root.showFeedback("", 3200, "activity")
  }


  // Other plugins' bar widgets; the shell opens them through the three
  // functions below (see services/BarWidgetHost).
  readonly property var barWidgets: barWidgetHost
  BarWidgetHost { id: barWidgetHost; host: root }
  function summonBarWidget(id) {
    if (!barWidgetHost.widget(id)) return false
    view = "rest"
    return barWidgetHost.summon(id)
  }
  function hideBarWidget(id) { return barWidgetHost.hide(id) }
  function isBarWidgetOpen(id) { return barWidgetHost.isOpen(id) }

  readonly property var addons: addonHost
  Addons { id: addonHost; host: root; settings: root.settings }

  readonly property var keyboard: keyboardLayout
  KeyboardLayout { id: keyboardLayout }

  readonly property var clipboard: clipboardWatcher
  ClipboardWatcher {
    id: clipboardWatcher
    home: root.home
    settings: root.settings
    onCopied: root.showFeedback("", 2200, "clipboard")
  }

  property bool surfaceContentReady: false
  property string feedback: ""
  property string feedbackKind: ""
  property var surfaceNames: []
  // Once per screen's copy of a view; it stops counting as one when the last
  // copy goes (an addon switched off, a screen unplugged).
  function registerSurface(name) {
    surfaceNames = surfaceNames.concat([name])
  }
  function unregisterSurface(name) {
    var i = surfaceNames.indexOf(name)
    if (i === -1) return
    var next = surfaceNames.slice()
    next.splice(i, 1)
    surfaceNames = next
    if (view === name && next.indexOf(name) === -1) view = "rest"
  }
  readonly property bool surfaceOpen: surfaceNames.indexOf(view) !== -1
  property bool initialized: false
  readonly property bool barHidden: barOffFlag.count > 0
  property bool forceHidden: false
  FolderListModel {
    id: barOffFlag
    folder: "file://" + root.home + "/.local/state/eshos/toggles"
    nameFilters: ["bar-off"]
    showDirs: false
    showHidden: true
  }

  // Auto-hide. The screensaver and fullscreen come live from Wayland and
  // Quickshell's own tracking; only "floating" lives in Hyprland's client
  // list, which Quickshell refetches on request. So while Hide on Tiling is
  // on, a burst of window events asks for it once.
  readonly property bool screensaverActive: ToplevelManager.toplevels.values
    .some(function(t) { return t.appId === "org.eshos.screensaver" })
  readonly property bool autoHideTiling: settings.autoHideTiling
  onAutoHideTilingChanged: if (autoHideTiling) tilingRefreshTimer.restart()
  Connections {
    target: Hyprland
    enabled: root.autoHideTiling
    function onRawEvent(event) {
      var n = String((event && event.name) || "")
      if (["changefloatingmode", "openwindow", "closewindow", "movewindowv2"].indexOf(n) >= 0)
        tilingRefreshTimer.restart()
    }
  }
  Timer {
    id: tilingRefreshTimer
    interval: 60
    onTriggered: Hyprland.refreshToplevels()
  }

  function surfaceOpenFor(v) { return surfaceNames.indexOf(v) !== -1 }

  // Going straight from one view to another, the new one starts halfway
  // through the old one's fade: both are blurred by then (see Surface), so
  // there's no legible overlap and no empty moment.
  property string previousView: "rest"
  property bool switchingSurface: false

  onViewChanged: {
    if (!surfaceOpenFor(view) && view !== "polkit") heldOutput = ""
    else if (!heldOutput) heldOutput = outputName
    if (view === "rest" && updateAnnouncePending) Qt.callLater(announceUpdate)
    surfaceContentReady = false
    switchingSurface = surfaceOpenFor(previousView) && surfaceOpenFor(view)
    previousView = view
    if (switchingSurface) surfaceSwitchEndTimer.restart()
    else surfaceSwitchEndTimer.stop()
    if (surfaceOpenFor(view)) surfaceRevealTimer.restart()
    else surfaceRevealTimer.stop()
  }

  SystemClock { id: clock; precision: SystemClock.Seconds }
  PwObjectTracker { objects: [Pipewire.defaultAudioSink] }

  function showFeedback(message, duration, kind) {
    if (surfaceOpen || pilotStopPill || view === "polkit") return
    if (feedbackKind === "notification" && kind !== "notification" && feedbackTimer.running) return
    feedback = String(message || "")
    feedbackKind = String(kind || "system")
    view = "feedback"
    feedbackTimer.interval = duration || 2800
    feedbackTimer.restart()
  }

  // The HUD shows when the volume or mute state differs from the last one seen
  // on the same output. An output's first reading (at startup, or after
  // switching outputs) is it reporting in, so it's only remembered.
  property var hudSink: null
  property real hudVolume: -1
  property bool hudMuted: false
  function volumeFeedback() {
    var sink = Pipewire.defaultAudioSink
    if (!initialized || !sink || !sink.ready || volume < 0) return
    var changed = hudSink === sink && (volume !== hudVolume || muted !== hudMuted)
    hudSink = sink
    hudVolume = volume
    hudMuted = muted
    if (changed && settings.volumeHud) showFeedback("", 1800, "volume")
  }
  readonly property bool sinkReady: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.ready)
  onVolumeChanged: volumeFeedback()
  onMutedChanged: volumeFeedback()
  onSinkReadyChanged: volumeFeedback()
  Component.onCompleted: {
    initialized = true
    if (autoHideTiling) tilingRefreshTimer.restart()
  }

  // The media service handles the media keys and summons the stock OSD, which
  // is off, so the island watches every player instead: the one that paused,
  // resumed or changed track is the one shown, whichever the service calls
  // active. The pill waits a beat so a skip (title and state changing
  // together) shows once, and a player that is closing (stopping, then
  // vanishing) shows nothing.
  Instantiator {
    model: Mpris.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() { root.mediaFeedback(modelData) }
      function onTrackTitleChanged() { root.mediaFeedback(modelData) }
    }
  }
  function mediaFeedback(player) {
    if (!initialized || !settings.playbackOsd) return
    mediaFeedbackTimer.player = player
    mediaFeedbackTimer.restart()
  }
  Timer {
    id: mediaFeedbackTimer
    interval: 250
    property var player: null
    onTriggered: {
      var players = Mpris.players ? Mpris.players.values : []
      if (!player || players.indexOf(player) < 0 || !root.settings.playbackOsd) return
      var title = String(player.trackTitle || "")
      if (title === "") return
      var artist = String(player.trackArtist || "")
      root.showOsd(JSON.stringify({
        icon: player.isPlaying ? "media-play" : "media-pause",
        message: title + (artist ? " - " + artist : ""),
        duration: "1500"
      }))
    }
  }

  // ---------- eshOS OSD ----------
  //
  // Payloads from the `osd` IPC target (eshos-osd and eshOS's scripts)
  // and from the backlight watch, shown in the island's own pill. Volume and
  // mute payloads are skipped while the sink watcher above covers them.
  property string osdIcon: ""
  property string osdMessage: ""
  property bool osdProgress: false
  property real osdValue: 0
  property real osdMaxValue: 100
  function showOsd(payloadJson) {
    var p
    try { p = JSON.parse(String(payloadJson || "{}")) } catch (e) { return }
    var state = OsdModel.stateForShow(p.icon || "", p.message || "",
      p.value === undefined ? "" : String(p.value),
      p.max === undefined ? "100" : String(p.max),
      p.progressText || "",
      p.duration === undefined ? "" : String(p.duration))
    if (settings.volumeHud && /^(volume|mute)/.test(state.iconKey)) return
    if (!settings.brightnessHud && /^(brightness|display)$/.test(state.iconKey)) return
    osdIcon = state.icon
    osdMessage = state.message
    osdProgress = state.hasProgress
    osdValue = state.value
    osdMaxValue = state.maxValue
    showFeedback("", state.duration > 0 ? state.duration : 1200, "osd")
  }

  readonly property var setup: companionSetup
  CompanionSetup {
    id: companionSetup
    home: root.home
    onFailureBanner: function(row) { root.showBanner(row, 10000) }
  }

  readonly property var updater: islandUpdater
  IslandUpdater {
    id: islandUpdater
    pluginDir: root.setup.pluginDir
    onAvailable: root.announceUpdate()
    onFailed: function(row) { root.showBanner(row, 15000) }
  }
  OsdBridge { id: osdBridge; host: root }
  UsbMonitor {
    onDeviceStatusChanged: function(message) {
      root.showOsd(JSON.stringify({ icon: "󰕓", message: message, duration: 2400 }))
    }
  }
  // The banner waits until nothing else is on the island.
  property bool updateAnnouncePending: false
  function announceUpdate() {
    if (surfaceOpen || view === "feedback") { updateAnnouncePending = true; return }
    updateAnnouncePending = false
    showBanner(updater.bannerRow("A new version is ready. Click to update."), 10000)
  }
  function updateIsland() {
    if (updater.status === "updating") return
    showBanner(updater.bannerRow("Updating Island…"), 120000)
    updater.update()
  }

  Timer {
    id: feedbackTimer
    repeat: false
    onTriggered: {
      if (root.view === "feedback") root.view = "rest"
      root.feedbackKind = ""
    }
  }

  Timer {
    id: surfaceRevealTimer
    interval: root.switchingSurface ? Math.round(root.theme.motionDuration("exit") / 2) : root.theme.contentRevealDelay
    repeat: false
    onTriggered: root.surfaceContentReady = true
  }
  // Once the new view has settled the switch is over, so the view resizing
  // itself afterwards moves as usual.
  Timer {
    id: surfaceSwitchEndTimer
    interval: Math.round(root.theme.motionDuration("exit") / 2) + root.theme.motionDuration("morph")
    repeat: false
    onTriggered: root.switchingSurface = false
  }

  readonly property var notifications: notificationClient
  NotificationClient {
    id: notificationClient
    home: root.home
    historyVisible: root.view === "controls" || root.view === "notifications"
    stacked: root.settings.stackNotifications
    // Keeps the pill in step when the notification is dismissed elsewhere.
    onDismissedElsewhere: if (root.notificationPill) root.dismissFeedback()
    onArrived: function(row) {
      // One with buttons stays long enough to press one.
      if (!root.surfaceOpen) root.showFeedback(String(row.summary || row.app || "Notification"),
        Math.max(root.settings.bannerSeconds * 1000, root.settings.notificationButtons && (row.actions || []).length > 0 ? 8000 : 0), "notification")
    }
  }
  // The island's own banners (setup, updates) in the notification pill.
  function showBanner(row, duration) {
    notifications.last = row
    showFeedback("", duration, "notification")
  }

  function dismissFeedback() {
    feedbackTimer.stop()
    feedbackKind = ""
    view = "rest"
  }
  function dismissPillNotification() {
    var row = notifications.last
    dismissFeedback()
    if (row) notifications.command("dismissKey", row)
  }

  property string menuRoute: "root"

  // A tray app whose own menu the tray view opens straight to (see
  // TrayList), set by a right click on it in the hover capsules.
  property var trayMenuFor: null
  readonly property string hoverMode: settings.hoverStyle ? settings.hoverStyle : settings.hoverCapsules ? "capsules" : settings.hoverExpand ? "expand" : "none"

  function toggleView(name) {
    view = view === name ? "rest" : name
    return view
  }

  // caelestia: lockGeometry() again, for callers inside the shell.
  EshosCommons.ShellIpc {
    target: "caelestia.island"
    function lockGeometry(): string { return caelestiaIslandIpc.lockGeometry() }
  }

  IpcHandler {
    id: caelestiaIslandIpc
    target: "guilhermerisu.island"
    function show(name: string): string {
      // A view that isn't there (a disabled addon's) leaves the island alone.
      if (!root.surfaceOpenFor(name)) return root.view
      if (name === "menu") root.menuRoute = "root"
      return root.toggleView(name)
    }
    function openMenu(route: string): string {
      root.menuRoute = String(route || "root")
      root.view = "menu"
      return root.view
    }
    // An addon's pane in Settings (System Stats, Agents, Displays); again, while it's
    // showing, closes Settings (see SettingsView).
    // For eshos-menu: the same route again closes it.
    function toggleMenu(route: string): string {
      var wanted = String(route || "root")
      if (root.view !== "menu") return openMenu(wanted)
      var same = root.menuRoute === wanted
      root.view = "rest"
      return same ? root.view : openMenu(wanted)
    }
    function closeMenu(): string {
      if (root.view === "menu") root.view = "rest"
      return root.view
    }
    function addonSettings(id: string): string {
      var addon = root.addons.root(id)
      var pages = addon ? addon.settingsPages || [] : []
      if (!pages.length) return root.view
      // Already open: SettingsView takes the page itself (or closes).
      if (root.view === "settings") root.settingsPage = pages[0].title
      else root.openSettings(pages[0].title)
      return root.view
    }
    function toggle(): string { return root.toggleView("controls") }
    function themes(): string { return root.toggleView("themes") }
    function wallpapers(): string { return root.toggleView("wallpapers") }
    function apps(): string { return root.toggleView("apps") }
    function power(): string { return root.toggleView("power") }
    // Ask AI's, while that addon is enabled (see addons/ask).
    function ask(question: string): string {
      var ask = root.addons.root("ask")
      if (ask) ask.ask(question)
      return root.view
    }
    // From services/update.sh, when the update couldn't go ahead.
    function updateFailed(reason: string): string {
      root.updater.fail(reason)
      return "shown"
    }
    function companionStatus(): string { return root.setup.status }
    function installCompanion(): string {
      root.setup.install()
      return "installing"
    }
    function clearNotifications(): string {
      notifications.clearAll()
      return "cleared"
    }
    function toggleFocus(): string {
      var svc = root.shell ? root.shell.firstPartyServiceFor("eshos.notifications") : null
      if (!svc) return "unavailable"
      svc.setDoNotDisturb(!svc.doNotDisturb)
      return svc.doNotDisturb ? "on" : "off"
    }
    // Flips both "Hide automatically" settings together (fullscreen and tiled).
    function toggleAutoHide(): string {
      root.forceHidden = !root.forceHidden
      return root.forceHidden ? "hidden" : "shown"
    }
    // caelestia: the island's shape on screen right now, in screen pixels.
    function lockGeometry(): string {
      var it = root.caelestiaIslands[root.outputName]
      if (!it) return "{}"
      var a = it.mapToItem(null, 0, 0), b = it.mapToItem(null, it.width, it.height)
      var k = (b.x - a.x) / Math.max(1, it.width)
      return JSON.stringify({ screen: root.outputName, x: a.x, y: a.y, w: b.x - a.x, h: b.y - a.y,
        top: Math.max(0, it.topLeftRadius) * k, bottom: Math.max(0, it.radius) * k, notch: !!root.settings.notch,
        view: root.view, pill: it.activePill ? String(it.activePill).split("(")[0] : "", target: it.targetWidth * k })
    }
    function showHistory(): string {
      root.view = "controls"
      return root.view
    }
    function close(): string {
      root.view = "rest"
      return "rest"
    }
  }

  // An open view closes on a click outside the island (see outsideArea),
  // armed a moment after it opens so the click that opened it can't count.
  property bool outsideClickArmed: false
  readonly property bool closesOnOutsideClick: surfaceOpen && outsideClickArmed
  Timer {
    interval: 120
    running: root.surfaceOpen && !root.outsideClickArmed
    onTriggered: root.outsideClickArmed = true
  }
  onSurfaceOpenChanged: if (!surfaceOpen) outsideClickArmed = false
  Variants {
    model: Quickshell.screens
    delegate: Component { Scope {
      id: perScreen
      required property var modelData
      PanelWindow {
        id: window
        screen: perScreen.modelData
        visible: perScreen.modelData.name === root.outputName
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.namespace: "eshos-island"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: (island.activeSurface && island.activeSurface.wantsKeyboard)
            || (root.pilot && root.pilot.receiving)
          ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        readonly property var monitor: Hyprland.monitorFor(screen)
        readonly property var activeWorkspace: (monitor && monitor.activeWorkspace) ? monitor.activeWorkspace : Hyprland.focusedWorkspace

        readonly property bool hasFullscreen: {
          var ws = activeWorkspace
          if (!ws) return false
          if (ws.hasFullscreen) return true
          var tl = ws.toplevels.values
          for (var i = 0; i < tl.length; i++)
            if (tl[i].wayland && tl[i].wayland.fullscreen) return true
          return false
        }
        readonly property bool hasScreensaver: root.screensaverActive

        readonly property bool hasTiled: {
          var ws = activeWorkspace
          var tl = ws ? ws.toplevels.values : []
          for (var i = 0; i < tl.length; i++) {
            var ipc = tl[i].lastIpcObject
            if (ipc && ipc.mapped !== false && !ipc.hidden && !ipc.floating) return true
          }
          return false
        }

        readonly property bool autoHideCondition: (
          root.forceHidden ||
          (root.settings.autoHideFullscreen && hasFullscreen) ||
          hasScreensaver ||
          (root.settings.autoHideTiling && hasTiled)
        )

        property bool edgeRevealed: false
        Timer {
          id: edgeLeaveTimer
          interval: 400
          onTriggered: window.edgeRevealed = false
        }

        readonly property bool isEffectivelyHidden: (root.barHidden || autoHideCondition)
          && (root.view === "rest" || hasScreensaver)
          && !root.pilotStopPill
          && !(root.addons.ongoing && root.addons.ongoing.revealIsland === true)

        // Hover at the top edge can bring a hidden island back.
        readonly property bool revealArmed: isEffectivelyHidden && !hasScreensaver

        readonly property bool islandHidden: isEffectivelyHidden
          && !(revealArmed && edgeRevealed)

        // Only the island takes input, except while a view is open: then the
        // whole screen does, so outsideArea can close it. While the island can
        // auto-hide, revealStrip takes hover input at the edge to slide it back.
        mask: Region {
          item: root.closesOnOutsideClick ? outsideArea : window.islandHidden ? null : island
          regions: [
            Region { item: window.revealArmed ? revealStrip : null },
            Region { item: satellitePill && satellitePill.shown ? satellitePill : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.leftGroup : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.rightGroup : null }
          ]
        }
        // Everything the island draws lives in uiScale-d space, scaled from the
        // top centre so it stays attached to the top edge.
        Item {
          id: uiScaler
          readonly property real s: root.uiScale
          width: parent.width / s
          height: parent.height / s
          x: (parent.width - width) / 2
          y: 0
          scale: s
          transformOrigin: Item.Top
        MouseArea {
          id: outsideArea
          anchors.fill: parent
          enabled: root.closesOnOutsideClick
          acceptedButtons: Qt.AllButtons
          // Clicks on the island's blank space fall through to here too.
          onPressed: function(mouse) {
            // A password prompt hidden this way could not be got back:
            // it stays until it is answered, or closed with its button or Esc.
            if (root.view !== "polkit" && !island.contains(mapToItem(island, mouse.x, mouse.y))) root.view = "rest"
          }
        }

        Item {
          id: revealStrip
          anchors.top: parent.top
          anchors.horizontalCenter: parent.horizontalCenter
          width: Math.max(island.width + 80, 260)
          // Once revealed it reaches down past the island, so the gap above
          // the floating pill still counts as hovering and doesn't hide it.
          height: !window.revealArmed ? 0
            : window.edgeRevealed ? (root.settings.notch ? 0 : 8) + island.height : 4
          visible: height > 0

          HoverHandler {
            id: revealHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
                window.edgeRevealed = true
              } else {
                if (!islandPointerHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
        }

        // While a view is open the island floats over the windows: a soft,
        // wide shadow for depth plus a tight, darker one where it meets them
        // (the resting pill stays flat, like hardware).
        // The tight one is the squircle itself, blurred: a rounded-rect
        // shadow would peek out where the squircle's corners ease in.
        Item {
          x: island.x
          y: island.y + 2
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          opacity: root.surfaceOpen ? 1 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
          layer.enabled: visible
          layer.effect: MultiEffect { blurEnabled: true; blurMax: 8; blur: 1 }
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: Qt.rgba(0, 0, 0, 0.4)
              PathSvg { path: island.outline }
            }
          }
        }
        IslandShadow { shape: island; offset.y: 14; blur: 48; spread: -4; color: Qt.rgba(0, 0, 0, 0.6) }

        // Hovering the resting island splits the bar's items into capsules
        // beside it (see HoverCapsules).
        HoverCapsules {
          id: hoverCapsules
          host: root
          island: island
          shown: (root.hoverMode === "capsules") && island.capsulesShown && !window.islandHidden
          anchors.fill: parent
          // Under the island, so the capsules can start tucked beneath it.
          z: -1
        }

        NotchEar { shape: island }
        NotchEar { shape: island; mirrored: true }

        Rectangle {
          id: island
          Item { Component.onCompleted: root.caelestiaIslands[perScreen.modelData.name] = island }
          x: (parent.width - width) / 2
          // On a spring like the shape, so hiding and showing again quickly
          // turns around smoothly.
          MotionSpring { id: ySpring; theme: root.theme; pace: "standard"; target: window.islandHidden ? -island.height - 20 : root.settings.notch ? 0 : 8 }
          y: ySpring.value
          readonly property Item activeSurface: views.surfaceFor(root.view)
          readonly property Item activePill: pills.active
          readonly property bool glanceHovered: clockHover.hovered || islandPointerHover.hovered || (satellitePill && satellitePill.isHovered)
          property bool glanceActive: false
          readonly property bool hasGlanceItems: glanceBar ? glanceBar.hasItems : false
          Timer {
            id: glanceLeaveTimer
            interval: 180
            onTriggered: island.glanceActive = false
          }
          onGlanceHoveredChanged: {
            if (glanceHovered) {
              glanceLeaveTimer.stop()
              if (root.hoverMode === "expand" && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill) island.glanceActive = true
            } else {
              glanceLeaveTimer.restart()
            }
          }

          readonly property bool capsulesHovered: clockHover.hovered || islandPointerHover.hovered || (hoverCapsules && hoverCapsules.hovered)
          property bool capsulesActive: false
          Timer {
            id: capsulesLeaveTimer
            interval: 180
            onTriggered: island.capsulesActive = false
          }
          // A moment's pause before showing, like macOS's hover reveals, so
          // passing over the island doesn't flash the capsules.
          Timer {
            id: capsulesEnterTimer
            interval: root.theme.scaled(80)
            onTriggered: if (root.hoverMode === "capsules" && root.resting) island.capsulesActive = true
          }
          onCapsulesHoveredChanged: {
            if (capsulesHovered) {
              capsulesLeaveTimer.stop()
              if (!island.capsulesActive) capsulesEnterTimer.restart()
            } else {
              capsulesEnterTimer.stop()
              capsulesLeaveTimer.restart()
            }
          }

          Connections {
            target: root
            function onViewChanged() {
              if (root.view !== "rest" && !(root.volumePill && island.capsulesActive)) {
                island.glanceActive = false
                island.capsulesActive = false
                glanceLeaveTimer.stop()
                capsulesLeaveTimer.stop()
                capsulesEnterTimer.stop()
              }
            }
          }
          readonly property bool hasNonMediaActivePill: pills.active !== null && pills.active !== mediaPillItem
          readonly property bool isGlanceExpanded: island.glanceActive && (root.hoverMode === "expand") && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill
          readonly property bool capsulesShown: island.capsulesActive && (root.hoverMode === "capsules") && (root.resting || root.volumePill)
          // How much wider than a bare time the chosen clock format is; the
          // resting pill and the pills that keep the clock in the middle grow by it.
          readonly property real clockExtra: Math.max(0, Math.ceil(clockLabel.advanceWidth || clockMetrics.advanceWidth) + 56 - 100)
          readonly property real baseGlanceWidth: root.settings.notch ? 420 : 440
          readonly property real glanceWidth: glanceBar && glanceBar.neededWidth > 0
            ? Math.min(baseGlanceWidth + clockExtra, Math.max(180, glanceBar.neededWidth))
            : baseGlanceWidth + clockExtra
          readonly property real targetWidth: activeSurface ? activeSurface.islandWidth
            : island.isGlanceExpanded ? island.glanceWidth
            : activePill ? activePill.pillWidth + (activePill.keepsClock ? clockExtra : 0)
              + (activePill.caelestiaNoInset ? 0 : 2 * root.caelestiaPillInset)
            : root.view === "feedback" ? 280
            : root.setup.needsSetup ? (root.setup.warning.length > 24 ? 320 : 250)
            : 100 + clockExtra + (root.settings.notch ? 45 : 16)  // restWider (caelestia: tighter as a pill)
          readonly property real targetHeight: activeSurface ? activeSurface.islandHeight
            : island.isGlanceExpanded ? (root.mediaPill ? root.pillHeight : root.clockHeight)
            : activePill ? activePill.pillHeight
            : root.view === "rest" ? root.clockHeight : 52
          readonly property real targetRadius: activeSurface && activeSurface.cornerRadius > 0 ? activeSurface.cornerRadius
            : activePill && activePill.pillRadius > 0 ? activePill.pillRadius
            : root.surfaceOpen ? 30 : 38
          readonly property real radiusCap: radiusSpring.value
          radius: Math.min(height / 2, root.settings.notch && !root.surfaceOpen ? Math.min(radiusCap, 16) : radiusCap)
          topLeftRadius: root.settings.notch ? 0 : radius
          topRightRadius: root.settings.notch ? 0 : radius
          readonly property bool lifted: root.view === "rest" && clockHover.hovered && !root.settings.notch && !island.isGlanceExpanded && !island.capsulesShown
          // Lifts a touch under the pointer and squishes while pressed, then
          // springs back past its size on release, like the iPhone's island.
          // The springs run in hundredths, as they settle to a tenth of a unit.
          readonly property bool squished: !root.settings.notch && (islandTap.pressed || squishHold.running)
          Timer { id: squishHold; interval: root.theme.motionDuration("press") }
          MotionSpring { id: liftSpring; theme: root.theme; pace: "quick"; target: island.lifted ? 100 : 0 }
          MotionSpring {
            id: pressSpring
            theme: root.theme
            pace: island.squished ? "press" : "standard"
            bounce: island.squished ? 0 : 0.35
            target: island.squished ? 100 : 0
          }
          scale: root.settings.notch ? 1.0 : (1 + liftSpring.value * 0.00018 - pressSpring.value * 0.0003)
          // With the notch the island hangs from the top edge, so it scales from there.
          transformOrigin: root.settings.notch ? Item.Top : Item.Center
          HoverHandler { id: clockHover; enabled: root.view === "rest" }
          HoverHandler {
            id: islandPointerHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
              } else {
                if (window.edgeRevealed && !revealHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
          // The black itself is the squircle below; the Rectangle only keeps
          // the radius and clipping the pills and views rely on.
          color: "transparent"
          clip: true
          readonly property var cornerRadii: ({ topLeft: topLeftRadius, topRight: topRightRadius, bottomLeft: radius, bottomRight: radius })
          readonly property string outline: Squircle.path(width, height, cornerRadii, 0.6)
          // The same outline inset half a pixel, so a 1px edge stroke lands
          // inside the shape. Only built while the edge shows, so a resting
          // pill's morphs redraw one outline, not two.
          readonly property string edgeOutline: !islandEdge.visible ? ""
            : root.settings.notch ? Squircle.notchPath(width - 1, height - 1, Math.max(0, radius - 0.5), 10, 0.6)
            : Squircle.path(width - 1, height - 1, ({
                topLeft: Math.max(0, topLeftRadius - 0.5), topRight: Math.max(0, topRightRadius - 0.5),
                bottomLeft: Math.max(0, radius - 0.5), bottomRight: Math.max(0, radius - 0.5) }), 0.6)
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: root.theme.background
              Behavior on fillColor { MotionColorAnimation { theme: root.theme } }
              PathSvg { path: island.outline }
            }
          }
          // Width, height and corners ride springs, so a change of mind
          // mid-morph keeps its momentum. Growing, the width leads and the
          // height follows a beat later, each swinging a touch past its size
          // as the Dynamic Island does; shrinking, the height goes first. A
          // pill shrinking back (an activity ending) dips a little under its
          // size before it settles, a shrug; closing a view lands flat.
          // Going from one view to a smaller one is a way back, as quick as a close.
          readonly property bool shrinkingToView: root.switchingSurface && (targetHeight < heightSpring.value - 1 || targetWidth < widthSpring.value - 1)
          readonly property string morphPace: root.surfaceOpen && !shrinkingToView ? "morph" : "collapse"
          MotionSpring { id: widthSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: heightSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: radiusSpring; theme: root.theme; pace: island.morphPace; target: island.targetRadius }
          Timer { id: widthLag; interval: root.theme.morphLag; onTriggered: widthSpring.target = island.targetWidth }
          Timer { id: heightLag; interval: root.theme.morphLag; onTriggered: heightSpring.target = island.targetHeight }
          // A view settles its height over a few frames as it lays out; a
          // lag already counting keeps counting and lands on the latest
          // size, so the height still trails the width by one beat.
          readonly property bool shrugs: !root.surfaceOpen && heightSpring.value <= 120
          onTargetWidthChanged: {
            widthSpring.bounce = targetWidth > widthSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetWidth < widthSpring.value) { if (!widthLag.running) widthLag.start(); return }
            widthLag.stop()
            widthSpring.target = targetWidth
          }
          onTargetHeightChanged: {
            heightSpring.bounce = targetHeight > heightSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetHeight > heightSpring.value) { if (!heightLag.running) heightLag.start(); return }
            heightLag.stop()
            heightSpring.target = targetHeight
          }
          Component.onCompleted: {
            widthSpring.target = widthSpring.value = targetWidth
            heightSpring.target = heightSpring.value = targetHeight
          }
          width: Math.max(40, widthSpring.value)
          height: Math.max(28, heightSpring.value)

          function tap(position) {
            feedbackTimer.stop()
            if (island.activePill) island.activePill.clicked(position)
            else if (root.view === "rest" && root.setup.needsSetup) root.setup.pillClicked()
            else root.view = "controls"
          }

          MouseArea {
            id: islandTap
            anchors.fill: parent
            enabled: root.view === "rest" || root.view === "feedback"
            onPressed: squishHold.restart()
            onClicked: function(mouse) { island.tap(mouse) }
          }

          MultiPointTouchArea {
            id: islandTouch
            anchors.fill: parent
            enabled: islandTap.enabled
            mouseEnabled: false
            maximumTouchPoints: 1
            property bool handled: false
            property bool moved: false
            property bool startedOnNotification: false

            function dispatch(action) {
              Quickshell.execDetached(["hyprctl", "dispatch", action])
            }

            function swipe(point) {
              if (handled) return
              var dx = point.x - point.startX
              var dy = point.y - point.startY
              if (Math.abs(dx) >= 8 || Math.abs(dy) >= 8) {
                moved = true
                touchHold.stop()
              }
              if (Math.abs(dx) >= 32 && Math.abs(dx) > Math.abs(dy) * 1.3) {
                handled = true
                if (startedOnNotification || root.notificationPill) {
                  if (root.notificationPill) root.dismissFeedback()
                  return
                }
                dispatch(dx > 0 ? 'hl.dsp.focus({ workspace = "m-1" })'
                                : 'hl.dsp.focus({ workspace = "m+1" })')
              }
            }

            Timer {
              id: touchHold
              interval: 500
              onTriggered: {
                islandTouch.handled = true
                islandTouch.dispatch('hl.dsp.workspace.toggle_special("special")')
              }
            }

            onPressed: {
              handled = false
              moved = false
              startedOnNotification = root.notificationPill
              touchHold.restart()
            }
            onUpdated: function(points) { if (points.length) swipe(points[0]) }
            onReleased: function(points) {
              touchHold.stop()
              if (!points.length) return
              swipe(points[0])
              if (!handled && !moved) island.tap(points[0])
            }
            onCanceled: touchHold.stop()
            onEnabledChanged: if (!enabled) touchHold.stop()
          }

          // The live activities (see IslandPill); at most one is shown at a time.
          Item {
            id: pills
            anchors.fill: parent
            anchors.leftMargin: active && !active.caelestiaNoInset ? root.caelestiaPillInset : 0
            anchors.rightMargin: anchors.leftMargin
            readonly property Item active: {
              for (var i = 0; i < children.length; i++) if (children[i].shown) return children[i]
              return null
            }
            NotificationPill { host: root; shape: island; anchors.fill: parent }
            VolumeSlider { host: root; anchors.fill: parent }
            OsdPill { host: root; anchors.fill: parent }
            ClipboardPill { host: root; anchors.fill: parent }
            DevicePill { host: root; anchors.fill: parent }
            WorkspacePill { host: root; anchors.fill: parent }
            AddonPills { host: root; anchors.fill: parent }
            RecordingPill { host: root; anchors.fill: parent }
            MediaPill { id: mediaPillItem; host: root; shape: island; anchors.fill: parent }
            DownloadPill { host: root; anchors.fill: parent }
          }

          Binding { id: restingWidthBinding; target: root; property: "restingWidth"; value: island.clockExtra + (root.settings.notch ? 145 : 116) }
          GlanceBar {
            id: glanceBar
            host: root
            shown: island.isGlanceExpanded
            clockWidth: Math.max(clockLabel.width, clockLabel.advanceWidth || clockMetrics.advanceWidth)
            anchors.fill: parent
          }

          IslandLabel { id: clockLabel; host: root; pill: island.activePill; anchors.centerIn: parent }
          TextMetrics { id: clockMetrics; font: clockLabel.font; text: root.clockStacked ? root.clockWidestText : root.clockText }

          Views { id: views; host: root; anchors.fill: parent }
        }
        // A faint light edge around the open island (and banners like
        // notifications), so the fill still reads against a matching
        // wallpaper; fainter on the resting pill while it's lifted.
        Item {
          id: islandEdge
          x: island.x
          y: island.y
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          readonly property bool prominent: root.surfaceOpen || root.view === "feedback"
          opacity: prominent ? 1 : (island.lifted || island.isGlanceExpanded) ? 0.6 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: islandEdge.prominent || island.lifted || island.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
          Shape {
            anchors.fill: parent
            anchors.margins: 0.5
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: 1
              // Same hairline as open-view chrome (cards, wells), so banners
              // don't read brighter than an expanded island.
              strokeColor: root.theme.hairline
              fillColor: "transparent"
              PathSvg { path: island.edgeOutline }
            }
          }
        }

        MediaSatellitePill {
          id: satellitePill
          host: root
          shape: island
          hasMediaInGlance: glanceBar ? (glanceBar.left1Kind === "media" || glanceBar.left2Kind === "media"
            || glanceBar.right1Kind === "media" || glanceBar.right2Kind === "media") : false
        }
        }
      }

      // The strip Hyprland keeps free for the resting island, so tiled windows
      // start under it. Fixed, so views opening and the morph never move the
      // windows; it goes while the island is hidden for good (bar off, or an
      // auto-hide), not with edgeRevealed or an open view. A window of its own
      // because the island's is full-screen with no exclusive zone. An island
      // that follows the focused monitor reserves on all of them, or every
      // change of focus would re-tile two monitors.
      PanelWindow {
        screen: window.screen
        visible: (window.visible || !root.outputPinned) && root.settings.reserveSpace && !root.barHidden && !window.autoHideCondition
        color: "transparent"
        anchors { top: true; left: true; right: true }
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: Math.ceil(((root.settings.notch ? 0 : 8) + root.clockHeight) * root.uiScale)
        implicitHeight: exclusiveZone
        // Nothing to click: the island's own window is above it.
        mask: Region {}
        WlrLayershell.namespace: "eshos-island-reserve"
        WlrLayershell.layer: WlrLayer.Top
      }
    } }
  }

  // A shadow under the island, there while a view is open.
  component IslandShadow: RectangularShadow {
    required property Item shape
    x: shape.x
    y: shape.y
    width: shape.width
    height: shape.height
    radius: shape.radius
    opacity: root.surfaceOpen ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
  }

  // With the notch, a concave corner either side of the island where it
  // meets the top edge; `mirrored` is the right one.
  component NotchEar: Shape {
    id: ear
    required property Item shape
    property bool mirrored: false
    readonly property real r: 10
    visible: root.settings.notch && shape.y > -r
    x: mirrored ? shape.x + shape.width - 0.5 : shape.x - r
    y: shape.y
    width: r + 0.5
    height: r
    property real edgeOpacity: (root.surfaceOpen || root.view === "feedback") ? 1 : (shape.lifted || shape.isGlanceExpanded) ? 0.6 : 0
    Behavior on edgeOpacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen || root.view === "feedback" || shape.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
    // Drawn as the island is, so the two edges antialias alike where they meet.
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeWidth: -1
      fillColor: root.theme.background
      PathSvg {
        readonly property real r: ear.r
        path: ear.mirrored
          ? "M 0 0 L 0 " + r + " L 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0 Z"
          : "M " + (r + 0.5) + " 0 L " + (r + 0.5) + " " + r + " L " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0 Z"
      }
    }
    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      opacity: ear.edgeOpacity
      visible: opacity > 0.01
      ShapePath {
        strokeWidth: 1
        strokeColor: root.theme.hairline
        fillColor: "transparent"
        PathSvg {
          readonly property real r: ear.r
          path: ear.mirrored
            ? "M 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0"
            : "M " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0"
        }
      }
    }
  }
}
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-file-select /usr/bin/eshos-file-select
ln -sfn ../share/eshos/bin/eshos-icons-remove /usr/bin/eshos-icons-remove
ln -sfn ../share/eshos/bin/eshos-menu /usr/bin/eshos-menu
ln -sfn ../share/eshos/bin/eshos-menu-input /usr/bin/eshos-menu-input
ln -sfn ../share/eshos/bin/eshos-menu-keybindings /usr/bin/eshos-menu-keybindings
ln -sfn ../share/eshos/bin/eshos-menu-select /usr/bin/eshos-menu-select
ln -sfn ../share/eshos/bin/eshos-theme-remove /usr/bin/eshos-theme-remove
ln -sfn ../share/eshos/bin/eshos-transcode /usr/bin/eshos-transcode
ln -sfn ../share/eshos/bin/eshos-tui-remove /usr/bin/eshos-tui-remove
