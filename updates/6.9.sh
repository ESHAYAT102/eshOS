#!/usr/bin/bash
# eshOS 6.9
# - Ask Pilot for reminders, timers, installing or removing apps, passwordless sudo, Wi-Fi, Bluetooth, themes and other eshOS settings, and it does them itself. The password box opens on the island when one is needed. Setting a reminder now opens on the island.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-reminder
put 755 /usr/share/eshos/bin/eshos-reminder <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Set and show lightweight desktop notification reminders
# eshos:subcommand=<minutes> [message] — Remind after the given number of minutes
# eshos:subcommand=-i|--interactive — Ask for the minutes and message
# eshos:subcommand=show [-j|--json] — Show the pending reminders
# eshos:subcommand=clear — Cancel all pending reminders
# eshos:examples=eshos reminder -i | eshos reminder 5 | eshos reminder 30 "Check the oven" | eshos reminder show | eshos reminder show --json | eshos reminder clear

set -euo pipefail

format_remaining() {
  local seconds=$1
  local minutes=$((seconds / 60))
  local remainder=$((seconds % 60))

  if ((minutes > 0 && remainder > 0)); then
    eshos-i18n reminder.durationMinutesSeconds "$minutes" "$remainder"
  elif ((minutes > 0)); then
    eshos-i18n battery.durationMinutes "$minutes"
  else
    eshos-i18n reminder.durationSeconds "$remainder"
  fi
  echo
}

active_reminder_timers() {
  local now=${1:-$(date +%s)}
  local timer next

  while IFS=$'\t' read -r timer next; do
    [[ -z $timer || -z $next ]] && continue

    next=$((next / 1000000))
    ((next <= now)) && continue

    printf "%s\t%s\n" "$timer" "$next"
  done < <(systemctl --user list-timers --all --output=json "eshos-reminder-*.timer" 2>/dev/null | jq -r '.[] | [.unit, .next] | @tsv')
}

refresh_indicator() {
  eshos-shell -q eshos.indicators refresh >/dev/null 2>&1 || true
}

open_interactive() {
  local try view
  # On the island. `show` toggles, so a second try reopens it if it was open.
  for try in 1 2; do
    view=$(eshos-shell guilhermerisu.island show reminder 2>/dev/null) || break
    [[ $view == reminder ]] && return 0
  done
  # Without the island, its own box.
  eshos-shell shell summon eshos.reminders "{}"
}

