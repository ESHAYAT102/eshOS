#!/usr/bin/bash
# eshOS 5.4
# - Find Face Unlock (Glance) in the launcher to set it up or turn it off.
# - Face Unlock opens its own camera setup screen instead of restarting onboarding.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/bin/eshos-remove-security-glance
put 755 /usr/share/eshos/bin/eshos-remove-security-glance <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Turn off Glance face unlock
# eshos:requires-sudo=true

set -e

gum confirm --default=false --affirmative "Turn off" --negative "Cancel" \
  "Turn off Face Unlock for the lock screen and sudo?" || exit 130
sudo sed -i '/pam_glance\.so\|eshos\/arm-face/d' /etc/pam.d/sudo
systemctl --user disable --now glanced.service
if [[ ${1:-} != --keep-enrollment ]] && gum confirm "Also delete your stored face data?"; then
  rm -rf -- "${HOME:?}/.local/share/glance"
fi
echo "Face unlock is off."
ESHOS_FILE

# source: desktop/bin/eshos-setup-security-glance
put 755 /usr/share/eshos/bin/eshos-setup-security-glance <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Set up Glance face unlock for the lock screen and sudo
# eshos:requires-sudo=true

# The camera screen on the notch asks for the password and does the rest.
exec eshos-shell eshos.onboarding openFaceUnlock
ESHOS_FILE

