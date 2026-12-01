export ZSH=/usr/share/oh-my-zsh
export ZSH_CACHE_DIR="$HOME/.cache/oh-my-zsh"
export ZSH_COMPDUMP="$ZSH_CACHE_DIR/zcompdump"
[[ -d $ZSH_CACHE_DIR ]] || mkdir -p "$ZSH_CACHE_DIR"
ZSH_THEME=""
# pacman keeps oh-my-zsh up to date.
zstyle ':omz:update' mode disabled

plugins=(git)

ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=#6c7086"
ZSH_AUTOSUGGEST_STRATEGY=(history completion)

source "$ZSH/oh-my-zsh.sh"
source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# Read current theme colors before each prompt, including after a theme switch.
autoload -Uz add-zsh-hook
_eshos_prompt_theme() {
  local theme_prompt="$HOME/.local/state/eshos/current/theme/zsh-prompt.zsh"
  [[ -r "$theme_prompt" ]] && source "$theme_prompt"
  return 0
}
add-zsh-hook precmd _eshos_prompt_theme
_eshos_prompt_theme

# Delete whole words with Ctrl+Backspace and Ctrl+Delete. The extra CSI-u
# bindings cover terminals that use the modern keyboard protocol.
bindkey '^Z' undo
bindkey '^H' backward-kill-word
bindkey '^[[127;5u' backward-kill-word
bindkey '^[[8;5u' backward-kill-word
bindkey '^[[3;5~' kill-word
bindkey '^[[57349;5u' kill-word
# Let Tab accept autosuggestions the same way as Right Arrow.
bindkey '^I' forward-char

typeset -U path PATH
export GOPATH="$HOME/.local/share/go"
export BUN_INSTALL="$HOME/.bun"
path=(
  "$HOME/.local/bin"
  "$GOPATH/bin"
  "$BUN_INSTALL/bin"
  $path
)

export BAT_THEME="Catppuccin Mocha"

if (( $+commands[zoxide] )); then
  eval "$(zoxide init zsh)"
  eval "$(zoxide init zsh --cmd cd)"
fi

# Machine-specific settings and credentials, which belong to nobody else.
[[ -r "$HOME/.config/zsh/private.zsh" ]] && source "$HOME/.config/zsh/private.zsh"

alias q='exit'
alias n='nvim'
alias h='herdr'
alias x='claude --dangerously-skip-permissions'
alias cx='codex --yolo'
alias oc='opencode'
alias ox='opencode --yolo'
alias cr='crush'
alias u='eshos-update'
alias ff='fastfetch'
alias t='tmux'
alias c='clear'
alias zshconfig='nvim ~/.zshrc'
alias hyprconfig='nvim ~/.config/hypr/'
alias python='python3'
alias clock='tty-clock -c -b -s -t -C 7'
alias init='git init'
alias add='git add'
alias branch='git branch -M main'

# Celebrate explicit developer successes without changing command exit status.
typeset -g _confetti_eligible

_confetti_is_success_command() {
  local -a words
  words=(${(z)1})
  local command_name=${words[1]}
  local action=${words[2]}

  case $command_name in
    u) return 0 ;;
    git)
      case $action in clone|commit|push|pull|merge|rebase|tag) return 0 ;; esac
      ;;
    gh)
      case "${words[2]} ${words[3]}" in
        "pr create"|"pr merge"|"release create"|"issue close") return 0 ;;
      esac
      ;;
    pacman|yay|paru)
      [[ " $* " == *' -S '* || " $* " == *' --sync '* || " $* " == *' -U '* || " $* " == *' --upgrade '* ]] && return 0
      ;;
    bun)
      case $action in i|install|add|update) return 0 ;; esac
      [[ $action == run && ${words[3]} == build ]] && return 0
      ;;
  esac
  return 1
}

_confetti_preexec() {
  _confetti_eligible=0
  _confetti_is_success_command "$1" && _confetti_eligible=1
}

_confetti_precmd() {
  local exit_code=$?
  (( exit_code == 0 )) || return
  if (( _confetti_eligible )); then
    eshos-confetti &!
  fi
}

add-zsh-hook preexec _confetti_preexec
add-zsh-hook precmd _confetti_precmd

unalias ls 2>/dev/null
ls() {
  eza -l --git --icons --no-user --no-time --no-filesize "$@"
}

unalias l 2>/dev/null
l() {
  eza -l --git --icons --no-user --no-time --no-filesize "$@"
}

commit() {
  git commit -m "$*" && eshos-confetti
}

push() {
  if (( $# )); then
    git add . &&
      git commit -m "$*" &&
      git push --force &&
      eshos-confetti
  else
    git push -u origin main && eshos-confetti
  fi
}

y() {
  local tmp cwd
  tmp="$(mktemp -t yazi-cwd.XXXXXX)" || return
  yazi "$@" --cwd-file="$tmp"
  cwd="$(command cat -- "$tmp")"
  if [[ -n "$cwd" && "$cwd" != "$PWD" ]]; then
    builtin cd -- "$cwd"
  fi
  command rm -f -- "$tmp"
}
