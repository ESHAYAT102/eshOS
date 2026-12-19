#!/usr/bin/bash
# eshOS 5.2
# - Fix the Install → AUR picker by downloading and caching the official package list.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-pkg-aur-install
put 755 /usr/share/eshos/bin/eshos-pkg-aur-install <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Show a fuzzy-finder TUI for picking new AUR packages to install.
# eshos:args=[search]
# eshos:requires-sudo=true

# The AUR needs its helper, set up the first time it is wanted.
eshos-aur-helper || exit

fzf_args=(
  --multi
  --preview 'yay -Siia {1}'
  --preview-label='alt-p: toggle description, alt-b/B: toggle PKGBUILD, alt-j/k: scroll, tab: multi-select'
  --preview-label-pos='bottom'
  --preview-window 'down:65%:wrap'
  --bind 'alt-p:toggle-preview'
  --bind 'alt-d:preview-half-page-down,alt-u:preview-half-page-up'
  --bind 'alt-k:preview-up,alt-j:preview-down'
  --bind 'alt-b:change-preview:yay -Gpa {1} | tail -n +5'
  --bind 'alt-B:change-preview:yay -Siia {1}'
  --color 'pointer:green,marker:green'
)

# A search carried over from the repository picker.
[[ -z ${1:-} ]] || fzf_args+=(--query "$1")

aur_package_list() (
  cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/eshos"
  cache="$cache_dir/aur-packages.gz"
  if [[ -s $cache ]] && [[ -n $(find "$cache" -mmin -60 -print) ]] &&
      gzip -t -- "$cache"; then
    gzip -dc -- "$cache"
    exit
  fi

  # yay can time out reading the index on slow connections. Fetch the same
  # official index directly, and only replace the cache after validation.
  mkdir -p -- "$cache_dir" || exit 1
  download=$(mktemp "$cache_dir/aur-packages.XXXXXX") || exit 1
  trap 'rm -f -- "$download"' EXIT
  if curl -fsSL --connect-timeout 10 --max-time 45 \
      https://aur.archlinux.org/packages.gz -o "$download" &&
      gzip -t -- "$download"; then
    mv -f -- "$download" "$cache" || exit 1
  elif [[ -s $cache ]] && gzip -t -- "$cache"; then
    echo "Using the last downloaded AUR package list." >&2
  else
    exit 1
  fi
  gzip -dc -- "$cache"
)

echo "Loading AUR packages..."
if ! aur_packages=$(aur_package_list) || [[ -z $aur_packages ]]; then
  echo "Could not load the AUR package list. Check your connection and try again." >&2
  exit 1
fi
pkg_names=$(printf '%s\n' "$aur_packages" | fzf "${fzf_args[@]}") || exit 130

if [[ -n $pkg_names ]]; then
  # Add aur/ prefix to each package name and convert to space-separated for yay
  source eshos-sudo-keepalive

  # Answer yay's build menus up front, so the island keeps showing progress
  # instead of opening its raw terminal for the questions.
  echo "$pkg_names" | sed 's/^/aur\//' | tr '\n' ' ' |
    xargs yay -S --noconfirm --answerclean None --answerdiff None \
      --answeredit None --answerupgrade None
  code=$?
  eshos-show-done $code
fi
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-pkg-aur-install /usr/bin/eshos-pkg-aur-install
