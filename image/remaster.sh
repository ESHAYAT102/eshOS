#!/usr/bin/env bash
# Rewrites the system image inside an existing eshOS ISO with this repository's
# files, without downloading or rebuilding packages. Runs as root in a build
# machine (tools/remaster.sh).
#
#   remaster.sh <base iso or its device> <work dir> <output iso>
#
# Adding packages to the image still requires a full build. A package that only
# changed can be built beforehand and left in image/prebuilt/.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=${here%/image}
desktop=$repo/desktop overlay=$here/overlay
base=$1 work=$2 output=$3
old=$work/old stage=$work/stage medium=$work/medium
mkdir -p "$old" "$stage" "$medium"
cleanup() {
  mountpoint -q "$old" && umount -R "$old"
  mountpoint -q "$medium" && umount "$medium"
  return 0
}
trap cleanup EXIT

step() { echo "== $1 ($(date +%T))"; }

# The base may be a drive, which xorriso only reads when told it is plain data.
# Checked now, not after the slow packing.
xorriso -indev "stdio:$base" -report_el_torito plain >/dev/null 2>&1 ||
  { echo "xorriso cannot read $base." >&2; exit 1; }

step "Unpacking the system"
mount -o ro "$base" "$medium"
zstd -q -dc "$medium/eshos/root.img.zst" >"$work/root.img"
# Repack the live environment when the installer changes. Keep its ownership,
# device nodes and extended attributes by unpacking inside the build machine.
maps=()
live=$work/live
unsquashfs -cat "$medium/arch/x86_64/airootfs.sfs" usr/local/bin/eshos-install >"$work/base-installer"
if ! cmp -s "$work/base-installer" "$repo/iso/airootfs/usr/local/bin/eshos-install"; then
  step "Refreshing the live installer"
  unsquashfs -no-progress -d "$live" "$medium/arch/x86_64/airootfs.sfs" >/dev/null
  cp -a "$repo/iso/airootfs/." "$live/"
  mksquashfs "$live" "$work/airootfs.sfs" -comp zstd -Xcompression-level 15 -b 1M -noappend -no-progress
  rm -rf "${live:?}"
  (cd "$work" && sha512sum airootfs.sfs >airootfs.sha512)
  maps+=(-map "$work/airootfs.sfs" /arch/x86_64/airootfs.sfs
         -map "$work/airootfs.sha512" /arch/x86_64/airootfs.sha512)
fi
# Both syslinux and systemd-boot carry the live console palette.
palette() {
  sed -i -e 's/249,137,203/249,203,203/g' -e 's/226,180,166/226,166,166/g' \
         -e 's/175,250,247/175,247,247/g' "$1"
}
mkdir -p "$work/menus"
for file in "$medium"/boot/syslinux/*.cfg "$medium"/loader/entries/*.conf; do
  grep -q 'vt.default_red=' "$file" || continue
  name=${file##*/}
  cp "$file" "$work/menus/$name"
  chmod u+w "$work/menus/$name"
  palette "$work/menus/$name"
  maps+=(-map "$work/menus/$name" "${file#"$medium"}")
done
umount "$medium"
truncate -s +8G "$work/root.img"
mount -o loop,subvolid=5,compress=zstd "$work/root.img" "$old"
btrfs filesystem resize max "$old" >/dev/null
root=$old/@
# A mount point of its own, as pacman expects of a system.
mount --bind "$root" "$root"
share=$root/usr/share/eshos
in_root() { arch-chroot "$root" env -i PATH=/usr/bin HOME=/root "$@"; }

step "Comparing packages"
wanted=$work/wanted installed=$work/installed
{
  grep -hvE '^\s*(#|$)' "$here/packages.txt" "$here/packages-desktop.txt" "$here/packages-apps.txt"
  awk '!/^#/ && NF { print $1 }' "$here/aur.list"
  basename -a "$here"/pkgs/*/
} | sort -u >"$wanted"
in_root pacman -Qqe | sort >"$installed"
mapfile -t remove < <(comm -13 "$wanted" "$installed")
missing=()
while read -r name; do
  in_root pacman -Qq "$name" >/dev/null 2>&1 || missing+=("$name")
done <"$wanted"
(( ${#missing[@]} == 0 )) || { echo "The ISO lacks packages that only a full build can add: ${missing[*]}" >&2; exit 1; }
echo "Removing: ${remove[*]:-nothing}"

step "Applying the repository's files"
splash_before=$(cd "$share/default/splash" && find . -type f -print0 | sort -z | xargs -0 sha256sum)
if (( ${#remove[@]} )); then
  # Services the removed packages leave behind.
  systemctl --root="$root" disable docker.socket 2>/dev/null || true
  systemctl --root="$root" --global disable voxtype.service 2>/dev/null || true
  in_root pacman -Rns --noconfirm "${remove[@]}"
fi
for package in "$here"/prebuilt/*.pkg.tar.zst; do
  [[ -f $package ]] || continue
  cp "$package" "$root/var/cache/pacman/pkg/"
  in_root pacman -U --noconfirm "/var/cache/pacman/pkg/${package##*/}"
