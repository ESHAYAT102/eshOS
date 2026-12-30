#!/usr/bin/env bash
# Builds eshOS's own package repository: the AUR packages in aur.list, at the
# recipe versions listed there, and the recipes in pkgs/. Packages already built
# from the same recipe are taken from the cache. Runs as root on the build
# machine (packages themselves are built by an unprivileged account).
#
#   build-repo.sh <repo dir> <cache dir>
#
# The cache dir holds pacman's package cache (pkg/) and what was built (built/).
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$1 cache=$2
work=/var/tmp/eshos-pkgs
user=builder
mkdir -p "$repo" "$cache/built" "$cache/pkg" "$work"

# Downloads stay in the cache, and the tools every recipe takes for granted.
sed -i "s|^#\?CacheDir *=.*|CacheDir = $cache/pkg|" /etc/pacman.conf
grep -qx "CacheDir = $cache/pkg" /etc/pacman.conf
# A slow moment at a mirror is no reason to give up.
sed -i '/^\[options\]/a DisableDownloadTimeout' /etc/pacman.conf

# retry <command...>: three tries, for what a network hiccup can break.
retry() {
  local attempt
  for attempt in 1 2 3; do
    "$@" && return
    (( attempt == 3 )) || { echo "== Failed; trying again in 30 seconds..."; sleep 30; }
  done
  return 1
}
retry pacman -Sy --needed --noconfirm base-devel git sudo
id $user &>/dev/null || useradd -m $user
printf '%s ALL=(ALL) NOPASSWD: ALL\n' $user >/etc/sudoers.d/$user
chmod 440 /etc/sudoers.d/$user
# No debug packages, and quick compression: these are only written to the image.
cat >/etc/makepkg.conf.d/eshos.conf <<'EOF'
OPTIONS+=(!debug)
MAKEFLAGS="-j$(nproc)"
COMPRESSZST=(zstd -c -T0 -3 -)
EOF

packages=()

# make_package <recipe dir> <name> <command to fetch the recipe>
make_package() {
  rm -rf "${1:?}"
  $3 "$1" "$2" && chown -R $user: "$1" &&
    # Recipes are pinned and their downloads checksummed; signing keys are not
    # fetched on the build machine.
    (cd "$1" && sudo -Hu $user makepkg --syncdeps --noconfirm --skippgpcheck --clean </dev/null)
}

# build <name> <key> <command to fetch the recipe into $1>
build() {
  local name=$1 key=$2 fetch=$3 recipe=$work/$1 done_=$cache/built/$1-$2
  if [[ ! -f $done_/.complete ]]; then
    echo "== Building $name"
    retry make_package "$recipe" "$name" "$fetch"
    rm -rf "${done_:?}"
    mkdir -p "$done_"
    cp "$recipe"/*.pkg.tar.zst "$done_/"
    touch "$done_/.complete"
    # Older builds of the same package are not wanted again.
    find "$cache/built" -mindepth 1 -maxdepth 1 -name "$name-*" ! -path "$done_" \
      -regex ".*/$name-[0-9a-f]+" -exec rm -rf {} +
    rm -rf "${recipe:?}"
  fi
  packages+=("$done_"/*.pkg.tar.zst)
}

from_aur() {
  git clone -q "https://aur.archlinux.org/$2.git" "$1" &&
  git -C "$1" -c advice.detachedHead=false checkout -q "${commits[$2]}"
}

# Follows the recipe's links (the logo) to the files themselves.
from_here() { cp -rL "$here/pkgs/$2" "$1"; }

declare -A commits
while read -r name commit; do
  [[ -n $name && $name != "#"* ]] || continue
  commits[$name]=$commit
  build "$name" "$commit" from_aur
done <"$here/aur.list"

for directory in "$here"/pkgs/*/; do
  name=$(basename "$directory")
  # The recipe's own content, and for those that build the newest source, the
  # commit that is newest now.
  key=$({
    find -L "$directory" -type f -print0 | sort -z | xargs -0 sha256sum | awk '{ print $1 }'
    sed -nE 's/^source=\("[a-z-]+::git\+([^"#]+)"\).*/\1/p' "$directory/PKGBUILD" |
      while read -r url; do git ls-remote "$url" HEAD; done
  } | sha256sum | cut -c1-40)
  build "$name" "$key" from_here
done

# Arch's own recipes, one release number up, so Arch's next build replaces ours.
from_arch() {
  git clone -q "https://gitlab.archlinux.org/archlinux/packaging/packages/$2.git" "$1" &&
  git -C "$1" -c advice.detachedHead=false checkout -q "refs/tags/${tags[$2]}" &&
  sed -i 's/^pkgrel=.*/&.1/' "$1/PKGBUILD" &&
  { [[ -z ${pins[$2]:-} ]] || sed -i \
    -e "s|^source=.*|source=(\"$2::git+\$url.git#commit=${pins[$2]}\")|" \
    -e "s/^sha256sums=.*/sha256sums=('SKIP')/" "$1/PKGBUILD"; }
}

declare -A tags pins
while read -r name version library commit; do
  [[ -n $name && $name != "#"* ]] || continue
  if [[ $(pacman -Si "$name" | awk '$1 == "Version" { print $3; exit }') != "$version" ]]; then
    echo "== $name has moved on from $version; using Arch's own."
    continue
  fi
  tags[$name]=$version
  pins[$name]=$commit
  against=$(pacman -Si "$library" | awk '$1 == "Version" { print $3; exit }')
  build "$name" "$(printf '%s %s' "$version" "$against" | sha256sum | cut -c1-40)" from_arch
done <"$here/arch-rebuild.list"

rm -rf "${repo:?}"/*
cp "${packages[@]}" "$repo/"
repo-add -q "$repo/eshos.db.tar.gz" "$repo"/*.pkg.tar.zst
# A rebuilt package keeps its name, so forget the copy pacman cached earlier.
for package in "$repo"/*.pkg.tar.zst; do
  rm -f "${cache:?}/pkg/${package##*/}"
done
chmod -R a+rX "$repo"
echo "Repository: $(find "$repo" -name '*.pkg.tar.zst' | wc -l) packages"
