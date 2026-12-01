#!/usr/bin/env bash
# Builds the eshOS ISO: Arch's `releng` live system with our installer, plus the
# system image it writes to disk. Needs root; tools/build.sh runs it inside a
# virtual machine so the real one is left alone.
#
#   build.sh [--work DIR] [--out DIR] [--cache DIR]
set -euo pipefail

(( EUID == 0 )) || { echo "Needs root. Use tools/build.sh." >&2; exit 1; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=${here%/iso}
work="" out=$repo/out cache=""
while (( $# )); do
  case $1 in
    --work) work=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --cache) cache=$2; shift 2 ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
done

tools=(archiso arch-install-scripts squashfs-tools libisoburn mtools dosfstools erofs-utils btrfs-progs zstd imagemagick)
mapfile -t missing < <(pacman -T "${tools[@]}" || true)
(( ${#missing[@]} == 0 )) || pacman -S --needed --noconfirm "${missing[@]}"

[[ -n $work ]] || work=$(mktemp -d /var/tmp/eshos-build.XXXXXX)
cleanup() {
  # Never delete through a mount a failed build may have left behind.
  if findmnt -rno TARGET | grep -q "^$work/"; then
    echo "Mounts remain under $work; unmount them before removing it." >&2
  else
    rm -rf --one-file-system "${work:?}/profile" "${work:?}/image" "${work:?}/mk" "${work:?}/iso"
  fi
}
trap cleanup EXIT

profile=$work/profile
mkdir -p "$work"
cp -a /usr/share/archiso/configs/releng "$profile"

# Arch's own mirrors, whatever the build machine is set to use.
sed -i "s|^Include = /etc/pacman.d/mirrorlist|Server = ${ESHOS_MIRROR:-https://geo.mirror.pkgbuild.com}/\$repo/os/\$arch|" "$profile/pacman.conf"
sed -i '/^\[options\]/a DisableDownloadTimeout' "$profile/pacman.conf"
if grep -qiE 'omarchy|^Include' "$profile/pacman.conf"; then
  echo "The build's pacman.conf still points somewhere unexpected." >&2
  exit 1
fi
if [[ -n $cache ]]; then
  mkdir -p "$cache"
  sed -i "s|^#CacheDir *=.*|CacheDir = $cache|" "$profile/pacman.conf"
  grep -qx "CacheDir = $cache" "$profile/pacman.conf"
fi

# eshOS's own repository: the AUR packages and its own recipes. Only the image
# installs from it; the live system needs nothing there.
shared=$work/cache
[[ -z $cache ]] || shared=$(dirname "$cache")
bash "$repo/image/build-repo.sh" "$work/repo" "$shared"
cp "$profile/pacman.conf" "$work/image-pacman.conf"
# Listed first, so a package rebuilt here wins over Arch's build of it.
sed -i "/^\[core\]/i [eshos]\nSigLevel = Optional TrustAll\nServer = file://$work/repo\n" "$work/image-pacman.conf"
grep -qx '\[eshos\]' "$work/image-pacman.conf"
# pacman reads repositories as its own download user.
chmod a+x "$work"
[[ -n $cache ]] || sed -i "s|^#CacheDir *=.*|CacheDir = $shared/pkg|" "$work/image-pacman.conf"

bash "$repo/image/build-image.sh" "$work/image" "$work/image-pacman.conf"
rm -rf "${work:?}/repo"

cp -r "$here/airootfs/." "$profile/airootfs/"
install -Dm644 "$repo/image/overlay/usr/share/eshos/logo.txt" "$profile/airootfs/usr/share/eshos/logo.txt"
printf '%s\n' gum >>"$profile/packages.x86_64"

sed -i \
  -e 's/^iso_name=.*/iso_name="eshos"/' \
  -e 's/^iso_label=.*/iso_label="ESHOS_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"/' \
  -e 's/^iso_publisher=.*/iso_publisher="eshOS"/' \
  -e 's/^iso_application=.*/iso_application="eshOS installer"/' \
  -e "s/^airootfs_image_tool_options=.*/airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '15' '-b' '1M')/" \
  "$profile/profiledef.sh"
sed -i 's|^file_permissions=(|&\n  ["/usr/local/bin/eshos-install"]="0:0:755"|' "$profile/profiledef.sh"
# The first console goes straight into setup; other logins get a shell.
echo '[[ $(tty) == /dev/tty1 ]] && eshos-install' >>"$profile/airootfs/root/.zlogin"

# Catppuccin Mocha as the Linux console's sixteen colours; magenta is mauve.
colours="vt.default_red=30,243,166,249,203,203,148,205,88,243,166,249,203,203,148,205"
colours+=" vt.default_grn=30,139,227,226,166,166,226,214,91,139,227,226,166,166,226,214"
colours+=" vt.default_blu=46,168,161,175,247,247,213,244,112,168,161,175,247,247,213,244"
# copytoram=n keeps the ISO mounted, where the system image is read from.
params="copytoram=n quiet loglevel=3 $colours"

mapfile -t menus < <(grep -rlE 'Arch Linux|archisobasedir' "$profile/efiboot" "$profile/syslinux" "$profile/grub")
sed -i \
  -e 's/Arch Linux install medium/eshOS/g' \
  -e 's/Arch Linux/eshOS/g' \
  -e "s/archisobasedir=%INSTALL_DIR%/& $params/g" \
  "${menus[@]}"
sed -i 's/^timeout .*/timeout 3/' "$profile/efiboot/loader/loader.conf"

# The BIOS boot menu's background: the ESH art in mauve.
art=() line=0
while IFS= read -r text; do
  for (( column = 0; column < ${#text}; column++ )); do
    [[ ${text:column:1} == "█" ]] || continue
    x=$(( 208 + column * 4 )) y=$(( 16 + line * 8 ))
    art+=(-draw "rectangle $x,$y $(( x + 3 )),$(( y + 7 ))")
  done
  (( ++line ))
done <"$repo/image/overlay/usr/share/eshos/logo.txt"
magick -size 640x480 xc:'#1e1e2e' -fill '#cba6f7' "${art[@]}" -depth 8 "$profile/syslinux/splash.png"

mkarchiso -w "$work/mk" -o "$work/iso" "$profile"

# The image goes beside the live system, not inside it: it is already
# compressed, and the installer reads it straight off the medium.
built=$(echo "$work"/iso/eshos-*.iso)
mkdir -p "$out"
final=$out/${built##*/}
xorriso -indev "$built" -outdev "$final.part" -boot_image any replay \
  -map "$work/image/root.img.zst" /eshos/root.img.zst \
  -map "$work/image/image.info" /eshos/image.info
mv "$final.part" "$final"
rm -f "${built:?}"
[[ -z ${SUDO_UID:-} ]] || chown -R "$SUDO_UID:$SUDO_GID" "$out"
echo "Built $final ($(( $(stat -c %s "$final") / 1048576 )) MiB)"