done
# The links to eshOS's commands are made again, then its folders replaced.
for link in "$root"/usr/bin/*; do
  if [[ -L $link && $(readlink "$link") == ../share/eshos/bin/* ]]; then rm -f "$link"; fi
done
for part in applications bin default shell themes config install version logo.svg icon.txt; do
  rm -rf "${share:?}/$part"
  cp -r "$desktop/$part" "$share/"
done
for command in "$share"/bin/*; do
  name=${command##*/}
  [[ ! -e $root/usr/bin/$name ]] || { echo "/usr/bin/$name already exists." >&2; exit 1; }
  ln -s "../share/eshos/bin/$name" "$root/usr/bin/$name"
done
rm -f "$root/etc/os-release"
cp -r "$overlay/." "$root/"
cp -r "$desktop/root/." "$root/"
systemctl --root="$root" enable sshd.service
install -Dm644 -t "$root/usr/share/applications" "$desktop/applications/eshos-launch-editor.desktop"
cp -r "$desktop/skel/." "$root/etc/skel/"
chmod 700 "$root/etc/skel/.local/share/keyrings"
chmod 600 "$root"/etc/skel/.local/share/keyrings/*
chmod 755 "$root/usr/lib/eshos/first-boot"
chmod 440 "$root/etc/sudoers.d/10-wheel"
chmod 750 "$root/etc/sudoers.d"
{
  printf '\n\033[35m'
  sed 's/^/    /' "$root/usr/share/eshos/logo.txt"
  printf '\033[0m\n    eshOS (\\l)\n\n'
} >"$root/etc/issue"
in_root /usr/share/eshos/bin/eshos-omarchy-compat --system
# New accounts start on the default theme, rendered from the current templates.
rm -f "$root/etc/skel/.local/state/eshos/current/theme.name"
in_root env HOME=/etc/skel ESHOS_PATH=/usr/share/eshos ESHOS_THEME_HEADLESS=1 eshos-theme-set catppuccin-mocha
install -Dm644 "$root/etc/skel/.local/state/eshos/current/theme/yazi.toml" "$root/etc/skel/.config/yazi/theme.toml"
install -Dm644 "$root/etc/skel/.local/state/eshos/current/theme/yazi.tmTheme" "$root/etc/skel/.config/yazi/eshos.tmTheme"
ln -sfn /etc/skel/.local/state/eshos/current/theme/backgrounds/Forest.jpg "$root/etc/skel/.local/state/eshos/current/background"
find "$root/usr/share/icons/MacOS Icons/places" -type f -name '*.svg' -exec sed -i 's/#5a6885/#cba6f7/gI' {} +
grep -qi '#cba6f7' "$root/usr/share/icons/MacOS Icons/places/scalable/folder.svg"
in_root gtk-update-icon-cache -qf "/usr/share/icons/MacOS Icons"
in_root fc-cache -s

splash_after=$(cd "$share/default/splash" && find . -type f -print0 | sort -z | xargs -0 sha256sum)
if [[ $splash_before != "$splash_after" ]]; then
  step "Rebuilding the boot image"
  mkdir -p "$root/boot"
  mv "$root"/var/lib/eshos/boot/* "$root/boot/"
  in_root mkinitcpio -P
  mv "$root"/boot/* "$root/var/lib/eshos/boot/"
fi

step "Tidying"
rm -rf "$root/etc/pacman.d/gnupg" "$root/etc/skel/.cache"
: >"$root/etc/machine-id"
find "$root/var/log" "$root/var/cache/pacman/pkg" -mindepth 1 -delete
test -s "$root/var/lib/eshos/boot/initramfs-linux.img"
pacman_check=$(in_root pacman -Dk 2>&1) || { echo "$pacman_check" >&2; exit 1; }

step "Packing the system"
umount "$root"
for subvolume in @ @home @log @pkg @snapshots; do
  cp -a "$old/$subvolume" "$stage/"
done
umount "$old"
rm -f "$work/root.img"
# Left uncompressed here: the whole image packs far smaller as one zstd stream
# than as files btrfs has already compressed piece by piece.
mkfs.btrfs -q -L eshOS --rootdir "$stage" --shrink \
  --subvol rw:@ --subvol rw:@home --subvol rw:@log --subvol rw:@pkg --subvol rw:@snapshots \
  "$work/root.img"
bytes=$(stat -c %s "$work/root.img")
rm -rf --one-file-system "${stage:?}"
zstd -q -T0 -15 --long=27 -o "$work/root.img.zst" "$work/root.img"
printf 'IMAGE_BYTES=%s\n' "$bytes" >"$work/image.info"
rm -f "$work/root.img"
echo "System image: $(( bytes / 1048576 )) MiB, $(( $(stat -c %s "$work/root.img.zst") / 1048576 )) MiB compressed"

step "Writing the ISO"
rm -f "$output"
xorriso -indev "stdio:$base" -outdev "$output" -boot_image any replay \
  -map "$work/root.img.zst" /eshos/root.img.zst \
  -map "$work/image.info" /eshos/image.info "${maps[@]}"
# EFI firmware reads its own copy of the entries inside the FAT boot image.
efi_lba=$(xorriso -indev "$output" -report_el_torito plain 2>/dev/null |
  awk '/El Torito boot img/ && /UEFI/ {print $NF; exit}')
[[ $efi_lba =~ ^[0-9]+$ ]]
esp="$output@@$((efi_lba * 2048))"
for file in "$work"/menus/*.conf; do
  [[ -f $file ]] || continue
  mcopy -o -i "$esp" "$file" "::/loader/entries/${file##*/}"
done
echo "Built $output ($(( $(stat -c %s "$output") / 1048576 )) MiB)"
