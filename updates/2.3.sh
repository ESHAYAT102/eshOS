#!/usr/bin/bash
# eshOS 2.3
# - Confirm selected packages before removal. Sudo can then authenticate with Face Unlock or your password.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-pkg-remove
put 755 /usr/share/eshos/bin/eshos-pkg-remove <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Show a fuzzy-finder TUI for picking packages installed on the system to be removed.
# eshos:requires-sudo=true

fzf_args=(
  --multi
  --preview 'pacman -Qi {1}'
  --preview-label='alt-p: toggle description, alt-j/k: scroll, tab: multi-select'
  --preview-label-pos='bottom'
  --preview-window 'down:65%:wrap'
  --bind 'alt-p:toggle-preview'
  --bind 'alt-d:preview-half-page-down,alt-u:preview-half-page-up'
  --bind 'alt-k:preview-up,alt-j:preview-down'
  --color 'pointer:red,marker:red'
)

pkg_names=$(pacman -Qqe | fzf "${fzf_args[@]}") || exit 0
[[ -n $pkg_names ]] || exit 0
mapfile -t packages <<< "$pkg_names"

# A successful face scan can authorize sudo without a password prompt.
# Confirm the selected packages before asking sudo to authenticate.
gum confirm --default=false --affirmative "Remove" --negative "Cancel" \
  "Remove these packages and their unused dependencies? ${packages[*]}" || exit 0

sudo pacman -Rns --noconfirm -- "${packages[@]}"
eshos-show-done $?
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-pkg-remove /usr/bin/eshos-pkg-remove
