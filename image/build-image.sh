#!/usr/bin/env bash
# Builds the system image the installer writes to disk: a compact btrfs
# filesystem holding a configured eshOS, compressed with zstd. Needs root.
#
#   build-image.sh <work dir> <pacman.conf>
#
# Leaves root.img.zst and image.info in the work dir.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=${here%/image}
desktop=$repo/desktop
work=$1 conf=$2
stage=$work/stage
root=$stage/@
overlay=$here/overlay
mkdir -p "$root" "$stage"/@{home,log,pkg,snapshots}
# Arch's packages by list, then everything build-repo.sh put in eshOS's own.
mapfile -t packages < <(
  grep -hvE '^\s*(#|$)' "$here/packages.txt" "$here/packages-desktop.txt" "$here/packages-apps.txt"
  awk '!/^#/ && NF { print $1 }' "$here/aur.list"
  basename -a "$here"/pkgs/*/
)

# In place before the kernel arrives, so its install hook builds the initramfs
# our way: unlock hooks and keymap.
mkdir -p "$root/etc" "$root/usr/share"
cp -r "$overlay/etc/mkinitcpio.conf.d" "$overlay/etc/mkinitcpio.d" "$root/etc/"
cp -r "$overlay/usr/share/eshos" "$root/usr/share/"
printf 'KEYMAP=us\n' >"$root/etc/vconsole.conf"

# -G and -M: neither the build machine's keyring nor its mirrors.
pacstrap -c -G -M -C "$conf" "$root" "${packages[@]}" ||
  { echo "Trying the download once more..."; sleep 30; pacstrap -c -G -M -C "$conf" "$root" "${packages[@]}"; }

rm -f "$root/etc/os-release"
cp -r "$overlay/." "$root/"
chmod 755 "$root/usr/lib/eshos/first-boot"
# The login screen: the ESH art in mauve above the prompt.
{
  printf '\n\033[35m'
  sed 's/^/    /' "$root/usr/share/eshos/logo.txt"
  printf '\033[0m\n    eshOS (\\l)\n\n'
} >"$root/etc/issue"
chmod 440 "$root/etc/sudoers.d/10-wheel"
chmod 750 "$root/etc/sudoers.d"
mkdir -p "$root/.snapshots"

# The desktop: eshOS's own files, its settings, and what a new account starts with.
share=$root/usr/share/eshos
cp -r "$desktop/applications" "$desktop/bin" "$desktop/default" "$desktop/shell" "$desktop/themes" \
  "$desktop/config" "$desktop/install" "$desktop/version" "$desktop/logo.svg" "$desktop/icon.txt" "$share/"
for command in "$share"/bin/*; do
  name=${command##*/}
  [[ ! -e $root/usr/bin/$name ]] || { echo "/usr/bin/$name already exists." >&2; exit 1; }
  ln -s "../share/eshos/bin/$name" "$root/usr/bin/$name"
done
# Pilot, built ahead by tools/build-pilot.sh.
zstd -dqf "$repo/pilot/bin/eshos-pilot.zst" -o "$root/usr/bin/eshos-pilot"
chmod 755 "$root/usr/bin/eshos-pilot"
# Omarchy's command and folder names, for themes written for it.
arch-chroot "$root" env -i PATH=/usr/bin /usr/share/eshos/bin/eshos-omarchy-compat --system
cp -r "$desktop/root/." "$root/"
systemctl --root="$root" enable eshos-alarm-wake.socket
systemctl --root="$root" --global enable eshos-alarm.service
# Text files open in the editor chosen under Setup > Default > Editor.
install -Dm644 -t "$root/usr/share/applications" "$desktop/applications/eshos-launch-editor.desktop"
cp -r "$desktop/skel/." "$root/etc/skel/"
# The keyring apps keep their sign-ins in has no password, so nothing ever asks
# for one; the encrypted disk protects it.
chmod 700 "$root/etc/skel/.local/share/keyrings"
chmod 600 "$root"/etc/skel/.local/share/keyrings/*
# The folders a new home starts with, and no others.
mkdir -p "$root/etc/skel"/{code,Documents,Downloads,Music,Pictures,Videos}
install -Dm644 -t "$root/usr/share/fonts/eshos" "$repo"/assets/fonts/*
# The system's own marks, in the menu button and the agent lists.
install -Dm644 -t "$root/usr/share/fonts/eshos" "$desktop/default/fonts/eshos/eshos.ttf"
# The icon and cursor themes, which no Arch repository packages.
for archive in "$repo"/assets/icons/*.tar.zst; do
  tar --zstd --no-same-owner -xf "$archive" -C "$root/usr/share/icons"
done
# Fall back on the icons that are installed, not on KDE's.
sed -i 's/^Inherits=.*/Inherits=Adwaita,hicolor/' "$root/usr/share/icons/MacOS Icons/index.theme"
# Folders in mauve, like the rest of the look, instead of slate blue.
find "$root/usr/share/icons/MacOS Icons/places" -name '*.svg' -exec sed -i 's/#5a6885/#cba6f7/gI' {} +
grep -qi '#cba6f7' "$root/usr/share/icons/MacOS Icons/places/scalable/folder.svg"
arch-chroot "$root" gtk-update-icon-cache -qf "/usr/share/icons/MacOS Icons"

