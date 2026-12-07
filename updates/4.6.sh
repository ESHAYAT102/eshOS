#!/usr/bin/bash
# eshOS 4.6
# - The terminal prompt shows the Arch logo instead of your username, and fastfetch lists only the system disk.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/skel/.config/eshos/themed/zsh-prompt.zsh.tpl
put 644 /etc/skel/.config/eshos/themed/zsh-prompt.zsh.tpl <<'ESHOS_FILE'
autoload -Uz colors && colors
setopt prompt_subst

ZSH_THEME_GIT_PROMPT_PREFIX="%F{{{ blue }}}git:(%F{{{ accent }}}"
ZSH_THEME_GIT_PROMPT_SUFFIX="%F{{{ blue }}})%f "
ZSH_THEME_GIT_PROMPT_DIRTY="%F{{{ red }}} ✗%f"
ZSH_THEME_GIT_PROMPT_CLEAN="%F{{{ green }}} ✓%f"

PROMPT='%F{{{ accent }}}%f  %F{{{ blue }}}%~%f $(git_prompt_info)%F{{{ green }}}❯%f '

# Catppuccin Mocha colors for zsh-syntax-highlighting.
ZSH_HIGHLIGHT_STYLES[default]='fg={{ foreground }}'
ZSH_HIGHLIGHT_STYLES[unknown-token]='fg={{ red }}'
ZSH_HIGHLIGHT_STYLES[reserved-word]='fg={{ accent }}'
ZSH_HIGHLIGHT_STYLES[alias]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[suffix-alias]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[global-alias]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[builtin]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[function]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[command]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[hashed-command]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[precommand]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[commandseparator]='fg={{ magenta }}'
ZSH_HIGHLIGHT_STYLES[path]='fg={{ yellow }},underline'
ZSH_HIGHLIGHT_STYLES[path_pathseparator]='fg={{ orange }}'
ZSH_HIGHLIGHT_STYLES[globbing]='fg={{ magenta }}'
ZSH_HIGHLIGHT_STYLES[history-expansion]='fg={{ accent }}'
ZSH_HIGHLIGHT_STYLES[single-hyphen-option]='fg={{ yellow }}'
ZSH_HIGHLIGHT_STYLES[double-hyphen-option]='fg={{ yellow }}'
ZSH_HIGHLIGHT_STYLES[back-quoted-argument]='fg={{ magenta }}'
ZSH_HIGHLIGHT_STYLES[single-quoted-argument]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[double-quoted-argument]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[dollar-quoted-argument]='fg={{ green }}'
ZSH_HIGHLIGHT_STYLES[dollar-double-quoted-argument]='fg={{ magenta }}'
ZSH_HIGHLIGHT_STYLES[assign]='fg={{ cyan }}'
ZSH_HIGHLIGHT_STYLES[redirection]='fg={{ magenta }}'
ZSH_HIGHLIGHT_STYLES[comment]='fg={{ muted }},italic'


ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg={{ muted }}"
ESHOS_FILE

# source: desktop/skel/.config/fastfetch/config.jsonc
put 644 /etc/skel/.config/fastfetch/config.jsonc <<'ESHOS_FILE'
{
  "$schema": "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json",
  "logo": {
    "type": "file",
    "source": "/usr/share/eshos/logo-small.txt",
    "color": { "1": "green" },
    "padding": {
      "top": 0,
      "right": 6,
      "left": 2
    }
  },
  "modules": [
    "break",
   {
      "type": "command",
      "key": "┌\udb82\udcc7",
      "keyColor": "green",
      "text": "version=$(eshos-version); echo \"Arch Linux (eshOS) $version\""
    },
    {
      "type": "cpu",
      "key": "├",
      "keyColor": "green"
    },
    {
      "type": "disk",
      "folders": "/",
      "key": "├󰋊",
      "keyColor": "green"
    },
    {
      "type": "memory",
      "key": "├",
      "keyColor": "green"
    },
    {
      "type": "uptime",
      "key": "├󱫐",
      "keyColor": "green"
    },
    {
      "type": "packages",
      "key": "├󰏖",
      "keyColor": "green"
    },
    {
      "type": "command",
      "key": "└󰸌",
      "keyColor": "green",
      "text": "theme=$(eshos-theme-current); echo -e \"$theme \\e[38m● \\e[37m● \\e[36m● \\e[35m● \\e[34m● \\e[33m● \\e[32m● \\e[31m●\""
    },
]
}
ESHOS_FILE

# The owner allowed updating accounts' own fastfetch config and prompt template
# for this release, only where they are still eshOS's untouched defaults.
while IFS=: read -r user _ uid _ _ home _; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home ]] || continue
  runuser -u "$user" -- env HOME="$home" bash -euo pipefail -s <<'AS_USER' ||
sum() { sha256sum <"$1" | cut -d' ' -f1; }

file=$HOME/.config/fastfetch/config.jsonc
if [[ -f $file ]]; then
  case $(sum "$file") in
  55b0bd67f80a9e0b55731e91b505743cb2bd7345fad5a8ed6e3d798ca3610d72) cat /etc/skel/.config/fastfetch/config.jsonc >"$file" ;;
  esac
fi

file=$HOME/.config/eshos/themed/zsh-prompt.zsh.tpl
new=/etc/skel/.config/eshos/themed/zsh-prompt.zsh.tpl
if [[ -f $file ]]; then
  case $(sum "$file") in
  69ddac574405875d405547e4aaadad3e084495854729067f515417dda08fc3ae) cat "$new" >"$file" ;;
  esac
  # The prompt in use was made from the template; change it too, so the logo
  # shows without switching themes.
  rendered=$HOME/.local/state/eshos/current/theme/zsh-prompt.zsh
  if [[ -f $rendered ]] && cmp -s "$file" "$new"; then
    sed -i --follow-symlinks '/^PROMPT=/s/%n%f /%f  /' "$rendered"
  fi
fi
AS_USER
    echo "Could not update the prompt and fastfetch for $user; skipped."
done < <(getent passwd)
