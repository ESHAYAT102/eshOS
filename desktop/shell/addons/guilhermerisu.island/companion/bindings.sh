#!/bin/bash
# The island's keybindings file, ~/.config/hypr/island-bindings.lua, which
# hyprland.lua loads right after the user's own bindings.
#
#   bindings.sh list             id, label, keys, command, and addon of every island action
#   bindings.sh bound            every live binding: keys, description, command
#   bindings.sh set <id> <keys>  bind an action ("" clears it)
#   bindings.sh addons <ids>     the enabled addons, comma-separated: the
#                                others' bindings are kept but switched off
#   bindings.sh reset            go back to the keys eshOS ships
set -euo pipefail

file="$HOME/.config/hypr/island-bindings.lua"
shipped="${ESHOS_SKEL:-/etc/skel}/.config/hypr/island-bindings.lua"
prefix="eshos-shell guilhermerisu.island"

# id|label|island command|addon
# An action that opens an addon's view is only bound while the addon is
# enabled (see `addons`).
catalog=(
  'menu|eshOS Menu|show menu'
  'apps|App Launcher|apps'
  'keybinds|Keybindings|show keybinds'
  'emoji|Emoji|show emoji'
  'clipboard|Clipboard|show clipboard'
  'themes|Themes|themes'
  'wallpapers|Wallpapers|wallpapers'
  'power|Power Menu|power'
  'controls|Control Center|toggle'
  'player|Now Playing|show player'
  'settings|Island Settings|show settings'
  'tray|System Tray|show tray|tray'
  'weather|Weather|show weather|weather'
  'calendar|Calendar|show calendar|calendar'
  'timer|Timer|show timer|timer'
  'stats|System Stats|addonSettings stats|stats'
  'agents|Agents|addonSettings agents|agents'
  'displays|Displays|addonSettings displays|displays'
)

field() { local IFS='|'; local parts=($1); printf '%s' "${parts[$2]:-}"; }

# "super + ctrl + e", "SUPER CTRL + E" → "SUPER + CTRL + E"
normalize() {
  local words=() mods=() key="" w
  read -ra words <<<"${1//+/ }"
  for w in "${words[@]}"; do
    w=${w^^}
    case "$w" in
      CONTROL) w=CTRL ;;
      META | WIN | LOGO | MOD4) w=SUPER ;;
    esac
    case "$w" in SUPER | SHIFT | CTRL | ALT) mods+=("$w") ;; *) key=$w ;; esac
  done
  [[ -n $key ]] || return 0
  local out="" m
  for m in SUPER SHIFT CTRL ALT; do
    [[ " ${mods[*]} " == *" $m "* ]] && out+="$m + "
  done
  printf '%s%s' "$out" "$key"
}

# Every live binding as "keys<TAB>description<TAB>command", from eshOS's own
# keybinding list. A list that can't be read counts as empty.
records() {
  eshos-menu-keybindings --records 2>/dev/null |
    while IFS=$'\t' read -r label _ arg; do
      [[ $label == *"→"* ]] || continue
      local keys=${label%%→*} description=${label#*→}
      keys=$(normalize "$keys")
      description=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<<"$description")
      [[ -n $keys ]] && printf '%s\t%s\t%s\n' "$keys" "$description" "$arg"
    done || true
}

# The file's current keys, as "command<TAB>keys", switched off or not. Without
# a file of the user's own, the shipped one answers.
current() {
  local source=$file
  [[ -f $source ]] || source=$shipped
  [[ -f $source ]] || return 0
  sed -nE 's/^(-- off: )?island\("([^"]*)", "[^"]*", "([^"]*)"\)$/\3\t\2/p' "$source"
}

# The enabled addons, as the file last recorded them.
enabled_addons=""
[[ -f $file ]] && enabled_addons=$(sed -n 's/^-- addons: //p' "$file" | head -n 1)

addon_enabled() {
  [[ -z $1 || ",$enabled_addons," == *",$1,"* ]]
}

