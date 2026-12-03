#!/usr/bin/bash
# eshOS 2.8
# - Images open in imv, a plain black viewer in a floating window. Loupe is removed, and image types still set to it now open in imv; other choices are left alone.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/hypr/apps/system.lua
put 644 /usr/share/eshos/default/hypr/apps/system.lua <<'ESHOS_FILE'
-- Floating windows.
o.window({ tag = "floating-window" }, { float = true })
o.window({ tag = "floating-window" }, { center = true })
o.window({ tag = "floating-window" }, { size = { 875, 600 } })

o.window(
  "(org.eshos.btop|org.eshos.terminal|org.eshos.bash|org.codeberg.dnkl.foot|org.gnome.NautilusPreviewer|org.gnome.Papers|eshOS|About|TUI.float)",
  {
    tag = "+floating-window",
  }
)

-- The image viewer floats over what it was opened from.
o.window("^imv$", { tag = "+floating-window" })

-- The portal only ever shows dialogs — file pickers, screen shares, permission
-- prompts — so every one of its windows belongs in the floating treatment,
-- whatever the app that asked for it titled it.
o.window("xdg-desktop-portal-gtk", { tag = "+floating-window" })
o.window({
  class = "(sublime_text|DesktopEditors|org.gnome.Nautilus)",
  title = "^(Open.*Files?|Open [F|f]older.*|Save.*Files?|Save.*As|Save|All Files|.*wants to [open|save].*|[C|c]hoose.*)",
}, { tag = "+floating-window" })

-- The About fastfetch layout needs more columns than the standard float provides.
-- This size only covers the first launch: eshos-launch-about measures the
-- rendered content, remembers the size that hugs it, and applies that as its own
-- rule before every later launch.
o.window("org.eshos.about", { float = true })
o.window("org.eshos.about", { center = true })
o.window("org.eshos.about", { size = { 920, 480 } })

-- Files' Space preview floats over the file manager, at the size it picks
-- to fit the screen.

-- Files is the file chooser other apps get through the portal (see
-- hyprland-portals.conf), and its dialogs float as the GTK ones did.


-- Omaview sizes its window to the picture or video it opens, so it floats and
-- centers without the standard float's fixed size.

-- Popped window rounding.
o.window({ tag = "pop" }, { rounding = 8 })

-- Prevent idle while open.
o.window({ tag = "noidle" }, { idle_inhibit = "always" })
ESHOS_FILE

# source: desktop/skel/.config/mimeapps.list
put 644 /etc/skel/.config/mimeapps.list <<'ESHOS_FILE'
# The apps files and links open in.
[Default Applications]
inode/directory=org.gnome.Nautilus.desktop
text/html=zen.desktop
x-scheme-handler/http=zen.desktop
x-scheme-handler/https=zen.desktop
x-scheme-handler/chrome=zen.desktop
x-scheme-handler/about=zen.desktop
x-scheme-handler/unknown=zen.desktop
application/x-extension-htm=zen.desktop
application/x-extension-html=zen.desktop
application/x-extension-shtml=zen.desktop
application/xhtml+xml=zen.desktop
application/x-extension-xhtml=zen.desktop
application/x-extension-xht=zen.desktop
image/png=imv-dir.desktop
image/jpeg=imv-dir.desktop
image/gif=imv-dir.desktop
image/webp=imv-dir.desktop
image/bmp=imv-dir.desktop
image/tiff=imv-dir.desktop
image/svg+xml=imv-dir.desktop
image/x-icon=imv-dir.desktop
image/x-tga=imv-dir.desktop
image/x-portable-pixmap=imv-dir.desktop
image/x-portable-graymap=imv-dir.desktop
image/x-portable-bitmap=imv-dir.desktop
image/x-xbitmap=imv-dir.desktop
image/x-xpixmap=imv-dir.desktop
image/heif=imv-dir.desktop
image/heic=imv-dir.desktop
image/avif=imv-dir.desktop
image/jxl=imv-dir.desktop
application/pdf=org.gnome.Papers.desktop
video/mp4=mpv.desktop
video/x-msvideo=mpv.desktop
video/x-matroska=mpv.desktop
video/x-flv=mpv.desktop
video/x-ms-wmv=mpv.desktop
video/mpeg=mpv.desktop
video/ogg=mpv.desktop
video/webm=mpv.desktop
video/quicktime=mpv.desktop
video/3gpp=mpv.desktop
video/3gpp2=mpv.desktop
video/x-ms-asf=mpv.desktop
video/x-ogm+ogg=mpv.desktop
video/x-theora+ogg=mpv.desktop
video/mp2t=mpv.desktop
video/x-m4v=mpv.desktop
application/ogg=mpv.desktop
audio/mpeg=mpv.desktop
audio/flac=mpv.desktop
audio/ogg=mpv.desktop
audio/x-wav=mpv.desktop
audio/wav=mpv.desktop
audio/mp4=mpv.desktop
audio/aac=mpv.desktop
audio/opus=mpv.desktop
audio/x-vorbis+ogg=mpv.desktop
audio/x-matroska=mpv.desktop
text/plain=eshos-launch-editor.desktop
text/english=eshos-launch-editor.desktop
text/x-makefile=eshos-launch-editor.desktop
text/x-c++hdr=eshos-launch-editor.desktop
text/x-c++src=eshos-launch-editor.desktop
text/x-chdr=eshos-launch-editor.desktop
text/x-csrc=eshos-launch-editor.desktop
text/x-java=eshos-launch-editor.desktop
text/x-moc=eshos-launch-editor.desktop
text/x-pascal=eshos-launch-editor.desktop
text/x-tcl=eshos-launch-editor.desktop
text/x-tex=eshos-launch-editor.desktop
application/x-shellscript=eshos-launch-editor.desktop
text/x-c=eshos-launch-editor.desktop
text/x-c++=eshos-launch-editor.desktop
application/xml=eshos-launch-editor.desktop
text/xml=eshos-launch-editor.desktop
text/x-lua=eshos-launch-editor.desktop
text/css=eshos-launch-editor.desktop
text/x-shellscript=eshos-launch-editor.desktop
application/json=eshos-launch-editor.desktop
application/toml=eshos-launch-editor.desktop
application/x-yaml=eshos-launch-editor.desktop
application/yaml=eshos-launch-editor.desktop
text/x-ini=eshos-launch-editor.desktop
application/x-desktop=eshos-launch-editor.desktop
text/x-systemd-unit=eshos-launch-editor.desktop
text/markdown=eshos-launch-editor.desktop
text/x-markdown=eshos-launch-editor.desktop
text/csv=eshos-launch-editor.desktop
x-scheme-handler/ente=ente.desktop
x-scheme-handler/tg=org.telegram.desktop.desktop
x-scheme-handler/t3code=t3code.desktop
ESHOS_FILE

pacman -Syu --needed --noconfirm imv

# The owner allowed this change in home folders: only image types that still
# open in Loupe, the old default, move to imv. Any other choice stays.
while IFS=: read -r user _ uid _ _ home _; do
  ((uid >= 1000 && uid < 60000)) || continue
  list=$home/.config/mimeapps.list
  [[ -f $list ]] || continue
  runuser -u "$user" -- sed -i --follow-symlinks -E \
    's|^(image/[^=]+)=org\.gnome\.Loupe\.desktop;?$|\1=imv-dir.desktop|' "$list" ||
    echo "Could not update $list; leaving it as it is."
done < <(getent passwd)

if pacman -Qq loupe >/dev/null 2>&1; then
  pacman -Rns --noconfirm loupe || echo "Loupe could not be removed; leaving it installed."
fi