# source: desktop/default/eshos/eshos-menu.jsonc
put 644 /usr/share/eshos/default/eshos/eshos-menu.jsonc <<'ESHOS_FILE'
// The eshOS menu. Add your own entries in ~/.config/eshos/extensions/eshos-menu.jsonc.
{
  "apps": {"icon":"󰀻","label":"Apps","aliases":["app","applications"],"action":"eshos-shell guilhermerisu.island apps"},
  "appearance": {"icon":"󰏘","label":"Appearance","aliases":["style"]},
  "trigger": {"icon":"󱓞","label":"Trigger"},
  "urls": {"icon":"󰌷","label":"URL Shortcuts","aliases":["url","urls","shortcut","shortcuts","bookmarks"]},
  "setup": {"icon":"","label":"Setup","aliases":["settings"]},
  "install": {"icon":"󰉉","label":"Install"},
  "remove": {"icon":"󰭌","label":"Remove","aliases":["uninstall"]},
  "update": {"icon":"","label":"Update","aliases":["restart","refresh"]},
  "learn": {"icon":"󰧑","label":"Learn"},
  "system": {"icon":"","label":"System","aliases":["power-menu"],"action":"eshos-shell guilhermerisu.island power"},
  "system.about": {"icon":"","label":"About","aliases":["about"],"action":"eshos-launch-about"},
  "system.screensaver": {"icon":"󱄄","label":"Screensaver","action":"eshos-launch-screensaver force"},
  "system.lock": {"icon":"","label":"Lock","action":"eshos-system-lock"},
  "system.suspend": {"icon":"󰒲","label":"Sleep","aliases":["suspend"],"when":"! eshos-toggle-enabled suspend-off && ! eshos-sleep-disabled","action":"systemctl suspend"},
  "system.hibernate": {"icon":"󰤁","label":"Hibernate","when":"eshos-hibernation-available && ! eshos-sleep-disabled","action":"systemctl hibernate"},
  "system.logout": {"icon":"󰍃","label":"Logout","action":"eshos-system logout"},
  "system.snapshots": {"icon":"󰁯","label":"Snapshots","when":"[[ -n $(eshos-snapshot list) ]]","provider":"snapshots"},
  "system.reboot": {"icon":"󰜉","label":"Reboot","alt":"system.firmware","action":"eshos-system reboot"},
  "system.firmware": {"icon":"󰘚","label":"Reboot to BIOS","description":"Restart into the UEFI firmware setup","when":"[[ -d /sys/firmware/efi ]]","action":"eshos-system firmware"},
  "system.shutdown": {"icon":"󰐥","label":"Shutdown","action":"eshos-system shutdown"},
  "learn.keybindings": {"icon":"","label":"Keybindings","action":"eshos-shell guilhermerisu.island show keybinds"},
  "appearance.theme": {"icon":"󰸌","label":"Theme","aliases":["theme","themes"],"action":"eshos-shell guilhermerisu.island themes"},
  "appearance.background": {"icon":"","label":"Background","aliases":["background","wallpaper"],"action":"eshos-shell guilhermerisu.island wallpapers"},
  "appearance.font": {"icon":"","label":"Font","provider":"fonts"},
  "appearance.icons": {"icon":"󰠱","label":"Icons","action":"icons=$(eshos-icons-switcher); [[ -n $icons ]] && eshos-icons-set \"$icons\""},
  "appearance.windows": {"icon":"󰖲","label":"Windows"},
  "appearance.windows.gaps-on": {"icon":"","label":"Window Gaps On","when":"eshos-hyprland-toggle-enabled window-no-gaps","action":"eshos-hyprland-window-gaps-toggle"},
  "appearance.windows.gaps-off": {"icon":"","label":"Window Gaps Off","when":"! eshos-hyprland-toggle-enabled window-no-gaps","action":"eshos-hyprland-window-gaps-toggle"},
  "appearance.windows.corners": {"icon":"󰘇","label":"Window Corners"},
  "appearance.windows.corners.theme": {"icon":"󰏘","label":"Theme Corners","checked":"[[ $(eshos-hyprland-corners) == \"theme\" ]]","action":"eshos-hyprland-corners theme"},
  "appearance.windows.corners.sharp": {"icon":"󰝣","label":"Sharp Corners","checked":"[[ $(eshos-hyprland-corners) == \"sharp\" ]]","action":"eshos-hyprland-corners sharp"},
  "appearance.windows.corners.rounded": {"icon":"󰘇","label":"Rounded Corners","checked":"[[ $(eshos-hyprland-corners) == \"rounded\" ]]","action":"eshos-hyprland-corners rounded"},
  "appearance.windows.transparency": {"icon":"󰂵","label":"Window Opacity"},
  "appearance.windows.transparency.opaque": {"icon":"󰝤","label":"Opaque Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"opaque\" ]]","action":"eshos-hyprland-window-transparency opaque"},
  "appearance.windows.transparency.transparent": {"icon":"󰝣","label":"Transparent Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"transparent\" ]]","action":"eshos-hyprland-window-transparency transparent"},
  "appearance.windows.transparency.glassy": {"icon":"󰂵","label":"Glassy Windows","checked":"[[ $(eshos-hyprland-window-transparency) == \"glassy\" ]]","action":"eshos-hyprland-window-transparency glassy"},
  "appearance.windows.one-window-ratio-on": {"icon":"","label":"1-Window Ratio On","when":"! eshos-hyprland-toggle-enabled single-window-aspect-ratio","action":"eshos-hyprland-window-single-square-aspect-toggle"},
  "appearance.windows.one-window-ratio-off": {"icon":"","label":"1-Window Ratio Off","when":"eshos-hyprland-toggle-enabled single-window-aspect-ratio","action":"eshos-hyprland-window-single-square-aspect-toggle"},
  "appearance.branding": {"icon":"","iconFont":"eshos","label":"Branding"},
  "appearance.branding.screensaver": {"icon":"󱄄","label":"Screensaver"},
  "appearance.branding.about": {"icon":"","label":"About"},
  "appearance.branding.about.text": {"icon":"","label":"Edit Text","action":"eshos-branding-about text"},
  "appearance.branding.about.image": {"icon":"","label":"Set From Image","action":"eshos-branding-about image"},
  "appearance.branding.about.default": {"icon":"","label":"Restore Default","action":"eshos-branding-about reset"},
  "appearance.branding.screensaver.text": {"icon":"","label":"Edit Text","action":"eshos-branding-screensaver text"},
  "appearance.branding.screensaver.image": {"icon":"","label":"Set From Image","action":"eshos-branding-screensaver image"},
  "appearance.branding.screensaver.default": {"icon":"","label":"Restore Default","action":"eshos-branding-screensaver reset"},
  "appearance.workspace-layout": {"icon":"󱂬","label":"Workspace Layout","title":"Default Workspace Layout"},
  "appearance.workspace-layout.dwindle": {"icon":"󱓻","label":"Tiling","checked":"[[ $(eshos-hyprland-workspace-layout-default) == \"dwindle\" ]]","action":"eshos-hyprland-workspace-layout-default dwindle"},
  "appearance.workspace-layout.scrolling": {"icon":"󰝥","label":"Scrolling","checked":"[[ $(eshos-hyprland-workspace-layout-default) == \"scrolling\" ]]","action":"eshos-hyprland-workspace-layout-default scrolling"},
  "appearance.animations-on": {"icon":"󰗘","label":"Animations On","when":"eshos-hyprland-animations-off","action":"eshos-toggle-animations"},
  "appearance.animations-off": {"icon":"󰗘","label":"Animations Off","when":"! eshos-hyprland-animations-off","action":"eshos-toggle-animations"},
  "trigger.toggle": {"icon":"󰔎","label":"Toggle","aliases":["toggle","toggles"]},
  "trigger.toggle.idle-lock-on": {"icon":"","label":"Stay Awake","when":"[[ ! -f ~/.local/state/eshos/indicators/stay-awake ]]","action":"eshos-toggle-idle"},
  "trigger.toggle.idle-lock-off": {"icon":"","label":"Allow Sleep","when":"[[ -f ~/.local/state/eshos/indicators/stay-awake ]]","action":"eshos-toggle-idle"},
  "trigger.toggle.notifications-on": {"icon":"󰂛","label":"Notifications On","when":"[[ $(eshos-shell notifications isDnd) == on ]]","action":"eshos-toggle-notification-silencing"},
  "trigger.toggle.notifications-off": {"icon":"󰂛","label":"Silence Notifications","when":"[[ $(eshos-shell notifications isDnd) != on ]]","action":"eshos-toggle-notification-silencing"},
  "trigger.toggle.nightlight-on": {"icon":"󰔎","label":"Nightlight On","when":"[[ $(eshos-toggle-nightlight --status) != *'\"enabled\":true'* ]]","action":"eshos-toggle-nightlight"},
  "trigger.toggle.nightlight-off": {"icon":"󰔎","label":"Nightlight Off","when":"[[ $(eshos-toggle-nightlight --status) == *'\"enabled\":true'* ]]","action":"eshos-toggle-nightlight"},
  "trigger.toggle.screensaver-on": {"icon":"󱄄","label":"Screensaver On","when":"eshos-toggle-enabled screensaver-off","action":"eshos-toggle-screensaver"},
  "trigger.toggle.screensaver-off": {"icon":"󱄄","label":"Screensaver Off","when":"! eshos-toggle-enabled screensaver-off","action":"eshos-toggle-screensaver"},
  "trigger.toggle.crash-capture-on": {"icon":"󱚡","label":"Crash Capture On","when":"eshos-toggle-enabled crash-capture-off","action":"eshos-toggle-crash-capture"},
  "trigger.toggle.crash-capture-off": {"icon":"󱚡","label":"Crash Capture Off","when":"! eshos-toggle-enabled crash-capture-off","action":"eshos-toggle-crash-capture"},
  "trigger.emoji": {"icon":"","label":"Emoji","aliases":["emoji","emojis"],"action":"eshos-shell guilhermerisu.island show emoji"},
  "trigger.clipboard-history": {"icon":"󰅇","label":"Clipboard History","action":"eshos-shell shell summon eshos.clipboard"},
  "trigger.reminder": {"icon":"󰢌","label":"Reminder","aliases":["reminder"]},
  "trigger.capture": {"icon":"","label":"Capture","aliases":["capture","screenshot","screenrecord","screen-record","screenrecording"]},
  "trigger.capture.screenshot": {"icon":"","label":"Screenshot","action":"eshos-capture-screenshot"},
  "trigger.capture.screenrecord.stop": {"icon":"","label":"Stop Screenrecording","when":"eshos-capture-screenrecording --status","action":"eshos-capture-screenrecording --stop-recording"},
  "trigger.capture.screenrecord": {"icon":"","label":"Screenrecord"},
  "trigger.capture.text": {"icon":"󰴑","label":"Text","action":"eshos-capture-text"},
  "trigger.capture.qr": {"icon":"󰐲","label":"QR Code","action":"eshos-capture-qr"},
  "trigger.capture.color": {"icon":"󰃉","label":"Color","action":"pkill hyprpicker || hyprpicker -a"},
  "trigger.capture.screenrecord.no-audio": {"icon":"","label":"With no audio","action":"eshos-capture-screenrecording"},
  "trigger.capture.screenrecord.desktop-audio": {"icon":"","label":"With desktop audio","action":"eshos-capture-screenrecording --with-desktop-audio"},
  "trigger.capture.screenrecord.microphone": {"icon":"","label":"With desktop + microphone audio","action":"eshos-capture-screenrecording --with-desktop-audio --with-microphone-audio"},
  "trigger.capture.screenrecord.webcam": {"icon":"","label":"With desktop + microphone audio + webcam","when":"eshos-hw-webcam","action":"eshos-capture-screenrecording-with-webcam"},
  "trigger.transcode": {"icon":"󰧸","label":"Transcode","action":"eshos-transcode"},
  "trigger.share": {"icon":"","label":"Share","aliases":["share"]},
  "trigger.hardware": {"icon":"","label":"Hardware","aliases":["hardware","hw"]},
  "trigger.tests": {"icon":"󰓅","label":"Speed Test"},
  "trigger.hardware.laptop-display-on": {"icon":"󰛧","label":"Laptop Display On","when":"eshos-hw-laptop && eshos-hyprland-toggle-enabled internal-monitor-disable","action":"eshos-hyprland-monitor-internal toggle"},
  "trigger.hardware.laptop-display-off": {"icon":"󰛧","label":"Laptop Display Off","when":"eshos-hw-laptop && ! eshos-hyprland-toggle-enabled internal-monitor-disable","action":"eshos-hyprland-monitor-internal toggle"},
  "trigger.hardware.mirror-display-on": {"icon":"󰍹","label":"Mirror Display On","when":"eshos-hw-laptop && ! eshos-hyprland-toggle-enabled internal-monitor-mirror","action":"eshos-hyprland-monitor-internal-mirror toggle"},
  "trigger.hardware.mirror-display-off": {"icon":"󰍹","label":"Mirror Display Off","when":"eshos-hw-laptop && eshos-hyprland-toggle-enabled internal-monitor-mirror","action":"eshos-hyprland-monitor-internal-mirror toggle"},
  "trigger.hardware.hybrid-gpu-on": {"icon":"","label":"Switch to dGPU","description":"Enable hybrid dedicated GPU","when":"eshos-hw-hybrid-gpu && grep -q '\"mode\": \"Integrated\"' /etc/supergfxd.conf","action":"eshos-launch-floating-terminal-with-presentation eshos-device-gpu-hybrid"},
  "trigger.hardware.hybrid-gpu-off": {"icon":"","label":"Switch to iGPU","description":"Use integrated GPU only","when":"eshos-hw-hybrid-gpu && ! grep -q '\"mode\": \"Integrated\"' /etc/supergfxd.conf","action":"eshos-launch-floating-terminal-with-presentation eshos-device-gpu-hybrid"},
  "trigger.hardware.touchpad-on": {"icon":"󰟸","label":"Enable Touchpad","when":"eshos-hw-touchpad && [[ -f ~/.local/state/eshos/toggles/hypr/touchpad-disabled-name ]]","action":"eshos-device-touchpad"},
  "trigger.hardware.touchpad-off": {"icon":"󰟸","label":"Disable Touchpad","when":"eshos-hw-touchpad && [[ ! -f ~/.local/state/eshos/toggles/hypr/touchpad-disabled-name ]]","action":"eshos-device-touchpad"},
  "trigger.hardware.touchpad-haptics": {"icon":"󰌌","label":"Touchpad Haptics"},
  "trigger.hardware.touchpad-haptics.low": {"icon":"󰌌","label":"low","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"low\" ]]","action":"dell-xps-touchpad-haptics set low"},
  "trigger.hardware.touchpad-haptics.mid": {"icon":"󰌌","label":"mid","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"mid\" ]]","action":"dell-xps-touchpad-haptics set mid"},
  "trigger.hardware.touchpad-haptics.high": {"icon":"󰌌","label":"high","when":"eshos-hw-dell-xps-haptic-touchpad && eshos-cmd-present dell-xps-touchpad-haptics","checked":"[[ \"$(dell-xps-touchpad-haptics get)\" == \"high\" ]]","action":"dell-xps-touchpad-haptics set high"},
  "trigger.hardware.touchscreen-on": {"icon":"󰆽","label":"Enable Touchscreen","when":"eshos-hw-touchscreen && [[ -f ~/.local/state/eshos/toggles/hypr/touchscreen-disabled-name ]]","action":"eshos-device-touchscreen"},
  "trigger.hardware.touchscreen-off": {"icon":"󰆽","label":"Disable Touchscreen","when":"eshos-hw-touchscreen && [[ ! -f ~/.local/state/eshos/toggles/hypr/touchscreen-disabled-name ]]","action":"eshos-device-touchscreen"},
  "trigger.reminder.set": {"icon":"󰢌","label":"Set one","aliases":["reminder-set","remind"],"action":"eshos-reminder -i"},
  "trigger.reminder.show": {"icon":"󰢌","label":"Show all","action":"eshos-reminder show"},
  "trigger.reminder.clear": {"icon":"󰢌","label":"Clear all","action":"eshos-reminder clear"},
  "trigger.share.clipboard": {"icon":"","label":"Clipboard","action":"eshos-menu-share clipboard"},
  "trigger.share.file": {"icon":"","label":"File","action":"eshos-menu-share file"},
  "trigger.share.folder": {"icon":"","label":"Folder","action":"eshos-menu-share folder"},
  "trigger.share.receive": {"icon":"󰥦","label":"Receive","action":"uwsm-app -- localsend"},
  "trigger.tests.network-speedtest": {"icon":"󰓅","label":"Network Speed Test","action":"eshos-shell shell summon eshos.speedtest"},
  "trigger.tests.disk-speedtest": {"icon":"󰋊","label":"Disk Speed Test","action":"eshos-shell shell summon eshos.disk-speedtest"},
  "setup.onboarding": {"icon":"󰒓","label":"Onboarding","aliases":["onboarding","welcome"],"action":"eshos-onboarding open"},
  "setup.settings": {"icon":"󰢻","label":"System Settings","aliases":["settings","preferences"],"action":"eshos-shell guilhermerisu.island show settings"},
  "setup.default": {"icon":"","label":"Defaults","aliases":["default","defaults"]},
  "setup.default.browser": {"icon":"","label":"Browser","title":"Default Browser"},
  "setup.default.browser.chromium": {"icon":"","label":"Chromium","checked":"[[ \"$(eshos-default-browser)\" == \"chromium\" ]]","action":"eshos-default-browser chromium"},
  "setup.default.browser.chrome": {"icon":"󰊯","label":"Chrome","checked":"[[ \"$(eshos-default-browser)\" == \"chrome\" ]]","action":"eshos-default-browser chrome"},
  "setup.default.browser.brave": {"icon":"󰖟","label":"Brave","checked":"[[ \"$(eshos-default-browser)\" == \"brave\" ]]","action":"eshos-default-browser brave"},
  "setup.default.browser.brave-origin": {"icon":"󰖟","label":"Brave Origin","checked":"[[ \"$(eshos-default-browser)\" == \"brave-origin\" ]]","action":"eshos-default-browser brave-origin"},
  "setup.default.browser.edge": {"icon":"󰇩","label":"Edge","checked":"[[ \"$(eshos-default-browser)\" == \"edge\" ]]","action":"eshos-default-browser edge"},
  "setup.default.browser.firefox": {"icon":"","label":"Firefox","checked":"[[ \"$(eshos-default-browser)\" == \"firefox\" ]]","action":"eshos-default-browser firefox"},
  "setup.default.browser.zen": {"icon":"󰖟","label":"Zen","checked":"[[ \"$(eshos-default-browser)\" == \"zen\" ]]","action":"eshos-default-browser zen"},
  "setup.default.browser.ladybird": {"icon":"󰠭","label":"Ladybird","checked":"[[ \"$(eshos-default-browser)\" == \"ladybird\" ]]","action":"eshos-default-browser ladybird"},
  "setup.default.terminal": {"icon":"","label":"Terminal","title":"Default Terminal"},
  "setup.default.terminal.alacritty": {"icon":"","label":"Alacritty","checked":"[[ \"$(eshos-default-terminal)\" == \"alacritty\" ]]","action":"eshos-default-terminal alacritty"},
  "setup.default.terminal.foot": {"icon":"","label":"Foot","checked":"[[ \"$(eshos-default-terminal)\" == \"foot\" ]]","action":"eshos-default-terminal foot"},
  "setup.default.terminal.ghostty": {"icon":"","label":"Ghostty","checked":"[[ \"$(eshos-default-terminal)\" == \"ghostty\" ]]","action":"eshos-default-terminal ghostty"},
  "setup.default.terminal.kitty": {"icon":"","label":"Kitty","checked":"[[ \"$(eshos-default-terminal)\" == \"kitty\" ]]","action":"eshos-default-terminal kitty"},
  "setup.default.editor": {"icon":"","label":"Editor","title":"Default Editor"},
  "setup.default.editor.neovim": {"icon":"","label":"Neovim","checked":"[[ \"$(eshos-default-editor)\" == \"nvim\" ]]","action":"eshos-default-editor nvim"},
  "setup.default.editor.vscode": {"icon":"","label":"VSCode","checked":"[[ \"$(eshos-default-editor)\" == \"code\" ]]","action":"eshos-default-editor code"},
  "setup.default.editor.cursor": {"icon":"","iconFont":"eshos","label":"Cursor","checked":"[[ \"$(eshos-default-editor)\" == \"cursor\" ]]","action":"eshos-default-editor cursor"},
  "setup.default.editor.zed": {"icon":"","label":"Zed","checked":"[[ \"$(eshos-default-editor)\" == \"zeditor\" ]]","action":"eshos-default-editor zed"},
  "setup.default.editor.sublime": {"icon":"","label":"Sublime Text","checked":"[[ \"$(eshos-default-editor)\" == \"subl\" ]]","action":"eshos-default-editor sublime_text"},
  "setup.default.editor.helix": {"icon":"","label":"Helix","checked":"[[ \"$(eshos-default-editor)\" == \"helix\" ]]","action":"eshos-default-editor helix"},
  "setup.default.editor.vim": {"icon":"","label":"Vim","checked":"[[ \"$(eshos-default-editor)\" == \"vim\" ]]","action":"eshos-default-editor vim"},
  "setup.default.editor.emacs": {"icon":" ","label":"Emacs","checked":"[[ \"$(eshos-default-editor)\" == \"emacs\" ]]","action":"eshos-default-editor emacs"},
  "setup.security": {"icon":"","label":"Security"},
  "setup.git": {"icon":"","label":"Git","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-git"},
  "setup.config": {"icon":"","label":"Config"},
  "setup.security.fingerprint": {"icon":"󰈷","label":"Fingerprint","when":"eshos-hw-fingerprint","action":"eshos-setup-security-fingerprint"},
  "setup.security.glance": {"icon":"󰱻","label":"Set Up Face Unlock (Glance)","aliases":["face","glance","enable face unlock"],"when":"! grep -q pam_glance /etc/pam.d/sudo","action":"eshos-setup-security-glance"},
  "setup.security.fido2": {"icon":"","label":"Fido2","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-fido2"},
  "setup.security.sshd": {"icon":"󰣀","label":"SSHD","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-sshd"},
  "setup.security.ssh-agent": {"icon":"󰣀","label":"SSH Agent","when":"! systemctl --user -q is-enabled gcr-ssh-agent.socket","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-ssh-agent"},
  "setup.security.sudoless-docker": {"icon":"󰡨","label":"Sudoless Docker","when":"eshos-sudo-docker --configured","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-sudoless-docker"},
  "setup.security.passwordless-sudo": {"icon":"󰟵","label":"Passwordless Sudo","action":"eshos-launch-floating-terminal-with-presentation eshos-sudo-passwordless"},
  "setup.security.passwordless-login": {"icon":"","label":"Passwordless Login","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-security-passwordless-login"},
  "setup.config.hyprland": {"icon":"","label":"Hyprland","action":"eshos-launch-editor \"$HOME/.config/hypr/hyprland.lua\""},
  "setup.config.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-launch-editor ~/.config/hypr/hyprsunset.conf && eshos-restart-hyprsunset"},
  "setup.config.xcompose": {"icon":"󰞅","label":"XCompose","action":"eshos-launch-editor ~/.XCompose && eshos-restart-xcompose"},
  "setup.keyboard": {"icon":"","label":"Keyboard"},
  "setup.keyboard.input-config": {"icon":"󰌌","label":"Input Configuration","description":"Edit keyboard, pointer and touchpad settings","action":"eshos-launch-editor ~/.config/hypr/input.lua"},
  "setup.keyboard.layouts": {"icon":"","label":"Keyboard Layouts","when":"test -f \"$ESHOS_PATH/default/input-methods/typing_setup.py\"","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-keyboard"},
  "setup.keyboard.input-methods": {"icon":"󰌌","label":"Input Methods","when":"test -f \"$ESHOS_PATH/default/input-methods/typing_setup.py\"","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-input"},
  "setup.keyboard.keybindings": {"icon":"","label":"Keybindings","when":"[[ -f ~/.config/hypr/bindings.lua ]]","action":"eshos-launch-editor \"$HOME/.config/hypr/bindings.lua\""},
  "setup.region": {"icon":"󰇧","label":"Region"},
  "setup.region.language": {"icon":"","label":"Language","provider":"languages"},
  "setup.region.formats": {"icon":"󰃰","label":"Formats","description":"How dates, times, numbers and units are written","action":"eshos-menu-region-formats"},
  "setup.region.timezone": {"icon":"","label":"Timezone","action":"eshos-menu-timezone"},
  "setup.network": {"icon":"󰛳","label":"Network","aliases":["network"]},
  "setup.network.dns": {"icon":"󰇖","label":"DNS","aliases":["dns"]},
  "setup.network.dns.dhcp": {"icon":"󰩟","label":"DHCP","checked":"[[ \"$(eshos-dns)\" == \"DHCP\" ]]","action":"eshos-dns DHCP"},
  "setup.network.dns.cloudflare": {"icon":"󰅟","label":"Cloudflare","when":"eshos-region-global","checked":"[[ \"$(eshos-dns)\" == \"Cloudflare\" ]]","action":"eshos-dns Cloudflare"},
  "setup.network.dns.google": {"icon":"󰊭","label":"Google","when":"eshos-region-global","checked":"[[ \"$(eshos-dns)\" == \"Google\" ]]","action":"eshos-dns Google"},
  "setup.network.dns.alidns": {"icon":"󰖟","label":"AliDNS","when":"eshos-region-cn","checked":"[[ \"$(eshos-dns)\" == \"AliDNS\" ]]","action":"eshos-dns AliDNS"},
  "setup.network.dns.custom": {"icon":"","label":"Custom","checked":"[[ \"$(eshos-dns)\" == \"Custom\" ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dns Custom'"},
  "setup.network.hostname": {"icon":"󰌢","label":"Hostname","action":"eshos-launch-floating-terminal-with-presentation eshos-setup-hostname"},
  "setup.network.qr": {"icon":"󰐲","label":"QR Code","aliases":["wifi-qr"],"when":"eshos-network-wifi-connected","action":"eshos-shell shell summon eshos.wifiqr"},
  "install.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-install"},
  "install.aur": {"icon":"󰣇","label":"AUR","action":"eshos-launch-on-notch eshos-pkg-aur-install"},
  "install.ai": {"icon":"󱚤","label":"AI"},
  "install.cli": {"icon":"","label":"CLI"},
  "install.ai.desktop": {"icon":"󰍹","label":"Desktop"},
  "install.ai.cli": {"icon":"","label":"CLI"},
  "install.development": {"icon":"󰵮","label":"Development"},
  "install.editor": {"icon":"","label":"Editor"},
  "install.style": {"icon":"","label":"Style"},
  "install.style.theme": {"icon":"󰸌","label":"Theme","action":"eshos-launch-floating-terminal-with-presentation eshos-theme-install"},
  "install.style.background": {"icon":"","label":"Background","action":"eshos-theme-bg-install"},
  "install.style.icons": {"icon":"󰠱","label":"Icons","action":"eshos-launch-floating-terminal-with-presentation eshos-icons-install"},
  "install.style.font": {"icon":"","label":"Font"},
  "install.style.font.cascadia": {"icon":"","label":"Cascadia Mono","action":"eshos-install-font 'Cascadia Mono' ttf-cascadia-mono-nerd 'CaskaydiaMono Nerd Font'"},
  "install.style.font.meslo": {"icon":"","label":"Meslo LG Mono","action":"eshos-install-font 'Meslo LG Mono' ttf-meslo-nerd 'MesloLGL Nerd Font'"},
  "install.style.font.fira": {"icon":"","label":"Fira Code","action":"eshos-install-font 'Fira Code' ttf-firacode-nerd 'FiraCode Nerd Font'"},
  "install.style.font.victor": {"icon":"","label":"Victor Code","action":"eshos-install-font 'Victor Code' ttf-victor-mono-nerd 'VictorMono Nerd Font'"},
  "install.style.font.bitstream": {"icon":"","label":"Bitstream Vera Mono","action":"eshos-install-font 'Bitstream Vera Code' ttf-bitstream-vera-mono-nerd 'BitstromWera Nerd Font'"},
  "install.style.font.iosevka": {"icon":"","label":"Iosevka","action":"eshos-install-font Iosevka ttf-iosevka-nerd 'Iosevka Nerd Font Mono'"},
  "install.browser": {"icon":"","label":"Browser"},
  "install.terminal": {"icon":"","label":"Terminal"},
  "install.gaming": {"icon":"","label":"Gaming"},
  "install.gaming.steam": {"icon":"","label":"Steam","disabled":"eshos-pkg-present steam","action":"eshos-launch-floating-terminal-with-presentation eshos-install-gaming-steam"},
  "install.gaming.heroic": {"icon":"","label":"Heroic (Epic, GOG)","disabled":"eshos-pkg-present heroic-games-launcher-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install heroic-games-launcher-bin'"},
  "install.gaming.lutris": {"icon":"","label":"Lutris","disabled":"eshos-pkg-present lutris","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install lutris'"},
  "install.gaming.retroarch": {"icon":"","label":"RetroArch","disabled":"eshos-pkg-present retroarch","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install retroarch'"},
  "install.gaming.minecraft": {"icon":"","label":"Minecraft (Prism Launcher)","disabled":"eshos-pkg-present prismlauncher","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install prismlauncher'"},
  "install.browser.chromium": {"icon":"","label":"Chromium","disabled":"eshos-pkg-present chromium","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser chromium'"},
  "install.browser.chrome": {"icon":"","label":"Chrome","disabled":"eshos-pkg-present google-chrome","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser chrome'"},
  "install.browser.edge": {"icon":"󰇩","label":"Edge","when":"eshos-hw-x86","disabled":"eshos-pkg-present microsoft-edge-stable-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser edge'"},
  "install.browser.brave": {"icon":"","label":"Brave","disabled":"eshos-pkg-present brave-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser brave'"},
  "install.browser.brave-origin": {"icon":"","label":"Brave Origin","disabled":"eshos-pkg-present brave-origin-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser brave-origin'"},
  "install.browser.firefox": {"icon":"","label":"Firefox","disabled":"eshos-pkg-present firefox","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser firefox'"},
  "install.browser.zen": {"icon":"󰖟","label":"Zen","disabled":"eshos-pkg-present zen-browser-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser zen'"},
  "install.browser.ladybird": {"icon":"󰠭","label":"Ladybird","disabled":"eshos-pkg-present ladybird-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-browser ladybird'"},
  "install.editor.vscode": {"icon":"","label":"VSCode","disabled":"eshos-pkg-present visual-studio-code-bin","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-vscode"},
  "install.editor.cursor": {"icon":"","iconFont":"eshos","label":"Cursor","when":"eshos-region-global","disabled":"eshos-pkg-present cursor-bin","action":"eshos-install-and-launch Cursor cursor-bin cursor"},
  "install.editor.zed": {"icon":"","label":"Zed","disabled":"eshos-pkg-present zed","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-zed"},
  "install.editor.sublime": {"icon":"","label":"Sublime Text","disabled":"eshos-pkg-present sublime-text-4","action":"eshos-install-and-launch 'Sublime Text' sublime-text-4 sublime_text"},
  "install.editor.helix": {"icon":"","label":"Helix","disabled":"eshos-pkg-present helix","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-helix"},
  "install.editor.vim": {"icon":"","label":"Vim","disabled":"eshos-pkg-present vim","action":"eshos-install-app Vim vim"},
  "install.editor.emacs": {"icon":" ","label":"Emacs","disabled":"eshos-pkg-present emacs-wayland","action":"eshos-launch-floating-terminal-with-presentation eshos-install-editor-emacs"},
  "install.terminal.alacritty": {"icon":"","label":"Alacritty","disabled":"eshos-pkg-present alacritty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal alacritty'"},
  "install.terminal.foot": {"icon":"","label":"Foot","disabled":"eshos-pkg-present foot","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal foot'"},
  "install.terminal.ghostty": {"icon":"","label":"Ghostty","disabled":"eshos-pkg-present ghostty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal ghostty'"},
  "install.terminal.kitty": {"icon":"","label":"Kitty","disabled":"eshos-pkg-present kitty","action":"eshos-launch-floating-terminal-with-presentation 'eshos-install-terminal kitty'"},
  "install.ai.desktop.amp": {"icon":"","iconFont":"eshos","label":"Amp Desktop","disabled":"eshos-pkg-present amp-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install amp-desktop-bin'"},
  "install.ai.desktop.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity Desktop","disabled":"eshos-pkg-present antigravity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install antigravity'"},
  "install.ai.desktop.chatgpt": {"icon":"","iconFont":"eshos","label":"ChatGPT Desktop","disabled":"eshos-pkg-present chatgpt-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install chatgpt-desktop'"},
  "install.ai.desktop.claude": {"icon":"","iconFont":"eshos","label":"Claude Desktop","disabled":"eshos-pkg-present claude-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install claude-desktop'"},
  "install.ai.desktop.grok-bot": {"icon":"","iconFont":"eshos","label":"Grok Bot","disabled":"eshos-pkg-present grok-bot-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install grok-bot-bin'"},
  "install.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","disabled":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install herdr-app-bin'"},
  "install.ai.desktop.hermes": {"icon":"","iconFont":"eshos","label":"Hermes Desktop","disabled":"eshos-pkg-present hermes-agent-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install hermes-agent-desktop-bin'"},
  "install.ai.desktop.lm-studio": {"icon":"","iconFont":"eshos","label":"LM Studio","disabled":"eshos-pkg-present lmstudio-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install lmstudio-bin'"},
  "install.ai.cli.claude": {"icon":"","iconFont":"eshos","label":"Claude Code","disabled":"eshos-pkg-present claude-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install claude-code'"},
  "install.ai.cli.codex": {"icon":"","iconFont":"eshos","label":"Codex","disabled":"eshos-pkg-present openai-codex","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install openai-codex'"},
  "install.ai.cli.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode","disabled":"eshos-pkg-present opencode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install opencode'"},
  "install.ai.cli.amp": {"icon":"","iconFont":"eshos","label":"Amp","disabled":"eshos-pkg-present ampcode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install ampcode'"},
  "install.ai.cli.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity","disabled":"eshos-pkg-present antigravity-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install antigravity-cli'"},
  "install.ai.cli.copilot": {"icon":"","label":"GitHub Copilot","disabled":"eshos-pkg-present github-copilot-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install github-copilot-cli'"},
  "install.ai.cli.crush": {"icon":"","iconFont":"eshos","label":"Crush","disabled":"eshos-pkg-present crush-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install crush-bin'"},
  "install.ai.cli.cursor": {"icon":"","iconFont":"eshos","label":"Cursor CLI","disabled":"eshos-pkg-present cursor-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install cursor-cli'"},
  "install.ai.cli.deepseek": {"icon":"","iconFont":"eshos","label":"DeepSeek Harness","disabled":"eshos-pkg-present deepseek-harness-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install deepseek-harness-bin'"},
  "install.ai.cli.devin": {"icon":"","iconFont":"eshos","label":"Devin","disabled":"eshos-pkg-present devin-cli-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install devin-cli-bin'"},
  "install.ai.cli.e3code": {"icon":"","iconFont":"eshos","label":"E3 Code","disabled":"command -v e3code || [[ -x ~/.local/bin/e3code ]]","action":"xdg-terminal-exec --app-id=org.eshos.terminal --title=eshOS -e bash -c 'eshos-show-logo; curl -fsSL https://get.eshayat.com/e3code/scripts/install.sh | sh; eshos-show-done $?'"},
  "install.ai.cli.freebuff": {"icon":"","iconFont":"eshos","label":"Freebuff","disabled":"eshos-pkg-present freebuff-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install freebuff-bin'"},
  "install.ai.cli.grok": {"icon":"","iconFont":"eshos","label":"Grok Build","disabled":"eshos-pkg-present grok-build-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install grok-build-bin'"},
  "install.ai.cli.kilo": {"icon":"","iconFont":"eshos","label":"Kilo","disabled":"eshos-pkg-present kilo-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install kilo-bin'"},
  "install.ai.cli.kimi": {"icon":"","iconFont":"eshos","label":"Kimi Code","disabled":"eshos-pkg-present kimi-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install kimi-code'"},
  "install.ai.cli.minimax": {"icon":"","iconFont":"eshos","label":"MiniMax Code","disabled":"eshos-pkg-present minimax-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install minimax-code'"},
  "install.ai.cli.muse": {"icon":"","iconFont":"eshos","label":"Muse Code","disabled":"eshos-pkg-present muse-code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install muse-code-bin'"},
  "install.ai.cli.oh-my-pi": {"icon":"","iconFont":"eshos","label":"Oh My Pi","disabled":"eshos-pkg-present oh-my-pi","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install oh-my-pi'"},
  "install.ai.cli.qwen": {"icon":"","iconFont":"eshos","label":"Qwen Code","disabled":"eshos-pkg-present qwen-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install qwen-code'"},
  "install.ai.cli.ollama": {"icon":"","iconFont":"eshos","label":"Ollama","disabled":"eshos-pkg-present ollama","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install ollama'"},
  "install.cli.cloudflare": {"icon":"󰅟","label":"Cloudflare","disabled":"eshos-pkg-present wrangler","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install wrangler'"},
  "install.cli.github": {"icon":"","label":"GitHub","disabled":"eshos-pkg-present github-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install github-cli'"},
  "install.cli.hunk": {"icon":"","label":"Hunk","disabled":"eshos-pkg-present hunk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install hunk'"},
  "install.ai.desktop.openclaw": {"icon":"","iconFont":"eshos","label":"OpenClaw","disabled":"eshos-pkg-present openclaw","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install openclaw'"},
  "install.ai.desktop.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode Desktop","disabled":"eshos-pkg-present opencode-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install opencode-desktop'"},
  "install.ai.desktop.perplexity": {"icon":"","iconFont":"eshos","label":"Perplexity","disabled":"eshos-pkg-present perplexity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install perplexity'"},
  "install.ai.desktop.t3-code": {"icon":"","iconFont":"eshos","label":"T3 Code","disabled":"eshos-pkg-present t3code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app install t3code-bin'"},
  "install.development.rails": {"icon":"󰫏","label":"Ruby on Rails","disabled":"eshos-pkg-present ruby","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install rails'"},
  "install.development.docker-dbs": {"icon":"","label":"Docker DB","action":"eshos-launch-floating-terminal-with-presentation eshos-install-docker-dbs"},
  "install.development.javascript": {"icon":"","label":"JavaScript"},
  "install.development.go": {"icon":"","label":"Go","disabled":"eshos-pkg-present go","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install go'"},
  "install.development.php": {"icon":"","label":"PHP"},
  "install.development.python": {"icon":"","label":"Python","disabled":"eshos-pkg-present python-pip","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install python'"},
  "install.development.elixir": {"icon":"","label":"Elixir"},
  "install.development.zig": {"icon":"","label":"Zig","disabled":"eshos-pkg-present zig","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install zig'"},
  "install.development.rust": {"icon":"","label":"Rust","disabled":"eshos-pkg-present rustup","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install rust'"},
  "install.development.java": {"icon":"","label":"Java","disabled":"eshos-pkg-present jdk-openjdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install java'"},
  "install.development.dotnet": {"icon":"","label":".NET","disabled":"eshos-pkg-present dotnet-sdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install dotnet'"},
  "install.development.ocaml": {"icon":"","label":"OCaml","disabled":"eshos-pkg-present opam","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install ocaml'"},
  "install.development.clojure": {"icon":"","label":"Clojure","disabled":"eshos-pkg-present clojure","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install clojure'"},
  "install.development.scala": {"icon":"","label":"Scala","disabled":"eshos-pkg-present scala-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install scala'"},
  "install.development.javascript.node": {"icon":"","label":"Node.js","disabled":"eshos-pkg-present nodejs","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install node'"},
  "install.development.javascript.bun": {"icon":"","label":"Bun","disabled":"eshos-pkg-present bun","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install bun'"},
  "install.development.javascript.deno": {"icon":"","label":"Deno","disabled":"eshos-pkg-present deno","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install deno'"},
  "install.development.php.php": {"icon":"","label":"PHP","disabled":"eshos-pkg-present php","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install php'"},
  "install.development.php.laravel": {"icon":"","label":"Laravel","disabled":"[[ -x $HOME/.config/composer/vendor/bin/laravel ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install laravel'"},
  "install.development.php.symfony": {"icon":"","label":"Symfony","disabled":"eshos-pkg-present symfony-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install symfony'"},
  "install.development.elixir.elixir": {"icon":"","label":"Elixir","disabled":"eshos-pkg-present elixir","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install elixir'"},
  "install.development.elixir.phoenix": {"icon":"","label":"Phoenix","disabled":"compgen -G \"$HOME/.mix/archives/phx_new*\"","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev install phoenix'"},
  "remove.package": {"icon":"󰣇","label":"Package","action":"eshos-launch-on-notch eshos-pkg-remove"},
  "remove.ai": {"icon":"󱚤","label":"AI","title":"Remove"},
  "remove.cli": {"icon":"","label":"CLI","title":"Remove"},
  "remove.ai.desktop": {"icon":"󰍹","label":"Desktop","title":"Remove"},
  "remove.ai.cli": {"icon":"","label":"CLI","title":"Remove"},
  "remove.development": {"icon":"󰵮","label":"Development","title":"Remove"},
  "remove.theme": {"icon":"󰸌","label":"Theme","action":"eshos-theme-remove"},
  "remove.icons": {"icon":"󰠱","label":"Icons","action":"eshos-icons-remove"},
  "remove.browser": {"icon":"","label":"Browser","title":"Remove"},
  "remove.security": {"icon":"","label":"Security","title":"Remove"},
  "remove.security.fingerprint": {"icon":"󰈷","label":"Fingerprint","when":"eshos-pkg-present fprintd","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-fingerprint"},
  "remove.security.glance": {"icon":"󰱻","label":"Turn Off Face Unlock (Glance)","aliases":["face","glance","disable face unlock"],"when":"grep -q pam_glance /etc/pam.d/sudo","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-security-glance --keep-enrollment'"},
  "remove.security.fido2": {"icon":"","label":"Fido2","when":"eshos-pkg-present pam-u2f","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-fido2"},
  "remove.security.sshd": {"icon":"󰣀","label":"SSHD","when":"systemctl is-enabled --quiet sshd","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-sshd"},
  "remove.security.sudoless-docker": {"icon":"󰡨","label":"Sudoless Docker","when":"! eshos-sudo-docker --configured","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-security-sudoless-docker"},
  "remove.ai.desktop.hermes": {"icon":"","iconFont":"eshos","label":"Hermes Desktop","when":"eshos-pkg-present hermes-agent-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove hermes-agent-desktop-bin'"},
  "remove.browser.chromium": {"icon":"","label":"Chromium","when":"eshos-pkg-present chromium","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser chromium'"},
  "remove.browser.chrome": {"icon":"","label":"Chrome","when":"eshos-pkg-present google-chrome","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser chrome'"},
  "remove.browser.edge": {"icon":"󰇩","label":"Edge","when":"eshos-pkg-present microsoft-edge-stable-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser edge'"},
  "remove.browser.brave": {"icon":"","label":"Brave","when":"eshos-pkg-present brave-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser brave'"},
  "remove.browser.brave-origin": {"icon":"","label":"Brave Origin","when":"eshos-pkg-present brave-origin-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser brave-origin'"},
  "remove.browser.firefox": {"icon":"","label":"Firefox","when":"eshos-pkg-present firefox","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser firefox'"},
  "remove.browser.zen": {"icon":"","label":"Zen","when":"eshos-pkg-present zen-browser-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser zen'"},
  "remove.browser.ladybird": {"icon":"󰠭","label":"Ladybird","when":"eshos-pkg-present ladybird-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-remove-browser ladybird'"},
  "remove.ai.desktop.amp": {"icon":"","iconFont":"eshos","label":"Amp Desktop","when":"eshos-pkg-present amp-desktop-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove amp-desktop-bin'"},
  "remove.ai.desktop.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity Desktop","when":"eshos-pkg-present antigravity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove antigravity'"},
  "remove.ai.desktop.chatgpt": {"icon":"","iconFont":"eshos","label":"ChatGPT Desktop","when":"eshos-pkg-present chatgpt-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove chatgpt-desktop'"},
  "remove.ai.desktop.claude": {"icon":"","iconFont":"eshos","label":"Claude Desktop","when":"eshos-pkg-present claude-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove claude-desktop'"},
  "remove.ai.desktop.grok-bot": {"icon":"","iconFont":"eshos","label":"Grok Bot","when":"eshos-pkg-present grok-bot-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove grok-bot-bin'"},
  "remove.ai.desktop.lm-studio": {"icon":"","iconFont":"eshos","label":"LM Studio","when":"eshos-pkg-present lmstudio-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove lmstudio-bin'"},
  "remove.ai.cli.claude": {"icon":"","iconFont":"eshos","label":"Claude Code","when":"eshos-pkg-present claude-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove claude-code'"},
  "remove.ai.cli.codex": {"icon":"","iconFont":"eshos","label":"Codex","when":"eshos-pkg-present openai-codex","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove openai-codex'"},
  "remove.ai.cli.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode","when":"eshos-pkg-present opencode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove opencode'"},
  "remove.ai.cli.amp": {"icon":"","iconFont":"eshos","label":"Amp","when":"eshos-pkg-present ampcode","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove ampcode'"},
  "remove.ai.cli.antigravity": {"icon":"","iconFont":"eshos","label":"Antigravity","when":"eshos-pkg-present antigravity-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove antigravity-cli'"},
  "remove.ai.cli.copilot": {"icon":"","label":"GitHub Copilot","when":"eshos-pkg-present github-copilot-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove github-copilot-cli'"},
  "remove.ai.cli.crush": {"icon":"","iconFont":"eshos","label":"Crush","when":"eshos-pkg-present crush-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove crush-bin'"},
  "remove.ai.cli.cursor": {"icon":"","iconFont":"eshos","label":"Cursor CLI","when":"eshos-pkg-present cursor-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove cursor-cli'"},
  "remove.ai.cli.deepseek": {"icon":"","iconFont":"eshos","label":"DeepSeek Harness","when":"eshos-pkg-present deepseek-harness-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove deepseek-harness-bin'"},
  "remove.ai.cli.devin": {"icon":"","iconFont":"eshos","label":"Devin","when":"eshos-pkg-present devin-cli-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove devin-cli-bin'"},
  "remove.ai.cli.freebuff": {"icon":"","iconFont":"eshos","label":"Freebuff","when":"eshos-pkg-present freebuff-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove freebuff-bin'"},
  "remove.ai.cli.grok": {"icon":"","iconFont":"eshos","label":"Grok Build","when":"eshos-pkg-present grok-build-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove grok-build-bin'"},
  "remove.ai.cli.kilo": {"icon":"","iconFont":"eshos","label":"Kilo","when":"eshos-pkg-present kilo-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove kilo-bin'"},
  "remove.ai.cli.kimi": {"icon":"","iconFont":"eshos","label":"Kimi Code","when":"eshos-pkg-present kimi-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove kimi-code'"},
  "remove.ai.cli.minimax": {"icon":"","iconFont":"eshos","label":"MiniMax Code","when":"eshos-pkg-present minimax-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove minimax-code'"},
  "remove.ai.cli.muse": {"icon":"","iconFont":"eshos","label":"Muse Code","when":"eshos-pkg-present muse-code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove muse-code-bin'"},
  "remove.ai.cli.oh-my-pi": {"icon":"","iconFont":"eshos","label":"Oh My Pi","when":"eshos-pkg-present oh-my-pi","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove oh-my-pi'"},
  "remove.ai.cli.qwen": {"icon":"","iconFont":"eshos","label":"Qwen Code","when":"eshos-pkg-present qwen-code","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove qwen-code'"},
  "remove.ai.cli.ollama": {"icon":"","iconFont":"eshos","label":"Ollama","when":"eshos-pkg-present ollama","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove ollama'"},
  "remove.cli.cloudflare": {"icon":"󰅟","label":"Cloudflare","when":"eshos-pkg-present wrangler","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove wrangler'"},
  "remove.cli.github": {"icon":"","label":"GitHub","when":"eshos-pkg-present github-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove github-cli'"},
  "remove.cli.hunk": {"icon":"","label":"Hunk","when":"eshos-pkg-present hunk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove hunk'"},
  "remove.ai.desktop.openclaw": {"icon":"","iconFont":"eshos","label":"OpenClaw","when":"eshos-pkg-present openclaw","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove openclaw'"},
  "remove.ai.desktop.opencode": {"icon":"","iconFont":"eshos","label":"OpenCode Desktop","when":"eshos-pkg-present opencode-desktop","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove opencode-desktop'"},
  "remove.ai.desktop.perplexity": {"icon":"","iconFont":"eshos","label":"Perplexity","when":"eshos-pkg-present perplexity","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove perplexity'"},
  "remove.ai.desktop.t3-code": {"icon":"","iconFont":"eshos","label":"T3 Code","when":"eshos-pkg-present t3code-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove t3code-bin'"},
  "remove.development.rails": {"icon":"󰫏","label":"Ruby on Rails","when":"eshos-pkg-present ruby","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove rails'"},
  "remove.development.javascript": {"icon":"","label":"JavaScript","title":"Remove"},
  "remove.development.go": {"icon":"","label":"Go","when":"eshos-pkg-present go","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove go'"},
  "remove.development.php": {"icon":"","label":"PHP","title":"Remove"},
  "remove.development.python": {"icon":"","label":"Python","when":"eshos-pkg-present python-pip","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove python'"},
  "remove.development.elixir": {"icon":"","label":"Elixir","title":"Remove"},
  "remove.development.zig": {"icon":"","label":"Zig","when":"eshos-pkg-present zig","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove zig'"},
  "remove.development.rust": {"icon":"","label":"Rust","when":"eshos-pkg-present rustup","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove rust'"},
  "remove.development.java": {"icon":"","label":"Java","when":"eshos-pkg-present jdk-openjdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove java'"},
  "remove.development.dotnet": {"icon":"","label":".NET","when":"eshos-pkg-present dotnet-sdk","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove dotnet'"},
  "remove.development.ocaml": {"icon":"","label":"OCaml","when":"eshos-pkg-present opam","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove ocaml'"},
  "remove.development.clojure": {"icon":"","label":"Clojure","when":"eshos-pkg-present clojure","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove clojure'"},
  "remove.development.scala": {"icon":"","label":"Scala","when":"eshos-pkg-present scala-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove scala'"},
  "remove.development.javascript.node": {"icon":"","label":"Node.js","when":"eshos-pkg-present nodejs","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove node'"},
  "remove.development.javascript.bun": {"icon":"","label":"Bun","when":"eshos-pkg-present bun","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove bun'"},
  "remove.development.javascript.deno": {"icon":"","label":"Deno","when":"eshos-pkg-present deno","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove deno'"},
  "remove.development.php.php": {"icon":"","label":"PHP","when":"eshos-pkg-present php","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove php'"},
  "remove.development.php.laravel": {"icon":"","label":"Laravel","when":"[[ -x $HOME/.config/composer/vendor/bin/laravel ]]","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove laravel'"},
  "remove.development.php.symfony": {"icon":"","label":"Symfony","when":"eshos-pkg-present symfony-cli","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove symfony'"},
  "remove.development.elixir.elixir": {"icon":"","label":"Elixir","when":"eshos-pkg-present elixir","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove elixir'"},
  "remove.development.elixir.phoenix": {"icon":"","label":"Phoenix","when":"compgen -G \"$HOME/.mix/archives/phx_new*\"","action":"eshos-launch-floating-terminal-with-presentation 'eshos-dev remove phoenix'"},
  "update.eshos": {"icon":"","iconFont":"eshos","label":"System","action":"eshos-launch-floating-terminal-with-presentation eshos-update"},
  "update.kernel": {"icon":"","label":"Kernel","when":"(( $(eshos-kernel list | wc -l) > 1 ))","provider":"kernels"},
  "update.config": {"icon":"","label":"Config","title":"Reset to default"},
  "update.themes": {"icon":"󰸌","label":"Extra Themes","when":"eshos-theme-extras","action":"eshos-launch-floating-terminal-with-presentation eshos-theme-update"},
  "update.icons": {"icon":"󰠱","label":"Extra Icons","when":"eshos-icons-extras","action":"eshos-launch-floating-terminal-with-presentation eshos-icons-update"},
  "update.process": {"icon":"","label":"Process","title":"Restart"},
  "update.hardware": {"icon":"󰇅","label":"Hardware","title":"Restart"},
  "update.firmware": {"icon":"","label":"Firmware","action":"eshos-launch-floating-terminal-with-presentation eshos-update-firmware"},
  "update.password": {"icon":"","label":"Password","action":"eshos-launch-floating-terminal-with-presentation 'eshos-drive-password --login'"},
  "update.time": {"icon":"","label":"Time","action":"eshos-launch-floating-terminal-with-presentation eshos-update-time"},
  "update.process.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-restart-hyprsunset"},
  "update.process.shell": {"icon":"󰍜","label":"Shell","action":"eshos-restart-shell"},
  "update.config.hyprland": {"icon":"","label":"Hyprland","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-hyprland"},
  "update.config.hyprsunset": {"icon":"","label":"Hyprsunset","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-hyprsunset"},
  "update.config.tmux": {"icon":"","label":"Tmux","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-tmux"},
  "update.config.shell": {"icon":"󰍜","label":"Shell","action":"eshos-launch-floating-terminal-with-presentation eshos-refresh-shell"},
  "update.hardware.audio": {"icon":"","label":"Audio","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-audio"},
  "update.hardware.wifi": {"icon":"󱚾","label":"Wi-Fi","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-wifi"},
  "update.hardware.bluetooth": {"icon":"󰂯","label":"Bluetooth","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-bluetooth"},
  "update.hardware.trackpad": {"icon":"󰟸","label":"Trackpad","action":"eshos-launch-floating-terminal-with-presentation eshos-restart-trackpad"},
  "remove.security.ssh-agent": {"icon":"󰣀","label":"SSH Agent","when":"systemctl --user -q is-enabled gcr-ssh-agent.socket","action":"eshos-launch-floating-terminal-with-presentation eshos-remove-service-ssh-agent"},
  "trigger.tailscale": {"icon":"󰌷","label":"Tailscale","aliases":["tailscale","tailnet","devices","vpn"],"action":"eshos-shell guilhermerisu.island show tailscale"},
  "remove.ai.desktop.herdr": {"icon":"","label":"Herdr Desktop","when":"eshos-pkg-present herdr-app-bin","action":"eshos-launch-floating-terminal-with-presentation 'eshos-app remove herdr-app-bin'"},
  "urls.add": {"icon":"+","label":"Add shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut add'"},
  "urls.remove": {"icon":"-","label":"Remove shortcut","action":"eshos-launch-floating-terminal-with-presentation 'eshos-url-shortcut remove'"},
  "urls.edit": {"icon":"󰄟","label":"Edit shortcuts file","action":"eshos-launch-editor ~/.config/eshos/url-shortcuts.json"}
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."
import "../terminal/TerminalLogic.js" as TerminalLogic
import "OnboardingLogic.js" as Logic