show_reminders() {
  local timer next remaining reminder reminder_minutes body=""
  local reminder_dir="${XDG_RUNTIME_DIR:-/tmp}/eshos-reminders"
  local reminder_message=""
  local now=$(date +%s)

  while IFS=$'\t' read -r timer next; do
    remaining=$((next - now))
    reminder=${timer%.timer}
    reminder=${reminder#eshos-reminder-}
    reminder_minutes=${reminder%%m-*}
    reminder_message=""
    [[ -f $reminder_dir/${timer%.timer}.message ]] && reminder_message=$(<"$reminder_dir/${timer%.timer}.message")

    [[ -n $reminder_message ]] || reminder_message=$(eshos-i18n reminder.minuteLabel "$reminder_minutes")
    body+="$(eshos-i18n reminder.inRemaining "$reminder_message" "$(format_remaining $remaining)" "$(date -d "@$next" +%-H:%M)")"$'\n'
  done < <(active_reminder_timers "$now")

  if [[ -z $body ]]; then
    eshos-notification-send -g 󰢌 "$(eshos-i18n reminder.upcoming)" "$(eshos-i18n reminder.none)"
  else
    eshos-notification-send -g 󰢌 "$(eshos-i18n reminder.upcoming)" "${body%$'\n'}"
  fi
}

show_json() {
  local timer next remaining reminder reminder_minutes unit reminder_message label item_json reminders_json="[]"
  local reminder_dir="${XDG_RUNTIME_DIR:-/tmp}/eshos-reminders"
  local now=$(date +%s)
  local count=0
  local tooltip
  tooltip=$(eshos-i18n reminder.setTooltip)

  while IFS=$'\t' read -r timer next; do
    count=$((count + 1))

    unit=${timer%.timer}
    reminder=${unit#eshos-reminder-}
    reminder_minutes=${reminder%%m-*}
    [[ ! $reminder_minutes =~ ^[0-9]+$ ]] && reminder_minutes=0
    remaining=$((next - now))
    reminder_message=""
    [[ -f $reminder_dir/$unit.message ]] && reminder_message=$(<"$reminder_dir/$unit.message")

    if [[ -n $reminder_message ]]; then
      label=$reminder_message
    else
      label=$(eshos-i18n reminder.minuteLabel "$reminder_minutes")
    fi

    item_json=$(jq -cn \
      --arg unit "$unit" \
      --arg timer "$timer" \
      --arg label "$label" \
      --arg message "$reminder_message" \
      --arg remaining "$(format_remaining "$remaining")" \
      --arg atTime "$(date -d "@$next" +%-H:%M)" \
      --argjson minutes "$reminder_minutes" \
      --argjson at "$next" \
      --argjson remainingSeconds "$remaining" \
      '{unit:$unit,timer:$timer,minutes:$minutes,message:$message,label:$label,remaining:$remaining,remainingSeconds:$remainingSeconds,at:$at,atTime:$atTime}')
    reminders_json=$(jq -cn --argjson reminders "$reminders_json" --argjson item "$item_json" '$reminders + [$item]')
  done < <(active_reminder_timers "$now")

  if ((count > 0)); then
    tooltip=$(eshos-i18n --count "$count" reminder.count "$count")
  fi

  jq -cn --argjson count "$count" --arg tooltip "$tooltip" --argjson reminders "$reminders_json" '{count:$count,active:($count > 0),tooltip:$tooltip,reminders:$reminders}'
}

clear_reminders() {
  local units
  local reminder_dir="${XDG_RUNTIME_DIR:-/tmp}/eshos-reminders"

  units=$(systemctl --user list-timers --all --no-legend --no-pager "eshos-reminder-*.timer" 2>/dev/null | awk '{ print $(NF - 1), $NF }')

  if [[ -n $units ]]; then
    xargs -r systemctl --user stop <<<"$units" || true
  fi

  rm -f "$reminder_dir"/eshos-reminder-*.message 2>/dev/null || true
  refresh_indicator
  eshos-notification-send -g 󰢌 "$(eshos-i18n reminder.cleared)"
}

usage() {
  echo "Usage: eshos-reminder [-i|--interactive]"
  echo "       eshos-reminder <minutes> [message]"
  echo "       eshos-reminder show [-j|--json]"
  echo "       eshos-reminder clear"
}

case ${1:-} in
-i | --interactive)
  open_interactive
  exit 0
  ;;
show | list)
  case ${2:-} in
  -j | --json)
    show_json
    ;;
  "")
    show_reminders
    ;;
  *)
    usage
    exit 1
    ;;
  esac
  exit 0
  ;;
clear)
  clear_reminders
  exit 0
  ;;
esac

minutes=${1:-}
shift || true
message="$*"
custom_message="$message"

if [[ -z $minutes ]] || [[ ! $minutes =~ ^[0-9]+$ ]] || ((minutes == 0)); then
  usage
  exit 1
fi

if [[ -z $message ]]; then
  message=$(eshos-i18n --count "$minutes" reminder.minutesUp "$minutes")
fi

set_at=$(date +%s)
remind_at=$(date -d "+${minutes} minutes" +%H:%M)
unit="eshos-reminder-${minutes}m-$set_at"
reminder_dir="${XDG_RUNTIME_DIR:-/tmp}/eshos-reminders"
message_file="$reminder_dir/$unit.message"
confirmation=$(eshos-i18n reminder.willRemindAt "$remind_at")
confirmation_title=$(eshos-i18n --count "$minutes" reminder.setForMinutes "$minutes")

mkdir -p "$reminder_dir"

if [[ -n $custom_message ]]; then
  printf "%s" "$custom_message" >"$message_file"
  confirmation_title=$(eshos-i18n --count "$minutes" reminder.customInMinutes "$custom_message" "$minutes")
fi

systemd-run --user --quiet --collect --on-active="${minutes}m" --unit="$unit" \
  bash -c 'eshos-notification-send -g 󰢌 "$(eshos-i18n reminder.title)" "$1"; rm -f "$2"; eshos-shell -q eshos.indicators refresh >/dev/null 2>&1 || true' bash "$message" "$message_file"

refresh_indicator
eshos-notification-send -g 󰢌 "$confirmation_title" "$confirmation"
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-reminder /usr/bin/eshos-reminder

pin=bd08f46a7f246e4980c6b5456978f203264f3ee8
sum=35afa6210c34c53f2bbb1eb75f06a08cd74e4f106bdb3eae2511e6cd6dd25f9c
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot
