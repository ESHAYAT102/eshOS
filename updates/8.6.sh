#!/usr/bin/bash
# eshOS 8.6
# - Hex replaces Voxtype for dictation and Pilot. New Hex profiles download Parakeet Unified English at first login.
# - Hold Super+X to dictate, use Super+Alt+X to annotate, or Ctrl+Alt+V to paste the last dictation.
set -euo pipefail

pin=ad202b7a8863970e4f461ebab778b20a53ffde54
sum=24243172e46834c787cb44b9445e61b300e7b76e7bae6eef05e92f4379129f4a
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot

# Build the reviewed AUR recipe in a private directory as a transient user.
# Only the finished package crosses back to the release worker.
if ! pacman -Qq hex-bin >/dev/null 2>&1; then
  if [[ -e /usr/bin/hex || -L /usr/bin/hex ]]; then
    echo "Cannot install Hex over an unowned /usr/bin/hex. Resolve this conflict and retry." >&2
    exit 1
  else
    deps=(base-devel git alsa-lib curl gcc-libs glibc libx11 libxcb libxcursor libxi
          libxkbcommon libxkbcommon-x11 openblas vulkan-icd-loader wayland wl-clipboard wtype)
    if ! pacman -T "${deps[@]}" >/dev/null; then
      pacman -Syu --needed --noconfirm "${deps[@]}"
    fi
    package=hex-bin-3.9.1-1-x86_64.pkg.tar.zst
    systemd-run --quiet --wait --pipe --collect -p DynamicUser=yes -p PrivateTmp=yes \
      -p WorkingDirectory=/tmp -E HOME=/tmp -E GIT_TERMINAL_PROMPT=0 \
      /usr/bin/bash -euc '
        git clone -q https://aur.archlinux.org/hex-bin.git recipe
        cd recipe
        git checkout -q --detach add528a73dbcef35806d747bdf1902a5d6d165dc
        makepkg --noconfirm --clean --nodeps >&2
        cat "$1"
      ' build "$package" >"$package"
    pacman -U --needed --noconfirm "./$package"
  fi
fi
if pacman -Qq hex-bin >/dev/null 2>&1; then
  systemctl --global enable hex.service
fi

