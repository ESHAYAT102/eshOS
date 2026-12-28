#!/usr/bin/bash
# eshOS 7.1
# - Pilot now moves its own cursor to what it clicks (speed in Setup > Pilot), waits for your mouse to stop, and can circle or point at things on screen.
# - Pilot now sends a picture of the active window to your AI provider with each request and when the window changes. Change this in Setup > Pilot > Let Pilot See Pictures: Always, Only When Needed or Never.
# - With VoxType, opening and switching start while you are still talking. Sends and permanent deletes can be cancelled for 4 seconds even with confirmations off. A conversation ends with Esc twice.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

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
  "setup.pilot": {"icon":"󰚩","label":"Pilot","aliases":["pilot","computer use","agent","assistant"],"description":"Ask for things to be done on the screen","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.turn-off": {"icon":"󰐥","label":"Turn Off Pilot","when":"eshos-cmd-present eshos-pilot && [[ $(eshos-pilot get enabled 2>/dev/null) == on ]]","action":"eshos-pilot off && hyprctl reload && eshos-notification-send 'Pilot is off' || eshos-notification-send 'Could not turn Pilot off'"},
  "setup.pilot.turn-on": {"icon":"󰐥","label":"Turn On Pilot","when":"eshos-cmd-present eshos-pilot && [[ $(eshos-pilot get enabled 2>/dev/null) == off ]]","action":"e=$(eshos-pilot on 2>&1); s=$?; hyprctl reload; if ((s)); then eshos-notification-send 'Could not turn Pilot on' \"$e\"; else eshos-notification-send 'Pilot is on'; fi"},
  "setup.pilot.provider": {"icon":"󰅟","label":"Provider","description":"The signed-in agent that does the thinking","when":"eshos-cmd-present eshos-pilot","provider":"pilot-providers"},
  "setup.pilot.model": {"icon":"󰘚","label":"Model","when":"eshos-cmd-present eshos-pilot","provider":"pilot-models"},
  "setup.pilot.effort": {"icon":"󰧑","label":"Reasoning Effort","description":"More effort is slower","when":"eshos-cmd-present eshos-pilot","provider":"pilot-efforts"},
  "setup.pilot.continuous": {"icon":"󰍬","label":"Keep Listening","description":"Follow up without reopening. Say “stop listening” to end","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get continuous 2>/dev/null) == on ]]","action":"eshos-pilot set continuous toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.quiet": {"icon":"󰖁","label":"Ignore Voice While Audio Plays","description":"Stricter. Follow-ups are not heard while music or video plays","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get ignore_while_playing 2>/dev/null) == on ]]","action":"eshos-pilot set ignore_while_playing toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.echo": {"icon":"󰓃","label":"Cancel Speaker Echo","description":"Hears you, not the video or music coming out of the speakers","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get echo_cancel 2>/dev/null) == on ]]","action":"eshos-pilot set echo_cancel toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.new-chat": {"icon":"󰐕","label":"New Chat","description":"Forget the previous conversation and start fresh","action":"eshos-pilot new-chat"},
  "setup.pilot.voice": {"icon":"󰍬","label":"Voice","aliases":["dictation","microphone"],"when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.voice.listen": {"icon":"󰍬","label":"Listen When Pilot Opens","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get voice 2>/dev/null) == on ]]","action":"eshos-pilot set voice toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.send": {"icon":"󰒊","label":"Send When You Stop Talking","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get auto_submit 2>/dev/null) == on ]]","action":"eshos-pilot set auto_submit toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause": {"icon":"󰔛","label":"Pause Length","description":"How long you stop before it is sent","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.voice.pause.short": {"icon":"󰔛","label":"Short (0.6 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 600 ]]","action":"eshos-pilot set silence_ms 600 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.normal": {"icon":"󰔛","label":"Normal (0.9 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 900 ]]","action":"eshos-pilot set silence_ms 900 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.long": {"icon":"󰔛","label":"Long (1.5 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 1500 ]]","action":"eshos-pilot set silence_ms 1500 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.pause.longest": {"icon":"󰔛","label":"Very Long (2.5 seconds)","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get silence_ms 2>/dev/null) == 2500 ]]","action":"eshos-pilot set silence_ms 2500 || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.voice.dictation": {"icon":"󰗊","label":"Dictation","description":"What turns speech into text","when":"eshos-cmd-present eshos-pilot","provider":"pilot-dictation"},
  "setup.pilot.voice.mic": {"icon":"󰍬","label":"Microphone","when":"eshos-cmd-present eshos-pilot","provider":"pilot-mics"},
  "setup.pilot.confirm": {"icon":"󰒃","label":"Confirmations","aliases":["safety"],"description":"When Pilot asks before it acts","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.confirm.always": {"icon":"󰒃","label":"Always Ask","description":"Before every change on the screen","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == always ]]","action":"eshos-pilot set confirm always || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.risky": {"icon":"󰒃","label":"Ask Before Risky Actions","description":"Before sending, buying, deleting, closing or running a command","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == risky ]]","action":"eshos-pilot set confirm risky || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.minimal": {"icon":"󰒃","label":"Ask Only Before Losing Work or Running Commands","description":"Minimal: the fewest questions","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == minimal ]]","action":"eshos-pilot set confirm minimal || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.confirm.never": {"icon":"󰒃","label":"Never Ask (Full Bypass)","description":"Runs commands, deletes, sends and buys without asking","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get confirm 2>/dev/null) == never ]]","action":"eshos-pilot set confirm never || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.shortcuts": {"icon":"󰌌","label":"Shortcuts","description":"The keys that open and stop Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-shortcuts"},
  "setup.pilot.shortcuts.add": {"icon":"󰐕","label":"Record a New Shortcut","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys add || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"},
  "setup.pilot.shortcuts.reset": {"icon":"󰕌","label":"Back to Default Shortcuts","description":"Super + . and the AI key; stop with Super + Shift + .","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys reset && hyprctl reload || eshos-notification-send 'Could not reset the shortcuts'"},
  "setup.pilot.marker": {"icon":"󰓾","label":"Show Target on Screen","description":"Mark what is about to be clicked","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get show_target 2>/dev/null) == on ]]","action":"eshos-pilot set show_target toggle || eshos-notification-send 'Could not change the Pilot setting'"},
  "setup.pilot.pictures": {"icon":"󰋩","label":"Let Pilot See Pictures","description":"When the model gets a picture of the window","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.pictures.always": {"icon":"󰋩","label":"Always","description":"With each request, and when the window changes","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == always ]]","action":"eshos-pilot set screen_pictures always"},
  "setup.pilot.pictures.needed": {"icon":"󰋩","label":"Only When Needed","description":"Only when the text is not enough","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == needed ]]","action":"eshos-pilot set screen_pictures needed"},
  "setup.pilot.pictures.never": {"icon":"󰋩","label":"Never","description":"Text only","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get screen_pictures 2>/dev/null) == never ]]","action":"eshos-pilot set screen_pictures never"},
  "setup.pilot.cursor": {"icon":"󰇀","label":"Cursor Speed","description":"How fast Pilot's cursor moves to what it clicks","when":"eshos-cmd-present eshos-pilot"},
  "setup.pilot.cursor.slow": {"icon":"󰇀","label":"Slow","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == slow ]]","action":"eshos-pilot set cursor_speed slow"},
  "setup.pilot.cursor.normal": {"icon":"󰇀","label":"Normal","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == normal ]]","action":"eshos-pilot set cursor_speed normal"},
  "setup.pilot.cursor.fast": {"icon":"󰇀","label":"Fast","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == fast ]]","action":"eshos-pilot set cursor_speed fast"},
  "setup.pilot.cursor.off": {"icon":"󰇀","label":"Hidden","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get cursor_speed 2>/dev/null) == off ]]","action":"eshos-pilot set cursor_speed off"},
  "setup.pilot.agents": {"icon":"󰌘","label":"Agents","aliases":["mcp"],"description":"Which agents can use Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-agents"},
  "setup.pilot.agents.all": {"icon":"󰐕","label":"Connect All","when":"eshos-cmd-present eshos-pilot","action":"if e=$(eshos-pilot connect all 2>&1); then eshos-notification-send 'Pilot' \"$e\"; else eshos-notification-send 'Could not connect every agent' \"$e\"; fi"},
  "setup.pilot.agents.other": {"icon":"󰋼","label":"Other Agents","description":"Copy what to add to them","when":"eshos-cmd-present eshos-pilot","action":"wl-copy 'eshos-pilot mcp'; eshos-notification-send 'Copied: eshos-pilot mcp' 'Add an MCP server that runs this command'"},
  "setup.pilot.test": {"icon":"󰐊","label":"Test Pilot","when":"eshos-cmd-present eshos-pilot","action":"e=$(eshos-pilot test 2>&1) || eshos-pilot status --json | grep -q '\"running\":true' || eshos-notification-send 'Pilot test failed' \"$e\""},
  "setup.pilot.bench": {"icon":"󰓅","label":"Speed Test","description":"Time how fast Pilot reads and answers","when":"eshos-cmd-present eshos-pilot","action":"eshos-launch-floating-terminal-with-presentation 'eshos-pilot bench'"},
  "setup.pilot.status": {"icon":"󰋼","label":"Status","when":"eshos-cmd-present eshos-pilot","action":"eshos-notification-send 'Pilot status' \"$(eshos-pilot status 2>&1)\""},
  "setup.pilot.restart": {"icon":"󰜉","label":"Restart Pilot","when":"eshos-cmd-present eshos-pilot","action":"if e=$(eshos-pilot restart 2>&1); then eshos-notification-send 'Pilot restarted'; else eshos-notification-send 'Could not restart Pilot' \"$e\"; fi"},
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

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."

// Pilot, eshOS's computer use, on the island. The daemon (eshos-pilot) decides
// everything; this draws the state it sends over its socket and sends back
// what was typed, clicked and pressed (see pilot/DESIGN.md). The view is the
// field, a confirmation, a shortcut being recorded or a long answer (PilotView);
// closed, its work and result are a pill (PilotPill); and the element being
// worked on is outlined on the screen (PilotTarget).
Addon {
  id: pilotAddon
  views: [{ name: "pilot", component: pilotView }]
  pill: Component { PilotPill { pilot: pilotAddon } }

  Component {
    id: pilotView
    PilotView { host: pilotAddon.host; pilot: pilotAddon; active: pilotAddon.host.view === "pilot" }
  }

  readonly property var theme: host.theme
  readonly property bool open: host.view === "pilot"

  // ---------- What the daemon says ----------

  property string phase: "idle"
  property bool continuous: false
  property bool compact: false
  property bool stopping: false
  onContinuousChanged: if (!continuous) stopping = false
  property string by: ""
  property string voiceState: "off"
  property string transcript: ""
  property string step: ""
  property string request: ""
  property string answer: ""
  property string error: ""
  property var confirm: null
  property var target: null
  property var marks: []
  property real level: 0

  readonly property bool working: phase === "thinking" || phase === "acting"
  readonly property bool finished: phase === "done" || phase === "error"

  // ---------- The field ----------

  // What has been typed or pasted. The words heard are shown in its place
  // while it is empty.
  property string draft: ""
  // The person took over from their voice: what was heard is not wanted.
  property bool dropped: false
  // A key was pressed and the daemon has not answered yet.
  property bool opening: false
  // The long answer was asked for from the pill.
  property bool reading: false
  // The person opened the field over a running task.
  property bool steeringOpen: false
  property bool editing: false
  property bool editRequested: false
  property bool openingEdit: false
  property var keyboardWindow: null
  readonly property bool keyboardActive: !!keyboardWindow && keyboardWindow.active
  property var afterHandoff: null
  property bool showAfterHandoff: false

  function openSteering() {
    if (stopping || editRequested || editing || afterHandoff || host.view !== "rest") return
    keyboardWindow = host.pilotKeyboardWindow()
    if (!keyboardWindow) return
    openingEdit = true
    editRequested = true
    editTimeout.restart()
    send({ op: "edit", open: true })
  }
  Timer {
    id: editTimeout
    interval: 2000
    onTriggered: {
      pilotAddon.openingEdit = false
      pilotAddon.finishHandoff()
      if (pilotAddon.waiting && pilotAddon.host.view === "rest") pilotAddon.show()
    }
  }

  // Hold the daemon's edit gate until the compositor returns the keyboard.
  // A submitted correction must cancel the old task before releasing that gate.
  function handoff(window, action) {
    if (!open || afterHandoff) return
    keyboardWindow = window
    afterHandoff = action
    handoffTimeout.restart()
    closeQuietly()
    Qt.callLater(finishHandoff)
  }
  function finishHandoff() {
    if (keyboardActive || open || openingEdit) return
    var action = afterHandoff
    afterHandoff = null
    handoffTimeout.stop()
    if (action && host.view === "rest") action()
    if (editRequested) {
      editRequested = false
      send({ op: "edit", open: false })
    }
    keyboardWindow = null
    if (showAfterHandoff && waiting && host.view === "rest") show()
    showAfterHandoff = false
  }
  onKeyboardActiveChanged: if (!keyboardActive) Qt.callLater(finishHandoff)
  Timer {
    id: handoffTimeout
    interval: 1500
    onTriggered: {
      pilotAddon.afterHandoff = null
      pilotAddon.finishHandoff()
    }
  }

  readonly property string mode: !link.connected ? "offline"
    : phase === "confirm" && confirm ? "confirm"
    : phase === "keys" ? "keys"
    : reading && finished ? "answer"
    : "field"

  function openField() {
    draft = ""
    dropped = false
    reading = false
    startFailed = false
    host.view = "pilot"
  }

  // The person typed, pasted or clicked in the field.
  function edited(text, how) {
    draft = text
    if (working || waiting) return
    if (how !== "paste") {
      dropped = true
      transcript = ""
    }
    send({ op: "field", text: text, how: how })
  }

  function submit(window) {
    var steering = working || waiting
    var questionId = waiting ? confirm.id : -1
    var text = steering || draft !== "" ? draft : transcript
    if (text.trim() === "") {
      if (!steering) send({ op: "submit", text: text })
      return
    }
    handoff(window, function() {
      if (questionId !== -1 && (!waiting || confirm.id !== questionId)) return
      if (steering ? !(working || waiting) : phase !== "input") return
      if (!steering) {
        sent.restart()
        step = ""
        by = ""
        phase = "thinking"
      }
      send({ op: "submit", text: text })
    })
  }
  // A state sent before the daemon read the request must not reopen the field.
  Timer { id: sent; interval: 500 }

  function listen() {
    dropped = false
    draft = ""
    send({ op: "listen" })
  }

  property int answeredId: -1
  function reply(allow, window) {
    if (!confirm || confirm.id === answeredId) return
    var id = confirm.id
    handoff(window, function() {
      if (!confirm || confirm.id !== id) return
      answeredId = id
      send({ op: "answer", id: id, allow: allow })
    })
  }

  // ---------- Keys and clicks ----------

  function trigger() {
    if (host.view === "polkit" || afterHandoff) return
    if (!link.connected) {
      if (open) { closeQuietly(); return }
      wantTrigger = true
      openField()
      probe()
      return
    }
    // Working, asking or recording: the daemon decides what the key means.
    if (continuous || working || phase === "confirm" || phase === "keys") {
      send({ op: "trigger" })
      return
    }
    if (open && mode === "field") {
      opening = false
      send({ op: "trigger" })
      closeQuietly()
      return
    }
    // The field opens in this frame; the daemon catches up.
    opening = true
    openingTimeout.restart()
    showing = false
    openField()
    send({ op: "trigger" })
  }
  Timer { id: openingTimeout; interval: 1500; onTriggered: pilotAddon.opening = false }

  function stop() {
    wantTrigger = false
    if (continuous) {
      if (stopping) return
      stopping = true
    }
    send({ op: "stop" })
  }

  // Escape. With another view open it is for that view, not for Pilot. While
  // Pilot listens, Wispr Flow takes the key for itself and the view never
  // gets it, so it is closed from here.
  // Escape ends a conversation only when pressed twice: once is often meant for
  // the app. One press can arrive both here and in the view, hence the 80 ms.
  property double escaped: 0
  function escapePressed() {
    var now = Date.now(), since = now - escaped
    if (continuous && !(host.surfaceOpen && host.view !== "pilot")) {
      if (since < 80) return
      if (since > 800) { escaped = now; return }
    }
    escaped = 0
    endSession()
  }
  function endSession() {
    if (host.surfaceOpen && host.view !== "pilot") {
      // A password prompt is only answered by the prompt itself.
      if (voiceState === "listening" && host.view !== "polkit") host.view = "rest"
      return
    }
    if (!continuous) return
    stop()
    closeQuietly()
  }

  function settings() { host.openSettings("Pilot") }

  GlobalShortcut {
    appid: "eshos"
    name: "pilot.trigger"
    description: "Tell Pilot what to do"
    onPressed: pilotAddon.trigger()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.stop"
    description: "Stop Pilot"
    onPressed: pilotAddon.stop()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.escape"
    description: "End the ongoing Pilot session"
    onPressed: pilotAddon.escapePressed()
  }
  IpcHandler {
    target: "eshos.pilot"
    function settings(): void { pilotAddon.settings() }
    function trigger(): void { pilotAddon.trigger() }
    function stop(): void { pilotAddon.stop() }
    function state(): string {
      return JSON.stringify({ connected: link.connected, phase: pilotAddon.phase, view: pilotAddon.host.view, mode: pilotAddon.mode })
    }
  }

  // ---------- Closing ----------

  // Every way out of the view reaches the daemon, as that stops the
  // microphone. closeQuietly() is for when it already knows.
  property bool quiet: false
  property string shownMode: ""
  onModeChanged: if (open) shownMode = mode
  function closeQuietly() {
    if (!open) return
    quiet = true
    host.view = "rest"
    quiet = false
  }
  Connections {
    target: pilotAddon.host
    function onViewChanged() {
      if (pilotAddon.host.view !== "rest") {
        pilotAddon.afterHandoff = null
        if (pilotAddon.openingEdit) {
          pilotAddon.openingEdit = false
          editTimeout.stop()
          Qt.callLater(pilotAddon.finishHandoff)
        }
      }
      if (pilotAddon.host.view === "pilot") {
        pilotAddon.shownMode = pilotAddon.mode
        pilotAddon.wasOpen = true
        return
      }
      if (!pilotAddon.wasOpen) return
      var steering = pilotAddon.steeringOpen
      pilotAddon.steeringOpen = false
      pilotAddon.wasOpen = false
      pilotAddon.reading = false
      pilotAddon.wantTrigger = false
      if (steering) Qt.callLater(pilotAddon.finishHandoff)
      if (pilotAddon.quiet) return
      var to = pilotAddon.host.view
      var mode = pilotAddon.shownMode
      pilotAddon.opening = false
      if (mode === "field" && !steering) pilotAddon.send({ op: "close" })
      else if (mode === "keys") pilotAddon.send({ op: "keys", keys: "" })
      else if (mode === "answer" && !pilotAddon.continuous) pilotAddon.send({ op: "dismiss" })
      // A question another view covers (a password prompt) stays asked, and
      // waits on the pill.
      else if (mode === "confirm" && to === "polkit") pilotAddon.covered = true
      else if (mode === "confirm" && to === "rest") pilotAddon.send({ op: "close" })
    }
  }
  property bool wasOpen: false

  // A question waiting behind a password prompt comes back after it.
  readonly property string hostView: host.view
  onHostViewChanged: if (hostView === "rest" && covered) Qt.callLater(reask)
  property bool covered: false
  function reask() {
    if (host.view !== "rest") return
    if (covered && (waiting || phase === "keys")) host.view = "pilot"
    covered = false
  }

  // ---------- Following the daemon ----------

  function take(s) {
    var was = phase
    var wasCompact = compact
    var wasContinuous = continuous
    var voiceWas = voiceState
    var asked = confirm ? confirm.id : -1
    var said = answer + error
    var next = String(s.phase || "idle")
    var nextCompact = next === "input" && s.compact === true
    var nextContinuous = s.continuous === true
    var ended = wasContinuous && !nextContinuous
    editing = s.editing === true
    if (ended || next === "thinking" || next === "acting" || next === "confirm") kept = ""
    if (sent.running && next === "input" && !nextCompact && nextContinuous === wasContinuous) return
    if (next !== "input") sent.stop()

    continuous = nextContinuous
    compact = nextCompact
    if (compact && !wasCompact) {
      draft = ""
      dropped = false
    }
    by = String(s.by || "")
    voiceState = String(s.voice_state || "off")
    if (voiceState === "starting" && voiceWas !== "starting") dropped = false
    if (voiceState !== "listening") level = 0
    transcript = dropped ? "" : String(s.transcript || "")
    step = String(s.step || "")
    request = String(s.request || "")
    answer = String(s.answer || "")
    error = String(s.error || "")
    confirm = s.confirm || null
    if (!confirm) answeredId = -1
    target = s.target || null
    marks = s.marks || []
    phase = next
    if (openingEdit && editing) {
      openingEdit = false
      editTimeout.stop()
      if ((working || waiting) && host.view === "rest" && !stopping) {
        steeringOpen = true
        openField()
      } else {
        Qt.callLater(finishHandoff)
      }
    } else if (steeringOpen && !editing) {
      closeQuietly()
    }
    if (continuous && (next === "done" || next === "error") && (next !== was || answer + error !== said)) keep()

    // Listening is over and nothing was sent by itself: what was heard is
    // now ordinary text to fix and send.
    if (voiceState === "off" && voiceWas !== "off" && next === "input" && !compact && draft === "" && transcript !== "")
      draft = transcript

    if (next !== "idle" && next !== "done" && next !== "error") opening = false
    if (next !== was || compact !== wasCompact || (ended && next === "input")) moved(next, ended)
    else if (next === "confirm" && confirm && confirm.id !== asked) show()
    else if (finished && !open && answer + error !== said) announce()
  }

  function moved(next, ended) {
    if (next === "confirm") {
      show()
    } else if (next === "keys") {
      show()
    } else if (next === "input") {
      showing = false
      if (compact || ended) closeQuietly()
      else if (host.view === "polkit") send({ op: "close" })
      else if (!open) openField()
    } else if (next === "idle") {
      showing = false
      // A key just opened the field, and the daemon is still putting the
      // last result away.
      if (!opening) closeQuietly()
    } else if (next === "thinking" || next === "acting") {
      showing = false
      if (!steeringOpen) closeQuietly()
    } else if (next === "done" || next === "error") {
      if (!opening) {
        closeQuietly()
        announce()
      }
    }
  }

  function show() {
    reading = false
    covered = host.view === "polkit"
    if (openingEdit) return
    if (afterHandoff) {
      showAfterHandoff = true
      return
    }
    if (!covered && !open) openField()
  }

  // ---------- The result on the pill ----------

  // Lines as the daemon made them: a headline, then rows.
  readonly property string message: {
    var text = phase === "error" ? error : answer
    text = String(text).replace(/[ \t]+/g, " ").trim()
    return text !== "" ? text : phase === "error" ? "Something went wrong" : "Done"
  }
  onMessageChanged: if (showing) stay.restart()

  // While it listens for a follow-up, the last reply stays under the pill.
  property string kept: ""
  Timer {
    id: forget
    interval: pilotAddon.readingTime(pilotAddon.kept)
    onTriggered: if (pilotAddon.hovered) restart(); else pilotAddon.kept = ""
  }
  function keep() {
    kept = message
    forget.restart()
  }
  // Long enough to read: longer for rows and for a question.
  function readingTime(text) {
    return /\?\s*$/.test(text) ? 25000 : Math.max(6000, Math.min(30000, 4000 + text.length * 100))
  }

  // Sized here, once for every screen's copy of the pill. Past replyHeight
  // the reply scrolls.
  readonly property real messageLimit: 360
  readonly property real replyHeight: 320
  readonly property alias messageWidth: measure.contentWidth
  readonly property alias messageHeight: measure.implicitHeight
  readonly property bool more: messageHeight > replyHeight
  PilotReply {
    id: measure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.message
  }
  PilotReply {
    id: keptMeasure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.kept
  }

  property bool showing: false
  property bool hovered: false
  function announce() {
    showing = true
    stay.restart()
  }
  Timer {
    id: stay
    interval: pilotAddon.readingTime(pilotAddon.message)
    onTriggered: {
      if (pilotAddon.continuous) return
      if (pilotAddon.hovered) { restart(); return }
      pilotAddon.showing = false
      pilotAddon.send({ op: "dismiss" })
    }
  }

  readonly property bool waiting: phase === "confirm" && !!confirm
  // Words are on their way from Wispr Flow, which types them, and the field is
  // not there to take them: the island holds the keyboard for that moment (see
  // PilotSink).
  readonly property bool receiving: voiceState === "pasting" && !(phase === "input" && !compact)
    && (host.view === "pilot" || host.view === "rest")
  readonly property string hearing: voiceState === "failed" ? "Can’t listen: " + transcript
    : voiceState === "listening" && transcript.trim() !== "" ? transcript.replace(/\s+/g, " ").trim()
    : voiceState === "pasting" || voiceState === "transcribing" ? "Transcribing…"
    : voiceState === "listening" ? "Listening… say “stop”" : "Starting the microphone…"
  readonly property bool pillCanStop: working || continuous
  ongoing: !open && link.connected && (compact || working || waiting || (finished && (continuous || showing)))
  // Ahead of the other addons' pills, and in the clock's place: the middle
  // is where it says what it is doing.
  pillAsks: ongoing
  readonly property bool revealIsland: true
  pillWidth: compact ? (kept === "" ? 248 : Math.max(248, keptMeasure.contentWidth + 60)) : working ? (continuous ? 360 : 320) : waiting ? 280
    : Math.max(200, messageWidth + (pillCanStop ? 92 : 76))
  pillHeight: compact ? (kept === "" ? restHeight : restHeight + Math.min(replyHeight, keptMeasure.implicitHeight) + 14)
    : working && continuous ? restHeight + 20
    : working || waiting ? restHeight : Math.max(restHeight, Math.min(replyHeight, messageHeight) + 26)
  pillRadius: pillHeight > restHeight ? 24 : 0
  function pillClicked() {
    if (compact) { send({ op: "expand" }); return }
    if (working) { openSteering(); return }
    if (waiting) { show(); return }
    showing = false
    if (more) {
      reading = true
      host.view = "pilot"
    } else if (!continuous) {
      send({ op: "dismiss" })
    }
  }

  // ---------- The outline on screen ----------

  readonly property bool marking: !!target && phase !== "idle" && link.connected
  onMarkingChanged: if (marking) { marked = true; unmark.stop() } else unmark.restart()
  // The windows last just long enough to fade out, then go.
  property bool marked: false
  Timer { id: unmark; interval: 140; onTriggered: pilotAddon.marked = false }
  Variants {
    model: pilotAddon.marked ? Quickshell.screens : []
    delegate: Component { PilotTarget { pilot: pilotAddon } }
  }

  // ---------- What Pilot drew: circles, boxes and arrows ----------

  Variants {
    model: link.connected && pilotAddon.marks.length > 0 ? Quickshell.screens : []
    delegate: Component { PilotMarks { pilot: pilotAddon } }
  }

  // ---------- The socket ----------

  readonly property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/eshos-pilot.sock"
  readonly property bool connected: link.connected
  // A key pressed while the daemon was away, to send once it is back.
  property bool wantTrigger: false

  function send(line) {
    if (!link.connected) return
    link.write(JSON.stringify(line) + "\n")
    link.flush()
  }

  Socket {
    id: link
    path: pilotAddon.socketPath
    parser: SplitParser {
      onRead: function(line) {
        var message
        try { message = JSON.parse(line) } catch (e) { return }
        if (message.type === "level") pilotAddon.level = Math.max(0, Math.min(1, Number(message.level) || 0))
        else if (message.type === "state") pilotAddon.take(message)
      }
    }
    onConnectionStateChanged: {
      if (connected) {
        starting = false
        pilotAddon.startFailed = false
        pilotAddon.send({ op: "watch" })
        if (pilotAddon.wantTrigger || pilotAddon.open) {
          pilotAddon.wantTrigger = false
          pilotAddon.opening = true
          openingTimeout.restart()
          pilotAddon.send({ op: "trigger" })
        }
      } else {
        pilotAddon.lost()
      }
    }
  }
  function lost() {
    editTimeout.stop()
    handoffTimeout.stop()
    afterHandoff = null
    showAfterHandoff = false
    openingEdit = false
    editRequested = false
    editing = false
    keyboardWindow = null
    if (steeringOpen) closeQuietly()
    phase = "idle"
    kept = ""
    continuous = false
    compact = false
    voiceState = "off"
    transcript = ""
    confirm = null
    target = null
    marks = []
    showing = false
    opening = false
    level = 0
  }

  // Connecting to a socket that isn't there logs a warning each time, so it
  // is looked for first (a FileView takes a socket for a missing file).
  Process {
    id: seek
    command: ["test", "-S", pilotAddon.socketPath]
    onExited: function(code) { if (code === 0 && !link.connected) pilotAddon.dial() }
  }
  function probe() { if (!link.connected) seek.running = true }
  function dial() {
    link.connected = false
    link.connected = true
  }
  property bool starting: false
  property bool startFailed: false
  Timer {
    interval: pilotAddon.starting ? 200 : 2000
    repeat: true
    running: !link.connected
    triggeredOnStart: true
    onTriggered: pilotAddon.probe()
  }

  function start() {
    if (starting) return
    starting = true
    startFailed = false
    wantTrigger = true
    starter.running = true
    giveUp.restart()
  }
  Process {
    id: starter
    command: ["systemctl", "--user", "start", "eshos-pilot"]
    onExited: function(code) {
      if (code !== 0) { pilotAddon.starting = false; pilotAddon.startFailed = true }
    }
  }
  Timer {
    id: giveUp
    interval: 6000
    onTriggered: if (!link.connected && pilotAddon.starting) { pilotAddon.starting = false; pilotAddon.startFailed = true }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotTarget.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotTarget.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import "../../components"

// The element Pilot is about to work on, outlined on its monitor. Nothing
// else is drawn and nothing can be clicked: it is only there to be seen.
PanelWindow {
  id: window
  required property var modelData
  required property var pilot
  readonly property var theme: pilot.theme

  // The last target, kept while the outline fades out.
  property var spot: null
  readonly property var target: pilot.target
  onTargetChanged: follow()
  Component.onCompleted: follow()
  function follow() { if (target) spot = target }
  readonly property bool asking: !!spot && !!spot.asking
  readonly property bool here: {
    if (!spot) return false
    var x = spot.x + spot.w / 2 - modelData.x, y = spot.y + spot.h / 2 - modelData.y
    return x >= 0 && y >= 0 && x < modelData.width && y < modelData.height
  }

  screen: modelData
  visible: pilot.host.view !== "polkit" && (here || outline.opacity > 0.01 || cursor.opacity > 0.01)
  color: "transparent"
  surfaceFormat.opaque: false
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}
  WlrLayershell.namespace: "eshos-pilot-target"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  Rectangle {
    id: outline
    readonly property real gap: 3
    x: window.spot ? window.spot.x - window.modelData.x - gap : 0
    y: window.spot ? window.spot.y - window.modelData.y - gap : 0
    width: window.spot ? window.spot.w + 2 * gap : 0
    height: window.spot ? window.spot.h + 2 * gap : 0
    radius: window.theme.radii.medium
    color: "transparent"
    border.width: 2
    border.color: window.asking ? window.theme.urgent : window.theme.accent
    opacity: window.here && window.pilot.marking ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: window.theme; pace: "quick"; curve: "fade" } }
    // Gliding from one element to the next; asking, it stays put.
    readonly property bool glides: opacity > 0.5 && !window.asking
    Behavior on x { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on y { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on width { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on height { enabled: outline.glides; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
  }

  // Pilot's own cursor, apart from the person's: it travels to what is about
  // to be used. It only shows where; it does not move their pointer.
  Item {
    id: cursor
    readonly property int glide: window.spot ? window.spot.glide || 0 : 0
    x: window.spot ? window.spot.x - window.modelData.x + window.spot.w / 2 : window.width / 2
    y: window.spot ? window.spot.y - window.modelData.y + window.spot.h / 2 : window.height / 2
    opacity: window.here && window.pilot.marking && glide > 0 ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: window.theme; pace: "quick"; curve: "fade" } }
    Behavior on x { NumberAnimation { duration: cursor.glide; easing.type: Easing.InOutCubic } }
    Behavior on y { NumberAnimation { duration: cursor.glide; easing.type: Easing.InOutCubic } }

    Shape {
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        fillColor: window.theme.accent
        strokeColor: "white"
        strokeWidth: 1.5
        joinStyle: ShapePath.RoundJoin
        PathSvg { path: "M 0 0 L 17 7 L 9.5 9.5 L 7 17 Z" }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import "../../components"
import "../terminal"
import "Keys.js" as KeyNames
import qs.Ui as Ui

// Pilot's open view (see PilotAddon), one of: the field with the microphone
// beside it, a confirmation, a new shortcut being pressed, a long answer, or
// the daemon being away.
Item {
  id: view
  required property var host
  required property var pilot
  property bool active: false
  readonly property var theme: host.theme
  readonly property string mode: pilot.mode
  readonly property bool steering: pilot.working || pilot.waiting

  // The island takes each mode's shape.
  readonly property int surfaceWidth: mode === "answer" ? 580 : mode === "field" ? 460 : 420
  readonly property int surfacePadding: mode === "answer" ? 28 : mode === "field" ? 14 : 18
  readonly property int surfaceRadius: mode === "answer" ? 44 : mode === "field" ? 36 : 30

  implicitHeight: mode === "field" ? field.height
    : mode === "confirm" ? question.implicitHeight
    : mode === "keys" ? recorder.implicitHeight
    : mode === "answer" ? reader.implicitHeight
    : away.implicitHeight

  // The keyboard is taken as the view opens and whenever its mode changes.
  function takeFocus() {
    if (!active || pilot.compact) return
    if (voiceSink.wanted) voiceSink.forceActiveFocus()
    else if (mode === "field" || mode === "confirm") input.forceActiveFocus()
    else if (mode === "keys") recorder.forceActiveFocus()
    else if (mode === "answer") reader.forceActiveFocus()
    else away.forceActiveFocus()
  }
  onActiveChanged: {
    takeFocus()
    Qt.callLater(takeFocus)
  }
  onModeChanged: Qt.callLater(takeFocus)

  Keys.onEscapePressed: {
    if (pilot.continuous) pilot.escapePressed()
    else if (mode === "confirm") pilot.reply(false, view.Window.window)
    else host.view = "rest"
  }

  // ---------- The field ----------

  Rectangle {
    id: field
    parent: view.mode === "confirm" ? steeringSlot : view
    width: parent.width
    height: 44
    radius: 22
    visible: view.mode === "field" || view.mode === "confirm"
    color: view.theme.well

    // Set while the text is changed from here, so it isn't reported as the
    // person's.
    property bool setting: false
    property bool pasting: false
    // Wispr Flow may also hand its words over through the input method: they
    // then arrive with no key pressed.
    property bool keyed: false
    readonly property string voice: view.pilot.voiceState
    property bool reportedFocus: false
    readonly property bool readyForPaste: view.active && view.mode === "field" && view.pilot.phase === "input"
      && !view.pilot.compact && voice === "pasting" && input.activeFocus && input.Window.active
    onVoiceChanged: if (voice !== "pasting") {
      keyed = false
      reportedFocus = false
    }
    onReadyForPasteChanged: {
      if (!readyForPaste || reportedFocus) return
      reportedFocus = true
      view.pilot.send({ op: "focused" })
    }
    function delivered() { return voice === "pasting" && !keyed }
    function put(text) {
      if (input.text === text) return
      setting = true
      input.text = text
      input.cursorPosition = input.length
      setting = false
    }
    Connections {
      target: view.pilot
      function onDraftChanged() { field.put(view.pilot.draft) }
    }
    Component.onCompleted: put(view.pilot.draft)

    Item {
      anchors.left: parent.left
      anchors.leftMargin: 18
      anchors.right: mic.visible ? mic.left : parent.right
      anchors.rightMargin: mic.visible ? 10 : 18
      height: parent.height

      TextInput {
        id: input
        anchors.fill: parent
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        color: view.theme.text
        selectionColor: view.theme.accentFill("ring")
        selectedTextColor: view.theme.text
        selectByMouse: true
        // The words heard stand where the text would, so no caret over them.
        cursorVisible: activeFocus && heard.text === ""
        cursorDelegate: Rectangle {
          width: 1.5
          color: view.theme.accent
          visible: input.cursorVisible
        }
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.title3
        font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.title3)
        onTextChanged: if (view.active && field.visible && !field.setting)
          view.pilot.edited(text, field.pasting || field.delivered() ? "paste" : "type")
        // Composition is typing. A direct input-method commit during
        // Wispr's paste window has no key or preedit.
        onPreeditTextChanged: {
          if (!view.active || !field.visible || preeditText === "") return
          field.keyed = true
          if (!view.pilot.dropped) view.pilot.edited(text, "type")
        }
        onAccepted: if (view.active && !inputMethodComposing) view.pilot.submit(view.Window.window)
        // A paste (yours, or Wispr Flow's Ctrl+V) is not typing.
        Keys.onPressed: function(event) {
          if (event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            event.accepted = true
          } else if (view.mode === "confirm" && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            if (!event.isAutoRepeat) question.chooseButton(event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier))
            event.accepted = true
          } else if (view.mode === "confirm" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
            question.scroll(event.key === Qt.Key_Down ? 45 : -45)
            event.accepted = true
          } else if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) {
            field.pasting = true
            input.paste()
            field.pasting = false
            event.accepted = true
          } else if (event.text !== "" || event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete
              || event.matches(StandardKey.Cut) || event.matches(StandardKey.Undo) || event.matches(StandardKey.Redo)) {
            field.keyed = true
          }
        }
        TapHandler {
          onPressedChanged: if (pressed) view.pilot.edited(input.text, "click")
        }
      }

      // What was heard, the newest words kept in sight.
      Text {
        id: heard
        anchors.fill: parent
        verticalAlignment: Text.AlignVCenter
        visible: text !== ""
        text: input.text === "" && !view.steering ? view.pilot.transcript.replace(/\s+/g, " ") : ""
        textFormat: Text.PlainText
        elide: Text.ElideLeft
        color: view.theme.text
        font: input.font
      }

      Text {
        anchors.fill: parent
        anchors.leftMargin: 3
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && heard.text === ""
        readonly property string voice: view.pilot.voiceState
        text: view.steering ? "Type to change course"
          : voice === "listening" ? "Listening… or type"
          : voice === "transcribing" || voice === "pasting" ? "Transcribing…"
          : voice === "failed" ? (view.pilot.error || "Type what to do")
          : "Say or type what to do"
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: view.theme.placeholder
        font: input.font
      }
    }

    // The microphone: bars moving with your voice while it listens.
    Rectangle {
      id: mic
      anchors.right: parent.right
      anchors.rightMargin: 6
      anchors.verticalCenter: parent.verticalCenter
      width: 32
      height: 32
      radius: 16
      readonly property string voice: view.pilot.voiceState
      readonly property bool listening: voice === "listening"
      readonly property bool busy: voice === "transcribing" || voice === "pasting"
      color: listening ? view.theme.accentFill(micMouse.containsMouse ? "medium" : "soft")
        : micMouse.containsMouse ? view.theme.fill("strong") : "transparent"
      visible: !view.steering
      Behavior on color { MotionColorAnimation { theme: view.theme } }

      Row {
        anchors.centerIn: parent
        spacing: 2
        visible: mic.listening
        Repeater {
          model: [0.45, 0.75, 1, 0.65, 0.4]
          delegate: Rectangle {
            required property real modelData
            anchors.verticalCenter: parent.verticalCenter
            width: 2.5
            radius: 1.25
            color: view.theme.accent
            // Speech is quiet on a 0 to 1 scale, so the root of it moves more.
            height: 3 + 15 * modelData * Math.sqrt(view.pilot.level)
            Behavior on height { NumberAnimation { duration: 70 } }
          }
        }
      }
      Ui.WaveDots {
        anchors.centerIn: parent
        visible: mic.busy
        running: visible && view.active
        color: view.theme.accent
      }
      Text {
        anchors.centerIn: parent
        visible: !mic.listening && !mic.busy
        text: mic.voice === "failed" ? "󰍭" : "󰍬"
        color: mic.voice === "failed" ? view.theme.urgent : view.theme.secondary
        opacity: mic.voice === "starting" ? 0.5 : 1
        font.family: view.theme.fontFamily
        font.pixelSize: 17
      }
      MouseArea {
        id: micMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          view.pilot.listen()
          view.takeFocus()
        }
      }
    }
  }

  // A spoken answer typed by Wispr Flow while the field is not the view's.
  PilotSink {
    id: voiceSink
    pilot: view.pilot
    wanted: view.active && view.pilot.receiving
    onReleased: Qt.callLater(view.takeFocus)
  }

  // ---------- A confirmation ----------

  FocusScope {
    id: question
    width: parent.width
    visible: view.mode === "confirm"
    implicitHeight: asking.implicitHeight
    readonly property var ask: view.pilot.confirm || ({})
    property bool yes: false
    // Enter waits a moment, so a key meant for something else cannot approve.
    property bool armed: false
    function arm() {
      yes = false
      armed = false
      arming.restart()
      Qt.callLater(view.takeFocus)
    }
    function chooseButton(allow) {
      yes = allow
      buttonKeys.forceActiveFocus()
    }
    function scroll(by) {
      details.contentY = Math.max(0, Math.min(details.contentHeight - details.height, details.contentY + by))
    }
    onVisibleChanged: if (visible) arm()
    readonly property var askId: ask.id
    onAskIdChanged: { arm(); details.contentY = 0 }
    Timer { id: arming; interval: 400; onTriggered: question.armed = true }
    Item { id: buttonKeys }

    Keys.onPressed: function(event) {
      var key = event.key
      if (!buttonKeys.activeFocus) return
      if (key === Qt.Key_Down || key === Qt.Key_Up) scroll(key === Qt.Key_Down ? 45 : -45)
      else if (key === Qt.Key_Left || key === Qt.Key_Right) {
        if (!event.isAutoRepeat) yes = key === Qt.Key_Right
      }
      else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
        if (!event.isAutoRepeat) {
          var back = key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) !== 0
          if (yes !== back) input.forceActiveFocus()
          else yes = !yes
        }
      }
      else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
        if (armed && !event.isAutoRepeat) view.pilot.reply(yes, view.Window.window)
      } else if (event.matches(StandardKey.Paste)) {
        input.forceActiveFocus()
        input.paste()
      } else if (event.text !== "" && !/[\x00-\x1f\x7f]/.test(event.text)
          && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
        input.forceActiveFocus()
        input.insert(input.cursorPosition, event.text)
      }
      else return
      event.accepted = true
    }

    ColumnLayout {
      id: asking
      width: parent.width
      spacing: 14
      RowLayout {
        Layout.fillWidth: true
        spacing: 12
        Rectangle {
          Layout.preferredWidth: 40
          Layout.preferredHeight: 40
          Layout.alignment: Qt.AlignTop
          radius: 20
          color: view.theme.withAlpha(view.theme.urgent, 0.22)
          Text {
            anchors.centerIn: parent
            text: "󰇀"
            color: view.theme.urgent
            font.family: view.theme.fontFamily
            font.pixelSize: 20
          }
        }
        Column {
          Layout.fillWidth: true
          spacing: 2
          Text {
            width: parent.width
            text: question.ask.title || ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: view.theme.text
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.body + 1
            font.weight: Font.DemiBold
          }
          Text {
            width: parent.width
            visible: view.pilot.by !== ""
            text: "Asked by " + view.pilot.by
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: view.theme.secondary
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.footnote
          }
          // All of it can be read before approving: long ones scroll.
          Flickable {
            id: details
            width: parent.width
            height: Math.min(detail.implicitHeight, 180)
            visible: detail.text !== ""
            contentHeight: detail.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            OverlayScrollbar { flickable: details; parent: details; theme: view.theme }
            Text {
              id: detail
              width: parent.width
              text: question.ask.detail || ""
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: view.theme.secondary
              font.family: view.theme.textFontFamily
              font.pixelSize: view.theme.size.callout
            }
          }
          Text {
            visible: details.visible && details.contentHeight - details.contentY > details.height + 1
            text: "Scroll for the rest"
            color: view.theme.text
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.footnote
            font.weight: Font.DemiBold
          }
        }
      }
      Text {
        Layout.fillWidth: true
        visible: view.pilot.continuous
        text: view.pilot.transcript !== "" ? "Heard: " + view.pilot.transcript
          : "Say “confirm " + String(question.ask.action || "").toLowerCase() + "” or “no”"
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: view.theme.secondary
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.footnote
      }
      Item {
        id: steeringSlot
        Layout.fillWidth: true
        implicitHeight: field.height
      }
      RowLayout {
        Layout.alignment: Qt.AlignRight
        spacing: 8
        PanelButton {
          theme: view.theme
          label: "Cancel"
          focused: buttonKeys.activeFocus && !question.yes
          onClicked: view.pilot.reply(false, view.Window.window)
        }
        PanelButton {
          theme: view.theme
          primary: true
          label: question.ask.action || "Allow"
          focused: buttonKeys.activeFocus && question.yes
          onClicked: view.pilot.reply(true, view.Window.window)
        }
      }
    }
  }

  // ---------- A new shortcut ----------

  FocusScope {
    id: recorder
    width: parent.width
    visible: view.mode === "keys"
    implicitHeight: recording.implicitHeight
    property var mods: []
    property string pressed: ""
    onVisibleChanged: { mods = []; pressed = "" }

    Keys.onPressed: function(event) {
      event.accepted = true
      if (event.isAutoRepeat) return
      var held = KeyNames.modifiers(event, mods)
      if (KeyNames.modifierOf(event.key)) {
        mods = held
        pressed = held.join(" + ")
        return
      }
      if (event.key === Qt.Key_Escape && held.length === 0) {
        view.pilot.send({ op: "keys", keys: "" })
        view.pilot.closeQuietly()
        return
      }
      pressed = held.concat([KeyNames.name(event)]).join(" + ")
      view.pilot.send({ op: "keys", keys: pressed })
    }
    Keys.onReleased: function(event) {
      var gone = KeyNames.modifierOf(event.key)
      if (!gone) return
      mods = mods.filter(function(m) { return m !== gone })
      // Let go without a key: start over.
      if (pressed.split(" + ").every(function(p) { return KeyNames.order.indexOf(p) !== -1 })) pressed = mods.join(" + ")
      event.accepted = true
    }

    Column {
      id: recording
      width: parent.width
      spacing: 10
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: "Press the new shortcut"
        color: view.theme.secondary
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.callout
      }
      Rectangle {
        width: parent.width
        height: 44
        radius: 22
        color: view.theme.well
        Text {
          anchors.fill: parent
          anchors.leftMargin: 16
          anchors.rightMargin: 16
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: KeyNames.pretty(recorder.pressed) || "Esc to cancel"
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: recorder.pressed ? view.theme.text : view.theme.placeholder
          font.family: view.theme.textFontFamily
          font.pixelSize: view.theme.size.title3
          font.weight: recorder.pressed ? Font.DemiBold : Font.Normal
        }
      }
    }
  }

  // ---------- A long answer ----------

  FocusScope {
    id: reader
    width: parent.width
    visible: view.mode === "answer"
    implicitHeight: scroller.height + (stopReading.visible ? stopReading.implicitHeight + 10 : 0)
    readonly property string text: view.pilot.phase === "error" ? view.pilot.error : view.pilot.answer
    function copy() { Quickshell.execDetached(["wl-copy", "--", text]) }
    HoverHandler { id: hover }
    Keys.onPressed: function(event) {
      if (event.matches(StandardKey.Copy)) copy()
      else if (event.key === Qt.Key_Down) scroller.scroll(40)
      else if (event.key === Qt.Key_Up) scroller.scroll(-40)
      else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_Space) scroller.scroll(scroller.height - 40)
      else if (event.key === Qt.Key_PageUp) scroller.scroll(40 - scroller.height)
      else return
      event.accepted = true
    }

    Flickable {
      id: scroller
      OverlayScrollbar { flickable: scroller; parent: scroller; theme: view.theme }
      width: parent.width
      height: Math.min(body.implicitHeight, 460)
      contentHeight: body.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      function scroll(by) { contentY = Math.max(0, Math.min(contentHeight - height, contentY + by)) }
      PilotReply {
        id: body
        width: scroller.width
        theme: view.theme
        size: view.theme.size.title2
        text: reader.text
        color: view.pilot.phase === "error" ? view.theme.urgent : view.theme.text
      }
    }
    Rectangle {
      anchors.right: parent.right
      anchors.bottom: scroller.bottom
      anchors.bottomMargin: -4
      visible: opacity > 0.01
      width: copyButton.implicitWidth + 12
      height: copyButton.implicitHeight + 12
      radius: height / 2
      color: view.theme.background
      opacity: hover.hovered ? 1 : 0
      Behavior on opacity { MotionAnimation { theme: view.theme; pace: "fade"; curve: "fade" } }
      PanelButton {
        id: copyButton
        anchors.centerIn: parent
        theme: view.theme
        label: "Copy"
        onClicked: reader.copy()
      }
    }
    PanelButton {
      id: stopReading
      anchors.right: parent.right
      anchors.top: scroller.bottom
      anchors.topMargin: 10
      theme: view.theme
      label: "Stop Pilot"
      visible: view.pilot.continuous
      onClicked: view.pilot.endSession()
    }
  }

  // ---------- The daemon is away ----------

  FocusScope {
    id: away
    width: parent.width
    visible: view.mode === "offline"
    implicitHeight: row.implicitHeight
    Keys.onPressed: function(event) {
      if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter) return
      if (!event.isAutoRepeat) view.pilot.start()
      event.accepted = true
    }
    RowLayout {
      id: row
      width: parent.width
      spacing: 12
      Text {
        Layout.fillWidth: true
        text: view.pilot.starting ? "Starting Pilot…"
          : view.pilot.startFailed ? "Pilot didn't start" : "Pilot isn't running"
        elide: Text.ElideRight
        color: view.theme.text
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body + 1
        font.weight: Font.DemiBold
      }
      PanelButton {
        theme: view.theme
        primary: true
        enabled: !view.pilot.starting
        label: view.pilot.startFailed ? "Try again" : "Start Pilot"
        onClicked: view.pilot.start()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotMarks.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotMarks.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland

// What Pilot draws to show the person something. Clicks go straight through:
// they can click what is circled. Answers are in the island.
PanelWindow {
  id: window
  required property var modelData
  required property var pilot
  readonly property var theme: pilot.theme
  readonly property var inks: ({ red: "#ff4d5e", orange: "#ff9633", yellow: "#ffd43b", green: "#3ecf7a", blue: "#3d9bff", purple: "#b07cff", white: "#ffffff" })

  screen: modelData
  visible: pilot.host.view !== "polkit"
  color: "transparent"
  surfaceFormat.opaque: false
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}
  WlrLayershell.namespace: "eshos-pilot-marks"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  Repeater {
    model: window.pilot.marks
    delegate: Item {
      id: mark
      required property var modelData
      readonly property color ink: window.inks[modelData.color] || window.theme.accent
      readonly property real gap: modelData.shape === "circle" ? Math.max(10, modelData.h * 0.35) : 5
      x: modelData.x - window.modelData.x - gap
      y: modelData.y - window.modelData.y - gap
      width: modelData.w + 2 * gap
      height: modelData.h + 2 * gap

      // A hand-drawn loop: it runs a little past where it began.
      Shape {
        anchors.fill: parent
        visible: mark.modelData.shape === "circle"
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: mark.ink
          strokeWidth: 3.5
          capStyle: ShapePath.RoundCap
          PathAngleArc {
            centerX: mark.width / 2; centerY: mark.height / 2
            radiusX: mark.width / 2 * 1.08; radiusY: mark.height / 2 * 1.08
            startAngle: -150; sweepAngle: 385
          }
        }
      }
      Rectangle {
        anchors.fill: parent
        visible: mark.modelData.shape === "box"
        color: "transparent"
        radius: 8
        border.width: 3
        border.color: mark.ink
      }
      // From below right, its tip on the element's edge.
      Shape {
        visible: mark.modelData.shape === "arrow"
        x: mark.width - mark.gap
        y: mark.height - mark.gap
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: mark.ink
          strokeWidth: 4
          capStyle: ShapePath.RoundCap
          joinStyle: ShapePath.RoundJoin
          PathSvg { path: "M 52 52 L 4 4 M 4 24 L 4 4 L 24 4" }
        }
      }
      Rectangle {
        visible: mark.modelData.note !== ""
        x: mark.modelData.shape === "arrow" ? mark.width - mark.gap + 44 : 0
        y: mark.modelData.shape === "arrow" ? mark.height - mark.gap + 52 : mark.height + 8
        width: note.implicitWidth + 20
        height: note.implicitHeight + 10
        radius: 8
        color: window.theme.background
        border.width: 1.5
        border.color: mark.ink
        Text {
          id: note
          anchors.centerIn: parent
          text: mark.modelData.note
          textFormat: Text.PlainText
          color: window.theme.text
          font.family: window.theme.textFontFamily
          font.pixelSize: window.theme.size.body
        }
      }
    }
  }
}
ESHOS_FILE

pin=468e0bb3dd3dcd0f16ad37dd2c5b7a94dc6a759d
sum=70e6c12a80c55f7fe46932b9dc1fca64aaf7c9e65ab4540c07fbf68d7c42bfa5
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot
