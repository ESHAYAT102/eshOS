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