declare -A keys_for
load_current() {
  local command keys spec
  while IFS=$'\t' read -r command keys; do
    for spec in "${catalog[@]}"; do
      if [[ $(field "$spec" 2) == "$command" ]]; then keys_for[$(field "$spec" 0)]=$keys; fi
    done
  done < <(current)
}

# Leaves the file alone when nothing in it would change.
write_file() {
  local tmp spec id
  mkdir -p "$(dirname "$file")"
  tmp=$(mktemp "$file.XXXXXX")
  {
    echo "-- Island keybindings, written by Island's setup. Change them in Island's"
    echo "-- Settings → Keybinds; removing one gives the key back to eshOS."
    echo "local function island(keys, description, command)"
    echo "  hl.unbind(keys)"
    echo "  o.bind(keys, description, \"$prefix \" .. command)"
    echo "end"
    echo
    echo "-- format: 2"
    echo "-- addons: $enabled_addons"
    for spec in "${catalog[@]}"; do
      id=$(field "$spec" 0)
      [[ -n ${keys_for[$id]:-} ]] || continue
      addon_enabled "$(field "$spec" 3)" || printf -- '-- off: '
      printf 'island("%s", "%s", "%s")\n' "${keys_for[$id]}" "$(field "$spec" 1)" "$(field "$spec" 2)"
    done
    echo
    echo "-- While Settings records a shortcut, the island switches to this submap so"
    echo "-- the keys reach it instead of running their bindings. Its one bind leaves it."
    echo 'hl.define_submap("island-record", function()'
    echo '  hl.bind("SUPER + SHIFT + CTRL + ALT + ESCAPE", hl.dsp.submap("reset"))'
    echo 'end)'
  } >"$tmp"
  if [[ -f $file ]] && cmp -s "$tmp" "$file"; then rm -f "$tmp"; else mv "$tmp" "$file"; fi
}

reload() { hyprctl reload >/dev/null 2>&1 || true; }

cmd_list() {
  load_current
  local spec id
  for spec in "${catalog[@]}"; do
    id=$(field "$spec" 0)
    printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$(field "$spec" 1)" "${keys_for[$id]:-}" "$prefix $(field "$spec" 2)" "$(field "$spec" 3)"
  done
}

known_id() {
  local spec
  for spec in "${catalog[@]}"; do [[ $(field "$spec" 0) == "$1" ]] && return 0; done
  echo "bindings.sh: unknown action: $1" >&2
  exit 1
}

cmd_set() {
  local id=$1 keys spec other
  known_id "$id"
  keys=$(normalize "${2:-}")
  if [[ -n $keys && ! $keys =~ ^[A-Z0-9_+\ :]+$ ]]; then
    echo "bindings.sh: invalid keys: $2" >&2
    exit 1
  fi
  load_current
  for spec in "${catalog[@]}"; do
    other=$(field "$spec" 0)
    if [[ -n $keys && $other != "$id" && ${keys_for[$other]:-} == "$keys" ]]; then keys_for[$other]=""; fi
  done
  keys_for[$id]=$keys
  write_file
  reload
}

# Reloads Hyprland only when a binding changed, so the island can call this on
# every start.
cmd_addons() {
  local wanted before
  wanted=$(tr ',' '\n' <<<"${1:-}" | sed '/^$/d' | sort -u | paste -sd, -)
  [[ -f $file ]] || return 0
  before=$(grep -v '^-- addons: ' "$file")
  enabled_addons=$wanted
  load_current
  write_file
  [[ $(grep -v '^-- addons: ' "$file") == "$before" ]] || reload
}

cmd_reset() {
  [[ -f $shipped ]] || { echo "bindings.sh: $shipped is missing" >&2; exit 1; }
  rm -f "$file"
  load_current
  write_file
  reload
}

case "${1:-}" in
  list) cmd_list ;;
  bound) records ;;
  set) (( $# >= 2 )) || { echo "Usage: bindings.sh set <id> <keys>" >&2; exit 1; }; cmd_set "$2" "${3:-}" ;;
  addons) cmd_addons "${2:-}" ;;
  reset) cmd_reset ;;
  *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
