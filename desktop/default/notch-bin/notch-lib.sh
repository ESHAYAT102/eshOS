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
