#!/usr/bin/bash
# eshOS 7.3
# - GTK apps such as Files now use the colors of your eshOS theme and change with it. Reopen an app that was already open to see the new colors.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/themed/gtk.css.tpl
put 644 /usr/share/eshos/default/themed/gtk.css.tpl <<'ESHOS_FILE'
/* The eshOS theme's colors for GTK apps. libadwaita reads the names below, and
   so does the adw-gtk3 theme for GTK 3. Written on every theme switch. */
@define-color accent_color {{ accent }};
@define-color accent_bg_color {{ accent }};
@define-color accent_fg_color {{ background }};
@define-color window_bg_color {{ background }};
@define-color window_fg_color {{ foreground }};
@define-color view_bg_color {{ background }};
@define-color view_fg_color {{ foreground }};
@define-color headerbar_bg_color {{ dark_background }};
@define-color headerbar_fg_color {{ foreground }};
@define-color headerbar_backdrop_color {{ background }};
@define-color sidebar_bg_color {{ dark_background }};
@define-color sidebar_fg_color {{ foreground }};
@define-color sidebar_backdrop_color {{ dark_background }};
@define-color secondary_sidebar_bg_color {{ dark_background }};
@define-color secondary_sidebar_fg_color {{ foreground }};
@define-color card_bg_color {{ lighter_background }};
@define-color card_fg_color {{ foreground }};
@define-color dialog_bg_color {{ lighter_background }};
@define-color dialog_fg_color {{ foreground }};
@define-color popover_bg_color {{ lighter_background }};
@define-color popover_fg_color {{ foreground }};
@define-color destructive_color {{ red }};
@define-color destructive_bg_color {{ red }};
@define-color destructive_fg_color {{ background }};
@define-color success_color {{ green }};
@define-color warning_color {{ yellow }};
@define-color error_color {{ red }};
@define-color theme_bg_color {{ background }};
@define-color theme_fg_color {{ foreground }};
@define-color theme_base_color {{ background }};
@define-color theme_text_color {{ foreground }};
@define-color theme_selected_bg_color {{ accent }};
@define-color theme_selected_fg_color {{ background }};
ESHOS_FILE

# source: desktop/bin/eshos-theme-set-gnome
put 755 /usr/share/eshos/bin/eshos-theme-set-gnome <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Apply the current theme to GNOME color mode and icon settings
# eshos:hidden=true

# gsettings needs a user DBus session. During ISO installs this command can be
# reached from arch-chroot while applying the initial eshOS theme; defer until
# the user has a real session instead of emitting dconf warnings.
if [[ -z ${DBUS_SESSION_BUS_ADDRESS:-} ]]; then
  exit 0
fi

THEME_DIR=$HOME/.local/state/eshos/current/theme
COLORS_FILE="$THEME_DIR/colors.toml"

# eshos-theme-color resolves mode from colors.toml (`mode = "light"`), a
# legacy light.mode marker beside it, or background luminance for user themes.
mode=$(eshos-theme-color --file "$COLORS_FILE" mode)

current_dconf=$(dconf dump /org/gnome/desktop/interface/ 2>/dev/null || true)
set_if_changed() {
  local key="$1" value="$2"

  [[ $'\n'$current_dconf$'\n' == *$'\n'"$key='$value'"$'\n'* ]] && return 0
  gsettings set org.gnome.desktop.interface "$key" "$value"
}

# adw-gtk3 is Adwaita for GTK 3 that takes the theme's colors.
gtk3=Adwaita
[[ -d /usr/share/themes/adw-gtk3 ]] && gtk3=adw-gtk3
if [[ $mode == "light" ]]; then
  set_if_changed color-scheme "prefer-light"
  set_if_changed gtk-theme "$gtk3"
else
  set_if_changed color-scheme "prefer-dark"
  if [[ $gtk3 == "Adwaita" ]]; then
    set_if_changed gtk-theme "Adwaita-dark"
  else
    set_if_changed gtk-theme "adw-gtk3-dark"
  fi
fi

# GTK apps take the theme's colors from the user's gtk.css, which imports the
# rendered file. The user's own rules come after it and still win.
import='@import url("../../.local/state/eshos/current/theme/gtk.css");'
# What eshOS used to ship there: a fixed mauve that would override every theme.
old3='/* Mauve in place of the blue accent. */
@define-color theme_selected_bg_color #cba6f7;
@define-color theme_selected_fg_color #1e1e2e;
*:selected { background-color: #cba6f7; color: #1e1e2e; }'
old4='/* Mauve in place of the blue accent. */
@define-color accent_color #cba6f7;
@define-color accent_bg_color #cba6f7;
@define-color accent_fg_color #1e1e2e;
:root {
  --accent-color: #cba6f7;
  --accent-bg-color: #cba6f7;
  --accent-fg-color: #1e1e2e;
}'
for version in 3.0 4.0; do
  css="${XDG_CONFIG_HOME:-$HOME/.config}/gtk-$version/gtk.css"
  mkdir -p "${css%/*}"
  content=$(cat "$css" 2>/dev/null)
  [[ $content == *"$import"* ]] && continue
  [[ $version == "3.0" ]] && old=$old3 || old=$old4
  content=${content/"$old"/}
  content=${content#$'\n'}
  # An @import has to come before any rule.
  printf '%s\n' "$import${content:+$'\n'$content}" >"$css"
done

set_if_changed icon-theme "MacOS Icons"
ESHOS_FILE

# source: desktop/skel/.config/gtk-3.0/gtk.css
put 644 /etc/skel/.config/gtk-3.0/gtk.css <<'ESHOS_FILE'
@import url("../../.local/state/eshos/current/theme/gtk.css");
ESHOS_FILE

# source: desktop/skel/.config/gtk-4.0/gtk.css
put 644 /etc/skel/.config/gtk-4.0/gtk.css <<'ESHOS_FILE'
@import url("../../.local/state/eshos/current/theme/gtk.css");
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-theme-set-gnome /usr/bin/eshos-theme-set-gnome

# adw-gtk3 is what lets GTK 3 apps take the theme's colors.
pacman -Syu --needed --noconfirm adw-gtk-theme

# Apply the colors now, for whoever is signed in. They would otherwise wait for
# the next theme change.
while read -r _ user _; do
  systemd-run --user --machine="$user@.host" --wait --collect --quiet eshos-theme-refresh ||
    echo "The theme could not be refreshed for $user; pick it again in the theme menu."
done < <(loginctl list-users --no-legend)