# put <mode> <file>: replaces it with what is on stdin.
put() {
  case $2 in
    /usr/share/eshos/bin/eshos-hex-setup|/usr/lib/systemd/user/*/eshos.conf|*/addons/hex/*.qml)
      if [[ -e $2 || -L $2 ]]; then
        cat >/dev/null
        return
      fi ;;
  esac
  install -Dm"$1" /dev/stdin "$2"
}

# source: desktop/bin/eshos
put 755 /usr/share/eshos/bin/eshos <<'ESHOS_FILE'
#!/bin/bash

set -o pipefail

ESHOS_BIN_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
METADATA_SCAN_LIMIT=80

COMMAND_KEYS=()
ROUTE_COLLISIONS=()
declare -A COMMAND_ROUTE
declare -A COMMAND_FALLBACK_ROUTE
declare -A COMMAND_BINARY
declare -A COMMAND_GROUP
declare -A COMMAND_NAME
declare -A COMMAND_SUMMARY
declare -A COMMAND_USAGE
declare -A COMMAND_ARGS
declare -A COMMAND_SUBCOMMANDS
declare -A COMMAND_EXAMPLES
declare -A COMMAND_REQUIRES_SUDO
declare -A COMMAND_HIDDEN
declare -A COMMAND_ALIASES
declare -A COMMAND_HAS_SUMMARY
declare -A COMMAND_METADATA_ERRORS
declare -A ROUTE_TO_KEY
declare -A ROUTE_IS_ALIAS
declare -A BINARY_TO_KEY
declare -A GROUP_DESCRIPTIONS

GROUP_DESCRIPTIONS[agent]="AI coding agents, their usage, and subscription accounts"
GROUP_DESCRIPTIONS[ascii]="Text drawn as ASCII art"
GROUP_DESCRIPTIONS[audio]="Audio input and output controls"
GROUP_DESCRIPTIONS[bar]="eshOS shell bar layout and settings"
GROUP_DESCRIPTIONS[battery]="Battery status helpers"
GROUP_DESCRIPTIONS[bluetooth]="Bluetooth device controls"
GROUP_DESCRIPTIONS[boot]="Boot loader, boot images and snapshot boot entries"
GROUP_DESCRIPTIONS[branch]="eshOS git branch management"
GROUP_DESCRIPTIONS[branding]="About and screensaver branding"
GROUP_DESCRIPTIONS[brightness]="Display and keyboard brightness"
GROUP_DESCRIPTIONS[camera]="Webcam relay and image tuning"
GROUP_DESCRIPTIONS[capture]="Screenshots and screen recording"
GROUP_DESCRIPTIONS[channel]="eshOS release channel management"
GROUP_DESCRIPTIONS[clipboard]="Clipboard helpers"
GROUP_DESCRIPTIONS[cmd]="Command and shortcut helpers"
GROUP_DESCRIPTIONS[config]="System configuration helpers"
GROUP_DESCRIPTIONS[crash]="Crash notification controls"
GROUP_DESCRIPTIONS[finalize]="Finalize user setup"
GROUP_DESCRIPTIONS[default]="Default application selection"
GROUP_DESCRIPTIONS[dev]="eshOS development tools"
GROUP_DESCRIPTIONS[device]="Hardware controls and settings"
GROUP_DESCRIPTIONS[disk]="Disk performance helpers"
GROUP_DESCRIPTIONS[dictation]="Dictation recording"
GROUP_DESCRIPTIONS[display]="Display and text scaling"
GROUP_DESCRIPTIONS[dns]="DNS resolver configuration"
GROUP_DESCRIPTIONS[dock]="Dock shown on floating workspaces"
GROUP_DESCRIPTIONS[drive]="Drive selection and encryption"
GROUP_DESCRIPTIONS[file]="File selection helpers"
GROUP_DESCRIPTIONS[font]="Font management"
GROUP_DESCRIPTIONS[games]="Game launchers and helpers"
GROUP_DESCRIPTIONS[hibernation]="Hibernation setup and removal"
GROUP_DESCRIPTIONS[hook]="User hook runner"
GROUP_DESCRIPTIONS[hw]="Hardware detection"
GROUP_DESCRIPTIONS[hyprland]="Hyprland window, monitor, and toggle controls"
GROUP_DESCRIPTIONS[icons]="App icon set management"
GROUP_DESCRIPTIONS[install]="Optional software installers"
GROUP_DESCRIPTIONS[installed]="Installed optional service checks"
GROUP_DESCRIPTIONS[launch]="Application launchers"
GROUP_DESCRIPTIONS[kernel]="Default boot kernel selection"
GROUP_DESCRIPTIONS[language]="Display language and system locale"
GROUP_DESCRIPTIONS[menu]="eshOS menu commands"
GROUP_DESCRIPTIONS[migrate]="Migration runner"
GROUP_DESCRIPTIONS[monitor]="Monitor status helpers"
GROUP_DESCRIPTIONS[network]="Network, Wi-Fi, and Ethernet controls"
GROUP_DESCRIPTIONS[notification]="Notification helpers"
GROUP_DESCRIPTIONS[models]="Open models running on this machine and the tailnet"
GROUP_DESCRIPTIONS[mise]="Mise tool wrappers"
GROUP_DESCRIPTIONS[openclaw]="OpenClaw agent platform setup"
GROUP_DESCRIPTIONS[osd]="On-screen display status helpers"
GROUP_DESCRIPTIONS[pkg]="Package management helpers"
GROUP_DESCRIPTIONS[plugin]="eshOS shell plugin and bar widget management"
GROUP_DESCRIPTIONS[power]="Power supply detection"
GROUP_DESCRIPTIONS[powerprofiles]="Power profile management"
GROUP_DESCRIPTIONS[refresh]="Reset config to defaults"
GROUP_DESCRIPTIONS[region]="The region this machine was installed for, and how dates, times, numbers and units are written"
GROUP_DESCRIPTIONS[reinstall]="Reinstall and reset workflows"
GROUP_DESCRIPTIONS[reminder]="Desktop notification reminders"
GROUP_DESCRIPTIONS[remove]="Removal workflows"
GROUP_DESCRIPTIONS[restart]="Restart eshOS components"
GROUP_DESCRIPTIONS[rollcall]="Hardware roll call: what answers, what is there but broken, what is absent"
GROUP_DESCRIPTIONS[setup]="Interactive setup wizards"
GROUP_DESCRIPTIONS[shell]="eshOS shell IPC helpers"
GROUP_DESCRIPTIONS[snapshot]="System snapshots"
GROUP_DESCRIPTIONS[sudo]="Sudo configuration helpers"
GROUP_DESCRIPTIONS[system]="System status, reboot, shutdown, logout, and lock"
GROUP_DESCRIPTIONS[tailscale]="Tailscale helpers"
GROUP_DESCRIPTIONS[theme]="Theme management"
GROUP_DESCRIPTIONS[toggle]="Toggle eshOS features"
GROUP_DESCRIPTIONS[transcode]="Image and video transcoding"
GROUP_DESCRIPTIONS[tui]="Terminal UI launchers"
GROUP_DESCRIPTIONS[update]="eshOS and system updates"
GROUP_DESCRIPTIONS[version]="Version and channel information"
GROUP_DESCRIPTIONS[weather]="Weather status"
GROUP_DESCRIPTIONS[webapp]="Web app launchers"
GROUP_DESCRIPTIONS[wifi]="Wi-Fi helpers"
GROUP_DESCRIPTIONS[windows]="Windows VM management"

join_words() {
  local separator="$1"
  shift
  local joined=""

  for word in "$@"; do
    if [[ -z $joined ]]; then
      joined="$word"
    else
      joined+="$separator$word"
    fi
  done

  printf '%s' "$joined"
}

append_pipe_value() {
  local current="$1"
  local addition="$2"

  if [[ -z $current ]]; then
    printf '%s' "$addition"
  else
    printf '%s|%s' "$current" "$addition"
  fi
}

# A route can resolve to a binary before all args are consumed (`update aur` only matches the `update` binary, leaving `aur` and `--help` as leftovers)
# --help must never be lost among those leftovers and get forwarded into the real command, so this checks the whole remainder rather than just the first token.
# A `--` marks everything after it as belonging to the command itself, so scanning stops there.
remaining_has_help_flag() {
  local token=""

  for token in "$@"; do
    [[ $token == "--" ]] && break
    [[ $token == "--help" || $token == "-h" ]] && return 0
  done

  return 1
}

remaining_has_json_flag() {
  local token=""

  for token in "$@"; do
    [[ $token == "--" ]] && break
    [[ $token == "--json" ]] && return 0
  done

  return 1
}

register_route() {
  local route="$1"
  local key="$2"
  local is_alias="${3:-false}"

  [[ -z $route || -z $key ]] && return

  if [[ -n ${ROUTE_TO_KEY[$route]} && ${ROUTE_TO_KEY[$route]} != "$key" ]]; then
    ROUTE_COLLISIONS+=("$route -> ${ROUTE_TO_KEY[$route]} conflicts with $key")
    return
  fi

  ROUTE_TO_KEY["$route"]="$key"
  if [[ $is_alias == "true" ]]; then
    ROUTE_IS_ALIAS["$route"]="true"
  fi
}

store_command_metadata() {
  local file_binary="$1"
  local group="$2"
  local name="$3"
  local name_seen="$4"
  local summary="$5"
  local has_summary="$6"
  local fallback_summary="$7"
  local args="$8"
  local subcommands="$9"
  local examples="${10}"
  local aliases="${11}"
  local requires_sudo="${12}"
  local hidden="${13}"
  local metadata_errors="${14}"

  local stem="${file_binary#eshos-}"
  local fallback_group="$stem"
  local fallback_name=""
  local fallback_route="eshos ${stem//-/ }"

  if [[ $stem == *-* ]]; then
    fallback_group="${stem%%-*}"
    fallback_name="${stem#*-}"
    fallback_name="${fallback_name//-/ }"
  fi

  [[ -z $group ]] && group="$fallback_group"
  [[ $name_seen != "true" ]] && name="$fallback_name"
  [[ -z $summary && -n $fallback_summary ]] && summary="$fallback_summary"
  [[ -z $summary ]] && summary="Run the ${stem//-/ } command"
  local route="eshos $group"
  if [[ -n $name ]]; then
    route+=" $name"
  fi

  # Subcommands stand in for args, as alternatives: `use <id> | reset | ...`
  if [[ -z $args && -n $subcommands ]]; then
    local subcommand_args=""
    local subcommand_summary=""
    while IFS=$'\t' read -r subcommand_args subcommand_summary; do
      args+="${args:+ | }$subcommand_args"
    done <<<"${subcommands%$'\n'}"
  fi

  local usage="$route"
  if [[ -n $args ]]; then
    usage+=" $args"
  fi

  [[ $requires_sudo == "true" ]] || requires_sudo="false"
  [[ $hidden == "true" ]] || hidden="false"

  local key="$file_binary"
  COMMAND_KEYS+=("$key")
  COMMAND_ROUTE["$key"]="$route"
  COMMAND_FALLBACK_ROUTE["$key"]="$fallback_route"
  COMMAND_BINARY["$key"]="$file_binary"
  COMMAND_GROUP["$key"]="$group"
  COMMAND_NAME["$key"]="$name"
  COMMAND_SUMMARY["$key"]="$summary"
  COMMAND_USAGE["$key"]="$usage"
  COMMAND_ARGS["$key"]="$args"
  COMMAND_SUBCOMMANDS["$key"]="${subcommands%$'\n'}"
  COMMAND_EXAMPLES["$key"]="$examples"
  COMMAND_REQUIRES_SUDO["$key"]="$requires_sudo"
  COMMAND_HIDDEN["$key"]="$hidden"
  COMMAND_HAS_SUMMARY["$key"]="$has_summary"
  COMMAND_METADATA_ERRORS["$key"]="$metadata_errors"

  BINARY_TO_KEY["$file_binary"]="$key"
  register_route "$route" "$key"
  register_route "$fallback_route" "$key"

  if [[ -n $aliases ]]; then
    local alias_route=""
    local alias_routes=()
    IFS='|' read -ra alias_routes <<<"$aliases"
    for alias_route in "${alias_routes[@]}"; do
      alias_route="${alias_route# }"
      alias_route="${alias_route% }"
      [[ -z $alias_route || $alias_route == "$route" ]] && continue
      register_route "$alias_route" "$key" true
      if [[ -z ${COMMAND_ALIASES[$key]:-} ]]; then
        COMMAND_ALIASES["$key"]="$alias_route"
      else
        COMMAND_ALIASES["$key"]="${COMMAND_ALIASES[$key]}|$alias_route"
      fi
    done
  fi
}

register_command() {
  local file="$1"
  local file_binary="${file##*/}"
  local group=""
  local name=""
  local summary=""
  local args=""
  local subcommands=""
  local examples=""
  local aliases=""
  local requires_sudo=""
  local hidden=""
  local line=""
  local metadata_key=""
  local metadata_value=""
  local line_count=0
  local name_seen="false"
  local fallback_summary=""
  local has_summary="false"
  local metadata_errors=""

  while IFS= read -r line && (( line_count < METADATA_SCAN_LIMIT )); do
    line_count=$((line_count + 1))

    if (( line_count == 1 )) && [[ $line == "#!"* ]]; then
      continue
    fi

    if [[ $line =~ ^[[:space:]]*$ ]]; then
      continue
    fi

    if [[ ! $line =~ ^[[:space:]]*# ]]; then
      break
    fi

    if [[ $line =~ ^[[:space:]]*#[[:space:]]*eshos:([[:alnum:]_-]+)=(.*)$ ]]; then
      metadata_key="${BASH_REMATCH[1]}"
      metadata_value="${BASH_REMATCH[2]}"
      metadata_value="${metadata_value%$'\r'}"
      metadata_value="${metadata_value//$'\t'/ }"

      case "$metadata_key" in
      group)
        group="$metadata_value"
        ;;
      name)
        name="$metadata_value"
        name_seen="true"
        ;;
      summary)
        summary="$metadata_value"
        [[ -n $metadata_value ]] && has_summary="true"
        ;;
      args)
        args="$metadata_value"
        ;;
      subcommand)
        if [[ $metadata_value == *" — "* ]]; then
          subcommands+="${metadata_value%% — *}"$'\t'"${metadata_value#* — }"$'\n'
        else
          metadata_errors=$(append_pipe_value "$metadata_errors" "subcommand must be '<args> — <summary>'")
        fi
        ;;
      examples)
        examples="$metadata_value"
        ;;
      alias | aliases)
        aliases="$metadata_value"
        ;;
      requires-sudo)
        requires_sudo="$metadata_value"
        [[ $metadata_value == "true" ]] || metadata_errors=$(append_pipe_value "$metadata_errors" "requires-sudo must be omitted or true")
        ;;
      hidden)
        hidden="$metadata_value"
        [[ $metadata_value == "true" ]] || metadata_errors=$(append_pipe_value "$metadata_errors" "hidden must be omitted or true")
        ;;
      *)
        ;;
      esac
    elif [[ -z $fallback_summary && $line =~ ^[[:space:]]*#[[:space:]]*(.+)$ ]]; then
      fallback_summary="${BASH_REMATCH[1]}"
      fallback_summary="${fallback_summary%$'\r'}"
      fallback_summary="${fallback_summary//$'\t'/ }"

      if [[ -z $fallback_summary || $fallback_summary == eshos:* ]]; then
        fallback_summary=""
      fi
    fi
  done <"$file"

  store_command_metadata \
    "$file_binary" "$group" "$name" "$name_seen" "$summary" "$has_summary" \
    "$fallback_summary" "$args" "$subcommands" "$examples" "$aliases" \
    "$requires_sudo" "$hidden" "$metadata_errors"
}

# Scan a batch of command headers in one awk pass (~7ms for all ~630 files vs
# ~260ms in pure-Bash read/regex loops). Single-file loads stay in Bash to
# avoid an awk fork.
register_command_files() {
  (( $# > 0 )) || return 0
  if (( $# == 1 )); then
    register_command "$1"
    return 0
  fi

  local key route fallback_route group name summary usage args subcommands_raw
  local examples aliases requires_sudo hidden has_summary metadata_errors
  local subcommands sub_entry alias_route
  local -a alias_routes

  while IFS=$'\x1f' read -r \
    key route fallback_route group name summary usage args subcommands_raw \
    examples aliases requires_sudo hidden has_summary metadata_errors; do
    subcommands=""
    if [[ -n $subcommands_raw ]]; then
      subcommands="${subcommands_raw//$'\x1d'/$'\t'}"
      subcommands="${subcommands//$'\x1e'/$'\n'}"
    fi

    COMMAND_KEYS+=("$key")
    COMMAND_ROUTE["$key"]="$route"
    COMMAND_FALLBACK_ROUTE["$key"]="$fallback_route"
    COMMAND_BINARY["$key"]="$key"
    COMMAND_GROUP["$key"]="$group"
    COMMAND_NAME["$key"]="$name"
    COMMAND_SUMMARY["$key"]="$summary"
    COMMAND_USAGE["$key"]="$usage"
    COMMAND_ARGS["$key"]="$args"
    COMMAND_SUBCOMMANDS["$key"]="$subcommands"
    COMMAND_EXAMPLES["$key"]="$examples"
    COMMAND_REQUIRES_SUDO["$key"]="$requires_sudo"
    COMMAND_HIDDEN["$key"]="$hidden"
    COMMAND_HAS_SUMMARY["$key"]="$has_summary"
    COMMAND_METADATA_ERRORS["$key"]="$metadata_errors"
    BINARY_TO_KEY["$key"]="$key"

    if [[ -n ${ROUTE_TO_KEY[$route]:-} && ${ROUTE_TO_KEY[$route]} != "$key" ]]; then
      ROUTE_COLLISIONS+=("$route -> ${ROUTE_TO_KEY[$route]} conflicts with $key")
    else
      ROUTE_TO_KEY["$route"]="$key"
    fi

    if [[ $fallback_route != "$route" ]]; then
      if [[ -n ${ROUTE_TO_KEY[$fallback_route]:-} && ${ROUTE_TO_KEY[$fallback_route]} != "$key" ]]; then
        ROUTE_COLLISIONS+=("$fallback_route -> ${ROUTE_TO_KEY[$fallback_route]} conflicts with $key")
      else
        ROUTE_TO_KEY["$fallback_route"]="$key"
      fi
    fi

    if [[ -n $aliases ]]; then
      IFS='|' read -ra alias_routes <<<"$aliases"
      for alias_route in "${alias_routes[@]}"; do
        if [[ -n ${ROUTE_TO_KEY[$alias_route]:-} && ${ROUTE_TO_KEY[$alias_route]} != "$key" ]]; then
          ROUTE_COLLISIONS+=("$alias_route -> ${ROUTE_TO_KEY[$alias_route]} conflicts with $key")
        else
          ROUTE_TO_KEY["$alias_route"]="$key"
          ROUTE_IS_ALIAS["$alias_route"]="true"
        fi
      done
      COMMAND_ALIASES["$key"]="$aliases"
    fi
  done < <(
    awk -v limit="$METADATA_SCAN_LIMIT" '
      function append_err(msg) {
        metadata_errors = (metadata_errors == "" ? msg : metadata_errors "|" msg)
      }
      function reset_file(path) {
        file_binary = path
        sub(/^.*\//, "", file_binary)
        group = ""; name = ""; name_seen = 0
        summary = ""; has_summary = "false"; fallback_summary = ""
        args = ""; subcommands = ""; sub_args_joined = ""
        examples = ""; aliases = ""
        requires_sudo = ""; hidden = ""; metadata_errors = ""
      }
      function emit_file(   stem, fallback_group, fallback_name, fallback_route, dash, route, usage, n, i, a, clean_aliases, parts) {
        stem = file_binary
        sub(/^eshos-/, "", stem)
        fallback_group = stem
        fallback_name = ""
        fallback_route = stem
        gsub(/-/, " ", fallback_route)
        fallback_route = "eshos " fallback_route

        dash = index(stem, "-")
        if (dash > 0) {
          fallback_group = substr(stem, 1, dash - 1)
          fallback_name = substr(stem, dash + 1)
          gsub(/-/, " ", fallback_name)
        }

        if (group == "") group = fallback_group
        if (!name_seen) name = fallback_name
        if (summary == "" && fallback_summary != "") summary = fallback_summary
        if (summary == "") {
          summary = stem
          gsub(/-/, " ", summary)
          summary = "Run the " summary " command"
        }

        route = "eshos " group
        if (name != "") route = route " " name

        if (args == "" && sub_args_joined != "") args = sub_args_joined
        usage = (args != "" ? route " " args : route)
        if (requires_sudo != "true") requires_sudo = "false"
        if (hidden != "true") hidden = "false"

        clean_aliases = ""
        if (aliases != "") {
          n = split(aliases, parts, "|")
          for (i = 1; i <= n; i++) {
            a = parts[i]
            sub(/^ /, "", a)
            sub(/ $/, "", a)
            if (a == "" || a == route) continue
            clean_aliases = (clean_aliases == "" ? a : clean_aliases "|" a)
          }
        }

        printf "%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n", \
          file_binary, route, fallback_route, group, name, summary, usage, args, \
          subcommands, examples, clean_aliases, requires_sudo, hidden, has_summary, metadata_errors
      }
      BEGINFILE {
        reset_file(FILENAME)
        if (ERRNO != "") {
          printf "eshos: %s: %s\n", FILENAME, ERRNO > "/dev/stderr"
          emit_file()
          nextfile
        }
      }
      ENDFILE { emit_file() }
      FNR > limit { nextfile }
      FNR == 1 && /^#!/ { next }
      /^[[:space:]]*$/ { next }
      !/^[[:space:]]*#/ { nextfile }
      {
        if (match($0, /^[[:space:]]*#[[:space:]]*eshos:([[:alnum:]_-]+)=(.*)$/, m)) {
          k = m[1]
          v = m[2]
          sub(/\r$/, "", v)
          gsub(/\t/, " ", v)
          if (k == "group") group = v
          else if (k == "name") { name = v; name_seen = 1 }
          else if (k == "summary") { summary = v; if (v != "") has_summary = "true" }
          else if (k == "args") args = v
          else if (k == "subcommand") {
            sep = index(v, " — ")
            if (sep > 0) {
              sa = substr(v, 1, sep - 1)
              ss = substr(v, sep + length(" — "))
              entry = sa "\x1d" ss
              subcommands = (subcommands == "" ? entry : subcommands "\x1e" entry)
              sub_args_joined = (sub_args_joined == "" ? sa : sub_args_joined " | " sa)
            } else {
              append_err("subcommand must be \x27<args> — <summary>\x27")
            }
          }
          else if (k == "examples") examples = v
          else if (k == "alias" || k == "aliases") aliases = v
          else if (k == "requires-sudo") {
            requires_sudo = v
            if (v != "true") append_err("requires-sudo must be omitted or true")
          }
          else if (k == "hidden") {
            hidden = v
            if (v != "true") append_err("hidden must be omitted or true")
          }
        } else if (fallback_summary == "" && match($0, /^[[:space:]]*#[[:space:]]*(.+)$/, m)) {
          v = m[1]
          sub(/\r$/, "", v)
          gsub(/\t/, " ", v)
          if (v != "" && v !~ /^eshos:/) fallback_summary = v
        }
      }
    ' "$@"
  )
}

reset_commands() {
  COMMAND_KEYS=()
  ROUTE_COLLISIONS=()
  COMMAND_ROUTE=() COMMAND_FALLBACK_ROUTE=() COMMAND_BINARY=() COMMAND_GROUP=() COMMAND_NAME=()
  COMMAND_SUMMARY=() COMMAND_USAGE=() COMMAND_ARGS=() COMMAND_SUBCOMMANDS=() COMMAND_EXAMPLES=() COMMAND_REQUIRES_SUDO=()
  COMMAND_HIDDEN=() COMMAND_ALIASES=() COMMAND_HAS_SUMMARY=() COMMAND_METADATA_ERRORS=()
  ROUTE_TO_KEY=() ROUTE_IS_ALIAS=() BINARY_TO_KEY=()
}

load_commands() {
  local file=""
  local files=()

  for file in "$ESHOS_BIN_DIR"/eshos-*; do
    [[ -f $file && -x $file ]] || continue
    files+=("$file")
  done

  register_command_files "${files[@]}"
}

# Only a command whose route starts with "eshos <first>" can resolve a route
# beginning with that word: one in the <first> group by filename or metadata, or
# one with an alias under it. Loading just those resolves aliases and
# metadata-moved routes without reading every header. A superset is harmless,
# and they register in the same order a full load would use.
load_route_candidates() {
  local first="$1"
  local -A seen=()
  local file=""
  local files=()

  [[ $first =~ ^[[:alnum:]][[:alnum:]_-]*$ ]] || return 1

  for file in "$ESHOS_BIN_DIR/eshos-$first"-*; do
    seen["$file"]=1
  done
  while IFS= read -r file; do
    seen["$file"]=1
  done < <(grep -l -E -e "eshos:group=$first([^[:alnum:]_-]|$)" -e "eshos:alias(es)?=.*eshos[[:space:]]+$first([[:space:]]|\||$)" "$ESHOS_BIN_DIR"/eshos-* 2>/dev/null)

  # The full load's own glob, so colliding routes register in the same order.
  # When only one candidate matched, order cannot matter, skipping the full glob.
  if (( ${#seen[@]} == 1 )); then
    for file in "${!seen[@]}"; do
      [[ -f $file && -x $file ]] && files+=("$file")
    done
  else
    for file in "$ESHOS_BIN_DIR"/eshos-*; do
      [[ -n ${seen[$file]:-} && -f $file && -x $file ]] || continue
      files+=("$file")
    done
  fi

  register_command_files "${files[@]}"
}

load_command_by_binary() {
  local binary="$1"
  local file="$ESHOS_BIN_DIR/$binary"

  [[ -f $file && -x $file ]] || return 1
  register_command "$file"
}

load_child_commands_by_binary() {
  local binary="$1"
  local file=""
  local files=()

  for file in "$ESHOS_BIN_DIR/$binary"-*; do
    [[ -f $file && -x $file ]] || continue
    files+=("$file")
  done

  register_command_files "${files[@]}"
}

group_has_child_commands() {
  local group="$1"
  local file=""

  for file in "$ESHOS_BIN_DIR/eshos-$group"-*; do
    [[ -f $file && -x $file ]] && return 0
  done

  return 1
}

group_has_binary_commands() {
  local group="$1"

  [[ -x $ESHOS_BIN_DIR/eshos-$group ]] && return 0
  group_has_child_commands "$group"
}

command_requires_args() {
  local key="$1"
  local args="${COMMAND_ARGS[$key]}"
  local required="$args"

  while [[ $required =~ ^(.*)\[[^][]*\](.*)$ ]]; do
    required="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  done

  required="${required// /}"
  [[ -n $required ]]
}

# A command whose documented arguments are all flags can't take a word, so a
# word after it names something else: `eshos agent account` is the account
# commands, not an argument to eshos-agent.
command_takes_only_flags() {
  local key="$1"
  local args="${COMMAND_ARGS[$key]}"
  local token=""
  local tokens=()
  local in_option=false

  [[ -n $args ]] || return 1
  read -ra tokens <<<"$args"
  # An optional flag may name its value, as in [--model <name>]; the value
  # placeholder belongs to the flag and isn't a positional argument.
  for token in "${tokens[@]}"; do
    if [[ $token == -* || $token == "[-"* ]]; then
      if [[ $token == "[-"* && $token != *"]" ]]; then
        in_option=true
      else
        in_option=false
      fi
    elif [[ $in_option == true ]]; then
      if [[ $token == *"]" ]]; then
        in_option=false
      fi
    else
      return 1
    fi
  done
}

load_group_commands() {
  local group="$1"
  local file=""
  local files=()

  if [[ -f $ESHOS_BIN_DIR/eshos-$group && -x $ESHOS_BIN_DIR/eshos-$group ]]; then
    files+=("$ESHOS_BIN_DIR/eshos-$group")
  fi

  for file in "$ESHOS_BIN_DIR/eshos-$group"-*; do
    [[ -f $file && -x $file ]] || continue
    files+=("$file")
  done

  register_command_files "${files[@]}"
}

resolve_direct_route() {
  local argc="$1"
  shift
  local args=("$@")
  local prefix_count=0
  local route=""
  local binary=""
  local candidate=""

  for (( prefix_count = argc; prefix_count >= 1; prefix_count-- )); do
    route="eshos $(join_words " " "${args[@]:0:prefix_count}")"

    binary="eshos-$(join_words "-" "${args[@]:0:prefix_count}")"
    candidate="$ESHOS_BIN_DIR/$binary"
    if [[ -f $candidate && -x $candidate ]]; then
      DIRECT_RESOLVED_BINARY="$binary"
      DIRECT_RESOLVED_COUNT="$prefix_count"
      DIRECT_RESOLVED_ROUTE="$route"
      return 0
    fi
  done

  return 1
}

sorted_keys() {
  local include_all="$1"
  local key=""

  for key in "${COMMAND_KEYS[@]}"; do
    if [[ $include_all != "true" && ${COMMAND_HIDDEN[$key]} == "true" ]]; then
      continue
    fi
    printf '%s\t%s\n' "${COMMAND_ROUTE[$key]}" "$key"
  done | sort -u | cut -f2-
}

fallback_group_for_key() {
  local key="$1"
  local fallback="${COMMAND_FALLBACK_ROUTE[$key]#eshos }"

  printf '%s' "${fallback%% *}"
}

command_route_for_group() {
  local key="$1"
  local group="$2"

  if [[ $(fallback_group_for_key "$key") == "$group" && ${COMMAND_GROUP[$key]} != "$group" ]]; then
    printf '%s' "${COMMAND_FALLBACK_ROUTE[$key]}"
  else
    printf '%s' "${COMMAND_ROUTE[$key]}"
  fi
}

# Appends a command's table rows under the given route to the named variable:
# one per declared subcommand, each with its own summary, or a single row with
# the full usage. Appending in place keeps full listings free of a subshell per
# command.
append_command_rows() {
  local -n command_rows_ref="$1"
  local key="$2"
  local route="$3"
  local subcommand_args=""
  local subcommand_summary=""

  if [[ -n ${COMMAND_SUBCOMMANDS[$key]} ]]; then
    while IFS=$'\t' read -r subcommand_args subcommand_summary; do
      command_rows_ref+="$route $subcommand_args"$'\t'"$subcommand_summary"$'\n'
    done <<<"${COMMAND_SUBCOMMANDS[$key]}"
  else
    command_rows_ref+="$route${COMMAND_ARGS[$key]:+ ${COMMAND_ARGS[$key]}}"$'\t'"${COMMAND_SUMMARY[$key]}"$'\n'
  fi
}

sorted_group_keys() {
  local group="$1"
  local include_all="$2"
  local key=""
  local fallback_group=""
  local route=""

  for key in "${COMMAND_KEYS[@]}"; do
    if [[ $include_all != "true" && ${COMMAND_HIDDEN[$key]} == "true" ]]; then
      continue
    fi

    fallback_group=$(fallback_group_for_key "$key")
    if [[ ${COMMAND_GROUP[$key]} != "$group" && $fallback_group != "$group" ]]; then
      continue
    fi

    route=$(command_route_for_group "$key" "$group")
    printf '%s\t%s\n' "$route" "$key"
  done | sort -u | cut -f2-
}

pipe_values_as_lines() {
  local values="$1"
  local value=""
  local items=()

  IFS='|' read -ra items <<<"$values"
  for value in "${items[@]}"; do
    value="${value# }"
    value="${value% }"
    [[ -n $value ]] && printf '%s\n' "$value"
  done
}

examples_as_lines() {
  pipe_values_as_lines "$1"
}

show_group_list() {
  local sorted_group=""

  printf '%s\n' "${!GROUP_DESCRIPTIONS[@]}" | sort | while IFS= read -r sorted_group; do
    [[ -n $sorted_group ]] || continue
    printf '  %-14s %s\n' "$sorted_group" "${GROUP_DESCRIPTIONS[$sorted_group]}"
  done
}

show_main_help() {
  cat <<'EOF'
eshOS command center

Usage:
  eshos <command> [args...]
  eshos commands [--all] [--json] [--check]
  eshos <group> --help
  eshos <group> <command> --help

Common commands:
  eshos update              Update eshOS and system packages
  eshos theme list          List available themes
  eshos theme set <name>    Apply a theme
  eshos font list           List available fonts
  eshos screenshot          Take a screenshot
  eshos-debug               Print debugging information

Groups:
EOF
  show_group_list
  cat <<'EOF'

Discovery:
  eshos commands            List all commands
  eshos commands --all      Include commands explicitly marked hidden
  eshos commands --json     Machine-readable command list
  eshos commands --check    Validate command metadata and routes
EOF
}

show_commands_help() {
  cat <<'EOF'
Usage:
  eshos commands [--all] [--json] [--markdown] [--check]

List commands known to the eshOS command center.

Options:
  --all       Include commands explicitly marked hidden
  --json      Emit machine-readable JSON
  --markdown  Emit a Markdown command table
  --check     Validate command metadata and route collisions
EOF
}

print_command_table() {
  local rows="$1"
  local max_width=0
  local width=0
  local command=""
  local rest=""
  local summary=""

  while IFS=$'\t' read -r command rest; do
    [[ -n $command ]] || continue
    width=${#command}
    (( width > max_width )) && max_width=$width
  done <<<"$rows"

  # Cap the column so a usage longer than 48 characters pushes only its own summary
  # along, rather than padding every row out past the edge of a normal terminal.
  (( max_width > 48 )) && max_width=48

  while IFS=$'\t' read -r command rest; do
    [[ -n $command ]] || continue

    printf '  %-*s  %s\n' "$max_width" "$command" "$rest"
  done <<<"$rows"
}

show_commands() {
  local include_all="$1"
  local key=""
  local route=""
  local rows=""
  local alias_rows=""

  if [[ $include_all == "true" ]]; then
    echo "eshOS commands (all):"
  else
    echo "eshOS commands:"
  fi

  while IFS= read -r key; do
    [[ -n $key ]] || continue
    append_command_rows rows "$key" "${COMMAND_ROUTE[$key]}"
  done < <(sorted_keys "$include_all")

  print_command_table "$rows"

  for route in "${!ROUTE_IS_ALIAS[@]}"; do
    key="${ROUTE_TO_KEY[$route]}"
    if [[ $include_all != "true" && ${COMMAND_HIDDEN[$key]} == "true" ]]; then
      continue
    fi
    alias_rows+="$route"$'\t'"${COMMAND_ROUTE[$key]}"$'\n'
  done

  if [[ -n $alias_rows ]]; then
    echo ""
    echo "Aliases:"
    print_command_table "$(printf '%s' "$alias_rows" | sort)"
  fi
}

markdown_escape() {
  local value="$1"
  value="${value//|/\\|}"
  printf '%s' "$value"
}

show_commands_markdown() {
  local include_all="$1"
  local key=""
  local rows=""
  local usage=""
  local summary=""

  echo "| Command | Binary | Summary |"
  echo "| --- | --- | --- |"

  while IFS= read -r key; do
    [[ -n $key ]] || continue
    rows=""
    append_command_rows rows "$key" "${COMMAND_ROUTE[$key]}"
    while IFS=$'\t' read -r usage summary; do
      printf '| `%s` | `%s` | %s |\n' \
        "$(markdown_escape "$usage")" \
        "$(markdown_escape "${COMMAND_BINARY[$key]}")" \
        "$(markdown_escape "$summary")"
    done <<<"${rows%$'\n'}"
  done < <(sorted_keys "$include_all")
}

emit_command_record() {
  local key="$1"

  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "${COMMAND_ROUTE[$key]}" \
    "${COMMAND_BINARY[$key]}" \
    "${COMMAND_GROUP[$key]}" \
    "${COMMAND_NAME[$key]}" \
    "${COMMAND_SUMMARY[$key]}" \
    "${COMMAND_REQUIRES_SUDO[$key]}" \
    "${COMMAND_HIDDEN[$key]}" \
    "${COMMAND_ARGS[$key]}" \
    "${COMMAND_EXAMPLES[$key]}" \
    "${COMMAND_ALIASES[$key]}" \
    "${COMMAND_FALLBACK_ROUTE[$key]}" \
    "${COMMAND_USAGE[$key]}"
}

emit_command_records() {
  local include_all="$1"
  local key=""

  while IFS= read -r key; do
    [[ -n $key ]] || continue
    emit_command_record "$key"
  done < <(sorted_keys "$include_all")
}

commands_json_filter() {
  cat <<'EOF'
[inputs | split("\t") | {
  route: .[0],
  binary: .[1],
  group: .[2],
  name: .[3],
  summary: .[4],
  requires_sudo: (.[5] == "true"),
  hidden: (.[6] == "true"),
  args: .[7],
  examples: (.[8] | split("|") | map(gsub("^ +| +$"; "")) | map(select(length > 0))),
  aliases: (.[9] | split("|") | map(gsub("^ +| +$"; "")) | map(select(length > 0))),
  filename_route: .[10],
  routes: ([.[0], .[10]] + (.[9] | split("|") | map(gsub("^ +| +$"; "")) | map(select(length > 0))) | unique)
}] | {ok: true, commands: .}
EOF
}

show_commands_json() {
  local include_all="$1"

  emit_command_records "$include_all" | jq -Rn "$(commands_json_filter)"
}

show_commands_check() {
  local failures=0
  local collision=""
  local key=""
  local error=""

  for collision in "${ROUTE_COLLISIONS[@]}"; do
    echo "Route collision: $collision" >&2
    failures=$((failures + 1))
  done

  for key in "${COMMAND_KEYS[@]}"; do
    if [[ ${COMMAND_HAS_SUMMARY[$key]} != "true" ]]; then
      echo "Missing metadata summary: ${COMMAND_BINARY[$key]}" >&2
      failures=$((failures + 1))
    fi

    if [[ -n ${COMMAND_METADATA_ERRORS[$key]} ]]; then
      while IFS= read -r error; do
        [[ -n $error ]] || continue
        echo "Invalid metadata in ${COMMAND_BINARY[$key]}: $error" >&2
        failures=$((failures + 1))
      done < <(pipe_values_as_lines "${COMMAND_METADATA_ERRORS[$key]}")
    fi

    if [[ ! -x $ESHOS_BIN_DIR/${COMMAND_BINARY[$key]} ]]; then
      echo "Missing binary: ${COMMAND_BINARY[$key]}" >&2
      failures=$((failures + 1))
    fi
  done

  if (( failures > 0 )); then
    echo "Command metadata check failed ($failures issues)" >&2
    return 1
  fi

  echo "Command metadata check passed (${#COMMAND_KEYS[@]} commands)"
}

show_command_json() {
  emit_command_record "$1" | jq -Rn "$(commands_json_filter) | {ok: true, command: .commands[0]}"
}

parse_commands_args() {
  local include_all="false"
  local json="false"
  local markdown="false"
  local check="false"

  shift

  while (( $# > 0 )); do
    case "$1" in
    --all)
      include_all="true"
      ;;
    --json)
      json="true"
      ;;
    --markdown)
      markdown="true"
      ;;
    --check)
      check="true"
      ;;
    --help | -h)
      show_commands_help
      return 0
      ;;
    *)
      echo "Unknown option for eshos commands: $1" >&2
      show_commands_help >&2
      return 2
      ;;
    esac
    shift
  done

  if [[ $check == "true" ]]; then
    show_commands_check
  elif [[ $json == "true" ]]; then
    show_commands_json "$include_all"
  elif [[ $markdown == "true" ]]; then
    show_commands_markdown "$include_all"
  else
    show_commands "$include_all"
  fi
}

group_exists() {
  local group="$1"
  local key=""

  for key in "${COMMAND_KEYS[@]}"; do
    if [[ ${COMMAND_GROUP[$key]} == "$group" && -n ${COMMAND_NAME[$key]} ]]; then
      return 0
    fi
  done

  return 1
}

show_group_help() {
  local group="$1"
  local include_all="${2:-false}"
  local key=""
  local rows=""
  local title="${GROUP_DESCRIPTIONS[$group]}"

  if [[ -n $title ]]; then
    echo "${group^} commands — $title:"
  else
    echo "${group^} commands:"
  fi

  while IFS= read -r key; do
    [[ -n $key ]] || continue
    append_command_rows rows "$key" "$(command_route_for_group "$key" "$group")"
  done < <(sorted_group_keys "$group" "$include_all")

  if [[ -n $rows ]]; then
    print_command_table "$rows"
  else
    echo "  No documented commands found. Try: eshos commands --all"
  fi
}

show_prefix_help() {
  local prefix="$1"
  local prefix_with_space="$prefix "
  local key=""
  local rows=""

  while IFS= read -r key; do
    [[ -n $key ]] || continue
    if [[ ${COMMAND_USAGE[$key]} == "$prefix_with_space"* ]]; then
      append_command_rows rows "$key" "${COMMAND_ROUTE[$key]}"
    fi
  done < <(sorted_keys false)

  [[ -n $rows ]] || return 1

  echo "${prefix#eshos } commands:"
  print_command_table "$rows"
}

show_related_commands() {
  local key="$1"
  local group="${COMMAND_GROUP[$key]}"
  local child_key=""
  local rows=""

  [[ -z ${COMMAND_NAME[$key]} ]] || return

  while IFS= read -r child_key; do
    [[ -n $child_key && $child_key != "$key" ]] || continue
    append_command_rows rows "$child_key" "$(command_route_for_group "$child_key" "$group")"
  done < <(sorted_group_keys "$group" false)

  if [[ -n $rows ]]; then
    echo ""
    echo "Related commands:"
    print_command_table "$rows"
  fi
}

show_command_help() {
  local key="$1"
  local aliases="${COMMAND_ALIASES[$key]}"
  local examples="${COMMAND_EXAMPLES[$key]}"
  local args="${COMMAND_ARGS[$key]}"
  local example=""
  local alias=""
  local rows=""

  echo "Usage:"
  if [[ -n ${COMMAND_SUBCOMMANDS[$key]} ]]; then
    append_command_rows rows "$key" "${COMMAND_ROUTE[$key]}"
    print_command_table "$rows"
  else
    echo "  ${COMMAND_USAGE[$key]}"
  fi
  echo ""
  echo "${COMMAND_SUMMARY[$key]}"

  if [[ -z ${COMMAND_SUBCOMMANDS[$key]} && -n $args ]]; then
    echo ""
    echo "Arguments:"
    echo "  $args"
  fi

  if [[ -n $examples ]]; then
    echo ""
    echo "Examples:"
    while IFS= read -r example; do
      printf '  %s\n' "$example"
    done < <(examples_as_lines "$examples")
  fi

  if [[ -n $aliases ]]; then
    echo ""
    echo "Aliases:"
    while IFS= read -r alias; do
      printf '  %s\n' "$alias"
    done < <(pipe_values_as_lines "$aliases")
  fi

  echo ""
  echo "Binary:"
  echo "  ${COMMAND_BINARY[$key]}"

  if [[ ${COMMAND_FALLBACK_ROUTE[$key]} != "${COMMAND_ROUTE[$key]}" ]]; then
    echo ""
    echo "Filename route:"
    echo "  ${COMMAND_FALLBACK_ROUTE[$key]}"
  fi

  show_related_commands "$key"
}

resolve_route() {
  local argc="$1"
  shift
  local args=("$@")
  local prefix_count=0
  local route=""
  local key=""

  for (( prefix_count = argc; prefix_count >= 1; prefix_count-- )); do
    route="eshos $(join_words " " "${args[@]:0:prefix_count}")"
    key="${ROUTE_TO_KEY[$route]}"

    if [[ -n $key ]]; then
      RESOLVED_KEY="$key"
      RESOLVED_COUNT="$prefix_count"
      RESOLVED_ROUTE="$route"
      return 0
    fi
  done

  return 1
}

suggest_command() {
  local first="$1"
  local candidate=""

  for candidate in "${!ROUTE_TO_KEY[@]}"; do
    candidate="${candidate#eshos }"
    if [[ $candidate == "$first"* ]]; then
      printf '%s' "${candidate%% *}"
      return 0
    fi
  done

  return 1
}

dispatch_fast_or_help() {
  local args=("$@")
  local remaining=()
  local key=""
  local binary_path=""

  if resolve_direct_route "$#" "${args[@]}"; then
    remaining=("${args[@]:DIRECT_RESOLVED_COUNT}")
    binary_path="$ESHOS_BIN_DIR/$DIRECT_RESOLVED_BINARY"

    if (( ${#remaining[@]} == 1 || ${#remaining[@]} == 2 )) && [[ ${remaining[0]} != -* ]] &&
      { (( ${#remaining[@]} == 1 )) || remaining_has_help_flag "${remaining[1]}"; } &&
      group_has_child_commands "${DIRECT_RESOLVED_BINARY#eshos-}-${remaining[0]}"; then
      load_command_by_binary "$DIRECT_RESOLVED_BINARY"
      key="${BINARY_TO_KEY[$DIRECT_RESOLVED_BINARY]}"
      if [[ -n $key ]] && command_takes_only_flags "$key"; then
        load_commands
        show_prefix_help "$DIRECT_RESOLVED_ROUTE ${remaining[0]}" && return 0
      fi
    fi

    if remaining_has_help_flag "${remaining[@]}"; then
      if ! load_command_by_binary "$DIRECT_RESOLVED_BINARY"; then
        echo "Binary is missing or not executable: $DIRECT_RESOLVED_BINARY" >&2
        return 127
      fi

      if (( DIRECT_RESOLVED_COUNT == 1 )); then
        load_child_commands_by_binary "$DIRECT_RESOLVED_BINARY"
      fi

      key="${BINARY_TO_KEY[$DIRECT_RESOLVED_BINARY]}"
      if remaining_has_json_flag "${remaining[@]}"; then
        show_command_json "$key"
      else
        show_command_help "$key"
      fi
      return 0
    fi

    if (( ${#remaining[@]} == 0 )); then
      load_command_by_binary "$DIRECT_RESOLVED_BINARY"
      key="${BINARY_TO_KEY[$DIRECT_RESOLVED_BINARY]}"

      if [[ -n $key ]] && command_requires_args "$key"; then
        if (( DIRECT_RESOLVED_COUNT == 1 )) && group_has_child_commands "$1"; then
          load_group_commands "$1"
          show_group_help "$1"
          return 0
        else
          show_command_help "$key"
          return 1
        fi
      fi
    fi

    exec "$binary_path" "${remaining[@]}"
  fi

  if (( $# == 1 )) && group_has_binary_commands "$1"; then
    load_group_commands "$1"
    show_group_help "$1"
    return 0
  fi

  if (( $# >= 2 )) && [[ $2 == "--help" || $2 == "-h" ]] && group_has_binary_commands "$1"; then
    load_group_commands "$1"
    show_group_help "$1"
    return 0
  fi

  # Help lists related commands from the whole table, so only a route that runs
  # its command takes the candidates-only path.
  if ! remaining_has_help_flag "$@" && load_route_candidates "$1" && resolve_route "$#" "$@" &&
    ! { (( RESOLVED_COUNT == $# )) && command_requires_args "$RESOLVED_KEY"; }; then
    dispatch_or_help "$@"
    return
  fi

  reset_commands
  load_commands
  dispatch_or_help "$@"
}

dispatch_or_help() {
  local args=("$@")
  local remaining=()
  local key=""
  local binary_path=""
  local suggestion=""

  if resolve_route "$#" "${args[@]}"; then
    key="$RESOLVED_KEY"
    remaining=("${args[@]:RESOLVED_COUNT}")

    if remaining_has_help_flag "${remaining[@]}"; then
      if remaining_has_json_flag "${remaining[@]}"; then
        show_command_json "$key"
      else
        show_command_help "$key"
      fi
      return 0
    fi

    binary_path="$ESHOS_BIN_DIR/${COMMAND_BINARY[$key]}"
    if [[ ! -x $binary_path ]]; then
      echo "Binary is missing or not executable: ${COMMAND_BINARY[$key]}" >&2
      return 127
    fi

    if (( ${#remaining[@]} == 0 )) && command_requires_args "$key"; then
      if (( RESOLVED_COUNT == 1 )) && group_exists "$1"; then
        show_group_help "$1"
        return 0
      else
        show_command_help "$key"
        return 1
      fi
    fi

    exec "$binary_path" "${remaining[@]}"
  fi

  if (( $# == 1 )) && group_exists "$1"; then
    show_group_help "$1"
    return 0
  fi

  if (( $# >= 2 )) && [[ $2 == "--help" || $2 == "-h" ]] && group_exists "$1"; then
    show_group_help "$1"
    return 0
  fi

  if show_prefix_help "eshos ${args[*]}"; then
    return 0
  fi

  echo "Unknown eshOS command: eshos ${args[*]}" >&2
  suggestion=$(suggest_command "${args[0]}")
  if [[ -n $suggestion ]]; then
    echo "Did you mean: eshos $suggestion ?" >&2
  fi
  echo "Run 'eshos commands --all' to discover available commands." >&2
  return 127
}

main() {
  if (( $# == 0 )); then
    show_main_help
    return 0
  fi

  case "$1" in
  --help | -h)
    show_main_help
    ;;
  logout | reboot | shutdown)
    dispatch_fast_or_help system "$@"
    ;;
  commands)
    load_commands
    parse_commands_args "$@"
    ;;
  *)
    dispatch_fast_or_help "$@"
    ;;
  esac
}

main "$@"
ESHOS_FILE

# source: desktop/bin/eshos-app-or-choose
put 755 /usr/share/eshos/bin/eshos-app-or-choose <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Run an app's command, or open the app list if it is not installed
# eshos:args=<command> <how to start it...>
# eshos:hidden=true

program=${1:?Usage: eshos-app-or-choose <command> <how to start it...>}
shift

# Older accounts may still have the stock shortcut until Hyprland reloads.
if [[ $program == voxtype && $* == 'voxtype record toggle' ]]; then
  exec eshos-dictation-hex toggle
fi
command -v "$program" >/dev/null && exec "$@"
exec eshos-onboarding open apps
ESHOS_FILE

# source: desktop/bin/eshos-apps-install
put 755 /usr/share/eshos/bin/eshos-apps-install <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Install apps from eshOS's list (default/apps/catalog.json)
# eshos:args=<app id...>
# eshos:requires-sudo=true

# Prints "::app <id> installing|done|failed" for the setup screen. One app that
# fails does not stop the others.

set -u

catalog=${ESHOS_APPS_CATALOG:-$ESHOS_PATH/default/apps/catalog.json}
ids=("$@")
(( ${#ids[@]} )) || { echo "Usage: eshos-apps-install <app id...>" >&2; exit 2; }

# field <id> <jq filter on the app>
field() { jq -r --arg id "$1" ".groups[].apps[] | select(.id == \$id) | $2" "$catalog"; }
for id in "${ids[@]}"; do
  [[ -n $(field "$id" .id) ]] || { echo "There is no app called $id." >&2; exit 2; }
done

# One package job at a time: eshos-update takes the same lock.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/eshos-packages.lock"
flock -n 9 || { echo "Waiting for the update to finish..."; flock 9; }

sudo -v || exit
# The password lapses after a few minutes, less than a large install takes.
while kill -0 $$ 2>/dev/null && /usr/bin/sudo -n -v 2>/dev/null; do
  sleep 30 </dev/null >/dev/null 2>&1
done 9>&- &
trap 'kill $! 2>/dev/null' EXIT

repo=()
for id in "${ids[@]}"; do
  echo "::app $id installing"
  mapfile -t -O "${#repo[@]}" repo < <(field "$id" '.repo[]?')
done

# The system is brought up to date in the same step: installing newer packages
# onto an older system would break it.
echo "=== System packages"
if ! sudo pacman -Syu --needed --noconfirm "${repo[@]}"; then
  # One unavailable package fails them all: update, then take them one by one.
  sudo pacman -Syu --noconfirm && for package in "${repo[@]}"; do
    sudo pacman -S --needed --noconfirm "$package"
  done
fi

failed=0
for id in "${ids[@]}"; do
  mapfile -t aur < <(field "$id" '.aur[]?')
  if (( ${#aur[@]} )); then
    echo "=== $(field "$id" .name)"
    yay -S --needed --noconfirm --answerclean None --answerdiff None \
      --answeredit None --answerupgrade None "${aur[@]}"
  fi
  mapfile -t wanted < <(field "$id" '(.repo[]?), (.aur[]?)')
  ok=true
  pacman -Qq "${wanted[@]}" >/dev/null 2>&1 || ok=false
  if $ok; then
    case $(field "$id" '.setup // empty') in
      docker) sudo systemctl enable --now docker.socket || ok=false ;;
      dictation) eshos-install-dictation-hex || ok=false ;;
    esac
  fi
  if $ok; then
    echo "::app $id done"
  else
    echo "::app $id failed"
    failed=1
  fi
done

# Drop the downloads and built packages; the recipes stay.
for recipe in "${XDG_CACHE_HOME:-$HOME/.cache}"/yay/*/; do
  [[ ! -d $recipe.git ]] || git -C "$recipe" clean -qffdx
done

# Give the new apps the current theme.
eshos-theme-refresh >/dev/null 2>&1 || true

exit "$failed"
ESHOS_FILE

# source: desktop/bin/eshos-default-dictation
put 755 /usr/share/eshos/bin/eshos-default-dictation <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Get or set the default dictation backend
# eshos:args=[backend]
# eshos:examples=eshos default dictation | eshos default dictation superwhisper

if (($# > 1)); then
  echo "Usage: eshos default dictation [backend]" >&2
  exit 1
fi

if (($# == 0)); then
  config="${XDG_CONFIG_HOME:-$HOME/.config}/eshos/defaults/dictation"
  if [[ ! -s $config ]]; then
    echo hex
    exit 0
  fi
  read -r backend < "$config"
  [[ $backend != voxtype ]] || backend=hex
else
  backend=$1
fi

if [[ ! $backend =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
  echo "Invalid dictation backend: $backend" >&2
  exit 1
fi

if (($# == 0)); then
  echo "$backend"
else
  installer="eshos-install-dictation-$backend"
  if eshos-cmd-missing "$installer"; then
    echo "No installer available for dictation backend: $backend" >&2
    exit 1
  fi
  eshos-launch-floating-terminal-with-presentation "$installer"
fi
ESHOS_FILE

# source: desktop/default/apps/catalog.json
put 644 /usr/share/eshos/default/apps/catalog.json <<'ESHOS_FILE'
{
  "groups": [
    {
      "title": "AI",
      "column": 0,
      "apps": [
        { "id": "claude-code", "name": "Claude Code", "recommended": true, "aur": ["claude-code"] },
        { "id": "codex", "name": "Codex", "recommended": true, "repo": ["openai-codex"] },
        { "id": "claude-desktop", "name": "Claude Desktop", "aur": ["claude-desktop"] },
        { "id": "opencode", "name": "OpenCode", "repo": ["opencode"] },
        { "id": "crush", "name": "Crush", "aur": ["crush-bin"] },
        { "id": "herdr", "name": "Herdr", "aur": ["herdr-bin"] },
        { "id": "t3code", "name": "T3 Code", "aur": ["t3code-nightly-bin"] }
      ]
    },
    {
      "title": "Development",
      "column": 0,
      "apps": [
        { "id": "docker", "name": "Docker", "repo": ["docker", "docker-compose", "docker-buildx", "lazydocker"], "setup": "docker" },
        { "id": "go", "name": "Go", "repo": ["go"] }
      ]
    },
    {
      "title": "Chat and media",
      "column": 1,
      "apps": [
        { "id": "discord", "name": "Discord", "recommended": true, "repo": ["discord"] },
        { "id": "telegram", "name": "Telegram", "repo": ["telegram-desktop"] },
        { "id": "spotify", "name": "Spotify", "aur": ["spotify"] },
        { "id": "ente", "name": "Ente Photos", "aur": ["ente-photos-bin"] }
      ]
    },
    {
      "title": "Productivity",
      "column": 1,
      "apps": [
        { "id": "zed", "name": "Zed", "recommended": true, "repo": ["zed"] },
        { "id": "obsidian", "name": "Obsidian", "repo": ["obsidian"] },
        { "id": "localsend", "name": "LocalSend", "aur": ["localsend-bin"] }
      ]
    },
    {
      "title": "Extras",
      "column": 1,
      "apps": [
        { "id": "dictation", "name": "Hex voice dictation", "repo": ["wtype", "wl-clipboard"], "aur": ["hex-bin"], "setup": "dictation" },
        { "id": "moonlight", "name": "Moonlight", "repo": ["moonlight-qt"] },
        { "id": "sunshine", "name": "Sunshine", "aur": ["sunshine-bin"] }
      ]
    }
  ]
}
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
  if backend == "voxtype" then return "hex" end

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

# source: desktop/shell/addons/guilhermerisu.island/addons/Addons.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/Addons.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io

// Addons: niche features kept out of the core, each switched on in Settings →
// Addons and kept in its own folder here. An addon's files are only read
// while it's enabled: its root (an Addon) is loaded from its file then, and
// everything it adds to the island is declared inside that root.
Item {
  id: addons
  required property var host
  required property var settings

  // Each addon: id, name, icon (and its color, and optionally iconLayers drawn
  // in its place, see PaneIcon), description, whether it starts enabled, its
  // root file (relative to this folder), and its options
  // ({ key, label, detail, type: "switch" | "popup" | "segmented" | "text",
  // default, choices, placeholder, icon (a text field's leading glyph) }).
  // `describedWith` ({ key, text }) shows that option in the description
  // once it's set, `text`'s %1 standing for its value. Its views' keybindings are tagged with its id in
  // companion/bindings.sh. `zone` offers the addon as a zone of the control
  // center (what it shows is the addon's own first view or Settings page, or
  // a `zone` it draws, see Addon.qml): `true` for a zone named for the addon,
  // else { title, minWidth } to name it differently, and to size it where the
  // view's own width (less its padding) isn't what a column needs; it is
  // shown only in columns at least `minWidth` wide. An addon with several
  // lists them as `zones: [{ key, title, about, minWidth, editable }]`, `about`
  // being its line in the add panel (else the addon's description).
  // A new addon gets its zone with this one line, `zone: true`, none in its
  // own files. Meetings, Keyboard Layout and Ask AI have none: nothing of
  // theirs but a pill or a one-off answer is on screen to put in a column.
  readonly property var entries: [
    { id: "weather", name: "Weather", icon: "󰖐", color: "#1f8ef1", default: false, source: "weather/WeatherAddon.qml",
      zone: { minWidth: 320 },
      iconLayers: [
        { circle: true, color: "#ffd60a", x: 0.65, y: 0.37, size: 0.36 },
        { glyph: "󰅟", color: "#ffffff", opacity: 0.9, x: 0.45, y: 0.57, size: 0.74 }
      ],
      description: "Current conditions for your city, or where you are (found from your IP address)",
      describedWith: { key: "city", text: "Current conditions in %1" },
      options: [
        { key: "city", label: "City", detail: "Looked up on Open-Meteo", type: "text", default: "", placeholder: "e.g. Lisbon", icon: "󰟙" },
        // Off to keep an empty City from asking a third party where you are.
        { key: "autoLocate", label: "Detect my location", detail: "No city set: asks get.geojs.io (or ipwho.is) once, with your IP", type: "switch", default: false },
        { key: "fahrenheit", label: "Temperature", detail: "Unit shown on the pill", type: "segmented", default: false,
          choices: [{ label: "°C", value: false }, { label: "°F", value: true }] }
      ] },
    { id: "calendar", name: "Calendar", icon: "󰃭", color: "#f7f7f7", default: false, source: "calendar/CalendarAddon.qml",
      zone: { minWidth: 400 },
      iconLayers: [
        { rect: true, color: "#f2564f", x: 0.5, y: 0.13, width: 1, height: 0.36 },
        { date: "month", color: "#ffffff", weight: Font.Bold, x: 0.5, y: 0.17, size: 0.2 },
        { date: "day", color: "#2c2c2e", weight: Font.Light, x: 0.5, y: 0.63, size: 0.56 }
      ],
      description: "Your month and the day's events",
      options: [
        { key: "urls", label: "Calendars", detail: "ICS links, separated by spaces", type: "text", default: "", placeholder: "https://…/basic.ics" }
      ] },
    { id: "zapfast", name: "ZapFast Calls", icon: "󰏲", color: "#25d366", default: true, source: "zapfast/ZapFastAddon.qml",
      description: "A ringing ZapFast (WhatsApp) call on the island",
      options: [
        { key: "log", label: "ZapFast log", detail: "Where calls are read from; empty for ZapFast's own", type: "text", default: "", placeholder: "~/.local/state/zapfast/zapfast.log" }
      ] },
    { id: "polkit", name: "Password Prompt", icon: "󰌾", color: "#5e5ce6", default: true, source: "polkit/PolkitAddon.qml",
      description: "The password prompt for privileged actions, in the island" },
    { id: "audio", name: "Audio", icon: "󰕾", color: "#cba6f7", default: true, source: "audio/AudioAddon.qml",
      description: "Output volume from 0 to 150%, mute and outputs (show audio)" },
    { id: "hex", name: "Hex", icon: "󰍬", color: "#ff453a", default: true, source: "hex/HexAddon.qml",
      description: "Dictation (Hex) recording and transcribing on the island" },
    { id: "updates", name: "Updates", icon: "󰚰", color: "#ff9f0a", default: true, source: "updates/UpdatesAddon.qml",
      description: "Tells you about pending system updates, and greys out the Control Center's update button when there are none" },
    { id: "storage", name: "Storage", icon: "󰋊", color: "#f97316", default: true, source: "storage/StorageAddon.qml",
      description: "What takes up this disk, as a dithered bar with a cleanup suggestion (show storage)",
      options: [
        { key: "demo", label: "Reference data", detail: "Show the reference design's numbers instead of this machine's", type: "switch", default: false }
      ] },
    { id: "faceunlock", name: "Face Unlock", icon: "󰱻", color: "#30d158", default: true, source: "faceunlock/FaceUnlockAddon.qml",
      description: "The face scan (Glance) on the island, for sudo and the lock screen" },
    { id: "terminal", name: "Activities", icon: "󰆍", color: "#1c1c1e", default: true, source: "terminal/TerminalAddon.qml",
      description: "Installs, updates and other menu commands, on the island" },
    { id: "onboarding", name: "Onboarding", icon: "󰒓", color: "#8e8e93", default: true, source: "onboarding/OnboardingAddon.qml",
      description: "First-login setup: face unlock, internet, updates and sign-ins" },
    // Before the timer, so a call holds the island over a countdown.
    { id: "meetings", name: "Meetings", icon: "󰏲", color: "#30d158", default: false, source: "meetings/MeetingsAddon.qml",
      description: "Calls on the island, with mute and hang up",
      options: [
        { key: "teams", label: "Teams", detail: "Calls and meetings, in the app or a browser", type: "switch", default: true },
        { key: "zoom", label: "Zoom", detail: "Meetings, in the app or a browser", type: "switch", default: true },
        { key: "meet", label: "Google Meet", detail: "Meetings in a browser", type: "switch", default: true },
        { key: "discord", label: "Discord", detail: "Calls and voice channels, in the app or a browser", type: "switch", default: false },
        { key: "slack", label: "Slack", detail: "Huddles, in the app or a browser", type: "switch", default: true }
      ] },
    { id: "timer", name: "Timer", icon: "󰔛", color: "#1c1c1e", default: false, source: "timer/TimerAddon.qml",
      zone: { minWidth: 340 },
      iconLayers: [
        { rect: true, color: "#ff9f0a", x: 0.5, y: 0.13, width: 0.2, height: 0.08, radius: 0.5 },
        { circle: true, color: "#ff9f0a", x: 0.5, y: 0.56, size: 0.68 },
        { circle: true, color: "#1c1c1e", x: 0.5, y: 0.56, size: 0.52 },
        { rect: true, color: "#ffffff", x: 0.5, y: 0.47, width: 0.07, height: 0.2, radius: 0.5 },
        { circle: true, color: "#ffffff", x: 0.5, y: 0.56, size: 0.1 }
      ],
      description: "A countdown on the island" },
    { id: "stats", name: "System Stats", icon: "󰓅", color: "#232325", default: true, source: "stats/StatsAddon.qml",
      zone: { minWidth: 300 },
      // Activity Monitor's: a red and a blue wave either side of a line,
      // over a faint grid.
      iconLayers: [1, 2, 3, 4, 5, 6, 7].reduce(function(grid, n) {
        return grid.concat([
          { rect: true, color: "#ffffff", opacity: 0.07, x: 0.5, y: n / 8, width: 1, height: 0.01 },
          { rect: true, color: "#ffffff", opacity: 0.07, x: n / 8, y: 0.5, width: 0.01, height: 1 }
        ])
      }, []).concat([
        { line: wave(-1, [0.22, 0.34, 0.49, 0.63, 0.76], [0.07, 0.15, 0.25, 0.12, 0.15]), color: "#ff6b5e", fill: true },
        { line: wave(1, [0.3, 0.42, 0.55, 0.67, 0.77], [0.08, 0.17, 0.27, 0.15, 0.08]), color: "#3d8bff", fill: true },
        { rect: true, color: "#ff6b5e", x: 0.5, y: 0.492, width: 1, height: 0.03 },
        { rect: true, color: "#3d8bff", x: 0.5, y: 0.518, width: 1, height: 0.025 }
      ]),
      description: "Live CPU, memory, GPU, and disk use" },
    { id: "displays", name: "Displays", icon: "󰖨", color: "#cba6f7", default: true, source: "displays/DisplaysAddon.qml",
      zone: { minWidth: 480 },
      // macOS's: a white sun, a disc ringed by eight rounded rays.
      iconLayers: [{ circle: true, color: "#ffffff", x: 0.5, y: 0.5, size: 0.32 }]
        .concat([0, 1, 2, 3, 4, 5, 6, 7].map(function(i) {
          var a = i * Math.PI / 4, c = Math.cos(a), s = Math.sin(a)
          return { line: [[0.5 + 0.25 * c, 0.5 + 0.25 * s], [0.5 + 0.33 * c, 0.5 + 0.33 * s]], color: "#ffffff", width: 0.075 }
        })),
      description: "Arrange monitors and set their modes" },
    // After Displays, so its "keep these settings?" countdown stays ahead.
    // Its settings are in the eshOS menu (Setup > Pilot).
    { id: "pilot", name: "Pilot", icon: "󰇀", color: "#0a84ff", default: true, source: "pilot/PilotAddon.qml",
      description: "Say or type what to do on screen, on the island (Super + .)" },
    { id: "tray", name: "System Tray", icon: "󰀻", color: "#5e5ce6", default: false, source: "tray/TrayAddon.qml",
      zone: { minWidth: 260 },
      iconLayers: [
        { rect: true, color: "#ffffff", opacity: 0.95, x: 0.5, y: 0.26, width: 0.8, height: 0.14, radius: 0.5 },
        { circle: true, color: "#34c759", x: 0.56, y: 0.26, size: 0.07 },
        { circle: true, color: "#ff9f0a", x: 0.68, y: 0.26, size: 0.07 },
        { circle: true, color: "#5e5ce6", x: 0.8, y: 0.26, size: 0.07 },
        { rect: true, color: "#ffffff", opacity: 0.95, x: 0.66, y: 0.61, width: 0.52, height: 0.46, radius: 0.16 },
        { rect: true, color: "#c7c7cc", x: 0.66, y: 0.47, width: 0.34, height: 0.05, radius: 0.5 },
        { rect: true, color: "#5e5ce6", x: 0.66, y: 0.61, width: 0.44, height: 0.12, radius: 0.3 },
        { rect: true, color: "#ffffff", x: 0.66, y: 0.61, width: 0.34, height: 0.05, radius: 0.5 },
        { rect: true, color: "#c7c7cc", x: 0.66, y: 0.75, width: 0.34, height: 0.05, radius: 0.5 }
      ],
      description: "Apps tray icons and menus" },
    { id: "github", name: "Contributions", icon: "󰊤", color: "#24292f", default: true, source: "github/GithubAddon.qml",
      description: "A year of GitHub and GitLab contributions as one graph (SUPER + G)" },
    { id: "tailscale", name: "Tailscale", icon: "󰌷", color: "#4f8ef7", default: true, source: "tailscale/TailscaleAddon.qml",
      description: "Your tailnet devices: who is online, their IPs and names (show tailscale)" },
    { id: "keyboard", name: "Keyboard Layout", icon: "󰌌", color: "#30b0c7", default: false, source: "keyboard/KeyboardAddon.qml",
      iconLayers: [{ rect: true, color: "#ffffff", x: 0.5, y: 0.55, width: 0.8, height: 0.5, radius: 0.16 }]
        .concat([0.41, 0.55].reduce(function(keys, y) {
          return keys.concat([0.23, 0.365, 0.5, 0.635, 0.77].map(function(x) {
            return { rect: true, color: "#a9bcc2", x: x, y: y, width: 0.1, height: 0.09, radius: 0.25 }
          }))
        }, []))
        .concat([{ rect: true, color: "#a9bcc2", x: 0.5, y: 0.69, width: 0.5, height: 0.09, radius: 0.4 }]),
      description: "Show the layout on the pill when it changes" },
    // All Models' robot; its Settings pane takes the picked agent's logo.
    { id: "agents", name: "Agents", icon: "󰚩", color: "#5e5ce6", default: true, source: "agents/AgentsAddon.qml",
      zone: { minWidth: 340 },
      description: "Agent limits, daily tokens, and Claude Code at work",
      options: [
        { key: "live", label: "Live Activity", detail: "Your coding agent's turn on the island while it works", type: "switch", default: true },
        { key: "agent", label: "Agent", detail: "Usage read by eshOS's agent collectors", type: "popup", default: "claude",
          choices: [{ label: "Claude", value: "claude" }, { label: "Codex", value: "codex" }, { label: "All Models", value: "all" }] }
      ] },
    { id: "ask", name: "Ask AI", icon: "󰚩", color: "#000000", default: true, source: "ask/AskAddon.qml",
      // Siri's: a glass sphere on black, with a ribbon of light across it,
      // white in the middle and tinted orange and blue at its edges.
      iconLayers: [
        { circle: true, color: "#e5e5ea", opacity: 0.9, x: 0.5, y: 0.5, size: 0.78 },
        { circle: true, color: "#7c7c82", x: 0.5, y: 0.5, size: 0.75 },
        { circle: true, color: "#2c2c2e", opacity: 0.75, x: 0.5, y: 0.47, size: 0.62 },
        { circle: true, color: "#ffffff", opacity: 0.12, x: 0.42, y: 0.32, size: 0.3 },
        siriWave(0.2, 0.8, 0.012, "#ff9f0a", 0.45, 0.035),
        siriWave(0.2, 0.8, -0.012, "#cba6f7", 0.45, 0.035),
        siriWave(0.16, 0.84, 0, "#ffffff", 0.3, 0.09),
        siriWave(0.24, 0.76, 0, "#ffffff", 0.55, 0.045),
        siriWave(0.34, 0.66, 0, "#ffffff", 0.95, 0.03)
      ],
      description: "Answers launcher questions in the island",
      options: [
        { key: "with", label: "Ask With", detail: "Uses the command-line tool you're signed in to", type: "popup", default: "claude",
          choices: [{ label: "Claude", value: "claude" }, { label: "Codex", value: "codex" }, { label: "Gemini", value: "gemini" }] },
        { key: "geminiModel", label: "Gemini Model", detail: "Speed and reasoning profile", type: "popup", default: "gemini-3.8-flash-low", visibleWith: "gemini",
          choices: [
            { label: "Gemini 3.8 Flash Low (Fastest)", value: "gemini-3.8-flash-low" },
            { label: "Gemini 3.8 Flash Medium (Balanced)", value: "gemini-3.8-flash-medium" },
            { label: "Gemini 3.8 Flash High (Deep Thinking)", value: "gemini-3.8-flash-high" }
          ] },
        { key: "claudeModel", label: "Claude Model", detail: "Model profile for Claude", type: "popup", default: "haiku", visibleWith: "claude",
          choices: [
            { label: "Claude Haiku (Fastest)", value: "haiku" },
            { label: "Claude Sonnet (Balanced)", value: "sonnet" },
            { label: "Claude Opus (Deep Thinking)", value: "opus" }
          ] },
        { key: "codexModel", label: "Codex Model", detail: "Model profile for Codex", type: "popup", default: "gpt-5.6-terra", visibleWith: "codex",
          choices: [
            { label: "GPT-5.6 Luna (Fastest)", value: "gpt-5.6-luna" },
            { label: "GPT-5.6 Terra (Balanced)", value: "gpt-5.6-terra" },
            { label: "GPT-5.6 Sol (Deep Thinking)", value: "gpt-5.6-sol" },
            { label: "GPT-6 Sol (Next-Gen)", value: "gpt-6-sol" }
          ] },
        { key: "menuSearch", label: "eshOS Menu", detail: "Also search and ask from the eshOS menu", type: "switch", default: false }
      ] }
  ]

  // A smooth wave off the icon's middle line, rising (sign -1) or falling,
  // with a bump of each height at each x; for the System Stats icon.
  function wave(sign, centers, heights) {
    var points = [[0, 0.5]]
    for (var x = 0; x <= 1.0001; x += 0.0125) {
      var y = 0
      for (var i = 0; i < centers.length; i++) y += heights[i] * Math.exp(-Math.pow((x - centers[i]) / 0.042, 2))
      points.push([x, 0.5 + sign * Math.min(0.34, y)])
    }
    points.push([1, 0.5])
    return points
  }
  // Part of Siri's ribbon of light, from x `from` to `to`, shifted down by
  // `dy`: an S across the sphere, for the Ask AI icon.
  function siriWave(from, to, dy, color, opacity, width) {
    var points = []
    for (var x = from; x <= to + 0.0001; x += 0.01)
      points.push([x, 0.54 + dy - 0.045 * Math.sin((x - 0.2) / 0.6 * 2 * Math.PI)])
    return { line: points, color: color, opacity: opacity, width: width }
  }
  function entry(id) {
    for (var i = 0; i < entries.length; i++) if (entries[i].id === id) return entries[i]
    return null
  }
  function isEnabled(id) {
    var saved = settings.addons || {}
    if (id === "hex" && saved.hex === undefined && saved.voxtype !== undefined) return !!saved.voxtype
    if (saved[id] !== undefined) return !!saved[id]
    var e = entry(id)
    return !!(e && e.default)
  }
  function setEnabled(id, on) {
    var next = Object.assign({}, settings.addons || {})
    next[id] = !!on
    settings.addons = next
  }
  function option(id, key) {
    var saved = (settings.addonOptions || {})[id] || {}
    if (saved[key] !== undefined) return saved[key]
    var e = entry(id)
    var options = e && e.options || []
    for (var i = 0; i < options.length; i++) if (options[i].key === key) return options[i].default
    return undefined
  }
  function setOption(id, key, value) {
    var next = Object.assign({}, settings.addonOptions || {})
    next[id] = Object.assign({}, next[id] || {})
    next[id][key] = value
    settings.addonOptions = next
  }

  // Ask AI was core, set by `askAi` ("claude", "chatgpt" for Codex, or
  // "none" for off): carried over once to its addon, then cleared. Late,
  // so the addon settings it fills in are loaded first.
  Connections {
    target: addons.settings
    function onAskAiChanged() { Qt.callLater(addons.migrateAsk) }
  }
  function migrateAsk() {
    var old = settings.askAi
    if (!old) return
    if ((settings.addons || {}).ask === undefined) setEnabled("ask", old !== "none")
    if (old === "claude" && ((settings.addonOptions || {}).ask || {}).with === undefined) setOption("ask", "with", "claude")
    settings.askAi = ""
  }

  // A disabled addon's keybindings are switched off in island-bindings.lua,
  // their keys kept (see companion/bindings.sh). Synced on start and on
  // each change; the script does nothing when the list is unchanged.
  readonly property string enabledIds: entries.filter(function(e) { return addons.isEnabled(e.id) })
    .map(function(e) { return e.id }).join(",")
  onEnabledIdsChanged: syncBindings()
  Component.onCompleted: { syncBindings(); Qt.callLater(migrateAsk) }
  property bool bindingsStale: false
  Process {
    id: bindingSync
    onExited: if (addons.bindingsStale) addons.syncBindings()
  }
  function syncBindings() {
    if (bindingSync.running) { bindingsStale = true; return }
    bindingsStale = false
    bindingSync.command = ["bash", host.setup.companionDir + "/bindings.sh", "addons", enabledIds]
    bindingSync.running = true
  }

  // The enabled addons' roots, in registry order.
  property var loaded: []
  function collect() {
    var roots = []
    for (var i = 0; i < slots.count; i++) {
      var slot = slots.itemAt(i)
      if (slot && slot.item) roots.push(slot.item)
    }
    loaded = roots
  }
  Repeater {
    id: slots
    model: addons.entries
    delegate: Loader {
      id: slot
      required property var modelData
      readonly property bool wanted: addons.isEnabled(modelData.id)
      onWantedChanged: load()
      Component.onCompleted: load()
      function load() {
        if (!wanted) { source = ""; return }
        // Already made: onWantedChanged and Component.onCompleted both call
        // this, and making it again drops the root that zones, pages and the
        // sampler already hold.
        if (item) return
        var e = modelData
        slot.setSource(String(Qt.resolvedUrl(e.source)).replace(/^qs:/, "file:"), {
          host: addons.host,
          addon: {
            id: e.id, name: e.name,
            option: function(key) { return addons.option(e.id, key) },
            setOption: function(key, value) { addons.setOption(e.id, key, value) }
          }
        })
      }
      onItemChanged: addons.collect()
    }
  }

  // An enabled addon's root by id, or null.
  function root(id) {
    for (var i = 0; i < loaded.length; i++) if (loaded[i].addon.id === id) return loaded[i]
    return null
  }

  // The enabled addons' launcher rows for the typed text (see Addon.qml),
  // and what they add to its placeholder.
  function launcherRows(text) {
    var rows = []
    for (var i = 0; i < loaded.length; i++) {
      var row = loaded[i].launcherRow(text)
      if (row) rows.push(Object.assign({ addonRow: true }, row))
    }
    return rows
  }
  readonly property var launcherHints: loaded.map(function(own) { return own.launcherHint })
    .filter(function(hint) { return hint !== "" })

  // The live activity on the island now, if an addon's: the feedback kind
  // "addon:<id>" names it.
  function pillFor(kind) {
    if (String(kind).indexOf("addon:") !== 0) return null
    var id = String(kind).slice(6)
    for (var i = 0; i < loaded.length; i++)
      if (loaded[i].addon.id === id && loaded[i].pill) return loaded[i]
    return null
  }

  // The addon whose ongoing activity holds the resting island, if any: the
  // first in registry order with `ongoing` set, one asking (`pillAsks`)
  // before the rest.
  readonly property var ongoing: {
    var first = null
    for (var i = 0; i < loaded.length; i++) {
      if (!loaded[i].ongoing || !loaded[i].pill) continue
      if (loaded[i].pillAsks) return loaded[i]
      if (!first) first = loaded[i]
    }
    return first
  }

  // Every enabled addon's views, and its control center tiles keyed
  // "<addon id>.<tile key>".
  readonly property var views: {
    var result = []
    for (var i = 0; i < loaded.length; i++) result = result.concat(loaded[i].views || [])
    return result
  }
  readonly property var tiles: {
    var result = []
    for (var i = 0; i < loaded.length; i++) {
      var own = loaded[i].tiles || []
      for (var j = 0; j < own.length; j++)
        result.push(Object.assign({}, own[j], { key: loaded[i].addon.id + "." + own[j].key }))
    }
    return result
  }
  // Every enabled addon's Settings panes, in registry order.
  readonly property var settingsPages: {
    var result = []
    for (var i = 0; i < loaded.length; i++) {
      // Drawn with its addon's icon unless it has its own.
      var own = entry(loaded[i].addon.id)
      result = result.concat((loaded[i].settingsPages || []).map(function(page) {
        return Object.assign({ icon: own.icon, color: own.color, iconLayers: own.iconLayers }, page)
      }))
    }
    return result
  }
  function settingsPage(title) {
    for (var i = 0; i < settingsPages.length; i++) if (settingsPages[i].title === title) return settingsPages[i]
    return null
  }
  function tileFor(key) {
    for (var i = 0; i < tiles.length; i++) if (tiles[i].key === key) return tiles[i]
    return null
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/control-center/Controls.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/control-center/Controls.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower

// What the control center's controls show and do: network, sound,
// microphone, Bluetooth, battery and power profile, keyboard layout, Focus,
// Night Shift, Game Mode, Stay Awake, Screensaver, Screenshot, Screen Recording,
// Dictate, reminders and brightness, plus which controls are shown and in
// what order (saved in the island's settings), enabled addons' tiles among
// them (see addons/Addon.qml). Nothing here is drawn.
Item {
  id: controls
  required property var host
  readonly property var settings: host.settings

  // --- Which controls, in what order ---

  readonly property var known: ["wifi", "bluetooth", "focus", "game", "night", "power", "keyboard", "usage", "sound", "microphone", "microphoneMute", "awake", "screensaver", "screenshot", "screenrecord", "dictate", "reminder", "display"]
    .concat(host.addons.tiles.map(function(tile) { return tile.key }))
  readonly property var keys: {
    var known = controls.known
    var saved = String(settings.controlCenterOrder || "").split(",")
    var result = []
    for (var i = 0; i < saved.length; i++)
      if (known.indexOf(saved[i]) !== -1 && result.indexOf(saved[i]) === -1) result.push(saved[i])
    for (var j = 0; j < known.length; j++)
      if (result.indexOf(known[j]) === -1) result.push(known[j])
    return result
  }
  // A disabled addon's tiles keep their place for when it's back.
  function saveOrder(order) {
    var saved = String(settings.controlCenterOrder || "").split(",").filter(function(key) { return key !== "" })
    var result = order.slice()
    for (var i = 0; i < saved.length; i++)
      if (result.indexOf(saved[i]) === -1) result.splice(Math.min(i, result.length), 0, saved[i])
    settings.controlCenterOrder = result.join(",")
  }
  function title(key) {
    var tile = host.addons.tileFor(key)
    if (tile) return String(tile.title || key)
    var names = { wifi: "Wi-Fi / Ethernet", bluetooth: "Bluetooth", focus: "Focus", game: "Game Mode", night: "Night Shift", power: "Power Mode", keyboard: "Keyboard", awake: "Stay Awake", screensaver: "Screensaver", screenshot: "Screenshot", screenrecord: "Screen Recording", dictate: "Dictate", reminder: "Set Reminder", usage: "Usage", sound: "Sound", microphone: "Microphone", microphoneMute: "Microphone", display: "Display" }
    return names[key] || key
  }
  // Controls that stay out of the layout until added from the gallery, even
  // for settings saved before they existed.
  readonly property var optIn: ({ microphoneMute: "microphoneMuteControl", awake: "stayAwakeControl", screensaver: "screensaverControl", screenshot: "screenshotControl", screenrecord: "screenRecordControl", dictate: "dictateControl", reminder: "reminderControl" })
  function isShown(key) {
    if (optIn[key] && !settings[optIn[key]]) return false
    return String(settings.controlCenterHidden || "").split(",").indexOf(key) === -1
  }
  function setShown(key, shown) {
    if (optIn[key]) settings[optIn[key]] = shown
    var hidden = String(settings.controlCenterHidden || "").split(",").filter(function(item) { return item !== "" && item !== key })
    if (!shown) hidden.push(key)
    settings.controlCenterHidden = hidden.join(",")
  }
  // Reads what Quickshell doesn't report on its own, each time the control
  // center opens.
  function refresh() {
    if (!brightnessRead.running) brightnessRead.running = true
    if (!gameModeRead.running) gameModeRead.running = true
    host.keyboard.refresh()
    if (!screensaverRead.running) screensaverRead.running = true
    if (!reminderRead.running) reminderRead.running = true
    if (!hexCheck.running) hexCheck.running = true
  }

  // --- Network ---
  readonly property var netDevices: Networking.devices ? Networking.devices.values : []
  function findDevice(type) {
    var fallback = null
    for (var i = 0; i < netDevices.length; i++) {
      var d = netDevices[i]
      if (!d || d.type !== type) continue
      if (d.connected) return d
      if (!fallback) fallback = d
    }
    return fallback
  }
  readonly property var wifiDevice: findDevice(DeviceType.Wifi)
  readonly property var wiredDevice: findDevice(DeviceType.Wired)
  readonly property var wifiNetwork: {
    var nets = wifiDevice && wifiDevice.networks ? wifiDevice.networks.values : []
    for (var i = 0; i < nets.length; i++) if (nets[i] && nets[i].connected) return nets[i]
    return null
  }
  // Ethernet takes the tile only while Wi-Fi is on no network (as in the
  // capsules). With the Wi-Fi radio off the Wi-Fi tile stays: its badge is
  // the only switch to turn Wi-Fi back on.
  readonly property bool wiredActive: !!(wiredDevice && wiredDevice.connected) && !wifiNetwork && (!wifiDevice || Networking.wifiEnabled)

  // --- Audio ---
  readonly property var sink: Pipewire.defaultAudioSink
  readonly property bool muted: !!(sink && sink.audio && sink.audio.muted)
  readonly property real volume: sink && sink.audio ? sink.audio.volume : 0
  readonly property var outputs: {
    var nodes = Pipewire.nodes ? Pipewire.nodes.values : []
    return nodes.filter(function(n) { return n && n.isSink && !n.isStream && n.audio })
  }
  readonly property var microphoneSource: Pipewire.defaultAudioSource
  readonly property bool microphoneReady: !!(microphoneSource && microphoneSource.ready && microphoneSource.audio)
  readonly property bool microphoneMuted: !!(microphoneSource && microphoneSource.audio && microphoneSource.audio.muted)
  readonly property real microphoneVolume: microphoneSource && microphoneSource.audio ? microphoneSource.audio.volume : 0
  readonly property var inputs: {
    var nodes = Pipewire.nodes ? Pipewire.nodes.values : []
    return nodes.filter(function(n) { return n && !n.isSink && !n.isStream && n.audio })
  }
  PwObjectTracker { objects: [controls.microphoneSource] }
  function toggleMicrophoneMute() {
    if (microphoneReady) microphoneSource.audio.muted = !microphoneMuted
  }

  // --- Bluetooth ---
  // Turning it on lifts rfkill's soft block first (eshOS's Bluetooth off
  // sets it), or the adapter refuses to power up.
  function setBluetooth(on) {
    if (!btAdapter) return
    if (!on) { btAdapter.enabled = false; return }
    rfkillUnblock.running = true
  }
  Process {
    id: rfkillUnblock
    command: ["rfkill", "unblock", "bluetooth"]
    onExited: if (controls.btAdapter) controls.btAdapter.enabled = true
  }
  readonly property var btAdapter: Bluetooth.defaultAdapter
  readonly property var btConnected: {
    var devs = Bluetooth.devices ? Bluetooth.devices.values : []
    for (var i = 0; i < devs.length; i++) if (devs[i] && devs[i].connected) return devs[i]
    return null
  }

  // --- Battery / power profile ---
  readonly property var battery: UPower.displayDevice
  readonly property bool hasBattery: !!(battery && battery.isLaptopBattery)
  readonly property int batteryPercent: hasBattery ? Math.round(battery.percentage * 100) : 0
  readonly property bool charging: hasBattery && (battery.state === UPowerDeviceState.Charging || !UPower.onBattery)
  readonly property var profileNames: ["power-saver", "balanced", "performance"]
  readonly property string profileName: profileNames[PowerProfiles.profile] || "balanced"
  readonly property var profileLabels: ({ "power-saver": "Power Saver", balanced: "Balanced", performance: "Performance" })
  readonly property var profileIcons: ({ "power-saver": "󰾆", balanced: "󰾅", performance: "󰓅" })
  // Through eshOS so the choice is remembered per AC/battery, as in its menu.
  function cycleProfile() {
    var usable = PowerProfiles.hasPerformanceProfile ? profileNames : profileNames.slice(0, 2)
    var next = usable[(usable.indexOf(profileName) + 1) % usable.length]
    Quickshell.execDetached(["eshos-powerprofiles-set", "autodetect", next])
  }

  // --- Keyboard layout: the main keyboard's (see KeyboardLayout) ---
  readonly property string keyboardLabel: host.keyboard.name || "Unknown"

  // --- Shell services ---
  readonly property var notifications: host.shell ? host.shell.firstPartyServiceFor("eshos.notifications") : null
  readonly property var nightlight: host.shell ? host.shell.firstPartyServiceFor("eshos.nightlight") : null
  readonly property var idle: host.shell ? host.shell.firstPartyServiceFor("eshos.idle") : null
  readonly property bool dnd: notifications ? !!notifications.doNotDisturb : false
  readonly property bool nightOn: nightlight ? !!nightlight.enabled : false
  readonly property bool stayAwake: idle ? !!idle.stayAwake : false
  function controlPresent(key) {
    var tile = host.addons.tileFor(key)
    if (tile) return tile.present !== false
    if (key === "night") return !!nightlight
    if (key === "awake") return !!idle
    if (isMicrophoneControl(key)) return !!(microphoneSource && microphoneSource.audio)
    if (key === "sound") return !!(sink && sink.audio)
    if (key === "display") return brightnessAvailable
    return true
  }
  function isMicrophoneControl(key) { return key === "microphone" || key === "microphoneMute" }
  function controlWide(key) {
    var tile = host.addons.tileFor(key)
    return tile ? !!tile.wide : key === "usage" || key === "sound" || key === "microphone" || key === "display"
  }
  // The slider cards that can stand upright (saved as CSV in the settings).
  function canBeVertical(key) { return key === "sound" || key === "microphone" || key === "display" }
  function isVertical(key) {
    return canBeVertical(key) && String(settings.controlCenterVertical || "").split(",").indexOf(key) !== -1
  }
  function setVertical(key, on) {
    if (!canBeVertical(key)) return
    var keys = String(settings.controlCenterVertical || "").split(",").filter(function(item) { return item !== "" && item !== key })
    if (on) keys.push(key)
    settings.controlCenterVertical = keys.join(",")
  }
  function controlIcon(key) {
    if (key === "microphoneMute") return microphoneMuted ? "󰍭" : "󰍬"
    if (key === "wifi") return wiredActive ? "󰈀" : wifiDevice ? (Networking.wifiEnabled ? "\uf1eb" : "󰖪") : "󰌗"
    if (key === "bluetooth") return btAdapter && btAdapter.enabled ? "󰂯" : "󰂲"
    if (key === "focus") return "󰍶"
    if (key === "game") return "󰊗"
    if (key === "awake") return stayAwake ? "󰅶" : "󰛊"
    if (key === "screensaver") return screensaverOn ? "󱄄" : "󰶐"
    if (key === "screenshot") return "󰹑"
    if (key === "screenrecord") return "󰻃"
    if (key === "dictate") return dictation === "transcribing" ? "󰔟" : ""
    if (key === "reminder") return "󰢌"
    if (key === "power") return profileIcons[profileName] || "󰾅"
    if (key === "keyboard") return "󰌌"
    return "󰖔"
  }
  // `narrow`: for a tile in a narrow column, where the longest name is cut off.
  function controlTitle(key, narrow) {
    if (narrow && key === "screenrecord") return "Recording"
    return key === "wifi" ? (wifiDevice && !wiredActive ? "Wi-Fi" : "Ethernet") : title(key)
  }
  function controlSubtitle(key) {
    if (key === "microphoneMute") return microphoneMuted ? "Muted" : "Unmuted"
    if (key === "wifi") return wiredActive ? "Connected" : wifiDevice
      ? (!Networking.wifiEnabled ? "Off" : wifiNetwork ? wifiNetwork.name : "Not connected")
      : "Disconnected"
    if (key === "bluetooth") return !btAdapter ? "Unavailable" : !btAdapter.enabled ? "Off" : btConnected ? String(btConnected.name || "Connected") : "On"
    if (key === "focus") return dnd ? "On" : "Off"
    if (key === "game") return gameMode ? "On" : "Off"
    if (key === "awake") return stayAwake ? "On" : "Off"
    if (key === "screensaver") return screensaverOn ? "On" : "Off"
    if (key === "screenshot") return "Region or window"
    if (key === "screenrecord") return recorder.recording ? recorder.timeText(recorder.elapsed) : recorder.active ? "Saving…" : "Off"
    if (key === "dictate") return !hexInstalled ? "Not installed" : dictation === "recording" ? "Listening…" : dictation === "transcribing" ? "Transcribing…" : "Off"
    if (key === "reminder") return reminderCount === 0 ? "None set" : reminderCount === 1 ? "1 active" : reminderCount + " active"
    if (key === "power") return profileLabels[profileName] || "Balanced"
    if (key === "keyboard") return keyboardLabel
    return nightOn ? "On" : "Off"
  }
  function controlChecked(key) {
    if (key === "microphoneMute") return microphoneMuted
    if (key === "wifi") return wiredActive || (!!wifiDevice && Networking.wifiEnabled)
    if (key === "bluetooth") return !!(btAdapter && btAdapter.enabled)
    if (key === "focus") return dnd
    if (key === "game") return gameMode
    if (key === "awake") return stayAwake
    if (key === "screensaver") return screensaverOn
    if (key === "screenrecord") return recorder.active
    if (key === "dictate") return dictation !== "idle"
    if (key === "reminder") return reminderCount > 0
    if (key === "power") return profileName !== "balanced"
    if (key === "keyboard" || key === "screenshot") return false
    return nightOn
  }
  function controlAvailable(key) {
    if (key === "microphoneMute") return microphoneReady
    if (key === "wifi") return wiredActive || (wifiDevice ? Networking.wifiHardwareEnabled !== false : !!wiredDevice)
    if (key === "bluetooth") return !!btAdapter
    if (key === "focus") return !!notifications
    return true
  }
  // Ethernet only reports; there's nothing to switch.
  function controlClickable(key) { return key !== "wifi" || !!wifiDevice }
  function toggleControl(key) {
    if (key === "microphoneMute") { toggleMicrophoneMute(); return }
    if (key === "wifi" && wifiDevice) Networking.wifiEnabled = !Networking.wifiEnabled
    else if (key === "bluetooth" && btAdapter) setBluetooth(!btAdapter.enabled)
    else if (key === "focus" && notifications) notifications.setDoNotDisturb(!dnd)
    else if (key === "game") setGameMode(!gameMode)
    else if (key === "awake" && idle) idle.setIdleEnabled(stayAwake)
    else if (key === "screensaver") setScreensaver(!screensaverOn)
    else if (key === "screenshot") takeScreenshot()
    else if (key === "screenrecord") toggleRecording()
    else if (key === "dictate") toggleDictation()
    else if (key === "reminder") setReminder()
    else if (key === "power") cycleProfile()
    else if (key === "keyboard") host.keyboard.next()
    else if (key === "night" && nightlight) nightlight.setNightlight(!nightOn)
  }

  // --- Game Mode: Hyprland animations off (restored by a config reload) ---
  property bool gameMode: false
  Process {
    id: gameModeRead
    command: ["hyprctl", "getoption", "animations:enabled"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: controls.gameMode = /bool:\s*false/.test(String(text || ""))
    }
  }
  Process { id: gameModeWrite; onExited: gameModeRead.running = true }
  function setGameMode(on) {
    gameMode = on
    gameModeWrite.command = ["hyprctl", "eval", "hl.config({ animations = { enabled = " + (on ? "false" : "true") + " } })"]
    gameModeWrite.running = true
  }

  // --- Screensaver: eshOS's "screensaver-off" toggle, as in its menu but
  // without the notification ---
  property bool screensaverOn: true
  Process {
    id: screensaverRead
    command: ["eshos-toggle-enabled", "screensaver-off"]
    onExited: function(code) { controls.screensaverOn = code !== 0 }
  }
  Process { id: screensaverWrite; onExited: screensaverRead.running = true }
  function setScreensaver(on) {
    screensaverOn = on
    screensaverWrite.command = ["eshos-toggle", "screensaver-off", on ? "off" : "on"]
    screensaverWrite.running = true
  }

  // --- Screenshot: eshOS's, as on Print, once the island has closed so it
  // isn't in the shot ---
  Timer {
    id: screenshotDelay
    interval: 300
    onTriggered: Quickshell.execDetached(["eshos-capture-screenshot"])
  }
  function takeScreenshot() {
    host.view = "rest"
    screenshotDelay.restart()
  }

  // --- Screen recording: stops one, or opens eshOS's recording options
  // (audio, webcam) in the island's menu, as Alt+Print does ---
  readonly property var recorder: host.recorder
  function toggleRecording() {
    if (recorder.recording) recorder.stop()
    else if (!recorder.active) {
      host.menuRoute = "trigger.capture.screenrecord"
      host.view = "menu"
    }
  }

  // Share the island's Hex status probe. Delay recording until focus returns.
  property bool hexInstalled: false
  readonly property var hexAddon: host.addons.root("hex")
  readonly property string dictation: hexAddon ? hexAddon.phase : "idle"
  Process {
    id: hexCheck
    command: ["eshos-cmd-present", "hex"]
    onExited: function(code) { controls.hexInstalled = code === 0 }
  }
  Timer {
    id: dictationDelay
    interval: 300
    onTriggered: Quickshell.execDetached(["eshos-dictation-hex", "toggle"])
  }
  function toggleDictation() {
    if (!hexInstalled) {
      host.view = "rest"
      Quickshell.execDetached(["eshos-launch-floating-terminal-with-presentation", "eshos-install-dictation-hex"])
      return
    }
    host.view = "rest"
    dictationDelay.restart()
  }

  // --- Reminders: eshOS's set-a-reminder flow, as on Super+Ctrl+R, with
  // how many are pending ---
  property int reminderCount: 0
  Process {
    id: reminderRead
    command: ["eshos-reminder", "show", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { controls.reminderCount = Number(JSON.parse(text).count) || 0 } catch (e) {}
      }
    }
  }
  function setReminder() {
    host.view = "reminder"
  }

  // --- Brightness (the Display card hides when the output has no control) ---
  property bool brightnessAvailable: false
  property int brightness: 0
  Process {
    id: brightnessRead
    command: ["eshos-brightness-display", "--monitor", controls.host.outputName]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var value = parseInt(String(text || "").trim(), 10)
        controls.brightnessAvailable = !isNaN(value)
        if (!isNaN(value)) controls.brightness = Math.max(0, Math.min(100, value))
      }
    }
    onExited: function(code) { if (code !== 0) controls.brightnessAvailable = false }
  }
  Process { id: brightnessWrite }
  Timer {
    id: brightnessDebounce
    interval: 120
    onTriggered: {
      if (brightnessWrite.running) { restart(); return }
      brightnessWrite.command = ["eshos-brightness-display", "--no-osd", "--monitor", controls.host.outputName, controls.brightness + "%"]
      brightnessWrite.running = true
    }
  }
  function setBrightness(value) {
    brightness = value
    brightnessDebounce.restart()
  }
}
ESHOS_FILE

# source: desktop/skel/.config/eshos/defaults/dictation
put 644 /etc/skel/.config/eshos/defaults/dictation <<'ESHOS_FILE'
hex
ESHOS_FILE

# source: desktop/skel/.config/eshos/island.json
put 644 /etc/skel/.config/eshos/island.json <<'ESHOS_FILE'
{
    "addonOptions": {},
    "addons": {
        "agents": true,
        "audio": true,
        "calendar": true,
        "faceunlock": true,
        "onboarding": true,
        "polkit": true,
        "tailscale": true,
        "tray": true,
        "updates": true,
        "hex": true,
        "weather": true,
        "zapfast": true
    },
    "askAi": "",
    "autoHideFullscreen": false,
    "autoHideTiling": false,
    "bannerSeconds": 5,
    "batteryActivity": true,
    "bluetoothActivity": true,
    "brightnessHud": true,
    "capsuleEvent": false,
    "capsuleMedia": false,
    "capsuleNotifications": true,
    "capsuleSystem": true,
    "capsuleTray": true,
    "capsuleWeather": true,
    "capsuleWorkspaces": false,
    "clipboard": true,
    "clock24h": false,
    "clockAmPm": true,
    "clockFormat": "time",
    "colorfulLiveActivities": true,
    "colorfulSettingsIcons": false,
    "controlCenterColumnWidths": "{\"2\":[0.5576,0.4424]}",
    "controlCenterColumns": 1,
    "controlCenterHidden": "game,power,keyboard,night,sound,microphone,display",
    "controlCenterMaxHeight": 0,
    "controlCenterOrder": "wifi,bluetooth,awake,focus,night,sound,microphone,display,game,power,keyboard,microphoneMute,screensaver,screenshot,calendar.today,screenrecord,dictate,reminder,usage",
    "controlCenterVertical": "sound,microphone,display",
    "controlCenterZones": "[[\"controls\",\"notifications\"]]",
    "customFont": "",
    "dictateControl": false,
    "downloads": true,
    "glanceLeft1": "none",
    "glanceLeft2": "network",
    "glanceMediaSatellite": true,
    "glanceMediaSatelliteBorder": true,
    "glanceRight1": "volume",
    "glanceRight2": "battery",
    "hoverCapsules": false,
    "hoverExpand": false,
    "hoverStyle": "none",
    "mediaPill": true,
    "menuApps": true,
    "microphoneMuteControl": false,
    "motionScale": 1.5,
    "networkActivity": true,
    "notch": false,
    "notificationButtons": true,
    "notificationFullText": false,
    "playbackOsd": false,
    "reminderControl": false,
    "reserveSpace": false,
    "screenRecordControl": true,
    "screenRecordingActivity": true,
    "screensaverControl": false,
    "screenshotControl": false,
    "stackNotifications": true,
    "stayAwakeControl": true,
    "systemUpdates": true,
    "textFontMode": "island",
    "textScale": 1,
    "themeBackground": false,
    "volumeHud": true,
    "workspaceHud": true
}
ESHOS_FILE

# source: desktop/skel/.config/hypr/bindings.lua
put 644 /etc/skel/.config/hypr/bindings.lua <<'ESHOS_FILE'
local function bind(keys, description, command, options)
  hl.unbind(keys)
  o.bind(keys, description, command, options)
end

bind("SUPER + Q", "Close window", hl.dsp.window.close())
hl.unbind("SUPER + T")
bind("ALT + SPACE", "Vicinae", "vicinae toggle")

hl.unbind("SUPER + V")
bind("SUPER + V", "Clipboard manager", "eshos-shell shell toggle eshos.clipboard")
bind("SUPER + F", "Toggle window floating/tiling", hl.dsp.window.float({ action = "toggle" }))
bind("SUPER + SHIFT + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
bind("SUPER + CTRL + L", "Toggle workspace layout", "eshos-hyprland-workspace-layout-toggle")

bind("SUPER + CTRL + G", "Toggle window grouping", hl.dsp.group.toggle())

bind("SUPER + CTRL + E", "Emoji picker", "eshos-menu-emoji")

local function delete_to_boundary(boundary, delete_key)
  return function()
    hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL + SHIFT", key = boundary }))
    hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = delete_key }))
  end
end

bind("ALT + BACKSPACE", "Delete text to start", delete_to_boundary("HOME", "BACKSPACE"))
bind("ALT + DELETE", "Delete text to end", delete_to_boundary("END", "DELETE"))

bind("SUPER + CTRL + S", "Toggle screensaver", "eshos-toggle-screensaver")

bind("SUPER + PRINT", "Screenshot", "eshos-capture-screenshot")
bind("PRINT", "Screenshot fullscreen", "eshos capture screenshot fullscreen copy")
bind("SHIFT + PRINT", "Screenshot selector", "eshos screenshot")
bind("CTRL + PRINT", "Color picking", "pkill hyprpicker || hyprpicker -a")
bind("ALT + PRINT", "Extract text", "eshos-capture-text")

bind("SUPER + ALT + W", "Open Weather", "eshos-notification-weather")
bind("SUPER + CTRL + T", "Tailscale devices", "eshos-shell guilhermerisu.island show tailscale")
bind("SUPER + XF86AudioMute", "Switch audio output", "eshos-audio-output-switch", { locked = true })

bind("SUPER + L", "Lock screen", "eshos-system-lock")
bind("SUPER + SHIFT + L", "Screensaver", "eshos-launch-screensaver")
bind("SUPER + RETURN", "Terminal", [[uwsm app -- $TERMINAL --working-directory="$(eshos-cmd-terminal-cwd)"]])

bind("SUPER + E", "Yazi", "uwsm app -- $TERMINAL -e yazi")
bind("SUPER + SHIFT + E", "File manager", "uwsm app -- nautilus --new-window")
bind("SUPER + W", "Browser", "zen-browser")
bind("SUPER + SHIFT + W", "Private Browser", "zen-browser --private-window")
bind("SUPER + SHIFT + R", "Activity", "uwsm app -- $TERMINAL -e btop")
hl.unbind("SUPER + M")
hl.unbind("SUPER + CTRL + V")
bind(
  "SUPER + O",
  "Obsidian",
  [[eshos-app-or-choose obsidian eshos-launch-or-focus obsidian "uwsm app -- obsidian -disable-gpu --enable-wayland-ime"]]
)
bind("SUPER + C", "OpenCode", "uwsm-app -- opencode-desktop")
bind("SUPER + T", "Zed", "eshos-app-or-choose zeditor zeditor")
bind("SUPER + N", "Neovim", "uwsm app -- $TERMINAL -e nvim")
bind("SUPER + SHIFT + S", "Music", "sonora")
bind("SUPER + S", "Spotify", "eshos-app-or-choose spotify spotify")
bind("SUPER + SHIFT + M", "kew", "uwsm app -- $TERMINAL -e kew")
bind("SUPER + ALT + S", "Share", "eshos-app-or-choose localsend localsend")
bind("SUPER + I", "Settings", "eshos-menu toggle setup")
bind("SUPER + X", "Hex dictation", hl.dsp.global("anomaly.hex:dictation"))
bind("SUPER + ALT + X", "Hex Annotate", hl.dsp.global("anomaly.hex:capture"))
bind("CTRL + ALT + V", "Hex Paste last dictation", hl.dsp.global("anomaly.hex:paste-last"))

local repeat_locked = { locked = true, repeating = true }
bind("ALT + XF86AudioRaiseVolume", nil, "eshos-audio-output-volume raise", repeat_locked)
bind("ALT + XF86AudioLowerVolume", nil, "eshos-audio-output-volume lower", repeat_locked)
-- This HP keyboard reports Alt + volume keys as Alt + F6/F7.
bind("ALT + F6", nil, "eshos-audio-output-volume lower", repeat_locked)
bind("ALT + F7", nil, "eshos-audio-output-volume raise", repeat_locked)
-- This HP keyboard reports Alt + brightness keys as Alt + F3/F4.
bind("ALT + F3", nil, "eshos-brightness-display 1%-", repeat_locked)
bind("ALT + F4", nil, "eshos-brightness-display +1%", repeat_locked)
bind("SUPER + PAGE_UP", nil, "eshos-brightness-display +5%", repeat_locked)
bind("SUPER + PAGE_DOWN", nil, "eshos-brightness-display 5%-", repeat_locked)
bind("SUPER + ALT + PAGE_UP", nil, "eshos-brightness-display +1%", repeat_locked)
bind("SUPER + ALT + PAGE_DOWN", nil, "eshos-brightness-display 1%-", repeat_locked)

bind(
  "SUPER + ALT + B",
  "Open Battery",
  "eshos-shell shell toggle eshos.power"
)

-- The island's views.
bind("SUPER + comma", "Clear notifications", "eshos-shell guilhermerisu.island clearNotifications")
bind("SUPER + CTRL + comma", "Toggle focus", "eshos-shell guilhermerisu.island toggleFocus")
bind("SUPER + CTRL + R", "Set reminder", "eshos-shell guilhermerisu.island show reminder")
bind("SUPER + CTRL + A", "Audio", "eshos-shell guilhermerisu.island show audio")
bind("SUPER + Z", "Storage", "eshos-shell guilhermerisu.island show storage")
bind("XF86Display", "Show or hide the island", "eshos-shell guilhermerisu.island toggleAutoHide")
bind("SUPER + SLASH", "Keybindings", "eshos-shell guilhermerisu.island show keybinds")
bind("SUPER + U", "Update eshOS", "eshos-launch-floating-terminal-with-presentation eshos-update")

bind("SUPER + ALT + SPACE", "Confetti", "eshos-confetti")
bind("CTRL + ALT + TAB", "Herdr next tab", "eshos-herdr-tab next")
bind("CTRL + ALT + SHIFT + TAB", "Herdr previous tab", "eshos-herdr-tab prev")

-- eshOS ships a Quake console on this same key; drop it so the scratchpad toggles cleanly.
hl.unbind("SUPER + code:49")
hl.unbind("SUPER + SHIFT + code:49")
bind("SUPER + grave", "Toggle scratchpad", hl.dsp.workspace.toggle_special("special"))
bind("SUPER + SHIFT + grave", "Move window to scratchpad",
  hl.dsp.window.move({ workspace = "special:special", follow = false }))

-- Closing the lid should not lock, suspend, or change displays.
hl.unbind("switch:on:Lid Switch")
ESHOS_FILE

# source: desktop/bin/eshos-hex-setup
put 755 /usr/share/eshos/bin/eshos-hex-setup <<'ESHOS_FILE'
#!/usr/bin/bash
# eshos:hidden=true
# eshos:summary=Initialize Hex once, before the first login with Hex
set -eu
umask 077
dir=${XDG_DATA_HOME:-$HOME/.local/share}/hex
if [[ ${1:-} == model ]]; then
  [[ -f $dir/.eshos-model-pending ]] || exit 0
  status=$(hex status --json)
  if jq -e '.model.installed or .model.id != "parakeet_unified_en"' <<<"$status" >/dev/null; then
    rm -f "$dir/.eshos-model-pending"
  elif jq -e '.model.preparing == null' <<<"$status" >/dev/null; then
    hex model install parakeet_unified_en --language en
  fi
  exit 0
fi
[[ ! -e $dir/settings.json && ! -L $dir/settings.json && ! -e $dir/onboarding-complete && ! -L $dir/onboarding-complete ]] || exit 0
mkdir -p "$dir"
tmp=$(mktemp "$dir/.defaults.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cat >"$tmp" <<'JSON'
{
  "enable_on_launch": true,
  "dictation_hotkey": {"keys":[{"modifier":"command","side":"any"},{"code":0,"label":"X"}]},
  "paste_last_hotkey": {"keys":[{"modifier":"control","side":"any"},{"modifier":"option","side":"any"},{"code":0,"label":"V"}]},
  "shortcut_mode": "hold",
  "double_tap_lock": true,
  "capture": {
    "enabled": true,
    "hotkey": {"keys":[{"modifier":"option","side":"any"},{"modifier":"command","side":"any"},{"code":0,"label":"X"}]}
  },
  "transcription": {"language":"en","model":"parakeet_unified_en"},
  "recording_audio_behavior": "do_nothing",
  "pause_browser_media": false,
  "paste_with_shift": true,
  "labs": {"keep_on_clipboard":false,"live_typing":true}
}
JSON
ln "$tmp" "$dir/settings.json" || exit 0
touch "$dir/.eshos-model-pending" "$dir/onboarding-complete"
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/user/hex.service.d/eshos.conf
put 644 /usr/lib/systemd/user/hex.service.d/eshos.conf <<'ESHOS_FILE'
[Unit]
ConditionUser=!greeter
ConditionUser=!root

[Service]
ExecStartPre=/usr/share/eshos/bin/eshos-hex-setup
ExecStartPost=-/usr/share/eshos/bin/eshos-hex-setup model
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/user/voxtype.service.d/eshos.conf
put 644 /usr/lib/systemd/user/voxtype.service.d/eshos.conf <<'ESHOS_FILE'
[Unit]
# Voxtype's setup command left a user unit behind on some installations.
ConditionPathExists=/usr/bin/voxtype
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/hex/HexAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/hex/HexAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import ".."

// Hex (push-to-talk dictation) on the island: while it listens the island
// holds a pill with a red recording dot, a live-looking level and the length;
// while it transcribes, the same pill with a spinner. Clicking it while
// recording stops and transcribes.
Addon {
  id: dictationAddon
  pill: Component { HexPill { dictation: dictationAddon } }
  ongoing: phase !== "idle"
  pillWidth: 310
  // Recording must show even where the island hides itself (see patch-island.py).
  readonly property bool revealIsland: true
  function pillClicked() { if (phase === "recording") control("stop") }

  // idle | recording | transcribing
  property string phase: "idle"
  property double startedAt: 0
  property double now: Date.now()
  readonly property double elapsed: startedAt > 0 ? Math.max(0, now - startedAt) : 0

  Timer {
    interval: 250
    repeat: true
    running: dictationAddon.phase === "recording"
    onTriggered: dictationAddon.now = Date.now()
  }

  function timeText(ms) {
    var s = Math.floor(ms / 1000), m = Math.floor(s / 60)
    s = s % 60
    return m + ":" + (s < 10 ? "0" + s : s)
  }

  function update(text) {
    var next = "idle"
    try {
      var capture = JSON.parse(text).capture
      if (capture.recording === "dictation") next = "recording"
      else if (capture.pending_jobs > 0 || capture.state === "transcribing") next = "transcribing"
    } catch (e) {}
    if (next === "recording" && phase !== next) { startedAt = Date.now(); now = startedAt }
    if (next === "idle") startedAt = 0
    phase = next
  }

  // Hex exposes one snapshot per request. Never overlap probes.
  Timer {
    interval: dictationAddon.phase === "idle" ? 800 : 250
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: if (!probe.running) probe.running = true
  }
  Process {
    id: probe
    command: ["hex", "status", "--json"]
    stdout: StdioCollector { onStreamFinished: dictationAddon.update(text) }
  }
  Process { id: controller }
  function control(action) {
    controller.command = ["hex", "dictation", action]
    controller.running = true
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/hex/HexPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/hex/HexPill.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"

// Hex on the island (see HexAddon): recording, a pulsing red dot, level
// bars and the length; transcribing, a spinner and "Transcribing". The ×
// cancels what's being recorded.
Item {
  id: pill
  required property var dictation
  readonly property var host: dictation.host
  readonly property var theme: host.theme
  readonly property bool recording: dictation.phase === "recording"
  readonly property color red: "#ff453a"

  opacity: dictation.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  // Leading: the recording dot, or the spinner while transcribing.
  Item {
    id: lead
    anchors.left: parent.left
    anchors.leftMargin: (pill.host.pillHeight - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    width: 20; height: 20

    Rectangle {
      id: dot
      anchors.centerIn: parent
      width: 12; height: 12; radius: 6
      color: pill.red
      visible: pill.recording
      SequentialAnimation on opacity {
        running: pill.recording && pill.visible
        loops: Animation.Infinite
        NumberAnimation { from: 1; to: 0.35; duration: 700; easing.type: Easing.InOutSine }
        NumberAnimation { from: 0.35; to: 1; duration: 700; easing.type: Easing.InOutSine }
      }
    }
    Rectangle {
      id: ring
      anchors.centerIn: parent
      width: 12; height: 12; radius: 6
      color: "transparent"
      border.width: 2
      border.color: pill.red
      visible: pill.recording
      SequentialAnimation {
        running: pill.recording && pill.visible
        loops: Animation.Infinite
        ParallelAnimation {
          NumberAnimation { target: ring; property: "scale"; from: 1; to: 1.7; duration: 1400; easing.type: Easing.OutCubic }
          NumberAnimation { target: ring; property: "opacity"; from: 0.6; to: 0; duration: 1400; easing.type: Easing.OutCubic }
        }
      }
    }
    // Spinner: an arc turning.
    Canvas {
      id: spinner
      anchors.fill: parent
      visible: !pill.recording
      onPaint: {
        var c = getContext("2d")
        c.reset()
        c.lineWidth = 2.5
        c.lineCap = "round"
        c.strokeStyle = Qt.rgba(1, 1, 1, 0.9)
        c.beginPath()
        c.arc(width / 2, height / 2, 7.5, 0, Math.PI * 1.4)
        c.stroke()
      }
      RotationAnimator on rotation {
        running: !pill.recording && pill.visible
        loops: Animation.Infinite
        from: 0; to: 360; duration: 900
      }
    }
  }

  // Middle: level bars while recording, the word while transcribing.
  Row {
    id: bars
    anchors.left: lead.right
    anchors.leftMargin: 10
    anchors.verticalCenter: parent.verticalCenter
    spacing: 3
    visible: pill.recording
    Repeater {
      model: 5
      delegate: Rectangle {
        required property int index
        anchors.verticalCenter: parent.verticalCenter
        width: 3; radius: 1.5
        color: Qt.rgba(1, 1, 1, 0.85)
        height: 6
        SequentialAnimation on height {
          running: pill.recording && pill.visible
          loops: Animation.Infinite
          PauseAnimation { duration: (index * 83) % 400 }
          NumberAnimation { to: 6 + ((index * 7) % 5) * 3.2; duration: 240 + (index % 3) * 70; easing.type: Easing.InOutSine }
          NumberAnimation { to: 4; duration: 260 + (index % 4) * 50; easing.type: Easing.InOutSine }
        }
      }
    }
  }
  Text {
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    visible: !pill.recording
    text: "Transcribing"
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.Medium
  }

  // Trailing: the length, with a cancel.
  Row {
    anchors.right: parent.right
    anchors.rightMargin: 14
    anchors.verticalCenter: parent.verticalCenter
    spacing: 8
    visible: pill.recording
    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: pill.dictation.timeText(pill.dictation.elapsed)
      color: pill.theme.text
      font.family: pill.theme.textFontFamily
      font.pixelSize: pill.theme.size.body
      font.weight: Font.Medium
      font.features: { "tnum": 1 }
    }
    Rectangle {
      width: 18; height: 18; radius: 9
      anchors.verticalCenter: parent.verticalCenter
      color: cancelMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(1, 1, 1, 0.16)
      Text {
        anchors.centerIn: parent
        text: "×"
        color: pill.theme.text
        font.pixelSize: 14
        font.weight: Font.Bold
      }
      MouseArea {
        id: cancelMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pill.dictation.control("cancel")
      }
    }
  }
}
ESHOS_FILE

if [[ ! -e /usr/bin/eshos-hex-setup && ! -L /usr/bin/eshos-hex-setup ]]; then
  ln -s ../share/eshos/bin/eshos-hex-setup /usr/bin/eshos-hex-setup
fi

# Leave modified files in place.
retire() {
  if [[ -f $2 && ! -L $2 ]] && echo "$1  $2" | sha256sum -c --status; then
    rm -f "$2"
    if [[ $2 == /usr/share/eshos/bin/* && $(readlink "/usr/bin/${2##*/}") == "../share/eshos/bin/${2##*/}" ]]; then
      rm -f "/usr/bin/${2##*/}"
    fi
  fi
}
retire 685d30fc50c1490e69b4a6ff492f4432c623f670c17f414b3701b74b32dd5a43 /usr/share/eshos/bin/eshos-dictation-voxtype
retire 0a4a59996db648b0c3cc9c278843920a0d5ed76d9853732cfb782b1965c128ab /usr/share/eshos/bin/eshos-install-dictation-voxtype
retire 6cf212d0b3259897b2467bd8695650e8bf46e58ca2342c2c2a06db5fe96d25d5 /usr/share/eshos/bin/eshos-remove-dictation-voxtype
retire ae4f0c23da6185dd7c0e5b0be5cbbeb8c3a397256d43813af0ecdcd69d07f396 /usr/share/eshos/bin/eshos-voxtype-config
retire 990cabcb572a555857e5a38cae063bb3b02483d57ec8ac198de433ae177ae3a8 /usr/share/eshos/bin/eshos-voxtype-model
retire 6f9d8e25060f285d3260c4e2caaba463a4b8e39537f846099ccee78e4022ddaa /usr/share/eshos/default/voxtype/config.toml
retire ac963ea40e6db06ed7fc91f7341ba782b7566fa3c096d0c7311a04fda72643a9 /usr/share/eshos/shell/addons/esh.voxtype-hud/Service.qml
retire 6ae507708c40e2d171b3db309ef1448f0dbafa69abc067845f900a3772f6a696 /usr/share/eshos/shell/addons/esh.voxtype-hud/manifest.json
retire 932ace87743fbeb61dd8ca2c3f0a8017bcdb9e2d673bcd7cd6f7b6f78dc4e157 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/voxtype/VoxtypeAddon.qml
retire 6e6a85f6816bec55dce78b3882aa4a216bbef577df5df687d181c719e50f9074 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/voxtype/VoxtypePill.qml
retire 570b856b469d02f512e3d64db31dac224ccd74b0f3df94f737db0bbac51aa40f /etc/skel/.config/voxtype/config.toml

# Keep Voxtype settings and downloaded models. Remove just the retired package.
if pacman -Qq voxtype-bin >/dev/null 2>&1; then
  pacman -R --noconfirm voxtype-bin
fi

# Only replace the exact shortcut we shipped. Work as each local account,
# never as root in a home directory. Do not follow symlinks or edit a profile.
while IFS=: read -r account _ uid _ _ home _; do
  [[ $uid -ge 1000 && $uid -lt 65534 && $home == /home/* && -d $home ]] || continue
  runuser -u "$account" -- /usr/bin/python3 -I - <<'PY' || echo "Skipped shortcut migration for $account" >&2
import os, re, tempfile
from pathlib import Path
base = Path.home() / ".config/hypr"
path = base / "bindings.lua"
if not path.is_file() or path.resolve() != path or path.stat().st_uid != os.getuid():
    raise SystemExit
old = 'bind("SUPER + X", "Dictation", "eshos-app-or-choose voxtype voxtype record toggle")'
native = 'bind("SUPER + X", "Hex dictation", hl.dsp.global("anomaly.hex:dictation"))'
text = path.read_text()
if text.splitlines().count(old) != 1:
    raise SystemExit
keys = set()
for file in base.rglob("*.lua"):
    if file.is_symlink() or not file.is_file():
        continue
    for value in re.findall(r"""["']([A-Za-z0-9 +]+)["']""", file.read_text()):
        keys.add(frozenset(value.upper().replace("CONTROL", "CTRL").replace("MOD4", "SUPER").replace("+", " ").split()))
lines = [native]
for chord, title, action in [("SUPER + ALT + X", "Annotate", "capture"), ("CTRL + ALT + V", "Paste last dictation", "paste-last")]:
    if frozenset(chord.split(" + ")) not in keys and f"anomaly.hex:{action}" not in text:
        lines.append(f'bind("{chord}", "Hex {title}", hl.dsp.global("anomaly.hex:{action}"))')
updated = "".join("\n".join(lines) + line[len(old):] if line.rstrip("\n") == old else line for line in text.splitlines(True))
with tempfile.NamedTemporaryFile("w", dir=base, delete=False) as out:
    out.write(updated)
    os.fchmod(out.fileno(), path.stat().st_mode & 0o777)
if path.read_text() == text:
    os.replace(out.name, path)
else:
    os.unlink(out.name)
PY
  [[ -S /run/user/$uid/bus ]] || continue
  userctl=(runuser -u "$account" -- env XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" systemctl --user)
  "${userctl[@]}" daemon-reload || continue
  if [[ ! -x /usr/bin/voxtype ]]; then
    "${userctl[@]}" stop voxtype.service 2>/dev/null || true
  fi
  if "${userctl[@]}" is-active --quiet graphical-session.target; then
    "${userctl[@]}" start --no-block hex.service || true
  fi
done </etc/passwd

install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot
