#!/usr/bin/bash
# eshOS 1.5
# - AUR installs and updates no longer stop to ask about clean builds, diffs or PKGBUILD edits; the island keeps showing its single progress line.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-pkg-aur-add
put 755 /usr/share/eshos/bin/eshos-pkg-aur-add <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Add the named packages to the system from the AUR if they're missing. Returns false if it couldn't be done.
# eshos:args=<packages...>

if eshos-pkg-missing "$@"; then
  # The island shows these builds as one progress line; yay's clean, diff, edit
  # and upgrade menus would otherwise pop its raw terminal open to be answered.
  yay -S --noconfirm --needed --answerclean None --answerdiff None \
    --answeredit None --answerupgrade None -- "$@" || exit 1

  for pkg in "$@"; do
    # Secondary check to handle states where pacman doesn't actually register an error
    if ! pacman -Q -- "$pkg" &>/dev/null; then
      echo -e "\033[31mError: Package '$pkg' did not install\033[0m" >&2
      exit 1
    fi
  done
fi

exit 0
ESHOS_FILE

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

pkg_names=$(yay -Slqa | fzf "${fzf_args[@]}")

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

# source: desktop/bin/eshos-update
put 755 /usr/share/eshos/bin/eshos-update <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Update everything: Arch packages, AUR packages and flatpaks
# eshos:args=[-y]

set -u

case ${1:-apply} in
  check) exec /usr/lib/eshos/releases check ;;
  apply|-y) ;;
  *) echo "Usage: eshos-update [check|apply|-y]" >&2; exit 2 ;;
esac

step() { printf '\n=== %s ===\n' "$1"; }

# One package job at a time: eshos-apps-install takes the same lock.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/eshos-packages.lock"
flock -n 9 || { echo "Waiting for apps to finish installing..."; flock 9; }

# One password prompt up front; the cached credential covers the steps below.
sudo -v || exit
# It lapses after a few minutes, less than a large update takes: renew it, never
# asking, for as long as this runs.
while kill -0 $$ 2>/dev/null && /usr/bin/sudo -n -v 2>/dev/null; do
  sleep 30 </dev/null >/dev/null 2>&1
done 9>&- &
trap 'kill $! 2>/dev/null' EXIT

if [[ -f /etc/snapper/configs/root ]]; then
  step "Snapshot"
  sudo snapper -c root create -c number -d "Before update" || exit
fi

step "eshOS releases"
# A shell restart during a migration must not terminate the release worker.
release_status=0
sudo systemd-run --wait --collect --unit=eshos-release-update /usr/lib/eshos/releases apply || release_status=$?
if (( release_status )); then
  echo "Could not complete the eshOS release check or update. See journalctl -u eshos-release-update." >&2
fi

step "System packages"
sudo pacman -Syu --noconfirm || exit

if command -v yay >/dev/null; then
  step "AUR packages"
  yay -Sua --noconfirm --answerclean None --answerdiff None \
    --answeredit None --answerupgrade None || exit
  # Drop the downloads and built packages, over a gigabyte for some apps, and
  # keep the recipes. (yay's --cleanafter leaves most of it.)
  for recipe in "${XDG_CACHE_HOME:-$HOME/.cache}"/yay/*/; do
    [[ ! -d $recipe.git ]] || git -C "$recipe" clean -qffdx
  done
fi

if command -v flatpak >/dev/null; then
  step "Flatpaks"
  flatpak update -y || exit
fi

eshos-hook post-update

(( release_status == 0 )) || exit "$release_status"

printf '\nAll updates finished.\n'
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
      dictation) eshos-install-dictation-voxtype || ok=false ;;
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

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-pkg-aur-add /usr/bin/eshos-pkg-aur-add
ln -sfn ../share/eshos/bin/eshos-pkg-aur-install /usr/bin/eshos-pkg-aur-install
ln -sfn ../share/eshos/bin/eshos-update /usr/bin/eshos-update
ln -sfn ../share/eshos/bin/eshos-apps-install /usr/bin/eshos-apps-install