// First-login setup on the island: one step at a time, in a card, with Skip on
// every step. Closed early, a pill shows how far it got and reopens it. The
// work itself (checks, sign-ins, the update, the face scan) is done by
// `eshos-onboarding`.
Addon {
  id: onboarding

  views: [
    { name: "onboarding", width: 640, padding: 24, component: onboardingView },
    { name: "face-unlock", width: 540, padding: 24, component: faceUnlockView }
  ]
  pill: Component { OnboardingPill { setup: onboarding } }
  ongoing: started && !finished && host.view !== "onboarding"
  pillWidth: 280
  readonly property bool revealIsland: true
  function pillClicked() { host.view = "onboarding" }

  // ---------- where setup is ----------

  property bool started: false      // shown at least once since login
  property bool finished: false
  property int index: 0
  readonly property var step: Logic.STEPS[index]
  readonly property string currentId: step.id
  // id -> "done" | "skipped"
  property var results: ({})
  // id -> what `eshos-onboarding checks` found
  property var info: ({})

  function isDone(id) { return results[id] === "done" || !!(info[id] && info[id].done) }
  function mark(id, result) {
    var next = Object.assign({}, results)
    next[id] = result
    results = next
    save()
  }
  function note(id, found) {
    if (id === "apps") found = Object.assign({ failed: appsFailed }, found)
    var next = Object.assign({}, info)
    next[id] = found
    info = next
    if (found.done && results[id] !== "done") {
      mark(id, "done")
      if (id === currentId && id === "zapfast") reopen()
    }
  }

  function save() {
    Quickshell.execDetached(["eshos-onboarding", "state",
      JSON.stringify({ index: index, results: results, finished: finished })])
  }

  function goTo(i) {
    if (i === index) return
    cancel()
    passwordError = ""
    index = i
    save()
    checkCurrent()
  }
  function forward() {
    if (currentId !== "welcome" && !isDone(currentId) && results[currentId] === undefined) mark(currentId, "skipped")
    goTo(Logic.neighbour(index, 1, info, results))
  }
  function skip() {
    if (!isDone(currentId)) mark(currentId, "skipped")
    goTo(Logic.neighbour(index, 1, info, results))
  }
  function back() { goTo(Logic.neighbour(index, -1, info, results)) }

  function openAt(id) {
    started = true
    if (finished) { finished = false; if (!id) index = 0 }
    var i = id ? Logic.indexOf(id) : -1
    if (i >= 0) goTo(i)
    host.view = "onboarding"
    checkAll()
  }
  function finish() {
    cancel()
    finished = true
    password = ""
    if (host.view === "onboarding") host.view = "rest"
    save()
  }
  function collapse() { if (host.view === "onboarding") host.view = "rest" }
  function closeFaceUnlock() {
    if (host.view === "face-unlock") host.view = "rest"
  }
  function reopen() { if (!finished && started && host.view === "rest") host.view = "onboarding" }

  // ---------- startup and checks ----------

  Process {
    id: loader
    command: ["eshos-onboarding", "state"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var state = {}
        try { state = JSON.parse(text) } catch (e) {}
        onboarding.finished = !!state.finished
        onboarding.index = Math.max(0, Math.min(Logic.STEPS.length - 1, state.index || 0))
        onboarding.results = state.results || {}
        if (!onboarding.finished) firstShow.start()
      }
    }
  }
  // Once the desktop has appeared.
  Timer { id: firstShow; interval: 2500; onTriggered: if (!onboarding.started) onboarding.openAt("") }

  function checkAll() { if (!allChecks.running) allChecks.running = true }
  Process {
    id: allChecks
    command: ["eshos-onboarding", "checks"]
    stdout: StdioCollector {
      onStreamFinished: {
        var found
        try { found = JSON.parse(text) } catch (e) { return }
        for (var id in found) onboarding.note(id, found[id])
      }
    }
  }
  function checkCurrent() {
    if (oneCheck.running || ["welcome", "shortcuts", "done"].indexOf(currentId) !== -1) return
    oneCheck.command = ["eshos-onboarding", "check", currentId]
    oneCheck.running = true
  }
  Process {
    id: oneCheck
    stdout: StdioCollector {
      onStreamFinished: {
        var found
        try { found = JSON.parse(text) } catch (e) { return }
        onboarding.note(found.step, found)
      }
    }
  }
  // A cable plugged in, a sign-in finished in the browser, a phone linked.
  Timer {
    interval: 3000
    repeat: true
    running: onboarding.started && !onboarding.finished && ["internet", "tailscale", "claude", "codex", "github", "zapfast"]
      .indexOf(onboarding.currentId) !== -1 && !onboarding.isDone(onboarding.currentId)
    onTriggered: onboarding.checkCurrent()
  }

  // ---------- the password, kept in memory until setup ends ----------

  property string password: ""
  property string passwordError: ""
  property var afterPassword: null
  property string typedPassword: ""
  readonly property bool verifying: verifier.running
  // Runs `then` once a password is known, asking Linux whether it is right.
  function withPassword(typed, then) {
    if (password) { then(); return }
    if (!typed || verifier.running) return
    passwordError = ""
    typedPassword = typed
    afterPassword = then
    verifier.running = true
  }
  Process {
    id: verifier
    command: ["eshos-onboarding", "password"]
    stdinEnabled: true
    onStarted: write(onboarding.typedPassword + "\n")
    onExited: function(code) {
      var then = onboarding.afterPassword
      onboarding.afterPassword = null
      if (code === 0) {
        onboarding.password = onboarding.typedPassword
        if (then) then()
      } else onboarding.passwordError = "That is not your password."
      onboarding.typedPassword = ""
    }
  }

  // ---------- the running task ----------

  property string taskStep: ""
  property string taskState: ""     // "" | "running" | "done" | "error"
  property string taskMessage: ""
  property string taskUrl: ""
  property string taskCode: ""
  property string taskQr: ""
  property bool taskPaste: false
  property var face: null           // the scan's latest progress
  property var pending: null
  property string taskInput: ""

  function runTask(stepId, args, input) {
    pending = { step: stepId, args: args, input: input }
    if (task.running) task.running = false
    else startPending()
  }
  function startPending() {
    var next = pending
    if (!next) return
    pending = null
    taskStep = next.step
    taskState = "running"
    taskMessage = ""
    taskUrl = ""
    taskCode = ""
    taskQr = ""
    taskPaste = false
    face = null
    taskInput = next.input || ""
    task.command = ["eshos-onboarding"].concat(next.args)
    task.running = true
  }
  function answer(text) { if (task.running) task.write(text + "\n") }
  function cancel() {
    pending = null
    if (task.running) { taskState = ""; task.running = false }
    taskStep = ""
    taskState = ""
    face = null
  }

  function take(line) {
    var event
    try { event = JSON.parse(line) } catch (e) { return }
    if (event.event === "progress") face = event
    else if (event.event === "url") {
      taskUrl = event.url
      taskQr = event.qr || ""
      // These open the browser by themselves: get out of its way.
      if (taskStep === "claude" || taskStep === "codex") collapse()
    } else if (event.event === "code") taskCode = event.code
    else if (event.event === "paste") taskPaste = true
    else if (event.event === "opened") collapse()
    else if (event.event === "done") {
      taskState = "done"
      if (taskStep === "face-unlock") return
      mark(taskStep, "done")
      reopen()
      checkCurrent()
    } else if (event.event === "error") {
      taskState = "error"
      taskMessage = event.message || "That did not work."
      reopen()
    }
  }

  Process {
    id: task
    stdinEnabled: true
    onStarted: if (onboarding.taskInput) { write(onboarding.taskInput + "\n"); onboarding.taskInput = "" }
    stdout: SplitParser { onRead: function(line) { onboarding.take(line) } }
    onExited: function(code) {
      if (onboarding.pending) { Qt.callLater(onboarding.startPending); return }
      // ZapFast is only opened here; the checks see it being linked.
      if (onboarding.taskState === "running" && onboarding.taskStep !== "zapfast") {
        onboarding.taskState = "error"
        onboarding.taskMessage = "It stopped before finishing."
      }
    }
  }

  // ---------- chosen apps, which install while the next steps go on ----------

  property string appsState: ""     // "" | "running" | "done" | "error"
  property string appsMessage: ""
  property var appsChosen: []       // the ids being installed
  property var appsStatus: ({})     // id -> "installing" | "done" | "failed"
  property var appsFailed: []
  readonly property int appsFinished: appsChosen.filter(function(id) {
    return appsStatus[id] === "done" || appsStatus[id] === "failed"
  }).length

  function installApps(ids) {
    if (appsInstaller.running) return
    appsChosen = ids
    appsStatus = {}
    appsFailed = []
    appsState = "running"
    appsMessage = ""
    note("apps", Object.assign({}, info.apps, { selected: ids, done: false, failed: [] }))
    appsInstaller.command = ["eshos-onboarding", "apps"].concat(ids)
    appsInstaller.running = true
  }
  Process {
    id: appsInstaller
    stdinEnabled: true
    onStarted: write(onboarding.password + "\n")
    stdout: SplitParser {
      onRead: function(line) {
        var event
        try { event = JSON.parse(line) } catch (e) { return }
        if (event.event === "app") {
          var next = Object.assign({}, onboarding.appsStatus)
          next[event.id] = event.state
          onboarding.appsStatus = next
        } else if (event.event === "done") {
          onboarding.appsState = "done"
          onboarding.mark("apps", "done")
          onboarding.checkAll()
        } else if (event.event === "error") {
          onboarding.appsState = "error"
          onboarding.appsFailed = event.failed || []
          onboarding.appsMessage = event.message
          onboarding.checkAll()
        }
      }
    }
    onExited: function() {
      if (onboarding.appsState === "running") { onboarding.appsState = "error"; onboarding.appsMessage = "The installation stopped before finishing." }
    }
  }

  // ---------- the update, which carries on while the next steps go on ----------

  property string updateState: ""   // "" | "running" | "done" | "error"
  property string updateMessage: ""
  property var updateLines: []
  readonly property var updateNow: TerminalLogic.progressOf(updateLines)

  function update() {
    if (updater.running) return
    updateState = "running"
    updateMessage = ""
    updateLines = []
    updater.running = true
  }
  Process {
    id: updater
    command: ["eshos-onboarding", "update"]
    stdinEnabled: true
    onStarted: write(onboarding.password + "\n")
    stdout: SplitParser {
      onRead: function(line) {
        var event
        try { event = JSON.parse(line) } catch (e) { return }
        if (event.event === "line") onboarding.updateLines = onboarding.updateLines.concat(TerminalLogic.cleanLog(event.text)).slice(-120)
        else if (event.event === "done") {
          onboarding.updateState = "done"
          onboarding.mark("update", "done")
          onboarding.note("update", { done: true, reboot: !!event.reboot })
        } else if (event.event === "error") {
          onboarding.updateState = "error"
          onboarding.updateMessage = event.message
        }
      }
    }
    onExited: function() {
      if (onboarding.updateState === "running") { onboarding.updateState = "error"; onboarding.updateMessage = "The update stopped before finishing." }
    }
  }

  // ---------- shortcuts, noticed by what they do ----------

  // id -> true once pressed
  property var pressed: ({})
  function hit(id) {
    var next = Object.assign({}, pressed)
    next[id] = true
    pressed = next
    if (next.menu && next.apps && next.terminal && next.screenshot) mark("shortcuts", "done")
  }
  readonly property bool trying: started && !finished && currentId === "shortcuts"
  Connections {
    target: Hyprland
    enabled: onboarding.trying
    function onRawEvent(event) {
      var name = String(event.name || ""), data = String(event.data || "")
      if (name === "openwindow" && /ghostty/i.test(data)) { onboarding.hit("terminal"); onboarding.collapse(); comeBack.restart() }
      else if (name === "openlayer" && data === "vicinae") { onboarding.hit("apps"); onboarding.collapse() }
      else if (name === "openlayer" && data === "omasnap") { onboarding.hit("screenshot"); onboarding.collapse() }
      else if (name === "closelayer" && (data === "vicinae" || data === "omasnap")) comeBack.restart()
    }
  }
  Timer { id: comeBack; interval: 2200; onTriggered: onboarding.reopen() }

  // A password prompt takes the island over for a moment, and the menu does
  // when its shortcut is tried: come back when it lets go.
  property string lastView: "rest"
  property bool interrupted: false
  Connections {
    target: onboarding.host
    function onViewChanged() {
      var view = onboarding.host.view
      if (onboarding.lastView === "face-unlock" && view !== "face-unlock" && onboarding.taskStep === "face-unlock")
        onboarding.cancel()
      if (onboarding.trying && view === "menu") { onboarding.hit("menu"); onboarding.interrupted = true }
      else if (onboarding.lastView === "onboarding" && view === "polkit") onboarding.interrupted = true
      else if (view === "rest" && onboarding.interrupted) { onboarding.interrupted = false; comeBack.interval = 600; comeBack.restart() }
      onboarding.lastView = view
    }
  }

  IpcHandler {
    target: "eshos.onboarding"
    function open(step: string): string { onboarding.openAt(step); return "ok" }
    function openFaceUnlock(): string { onboarding.host.view = "face-unlock"; return "ok" }
    function finish(): void { onboarding.finish() }
    function status(): string {
      return JSON.stringify({ step: onboarding.currentId, finished: onboarding.finished, started: onboarding.started,
        view: onboarding.host.view, results: onboarding.results })
    }
  }

  Component {
    id: onboardingView
    OnboardingView {
      host: onboarding.host
      setup: onboarding
      active: onboarding.host.view === "onboarding"
    }
  }
  Component {
    id: faceUnlockView
    OnboardingView {
      host: onboarding.host
      setup: onboarding
      standaloneFace: true
      active: onboarding.host.view === "face-unlock"
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/OnboardingView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Window
import Quickshell
import "../../components"
import "../terminal"
import "OnboardingLogic.js" as Logic
import "steps"

// The setup card: progress dots, the step's icon, title and one line, the
// step's own controls, and Back, Skip and the main button.
//
// A step's controls (steps/*.qml) say what the main button reads (`primary`),
// whether it can be pressed (`ready`), what it does (`activate()`), and take
// the keyboard when they have a field for it (`takeFocus()`).
Item {
  id: view
  required property var host
  required property var setup
  property bool active: false
  property bool standaloneFace: false
  readonly property var theme: host.theme
  // Every screen has a copy of this view; only the shown one takes the keys.
  readonly property bool onScreen: active && Screen.name === host.outputName
  readonly property var step: standaloneFace ? Logic.STEPS[Logic.indexOf("face")] : setup.step
  readonly property var body: loader.item
  readonly property bool first: !standaloneFace && step.id === "welcome"
  readonly property bool last: !standaloneFace && step.id === "done"
  readonly property bool settled: standaloneFace ? !!body && body.done : !last && !first && setup.isDone(step.id)

  implicitHeight: column.implicitHeight

  function takeFocus() {
    if (!onScreen) return
    if (!body || !body.takeFocus()) keys.forceActiveFocus()
  }
  function primaryPressed() { if (body && body.ready) body.activate() }
  function close() {
    if (standaloneFace) setup.closeFaceUnlock()
    else setup.collapse()
  }
  onOnScreenChanged: focusLater.restart()
  Component.onCompleted: focusLater.restart()
  Connections {
    target: view.setup
    function onIndexChanged() { focusLater.restart() }
    function onTaskStateChanged() { focusLater.restart() }
    function onTaskPasteChanged() { focusLater.restart() }
    function onPasswordChanged() { focusLater.restart() }
  }
  // The island takes the keyboard a moment after the view opens.
  Timer { id: focusLater; interval: 150; onTriggered: view.takeFocus() }

  Item {
    id: keys
    focus: true
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { view.primaryPressed(); event.accepted = true }
      else if (event.key === Qt.Key_Escape) { view.close(); event.accepted = true }
      else if (view.body && view.body.key) event.accepted = view.body.key(event)
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: 18

    Item {
      width: parent.width
      height: 20
      Row {
        anchors.centerIn: parent
        visible: !view.standaloneFace
        spacing: 6
        Repeater {
          model: Logic.STEPS.length
          delegate: Rectangle {
            required property int index
            readonly property bool current: index === view.setup.index
            width: current ? 18 : 6
            height: 6
            radius: 3
            color: current ? view.theme.accent
              : view.setup.isDone(Logic.STEPS[index].id) ? view.theme.accentFill("ring") : view.theme.fill("stronger")
            Behavior on width { MotionAnimation { theme: view.theme; pace: "standard" } }
          }
        }
      }
      Rectangle {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 24; height: 24; radius: 12
        color: closeMouse.containsMouse ? view.theme.fill("stronger") : view.theme.fill("raised")
        Text { anchors.centerIn: parent; text: "×"; color: view.theme.text; font.pixelSize: 15; font.weight: Font.Bold }
        MouseArea {
          id: closeMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: view.close()
        }
      }
    }

    Rectangle {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: !view.first && !(view.body && view.body.ownsPicture === true)
      width: 64; height: 64; radius: 32
      readonly property color good: view.theme.system.green
      color: view.settled ? Qt.rgba(good.r, good.g, good.b, 0.18) : view.theme.accentFill("soft")
      Text {
        anchors.centerIn: parent
        text: view.settled ? "󰄬" : view.step.glyph
        color: view.settled ? view.theme.system.green : view.theme.accent
        font.family: view.theme.fontFamily
        font.pixelSize: view.theme.px(28)
      }
    }
    // The ESH wordmark the boot splash draws, in the accent colour.
    Loader {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: view.first
      active: view.first
      width: 196
      height: 98
      source: "file://" + (Quickshell.env("ESHOS_PATH") || "/usr/share/eshos") + "/default/splash/ui/Logo.qml"
      onLoaded: item.color = Qt.binding(function() { return view.theme.accent })
    }

    Column {
      width: parent.width
      spacing: 6
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: view.step.title
        color: view.theme.text
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.title1
        font.weight: Font.DemiBold
      }
      Text {
        width: parent.width
        visible: text !== ""
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: view.step.line
        color: view.theme.muted
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body
      }
    }

    Loader {
      id: loader
      width: parent.width
      source: {
        var id = view.step.id
        var file = id === "welcome" ? "WelcomeStep" : id === "face" ? "FaceStep" : id === "internet" ? "WifiStep"
          : id === "apps" ? "AppsStep" : id === "update" ? "UpdateStep" : id === "tailscale" ? "TailscaleStep" : id === "shortcuts" ? "ShortcutsStep"
          : id === "done" ? "DoneStep" : "SigninStep"
        return Qt.resolvedUrl("steps/" + file + ".qml")
      }
      onLoaded: {
        item.view_ = view
        focusLater.restart()
      }
    }

    Item {
      width: parent.width
      height: 32
      PanelButton {
        anchors.left: parent.left
        theme: view.theme
        visible: !view.standaloneFace && !view.first
        label: "Back"
        onClicked: view.setup.back()
      }
      Row {
        anchors.right: parent.right
        spacing: 8
        PanelButton {
          theme: view.theme
          visible: !view.standaloneFace && !view.first && !view.last && !view.settled
          label: "Skip"
          onClicked: view.setup.skip()
        }
        PanelButton {
          theme: view.theme
          primary: true
          enabled: !!view.body && view.body.ready
          label: view.body ? view.body.primary : "Continue"
          onClicked: view.primaryPressed()
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/steps/FaceStep.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/steps/FaceStep.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell

// The face scan: the login password (face data is encrypted with it), then the
// camera as Glance shows it (FaceRing), with what to do next under it.
Step {
  id: step
  readonly property bool standalone: !!view_ && view_.standaloneFace
  readonly property bool mine: !!setup && setup.taskStep === (standalone ? "face-unlock" : "face")
  readonly property bool scanning: mine && setup.taskState === "running"
  readonly property bool done: !!setup && (standalone ? mine && setup.taskState === "done" : setup.isDone("face"))
  readonly property var scan: setup ? setup.face : null
  readonly property bool needsPassword: !!setup && (standalone || !setup.password) && !done && !scanning

  // Every pose is in; the face data is being saved, or has been.
  readonly property bool captured: mine && !!scan && scan.pose === "done"
  ownsPicture: scanning || (!standalone && captured && setup.taskState === "done")
  primary: scanning ? (captured ? "Saving…" : "Scanning…") : done ? (standalone ? "Done" : "Continue")
    : mine && setup.taskState === "error" ? "Try again" : "Scan my face"
  ready: !scanning && (done || (!!setup && ((!standalone && !!setup.password) || password.text !== "") && !setup.verifying))
  function activate() {
    if (!ready) return
    if (standalone) {
      if (done) setup.closeFaceUnlock()
      else {
        setup.runTask("face-unlock", ["face"], password.text)
        password.clear()
      }
      return
    }
    setup.withPassword(password.text, function() { setup.runTask("face", ["face"], setup.password) })
  }
  function takeFocus() { if (!needsPassword) return false; password.take(); return true }

  Field {
    id: password
    view_: step.view_
    visible: step.needsPassword
    secret: true
    placeholder: "Your login password"
    onSubmitted: step.activate()
  }

  FaceRing {
    visible: step.ownsPicture
    anchors.horizontalCenter: parent.horizontalCenter
    source: step.ownsPicture && step.scan
      ? "file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/eshos-onboarding/face.jpg?" + step.scan.frame : ""
    captured: step.ownsPicture && step.scan ? step.scan.captured : []
    holding: !!step.scan && step.scan.holding === true
    complete: step.ownsPicture && step.captured
    backdrop: step.theme ? step.theme.background : "black"
  }

  Text {
    visible: step.ownsPicture
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.WordWrap
    text: !step.scan ? "Starting the camera…" : step.captured ? "Done"
      : !step.scan.face ? "Looking for your face" : step.scan.tooFar ? "Move a little closer" : step.scan.instruction
    color: step.theme ? step.theme.text : "white"
    font.family: step.theme ? step.theme.textFontFamily : "sans"
    font.pixelSize: step.theme ? step.theme.size.title2 : 17
    font.weight: Font.Medium
  }

  Note {
    theme: step.theme
    text: !step.setup ? "" : !step.standalone && step.setup.passwordError ? step.setup.passwordError
      : step.mine && step.setup.taskState === "error" ? step.setup.taskMessage
      : step.ownsPicture ? (!step.scan ? "" : step.captured
          ? step.scan.samples + " samples across " + step.scan.poseCount + " poses"
          : Math.min(step.scan.poseIndex + 1, step.scan.poseCount) + " of " + step.scan.poseCount
            + (step.scan.widened ? " — hold whatever angle you can, this one is being lenient" : ""))
      : step.done ? "Face unlock is on for the lock screen and sudo."
      : "The password is never saved. Your face data stays on this computer."
    bad: !!step.setup && ((!step.standalone && step.setup.passwordError !== "") || (step.mine && step.setup.taskState === "error"))
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/onboarding/steps/Field.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/onboarding/steps/Field.qml <<'ESHOS_FILE'
import QtQuick

// A one-line text field. `secret` hides what is typed.
Rectangle {
  id: field
  required property var view_
  readonly property var theme: view_ ? view_.theme : null
  property string placeholder: ""
  property bool secret: false
  property alias text: input.text
  signal submitted()

  function take() { input.forceActiveFocus() }
  function clear() { input.text = "" }

  anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
  width: 320
  height: 36
  radius: 18
  color: theme ? theme.fill("raised") : "transparent"
  border.width: input.activeFocus ? 2 : 0
  border.color: theme ? theme.accent : "transparent"

  TextInput {
    id: input
    anchors.fill: parent
    anchors.leftMargin: 16
    anchors.rightMargin: 16
    verticalAlignment: TextInput.AlignVCenter
    clip: true
    echoMode: field.secret ? TextInput.Password : TextInput.Normal
    inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
    color: field.theme ? field.theme.text : "white"
    selectionColor: field.theme ? field.theme.accent : "gray"
    selectedTextColor: field.theme ? field.theme.accentText : "black"
    font.family: field.theme ? field.theme.textFontFamily : "sans"
    font.pixelSize: field.theme ? field.theme.size.body : 13
    Keys.onReturnPressed: field.submitted()
    Keys.onEnterPressed: field.submitted()
    Keys.onEscapePressed: field.view_.close()
  }
  Text {
    anchors.fill: input
    verticalAlignment: Text.AlignVCenter
    visible: input.text === ""
    text: field.placeholder
    color: field.theme ? field.theme.placeholder : "gray"
    font: input.font
  }
  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.IBeamCursor
    onPressed: function(mouse) { input.forceActiveFocus(); mouse.accepted = false }
  }
}
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-remove-security-glance /usr/bin/eshos-remove-security-glance
ln -sfn ../share/eshos/bin/eshos-setup-security-glance /usr/bin/eshos-setup-security-glance