# OpenCode Desktop's plugins, for every new account.
arch-chroot "$root" env OPENCODE_CONFIG_DIR=/etc/skel/.config/opencode bash -c 'set -eo pipefail
  for plugin in opencode-stash opencode-archive-session; do
    curl -fsSL "https://get.eshayat.com/$plugin/scripts/install.sh" | sh
  done'

arch-chroot "$root" sh -c 'gcc -O2 -shared -fPIC -x c - -o /usr/lib/nautilus/extensions-4/libeshos-progress.so $(pkg-config --cflags --libs gobject-2.0)' \
  <"$desktop/default/nautilus/eshos-progress.c"
# Open GTK apps take a new theme's colors through this GIO module.
arch-chroot "$root" sh -c 'gcc -O2 -shared -fPIC -x c - -o /usr/lib/gio/modules/libeshos-gtk-reload.so $(pkg-config --cflags --libs gio-2.0)' \
  <"$here/gtk-reload/eshos-gtk-reload.c"
arch-chroot "$root" gcc -O2 -shared -fPIC /usr/share/eshos/agent-light/caps.c -ldl -o /usr/lib/eshos/agent-light.so
# Ten tries before a locked-out password has to wait.
sed -i -E 's/^(auth +(required|\[default=die\]) +pam_faillock\.so +(preauth|authfail)).*/\1 deny=10 unlock_time=120/' \
  "$root/etc/pam.d/system-auth"
grep -q 'deny=10' "$root/etc/pam.d/system-auth"

# Snapshots of the system, at each start and before updates. @snapshots mounts
# on /.snapshots; members of wheel may list them.
install -Dm644 "$share/default/snapper/root" "$root/etc/snapper/configs/root"
sed -i 's/^SNAPPER_CONFIGS=.*/SNAPPER_CONFIGS="root"/' "$root/etc/conf.d/snapper"
grep -qx 'SNAPPER_CONFIGS="root"' "$root/etc/conf.d/snapper"

sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$root/etc/locale.gen"
arch-chroot "$root" locale-gen
echo 'LANG=en_US.UTF-8' >"$root/etc/locale.conf"

systemctl --root="$root" enable NetworkManager.service systemd-timesyncd.service ufw.service sshd.service fstrim.timer \
  eshos-first-boot.service
systemctl --root="$root" enable greetd.service bluetooth.service power-profiles-daemon.service \
  systemd-resolved.service systemd-oomd.service tailscaled.service \
  snapper-cleanup.timer snapper-boot.timer
systemctl --root="$root" mask NetworkManager-wait-online.service
systemctl --root="$root" --global enable vicinae.service eshos-confetti.service eshos-fcitx5.service eshos-sleep-lock.service bt-agent.service \
  eshos-clock-resync.timer eshos-recover-internal-monitor.service pipewire.socket pipewire-pulse.socket \
  wireplumber.service gnome-keyring-daemon.socket xdg-user-dirs.service eshos-pilot.service eshos-agent-light.service hex.service
# Setup has already asked everything systemd's own first boot would.
systemctl --root="$root" mask systemd-firstboot.service
sed -i 's/^ENABLED=.*/ENABLED=yes/' "$root/etc/ufw/ufw.conf"

echo 'Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch' >"$root/etc/pacman.d/mirrorlist"
# Keep eshOS's name when Arch's filesystem package is upgraded.
sed -i 's/^#NoUpgrade *=.*/NoUpgrade = etc\/os-release etc\/issue/' "$root/etc/pacman.conf"
grep -q '^NoUpgrade = etc/os-release' "$root/etc/pacman.conf"
# Colored output, and Pac-Man as the progress bar.
sed -i 's/^#Color$/Color\nILoveCandy/' "$root/etc/pacman.conf"
grep -qx 'ILoveCandy' "$root/etc/pacman.conf"

# New accounts start on the default theme: render it once, into the skeleton.
arch-chroot "$root" env -i HOME=/etc/skel PATH=/usr/bin ESHOS_PATH=/usr/share/eshos ESHOS_THEME_HEADLESS=1 \
  eshos-theme-set catppuccin-mocha
test -f "$root/etc/skel/.local/state/eshos/current/theme/hyprland.lua"
test -L "$root/etc/skel/.local/state/eshos/current/background"
# Yazi reads its theme from its own folder; a theme switch copies it there.
install -Dm644 "$root/etc/skel/.local/state/eshos/current/theme/yazi.toml" "$root/etc/skel/.config/yazi/theme.toml"
install -Dm644 "$root/etc/skel/.local/state/eshos/current/theme/yazi.tmTheme" "$root/etc/skel/.config/yazi/eshos.tmTheme"
test -f "$root/etc/skel/.local/state/eshos/current/theme/zed.json"

