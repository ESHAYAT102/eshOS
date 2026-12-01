# A placeholder until the full shell setup arrives with the desktop.
HISTFILE=~/.zsh_history
HISTSIZE=10000
SAVEHIST=10000
setopt share_history hist_ignore_dups
autoload -Uz compinit && compinit
PROMPT='%F{magenta}%n%f %F{blue}%~%f %F{green}❯%f '
alias ls='eza --group-directories-first'
eval "$(zoxide init zsh)"