# Neovim's plugins, at the versions its lock file names, and their parsers, so
# the editor is complete from its first start.
echo "Installing Neovim's plugins..."
# arch-chroot lends the build machine's name servers only to a file that exists;
# the link to resolved's replaces it below.
touch "$root/etc/resolv.conf"
editor() { arch-chroot "$root" env -i HOME=/etc/skel PATH=/usr/bin TERM=xterm-256color nvim --headless "$@" +qa; }
cp "$root/etc/skel/.config/nvim/lazy-lock.json" "$work/lazy-lock.json"
editor "+Lazy! restore"
install -m644 "$here/neovim-tools.lua" "$root/etc/skel/.neovim-tools.lua"
mason=$root/etc/skel/.local/share/nvim/mason
tools_missing() {
  local tool
  for tool in harper-ls lua-language-server shfmt; do
    [[ -x $mason/bin/$tool ]] || return 0
  done
  return 1
}
for attempt in 1 2; do
  editor "+Lazy! load all" "+luafile /etc/skel/.neovim-tools.lua" "+lua vim.wait(20000, function() return false end)"  ||
    echo "Warning: Neovim reported an error while setting up." >&2
  tools_missing || break
done
rm "$root/etc/skel/.neovim-tools.lua"
# Neovim fetches a tool itself on its first start with a network, so a slow
# download here is no reason to fail the build.
tools_missing && echo "Warning: not every Neovim language tool was downloaded." >&2
rm -rf "$root/etc/skel/.local/share/nvim/mason/staging"
# Their launch scripts name the folder they were installed in: the user's home.
[[ ! -d $mason ]] || { grep -rIl /etc/skel "$mason" || true; } | while read -r file; do
  [[ $(head -c2 "$file") != '#!' ]] || sed -i 's|/etc/skel|$HOME|g' "$file"
done
cp "$work/lazy-lock.json" "$root/etc/skel/.config/nvim/lazy-lock.json"
test -d "$root/etc/skel/.local/share/nvim/lazy/LazyVim"
compgen -G "$root/etc/skel/.local/share/nvim/site/parser/lua.so" >/dev/null

rm -rf "$root/etc/skel/.cache" "$root/etc/skel/.local/state/nvim"
arch-chroot "$root" fc-cache -s
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"

# Rebuilt now that the boot splash and what it draws with are in place.
arch-chroot "$root" mkinitcpio -P
arch-chroot "$root" lsinitcpio /boot/initramfs-linux.img >"$work/initramfs.list"
for file in usr/bin/sway usr/bin/quickshell usr/lib/eshos-splash/ui/Logo.qml hooks/eshos-splash; do
  grep -qx "$file" "$work/initramfs.list" || { echo "The boot image is missing $file." >&2; exit 1; }
done

# Nothing two machines may share.
rm -rf "$root/etc/pacman.d/gnupg"
: >"$root/etc/machine-id"
rm -f "$root/var/lib/systemd/random-seed"

# The installer copies the kernel and initramfs to the boot partition.
mkdir -p "$root/var/lib/eshos/boot"
mv "$root"/boot/* "$root/var/lib/eshos/boot/"
test -s "$root/var/lib/eshos/boot/initramfs-linux.img"

# Logs and the package cache have subvolumes of their own.
cp -a "$root/var/log/." "$stage/@log/"
find "$root/var/log" "$root/var/cache/pacman/pkg" -mindepth 1 -delete
chmod --reference="$root/var/log" "$stage/@log"
chmod 750 "$stage/@snapshots"
chown "root:$(awk -F: '$1 == "wheel" { print $3 }' "$root/etc/group")" "$stage/@snapshots"

rm -f "$work/root.img" "$work/root.img.zst"
# Left uncompressed here: the whole image packs far smaller as one zstd stream
# than as files btrfs has already compressed piece by piece.
mkfs.btrfs -q -L eshOS --rootdir "$stage" --shrink \
  --subvol rw:@ --subvol rw:@home --subvol rw:@log --subvol rw:@pkg --subvol rw:@snapshots \
  "$work/root.img"
bytes=$(stat -c %s "$work/root.img")
# The tree is in the image now; the rest of the build needs the room.
! findmnt -rno TARGET | grep -q "^$stage/" && rm -rf --one-file-system "${stage:?}"
zstd -q -T0 -15 --long=27 -o "$work/root.img.zst" "$work/root.img"
printf 'IMAGE_BYTES=%s\n' "$bytes" >"$work/image.info"
rm -f "$work/root.img"
echo "System image: $(( bytes / 1048576 )) MiB, $(( $(stat -c %s "$work/root.img.zst") / 1048576 )) MiB compressed"
