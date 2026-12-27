#!/usr/bin/bash
# eshOS 5.8
# - Pilot: press Super + . (or the AI key) and say or type what to do on the screen. Set it up in Super + I.
# - Simple commands such as opening apps and switching workspaces run at once, without an AI model.
# - Pilot keeps listening for follow-ups and takes this computer's own sound out of the microphone.
# - Claude Code, Codex, OpenCode and other agents can use Pilot to work the screen.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/default/hypr/pilot.lua
put 644 /usr/share/eshos/default/hypr/pilot.lua <<'ESHOS_FILE'
-- Loaded last. Pilot validates the keys; Hyprland only applies the bindings.
local function apply()
  local binary = os.getenv("ESHOS_PILOT_BIN") or "/usr/bin/eshos-pilot"
  local file = io.open(binary, "r")
  if not file then return end
  file:close()

  hl.define_submap("pilot-keys", function()
    hl.bind("SUPER + SHIFT + CTRL + ALT + ESCAPE", hl.dsp.submap("reset"))
  end)
  local command = o.shell_quote(binary) .. " stop"
  local function stop()
    -- The command also works when the shell is unresponsive.
    hl.exec_cmd(command)
    hl.dispatch(hl.dsp.global("eshos:pilot.stop"))
  end
  o.bind_commands[stop] = command
  local pipe = assert(io.popen(o.shell_quote(binary) .. " bindings", "r"))
  local lines = pipe:read("*a")
  -- Hyprland can reap the helper before Lua calls pclose.
  pipe:close()
  if not lines:match("stop\t[^\n]+\n$") then return end
  hl.bind("ESCAPE", hl.dsp.global("eshos:pilot.escape"), { non_consuming = true })
  for verb, keys in lines:gmatch("(%a+)\t([^\n]+)") do
    if verb == "unbind" then hl.unbind(keys)
    elseif verb == "trigger" then o.bind(keys, "Pilot", hl.dsp.global("eshos:pilot.trigger"))
    elseif verb == "stop" then o.bind(keys, "Stop Pilot", stop, { locked = true }) end
  end
end

local ok, err = pcall(apply)
if not ok then print("Could not set up Pilot's shortcuts: " .. tostring(err)) end
ESHOS_FILE

# source: desktop/default/hypr/toggles.lua
put 644 /usr/share/eshos/default/hypr/toggles.lua <<'ESHOS_FILE'
local paths = require("default.hypr.paths")
local require_all = require("default.hypr.require_all")

local toggles_dir = paths.state_home .. "/eshos/toggles/hypr"
package.path = toggles_dir .. "/?.lua;" .. package.path

-- touchpad-disabled.lua / touchscreen-disabled.lua were generated Lua in older
-- versions and could carry an injected USB device name. They must never be loaded
-- as code again: exclude them so a not-yet-migrated install cannot execute a
-- leftover payload on reload. The migration recovers the name and deletes them.
require_all.files(toggles_dir, nil, {
  reload = true,
  exclude = {
    ["touchpad-disabled"] = true,
    ["touchscreen-disabled"] = true,
  },
})

local disabled_input_device = require("default.hypr.disabled-input-device")
disabled_input_device("touchpad")
disabled_input_device("touchscreen")

require("default.hypr.workspace-layouts")

-- After hypr/monitors.lua, so each monitor's mode, position and scale as
-- chosen in the display panel win over a rule written there.
require("default.hypr.monitor-settings")

-- Last of all, so Pilot's shortcuts win over the ones in hypr/bindings.lua
-- while it is on.
require("default.hypr.pilot")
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
  "setup.pilot.shortcuts": {"icon":"󰌌","label":"Shortcuts","description":"The keys that open and stop Pilot","when":"eshos-cmd-present eshos-pilot","provider":"pilot-shortcuts"},
  "setup.pilot.shortcuts.add": {"icon":"󰐕","label":"Record a New Shortcut","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys add || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"},
  "setup.pilot.shortcuts.reset": {"icon":"󰕌","label":"Back to Default Shortcuts","description":"Super + . and the AI key; stop with Super + Shift + .","when":"eshos-cmd-present eshos-pilot","action":"eshos-pilot keys reset && hyprctl reload || eshos-notification-send 'Could not reset the shortcuts'"},
  "setup.pilot.marker": {"icon":"󰓾","label":"Show Target on Screen","description":"Mark what is about to be clicked","when":"eshos-cmd-present eshos-pilot","checked":"[[ $(eshos-pilot get show_target 2>/dev/null) == on ]]","action":"eshos-pilot set show_target toggle || eshos-notification-send 'Could not change the Pilot setting'"},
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

# source: desktop/shell/addons/guilhermerisu.island/Island.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/Island.qml <<'ESHOS_FILE'
import QtQuick
import Qt.labs.folderlistmodel
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import "addons"
import "components"
import "services"
import "views"
import "components/Squircle.js" as Squircle
import qs.Commons as EshosCommons  // caelestia
// eshOS's own OSD payload model, so what the island shows matches it.
import "file:///usr/share/eshos/shell/plugins/osd/OsdModel.js" as OsdModel

Item {
  id: root
  property var shell: null
  property var manifest: null
  property var pluginRegistry: null
  property var barWidgetRegistry: null
  property var barConfig: ({})
  property string eshosPath: ""
  // Overall size of the island and everything it opens.
  readonly property real uiScale: 0.7
  // caelestia: in pill style, how far live activities sit in from each end.
  readonly property real caelestiaPillInset: 0
  // caelestia: each screen's island shape, for lockGeometry().
  property var caelestiaIslands: ({})

  // Pilot's stop button takes precedence. The other resting pills are a
  // screen recording, an ongoing addon, downloads or updates, then media.
  readonly property bool resting: view === "rest" && !setup.needsSetup
  readonly property var pilot: addons.root("pilot")
  readonly property bool pilotStopPill: !!pilot && pilot.ongoing && pilot.pillCanStop
  readonly property bool recordingPill: resting && !pilotStopPill && settings.screenRecordingActivity && recorder.active
  readonly property bool restingFree: resting && !pilotStopPill && !recordingPill && !addons.ongoing
  readonly property bool downloadDone: restingFree
    && (downloads.finishedName !== "" || packages.finishedTitle !== "")
  readonly property bool downloadActive: restingFree && (downloads.active || packages.active) && !downloadDone
  readonly property bool downloadPill: downloadDone || downloadActive
  readonly property bool mediaPill: restingFree && !downloadPill && nowPlaying.playing && settings.mediaPill
  // The live-activity pills' height, and the resting clock's.
  readonly property real pillHeight: settings.notch ? 40 : 44
  // restingWidth: what the idle island measures (see restWider), for pills that match it.
  property real restingWidth: 145
  readonly property real clockHeight: clockStacked ? (settings.notch ? 40 : 42) : (settings.notch ? 36 : 40)

  readonly property var nowPlaying: nowPlayingData
  NowPlaying { id: nowPlayingData; shell: root.shell; theme: root.theme }
  readonly property var recorder: screenRecorder
  ScreenRecorder { id: screenRecorder }
  readonly property var downloads: downloadTracker
  DownloadTracker { id: downloadTracker; enabled: root.settings.downloads }
  readonly property var packages: packageTracker
  PackageUpdateTracker { id: packageTracker; enabled: root.settings.systemUpdates }
  Process { id: downloadOpener }
  function openDownloads() {
    if (!downloads.active && downloads.finishedName === "") {
      packages.dismissFinished()
      return
    }
    var path = downloadDone ? downloads.finishedPath : downloads.folder
    downloads.dismissFinished()
    downloadOpener.command = ["sh", "-c", '[ -e "$1" ] && exec xdg-open "$1"; exec xdg-open "$(dirname "$1")"', "sh", path]
    downloadOpener.startDetached()
  }

  readonly property real volume: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    ? Pipewire.defaultAudioSink.audio.volume : -1
  readonly property bool muted: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio
    && Pipewire.defaultAudioSink.audio.muted)
  readonly property string wantedOutput: String(barConfig.output || "DP-1")
  // The configured output is connected, so the island stays on it; otherwise
  // it follows the focused monitor.
  readonly property bool outputPinned: {
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === wantedOutput) return true
    return false
  }
  readonly property string outputName: {
    if (outputPinned) return wantedOutput
    var screens = Quickshell.screens
    var focused = Hyprland.focusedMonitor
    if (focused && focused.name) return String(focused.name)
    return screens.length ? String(screens[0].name) : ""
  }
  readonly property string home: Quickshell.env("HOME")

  readonly property var theme: themeData
  Theme { id: themeData; settings: root.settings; home: root.home }
  readonly property QtObject settings: islandSettings.values
  IslandSettings { id: islandSettings; home: root.home }

  readonly property var clockDate: clock.date
  // The resting pill's text in the chosen Settings → Clock Format (one of
  // clockFormats), following the 24-hour and AM/PM switches.
  readonly property var clockFormats: [
    "time", "stackedDay", "stackedDate", "stackedFull",
    "day", "date", "short", "weekday", "full", "numeric"
  ]
  function isStackedClock(format) {
    return format === "stackedDay" || format === "stackedDate" || format === "stackedFull"
  }
  readonly property bool clockStacked: isStackedClock(settings.clockFormat)
  function formatClockTime(date) {
    var en = Qt.locale("en_US")
    return settings.clock24h ? en.toString(date, "HH:mm:ss")
      : settings.clockAmPm ? en.toString(date, "h:mm:ss AP")
      : en.toString(date, "h:mm:ss AP").replace(/\s*[AP]M$/i, "")
  }
  function formatClockSub(date, format) {
    var en = Qt.locale("en_US")
    switch (format) {
    case "stackedDay": return en.toString(date, "dddd")
    case "stackedDate": return en.toString(date, "d MMM")
    case "stackedFull": return en.toString(date, "ddd d MMM")
    default: return ""
    }
  }
  readonly property string clockTimeText: formatClockTime(clockDate)
  readonly property string clockSubText: formatClockSub(clockDate, settings.clockFormat)
  readonly property string clockWidestText: clockTimeText.length > clockSubText.length ? clockTimeText : clockSubText
  readonly property string clockText: formatClock(clockDate, settings.clockFormat)
  function formatClock(date, format) {
    var en = Qt.locale("en_US")
    var time = formatClockTime(date)
    switch (format) {
    case "stackedDay":
    case "stackedDate":
    case "stackedFull":
      return time + "\n" + formatClockSub(date, format)
    case "day": return en.toString(date, "ddd") + " " + time
    case "date": return en.toString(date, "d MMM") + " " + time
    case "short": return en.toString(date, "ddd d MMM") + " " + time
    case "weekday": return en.toString(date, "dddd") + " " + time
    case "full": return en.toString(date, "ddd d MMM yyyy") + " " + time
    case "numeric": return en.toString(date, "dd/MM/yyyy") + " " + time
    default: return time
    }
  }
  property string view: "rest"
  // Settings opens on settingsPage (and, on Addons, with settingsAddon's
  // options out) the next time it's shown; both are cleared once taken.
  property string settingsPage: ""
  property string settingsAddon: ""
  function openSettings(page, addonId) {
    settingsPage = page || ""
    settingsAddon = addonId || ""
    view = "settings"
  }
  readonly property bool notificationPill: view === "feedback" && feedbackKind === "notification"
  readonly property bool volumePill: view === "feedback" && feedbackKind === "volume"
  readonly property bool osdPill: view === "feedback" && feedbackKind === "osd"
  readonly property bool clipboardPill: view === "feedback" && feedbackKind === "clipboard"
  readonly property bool activityPill: view === "feedback" && feedbackKind === "activity"
  readonly property bool workspacesPill: view === "feedback" && feedbackKind === "workspaces"
  // The addon whose pill is on the island, if any (see addons/Addon.qml):
  // the one shown for a moment, or at rest an ongoing one's.
  readonly property var addonPill: view === "rest" && pilotStopPill ? pilot
    : view === "feedback" ? addons.pillFor(feedbackKind)
    : resting && !recordingPill ? addons.ongoing : null
  onPilotStopPillChanged: if (pilotStopPill && view === "feedback") dismissFeedback()

  // ---------- Workspace switches ----------

  // eshOS's bar's workspaces: 1–5 always, and any other up to 10 that
  // exists. Switching shows them for a moment (see WorkspacePill).
  readonly property var workspaceIds: {
    var ids = [1, 2, 3, 4, 5]
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id > 0 && id <= 10 && ids.indexOf(id) === -1) ids.push(id)
    }
    return ids.sort(function(a, b) { return a - b })
  }
  readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1
  onFocusedWorkspaceIdChanged: {
    if (activities.ready && settings.workspaceHud && focusedWorkspaceId > 0) showFeedback("", 1200, "workspaces")
  }

  // ---------- Device live activities: battery, Bluetooth ----------

  readonly property var activities: deviceActivities
  DeviceActivities {
    id: deviceActivities
    settings: root.settings
    onShow: root.showFeedback("", 3200, "activity")
  }


  // Other plugins' bar widgets; the shell opens them through the three
  // functions below (see services/BarWidgetHost).
  readonly property var barWidgets: barWidgetHost
  BarWidgetHost { id: barWidgetHost; host: root }
  function summonBarWidget(id) {
    if (!barWidgetHost.widget(id)) return false
    view = "rest"
    return barWidgetHost.summon(id)
  }
  function hideBarWidget(id) { return barWidgetHost.hide(id) }
  function isBarWidgetOpen(id) { return barWidgetHost.isOpen(id) }

  readonly property var addons: addonHost
  Addons { id: addonHost; host: root; settings: root.settings }

  readonly property var keyboard: keyboardLayout
  KeyboardLayout { id: keyboardLayout }

  readonly property var clipboard: clipboardWatcher
  ClipboardWatcher {
    id: clipboardWatcher
    home: root.home
    settings: root.settings
    onCopied: root.showFeedback("", 2200, "clipboard")
  }

  property bool surfaceContentReady: false
  property string feedback: ""
  property string feedbackKind: ""
  property var surfaceNames: []
  // Once per screen's copy of a view; it stops counting as one when the last
  // copy goes (an addon switched off, a screen unplugged).
  function registerSurface(name) {
    surfaceNames = surfaceNames.concat([name])
  }
  function unregisterSurface(name) {
    var i = surfaceNames.indexOf(name)
    if (i === -1) return
    var next = surfaceNames.slice()
    next.splice(i, 1)
    surfaceNames = next
    if (view === name && next.indexOf(name) === -1) view = "rest"
  }
  readonly property bool surfaceOpen: surfaceNames.indexOf(view) !== -1
  property bool initialized: false
  readonly property bool barHidden: barOffFlag.count > 0
  property bool forceHidden: false
  FolderListModel {
    id: barOffFlag
    folder: "file://" + root.home + "/.local/state/eshos/toggles"
    nameFilters: ["bar-off"]
    showDirs: false
    showHidden: true
  }

  // Auto-hide. The screensaver and fullscreen come live from Wayland and
  // Quickshell's own tracking; only "floating" lives in Hyprland's client
  // list, which Quickshell refetches on request. So while Hide on Tiling is
  // on, a burst of window events asks for it once.
  readonly property bool screensaverActive: ToplevelManager.toplevels.values
    .some(function(t) { return t.appId === "org.eshos.screensaver" })
  readonly property bool autoHideTiling: settings.autoHideTiling
  onAutoHideTilingChanged: if (autoHideTiling) tilingRefreshTimer.restart()
  Connections {
    target: Hyprland
    enabled: root.autoHideTiling
    function onRawEvent(event) {
      var n = String((event && event.name) || "")
      if (["changefloatingmode", "openwindow", "closewindow", "movewindowv2"].indexOf(n) >= 0)
        tilingRefreshTimer.restart()
    }
  }
  Timer {
    id: tilingRefreshTimer
    interval: 60
    onTriggered: Hyprland.refreshToplevels()
  }

  function surfaceOpenFor(v) { return surfaceNames.indexOf(v) !== -1 }

  // Going straight from one view to another, the new one starts halfway
  // through the old one's fade: both are blurred by then (see Surface), so
  // there's no legible overlap and no empty moment.
  property string previousView: "rest"
  property bool switchingSurface: false

  onViewChanged: {
    if (view === "rest" && updateAnnouncePending) Qt.callLater(announceUpdate)
    surfaceContentReady = false
    switchingSurface = surfaceOpenFor(previousView) && surfaceOpenFor(view)
    previousView = view
    if (switchingSurface) surfaceSwitchEndTimer.restart()
    else surfaceSwitchEndTimer.stop()
    if (surfaceOpenFor(view)) surfaceRevealTimer.restart()
    else surfaceRevealTimer.stop()
  }

  SystemClock { id: clock; precision: SystemClock.Seconds }
  PwObjectTracker { objects: [Pipewire.defaultAudioSink] }

  function showFeedback(message, duration, kind) {
    if (surfaceOpen || pilotStopPill || view === "polkit") return
    if (feedbackKind === "notification" && kind !== "notification" && feedbackTimer.running) return
    feedback = String(message || "")
    feedbackKind = String(kind || "system")
    view = "feedback"
    feedbackTimer.interval = duration || 2800
    feedbackTimer.restart()
  }

  // The HUD shows when the volume or mute state differs from the last one seen
  // on the same output. An output's first reading (at startup, or after
  // switching outputs) is it reporting in, so it's only remembered.
  property var hudSink: null
  property real hudVolume: -1
  property bool hudMuted: false
  function volumeFeedback() {
    var sink = Pipewire.defaultAudioSink
    if (!initialized || !sink || !sink.ready || volume < 0) return
    var changed = hudSink === sink && (volume !== hudVolume || muted !== hudMuted)
    hudSink = sink
    hudVolume = volume
    hudMuted = muted
    if (changed && settings.volumeHud) showFeedback("", 1800, "volume")
  }
  readonly property bool sinkReady: !!(Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.ready)
  onVolumeChanged: volumeFeedback()
  onMutedChanged: volumeFeedback()
  onSinkReadyChanged: volumeFeedback()
  Component.onCompleted: {
    initialized = true
    if (autoHideTiling) tilingRefreshTimer.restart()
  }

  // The media service handles the media keys and summons the stock OSD, which
  // is off, so the island watches every player instead: the one that paused,
  // resumed or changed track is the one shown, whichever the service calls
  // active. The pill waits a beat so a skip (title and state changing
  // together) shows once, and a player that is closing (stopping, then
  // vanishing) shows nothing.
  Instantiator {
    model: Mpris.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onIsPlayingChanged() { root.mediaFeedback(modelData) }
      function onTrackTitleChanged() { root.mediaFeedback(modelData) }
    }
  }
  function mediaFeedback(player) {
    if (!initialized || !settings.playbackOsd) return
    mediaFeedbackTimer.player = player
    mediaFeedbackTimer.restart()
  }
  Timer {
    id: mediaFeedbackTimer
    interval: 250
    property var player: null
    onTriggered: {
      var players = Mpris.players ? Mpris.players.values : []
      if (!player || players.indexOf(player) < 0 || !root.settings.playbackOsd) return
      var title = String(player.trackTitle || "")
      if (title === "") return
      var artist = String(player.trackArtist || "")
      root.showOsd(JSON.stringify({
        icon: player.isPlaying ? "media-play" : "media-pause",
        message: title + (artist ? " - " + artist : ""),
        duration: "1500"
      }))
    }
  }

  // ---------- eshOS OSD ----------
  //
  // Payloads from the `osd` IPC target (eshos-osd and eshOS's scripts)
  // and from the backlight watch, shown in the island's own pill. Volume and
  // mute payloads are skipped while the sink watcher above covers them.
  property string osdIcon: ""
  property string osdMessage: ""
  property bool osdProgress: false
  property real osdValue: 0
  property real osdMaxValue: 100
  function showOsd(payloadJson) {
    var p
    try { p = JSON.parse(String(payloadJson || "{}")) } catch (e) { return }
    var state = OsdModel.stateForShow(p.icon || "", p.message || "",
      p.value === undefined ? "" : String(p.value),
      p.max === undefined ? "100" : String(p.max),
      p.progressText || "",
      p.duration === undefined ? "" : String(p.duration))
    if (settings.volumeHud && /^(volume|mute)/.test(state.iconKey)) return
    if (!settings.brightnessHud && /^(brightness|display)$/.test(state.iconKey)) return
    osdIcon = state.icon
    osdMessage = state.message
    osdProgress = state.hasProgress
    osdValue = state.value
    osdMaxValue = state.maxValue
    showFeedback("", state.duration > 0 ? state.duration : 1200, "osd")
  }

  readonly property var setup: companionSetup
  CompanionSetup {
    id: companionSetup
    home: root.home
    onFailureBanner: function(row) { root.showBanner(row, 10000) }
  }

  readonly property var updater: islandUpdater
  IslandUpdater {
    id: islandUpdater
    pluginDir: root.setup.pluginDir
    onAvailable: root.announceUpdate()
    onFailed: function(row) { root.showBanner(row, 15000) }
  }
  OsdBridge { id: osdBridge; host: root }
  UsbMonitor {
    onDeviceStatusChanged: function(message) {
      root.showOsd(JSON.stringify({ icon: "󰕓", message: message, duration: 2400 }))
    }
  }
  // The banner waits until nothing else is on the island.
  property bool updateAnnouncePending: false
  function announceUpdate() {
    if (surfaceOpen || view === "feedback") { updateAnnouncePending = true; return }
    updateAnnouncePending = false
    showBanner(updater.bannerRow("A new version is ready. Click to update."), 10000)
  }
  function updateIsland() {
    if (updater.status === "updating") return
    showBanner(updater.bannerRow("Updating Island…"), 120000)
    updater.update()
  }

  Timer {
    id: feedbackTimer
    repeat: false
    onTriggered: {
      if (root.view === "feedback") root.view = "rest"
      root.feedbackKind = ""
    }
  }

  Timer {
    id: surfaceRevealTimer
    interval: root.switchingSurface ? Math.round(root.theme.motionDuration("exit") / 2) : root.theme.contentRevealDelay
    repeat: false
    onTriggered: root.surfaceContentReady = true
  }
  // Once the new view has settled the switch is over, so the view resizing
  // itself afterwards moves as usual.
  Timer {
    id: surfaceSwitchEndTimer
    interval: Math.round(root.theme.motionDuration("exit") / 2) + root.theme.motionDuration("morph")
    repeat: false
    onTriggered: root.switchingSurface = false
  }

  readonly property var notifications: notificationClient
  NotificationClient {
    id: notificationClient
    home: root.home
    historyVisible: root.view === "controls" || root.view === "notifications"
    stacked: root.settings.stackNotifications
    // Keeps the pill in step when the notification is dismissed elsewhere.
    onDismissedElsewhere: if (root.notificationPill) root.dismissFeedback()
    onArrived: function(row) {
      // One with buttons stays long enough to press one.
      if (!root.surfaceOpen) root.showFeedback(String(row.summary || row.app || "Notification"),
        Math.max(root.settings.bannerSeconds * 1000, root.settings.notificationButtons && (row.actions || []).length > 0 ? 8000 : 0), "notification")
    }
  }
  // The island's own banners (setup, updates) in the notification pill.
  function showBanner(row, duration) {
    notifications.last = row
    showFeedback("", duration, "notification")
  }

  function dismissFeedback() {
    feedbackTimer.stop()
    feedbackKind = ""
    view = "rest"
  }
  function dismissPillNotification() {
    var row = notifications.last
    dismissFeedback()
    if (row) notifications.command("dismissKey", row)
  }

  property string menuRoute: "root"

  // A tray app whose own menu the tray view opens straight to (see
  // TrayList), set by a right click on it in the hover capsules.
  property var trayMenuFor: null
  readonly property string hoverMode: settings.hoverStyle ? settings.hoverStyle : settings.hoverCapsules ? "capsules" : settings.hoverExpand ? "expand" : "none"

  function toggleView(name) {
    view = view === name ? "rest" : name
    return view
  }

  // caelestia: lockGeometry() again, for callers inside the shell.
  EshosCommons.ShellIpc {
    target: "caelestia.island"
    function lockGeometry(): string { return caelestiaIslandIpc.lockGeometry() }
  }

  IpcHandler {
    id: caelestiaIslandIpc
    target: "guilhermerisu.island"
    function show(name: string): string {
      // A view that isn't there (a disabled addon's) leaves the island alone.
      if (!root.surfaceOpenFor(name)) return root.view
      if (name === "menu") root.menuRoute = "root"
      return root.toggleView(name)
    }
    function openMenu(route: string): string {
      root.menuRoute = String(route || "root")
      root.view = "menu"
      return root.view
    }
    // An addon's pane in Settings (System Stats, Agents, Displays); again, while it's
    // showing, closes Settings (see SettingsView).
    function addonSettings(id: string): string {
      var addon = root.addons.root(id)
      var pages = addon ? addon.settingsPages || [] : []
      if (!pages.length) return root.view
      // Already open: SettingsView takes the page itself (or closes).
      if (root.view === "settings") root.settingsPage = pages[0].title
      else root.openSettings(pages[0].title)
      return root.view
    }
    function toggle(): string { return root.toggleView("controls") }
    function themes(): string { return root.toggleView("themes") }
    function wallpapers(): string { return root.toggleView("wallpapers") }
    function apps(): string { return root.toggleView("apps") }
    function power(): string { return root.toggleView("power") }
    // Ask AI's, while that addon is enabled (see addons/ask).
    function ask(question: string): string {
      var ask = root.addons.root("ask")
      if (ask) ask.ask(question)
      return root.view
    }
    // From services/update.sh, when the update couldn't go ahead.
    function updateFailed(reason: string): string {
      root.updater.fail(reason)
      return "shown"
    }
    function companionStatus(): string { return root.setup.status }
    function installCompanion(): string {
      root.setup.install()
      return "installing"
    }
    function clearNotifications(): string {
      notifications.clearAll()
      return "cleared"
    }
    function toggleFocus(): string {
      var svc = root.shell ? root.shell.firstPartyServiceFor("eshos.notifications") : null
      if (!svc) return "unavailable"
      svc.setDoNotDisturb(!svc.doNotDisturb)
      return svc.doNotDisturb ? "on" : "off"
    }
    // Flips both "Hide automatically" settings together (fullscreen and tiled).
    function toggleAutoHide(): string {
      root.forceHidden = !root.forceHidden
      return root.forceHidden ? "hidden" : "shown"
    }
    // caelestia: the island's shape on screen right now, in screen pixels.
    function lockGeometry(): string {
      var it = root.caelestiaIslands[root.outputName]
      if (!it) return "{}"
      var a = it.mapToItem(null, 0, 0), b = it.mapToItem(null, it.width, it.height)
      var k = (b.x - a.x) / Math.max(1, it.width)
      return JSON.stringify({ screen: root.outputName, x: a.x, y: a.y, w: b.x - a.x, h: b.y - a.y,
        top: Math.max(0, it.topLeftRadius) * k, bottom: Math.max(0, it.radius) * k, notch: !!root.settings.notch,
        view: root.view, pill: it.activePill ? String(it.activePill).split("(")[0] : "", target: it.targetWidth * k })
    }
    function showHistory(): string {
      root.view = "controls"
      return root.view
    }
    function close(): string {
      root.view = "rest"
      return "rest"
    }
  }

  // An open view closes on a click outside the island (see outsideArea),
  // armed a moment after it opens so the click that opened it can't count.
  property bool outsideClickArmed: false
  readonly property bool closesOnOutsideClick: surfaceOpen && outsideClickArmed
  Timer {
    interval: 120
    running: root.surfaceOpen && !root.outsideClickArmed
    onTriggered: root.outsideClickArmed = true
  }
  onSurfaceOpenChanged: if (!surfaceOpen) outsideClickArmed = false
  Variants {
    model: Quickshell.screens
    delegate: Component { Scope {
      id: perScreen
      required property var modelData
      PanelWindow {
        id: window
        screen: perScreen.modelData
        visible: perScreen.modelData.name === root.outputName
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.namespace: "eshos-island"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: (island.activeSurface && island.activeSurface.wantsKeyboard)
            || (root.pilot && root.pilot.receiving)
          ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        readonly property var monitor: Hyprland.monitorFor(screen)
        readonly property var activeWorkspace: (monitor && monitor.activeWorkspace) ? monitor.activeWorkspace : Hyprland.focusedWorkspace

        readonly property bool hasFullscreen: {
          var ws = activeWorkspace
          if (!ws) return false
          if (ws.hasFullscreen) return true
          var tl = ws.toplevels.values
          for (var i = 0; i < tl.length; i++)
            if (tl[i].wayland && tl[i].wayland.fullscreen) return true
          return false
        }
        readonly property bool hasScreensaver: root.screensaverActive

        readonly property bool hasTiled: {
          var ws = activeWorkspace
          var tl = ws ? ws.toplevels.values : []
          for (var i = 0; i < tl.length; i++) {
            var ipc = tl[i].lastIpcObject
            if (ipc && ipc.mapped !== false && !ipc.hidden && !ipc.floating) return true
          }
          return false
        }

        readonly property bool autoHideCondition: (
          root.forceHidden ||
          (root.settings.autoHideFullscreen && hasFullscreen) ||
          hasScreensaver ||
          (root.settings.autoHideTiling && hasTiled)
        )

        property bool edgeRevealed: false
        Timer {
          id: edgeLeaveTimer
          interval: 400
          onTriggered: window.edgeRevealed = false
        }

        readonly property bool isEffectivelyHidden: (root.barHidden || autoHideCondition)
          && (root.view === "rest" || hasScreensaver)
          && !root.pilotStopPill
          && !(root.addons.ongoing && root.addons.ongoing.revealIsland === true)

        // Hover at the top edge can bring a hidden island back.
        readonly property bool revealArmed: isEffectivelyHidden && !hasScreensaver

        readonly property bool islandHidden: isEffectivelyHidden
          && !(revealArmed && edgeRevealed)

        // Only the island takes input, except while a view is open: then the
        // whole screen does, so outsideArea can close it. While the island can
        // auto-hide, revealStrip takes hover input at the edge to slide it back.
        mask: Region {
          item: root.closesOnOutsideClick ? outsideArea : window.islandHidden ? null : island
          regions: [
            Region { item: window.revealArmed ? revealStrip : null },
            Region { item: satellitePill && satellitePill.shown ? satellitePill : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.leftGroup : null },
            Region { item: hoverCapsules && hoverCapsules.shown ? hoverCapsules.rightGroup : null }
          ]
        }
        // Everything the island draws lives in uiScale-d space, scaled from the
        // top centre so it stays attached to the top edge.
        Item {
          id: uiScaler
          readonly property real s: root.uiScale
          width: parent.width / s
          height: parent.height / s
          x: (parent.width - width) / 2
          y: 0
          scale: s
          transformOrigin: Item.Top
        MouseArea {
          id: outsideArea
          anchors.fill: parent
          enabled: root.closesOnOutsideClick
          acceptedButtons: Qt.AllButtons
          // Clicks on the island's blank space fall through to here too.
          onPressed: function(mouse) {
            if (!island.contains(mapToItem(island, mouse.x, mouse.y))) root.view = "rest"
          }
        }

        Item {
          id: revealStrip
          anchors.top: parent.top
          anchors.horizontalCenter: parent.horizontalCenter
          width: Math.max(island.width + 80, 260)
          // Once revealed it reaches down past the island, so the gap above
          // the floating pill still counts as hovering and doesn't hide it.
          height: !window.revealArmed ? 0
            : window.edgeRevealed ? (root.settings.notch ? 0 : 8) + island.height : 4
          visible: height > 0

          HoverHandler {
            id: revealHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
                window.edgeRevealed = true
              } else {
                if (!islandPointerHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
        }

        // While a view is open the island floats over the windows: a soft,
        // wide shadow for depth plus a tight, darker one where it meets them
        // (the resting pill stays flat, like hardware).
        // The tight one is the squircle itself, blurred: a rounded-rect
        // shadow would peek out where the squircle's corners ease in.
        Item {
          x: island.x
          y: island.y + 2
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          opacity: root.surfaceOpen ? 1 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
          layer.enabled: visible
          layer.effect: MultiEffect { blurEnabled: true; blurMax: 8; blur: 1 }
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: Qt.rgba(0, 0, 0, 0.4)
              PathSvg { path: island.outline }
            }
          }
        }
        IslandShadow { shape: island; offset.y: 14; blur: 48; spread: -4; color: Qt.rgba(0, 0, 0, 0.6) }

        // Hovering the resting island splits the bar's items into capsules
        // beside it (see HoverCapsules).
        HoverCapsules {
          id: hoverCapsules
          host: root
          island: island
          shown: (root.hoverMode === "capsules") && island.capsulesShown && !window.islandHidden
          anchors.fill: parent
          // Under the island, so the capsules can start tucked beneath it.
          z: -1
        }

        NotchEar { shape: island }
        NotchEar { shape: island; mirrored: true }

        Rectangle {
          id: island
          Item { Component.onCompleted: root.caelestiaIslands[perScreen.modelData.name] = island }
          x: (parent.width - width) / 2
          // On a spring like the shape, so hiding and showing again quickly
          // turns around smoothly.
          MotionSpring { id: ySpring; theme: root.theme; pace: "standard"; target: window.islandHidden ? -island.height - 20 : root.settings.notch ? 0 : 8 }
          y: ySpring.value
          readonly property Item activeSurface: views.surfaceFor(root.view)
          readonly property Item activePill: pills.active
          readonly property bool glanceHovered: clockHover.hovered || islandPointerHover.hovered || (satellitePill && satellitePill.isHovered)
          property bool glanceActive: false
          readonly property bool hasGlanceItems: glanceBar ? glanceBar.hasItems : false
          Timer {
            id: glanceLeaveTimer
            interval: 180
            onTriggered: island.glanceActive = false
          }
          onGlanceHoveredChanged: {
            if (glanceHovered) {
              glanceLeaveTimer.stop()
              if (root.hoverMode === "expand" && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill) island.glanceActive = true
            } else {
              glanceLeaveTimer.restart()
            }
          }

          readonly property bool capsulesHovered: clockHover.hovered || islandPointerHover.hovered || (hoverCapsules && hoverCapsules.hovered)
          property bool capsulesActive: false
          Timer {
            id: capsulesLeaveTimer
            interval: 180
            onTriggered: island.capsulesActive = false
          }
          // A moment's pause before showing, like macOS's hover reveals, so
          // passing over the island doesn't flash the capsules.
          Timer {
            id: capsulesEnterTimer
            interval: root.theme.scaled(80)
            onTriggered: if (root.hoverMode === "capsules" && root.resting) island.capsulesActive = true
          }
          onCapsulesHoveredChanged: {
            if (capsulesHovered) {
              capsulesLeaveTimer.stop()
              if (!island.capsulesActive) capsulesEnterTimer.restart()
            } else {
              capsulesEnterTimer.stop()
              capsulesLeaveTimer.restart()
            }
          }

          Connections {
            target: root
            function onViewChanged() {
              if (root.view !== "rest" && !(root.volumePill && island.capsulesActive)) {
                island.glanceActive = false
                island.capsulesActive = false
                glanceLeaveTimer.stop()
                capsulesLeaveTimer.stop()
                capsulesEnterTimer.stop()
              }
            }
          }
          readonly property bool hasNonMediaActivePill: pills.active !== null && pills.active !== mediaPillItem
          readonly property bool isGlanceExpanded: island.glanceActive && (root.hoverMode === "expand") && island.hasGlanceItems && root.restingFree && !root.downloadPill && !island.hasNonMediaActivePill
          readonly property bool capsulesShown: island.capsulesActive && (root.hoverMode === "capsules") && (root.resting || root.volumePill)
          // How much wider than a bare time the chosen clock format is; the
          // resting pill and the pills that keep the clock in the middle grow by it.
          readonly property real clockExtra: Math.max(0, Math.ceil(clockLabel.advanceWidth || clockMetrics.advanceWidth) + 56 - 100)
          readonly property real baseGlanceWidth: root.settings.notch ? 420 : 440
          readonly property real glanceWidth: glanceBar && glanceBar.neededWidth > 0
            ? Math.min(baseGlanceWidth + clockExtra, Math.max(180, glanceBar.neededWidth))
            : baseGlanceWidth + clockExtra
          readonly property real targetWidth: activeSurface ? activeSurface.islandWidth
            : island.isGlanceExpanded ? island.glanceWidth
            : activePill ? activePill.pillWidth + (activePill.keepsClock ? clockExtra : 0)
              + (activePill.caelestiaNoInset ? 0 : 2 * root.caelestiaPillInset)
            : root.view === "feedback" ? 280
            : root.setup.needsSetup ? (root.setup.warning.length > 24 ? 320 : 250)
            : 100 + clockExtra + (root.settings.notch ? 45 : 16)  // restWider (caelestia: tighter as a pill)
          readonly property real targetHeight: activeSurface ? activeSurface.islandHeight
            : island.isGlanceExpanded ? (root.mediaPill ? root.pillHeight : root.clockHeight)
            : activePill ? activePill.pillHeight
            : root.view === "rest" ? root.clockHeight : 52
          readonly property real targetRadius: activeSurface && activeSurface.cornerRadius > 0 ? activeSurface.cornerRadius
            : activePill && activePill.pillRadius > 0 ? activePill.pillRadius
            : root.surfaceOpen ? 30 : 38
          readonly property real radiusCap: radiusSpring.value
          radius: Math.min(height / 2, root.settings.notch && !root.surfaceOpen ? Math.min(radiusCap, 16) : radiusCap)
          topLeftRadius: root.settings.notch ? 0 : radius
          topRightRadius: root.settings.notch ? 0 : radius
          readonly property bool lifted: root.view === "rest" && clockHover.hovered && !root.settings.notch && !island.isGlanceExpanded && !island.capsulesShown
          // Lifts a touch under the pointer and squishes while pressed, then
          // springs back past its size on release, like the iPhone's island.
          // The springs run in hundredths, as they settle to a tenth of a unit.
          readonly property bool squished: !root.settings.notch && (islandTap.pressed || squishHold.running)
          Timer { id: squishHold; interval: root.theme.motionDuration("press") }
          MotionSpring { id: liftSpring; theme: root.theme; pace: "quick"; target: island.lifted ? 100 : 0 }
          MotionSpring {
            id: pressSpring
            theme: root.theme
            pace: island.squished ? "press" : "standard"
            bounce: island.squished ? 0 : 0.35
            target: island.squished ? 100 : 0
          }
          scale: root.settings.notch ? 1.0 : (1 + liftSpring.value * 0.00018 - pressSpring.value * 0.0003)
          // With the notch the island hangs from the top edge, so it scales from there.
          transformOrigin: root.settings.notch ? Item.Top : Item.Center
          HoverHandler { id: clockHover; enabled: root.view === "rest" }
          HoverHandler {
            id: islandPointerHover
            onHoveredChanged: {
              if (hovered) {
                edgeLeaveTimer.stop()
              } else {
                if (window.edgeRevealed && !revealHover.hovered) edgeLeaveTimer.restart()
              }
            }
          }
          // The black itself is the squircle below; the Rectangle only keeps
          // the radius and clipping the pills and views rely on.
          color: "transparent"
          clip: true
          readonly property var cornerRadii: ({ topLeft: topLeftRadius, topRight: topRightRadius, bottomLeft: radius, bottomRight: radius })
          readonly property string outline: Squircle.path(width, height, cornerRadii, 0.6)
          // The same outline inset half a pixel, so a 1px edge stroke lands
          // inside the shape. Only built while the edge shows, so a resting
          // pill's morphs redraw one outline, not two.
          readonly property string edgeOutline: !islandEdge.visible ? ""
            : root.settings.notch ? Squircle.notchPath(width - 1, height - 1, Math.max(0, radius - 0.5), 10, 0.6)
            : Squircle.path(width - 1, height - 1, ({
                topLeft: Math.max(0, topLeftRadius - 0.5), topRight: Math.max(0, topRightRadius - 0.5),
                bottomLeft: Math.max(0, radius - 0.5), bottomRight: Math.max(0, radius - 0.5) }), 0.6)
          Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: -1
              fillColor: root.theme.background
              Behavior on fillColor { MotionColorAnimation { theme: root.theme } }
              PathSvg { path: island.outline }
            }
          }
          // Width, height and corners ride springs, so a change of mind
          // mid-morph keeps its momentum. Growing, the width leads and the
          // height follows a beat later, each swinging a touch past its size
          // as the Dynamic Island does; shrinking, the height goes first. A
          // pill shrinking back (an activity ending) dips a little under its
          // size before it settles, a shrug; closing a view lands flat.
          // Going from one view to a smaller one is a way back, as quick as a close.
          readonly property bool shrinkingToView: root.switchingSurface && (targetHeight < heightSpring.value - 1 || targetWidth < widthSpring.value - 1)
          readonly property string morphPace: root.surfaceOpen && !shrinkingToView ? "morph" : "collapse"
          MotionSpring { id: widthSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: heightSpring; theme: root.theme; pace: island.morphPace }
          MotionSpring { id: radiusSpring; theme: root.theme; pace: island.morphPace; target: island.targetRadius }
          Timer { id: widthLag; interval: root.theme.morphLag; onTriggered: widthSpring.target = island.targetWidth }
          Timer { id: heightLag; interval: root.theme.morphLag; onTriggered: heightSpring.target = island.targetHeight }
          // A view settles its height over a few frames as it lays out; a
          // lag already counting keeps counting and lands on the latest
          // size, so the height still trails the width by one beat.
          readonly property bool shrugs: !root.surfaceOpen && heightSpring.value <= 120
          onTargetWidthChanged: {
            widthSpring.bounce = targetWidth > widthSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetWidth < widthSpring.value) { if (!widthLag.running) widthLag.start(); return }
            widthLag.stop()
            widthSpring.target = targetWidth
          }
          onTargetHeightChanged: {
            heightSpring.bounce = targetHeight > heightSpring.value && !root.switchingSurface ? root.theme.morphBounce : shrugs ? root.theme.shrugBounce : 0
            if (targetHeight > heightSpring.value) { if (!heightLag.running) heightLag.start(); return }
            heightLag.stop()
            heightSpring.target = targetHeight
          }
          Component.onCompleted: {
            widthSpring.target = widthSpring.value = targetWidth
            heightSpring.target = heightSpring.value = targetHeight
          }
          width: Math.max(40, widthSpring.value)
          height: Math.max(28, heightSpring.value)

          function tap(position) {
            feedbackTimer.stop()
            if (island.activePill) island.activePill.clicked(position)
            else if (root.view === "rest" && root.setup.needsSetup) root.setup.pillClicked()
            else root.view = "controls"
          }

          MouseArea {
            id: islandTap
            anchors.fill: parent
            enabled: root.view === "rest" || root.view === "feedback"
            onPressed: squishHold.restart()
            onClicked: function(mouse) { island.tap(mouse) }
          }

          MultiPointTouchArea {
            id: islandTouch
            anchors.fill: parent
            enabled: islandTap.enabled
            mouseEnabled: false
            maximumTouchPoints: 1
            property bool handled: false
            property bool moved: false
            property bool startedOnNotification: false

            function dispatch(action) {
              Quickshell.execDetached(["hyprctl", "dispatch", action])
            }

            function swipe(point) {
              if (handled) return
              var dx = point.x - point.startX
              var dy = point.y - point.startY
              if (Math.abs(dx) >= 8 || Math.abs(dy) >= 8) {
                moved = true
                touchHold.stop()
              }
              if (Math.abs(dx) >= 32 && Math.abs(dx) > Math.abs(dy) * 1.3) {
                handled = true
                if (startedOnNotification || root.notificationPill) {
                  if (root.notificationPill) root.dismissFeedback()
                  return
                }
                dispatch(dx > 0 ? 'hl.dsp.focus({ workspace = "m-1" })'
                                : 'hl.dsp.focus({ workspace = "m+1" })')
              }
            }

            Timer {
              id: touchHold
              interval: 500
              onTriggered: {
                islandTouch.handled = true
                islandTouch.dispatch('hl.dsp.workspace.toggle_special("special")')
              }
            }

            onPressed: {
              handled = false
              moved = false
              startedOnNotification = root.notificationPill
              touchHold.restart()
            }
            onUpdated: function(points) { if (points.length) swipe(points[0]) }
            onReleased: function(points) {
              touchHold.stop()
              if (!points.length) return
              swipe(points[0])
              if (!handled && !moved) island.tap(points[0])
            }
            onCanceled: touchHold.stop()
            onEnabledChanged: if (!enabled) touchHold.stop()
          }

          // The live activities (see IslandPill); at most one is shown at a time.
          Item {
            id: pills
            anchors.fill: parent
            anchors.leftMargin: active && !active.caelestiaNoInset ? root.caelestiaPillInset : 0
            anchors.rightMargin: anchors.leftMargin
            readonly property Item active: {
              for (var i = 0; i < children.length; i++) if (children[i].shown) return children[i]
              return null
            }
            NotificationPill { host: root; shape: island; anchors.fill: parent }
            VolumeSlider { host: root; anchors.fill: parent }
            OsdPill { host: root; anchors.fill: parent }
            ClipboardPill { host: root; anchors.fill: parent }
            DevicePill { host: root; anchors.fill: parent }
            WorkspacePill { host: root; anchors.fill: parent }
            AddonPills { host: root; anchors.fill: parent }
            RecordingPill { host: root; anchors.fill: parent }
            MediaPill { id: mediaPillItem; host: root; shape: island; anchors.fill: parent }
            DownloadPill { host: root; anchors.fill: parent }
          }

          Binding { id: restingWidthBinding; target: root; property: "restingWidth"; value: island.clockExtra + (root.settings.notch ? 145 : 116) }
          GlanceBar {
            id: glanceBar
            host: root
            shown: island.isGlanceExpanded
            clockWidth: Math.max(clockLabel.width, clockLabel.advanceWidth || clockMetrics.advanceWidth)
            anchors.fill: parent
          }

          IslandLabel { id: clockLabel; host: root; pill: island.activePill; anchors.centerIn: parent }
          TextMetrics { id: clockMetrics; font: clockLabel.font; text: root.clockStacked ? root.clockWidestText : root.clockText }

          Views { id: views; host: root; anchors.fill: parent }
        }
        // A faint light edge around the open island (and banners like
        // notifications), so the fill still reads against a matching
        // wallpaper; fainter on the resting pill while it's lifted.
        Item {
          id: islandEdge
          x: island.x
          y: island.y
          width: island.width
          height: island.height
          scale: island.scale
          transformOrigin: island.transformOrigin
          readonly property bool prominent: root.surfaceOpen || root.view === "feedback"
          opacity: prominent ? 1 : (island.lifted || island.isGlanceExpanded) ? 0.6 : 0
          visible: opacity > 0.01
          Behavior on opacity { MotionAnimation { theme: root.theme; pace: islandEdge.prominent || island.lifted || island.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
          Shape {
            anchors.fill: parent
            anchors.margins: 0.5
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
              strokeWidth: 1
              // Same hairline as open-view chrome (cards, wells), so banners
              // don't read brighter than an expanded island.
              strokeColor: root.theme.hairline
              fillColor: "transparent"
              PathSvg { path: island.edgeOutline }
            }
          }
        }

        MediaSatellitePill {
          id: satellitePill
          host: root
          shape: island
          hasMediaInGlance: glanceBar ? (glanceBar.left1Kind === "media" || glanceBar.left2Kind === "media"
            || glanceBar.right1Kind === "media" || glanceBar.right2Kind === "media") : false
        }
        }
      }

      // The strip Hyprland keeps free for the resting island, so tiled windows
      // start under it. Fixed, so views opening and the morph never move the
      // windows; it goes while the island is hidden for good (bar off, or an
      // auto-hide), not with edgeRevealed or an open view. A window of its own
      // because the island's is full-screen with no exclusive zone. An island
      // that follows the focused monitor reserves on all of them, or every
      // change of focus would re-tile two monitors.
      PanelWindow {
        screen: window.screen
        visible: (window.visible || !root.outputPinned) && root.settings.reserveSpace && !root.barHidden && !window.autoHideCondition
        color: "transparent"
        anchors { top: true; left: true; right: true }
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: Math.ceil(((root.settings.notch ? 0 : 8) + root.clockHeight) * root.uiScale)
        implicitHeight: exclusiveZone
        // Nothing to click: the island's own window is above it.
        mask: Region {}
        WlrLayershell.namespace: "eshos-island-reserve"
        WlrLayershell.layer: WlrLayer.Top
      }
    } }
  }

  // A shadow under the island, there while a view is open.
  component IslandShadow: RectangularShadow {
    required property Item shape
    x: shape.x
    y: shape.y
    width: shape.width
    height: shape.height
    radius: shape.radius
    opacity: root.surfaceOpen ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen ? "morph" : "exit"; curve: "fade" } }
  }

  // With the notch, a concave corner either side of the island where it
  // meets the top edge; `mirrored` is the right one.
  component NotchEar: Shape {
    id: ear
    required property Item shape
    property bool mirrored: false
    readonly property real r: 10
    visible: root.settings.notch && shape.y > -r
    x: mirrored ? shape.x + shape.width - 0.5 : shape.x - r
    y: shape.y
    width: r + 0.5
    height: r
    property real edgeOpacity: (root.surfaceOpen || root.view === "feedback") ? 1 : (shape.lifted || shape.isGlanceExpanded) ? 0.6 : 0
    Behavior on edgeOpacity { MotionAnimation { theme: root.theme; pace: root.surfaceOpen || root.view === "feedback" || shape.isGlanceExpanded ? "morph" : "exit"; curve: "fade" } }
    // Drawn as the island is, so the two edges antialias alike where they meet.
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeWidth: -1
      fillColor: root.theme.background
      PathSvg {
        readonly property real r: ear.r
        path: ear.mirrored
          ? "M 0 0 L 0 " + r + " L 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0 Z"
          : "M " + (r + 0.5) + " 0 L " + (r + 0.5) + " " + r + " L " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0 Z"
      }
    }
    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      opacity: ear.edgeOpacity
      visible: opacity > 0.01
      ShapePath {
        strokeWidth: 1
        strokeColor: root.theme.hairline
        fillColor: "transparent"
        PathSvg {
          readonly property real r: ear.r
          path: ear.mirrored
            ? "M 0.5 " + r + " A " + r + " " + r + " 0 0 1 " + (r + 0.5) + " 0"
            : "M " + r + " " + r + " A " + r + " " + r + " 0 0 0 0 0"
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/Addons.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/Addons.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io

// Addons: niche features kept out of the core, each switched on in Settings →
// Addons and kept in its own folder here. An addon's files are only read
// while it's enabled: its root (an Addon) is loaded from its file then, and
// everything it adds to the island is declared inside that root.
Item {
  id: addons
  required property var host
  required property var settings

  // Each addon: id, name, icon (and its color, and optionally iconLayers drawn
  // in its place, see PaneIcon), description, whether it starts enabled, its
  // root file (relative to this folder), and its options
  // ({ key, label, detail, type: "switch" | "popup" | "segmented" | "text",
  // default, choices, placeholder, icon (a text field's leading glyph) }).
  // `describedWith` ({ key, text }) shows that option in the description
  // once it's set, `text`'s %1 standing for its value. Its views' keybindings are tagged with its id in
  // companion/bindings.sh. `zone` offers the addon as a zone of the control
  // center (what it shows is the addon's own first view or Settings page, or
  // a `zone` it draws, see Addon.qml): `true` for a zone named for the addon,
  // else { title, minWidth } to name it differently, and to size it where the
  // view's own width (less its padding) isn't what a column needs; it is
  // shown only in columns at least `minWidth` wide. An addon with several
  // lists them as `zones: [{ key, title, about, minWidth, editable }]`, `about`
  // being its line in the add panel (else the addon's description).
  // A new addon gets its zone with this one line, `zone: true`, none in its
  // own files. Meetings, Keyboard Layout and Ask AI have none: nothing of
  // theirs but a pill or a one-off answer is on screen to put in a column.
  readonly property var entries: [
    { id: "weather", name: "Weather", icon: "󰖐", color: "#1f8ef1", default: false, source: "weather/WeatherAddon.qml",
      zone: { minWidth: 320 },
      iconLayers: [
        { circle: true, color: "#ffd60a", x: 0.65, y: 0.37, size: 0.36 },
        { glyph: "󰅟", color: "#ffffff", opacity: 0.9, x: 0.45, y: 0.57, size: 0.74 }
      ],
      description: "Current conditions for your city, or where you are (found from your IP address)",
      describedWith: { key: "city", text: "Current conditions in %1" },
      options: [
        { key: "city", label: "City", detail: "Looked up on Open-Meteo", type: "text", default: "", placeholder: "e.g. Lisbon", icon: "󰟙" },
        // Off to keep an empty City from asking a third party where you are.
        { key: "autoLocate", label: "Detect my location", detail: "No city set: asks get.geojs.io (or ipwho.is) once, with your IP", type: "switch", default: false },
        { key: "fahrenheit", label: "Temperature", detail: "Unit shown on the pill", type: "segmented", default: false,
          choices: [{ label: "°C", value: false }, { label: "°F", value: true }] }
      ] },
    { id: "calendar", name: "Calendar", icon: "󰃭", color: "#f7f7f7", default: false, source: "calendar/CalendarAddon.qml",
      zone: { minWidth: 400 },
      iconLayers: [
        { rect: true, color: "#f2564f", x: 0.5, y: 0.13, width: 1, height: 0.36 },
        { date: "month", color: "#ffffff", weight: Font.Bold, x: 0.5, y: 0.17, size: 0.2 },
        { date: "day", color: "#2c2c2e", weight: Font.Light, x: 0.5, y: 0.63, size: 0.56 }
      ],
      description: "Your month and the day's events",
      options: [
        { key: "urls", label: "Calendars", detail: "ICS links, separated by spaces", type: "text", default: "", placeholder: "https://…/basic.ics" }
      ] },
    { id: "zapfast", name: "ZapFast Calls", icon: "󰏲", color: "#25d366", default: true, source: "zapfast/ZapFastAddon.qml",
      description: "A ringing ZapFast (WhatsApp) call on the island",
      options: [
        { key: "log", label: "ZapFast log", detail: "Where calls are read from; empty for ZapFast's own", type: "text", default: "", placeholder: "~/.local/state/zapfast/zapfast.log" }
      ] },
    { id: "polkit", name: "Password Prompt", icon: "󰌾", color: "#5e5ce6", default: true, source: "polkit/PolkitAddon.qml",
      description: "The password prompt for privileged actions, in the island" },
    { id: "audio", name: "Audio", icon: "󰕾", color: "#cba6f7", default: true, source: "audio/AudioAddon.qml",
      description: "Output volume from 0 to 150%, mute and outputs (show audio)" },
    { id: "voxtype", name: "Voxtype", icon: "󰍬", color: "#ff453a", default: true, source: "voxtype/VoxtypeAddon.qml",
      description: "Dictation (Voxtype) recording and transcribing on the island" },
    { id: "updates", name: "Updates", icon: "󰚰", color: "#ff9f0a", default: true, source: "updates/UpdatesAddon.qml",
      description: "Tells you about pending system updates, and greys out the Control Center's update button when there are none" },
    { id: "storage", name: "Storage", icon: "󰋊", color: "#f97316", default: true, source: "storage/StorageAddon.qml",
      description: "What takes up this disk, as a dithered bar with a cleanup suggestion (show storage)",
      options: [
        { key: "demo", label: "Reference data", detail: "Show the reference design's numbers instead of this machine's", type: "switch", default: false }
      ] },
    { id: "faceunlock", name: "Face Unlock", icon: "󰱻", color: "#30d158", default: true, source: "faceunlock/FaceUnlockAddon.qml",
      description: "The face scan (Glance) on the island, for sudo and the lock screen" },
    { id: "terminal", name: "Activities", icon: "󰆍", color: "#1c1c1e", default: true, source: "terminal/TerminalAddon.qml",
      description: "Installs, updates and other menu commands, on the island" },
    { id: "onboarding", name: "Onboarding", icon: "󰒓", color: "#8e8e93", default: true, source: "onboarding/OnboardingAddon.qml",
      description: "First-login setup: face unlock, internet, updates and sign-ins" },
    // Before the timer, so a call holds the island over a countdown.
    { id: "meetings", name: "Meetings", icon: "󰏲", color: "#30d158", default: false, source: "meetings/MeetingsAddon.qml",
      description: "Calls on the island, with mute and hang up",
      options: [
        { key: "teams", label: "Teams", detail: "Calls and meetings, in the app or a browser", type: "switch", default: true },
        { key: "zoom", label: "Zoom", detail: "Meetings, in the app or a browser", type: "switch", default: true },
        { key: "meet", label: "Google Meet", detail: "Meetings in a browser", type: "switch", default: true },
        { key: "discord", label: "Discord", detail: "Calls and voice channels, in the app or a browser", type: "switch", default: false },
        { key: "slack", label: "Slack", detail: "Huddles, in the app or a browser", type: "switch", default: true }
      ] },
    { id: "timer", name: "Timer", icon: "󰔛", color: "#1c1c1e", default: false, source: "timer/TimerAddon.qml",
      zone: { minWidth: 340 },
      iconLayers: [
        { rect: true, color: "#ff9f0a", x: 0.5, y: 0.13, width: 0.2, height: 0.08, radius: 0.5 },
        { circle: true, color: "#ff9f0a", x: 0.5, y: 0.56, size: 0.68 },
        { circle: true, color: "#1c1c1e", x: 0.5, y: 0.56, size: 0.52 },
        { rect: true, color: "#ffffff", x: 0.5, y: 0.47, width: 0.07, height: 0.2, radius: 0.5 },
        { circle: true, color: "#ffffff", x: 0.5, y: 0.56, size: 0.1 }
      ],
      description: "A countdown on the island" },
    { id: "stats", name: "System Stats", icon: "󰓅", color: "#232325", default: true, source: "stats/StatsAddon.qml",
      zone: { minWidth: 300 },
      // Activity Monitor's: a red and a blue wave either side of a line,
      // over a faint grid.
      iconLayers: [1, 2, 3, 4, 5, 6, 7].reduce(function(grid, n) {
        return grid.concat([
          { rect: true, color: "#ffffff", opacity: 0.07, x: 0.5, y: n / 8, width: 1, height: 0.01 },
          { rect: true, color: "#ffffff", opacity: 0.07, x: n / 8, y: 0.5, width: 0.01, height: 1 }
        ])
      }, []).concat([
        { line: wave(-1, [0.22, 0.34, 0.49, 0.63, 0.76], [0.07, 0.15, 0.25, 0.12, 0.15]), color: "#ff6b5e", fill: true },
        { line: wave(1, [0.3, 0.42, 0.55, 0.67, 0.77], [0.08, 0.17, 0.27, 0.15, 0.08]), color: "#3d8bff", fill: true },
        { rect: true, color: "#ff6b5e", x: 0.5, y: 0.492, width: 1, height: 0.03 },
        { rect: true, color: "#3d8bff", x: 0.5, y: 0.518, width: 1, height: 0.025 }
      ]),
      description: "Live CPU, memory, GPU, and disk use" },
    { id: "displays", name: "Displays", icon: "󰖨", color: "#cba6f7", default: true, source: "displays/DisplaysAddon.qml",
      zone: { minWidth: 480 },
      // macOS's: a white sun, a disc ringed by eight rounded rays.
      iconLayers: [{ circle: true, color: "#ffffff", x: 0.5, y: 0.5, size: 0.32 }]
        .concat([0, 1, 2, 3, 4, 5, 6, 7].map(function(i) {
          var a = i * Math.PI / 4, c = Math.cos(a), s = Math.sin(a)
          return { line: [[0.5 + 0.25 * c, 0.5 + 0.25 * s], [0.5 + 0.33 * c, 0.5 + 0.33 * s]], color: "#ffffff", width: 0.075 }
        })),
      description: "Arrange monitors and set their modes" },
    // After Displays, so its "keep these settings?" countdown stays ahead.
    // Its settings are in the eshOS menu (Setup > Pilot).
    { id: "pilot", name: "Pilot", icon: "󰇀", color: "#0a84ff", default: true, source: "pilot/PilotAddon.qml",
      description: "Say or type what to do on screen, on the island (Super + .)" },
    { id: "tray", name: "System Tray", icon: "󰀻", color: "#5e5ce6", default: false, source: "tray/TrayAddon.qml",
      zone: { minWidth: 260 },
      iconLayers: [
        { rect: true, color: "#ffffff", opacity: 0.95, x: 0.5, y: 0.26, width: 0.8, height: 0.14, radius: 0.5 },
        { circle: true, color: "#34c759", x: 0.56, y: 0.26, size: 0.07 },
        { circle: true, color: "#ff9f0a", x: 0.68, y: 0.26, size: 0.07 },
        { circle: true, color: "#5e5ce6", x: 0.8, y: 0.26, size: 0.07 },
        { rect: true, color: "#ffffff", opacity: 0.95, x: 0.66, y: 0.61, width: 0.52, height: 0.46, radius: 0.16 },
        { rect: true, color: "#c7c7cc", x: 0.66, y: 0.47, width: 0.34, height: 0.05, radius: 0.5 },
        { rect: true, color: "#5e5ce6", x: 0.66, y: 0.61, width: 0.44, height: 0.12, radius: 0.3 },
        { rect: true, color: "#ffffff", x: 0.66, y: 0.61, width: 0.34, height: 0.05, radius: 0.5 },
        { rect: true, color: "#c7c7cc", x: 0.66, y: 0.75, width: 0.34, height: 0.05, radius: 0.5 }
      ],
      description: "Apps tray icons and menus" },
    { id: "github", name: "Contributions", icon: "󰊤", color: "#24292f", default: true, source: "github/GithubAddon.qml",
      description: "A year of GitHub and GitLab contributions as one graph (SUPER + G)" },
    { id: "tailscale", name: "Tailscale", icon: "󰌷", color: "#4f8ef7", default: true, source: "tailscale/TailscaleAddon.qml",
      description: "Your tailnet devices: who is online, their IPs and names (show tailscale)" },
    { id: "keyboard", name: "Keyboard Layout", icon: "󰌌", color: "#30b0c7", default: false, source: "keyboard/KeyboardAddon.qml",
      iconLayers: [{ rect: true, color: "#ffffff", x: 0.5, y: 0.55, width: 0.8, height: 0.5, radius: 0.16 }]
        .concat([0.41, 0.55].reduce(function(keys, y) {
          return keys.concat([0.23, 0.365, 0.5, 0.635, 0.77].map(function(x) {
            return { rect: true, color: "#a9bcc2", x: x, y: y, width: 0.1, height: 0.09, radius: 0.25 }
          }))
        }, []))
        .concat([{ rect: true, color: "#a9bcc2", x: 0.5, y: 0.69, width: 0.5, height: 0.09, radius: 0.4 }]),
      description: "Show the layout on the pill when it changes" },
    // All Models' robot; its Settings pane takes the picked agent's logo.
    { id: "agents", name: "Agents", icon: "󰚩", color: "#5e5ce6", default: false, source: "agents/AgentsAddon.qml",
      zone: { minWidth: 340 },
      description: "Agent limits, daily tokens, and Claude Code at work",
      options: [
        { key: "live", label: "Live Activity", detail: "Claude Code's steps on the island while it works", type: "switch", default: true },
        { key: "agent", label: "Agent", detail: "Usage read by eshOS's agent collectors", type: "popup", default: "claude",
          choices: [{ label: "Claude", value: "claude" }, { label: "Codex", value: "codex" }, { label: "All Models", value: "all" }] }
      ] },
    { id: "ask", name: "Ask AI", icon: "󰚩", color: "#000000", default: true, source: "ask/AskAddon.qml",
      // Siri's: a glass sphere on black, with a ribbon of light across it,
      // white in the middle and tinted orange and blue at its edges.
      iconLayers: [
        { circle: true, color: "#e5e5ea", opacity: 0.9, x: 0.5, y: 0.5, size: 0.78 },
        { circle: true, color: "#7c7c82", x: 0.5, y: 0.5, size: 0.75 },
        { circle: true, color: "#2c2c2e", opacity: 0.75, x: 0.5, y: 0.47, size: 0.62 },
        { circle: true, color: "#ffffff", opacity: 0.12, x: 0.42, y: 0.32, size: 0.3 },
        siriWave(0.2, 0.8, 0.012, "#ff9f0a", 0.45, 0.035),
        siriWave(0.2, 0.8, -0.012, "#cba6f7", 0.45, 0.035),
        siriWave(0.16, 0.84, 0, "#ffffff", 0.3, 0.09),
        siriWave(0.24, 0.76, 0, "#ffffff", 0.55, 0.045),
        siriWave(0.34, 0.66, 0, "#ffffff", 0.95, 0.03)
      ],
      description: "Answers launcher questions in the island",
      options: [
        { key: "with", label: "Ask With", detail: "Uses the command-line tool you're signed in to", type: "popup", default: "claude",
          choices: [{ label: "Claude", value: "claude" }, { label: "Codex", value: "codex" }, { label: "Gemini", value: "gemini" }] },
        { key: "geminiModel", label: "Gemini Model", detail: "Speed and reasoning profile", type: "popup", default: "gemini-3.8-flash-low", visibleWith: "gemini",
          choices: [
            { label: "Gemini 3.8 Flash Low (Fastest)", value: "gemini-3.8-flash-low" },
            { label: "Gemini 3.8 Flash Medium (Balanced)", value: "gemini-3.8-flash-medium" },
            { label: "Gemini 3.8 Flash High (Deep Thinking)", value: "gemini-3.8-flash-high" }
          ] },
        { key: "claudeModel", label: "Claude Model", detail: "Model profile for Claude", type: "popup", default: "haiku", visibleWith: "claude",
          choices: [
            { label: "Claude Haiku (Fastest)", value: "haiku" },
            { label: "Claude Sonnet (Balanced)", value: "sonnet" },
            { label: "Claude Opus (Deep Thinking)", value: "opus" }
          ] },
        { key: "codexModel", label: "Codex Model", detail: "Model profile for Codex", type: "popup", default: "gpt-5.6-terra", visibleWith: "codex",
          choices: [
            { label: "GPT-5.6 Luna (Fastest)", value: "gpt-5.6-luna" },
            { label: "GPT-5.6 Terra (Balanced)", value: "gpt-5.6-terra" },
            { label: "GPT-5.6 Sol (Deep Thinking)", value: "gpt-5.6-sol" },
            { label: "GPT-6 Sol (Next-Gen)", value: "gpt-6-sol" }
          ] },
        { key: "menuSearch", label: "eshOS Menu", detail: "Also search and ask from the eshOS menu", type: "switch", default: false }
      ] }
  ]

  // A smooth wave off the icon's middle line, rising (sign -1) or falling,
  // with a bump of each height at each x; for the System Stats icon.
  function wave(sign, centers, heights) {
    var points = [[0, 0.5]]
    for (var x = 0; x <= 1.0001; x += 0.0125) {
      var y = 0
      for (var i = 0; i < centers.length; i++) y += heights[i] * Math.exp(-Math.pow((x - centers[i]) / 0.042, 2))
      points.push([x, 0.5 + sign * Math.min(0.34, y)])
    }
    points.push([1, 0.5])
    return points
  }
  // Part of Siri's ribbon of light, from x `from` to `to`, shifted down by
  // `dy`: an S across the sphere, for the Ask AI icon.
  function siriWave(from, to, dy, color, opacity, width) {
    var points = []
    for (var x = from; x <= to + 0.0001; x += 0.01)
      points.push([x, 0.54 + dy - 0.045 * Math.sin((x - 0.2) / 0.6 * 2 * Math.PI)])
    return { line: points, color: color, opacity: opacity, width: width }
  }
  function entry(id) {
    for (var i = 0; i < entries.length; i++) if (entries[i].id === id) return entries[i]
    return null
  }
  function isEnabled(id) {
    var saved = settings.addons || {}
    if (saved[id] !== undefined) return !!saved[id]
    var e = entry(id)
    return !!(e && e.default)
  }
  function setEnabled(id, on) {
    var next = Object.assign({}, settings.addons || {})
    next[id] = !!on
    settings.addons = next
  }
  function option(id, key) {
    var saved = (settings.addonOptions || {})[id] || {}
    if (saved[key] !== undefined) return saved[key]
    var e = entry(id)
    var options = e && e.options || []
    for (var i = 0; i < options.length; i++) if (options[i].key === key) return options[i].default
    return undefined
  }
  function setOption(id, key, value) {
    var next = Object.assign({}, settings.addonOptions || {})
    next[id] = Object.assign({}, next[id] || {})
    next[id][key] = value
    settings.addonOptions = next
  }

  // Ask AI was core, set by `askAi` ("claude", "chatgpt" for Codex, or
  // "none" for off): carried over once to its addon, then cleared. Late,
  // so the addon settings it fills in are loaded first.
  Connections {
    target: addons.settings
    function onAskAiChanged() { Qt.callLater(addons.migrateAsk) }
  }
  function migrateAsk() {
    var old = settings.askAi
    if (!old) return
    if ((settings.addons || {}).ask === undefined) setEnabled("ask", old !== "none")
    if (old === "claude" && ((settings.addonOptions || {}).ask || {}).with === undefined) setOption("ask", "with", "claude")
    settings.askAi = ""
  }

  // A disabled addon's keybindings are switched off in island-bindings.lua,
  // their keys kept (see companion/bindings.sh). Synced on start and on
  // each change; the script does nothing when the list is unchanged.
  readonly property string enabledIds: entries.filter(function(e) { return addons.isEnabled(e.id) })
    .map(function(e) { return e.id }).join(",")
  onEnabledIdsChanged: syncBindings()
  Component.onCompleted: { syncBindings(); Qt.callLater(migrateAsk) }
  property bool bindingsStale: false
  Process {
    id: bindingSync
    onExited: if (addons.bindingsStale) addons.syncBindings()
  }
  function syncBindings() {
    if (bindingSync.running) { bindingsStale = true; return }
    bindingsStale = false
    bindingSync.command = ["bash", host.setup.companionDir + "/bindings.sh", "addons", enabledIds]
    bindingSync.running = true
  }

  // The enabled addons' roots, in registry order.
  property var loaded: []
  function collect() {
    var roots = []
    for (var i = 0; i < slots.count; i++) {
      var slot = slots.itemAt(i)
      if (slot && slot.item) roots.push(slot.item)
    }
    loaded = roots
  }
  Repeater {
    id: slots
    model: addons.entries
    delegate: Loader {
      id: slot
      required property var modelData
      readonly property bool wanted: addons.isEnabled(modelData.id)
      onWantedChanged: load()
      Component.onCompleted: load()
      function load() {
        if (!wanted) { source = ""; return }
        // Already made: onWantedChanged and Component.onCompleted both call
        // this, and making it again drops the root that zones, pages and the
        // sampler already hold.
        if (item) return
        var e = modelData
        slot.setSource(String(Qt.resolvedUrl(e.source)).replace(/^qs:/, "file:"), {
          host: addons.host,
          addon: {
            id: e.id, name: e.name,
            option: function(key) { return addons.option(e.id, key) },
            setOption: function(key, value) { addons.setOption(e.id, key, value) }
          }
        })
      }
      onItemChanged: addons.collect()
    }
  }

  // An enabled addon's root by id, or null.
  function root(id) {
    for (var i = 0; i < loaded.length; i++) if (loaded[i].addon.id === id) return loaded[i]
    return null
  }

  // The enabled addons' launcher rows for the typed text (see Addon.qml),
  // and what they add to its placeholder.
  function launcherRows(text) {
    var rows = []
    for (var i = 0; i < loaded.length; i++) {
      var row = loaded[i].launcherRow(text)
      if (row) rows.push(Object.assign({ addonRow: true }, row))
    }
    return rows
  }
  readonly property var launcherHints: loaded.map(function(own) { return own.launcherHint })
    .filter(function(hint) { return hint !== "" })

  // The live activity on the island now, if an addon's: the feedback kind
  // "addon:<id>" names it.
  function pillFor(kind) {
    if (String(kind).indexOf("addon:") !== 0) return null
    var id = String(kind).slice(6)
    for (var i = 0; i < loaded.length; i++)
      if (loaded[i].addon.id === id && loaded[i].pill) return loaded[i]
    return null
  }

  // The addon whose ongoing activity holds the resting island, if any: the
  // first in registry order with `ongoing` set, one asking (`pillAsks`)
  // before the rest.
  readonly property var ongoing: {
    var first = null
    for (var i = 0; i < loaded.length; i++) {
      if (!loaded[i].ongoing || !loaded[i].pill) continue
      if (loaded[i].pillAsks) return loaded[i]
      if (!first) first = loaded[i]
    }
    return first
  }

  // Every enabled addon's views, and its control center tiles keyed
  // "<addon id>.<tile key>".
  readonly property var views: {
    var result = []
    for (var i = 0; i < loaded.length; i++) result = result.concat(loaded[i].views || [])
    return result
  }
  readonly property var tiles: {
    var result = []
    for (var i = 0; i < loaded.length; i++) {
      var own = loaded[i].tiles || []
      for (var j = 0; j < own.length; j++)
        result.push(Object.assign({}, own[j], { key: loaded[i].addon.id + "." + own[j].key }))
    }
    return result
  }
  // Every enabled addon's Settings panes, in registry order.
  readonly property var settingsPages: {
    var result = []
    for (var i = 0; i < loaded.length; i++) {
      // Drawn with its addon's icon unless it has its own.
      var own = entry(loaded[i].addon.id)
      result = result.concat((loaded[i].settingsPages || []).map(function(page) {
        return Object.assign({ icon: own.icon, color: own.color, iconLayers: own.iconLayers }, page)
      }))
    }
    return result
  }
  function settingsPage(title) {
    for (var i = 0; i < settingsPages.length; i++) if (settingsPages[i].title === title) return settingsPages[i]
    return null
  }
  function tileFor(key) {
    for (var i = 0; i < tiles.length; i++) if (tiles[i].key === key) return tiles[i]
    return null
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/menu/EshosMenu.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/menu/EshosMenu.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"
import "../../components/IconSource.js" as IconSource
// eshOS's own menu model: parsing, merging your overrides, conditions,
// labels, and search ranking all behave exactly like its menu.
import "file:///usr/share/eshos/shell/plugins/menu/MenuModel.js" as MenuModel
import "file:///usr/share/eshos/shell/services/AppSearch.js" as AppSearch
import "../../components/FuzzySearch.js" as FuzzySearch  // caelestia: fuzzy search

// The eshOS menu in the island: eshOS's default menu merged with your
// ~/.config/eshos/extensions/eshos-menu.jsonc. Enter (or →) opens a
// submenu or runs an entry; Esc, ←, or Backspace on an empty search goes
// back (Esc at the top closes). Searching covers the current menu and
// everything under it, showing where each result lives.
ListPicker {
  id: menu
  placeholder: activeMenu === "root"
    ? (host.addons.option("ask", "menuSearch") ? ["Search"].concat(host.addons.launcherHints).join(" or ") : "Search")
    : MenuModel.pathFor(items_, activeMenu)
  emptyText: "Nothing matches"
  rowHeight: 46
  visibleRows: activeMenu === "root" && query.trim() === "" ? 10 : 9
  items: rows
  onChosen: function(entry) { if (entry && entry.addonRow) entry.run(); else activate(entry) }
  onKeyFilter: function(event) {
    var empty = query === ""
    if (event.key === Qt.Key_Escape && activeMenu !== "root") { goBack(); event.accepted = true }
    else if (empty && (event.key === Qt.Key_Backspace || event.key === Qt.Key_Left) && activeMenu !== "root") { goBack(); event.accepted = true }
    else if (empty && event.key === Qt.Key_Right && selected && (selected.kind === "menu" || selected.kind === "link")) { activate(selected); event.accepted = true }
  }
  onActiveChanged: {
    if (!active) return
    var route = MenuModel.resolveRoute(items_, itemOrder, host.menuRoute || "root")
    activeMenu = MenuModel.item(items_, route) ? route : "root"
    navStack = []
    evaluateGuards()
    // Opened straight at a list submenu: fill it, as walking into it would.
    var opened = MenuModel.item(items_, activeMenu)
    if (opened && opened.provider) loadProvider(activeMenu)
  }

  readonly property string eshosPath: Quickshell.env("ESHOS_PATH") || "/usr/share/eshos"
  property var launcher: null

  // ---------- Menu data ----------

  property var defaultItems: []
  property var userItems: []
  property var items_: ({})
  property var itemOrder: []
  property var whenResults: ({})
  property var checkedResults: ({})
  property var disabledResults: ({})
  property bool guardsPending: false

  FileView {
    id: menuDefaultFile
    path: menu.eshosPath + "/default/eshos/eshos-menu.jsonc"
    watchChanges: true
    printErrors: false
    onLoaded: { menu.defaultItems = MenuModel.parseMenuJsonc((typeof menuDefaultFile.text === "function" ? menuDefaultFile.text() : menuDefaultFile.__text)); menu.rebuild() }
    onFileChanged: reload()
  }
  FileView {
    id: menuUserFile
    path: menu.host.home + "/.config/eshos/extensions/eshos-menu.jsonc"
    watchChanges: true
    printErrors: false
    onLoaded: { menu.userItems = MenuModel.parseMenuJsonc((typeof menuUserFile.text === "function" ? menuUserFile.text() : menuUserFile.__text)); menu.rebuild() }
    onLoadFailed: { menu.userItems = []; menu.rebuild() }
    onFileChanged: reload()
  }

  function rebuild() {
    var merged = MenuModel.mergeMenuSources(defaultItems, userItems)
    items_ = merged.items
    itemOrder = merged.itemOrder
    mergeApps()
    evaluateGuards()
  }

  readonly property bool searchApps: !!host.settings.menuApps && !!launcher && typeof MenuModel.mergeAppRows === "function"
  readonly property var hiddenApps: launcher ? launcher.hiddenIds : ({})
  onSearchAppsChanged: mergeApps()
  onHiddenAppsChanged: mergeApps()
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { menu.mergeApps() }
  }
  function mergeApps() {
    if (typeof MenuModel.mergeAppRows !== "function") return
    var rows = []
    if (searchApps) {
      var hidden = hiddenApps
      AppSearch.sortedEntries(DesktopEntries.applications.values || [], "", function(entry) {
        return !!hidden[String(entry.id || "")]
      }).forEach(function(row) {
        var app = row.entry
        var appId = String(app.id || "")
        if (!appId) return
        var subtext = AppSearch.entrySubtext(app)
        var aliases = subtext ? [subtext] : []
        try {
          if (app.keywords && typeof app.keywords.join === "function") aliases = aliases.concat(app.keywords)
        } catch (e) { }
        rows.push({ id: "apps." + appId, parent: "apps", kind: "app", icon: "", appIcon: String(app.icon || ""),
          appId: appId, label: AppSearch.entryName(app), title: "", target: "", description: subtext,
          action: "", provider: "", aliases: aliases, when: "", checked: "", order: 0 })
      })
    }
    var merged = MenuModel.mergeAppRows(items_, itemOrder, rows)
    items_ = merged.items
    itemOrder = merged.itemOrder
  }

  // `when` (show/hide) and `checked` (✓) conditions, run as one batch the
  // way eshOS's menu does. A row only hides on an explicit false.
  Process {
    id: guardProc
    property string collected: ""
    stdout: SplitParser { onRead: function(data) { guardProc.collected += data + "\n" } }
    onExited: function(exitCode, exitStatus) {
      if (exitCode !== 0 || exitStatus !== 0) return
      var nextWhen = ({}), nextChecked = ({}), nextDisabled = ({})
      guardProc.collected.split("\n").forEach(function(line) {
        line = line.trim()
        var colon = line.lastIndexOf(":")
        if (colon < 0) return
        var value = line.substring(colon + 1) === "1"
        var rest = line.substring(0, colon)
        var tagAt = rest.lastIndexOf(":")
        if (tagAt < 0) return
        var id = rest.substring(0, tagAt), tag = rest.substring(tagAt + 1)
        if (tag === "w") nextWhen[id] = value
        else if (tag === "c") nextChecked[id] = value
        else if (tag === "d") nextDisabled[id] = value
      })
      menu.whenResults = nextWhen
      menu.checkedResults = nextChecked
      menu.disabledResults = nextDisabled
      if (menu.guardsPending) Qt.callLater(function() { menu.evaluateGuards() })
    }
  }
  function evaluateGuards() {
    // Process ignores a command change while it is running, so a second
    // evaluation has to wait for the batch in flight rather than be dropped.
    if (guardProc.running) {
      guardsPending = true
      return
    }
    guardsPending = false
    var script = MenuModel.guardScript(items_)
    if (!script) {
      whenResults = ({})
      checkedResults = ({})
      disabledResults = ({})
      return
    }
    guardProc.collected = ""
    guardProc.command = ["bash", "-lc", script]
    guardProc.running = true
  }

  // ---------- Providers (submenus filled at runtime) ----------

  function shellQuote(value) { return "'" + String(value).replace(/'/g, "'\\''") + "'" }
  // Setup > Pilot. `eshos-pilot list X` rows go back to `eshos-pilot set`.
  function pilotList(list, key) {
    return {
      script: "eshos-pilot list " + list + " 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value) { return "eshos-pilot set " + key + " " + menu.shellQuote(value) + " || eshos-notification-send 'Could not change the Pilot setting'" }
    }
  }
  readonly property var pilotProviders: ({
    "pilot-providers": pilotList("providers", "provider"),
    "pilot-models": pilotList("models", "model"),
    "pilot-efforts": pilotList("efforts", "effort"),
    "pilot-dictation": pilotList("dictation", "dictation"),
    "pilot-mics": pilotList("mics", "mic"),
    // The third column is the agent's id when it is connected.
    "pilot-agents": {
      script: "eshos-pilot list agents 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value, current) {
        var verb = value === current ? "disconnect" : "connect"
        return "if e=$(eshos-pilot " + verb + " " + menu.shellQuote(value) + " 2>&1); then eshos-notification-send 'Agent " + verb + "ed' 'Start a new session of it to see the change'; else eshos-notification-send 'Could not " + verb + " the agent' \"$e\"; fi"
      }
    },
    // One row to remove each shortcut, then the stop shortcut.
    "pilot-shortcuts": {
      script: "eshos-pilot keys 2>/dev/null | sed 's/^/Remove /'; s=$(eshos-pilot get stop_shortcut 2>/dev/null) && printf 'Change Stop Shortcut (now %s)\\tstop\\n' \"$(sed 's/SUPER/Super/; s/SHIFT/Shift/; s/CTRL/Ctrl/; s/ALT/Alt/; s/period$/./; s/comma$/,/; s/code:248/AI key/' <<<\"$s\")\"",
      icon: "󰆴",
      iconFor: function(value) { return value === "stop" ? "󰓛" : "󰆴" },
      volatile: true,
      actionFor: function(value) {
        if (value === "stop") return "eshos-pilot keys stop || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"
        return "eshos-pilot keys remove " + menu.shellQuote(value) + " && hyprctl reload || eshos-notification-send 'Could not remove the shortcut'"
      }
    }
  })
  readonly property var providers: (Object.assign({
    "fonts": {
      script: "current=$(eshos-font-current 2>/dev/null); eshos-font-list 2>/dev/null | while read -r f; do [[ -z $f ]] && continue; printf '%s\\t%s\\t%s\\n' \"$f\" \"$f\" \"$current\"; done",
      icon: "",
      actionFor: function(value) { return "eshos-font-set " + menu.shellQuote(value) }
    },
    "power-profiles": {
      script: "current=$(powerprofilesctl get 2>/dev/null); eshos-powerprofiles-list 2>/dev/null | while read -r p; do [[ -z $p ]] && continue; printf '%s\\t%s\\t%s\\n' \"$p\" \"$p\" \"$current\"; done",
      icon: "󰐋",
      actionFor: function(value) { return "eshos-powerprofiles-set autodetect " + menu.shellQuote(value) }
    },
    "kernels": {
      script: "current=$(eshos-kernel get 2>/dev/null); eshos-kernel list 2>/dev/null | while read -r k; do [[ -z $k ]] && continue; printf '%s\\t%s\\t%s\\n' \"$k\" \"$k\" \"$current\"; done",
      icon: "\uf17c",
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation \"eshos-kernel set " + menu.shellQuote(value) + "\"" }
    },
    "snapshots": {
      script: "eshos-snapshot list 2>/dev/null | while IFS=$'\\t' read -r n title; do [[ -z $n ]] && continue; printf '%s\\t%s\\t\\n' \"$title\" \"$n\"; done",
      icon: "\udb80\udc6f",
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation \"eshos-snapshot restore " + Number(value) + "\"" }
    },
    "languages": {
      script: "current=$(eshos-language 2>/dev/null); eshos-language list 2>/dev/null | while IFS=$'\\t' read -r name code english; do [[ -z $code ]] && continue; printf '%s\\t%s\\t%s\\t%s\\n' \"$name\" \"$code\" \"$current\" \"$english\"; done",
      icon: "\uf1ab",
      actionFor: function(value) { return "eshos-language " + menu.shellQuote(value) }
    }
  }, pilotProviders))
  Process {
    id: providerProc
    property string menuId: ""
    property string providerKey: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: menu.mergeProviderRows(text, providerProc.menuId, providerProc.providerKey)
    }
    // A submenu opened while a slow list was running is filled after it.
    onExited: {
      var next = menu.waitingProvider
      menu.waitingProvider = ""
      if (next) Qt.callLater(function() { menu.loadProvider(next) })
    }
  }
  property string waitingProvider: ""
  function loadProvider(id) {
    var entry = MenuModel.item(items_, id)
    var spec = entry && entry.provider ? providers[entry.provider] : null
    if (!spec) return
    if (providerProc.running) { waitingProvider = id; return }
    providerProc.menuId = id
    providerProc.providerKey = entry.provider
    providerProc.command = ["bash", "-lc", spec.script]
    providerProc.running = true
  }
  function mergeProviderRows(raw, menuId, providerKey) {
    var spec = providers[providerKey]
    if (!spec) return
    var rows = [], taken = ({})
    String(raw || "").split("\n").forEach(function(line) {
      line = line.trim()
      if (!line) return
      var parts = line.split("\t")
      var label = parts[0] || "", value = parts[1] || parts[0] || "", current = parts[2] || ""
      if (!label) return
      var rowId = menuId + "." + MenuModel.slugify(value)
      while (taken[rowId]) rowId += "-"
      taken[rowId] = true
      rows.push({ id: rowId, parent: menuId, kind: "action", icon: value === current ? "✓" : (spec.iconFor ? spec.iconFor(value) : spec.icon),
        label: label, title: "", target: "", description: "", action: spec.actionFor(value, current),
        provider: "", aliases: [], when: "", checked: "", order: 0 })
    })
    var merged = MenuModel.swapProviderRows(items_, itemOrder, menuId, rows)
    items_ = merged.items
    itemOrder = merged.itemOrder
  }


  // urlShortcuts: name -> URL pairs from ~/.config/eshos/url-shortcuts.json
  property var urlShortcuts: ({})
  FileView {
    id: urlShortcutFile
    path: Quickshell.env("HOME") + "/.config/eshos/url-shortcuts.json"
    watchChanges: true
    printErrors: false
    onLoaded: { try { menu.urlShortcuts = JSON.parse((typeof urlShortcutFile.text === "function" ? urlShortcutFile.text() : urlShortcutFile.__text)) } catch (e) { menu.urlShortcuts = ({}) } }
    onLoadFailed: menu.urlShortcuts = ({})
    onFileChanged: reload()
  }
  Process { id: urlOpener }
  function shortcutRows(q) {
    var needle = String(q || "").trim().toLowerCase()
    if (!needle) return []
    var found = []
    Object.keys(urlShortcuts).forEach(function(name) {
      var at = name.toLowerCase().indexOf(needle)
      if (at < 0) return
      var url = String(urlShortcuts[name])
      found.push({ rank: at === 0 ? 0 : 1, name: name, url: url })
    })
    found.sort(function(a, b) { return a.rank - b.rank || a.name.localeCompare(b.name) })
    return found.map(function(f) {
      return { addonRow: true, key: "url-" + f.name, label: f.name, detail: "Open " + f.url,
        glyph: "\udb80\udf37", tile: "#4f8ef7", ink: "#ffffff",
        run: function() {
          menu.host.view = "rest"
          urlOpener.command = ["bash", "-lc", "sleep 0.15; xdg-open '" + f.url.replace(/'/g, "'\\''") + "'"]
          urlOpener.startDetached()
        } }
    })
  }

  // ---------- Navigation ----------

  property string activeMenu: "root"
  property var navStack: []
  function isVisible(entry) { return MenuModel.isVisible(items_, itemOrder, whenResults, entry, 0) }

  // Newer MenuModel builds slot disabledResults (the `disabled:` guard) into
  // displayRow before the entry, older ones don't. Route through one wrapper
  // so the island runs against either instead of shifting every argument.
  function displayRow(entry, detail, score, section) {
    if (MenuModel.displayRow.length >= 8)
      return MenuModel.displayRow(items_, itemOrder, checkedResults, disabledResults, entry, detail, score, section)
    return MenuModel.displayRow(items_, itemOrder, checkedResults, entry, detail, score)
  }
  // Same for the `disabled:` guard check: older MenuModel builds don't have
  // isDisabled, and their guard script never reports one anyway.
  function entryDisabled(entry) {
    if (typeof MenuModel.isDisabled === "function") return MenuModel.isDisabled(disabledResults, entry)
    return !!(entry && disabledResults[entry.id])
  }

  // The Settings pane uses the same entries, guards and providers as the menu.
  function settingsRows(routes, branch, query) {
    var q = String(query || "").trim()
    var rows = []
    for (var i = 0; i < itemOrder.length; i++) {
      var entry = MenuModel.item(items_, itemOrder[i])
      if (!entry) continue
      var inScope = branch && !q ? entry.parent === branch : routes.some(function(route) {
        if (route.children) return q ? MenuModel.isDescendantOf(items_, entry.id, route.id) : entry.parent === route.id
        return entry.id === route.id || (q && MenuModel.isDescendantOf(items_, entry.id, route.id))
      })
      if (!inScope) continue
      var titleMatches = entry.title && entry.title.toLowerCase().indexOf(q.toLowerCase()) !== -1
      if (q && !titleMatches && !MenuModel.matchesQuery(entry, q, true)) continue
      if (!isVisible(entry)) continue
      var detail = q ? MenuModel.parentPathFor(items_, entry.id) : entry.description
      rows.push(displayRow(entry, detail, entry.order))
    }
    return rows
  }

  function fuzzyFill(results, misses, q) {
    var words = function(entry) { return (entry.aliases || []).concat(entry.searchTerms || [], [entry.id.split(".").pop()]) }
    return FuzzySearch.fill(results, misses, q, {
      strong: function(row) {
        var entry = MenuModel.item(items_, row.itemId)
        return FuzzySearch.strong(q, entry.label, words(entry))
      },
      name: function(entry) { return entry.label },
      extras: words,
      result: function(entry) {
        var row = displayRow(entry, MenuModel.parentPathFor(items_, entry.id), 0)
        row.key = row.itemId
        return row
      }
    })
  }

  readonly property var rows: {
    var q = query.trim()
    var active = MenuModel.item(items_, activeMenu) ? activeMenu : "root"
    var list = []
    var misses = []
    for (var i = 0; i < itemOrder.length; i++) {
      var entry = MenuModel.item(items_, itemOrder[i])
      if (!entry || entry.id === "root") continue
      if (q) {
        if (!MenuModel.isDescendantOf(items_, entry.id, active)) continue
        var shown = isVisible(entry) && !entryDisabled(entry)
        if (!MenuModel.matchesQuery(entry, q, shown)) { if (shown) misses.push(entry); continue }
        list.push(displayRow(entry, MenuModel.parentPathFor(items_, entry.id), MenuModel.searchScore(items_, entry, q)))
      } else {
        if (entry.parent !== active || !isVisible(entry)) continue
        list.push(displayRow(entry, "", entry.order))
      }
    }
    if (q) list.sort(function(a, b) { return a.score !== b.score ? a.score - b.score : a.path.localeCompare(b.path) })
    var results = list.map(function(r) { r.key = r.itemId; return r })
    if (q) results = fuzzyFill(results, misses, q)
    if (q) results = shortcutRows(q).concat(results)
    if (q && host.addons.option("ask", "menuSearch")) {
      var addonRows = host.addons.launcherRows(q)
      var first = addonRows.filter(function(row) { return row.first || !results.length })
      var last = addonRows.filter(function(row) { return first.indexOf(row) === -1 })
      return first.concat(results, last)
    }
    // webSearch: nothing matched, so offer the query as a DuckDuckGo search
    if (q && !list.length && !shortcutRows(q).length) {
      return results.concat([{ addonRow: true, key: "web-search", label: "Search DuckDuckGo", detail: q,
        glyph: "\udb80\udf49", tile: "#de5833", ink: "#ffffff",
        run: function() { menu.run("xdg-open " + menu.shellQuote("https://duckduckgo.com/?q=" + encodeURIComponent(q))) } }])
    }
    return results
  }

  function openMenu(id, push) {
    if (push && id !== activeMenu) navStack = navStack.concat([activeMenu])
    activeMenu = id
    clearSearch()
    var entry = MenuModel.item(items_, id)
    if (entry && entry.provider) loadProvider(id)
  }
  function goBack() {
    if (navStack.length) {
      var previous = navStack[navStack.length - 1]
      navStack = navStack.slice(0, -1)
      openMenu(previous, false)
    } else {
      var entry = MenuModel.item(items_, activeMenu)
      openMenu(entry && entry.parent ? entry.parent : "root", false)
    }
  }

  // Close first so the action lands on your session, not the island.
  Process { id: runner }
  function run(command) {
    host.view = "rest"
    runner.command = ["bash", "-lc", "sleep 0.15; " + command]
    runner.startDetached()
  }
  // Menu actions that would open a separate eshOS overlay open the
  // island's own view instead.
  function nativeView(command) {
    var c = String(command || "")
    if (/^eshos-reminder\s+(-i|--interactive)\s*$/.test(c) || c.indexOf("summon eshos.reminders") !== -1) return "reminder"
    if (c.indexOf("summon eshos.clipboard") !== -1) return "clipboard"
    if (c.indexOf("summon eshos.image-picker") !== -1 && c.indexOf("themes") !== -1) return "themes"
    if (c.indexOf("summon eshos.image-picker") !== -1 && c.indexOf("background") !== -1) return "wallpapers"
    if (/^eshos-menu-keybindings\s*$/.test(c)) return "keybinds"
    var pm = /^eshos-menu-plugin\s+(enable|disable|clone|remove)\s*$/.exec(c)
    if (pm) return "plugin-" + pm[1]
    return ""
  }
  function activate(row) {
    if (!row || row.disabled) return
    // The Apps submenu is a native list in eshOS's menu; the island's
    // launcher covers it.
    if (row.provider === "apps") { host.view = "apps"; return }
    if (row.kind === "app") { if (launcher) launcher.launch({ id: row.appId }); return }
    if (row.kind === "menu" || row.kind === "link") openMenu(row.target || row.itemId, true)
    else if (row.action) { var nv = nativeView(row.action); if (nv) host.view = nv; else run(row.action) }
  }

  row: Component {
    Item {
      id: menuRow
      property var entry: ({})
      property bool selected: false
      readonly property bool isMenu: entry.kind === "menu" || entry.kind === "link"
      readonly property bool isAddon: !!(entry && entry.addonRow)
      readonly property bool isApp: entry.kind === "app"

      Rectangle {
        id: addonTile
        visible: menuRow.isAddon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 28; height: 28; radius: 8
        color: menuRow.isAddon && menuRow.entry.tile ? menuRow.entry.tile : menu.host.theme.fill("subtle")
        Text {
          anchors.centerIn: parent
          visible: menuRow.isAddon
          text: menuRow.isAddon ? String(menuRow.entry.glyph || "") : ""
          color: (menuRow.entry && menuRow.entry.ink) || "#ffffff"
          font.family: menu.host.theme.fontFamily
          font.pixelSize: menu.host.theme.px(15)
        }
      }
      Image {
        id: appIcon
        anchors.centerIn: icon
        width: 24; height: 24
        visible: menuRow.isApp && status === Image.Ready
        source: menuRow.isApp ? IconSource.source(menuRow.entry.appIcon) : ""
        sourceSize.width: 48
        sourceSize.height: 48
        fillMode: Image.PreserveAspectFit
        asynchronous: true
      }
      Text {
        id: icon
        visible: !menuRow.isAddon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: 24
        horizontalAlignment: Text.AlignHCenter
        text: menuRow.isApp ? "󰀻" : String(menuRow.entry.icon || "")
        opacity: appIcon.visible ? 0 : 1
        color: menu.host.theme.muted
        font.family: menuRow.entry.iconFont || menu.host.theme.fontFamily
        font.pixelSize: menu.host.theme.px(17)
      }
      Column {
        anchors.left: menuRow.isAddon ? addonTile.right : icon.right
        anchors.leftMargin: 12
        anchors.right: chevron.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1
        Text {
          width: parent.width
          text: String(menuRow.entry.label || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: menu.host.theme.text
          font.family: menu.host.theme.textFontFamily
          font.letterSpacing: menu.host.theme.tracking(menu.host.theme.textFontFamily, menu.host.theme.size.title3)
          font.pixelSize: menu.host.theme.size.title3
          font.weight: Font.Medium
        }
        Text {
          width: parent.width
          visible: text !== ""
          text: String(menuRow.entry.detail || "")
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: menu.host.theme.muted
          font.family: menu.host.theme.textFontFamily
          font.letterSpacing: menu.host.theme.tracking(menu.host.theme.textFontFamily, menu.host.theme.size.subheadline)
          font.pixelSize: menu.host.theme.size.subheadline
        }
      }
      Text {
        id: chevron
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: menuRow.isMenu
        text: "󰅂"
        color: menu.host.theme.muted
        font.family: menu.host.theme.fontFamily
        font.pixelSize: menu.host.theme.px(16)
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/SettingsView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/SettingsView.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"
import QtQuick.Layouts
import "controls"
import "pages"

Item {
  id: settingsView
  required property var host
  required property var osMenu
  required property var deviceControls

  readonly property var osPages: ({
    "Pilot": { icon: "󰇀", color: "#0a84ff", about: "Choose how Pilot listens, acts and asks for confirmation.", routes: [{ id: "setup.pilot", children: true }] },
    "Appearance": { icon: "󰏘", about: "Themes, wallpaper, fonts and window appearance.", routes: [{ id: "appearance", children: true }, { id: "trigger.toggle.nightlight-on" }, { id: "trigger.toggle.nightlight-off" }] },
    "Keyboard & Input": { icon: "󰌌", about: "Keyboard configuration, compose sequences and input devices.", routes: [{ id: "setup.keyboard", children: true }, { id: "setup.config.xcompose" }, { id: "trigger.hardware.touchpad-on" }, { id: "trigger.hardware.touchpad-off" }, { id: "trigger.hardware.touchpad-haptics" }, { id: "trigger.hardware.touchscreen-on" }, { id: "trigger.hardware.touchscreen-off" }] },
    "Default Apps": { icon: "󰀻", about: "Choose your browser, terminal and editor.", routes: [{ id: "setup.default", children: true }] },
    "Language & Region": { icon: "󰇧", about: "System language, regional formats and time zone.", routes: [{ id: "setup.region", children: true }] },
    "Security": { icon: "󰌆", about: "Sign-in, authentication and remote access.", routes: [{ id: "setup.security", children: true }, { id: "update.password" }, { id: "remove.security.ssh-agent" }] },
    "System": { icon: "󰍹", about: "System updates, hardware and configuration.", routes: [{ id: "update", children: true }, { id: "setup.config" }, { id: "setup.git" }, { id: "setup.onboarding" }, { id: "system.about" }, { id: "system.snapshots" }, { id: "trigger.toggle.crash-capture-on" }, { id: "trigger.toggle.crash-capture-off" }, { id: "trigger.hardware.hybrid-gpu-on" }, { id: "trigger.hardware.hybrid-gpu-off" }] },
    "Network": { routes: [{ id: "setup.network.dns" }, { id: "setup.network.qr" }, { id: "trigger.tailscale" }] },
    "Power & Battery": { routes: [{ id: "trigger.toggle.idle-lock-on" }, { id: "trigger.toggle.idle-lock-off" }, { id: "trigger.toggle.screensaver-on" }, { id: "trigger.toggle.screensaver-off" }] }
  })
  function resetPageScroll() { scroller.contentY = 0 }
  function clearSearch() { searchInput.text = "" }
  property bool active: false
  readonly property var settings: host.settings
  property string currentPage: "General"
  // The shortcuts, for the Addons page's rows too.
  readonly property var keybinds: keybindsPage
  property string searchQuery: ""
  // The core panes, with the enabled addons' own (see addons/Addon.qml)
  // after Addons.
  readonly property var addonPages: host.addons.settingsPages
  readonly property var pages: ["General", "Appearance", "Network", "Bluetooth", "Sound", "Power & Battery", "Keyboard & Input", "Pilot", "Default Apps", "Language & Region", "Security", "System", "Notifications", "Live Activities", "Addons"]
    .concat(addonPages.map(function(page) { return page.title }), ["Keybinds"])
  onPagesChanged: if (pages.indexOf(currentPage) === -1) currentPage = "General"
  readonly property var pageInfo: {
    var info = Object.assign({}, corePageInfo)
    Object.keys(osPages).forEach(function(name) {
      if (!info[name]) info[name] = osPages[name]
    })
    for (var i = 0; i < addonPages.length; i++) {
      var flat = flatAddonIcons[addonPages[i].title] || {}
      info[addonPages[i].title] = { icon: flat.icon || addonPages[i].icon, color: flat.color || addonPages[i].color, layers: addonPages[i].iconLayers || [], about: addonPages[i].about || "", header: addonPages[i].header !== false }
    }
    return info
  }
  // Settings draws its pane icons flat (see PaneIcon); an addon pane whose
  // own icon only reads drawn in layers gets a line glyph and colour here.
  readonly property var flatAddonIcons: ({
    "System Stats": { icon: "󰺢", color: "#8b5cf6" },
    "Displays": { icon: "󰍹", color: "#0ea5e9" }
  })
  readonly property var corePageInfo: ({
    "General": { icon: "󰢻", color: settingsView.host.theme.system.gray, about: "Appearance, motion, and how the pill looks at rest." },
    "Live Activities": { icon: "󰨚", color: "#34c759", about: "Choose what shows up on the pill while it's happening." },
    "Notifications": { icon: "󰂜", color: "#ff3b30", about: "How notification banners appear on the island." },
    "Network": { icon: "󰖩", color: "#cba6f7", about: "Wi-Fi, Ethernet, and VPN connections, and the computer's name on the network." },
    "Bluetooth": { icon: "󰂯", color: "#0ea5e9", about: "Bluetooth and paired devices." },
    "Sound": { icon: "󰕾", color: "#0ea5e9", about: "Choose speakers and microphones and adjust their levels." },
    "Power & Battery": { icon: "󰁹", color: "#34c759", about: "Power profile, battery charging and sleep." },
    "Addons": { icon: "󰐕", color: settingsView.host.theme.system.blue, about: "Extras that stay unloaded until you add them." },
    "Keybinds": { icon: "󰥻", color: settingsView.host.theme.system.gray, about: "Keyboard shortcuts for the island and Hyprland." }
  })
  function pageMatches(page) {
    var query = searchQuery.trim().toLowerCase()
    if (query === "") return true
    var terms = {
      "General": "general time format 12-hour clock style hide automatically appearance display shape island style dynamic island colorful sidebar icons colorful live activities theme accent neutral motion animation speed pill notch style 24-hour clock am pm format date day weekday font typography text size custom autohide hide fullscreen tiling tile eshos menu search apps applications",
      "Live Activities": "live activities now playing media cover sound wave play pause playback track clipboard downloads screen recording record system updates battery charging low bluetooth devices network wifi ethernet volume brightness hud osd workspace workspaces indicator",
      "Notifications": "notifications banner duration stack stacked group buttons actions",
      "Network": "network wifi wi-fi ethernet vpn wireguard openvpn connection connections ip address dns dhcp router gateway hostname password hidden forget networkmanager nmtui",
      "Addons": "addons extensions extras store cart add remove " + host.addons.entries.map(function(addon) {
        return [addon.name, addon.description || ""].concat((addon.options || []).map(function(option) { return option.label || "" })).join(" ")
      }).join(" "),
      "Sound": "sound audio volume mute speakers headphones microphone input output",
      "Bluetooth": "bluetooth wireless devices pair connect",
      "Power & Battery": "power profile battery charging charge limit top up power saver performance balanced sleep stay awake",
      "Keybinds": "keybinds keybindings keyboard shortcuts keys hyprland bindings.lua"
    }
    var addonPage = host.addons.settingsPage(page)
    if (addonPage) terms[page] = page + " " + (addonPage.search || "")
    return String(terms[page] || page).toLowerCase().indexOf(query) !== -1
      || !!(osPages[page] && osMenu.settingsRows(osPages[page].routes, "", query).length)
  }
  readonly property bool hasSearchResults: {
    var query = searchQuery
    if (query === "") return true
    for (var i = 0; i < pages.length; i++) if (pageMatches(pages[i])) return true
    return false
  }

  readonly property color panel: host.theme.background
  readonly property color text: host.theme.text
  readonly property color textMuted: host.theme.secondary
  readonly property color card: host.theme.card
  readonly property color well: host.theme.well
  readonly property color wellHover: host.theme.wellHover
  readonly property color divider: host.theme.hairline
  readonly property color edge: host.theme.hairline
  readonly property color accent: host.theme.accent
  readonly property color accentInk: host.theme.accentText

  readonly property int detailFontSize: host.theme.px(13)
  readonly property int detailCaptionFontSize: host.theme.px(11)
  readonly property int detailTitleFontSize: host.theme.px(22)
  // A pane title's exact weight on Adwaita Sans's weight axis, set with
  // font.weight: Font.Bold (the fallback for fonts without the axis).
  readonly property var titleFontAxes: ({ "wght": 500 })
  // The narrowest a row's pop-up or segmented control gets, so the controls
  // down the right of a group line up on both edges.
  readonly property int controlWidth: 156

  function revealSettingsItem(item) {
    var top = item.mapToItem(groups, 0, 0).y
    var bottom = top + item.height
    if (top < scroller.contentY) scroller.contentY = top
    else if (bottom > scroller.contentY + scroller.height)
      scroller.contentY = Math.min(bottom - scroller.height, Math.max(0, scroller.contentHeight - scroller.height))
  }

  implicitHeight: 672
  onActiveChanged: {
    if (active && host.settingsPage !== "") {
      currentPage = host.settingsPage
      host.settingsPage = ""
    }
    if (active) osMenu.evaluateGuards()
    if (active) Qt.callLater(function() { settingsView.forceActiveFocus() })
    else closePopups()
  }
  // A pane asked for while Settings is open (an addon's shortcut): go to it,
  // or close Settings when it's already the one showing.
  Connections {
    target: settingsView.host
    function onSettingsPageChanged() {
      if (!settingsView.active || settingsView.host.settingsPage === "") return
      if (settingsView.host.settingsPage === settingsView.currentPage) settingsView.host.view = "rest"
      else settingsView.currentPage = settingsView.host.settingsPage
      settingsView.host.settingsPage = ""
    }
  }
  onCurrentPageChanged: {
    closePopups()
    scroller.contentY = 0
    if (active) pageIn.restart()
  }
  // A new pane settles in: up a few pixels as it fades in, as System
  // Settings' panes do, instead of the old one swapping out in place.
  ParallelAnimation {
    id: pageIn
    MotionAnimation { theme: settingsView.host.theme; target: groups; property: "opacity"; from: 0; to: 1; pace: "fade"; curve: "fade" }
    MotionAnimation { theme: settingsView.host.theme; target: groupsShift; property: "y"; from: 6; to: 0; pace: "standard" }
  }
  Keys.onEscapePressed: {
    if (menuButton || fontPickerButton) closePopups()
    else host.view = "controls"
  }
  Shortcut {
    enabled: settingsView.active
    sequences: [StandardKey.Find]
    onActivated: searchInput.forceActiveFocus()
  }
  // The pop-up menu and the font picker share one scrim and close together.
  function closePopups() {
    menuButton = null
    fontPickerButton = null
  }

  RowLayout {
    anchors.fill: parent
    spacing: 0

    // The sidebar runs to the island's edge in a lighter grey of its own.
    // Its outer corners follow the open island's (30, square on top in
    // notch style).
    Rectangle {
      Layout.preferredWidth: 220
      Layout.fillHeight: true
      color: settingsView.host.theme.fill("subtle")
      topLeftRadius: settingsView.settings.notch ? 0 : 30
      bottomLeftRadius: 30
      ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 13
        anchors.topMargin: 16
        anchors.bottomMargin: 16
        spacing: 2
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 30
          Layout.bottomMargin: 12
          radius: settingsView.host.theme.radii.medium
          color: settingsView.host.theme.fill("subtle")
          border.width: searchInput.activeFocus ? 2 : 0
          border.color: settingsView.host.theme.accentFill("ring")
          Text {
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: settingsView.textMuted
            font.family: settingsView.host.theme.fontFamily
            font.pixelSize: settingsView.host.theme.px(14)
          }
          Text {
            anchors.left: parent.left
            anchors.leftMargin: 30
            anchors.verticalCenter: parent.verticalCenter
            visible: searchInput.text === ""
            text: "Search"
            color: settingsView.textMuted
            font.family: settingsView.host.theme.textFontFamily
            font.letterSpacing: settingsView.host.theme.tracking(settingsView.host.theme.textFontFamily, settingsView.host.theme.size.body)
            font.pixelSize: settingsView.host.theme.size.body
          }
          TextInput {
            id: searchInput
            activeFocusOnTab: true
            anchors.left: parent.left
            anchors.leftMargin: 30
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            color: settingsView.text
            font.family: settingsView.host.theme.textFontFamily
            font.letterSpacing: settingsView.host.theme.tracking(settingsView.host.theme.textFontFamily, settingsView.host.theme.size.body)
            font.pixelSize: settingsView.host.theme.size.body
            onTextChanged: {
              settingsView.searchQuery = text
              if (text.trim() === "" || settingsView.pageMatches(settingsView.currentPage)) return
              for (var i = 0; i < settingsView.pages.length; i++) {
                if (settingsView.pageMatches(settingsView.pages[i])) {
                  settingsView.currentPage = settingsView.pages[i]
                  break
                }
              }
            }
            Keys.onEscapePressed: function(event) {
              if (text !== "") { text = ""; event.accepted = true }
              else event.accepted = false
            }
          }
        }
        Flickable {
          id: sidebarScroll
          Layout.fillWidth: true
          Layout.fillHeight: true
          visible: settingsView.hasSearchResults
          contentWidth: width
          contentHeight: sidebarRows.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          clip: true
          function revealSelection() {
            var item = sidebarItems.itemAt(settingsView.pages.indexOf(settingsView.currentPage))
            if (!item || !item.visible) return
            if (item.y < contentY) contentY = item.y
            else if (item.y + item.height > contentY + height)
              contentY = Math.max(0, item.y + item.height - height)
          }
          Connections {
            target: settingsView
            function onCurrentPageChanged() { Qt.callLater(sidebarScroll.revealSelection) }
            function onSearchQueryChanged() { Qt.callLater(sidebarScroll.revealSelection) }
          }
          OverlayScrollbar { flickable: sidebarScroll; parent: sidebarScroll; theme: settingsView.host.theme }
          ColumnLayout {
            id: sidebarRows
            width: sidebarScroll.width
            spacing: 2
            z: 1
            // One highlight for the open pane that glides between the rows.
            Rectangle {
              parent: sidebarScroll.contentItem
              readonly property Item at: sidebarItems.itemAt(settingsView.pages.indexOf(settingsView.currentPage))
              visible: !!at && at.visible
              x: at ? at.x : 0
              y: at ? at.y : 0
              width: at ? at.width : 0
              height: at ? at.height : 0
              radius: 8
              color: settingsView.host.theme.fill("raised")
              Behavior on y { MotionAnimation { theme: settingsView.host.theme; pace: "quick" } }
            }
            Repeater {
              id: sidebarItems
              model: settingsView.pages
              delegate: SidebarItem {
                view: settingsView
                required property string modelData
                title: modelData
              }
            }
          }
        }
        Text {
          visible: settingsView.searchQuery !== "" && !settingsView.hasSearchResults
          text: "No Results"
          color: settingsView.textMuted
          font.family: settingsView.host.theme.textFontFamily
          font.letterSpacing: settingsView.host.theme.tracking(settingsView.host.theme.textFontFamily, settingsView.host.theme.size.body)
          font.pixelSize: settingsView.host.theme.size.body
          Layout.alignment: Qt.AlignHCenter
          Layout.topMargin: 18
        }
        Item { Layout.fillHeight: true; visible: !settingsView.hasSearchResults }
      }
    }

    ColumnLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.leftMargin: 12
      Layout.rightMargin: 12
      Layout.topMargin: 12
      Layout.bottomMargin: 4
      spacing: 6
      Flickable {
        id: scroller
        Layout.fillWidth: true
        Layout.fillHeight: true
        contentHeight: groups.implicitHeight + 28
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
          id: groups
          x: 4
          width: scroller.width - 8
          spacing: 20
          transform: Translate { id: groupsShift }

          PaneHeader { view: settingsView; page: settingsView.currentPage }
          GeneralPage { view: settingsView }
          ActivitiesPage { view: settingsView }
          NotificationsPage { view: settingsView }
          NetworkPage { view: settingsView }
          BluetoothPage { view: settingsView }
          SoundPage { view: settingsView }
          PowerPage { view: settingsView }
          OsSettingsPage { view: settingsView }
          AddonsPage { view: settingsView }
          // By count: addonPages is rebuilt whenever any addon loads, and a
          // new array as the model would recreate the open page.
          Repeater {
            model: settingsView.addonPages.length
            delegate: Loader {
              id: addonPage
              required property int index
              readonly property var modelData: settingsView.addonPages[index] || ({})
              readonly property bool shown: settingsView.currentPage === modelData.title
              visible: shown
              Layout.fillWidth: true
              Layout.preferredHeight: item ? item.implicitHeight : 0
              onShownChanged: load()
              Component.onCompleted: load()
              function load() {
                if (!shown) { source = ""; return }
                setSource(modelData.source, Object.assign({ view: settingsView }, modelData.properties || {}))
              }
              Binding { target: addonPage.item; property: "shown"; value: addonPage.shown && settingsView.active; when: addonPage.item !== null }
            }
          }
          KeybindsPage { id: keybindsPage; view: settingsView }
        }
      }
      // Soft edges where the page runs on above or below. A fixed model, so
      // scrolling only changes the opacity (and the fade runs) instead of
      // rebuilding the edges.
      Repeater {
        model: 2
        delegate: Rectangle {
          required property int index
          readonly property bool upper: index === 0
          parent: scroller
          z: 1
          anchors.left: parent.left
          anchors.right: parent.right
          y: upper ? 0 : scroller.height - height
          height: 24
          opacity: (upper ? scroller.contentY > 1 : scroller.contentY < scroller.contentHeight - scroller.height - 1) ? 1 : 0
          Behavior on opacity { MotionAnimation { theme: settingsView.host.theme; pace: "fade"; curve: "fade" } }
          gradient: Gradient {
            GradientStop { position: 0; color: upper ? settingsView.panel : "transparent" }
            GradientStop { position: 1; color: upper ? "transparent" : settingsView.panel }
          }
        }
      }
    }
  }

  // ---------- Pop-ups ----------

  property alias menuButton: popMenu.button
  function openMenu(button) { popMenu.openFor(button) }
  property alias fontPickerButton: fontPanel.button
  function openFontPicker(button) { fontPanel.openFor(button) }
  MouseArea {
    anchors.fill: parent
    z: 49
    visible: settingsView.menuButton !== null || settingsView.fontPickerButton !== null
    onClicked: settingsView.closePopups()
    onWheel: function(wheel) { settingsView.closePopups() }
  }
  SettingsMenu { id: popMenu; view: settingsView }
  SettingsFontPanel { id: fontPanel; view: settingsView }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/settings/pages/OsSettingsPage.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/settings/pages/OsSettingsPage.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell.Io
import QtQuick.Layouts
import "../controls"

ColumnLayout {
  id: page
  required property var view
  readonly property var menu: view.osMenu
  readonly property var definition: view.osPages[view.currentPage]
  property var branches: []
  readonly property var branch: branches.length ? branches[branches.length - 1] : null
  readonly property string query: view.currentPage === "Pilot" && "pilot".startsWith(view.searchQuery.trim().toLowerCase()) ? "" : view.searchQuery
  readonly property var rows: definition ? menu.settingsRows(definition.routes, branch ? branch.target : "", query) : []
  property string error: ""
  property bool confirmingErase: false
  property string memoryStatus: ""
  visible: !!definition
  Layout.fillWidth: true
  spacing: 10

  Connections {
    target: page.view
    function onCurrentPageChanged() {
      page.branches = []
      page.error = ""
      page.confirmingErase = false
      page.memoryStatus = ""
    }
  }

  function pick(row) {
    error = ""
    confirmingErase = false
    memoryStatus = ""
    if (row.kind === "menu" || row.kind === "link") {
      branches = branches.concat([row])
      view.clearSearch()
      view.resetPageScroll()
      if (row.provider) menu.loadProvider(row.target)
      return
    }
    if (!row.action) return
    if (row.action === "eshos-pilot new-chat") {
      memory.command = ["eshos-pilot", "new-chat"]
      memory.running = true
      return
    }

    // Settings that finish without opening a prompt stay in the pane.
    if (row.action.startsWith("eshos-pilot set ") || /^eshos-(hyprland-(corners|window-|workspace-layout-default)|toggle-(animations|idle|nightlight|screensaver|crash-capture)|default-(browser|terminal|editor)|font-set |language |device-(touchpad|touchscreen))/.test(row.action)) {
      apply.command = ["bash", "-lc", row.action]
      apply.running = true
    } else menu.activate(row)
  }

  Process {
    id: apply
    onExited: function(code) {
      if (code !== 0) page.error = "Couldn’t apply the setting."
      page.menu.evaluateGuards()
      if (page.branch && page.branch.provider) page.menu.loadProvider(page.branch.target)
    }
  }

  Process {
    id: memory
    onExited: function(code) {
      page.memoryStatus = code !== 0 ? "Couldn’t finish clearing memory. Try again."
        : command[1] === "new-chat" ? "New chat started." : "Pilot memory deleted. Your next request starts fresh."
    }
  }
  SettingsGroup {
    view: page.view
    visible: page.view.currentPage === "Pilot" && !page.branch
    title: "Memory"
    footer: memory.running ? "Clearing…" : page.confirmingErase
      ? "Delete all Pilot history and Pilot’s saved agent sessions? This can’t be undone."
      : page.memoryStatus || "Pilot remembers recent requests across restarts. Your own agent chats are separate."
    RowLayout {
      Layout.fillWidth: true
      Layout.margins: 10
      enabled: !memory.running
      SettingsButton {
        view: page.view
        label: page.confirmingErase ? "Confirm deletion" : "Delete memory and start fresh"
        onClicked: {
          if (!page.confirmingErase) { page.confirmingErase = true; return }
          page.confirmingErase = false
          memory.command = ["eshos-pilot", "delete-memory", "--confirmed"]
          memory.running = true
        }
      }
      SettingsButton {
        view: page.view
        visible: page.confirmingErase
        label: "Cancel"
        onClicked: page.confirmingErase = false
      }
    }
  }
  SettingsButton {
    view: page.view
    visible: !!page.branch && page.query.trim() === ""
    label: "‹  Back"
    onClicked: {
      page.branches = page.branches.slice(0, -1)
      page.error = ""
      page.view.resetPageScroll()
    }
  }

  SettingsGroup {
    view: page.view
    visible: page.rows.length > 0 || !!page.branch || page.error !== ""
    title: page.query.trim() !== "" ? "Matching settings"
      : page.branch ? page.branch.label : page.view.currentPage === "Pilot" ? "Pilot settings" : "System controls"
    footer: page.error || (page.branch && !page.rows.length ? "No options available." : "")
    Repeater {
      model: page.rows
      delegate: SettingsRow {
        id: setting
        required property var modelData
        required property int index
        readonly property bool opensGroup: modelData.kind === "menu" || modelData.kind === "link"
        view: page.view
        label: modelData.label
        detail: modelData.detail
        icon: modelData.iconFont ? "" : modelData.icon
        last: index === page.rows.length - 1
        SettingsButton {
          view: page.view
          enabled: !setting.modelData.disabled && !apply.running
          opacity: enabled ? 1 : 0.5
          label: setting.opensGroup ? "Open ›" : "Select"
          onClicked: page.pick(setting.modelData)
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/plugins/menu/Menu.qml
put 644 /usr/share/eshos/shell/plugins/menu/Menu.qml <<'ESHOS_FILE'
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MenuModel.js" as MenuModel

Item {
  id: root

  // Injected by eshos-shell when this plugin is summoned.
  property string eshosPath: Quickshell.env("ESHOS_PATH")
  property var shell: null
  property var manifest: null

  // Plugin lifecycle hooks. The host calls open(payloadJson) after
  // `eshos-shell shell summon eshos.menu ...` and close() when hidden.
  property string pendingInitialMenu: "root"

  function open(payloadJson) {
    var payload = ({})
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = ({}) }

    if (payload.fontFamily) root.fontFamily = payload.fontFamily
    // A shell that started mid-update may never have read the shipped menu
    // whole; reading it again here keeps the menu from opening empty.
    if (root.defaultMenuItems.length === 0) defaultMenuFile.reload()

    if (payload.mode === "keybindings") {
      root.openKeybindings()
    } else if (payload.mode === "select" || payload.mode === "input") {
      root.openDmenu(payload)
    } else {
      root.openRoute(payload.initialMenu || payload.menu || "root")
    }
  }

  function close() {
    root.cancel()
  }

  function refresh() {
    defaultMenuFile.reload()
    userMenuFile.reload()
    languageFile.reload()
    menuCatalogFile.reload()
    root.refreshKeybindings()
    return "ok"
  }

  function ping() { return "ok" }

  property string fontFamily: Style.font.menuFamily
  // JSONC menu definitions. The shell parses both at startup and merges
  // the user file on top of the defaults, so the keybind → IPC → visible
  // path doesn't have to shell out to bash + jq on every open.
  property string defaultMenuPath: eshosPath + "/default/eshos/eshos-menu.jsonc"
  property string userMenuPath: Quickshell.env("HOME") + "/.config/eshos/extensions/eshos-menu.jsonc"
  // Display language for the shipped rows. The code lives in
  // ~/.config/eshos/language (eshos-language owns it); a missing file
  // means English. The catalog at default/i18n/<code>/menu.json is applied
  // to the default items before the user extension merges on top, so a
  // user's own rows and retitles always win.
  property string language: "en"
  property var menuCatalog: ({})
  readonly property string languagePath: Quickshell.env("ESHOS_LANGUAGE_FILE") || ((Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/eshos/language")
  property var defaultMenuItems: []
  property var userMenuItems: []
  // Whether each file has answered once, loaded or (the user's) missing. At
  // startup both arrive separately, and evaluating guards for the first alone
  // would run the whole batch twice; an open before then evaluates anyway.
  property bool defaultMenuSettled: false
  property bool userMenuSettled: false
  property bool opened: false
  property string mode: "menu"
  readonly property bool dmenuActive: mode === "select" || mode === "input" || mode === "keybindings"
  property string dmenuPrompt: ""
  property var dmenuOptions: []
  property string keybindingsRaw: ""
  property var keybindingsEntries: []
  property var keybindingsOptions: []
  property bool keybindingsLoaded: false
  property bool keybindingsRefreshPending: false
  property var displayRows: []
  property bool dmenuMultiple: false
  property var dmenuSelected: []
  // What the last confirmed change applied; a failed change returns the checks here.
  property var dmenuSaved: []
  property string dmenuChangeKey: ""
  property var dmenuOnChange: []
  property string selectionFile: ""
  property string doneFile: ""
  property int dmenuWidth: 300
  property int dmenuMaxHeight: 0
  property bool requestActive: false
  property bool rowsLoaded: false
  property string activeMenu: "root"
  property string filterText: ""
  // Resets of filterText reach the search line; its edits come back through setFilter.
  onFilterTextChanged: if (filterInput.text !== filterText) filterInput.text = filterText
  property int selectedIndex: 0
  property bool cursorActive: false
  // Rows with a `alt:` stand-in show and run it while this holds.
  property bool altHeld: false
  property int requestSerial: 0
  property int applySerial: 0
  property var items: ({})
  property var itemOrder: []
  property var navStack: []
  property var providersLoaded: ({})
  property var providerQueue: []
  property int providerRevision: 0

  // Shared application engine (entries, hidden filters, icons, launch,
  // removal), owned by the shell and also used by the standalone launcher.
  readonly property var appLibrary: root.shell ? root.shell.appLibrary : null
  property bool deleteConfirmOpen: false
  property var deleteTarget: null
  onOpenedChanged: if (!opened) { deleteConfirmOpen = false; deleteTarget = null }
  // Bound to the central [menu] section in shell.toml via Commons.Colors.qml.
  // Each color already includes its alpha companion (composed in the
  // singleton), so consumers can drop them straight into a Rectangle.
  property color background: Commons.Colors.menu.background
  property color foreground: Commons.Colors.menu.text
  property color border: Commons.Colors.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: Commons.Colors.menu.scrim
  property color selectedBackground: Commons.Colors.menu.selectedBackground
  property color selectedText: Commons.Colors.menu.selectedText
  property color selectedBorder: Commons.Colors.menu.selectedBorder
  property var selectedBorderSpec: Border.surfaceSpec("menu", "selected-border", selectedBorder, 0)
  readonly property real rowReservedBorderLeft: Border.left(selectedBorderSpec)
  readonly property real rowReservedBorderRight: Border.right(selectedBorderSpec)
  readonly property int cornerRadius: Style.cornerRadius
  property int contentMargin: Style.spacing.panelPadding
  property int headerHeight: Math.max(Style.space(34), Style.font.title + Style.spacing.controlPaddingY * 2)
  property int contentSpacing: Style.spacing.md
  property int baseRowHeight: Math.max(Style.space(50), Style.font.body + Style.spacing.rowPaddingX * 2)
  property int detailRowHeight: Math.max(Style.space(58), Style.font.body + Style.font.caption + Style.spacing.rowPaddingX * 2)
  // How much of the first hidden row stays visible at the fold — enough to
  // read as a cut-off row rather than a bottom border.
  property int rowPeek: Math.round(baseRowHeight * 0.55)
  property int rowSpacing: Style.spacing.xs
  property int dividerHeight: Style.space(17)
  property bool searchDivider: false
  property int layoutSerial: 0
  // Menus whose rows carry long labels (font names, kernel packages, snapshot
  // titles) get the wide card.
  readonly property var wideMenus: ({ "trigger.capture.screenrecord": true, "appearance.font": true, "update.kernel": true, "system.snapshots": true })
  property int cardWidth: Math.min(root.dmenuActive ? Style.space(root.dmenuWidth) : (root.wideMenus[root.activeMenu] === true ? Style.space(520) : Style.space(300)), panel.width - Style.gapsOut * 2)
  property int visibleRowsHeight: root.dmenuActive ? dmenuRowListHeight(layoutSerial, filterText) : rowListHeight(layoutSerial, filterText, searchDivider)
  property int cardHeight: root.dmenuActive
    ? Math.min(contentMargin * 2 + headerHeight + (mode === "input" ? 0 : contentSpacing + visibleRowsHeight), panel.height - Style.gapsOut * 2)
    : Math.min(contentMargin * 2 + headerHeight + contentSpacing + visibleRowsHeight, panel.height - Style.gapsOut * 2)

  function finishRequest(selection) {
    if (!root.requestActive || !root.doneFile) {
      root.opened = false
      return
    }

    var activeSelectionFile = root.selectionFile
    var activeDoneFile = root.doneFile
    root.requestActive = false
    root.selectionFile = ""
    root.doneFile = ""

    if (selection === null || selection === undefined) {
      resultProc.command = ["bash", "-c", ": > " + Util.shellQuote(activeDoneFile)]
    } else {
      resultProc.command = ["bash", "-c", "printf '%s\\n' " + Util.shellQuote(selection) + " > " + Util.shellQuote(activeSelectionFile) + "; : > " + Util.shellQuote(activeDoneFile)]
    }
    resultProc.running = true
  }

  function runAction(action) {
    var command = String(action || "")
    if (!command) return

    var summon = MenuModel.summonAction(command)
    if (summon) {
      if (summon.id === "eshos.menu") {
        root.open(summon.payload)
        return
      }
      if (root.shell && root.shell.summon(summon.id, summon.payload)) return
    }

    Util.execDetached(command)
  }

  // Menu rows only surface their detail while a search is narrowing them;
  // dmenu rows carry caller-supplied subtext that must always be visible.
  function rowHeightForDetail(detail) {
    return (root.filterText || root.dmenuActive) && detail ? root.detailRowHeight : root.baseRowHeight
  }

  // Height the card can devote to rows before running off the screen — or
  // past the frozen top edge once a search has pinned the card in place.
  // Uses panel.cardTop rather than effectiveCardTop: the centered top is
  // derived from the card height, which this value feeds.
  function availableRowsHeight() {
    var top = panel.cardTop >= 0 ? panel.cardTop : Style.gapsOut
    var available = panel.height - top - Style.gapsOut - root.contentMargin * 2 - root.headerHeight - root.contentSpacing
    // The starting menu sets the ceiling along with the offset: drilling into
    // a longer submenu scrolls behind the fold instead of growing the card.
    if (panel.maxRowsHeight >= 0) available = Math.min(available, panel.maxRowsHeight)
    // A card that swallows the whole screen reads as a page, not a menu.
    return Math.min(available, Math.round(panel.height * 0.7))
  }

  // When every row fits, the list gets its full height. When they don't,
  // the card must end mid-row: a clipped row is what tells the eye there is
  // more below the fold, so never come out even on a row boundary.
  function foldedListHeight(totals, available) {
    var count = totals.length
    if (count === 0) return root.baseRowHeight
    if (totals[count - 1] <= available) return totals[count - 1]

    var peek = root.rowPeek
    var full = 0
    while (full < count && totals[full] <= available) full++
    while (full > 1 && totals[full - 1] + root.rowSpacing + peek > available) full--
    if (full < 1) return Math.max(available, root.baseRowHeight)

    return totals[full - 1] + root.rowSpacing + peek
  }

  function rowListHeight(_serial, _filter, _divider) {
    var rows = root.displayRows
    if (rows.length === 0) return root.baseRowHeight

    var totals = []
    var total = 0
    var previousSection = ""

    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      if (i > 0) total += root.rowSpacing
      if (row.section === "drilldown" && previousSection !== "drilldown") total += root.dividerHeight
      total += root.rowHeightForDetail(row.detail)
      previousSection = row.section
      totals.push(total)
    }

    return foldedListHeight(totals, availableRowsHeight())
  }

  function dmenuRowListHeight(_serial, _filter) {
    if (root.mode === "input") return 0
    var rows = root.displayRows
    if (rows.length === 0) return root.baseRowHeight

    var available = availableRowsHeight()
    if (root.dmenuMaxHeight > 0) available = Math.min(available, Style.space(root.dmenuMaxHeight))

    var totals = []
    var total = 0
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) total += root.rowSpacing
      total += root.rowHeightForDetail(rows[i].detail)
      totals.push(total)
    }

    return foldedListHeight(totals, available)
  }

  function item(id) {
    return root.items[id] || null
  }

  // ------------------------------------------------------------------
  // JSONC → normalized item array. Mirrors the bash bin's jq pipeline so
  // the on-disk authoring format stays untouched.
  // ------------------------------------------------------------------

  function stripJsonc(raw) {
    return MenuModel.stripJsonc(raw)
  }

  function normalizeAliases(value) {
    return MenuModel.normalizeAliases(value)
  }

  function normalizeItem(id, raw) {
    return MenuModel.normalizeItem(id, raw)
  }

  function parseMenuJsonc(raw) {
    return MenuModel.parseMenuJsonc(raw)
  }

  function parseCatalog(raw) {
    try {
      var parsed = JSON.parse(raw || "{}")
      return (parsed && typeof parsed === "object" && !Array.isArray(parsed)) ? parsed : ({})
    } catch (e) {
      return ({})
    }
  }

  function setLanguage(raw) {
    var code = String(raw || "").trim()
    if (!/^[a-z]{2,3}(-[A-Za-z]{2})?$/.test(code)) code = "en"
    if (root.language === code) return
    root.language = code
    menuCatalogFile.reload()
    keybindingsPreloadTimer.stop()
    keybindingsRefreshTimer.restart()
  }

  // Merge defaults + user extension. Later entries override earlier ones
  // on a per-key basis (so the user can tweak label/icon/action without
  // re-declaring the whole row).
  // Catalog-only rebuilds pass skipGuards: retitling rows cannot change any
  // when/checked answer, so re-running the guard batch would be pure waste.
  function rebuildItemsFromSources(skipGuards) {
    var translatedDefaults = MenuModel.applyTranslations(root.defaultMenuItems, root.menuCatalog)
    // The root row is injected by the merge (it has no JSONC entry), so its
    // "Go" label comes from the catalog's root entry; the merge only uses
    // it for the injected row, never over a user-supplied heading.
    var rootCatalog = root.menuCatalog.root
    var mergedMenu = MenuModel.mergeMenuSources(translatedDefaults, root.userMenuItems, rootCatalog && rootCatalog.label)
    root.providerRevision += 1
    root.providersLoaded = ({})
    root.providerQueue = []
    root.items = mergedMenu.items
    root.itemOrder = mergedMenu.itemOrder
    root.rowsLoaded = true
    if (!skipGuards && root.defaultMenuSettled && root.userMenuSettled) root.evaluateGuards()
    if (root.opened) {
      root.rebuildDisplay()
      if (!root.dmenuActive) {
        if (root.filterText.trim()) root.loadProvidersForSearch()
        else root.loadProviderForMenu(root.activeMenu)
      }
    }
  }

  // Each known provider is a tiny bash one-liner that enumerates a list and
  // emits one tab-delimited row per item: `label\tvalue\tcurrent`. The shell
  // turns those into menu items children of `menuId`. A `volatile` provider
  // re-runs every time its submenu is entered, so a font installed since the
  // shell started shows up without restarting it.
  // Setup > Pilot. `eshos-pilot list X` rows go back to `eshos-pilot set`.
  function pilotList(list, key) {
    return {
      script: "eshos-pilot list " + list + " 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value) { return "eshos-pilot set " + key + " " + Util.shellQuote(value) + " || eshos-notification-send 'Could not change the Pilot setting'" }
    }
  }
  readonly property var pilotProviders: ({
    "pilot-providers": pilotList("providers", "provider"),
    "pilot-models": pilotList("models", "model"),
    "pilot-efforts": pilotList("efforts", "effort"),
    "pilot-dictation": pilotList("dictation", "dictation"),
    "pilot-mics": pilotList("mics", "mic"),
    // The third column is the agent's id when it is connected.
    "pilot-agents": {
      script: "eshos-pilot list agents 2>/dev/null",
      icon: "",
      volatile: true,
      actionFor: function(value, current) {
        var verb = value === current ? "disconnect" : "connect"
        return "if e=$(eshos-pilot " + verb + " " + Util.shellQuote(value) + " 2>&1); then eshos-notification-send 'Agent " + verb + "ed' 'Start a new session of it to see the change'; else eshos-notification-send 'Could not " + verb + " the agent' \"$e\"; fi"
      }
    },
    // One row to remove each shortcut, then the stop shortcut.
    "pilot-shortcuts": {
      script: "eshos-pilot keys 2>/dev/null | sed 's/^/Remove /'; s=$(eshos-pilot get stop_shortcut 2>/dev/null) && printf 'Change Stop Shortcut (now %s)\\tstop\\n' \"$(sed 's/SUPER/Super/; s/SHIFT/Shift/; s/CTRL/Ctrl/; s/ALT/Alt/; s/period$/./; s/comma$/,/; s/code:248/AI key/' <<<\"$s\")\"",
      icon: "󰆴",
      iconFor: function(value) { return value === "stop" ? "󰓛" : "󰆴" },
      volatile: true,
      actionFor: function(value) {
        if (value === "stop") return "eshos-pilot keys stop || eshos-notification-send 'Could not record a shortcut' 'Restart Pilot and try again'"
        return "eshos-pilot keys remove " + Util.shellQuote(value) + " && hyprctl reload || eshos-notification-send 'Could not remove the shortcut'"
      }
    }
  })
  readonly property var providers: (Object.assign({
    "fonts": {
      script: "current=$(eshos-font-current 2>/dev/null); eshos-font-list 2>/dev/null | while read -r f; do [[ -z $f ]] && continue; printf '%s\\t%s\\t%s\\n' \"$f\" \"$f\" \"$current\"; done",
      icon: "",
      volatile: true,
      actionFor: function(value) { return "eshos-font-set " + Util.shellQuote(value) }
    },
    "power-profiles": {
      script: "current=$(powerprofilesctl get 2>/dev/null); eshos-powerprofiles-list 2>/dev/null | while read -r p; do [[ -z $p ]] && continue; printf '%s\\t%s\\t%s\\n' \"$p\" \"$p\" \"$current\"; done",
      icon: "\udb81\udc0b",
      // Profile names are powerprofilesctl ids; only the label is translated,
      // and the id stays searchable through searchTerms.
      labelFor: function(value) {
        if (value === "power-saver") return Commons.I18n.t("menu.powerProfilePowerSaver")
        if (value === "balanced") return Commons.I18n.t("menu.powerProfileBalanced")
        if (value === "performance") return Commons.I18n.t("menu.powerProfilePerformance")
        return value
      },
      actionFor: function(value) { return "eshos-powerprofiles-set autodetect " + Util.shellQuote(value) }
    },
    // Kernel names are package names, the same in every language.
    "kernels": {
      script: "current=$(eshos-kernel get 2>/dev/null); eshos-kernel list 2>/dev/null | while read -r k; do [[ -z $k ]] && continue; printf '%s\\t%s\\t%s\\n' \"$k\" \"$k\" \"$current\"; done",
      icon: "\uf17c",
      volatile: true,
      actionFor: function(value) { return "eshos-kernel set " + Util.shellQuote(value) }
    },
    // systemd-boot's snapshot entries, newest first, as eshos-boot-sync
    // published them. Picking one boots it once; it can be restored from there.
    // On Limine, eshos-snapshot list asks sudo for snapper's table, which a
    // menu has no terminal for.
    "snapshots": {
      script: "[[ $(eshos-boot-backend) == systemd-boot ]] || exit 0; eshos-snapshot list 2>/dev/null | while IFS=$'\\t' read -r n title; do [[ -z $n ]] && continue; printf '%s\\t%s\\t\\n' \"$title\" \"$n\"; done",
      icon: "\udb80\udc6f",
      volatile: true,
      actionFor: function(value) { return "eshos-launch-floating-terminal-with-presentation eshos-snapshot boot " + Util.shellQuote(value) }
    },
    // Rows carry a fourth field (the English name) so searching "danish"
    // finds the row labeled with its native name; mergeProviderRows turns
    // it into an alias.
    "languages": {
      script: "current=$(eshos-language 2>/dev/null); eshos-language list 2>/dev/null | while IFS=$'\\t' read -r name code english; do [[ -z $code ]] && continue; printf '%s\\t%s\\t%s\\t%s\\n' \"$name\" \"$code\" \"$current\" \"$english\"; done",
      icon: "\uf1ab",
      volatile: true,
      actionFor: function(value) { return "eshos-language " + Util.shellQuote(value) }
    }
  }, pilotProviders))

  function slugify(value) {
    return MenuModel.slugify(value)
  }

  // The apps provider is QML-native: rows come from the shared AppLibrary
  // (DesktopEntries) instead of a bash enumeration, so they carry image
  // icons, launch feedback, and uninstall support like the launcher.
  function mergeAppRows() {
    if (!root.appLibrary) return

    var rows = root.appLibrary.sortedEntries("")
    var appRows = []
    for (var j = 0; j < rows.length; j++) {
      var entry = rows[j].entry
      var appId = String(entry.id || "")
      if (!appId) continue
      var subtext = root.appLibrary.entrySubtext(entry)
      var aliases = subtext ? [subtext] : []
      try {
        if (entry.keywords && typeof entry.keywords.join === "function") aliases = aliases.concat(entry.keywords)
      } catch (e) { }
      appRows.push({
        id: "apps." + appId,
        parent: "apps",
        kind: "app",
        icon: "",
        appIcon: String(entry.icon || ""),
        appId: appId,
        label: root.appLibrary.entryName(entry),
        title: "",
        target: "",
        description: subtext,
        action: "",
        provider: "",
        aliases: aliases,
        searchTerms: [],
        when: "",
        checked: "",
        disabled: "",
        order: 0
      })
    }

    var merged = MenuModel.mergeAppRows(root.items, root.itemOrder, appRows)
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    if (root.opened) root.rebuildDisplay()
  }

  function startProviderForMenu(id) {
    var entry = root.item(id)
    if (!entry || !entry.provider || root.providersLoaded[id]) return
    if (entry.provider === "apps") {
      root.providersLoaded[id] = true
      root.mergeAppRows()
      return
    }
    var spec = root.providers[entry.provider]
    if (!spec) return

    root.providersLoaded[id] = true
    providerProc.menuId = id
    providerProc.providerKey = entry.provider
    providerProc.revision = root.providerRevision
    providerProc.collected = ""
    providerProc.command = ["bash", "-lc", spec.script]
    providerProc.running = true
  }

  function mergeProviderRows(rows, menuId, providerKey) {
    var spec = root.providers[providerKey]
    if (!spec) return
    var lines = String(rows || "").split("\n")
    var providerRows = []
    var takenIds = ({})
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (!line) continue
      var parts = line.split("\t")
      var rawLabel = parts[0] || ""
      var label = spec.labelFor ? spec.labelFor(rawLabel) : rawLabel
      var value = parts[1] || parts[0] || ""
      var current = parts[2] || ""
      if (!label) continue
      // Distinct values can slugify alike — Fira Code and Fira-Code both give
      // fira-code — and a repeated id is dropped, which would silently lose a
      // row from the list. Nudge it until it is the row's own.
      var rowId = menuId + "." + root.slugify(value)
      while (takenIds[rowId]) rowId += "-"
      takenIds[rowId] = true

      providerRows.push({
        id: rowId,
        parent: menuId,
        kind: "action",
        icon: (value === current) ? "✓" : (spec.iconFor ? spec.iconFor(value) : (spec.icon || "")),
        label: label,
        title: "",
        target: "",
        description: "",
        action: spec.actionFor(value, current),
        provider: "",
        aliases: [],
        searchTerms: (parts[3] ? [parts[3]] : []).concat(label !== rawLabel ? [rawLabel] : []),
        when: "",
        checked: "",
        disabled: "",
        order: 0
      })
    }
    var merged = MenuModel.swapProviderRows(root.items, root.itemOrder, menuId, providerRows)
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    if (root.opened) root.rebuildDisplay()
  }

  function startNextProvider() {
    if (providerProc.running) return

    while (root.providerQueue.length > 0) {
      var id = root.providerQueue.shift()
      var entry = root.item(id)
      if (!entry || !entry.provider || root.providersLoaded[id]) continue

      root.startProviderForMenu(id)
      return
    }
  }

  // Entering a submenu is the one moment a volatile list is worth paying for
  // again: it may have been reshaped by the last pick from it. Search doesn't
  // invalidate, or every keystroke would restart the same enumeration.
  function invalidateVolatileProvider(id) {
    var entry = root.item(id)
    var spec = entry && entry.provider ? root.providers[entry.provider] : null
    if (spec && spec.volatile) root.providersLoaded[id] = false
  }

  function loadProviderForMenu(id) {
    var entry = root.item(id)
    if (!entry || !entry.provider || root.providersLoaded[id]) return

    // Native providers don't touch providerProc, so they never need to queue.
    if (entry.provider === "apps") {
      root.startProviderForMenu(id)
      return
    }

    if (providerProc.running) {
      if (root.providerQueue.indexOf(id) < 0) root.providerQueue = root.providerQueue.concat([id])
      return
    }

    root.startProviderForMenu(id)
  }

  function loadProvidersForSearch() {
    var active = root.item(root.activeMenu) ? root.activeMenu : "root"

    for (var i = 0; i < root.itemOrder.length; i++) {
      var entry = root.item(root.itemOrder[i])
      if (!entry || !entry.provider || root.providersLoaded[entry.id]) continue
      if (active !== "root" && entry.id !== active && !root.isDescendantOf(entry.id, active)) continue
      // A submenu its guard hides has no rows to search.
      if (!root.isVisible(entry)) continue

      root.loadProviderForMenu(entry.id)
    }
  }

  function depthFor(id) {
    return MenuModel.depthFor(root.items, id)
  }

  function pathFor(id) {
    return MenuModel.pathFor(root.items, id)
  }

  function parentPathFor(id) {
    return MenuModel.parentPathFor(root.items, id)
  }

  function isDescendantOf(id, ancestorId) {
    return MenuModel.isDescendantOf(root.items, id, ancestorId)
  }

  function childCount(id) {
    return MenuModel.childCount(root.items, root.itemOrder, id)
  }

  // Guarded items are hidden when their `when:` evaluates false. Static
  // submenus are also hidden when none of their descendants are visible;
  // provider-backed menus stay visible because their rows load on demand.
  function isVisible(entry) {
    return MenuModel.isVisible(root.items, root.itemOrder, root.whenResults, entry)
  }

  // Label with the ✓ marker baked in when `checked:` or `disabled:` evaluated
  // truthy.
  function labelFor(entry) {
    return MenuModel.labelFor(entry, root.checkedResults, root.disabledResults)
  }

  function searchableToken(value) {
    return MenuModel.searchableToken(value)
  }

  function leafIdFor(id) {
    return MenuModel.leafIdFor(id)
  }

  function nameSearchText(entry) {
    return MenuModel.nameSearchText(entry)
  }

  function termInSearchWords(term, text) {
    return MenuModel.termInSearchWords(term, text)
  }

  function descriptionTextMatches(query, text) {
    return MenuModel.descriptionTextMatches(query, text)
  }

  // Rows whose `disabled:` evaluated truthy stay listed but dimmed, and the
  // cursor steps over them.
  function isDisabled(entry) {
    return MenuModel.isDisabled(root.disabledResults, entry)
  }

  // A disabled row earns its place in the submenu it belongs to, where the
  // list around it is the point. Search is a list of what you can do, so it
  // leaves them out.
  function matchesQuery(entry, query) {
    return MenuModel.matchesQuery(entry, query, root.isVisible(entry) && !root.isDisabled(entry))
  }

  function searchScore(entry, query) {
    return MenuModel.searchScore(root.items, entry, query)
  }

  function displayRow(entry, detail, score, section) {
    return MenuModel.displayRow(root.items, root.itemOrder, root.checkedResults, root.disabledResults, entry, detail, score, section)
  }

  function rowSelectable(index) {
    if (index < 0 || index >= displayModel.count) return false
    return !displayModel.get(index).disabled
  }

  // First selectable row at or past `from`, continuing in the direction of
  // travel and wrapping. -1 when every row is disabled, which leaves the menu
  // with no cursor at all rather than one parked on a row Enter won't run.
  function nextSelectable(from, direction) {
    var count = displayModel.count
    if (count === 0) return -1

    var step = direction < 0 ? -1 : 1
    var index = ((from % count) + count) % count
    for (var i = 0; i < count; i++) {
      if (root.rowSelectable(index)) return index
      index = (index + step + count) % count
    }

    return -1
  }

  // Park the cursor on a selectable row after the rows underneath it changed.
  // A menu with nothing selectable in it -- every app in it already installed
  // -- shows no cursor at all, and grows one the moment a row can take it.
  function settleCursor() {
    var target = root.nextSelectable(root.selectedIndex, 1)
    root.selectedIndex = target >= 0 ? target : 0
    root.cursorActive = target >= 0
  }

  function rebuildDmenuDisplay() {
    displayModel.clear()
    root.searchDivider = false

    if (root.mode === "input") {
      root.displayRows = []
      layoutSerial += 1
      return
    }

    var rows = []
    if (root.dmenuMultiple && root.dmenuOnChange.length === 0) {
      rows.push({
        itemId: "dmenu.apply", disabled: false, kind: "dmenu", icon: "", iconFont: "",
        appIcon: "", appId: "", label: Commons.I18n.t("common.apply"), target: "",
        detail: Commons.I18n.tn("menu.selectedCount", root.dmenuSelected.length).arg(Commons.I18n.formatNumber(root.dmenuSelected.length)), path: "", childCount: 0,
        action: "", provider: "", score: -1, section: ""
      })
    }
    var query = root.filterText.trim().toLowerCase()
    for (var i = 0; i < root.dmenuOptions.length; i++) {
      // An option is "<label>", "<glyph>\t<label>", or
      // "<glyph>\t<label>\t<subtext>". The glyph never comes back with the
      // selection; the subtext renders under the label, filters alongside it,
      // and returns with the selection as a stable key for same-named rows.
      var parts = String(root.dmenuOptions[i] || "").split("\t")
      var icon = parts.length > 1 ? parts.shift() : ""
      var label = parts.shift() || ""
      var detail = parts.join("\t")
      if (query && label.toLowerCase().indexOf(query) < 0
          && detail.toLowerCase().indexOf(query) < 0) continue
      rows.push({
        itemId: "dmenu." + i,
        disabled: false,
        kind: "dmenu",
        icon: root.dmenuMultiple ? (root.dmenuSelected.indexOf(MenuModel.dmenuValue(root.dmenuOptions[i])) !== -1 ? "✓" : "○") : icon,
        iconFont: "",
        appIcon: "",
        appId: "",
        label: label,
        target: "",
        detail: detail,
        path: "",
        childCount: 0,
        action: "",
        provider: "",
        score: i,
        section: ""
      })
    }

    root.displayRows = rows
    if (rows.length > 0) displayModel.append(rows)
    layoutSerial += 1

    if (displayModel.count === 0) selectedIndex = 0
    else if (selectedIndex >= displayModel.count) selectedIndex = displayModel.count - 1
    else if (selectedIndex < 0) selectedIndex = 0

    Qt.callLater(function() {
      if (displayModel.count > 0) root.revealCursor()
    })
  }

  function updateDmenuChecks() {
    for (var i = 0; i < displayModel.count; i++) {
      var row = displayModel.get(i)
      if (row.itemId === "dmenu.apply") {
        displayModel.setProperty(i, "detail", Commons.I18n.tn("menu.selectedCount", root.dmenuSelected.length).arg(Commons.I18n.formatNumber(root.dmenuSelected.length)))
      } else if (row.kind === "dmenu") {
        var value = MenuModel.dmenuValue(root.dmenuOptions[Number(row.itemId.substring(6))])
        displayModel.setProperty(i, "icon", root.dmenuSelected.indexOf(value) !== -1 ? "✓" : "○")
      }
    }
  }

  function rebuildDisplay() {
    if (root.dmenuActive) {
      root.rebuildDmenuDisplay()
      return
    }

    displayModel.clear()

    if (!root.rowsLoaded) return

    var active = root.item(root.activeMenu) ? root.activeMenu : "root"
    root.activeMenu = active
    var rows = []
    var query = root.filterText.trim()
    root.searchDivider = false

    if (query) {
      var currentRows = []
      var drilldownRows = []

      for (var i = 0; i < root.itemOrder.length; i++) {
        var entry = root.item(root.itemOrder[i])
        if (!entry || entry.id === "root") continue
        if (!root.isDescendantOf(entry.id, active)) continue
        if (!root.matchesQuery(entry, query)) continue

        var detail = root.parentPathFor(entry.id)
        var row = root.displayRow(entry, detail, root.searchScore(entry, query))
        if (entry.parent === active) currentRows.push(row)
        else drilldownRows.push(row)
      }

      var searchSort = function(a, b) {
        if (a.score !== b.score) return a.score - b.score
        return a.path.localeCompare(b.path)
      }

      currentRows.sort(searchSort)
      drilldownRows.sort(searchSort)
      root.searchDivider = currentRows.length > 0 && drilldownRows.length > 0
      if (root.searchDivider) {
        for (var d = 0; d < drilldownRows.length; d++) drilldownRows[d].section = "drilldown"
      }
      rows = currentRows.concat(drilldownRows)
    } else {
      // A Alt stand-in shows in place of its row, never beside it.
      var altVariants = MenuModel.altVariantIds(root.items, root.itemOrder)
      for (var j = 0; j < root.itemOrder.length; j++) {
        var child = root.item(root.itemOrder[j])
        if (!child || child.parent !== active) continue
        if (altVariants[child.id]) continue
        if (!root.isVisible(child)) continue
        rows.push(root.displayRow(child, child.description, child.order))
      }

      // DesktopEntries can reorder its values when an application starts.
      // Keep the Apps menu alphabetical independently of provider refreshes.
      if (active === "apps") {
        rows.sort(function(a, b) {
          var aLabel = String(a.label || "").toLowerCase()
          var bLabel = String(b.label || "").toLowerCase()
          if (aLabel < bLabel) return -1
          if (aLabel > bLabel) return 1
          var aId = String(a.itemId || "")
          var bId = String(b.itemId || "")
          if (aId < bId) return -1
          if (aId > bId) return 1
          return 0
        })
      }
    }

    root.displayRows = rows
    if (rows.length > 0) displayModel.append(rows)
    layoutSerial += 1

    root.settleCursor()

    Qt.callLater(function() {
      if (displayModel.count > 0) root.revealCursor()
    })
  }

  // Contain alone parks the cursor row flush with the viewport edge, hiding
  // the neighbor entirely and losing the fold affordance. Keep the next
  // hidden row peeking past the cursor in the direction of travel.
  function revealCursor() {
    if (displayModel.count === 0) return
    resultList.positionViewAtIndex(root.selectedIndex, ListView.Contain)

    var item = resultList.itemAtIndex(root.selectedIndex)
    if (!item) return

    var reach = root.rowPeek + root.rowSpacing
    if (root.selectedIndex < displayModel.count - 1) {
      var maxY = Math.max(resultList.originY, resultList.originY + resultList.contentHeight - resultList.height)
      var overhang = item.y + item.height + reach - (resultList.contentY + resultList.height)
      if (overhang > 0) resultList.contentY = Math.min(resultList.contentY + overhang, maxY)
    }
    if (root.selectedIndex > 0) {
      var underhang = resultList.contentY - (item.y - reach)
      if (underhang > 0) resultList.contentY = Math.max(resultList.contentY - underhang, resultList.originY)
    }
  }

  function select(delta) {
    if (displayModel.count === 0) return

    root.disarmPointer()
    var from = cursorActive ? selectedIndex + delta : (delta < 0 ? displayModel.count - 1 : 0)
    var target = root.nextSelectable(from, delta)
    if (target < 0) return

    cursorActive = true
    selectedIndex = target
    revealCursor()
  }

  function setFilter(nextFilter) {
    panel.freezeCardTop()
    root.filterText = nextFilter
    root.selectedIndex = 0
    root.cursorActive = root.mode !== "input"
    root.disarmPointer()
    if (!root.dmenuActive && root.filterText.trim()) root.loadProvidersForSearch()
    root.rebuildDisplay()
  }

  function setActiveMenu(id, pushHistory, fromPointer) {
    panel.freezeCardTop()
    if (!root.item(id)) id = "root"
    if (pushHistory && id !== root.activeMenu) root.navStack = root.navStack.concat([root.activeMenu])
    root.activeMenu = id
    root.filterText = ""
    root.selectedIndex = 0
    root.cursorActive = true
    if (fromPointer) pointerGate.allowInitialSample()
    else root.disarmPointer()
    root.rebuildDisplay()
    // A pointer that jumps onto a row and clicks in one event gets no hover on
    // the new row under it, so select that row from the click's own point.
    if (fromPointer && fromPointer.x !== undefined) root.selectUnderPointer(fromPointer)
    root.invalidateVolatileProvider(id)
    root.loadProviderForMenu(id)
  }

  function goBack() {
    if (root.activeMenu === "root") return false

    if (root.navStack.length > 0) {
      var previous = root.navStack[root.navStack.length - 1]
      root.navStack = root.navStack.slice(0, root.navStack.length - 1)
      root.setActiveMenu(previous, false)
      return true
    }

    var active = root.item(root.activeMenu)
    root.setActiveMenu((active && active.parent) ? active.parent : "root", false)
    return true
  }

  function activateIndex(index, fromPointer) {
    if (root.deleteConfirmOpen) return
    if (root.dmenuActive) {
      if (root.mode === "input") {
        root.applyDmenuSelection(root.filterText)
        return
      }
      if (index < 0 || index >= displayModel.count) return
      var picked = displayModel.get(index)
      if (root.mode === "keybindings") {
        var kbEntry = root.keybindingsEntries[Number(picked.itemId.substring(6))]
        applySerial = requestSerial
        opened = false
        filterText = ""
        if (kbEntry && kbEntry.dispatcher)
          Util.execArgv(["eshos-menu-keybindings", "--dispatch", kbEntry.dispatcher, kbEntry.arg])
        return
      }
      if (root.dmenuMultiple) {
        if (picked.itemId === "dmenu.apply") {
          root.applyDmenuSelection(JSON.stringify(MenuModel.dmenuSelections(root.dmenuOptions, root.dmenuSelected)))
        } else {
          var value = MenuModel.dmenuValue(root.dmenuOptions[Number(picked.itemId.substring(6))])
          var selected = MenuModel.toggleDmenuSelection(selectionProc.requestedSelection(), value)
          if (root.dmenuOnChange.length > 0) {
            selectionProc.enqueue(selected)
          } else {
            root.dmenuSelected = selected
            root.updateDmenuChecks()
          }
        }
      } else {
        root.applyDmenuSelection(picked.detail ? picked.label + "\t" + picked.detail : picked.label)
      }
      return
    }

    if (!root.rowSelectable(index)) return

    var row = displayModel.get(index)
    if (row.kind === "menu" || row.kind === "link") {
      root.setActiveMenu(row.target || row.itemId, true, fromPointer)
    } else if (row.kind === "app") {
      var appId = row.appId
      var label = row.label
      applySerial = requestSerial
      opened = false
      filterText = ""
      if (root.appLibrary) root.appLibrary.launch(appId, label)
    } else {
      var variant = root.altHeld ? root.altVariantFor(row.itemId) : null
      if (variant) root.applySelected(variant.id, variant.action)
      else root.applySelected(row.itemId, row.action)
    }
  }

  function altVariantFor(id) {
    return MenuModel.altVariant(root.items, root.whenResults, root.disabledResults, root.item(id))
  }

  function requestDeleteSelected() {
    if (!root.cursorActive || root.selectedIndex < 0 || root.selectedIndex >= displayModel.count) return
    var row = displayModel.get(root.selectedIndex)
    if (!row || row.kind !== "app") return
    root.deleteTarget = { appId: row.appId, label: row.label }
    deleteConfirm.selectedIndex = 1
    root.deleteConfirmOpen = true
  }

  function cancelDelete() {
    root.deleteConfirmOpen = false
    root.deleteTarget = null
    deleteConfirm.selectedIndex = 1
    root.disarmPointer()
    Qt.callLater(function() { filterInput.forceActiveFocus() })
  }

  function confirmDelete() {
    var target = root.deleteTarget
    root.deleteConfirmOpen = false
    root.deleteTarget = null
    if (!target) return
    // The menu stays open: the app drops out of the list once it is gone, and
    // only an uninstall that needs a terminal closes it.
    deleteConfirm.selectedIndex = 1
    root.disarmPointer()
    Qt.callLater(function() { filterInput.forceActiveFocus() })
    if (root.appLibrary) root.appLibrary.remove(target.appId, target.label)
  }

  function applyDmenuSelection(value) {
    applySerial = requestSerial
    opened = false
    filterText = ""
    root.finishRequest(value)
  }

  function applySelected(id, action) {
    if (!id) { cancel(); return }

    applySerial = requestSerial
    opened = false
    filterText = ""
    root.runAction(action)
  }

  function cancel() {
    if (root.dmenuActive) root.finishRequest(null)
    opened = false
    filterText = ""
    altHeld = false
  }

  function openExistingMenu(initialMenu) {
    altHeld = false
    requestSerial += 1
    mode = "menu"
    requestActive = false
    selectionFile = ""
    doneFile = ""
    activeMenu = root.item(initialMenu) ? initialMenu : "root"
    navStack = []
    filterText = ""
    selectedIndex = 0
    cursorActive = true
    root.disarmPointer()
    root.evaluateGuards()
    opened = true
    rebuildDisplay()
    invalidateVolatileProvider(activeMenu)
    loadProviderForMenu(activeMenu)
    // The shell may start before first-install packages have finished placing
    // their icons. Refresh here even when the desktop entry list did not change.
    if (root.appLibrary) root.appLibrary.refreshIcons()

    Qt.callLater(function() { filterInput.forceActiveFocus() })
  }

  function openDmenu(payload) {
    requestSerial += 1
    mode = payload.mode === "input" ? "input" : "select"
    dmenuPrompt = String(payload.prompt || (mode === "input" ? Commons.I18n.t("menu.inputPrompt") : Commons.I18n.t("menu.selectPrompt")))
    dmenuOptions = Array.isArray(payload.options) ? payload.options : []
    dmenuMultiple = mode === "select" && payload.multiple === true
    dmenuOnChange = dmenuMultiple && Array.isArray(payload.onChange)
      && payload.onChange.every(function(arg) { return typeof arg === "string" }) ? payload.onChange : []
    dmenuChangeKey = String(payload.changeKey || JSON.stringify(dmenuOnChange))
    dmenuSelected = MenuModel.dmenuSelections(dmenuOptions, Array.isArray(payload.selected) ? payload.selected : [], dmenuOnChange.length > 0)
    dmenuSaved = dmenuSelected
    if (dmenuOnChange.length > 0)
      dmenuSelected = MenuModel.dmenuSelections(dmenuOptions, selectionProc.requestedSelection(), true)
    selectionFile = String(payload.selectionFile || "")
    doneFile = String(payload.doneFile || "")
    requestActive = !!doneFile
    dmenuWidth = Math.max(1, Number(payload.width || 300))
    dmenuMaxHeight = Math.max(0, Number(payload.maxHeight || 0))
    activeMenu = "root"
    navStack = []
    filterText = ""
    selectedIndex = 0
    cursorActive = mode !== "input"
    root.disarmPointer()
    opened = true
    rebuildDisplay()

    Qt.callLater(function() { filterInput.forceActiveFocus() })
  }

  function keybindingsTitle() {
    var entry = root.item("learn.keybindings")
    return (entry && entry.label) ? entry.label : "Keybindings"
  }

  function refreshKeybindings() {
    if (keybindingsProc.running) {
      root.keybindingsRefreshPending = true
      return
    }
    root.keybindingsRefreshPending = false
    keybindingsProc.collected = ""
    keybindingsProc.command = ["eshos-menu-keybindings", "--records"]
    keybindingsProc.running = true
  }

  function openKeybindings() {
    altHeld = false
    requestSerial += 1
    mode = "keybindings"
    dmenuPrompt = root.keybindingsTitle()
    dmenuOptions = root.keybindingsOptions
    dmenuMultiple = false
    dmenuOnChange = []
    dmenuChangeKey = ""
    dmenuSelected = []
    dmenuSaved = []
    selectionFile = ""
    doneFile = ""
    requestActive = false
    dmenuWidth = 800
    dmenuMaxHeight = 500
    activeMenu = "root"
    navStack = []
    filterText = ""
    selectedIndex = 0
    cursorActive = true
    panel.cardTop = -1
    panel.maxRowsHeight = -1
    root.disarmPointer()
    opened = true
    rebuildDisplay()
    keybindingsPreloadTimer.stop()
    root.refreshKeybindings()

    Qt.callLater(function() { filterInput.forceActiveFocus() })
  }
  ListModel { id: displayModel }

  // ----------------------------------------------------------- route surface
  //
  // The menu is opened through the standard plugin lifecycle:
  // `eshos-shell shell summon eshos.menu '{"menu":"system"}'`.
  // Callers may pass a real id (`system`, `setup.power`) or an alias declared
  // in JSONC (`power`, `reminder-set`). Unknown strings fall through to the
  // id-as-route behavior so misspellings still attempt to open the literal id.
  function resolveRoute(input) {
    return MenuModel.resolveRoute(root.items, root.itemOrder, input)
  }

  function openRoute(initialMenu) {
    var id = root.resolveRoute(initialMenu)
    var entry = root.items[id]
    // If the resolved id is an action (i.e. the user invoked an alias for
    // a leaf, e.g. `eshos menu summon screenrecord-stop`), run it directly
    // instead of opening an action with no children.
    if (entry && entry.kind === "action" && entry.action) {
      root.cancel()
      root.runAction(entry.action)
      return "ok"
    }
    // If it's a link (a redirect to another menu), follow the link.
    if (entry && entry.kind === "link" && entry.target) id = entry.target
    root.pendingInitialMenu = id
    root.openExistingMenu(id)
    return "ok"
  }

  function disarmPointer() {
    pointerGate.reset()
  }

  function selectUnderPointer(point) {
    resultList.forceLayout()
    var at = resultList.contentItem.mapFromItem(null, point.x, point.y)
    var index = resultList.indexAt(at.x, at.y)
    var item = resultList.itemAtIndex(index)
    if (item) root.selectFromPointer(index, item, item.mapFromItem(null, point.x, point.y))
  }

  function selectFromPointer(index, item, mouse) {
    if (!pointerGate.moved(item, mouse)) return
    if (!root.rowSelectable(index)) return
    root.cursorActive = true
    root.selectedIndex = index
  }

  Process {
    id: providerProc
    property string menuId: ""
    property string providerKey: ""
    property string collected: ""
    property int revision: 0
    stdout: SplitParser {
      onRead: function(data) { providerProc.collected += data + "\n" }
    }
    onExited: {
      if (providerProc.revision === root.providerRevision) {
        root.mergeProviderRows(providerProc.collected, providerProc.menuId, providerProc.providerKey)
        if (root.filterText.trim()) root.loadProvidersForSearch()
      }
      root.startNextProvider()
    }
  }

  Process {
    id: selectionProc
    property int serial: 0
    property string changeKey: ""
    property var selected: []
    property var queue: []
    property string collected: ""

    function requestedSelection() {
      for (var i = queue.length - 1; i >= 0; i--) {
        if (queue[i].key === root.dmenuChangeKey) return queue[i].selected
      }
      if (running && changeKey === root.dmenuChangeKey) return selected
      return root.dmenuSelected
    }

    function enqueue(values) {
      var selected = MenuModel.dmenuSelections(root.dmenuOptions, values, true)
      queue = queue.concat([{
        serial: root.requestSerial, key: root.dmenuChangeKey, selected: selected,
        command: root.dmenuOnChange.concat([JSON.stringify(selected)])
      }])
      if (!running) startNext()
    }

    function startNext() {
      if (queue.length === 0) return
      var change = queue[0]
      queue = queue.slice(1)
      serial = change.serial
      changeKey = change.key
      selected = change.selected
      collected = ""
      command = change.command
      running = true
    }

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: selectionProc.collected = text
    }
    onExited: function(exitCode) {
      if (changeKey === root.dmenuChangeKey && root.dmenuActive && root.dmenuOnChange.length > 0) {
        if (exitCode === 0) {
          var applied = selected
          if (collected.trim()) {
            try { applied = JSON.parse(collected) } catch (error) { applied = root.dmenuSelected }
          }
          if (Array.isArray(applied))
            root.dmenuSelected = MenuModel.dmenuSelections(root.dmenuOptions, applied, true)
          root.dmenuSaved = root.dmenuSelected
        } else {
          root.dmenuSelected = root.dmenuSaved
        }
        root.updateDmenuChecks()
      }
      startNext()
    }
  }

  Process {
    id: resultProc
    onExited: {
      if (root.applySerial === root.requestSerial)
        root.opened = false
    }
  }

  // Keep keybinding records warm in memory so SUPER+K opens on the first frame
  // with no subprocess in the open path. Preloaded once after startup settles
  // and refreshed on Hyprland config/layout changes or language switches.
  Process {
    id: keybindingsProc
    property string collected: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: keybindingsProc.collected = text
    }
    onExited: function(exitCode, exitStatus) {
      if (exitCode === 0 && exitStatus === 0 && keybindingsProc.collected.length > 0) {
        var firstLoad = !root.keybindingsLoaded
        if (keybindingsProc.collected !== root.keybindingsRaw) {
          var parsed = MenuModel.parseKeybindingsRecords(keybindingsProc.collected)
          root.keybindingsRaw = keybindingsProc.collected
          root.keybindingsEntries = parsed.entries
          root.keybindingsOptions = parsed.options
          root.keybindingsLoaded = true
          if (root.opened && root.mode === "keybindings") {
            if (firstLoad) {
              panel.cardTop = -1
              panel.maxRowsHeight = -1
            }
            root.dmenuOptions = root.keybindingsOptions
            root.rebuildDisplay()
          }
        } else if (firstLoad) {
          root.keybindingsLoaded = true
        }
      }
      if (root.keybindingsRefreshPending) Qt.callLater(function() { root.refreshKeybindings() })
    }
  }

  Timer {
    id: keybindingsPreloadTimer
    interval: 1000
    repeat: false
    running: true
    onTriggered: root.refreshKeybindings()
  }

  Timer {
    id: keybindingsRefreshTimer
    interval: 250
    repeat: false
    onTriggered: root.refreshKeybindings()
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || !event.name) return
      var name = String(event.name)
      if (name === "configreloaded" || name.indexOf("activelayout") !== -1)
        keybindingsRefreshTimer.restart()
    }
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: card
  }

  Connections {
    target: root.appLibrary
    function onAppsChanged() {
      if (root.providersLoaded["apps"]) root.mergeAppRows()
    }
    function onRemovalNeedsTerminal() {
      if (root.opened) root.cancel()
    }
  }

  // The JSONC sources are watched so live edits to the default file (or the
  // user extension at ~/.config/eshos/extensions/eshos-menu.jsonc) take
  // effect without restarting the shell.
  FileView {
    id: defaultMenuFile
    path: root.defaultMenuPath
    watchChanges: true
    printErrors: false
    onLoaded: { root.defaultMenuItems = MenuModel.keepMenuRows(root.defaultMenuItems, text(), true); root.defaultMenuSettled = true; root.rebuildItemsFromSources() }
    // A user file that loaded first held its evaluation for this one.
    onLoadFailed: { root.defaultMenuSettled = true; if (root.userMenuSettled) root.evaluateGuards() }
    onFileChanged: reload()
  }

  FileView {
    id: userMenuFile
    path: root.userMenuPath
    watchChanges: true
    printErrors: false
    onLoaded: { root.userMenuItems = MenuModel.keepMenuRows(root.userMenuItems, text(), false); root.userMenuSettled = true; root.rebuildItemsFromSources() }
    onLoadFailed: { root.userMenuItems = []; root.userMenuSettled = true; root.rebuildItemsFromSources() }
    onFileChanged: reload()
  }

  // The language choice and its catalog are watched the same way, so
  // picking a language under Setup retitles the menu with no shell restart.
  FileView {
    id: languageFile
    path: root.languagePath
    watchChanges: true
    printErrors: false
    onLoaded: root.setLanguage(text())
    onLoadFailed: root.setLanguage("")
    onFileChanged: reload()
  }

  FileView {
    id: menuCatalogFile
    path: root.eshosPath + "/default/i18n/" + root.language + "/menu.json"
    watchChanges: true
    printErrors: false
    onLoaded: { root.menuCatalog = root.parseCatalog(text()); root.rebuildItemsFromSources(true) }
    onLoadFailed: { root.menuCatalog = ({}); root.rebuildItemsFromSources(true) }
    onFileChanged: reload()
  }

  // ---------------------------------------------------------------- guards
  //
  // `when:` (visibility) and `checked:` (✓ marker) are bash expressions the
  // shell wasn't allowed to evaluate before the perf rewrite. Now the shell
  // batches them into one bash subprocess per (re)load so the open path
  // never has to wait on them.

  property var whenResults: ({})       // id → true|false (allow visibility)
  property var checkedResults: ({})    // id → true|false (show ✓)
  property var disabledResults: ({})   // id → true|false (dim, skip cursor)
  property bool guardsPending: false

  function evaluateGuards() {
    // Process ignores a command change while it is running, and `collected`
    // belongs to the run in flight, so a second evaluation cannot overwrite
    // the first: it would throw away the lines already read and never start.
    // The surviving tail then lands as the whole answer, and every id lost
    // with it goes back to showing, since a `when:` only hides on an explicit
    // false. Wait for the run in flight and evaluate once it lands instead.
    if (guardProc.running) {
      root.guardsPending = true
      return
    }
    root.guardsPending = false

    var script = MenuModel.guardScript(root.items)
    if (!script) {
      root.whenResults = ({})
      root.checkedResults = ({})
      root.disabledResults = ({})
      return
    }
    guardProc.collected = ""
    guardProc.command = ["bash", "-lc", script]
    guardProc.running = true
  }

  Process {
    id: guardProc
    property string collected: ""
    stdout: SplitParser {
      onRead: function(data) { guardProc.collected += data + "\n" }
    }
    onExited: function(exitCode, exitStatus) {
      // A batch that was killed rather than finished has only told us about
      // the rows it reached, and a row whose `when:` went unanswered shows.
      // Keep the last complete set rather than let a half-read one through.
      // A signal leaves the exit code at 0, so the status is what tells us.
      if (exitCode !== 0 || exitStatus !== 0) {
        if (root.guardsPending) Qt.callLater(function() { root.evaluateGuards() })
        return
      }

      var nextWhen = ({})
      var nextChecked = ({})
      var nextDisabled = ({})
      var lines = guardProc.collected.split("\n")
      for (var i = 0; i < lines.length; i++) {
        var line = lines[i].trim()
        if (!line) continue
        var colon = line.lastIndexOf(":")
        if (colon < 0) continue
        var value = line.substring(colon + 1) === "1"
        var rest = line.substring(0, colon)
        var tagAt = rest.lastIndexOf(":")
        if (tagAt < 0) continue
        var id = rest.substring(0, tagAt)
        var tag = rest.substring(tagAt + 1)
        if (tag === "w") nextWhen[id] = value
        else if (tag === "c") nextChecked[id] = value
        else if (tag === "d") nextDisabled[id] = value
      }
      root.whenResults = nextWhen
      root.checkedResults = nextChecked
      root.disabledResults = nextDisabled
      if (root.opened) root.rebuildDisplay()
      // Run the evaluation that had to stand aside. Deferred by a turn so the
      // process is settled before its command is set again.
      if (root.guardsPending) Qt.callLater(function() { root.evaluateGuards() })
    }
  }
  OverlayWindow {
    id: panel
    shown: root.opened && root.rowsLoaded
    WlrLayershell.namespace: "eshos-menu"

    // The card opens centered exactly as always. The first search keystroke
    // or submenu move freezes the top line where it currently sits — from
    // then on the card grows and shrinks downward instead of re-centering
    // on every resize, which made the menu jump around. The rows height is
    // frozen at the same moment, so the starting menu also caps how tall the
    // card may grow from there. Closing or changing screens unfreezes both.
    property int cardTop: -1
    property int maxRowsHeight: -1
    readonly property int centeredTop: Math.max(Style.gapsOut, Math.round((height - root.cardHeight) / 2))
    readonly property int effectiveCardTop: cardTop >= 0 ? cardTop : centeredTop
    function freezeCardTop() {
      if (root.mode === "keybindings" && !root.keybindingsLoaded) return
      if (shown && cardTop < 0) {
        cardTop = effectiveCardTop
        maxRowsHeight = root.visibleRowsHeight
      }
    }
    onShownChanged: if (!shown) { cardTop = -1; maxRowsHeight = -1 }
    onTargetScreenChanged: { cardTop = -1; maxRowsHeight = -1 }

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.cancel()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: Math.min(root.cardHeight, panel.height - Style.gapsOut - panel.effectiveCardTop)
      radius: root.cornerRadius
      anchors.horizontalCenter: parent.horizontalCenter
      y: panel.effectiveCardTop
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.BackButton
        onClicked: function(mouse) {
          if (!root.deleteConfirmOpen && (mouse.button === Qt.RightButton || mouse.button === Qt.BackButton)) {
            root.goBack()
          }
        }
      }

      Item {
        id: keyCatcher
        anchors.fill: parent
        z: root.deleteConfirmOpen ? 20 : 0

        // Focus is on filterInput, which forwards every key here first.
        Keys.onReleased: function(event) {
          if (event.key === Qt.Key_Alt) root.altHeld = false
        }

        Keys.onPressed: function(event) {
          root.altHeld = event.key === Qt.Key_Alt || (event.modifiers & Qt.AltModifier) !== 0

          if (root.deleteConfirmOpen) {
            // Swallow the rest too, or it would type into the search line behind the dialog.
            deleteConfirm.handleKey(event)
            event.accepted = true
            return
          }

          if (event.key === Qt.Key_Delete) {
            root.requestDeleteSelected()
            event.accepted = true
          } else if (event.key === Qt.Key_Escape) {
            if (root.filterText) root.setFilter("")
            else root.cancel()
            event.accepted = true
          } else if (Util.editsFilter(event, root.filterText)) {
            root.setFilter(Util.editedFilter(event, root.filterText))
            event.accepted = true
          } else if ((event.key === Qt.Key_Backspace || Util.readingKey(event) === Qt.Key_Left) && !root.filterText) {
            root.goBack()
            event.accepted = true
          } else if (event.key === Qt.Key_Up) {
            root.select(-1)
            event.accepted = true
          } else if (event.key === Qt.Key_Down) {
            root.select(1)
            event.accepted = true
          } else if (event.key === Qt.Key_PageUp) {
            root.select(-6)
            event.accepted = true
          } else if (event.key === Qt.Key_PageDown) {
            root.select(6)
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || Util.readingKey(event) === Qt.Key_Right) {
            if (root.dmenuActive) {
              if (root.mode === "input") root.applyDmenuSelection(root.filterText)
              else if (displayModel.count > 0) root.activateIndex(root.cursorActive ? root.selectedIndex : 0)
            } else if (root.cursorActive) root.activateIndex(root.selectedIndex)
            else root.settleCursor()
            event.accepted = true
          }
        }

        ConfirmDialog {
          id: deleteConfirm

          anchors.fill: parent
          opened: root.deleteConfirmOpen
          z: 10
          message: Commons.I18n.t("common.uninstallConfirm").arg((root.deleteTarget && root.deleteTarget.label) || "")
          confirmText: Commons.I18n.t("common.uninstall")
          background: root.background
          foreground: root.foreground
          scrim: root.scrim
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          cornerRadius: root.cornerRadius
          onCanceled: root.cancelDelete()
          onConfirmed: root.confirmDelete()
        }
      }

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        Rectangle {
          width: parent.width
          height: root.headerHeight
          radius: root.cornerRadius
          color: "transparent"

          PanelActionButton {
            id: backButton
            visible: root.activeMenu !== "root"
            enabled: !root.deleteConfirmOpen
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            iconText: Commons.I18n.rightToLeft ? "→" : "←"
            tooltipText: Commons.I18n.t("common.back")
            foreground: Util.alpha(root.foreground, 0.55)
            hoverColor: root.selectedText
            fontFamily: root.fontFamily
            fontSize: Style.font.heading
            onClicked: root.goBack()
          }

          FilterInput {
            id: filterInput
            anchors.left: backButton.visible ? backButton.right : parent.left
            anchors.leftMargin: backButton.visible ? Style.spacing.sm : 0
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            keyHandler: keyCatcher
            // Input-method commits bypass key handling, so the dialog has to refuse them here.
            readOnly: root.deleteConfirmOpen
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            onTextChanged: if (text !== root.filterText) root.setFilter(text)
          }

          Text {
            textFormat: Text.PlainText
            anchors.fill: filterInput
            verticalAlignment: Text.AlignVCenter
            visible: !root.filterText && !filterInput.preeditText
            text: root.dmenuActive ? (root.dmenuPrompt + "…") : ((root.item(root.activeMenu) ? (root.item(root.activeMenu).title || root.item(root.activeMenu).label) : "Go") + "…")
            color: root.foreground
            opacity: 0.58
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            elide: Text.ElideRight
          }

        }

        Item {
          width: parent.width
          height: root.visibleRowsHeight

          ListView {
            id: resultList
            anchors.fill: parent
            model: displayModel
            clip: true
            spacing: root.rowSpacing
            boundsBehavior: Flickable.StopAtBounds

            WheelHandler {
              acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
              target: null
              onWheel: function(event) { Util.wheelScroll(resultList, event, root.rowHeightForDetail("") * 3) }
            }

            section.property: "section"
            section.criteria: ViewSection.FullString
            section.delegate: Item {
              required property string section

              width: ListView.view.width
              height: section === "drilldown" ? root.dividerHeight : 0
              visible: section === "drilldown"

              Rectangle {
                anchors.left: parent.left
                anchors.leftMargin: Style.space(4)
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                height: Style.spacing.hairline
                color: Util.alpha(root.foreground, 0.2)
              }
            }

            delegate: BorderSurface {
              id: row
              required property int index
              required property string itemId
              required property string kind
              required property string icon
              required property string iconFont
              required property string appIcon
              required property string appId
              required property string label
              required property string target
              required property string detail
              required property string path
              required property string action
              required property int childCount
              required property bool disabled

              readonly property bool hasCursor: root.cursorActive && row.index === root.selectedIndex
              readonly property bool isApp: row.kind === "app"
              readonly property bool hasIcon: row.icon.length > 0 || row.isApp

              width: ListView.view.width
              height: root.rowHeightForDetail(row.detail)
              // Faded: the row is here to say the software is already
              // installed, not to be picked.
              opacity: row.disabled ? 0.4 : 1
              // The entry standing in for this row while Alt is held.
              readonly property var altVariant: root.altHeld && row.kind === "action" ? root.altVariantFor(row.itemId) : null
              radius: root.cornerRadius
              color: row.hasCursor ? root.selectedBackground : "transparent"
              borderSpec: row.hasCursor ? root.selectedBorderSpec : Border.none()

              Rectangle {
                visible: false
                width: Style.space(4)
                height: parent.height - Style.space(18)
                radius: Math.min(root.cornerRadius, Style.space(4))
                color: root.selectedBackground
                anchors.left: parent.left
                anchors.leftMargin: root.rowReservedBorderLeft + Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                id: iconText
                textFormat: Text.PlainText
                visible: row.hasIcon && !row.isApp
                readonly property string glyphFont: row.altVariant ? row.altVariant.iconFont : row.iconFont
                text: row.altVariant ? row.altVariant.icon : row.icon
                color: row.hasCursor ? root.selectedText : root.foreground
                font.family: glyphFont.length > 0 ? glyphFont : root.fontFamily
                font.pixelSize: Style.font.iconLarge
                width: Style.space(36)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                anchors.left: parent.left
                anchors.leftMargin: root.rowReservedBorderLeft + Style.space(8)
                y: contentColumn.y + labelText.y + (labelText.height - height) / 2
              }

              Image {
                id: appIconImage
                visible: row.isApp
                width: Style.font.iconLarge
                height: Style.font.iconLarge
                fillMode: Image.PreserveAspectFit
                // Decode at physical pixels — a logical-size decode leaves
                // PNG icons upscaled and blurry on HiDPI displays.
                sourceSize.width: width * Screen.devicePixelRatio
                sourceSize.height: height * Screen.devicePixelRatio
                source: row.isApp && root.appLibrary ? root.appLibrary.iconSource(row.appIcon) : ""
                asynchronous: true
                anchors.left: parent.left
                anchors.leftMargin: root.rowReservedBorderLeft + Style.space(8) + (Style.space(36) - width) / 2
                y: contentColumn.y + labelText.y + (labelText.height - height) / 2
              }

              HoverHandler { id: rowHover }

              Column {
                id: contentColumn
                anchors.left: row.hasIcon ? iconText.right : parent.left
                anchors.leftMargin: row.hasIcon ? Style.space(6) : root.rowReservedBorderLeft + Style.space(18)
                anchors.right: row.isApp ? uninstallButton.left : trail.left
                anchors.rightMargin: Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(3)

                Text {
                  id: labelText
                  textFormat: Text.PlainText
                  width: parent.width
                  text: row.altVariant ? root.labelFor(row.altVariant) : row.label
                  color: row.hasCursor ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.heading
                  font.weight: Font.Medium
                  elide: Text.ElideRight
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  // A parent path's separator points along the reading direction.
                  text: Commons.I18n.rightToLeft && row.kind !== "dmenu" ? row.detail.replace(/ › /g, " ‹ ") : row.detail
                  visible: (root.filterText || row.kind === "dmenu") && row.detail.length > 0
                  color: root.foreground
                  opacity: 0.52
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  elide: Text.ElideRight
                }
              }

              Row {
                id: trail
                width: Style.space(14)
                anchors.right: parent.right
                anchors.rightMargin: root.rowReservedBorderRight + Style.space(8)
                y: contentColumn.y + labelText.y + (labelText.height - height) / 2
                spacing: 0

                Text {
                  textFormat: Text.PlainText
                  visible: false
                  text: row.childCount
                  color: root.foreground
                  opacity: 0.45
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  textFormat: Text.PlainText
                  text: row.kind === "menu" || row.kind === "link" ? (Commons.I18n.rightToLeft ? "‹" : "›") : ""
                  color: row.hasCursor ? root.selectedText : root.foreground
                  opacity: row.kind === "menu" || row.kind === "link" ? 0.36 : 0
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.heading
                  font.weight: Font.Normal
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              MouseArea {
                id: mouseArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: row.disabled ? Qt.ArrowCursor : Qt.PointingHandCursor
                onEntered: root.selectFromPointer(row.index, row, {
                  x: mouseArea.mouseX,
                  y: mouseArea.mouseY
                })
                onPositionChanged: function(mouse) {
                  root.selectFromPointer(row.index, row, mouse)
                }
                onClicked: function(mouse) {
                  if (row.disabled) return
                  root.altHeld = (mouse.modifiers & Qt.AltModifier) !== 0
                  root.cursorActive = true
                  root.selectedIndex = row.index
                  root.activateIndex(row.index, mouseArea.mapToItem(null, mouse.x, mouse.y))
                }
              }

              PanelActionButton {
                id: uninstallButton
                visible: row.isApp && !row.disabled && row.hasCursor && rowHover.hovered && !root.deleteConfirmOpen
                anchors.right: parent.right
                anchors.rightMargin: root.rowReservedBorderRight + Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                iconText: "󰆴"
                tooltipText: Commons.I18n.t("common.uninstall")
                foreground: Util.alpha(root.selectedText, 0.55)
                hoverColor: Commons.Colors.urgent
                fontFamily: root.fontFamily
                onClicked: root.requestDeleteSelected()
              }
            }
          }

          // Scroll scrims. The clipped row already marks the fold at rest;
          // these keep both edges honest once the list has been scrolled,
          // when content hides above the card top as well as below. Strength
          // tracks the distance still hidden past each edge rather than
          // animating on a clock, so a programmatic jump — wrapping from the
          // last row back to the first — lands with the fade already applied.
          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.min(Style.space(28), parent.height / 2)
            visible: opacity > 0
            opacity: resultList.contentHeight > resultList.height
              ? Math.max(0, Math.min(1, (resultList.contentY - resultList.originY) / height))
              : 0
            gradient: Gradient {
              GradientStop { position: 0; color: root.background }
              GradientStop { position: 1; color: Util.alpha(root.background, 0) }
            }
          }

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.min(Style.space(28), parent.height / 2)
            visible: opacity > 0
            opacity: resultList.contentHeight > resultList.height
              ? Math.max(0, Math.min(1, (resultList.originY + resultList.contentHeight - resultList.height - resultList.contentY) / height))
              : 0
            gradient: Gradient {
              GradientStop { position: 0; color: Util.alpha(root.background, 0) }
              GradientStop { position: 1; color: root.background }
            }
          }

          Column {
            anchors.centerIn: parent
            spacing: Style.space(8)
            visible: displayModel.count === 0 && root.mode !== "input" && !(root.mode === "keybindings" && keybindingsProc.running && !root.keybindingsLoaded)

            Text {
              text: "󰈉"
              color: root.selectedText
              opacity: 0.8
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
              horizontalAlignment: Text.AlignHCenter
              width: Style.space(320)
            }

            Text {
              textFormat: Text.PlainText
              text: root.filterText ? Commons.I18n.t("common.noMatchesFor").arg(root.filterText) : Commons.I18n.t("menu.nothingHere")
              color: root.foreground
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              horizontalAlignment: Text.AlignHCenter
              width: Style.space(320)
            }
          }
        }

        Item {
          width: parent.width
          height: 0
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/Keys.js
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/Keys.js <<'ESHOS_FILE'
.pragma library

// A pressed shortcut written as Hyprland's binds want it, for PilotView's
// recorder.

var order = ["SUPER", "CTRL", "ALT", "SHIFT"]

function modifierOf(key) {
  if (key === Qt.Key_Meta || key === Qt.Key_Super_L || key === Qt.Key_Super_R) return "SUPER"
  if (key === Qt.Key_Control) return "CTRL"
  if (key === Qt.Key_Alt) return "ALT"
  if (key === Qt.Key_Shift) return "SHIFT"
  return ""
}

// What is held: the event's own flags, and the modifier keys seen go down
// (a modifier's own press doesn't carry its flag).
function modifiers(event, seen) {
  var on = {
    SUPER: !!(event.modifiers & Qt.MetaModifier),
    CTRL: !!(event.modifiers & Qt.ControlModifier),
    ALT: !!(event.modifiers & Qt.AltModifier),
    SHIFT: !!(event.modifiers & Qt.ShiftModifier)
  }
  for (var i = 0; i < seen.length; i++) on[seen[i]] = true
  var own = modifierOf(event.key)
  if (own) on[own] = true
  return order.filter(function(m) { return on[m] })
}

function name(event) {
  var key = event.key
  var keypad = !!(event.modifiers & Qt.KeypadModifier)
  if (!keypad) {
    if (key >= Qt.Key_A && key <= Qt.Key_Z) return String.fromCharCode(key)
    if (key >= Qt.Key_0 && key <= Qt.Key_9) return String.fromCharCode(key)
  }
  if (key >= Qt.Key_F1 && key <= Qt.Key_F35) return "F" + (key - Qt.Key_F1 + 1)

  var named = {}
  named[Qt.Key_Space] = "SPACE"
  named[Qt.Key_Return] = "Return"
  named[Qt.Key_Escape] = "Escape"
  named[Qt.Key_Tab] = "Tab"
  named[Qt.Key_Backtab] = "Tab"
  named[Qt.Key_Backspace] = "BackSpace"
  named[Qt.Key_Delete] = "Delete"
  named[Qt.Key_Insert] = "Insert"
  named[Qt.Key_Home] = "Home"
  named[Qt.Key_End] = "End"
  named[Qt.Key_PageUp] = "Page_Up"
  named[Qt.Key_PageDown] = "Page_Down"
  named[Qt.Key_Left] = "left"
  named[Qt.Key_Right] = "right"
  named[Qt.Key_Up] = "up"
  named[Qt.Key_Down] = "down"
  named[Qt.Key_Print] = "Print"
  named[Qt.Key_Period] = "period"
  named[Qt.Key_Comma] = "comma"
  named[Qt.Key_Slash] = "slash"
  named[Qt.Key_Semicolon] = "semicolon"
  named[Qt.Key_Apostrophe] = "apostrophe"
  named[Qt.Key_BracketLeft] = "bracketleft"
  named[Qt.Key_BracketRight] = "bracketright"
  named[Qt.Key_Backslash] = "backslash"
  named[Qt.Key_Minus] = "minus"
  named[Qt.Key_Equal] = "equal"
  named[Qt.Key_QuoteLeft] = "grave"
  if (!keypad && named[key]) return named[key]

  // Shift turns a key into its other symbol, and binds want the plain one.
  // Named only where the key sits where a US keyboard has it; elsewhere the
  // guess could be wrong, so the key's own number is used.
  var shifted = [
    [Qt.Key_Exclam, 10, "1"], [Qt.Key_At, 11, "2"], [Qt.Key_NumberSign, 12, "3"],
    [Qt.Key_Dollar, 13, "4"], [Qt.Key_Percent, 14, "5"], [Qt.Key_AsciiCircum, 15, "6"],
    [Qt.Key_Ampersand, 16, "7"], [Qt.Key_Asterisk, 17, "8"], [Qt.Key_ParenLeft, 18, "9"],
    [Qt.Key_ParenRight, 19, "0"], [Qt.Key_Underscore, 20, "minus"], [Qt.Key_Plus, 21, "equal"],
    [Qt.Key_BraceLeft, 34, "bracketleft"], [Qt.Key_BraceRight, 35, "bracketright"],
    [Qt.Key_Colon, 47, "semicolon"], [Qt.Key_QuoteDbl, 48, "apostrophe"],
    [Qt.Key_AsciiTilde, 49, "grave"], [Qt.Key_Bar, 51, "backslash"],
    [Qt.Key_Less, 59, "comma"], [Qt.Key_Greater, 60, "period"], [Qt.Key_Question, 61, "slash"]
  ]
  for (var i = 0; i < shifted.length; i++)
    if (!keypad && shifted[i][0] === key && shifted[i][1] === event.nativeScanCode) return shifted[i][2]

  return "code:" + event.nativeScanCode
}

// "SUPER + period" → "Super + ."
function pretty(keys) {
  var words = { SUPER: "Super", CTRL: "Ctrl", ALT: "Alt", SHIFT: "Shift", SPACE: "Space",
    period: ".", comma: ",", slash: "/", semicolon: ";", apostrophe: "'", bracketleft: "[",
    bracketright: "]", backslash: "\\", minus: "-", equal: "=", grave: "`" }
  return String(keys).split(" + ").map(function(part) {
    return words.hasOwnProperty(part) ? words[part] : part.replace(/^code:/, "Key ")
  }).join(" + ")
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
  property var queued: []
  property string answer: ""
  property string error: ""
  property var confirm: null
  property var target: null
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
    if (how !== "paste") {
      dropped = true
      transcript = ""
    }
    send({ op: "field", text: text, how: how })
  }

  function submit() {
    var text = draft !== "" ? draft : transcript
    send({ op: "submit", text: text })
    // With words to go on, the keyboard is handed back at once: what Pilot
    // types next must not land in this field.
    if (text.trim() === "") return
    sent.restart()
    step = ""
    by = ""
    phase = "thinking"
    closeQuietly()
  }
  // A state sent before the daemon read the request must not reopen the field.
  Timer { id: sent; interval: 500 }

  function listen() {
    dropped = false
    draft = ""
    send({ op: "listen" })
  }

  property int answeredId: -1
  function reply(allow) {
    if (!confirm || confirm.id === answeredId) return
    answeredId = confirm.id
    send({ op: "answer", id: confirm.id, allow: allow })
    closeQuietly()
  }

  // ---------- Keys and clicks ----------

  function trigger() {
    if (host.view === "polkit") return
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

  function endSession() {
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
    onPressed: pilotAddon.endSession()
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
      if (pilotAddon.host.view === "pilot") {
        pilotAddon.shownMode = pilotAddon.mode
        pilotAddon.wasOpen = true
        return
      }
      if (!pilotAddon.wasOpen) return
      pilotAddon.wasOpen = false
      pilotAddon.reading = false
      pilotAddon.wantTrigger = false
      if (pilotAddon.quiet) return
      var to = pilotAddon.host.view
      var mode = pilotAddon.shownMode
      pilotAddon.opening = false
      if (mode === "field") pilotAddon.send({ op: "close" })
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
    queued = s.queued || []
    answer = String(s.answer || "")
    error = String(s.error || "")
    confirm = s.confirm || null
    if (!confirm) answeredId = -1
    target = s.target || null
    phase = next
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
      closeQuietly()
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
    if (!covered) host.view = "pilot"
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
  // While working, the request without the note a correction carries.
  readonly property string task: request.split("\n")[0]
  readonly property string hearing: voiceState === "failed" ? "Can’t listen: " + transcript
    : voiceState === "pasting" || voiceState === "transcribing" ? "Transcribing…"
    : transcript !== "" ? "Heard: " + transcript.replace(/\s+/g, " ")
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
    : working && continuous ? restHeight + (queued.length > 0 ? 38 : 20)
    : working || waiting ? restHeight : Math.max(restHeight, Math.min(replyHeight, messageHeight) + 26)
  pillRadius: pillHeight > restHeight ? 24 : 0
  function pillClicked() {
    if (compact) { send({ op: "expand" }); return }
    if (working) return
    if (waiting) { host.view = "pilot"; return }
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
    phase = "idle"
    kept = ""
    continuous = false
    compact = false
    voiceState = "off"
    transcript = ""
    confirm = null
    target = null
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

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import "../../components"
import "../terminal"
import "Keys.js" as KeyNames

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

  // The island takes each mode's shape.
  readonly property int surfaceWidth: mode === "answer" ? 580 : mode === "field" ? 460 : 420
  readonly property int surfacePadding: mode === "answer" ? 28 : mode === "field" ? 14 : 18
  readonly property int surfaceRadius: mode === "answer" ? 44 : mode === "field" ? 36 : 30

  implicitHeight: mode === "field" ? field.height
    : mode === "confirm" ? question.implicitHeight
    : mode === "keys" ? recorder.implicitHeight
    : mode === "answer" ? reader.implicitHeight
    : away.implicitHeight

  // The keyboard is taken as the view opens and whenever its mode changes,
  // and taken back if something else in the island gets it.
  function takeFocus() {
    if (!active || pilot.compact) return
    if (mode === "field") input.forceActiveFocus()
    else if (mode === "confirm") question.forceActiveFocus()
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
    if (pilot.continuous) pilot.endSession()
    else host.view = "rest"
  }

  // ---------- The field ----------

  Rectangle {
    id: field
    width: parent.width
    height: 44
    radius: 22
    visible: view.mode === "field"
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
      anchors.right: mic.left
      anchors.rightMargin: 10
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
        onTextChanged: if (view.active && !field.setting) view.pilot.edited(text, field.pasting || field.delivered() ? "paste" : "type")
        // Composition is typing. A direct input-method commit during
        // Wispr's paste window has no key or preedit.
        onPreeditTextChanged: {
          if (!view.active || preeditText === "") return
          field.keyed = true
          if (!view.pilot.dropped) view.pilot.edited(text, "type")
        }
        onAccepted: view.pilot.submit()
        onActiveFocusChanged: if (!activeFocus) Qt.callLater(view.takeFocus)
        // A paste (yours, or Wispr Flow's Ctrl+V) is not typing.
        Keys.onPressed: function(event) {
          if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) {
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
        text: input.text === "" ? view.pilot.transcript.replace(/\s+/g, " ") : ""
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
        text: voice === "listening" ? "Listening… or type"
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
      SiriDots {
        anchors.centerIn: parent
        width: implicitWidth
        height: implicitHeight
        scale: 0.7
        visible: mic.busy
        running: visible && view.active
        layer.enabled: view.theme.luminance(view.theme.background) > 0.45
        layer.effect: MultiEffect { brightness: -0.85 }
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
    pilot: view.pilot
    wanted: view.active && view.mode !== "field" && view.pilot.receiving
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
    }
    onVisibleChanged: if (visible) arm()
    readonly property var askId: ask.id
    onAskIdChanged: { arm(); details.contentY = 0 }
    Timer { id: arming; interval: 400; onTriggered: question.armed = true }

    Keys.onPressed: function(event) {
      var key = event.key
      if (key === Qt.Key_Down || key === Qt.Key_Up)
        details.contentY = Math.max(0, Math.min(details.contentHeight - details.height,
          details.contentY + (key === Qt.Key_Down ? 45 : -45)))
      else if (key === Qt.Key_Left || key === Qt.Key_Right || key === Qt.Key_Tab || key === Qt.Key_Backtab)
        yes = !yes
      else if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) {
        if (armed && !event.isAutoRepeat) view.pilot.reply(yes)
      } else if (key === Qt.Key_Escape) {
        if (view.pilot.continuous) view.pilot.endSession()
        else view.pilot.reply(false)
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
      RowLayout {
        Layout.alignment: Qt.AlignRight
        spacing: 8
        PanelButton {
          theme: view.theme
          label: "Cancel"
          focused: !question.yes
          onClicked: view.pilot.reply(false)
        }
        PanelButton {
          theme: view.theme
          primary: true
          label: question.ask.action || "Allow"
          focused: question.yes
          onClicked: view.pilot.reply(true)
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

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import "../../components"

// Pilot on the island while its view is closed (see PilotAddon): thinking or
// acting, listening, or showing a result. It never takes the keyboard.
Item {
  id: pill
  required property var pilot
  readonly property var host: pilot.host
  readonly property var theme: host.theme
  readonly property bool working: pilot.working
  readonly property bool waiting: pilot.waiting
  readonly property bool compact: pilot.compact
  readonly property bool failed: pilot.phase === "error"
  readonly property bool shown: pilot.pillShown

  opacity: shown ? 1 : 0
  visible: opacity > 0.01
  enabled: shown
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  PillReveal { id: reveal; theme: pill.theme; shown: pill.shown }
  HoverHandler {
    enabled: pill.shown
    onHoveredChanged: pill.pilot.hovered = hovered
  }

  PilotSink {
    pilot: pill.pilot
    wanted: pill.pilot.receiving && !pill.pilot.open
  }

  // Leading: Siri's dots while thinking; while acting, a pointer in a ring
  // with an arc going slowly round it; then the check or the mark.
  Item {
    id: lead
    anchors.left: parent.left
    anchors.leftMargin: 12
    y: (pill.pilot.restHeight - height) / 2
    width: 24
    height: 24
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }

    Row {
      height: 20
      anchors.centerIn: parent
      spacing: 2
      visible: pill.compact
      Repeater {
        model: [0.45, 0.75, 1, 0.65, 0.4]
        delegate: Rectangle {
          required property real modelData
          anchors.verticalCenter: parent.verticalCenter
          width: 2.5
          radius: 1.25
          color: pill.theme.accent
          height: 3 + 15 * modelData * Math.sqrt(pill.pilot.voiceState === "listening" ? pill.pilot.level : 0)
          Behavior on height { NumberAnimation { duration: 70 } }
        }
      }
    }

    SiriDots {
      anchors.centerIn: parent
      width: implicitWidth
      height: implicitHeight
      scale: 0.68
      visible: pill.pilot.phase === "thinking"
      running: visible && pill.shown
      // The dots are white; on a light fill they are darkened to be seen.
      layer.enabled: pill.theme.luminance(pill.theme.background) > 0.45
      layer.effect: MultiEffect { brightness: -0.85 }
    }

    Item {
      anchors.fill: parent
      visible: pill.pilot.phase === "acting"
      Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "transparent"
        border.width: 2
        border.color: pill.theme.accentFill("medium")
      }
      Shape {
        id: arc
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          fillColor: "transparent"
          strokeColor: pill.theme.accent
          strokeWidth: 2
          capStyle: ShapePath.RoundCap
          PathAngleArc { centerX: 12; centerY: 12; radiusX: 11; radiusY: 11; startAngle: -90; sweepAngle: 100 }
        }
      }
      AmbientRotation { target: arc; period: 2200; running: pill.shown && pill.pilot.phase === "acting" }
      Text {
        anchors.centerIn: parent
        text: "󰇀"
        color: pill.theme.text
        font.family: pill.theme.fontFamily
        font.pixelSize: 13
      }
    }

    Rectangle {
      anchors.fill: parent
      radius: width / 2
      visible: !pill.working && !pill.compact
      color: pill.waiting ? pill.theme.withAlpha(pill.theme.urgent, 0.22)
        : pill.failed ? pill.theme.system.red : pill.theme.system.green
      Text {
        anchors.centerIn: parent
        text: pill.waiting ? "?" : pill.failed ? "!" : "󰄬"
        color: pill.waiting ? pill.theme.urgent : "#000000"
        font.family: pill.waiting || pill.failed ? pill.theme.textFontFamily : pill.theme.fontFamily
        font.pixelSize: 14
        font.weight: Font.Bold
      }
    }

    MouseArea {
      anchors.fill: parent
      anchors.margins: -6
      enabled: pill.working
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.pilot.settings()
    }
  }

  // Working: who asked for it, when not the person, over the step; under it,
  // in an ongoing session, what it hears and what comes next.
  Column {
    id: doing
    anchors.left: lead.right
    anchors.leftMargin: 10
    anchors.right: stop.left
    anchors.rightMargin: 10
    y: pill.pilot.continuous ? 6 : (pill.height - height) / 2
    visible: pill.working
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 1 }
    Text {
      width: parent.width
      visible: pill.pilot.by !== ""
      text: pill.pilot.by
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: pill.theme.secondary
      font.family: pill.theme.textFontFamily
      font.pixelSize: pill.theme.size.footnote
      font.weight: Font.Medium
      font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.footnote)
    }

    // The step changes by the old one rising out as the new one comes in.
    // Steps arriving faster than that wait their turn, and only the latest
    // is shown, so it doesn't flicker.
    Item {
      id: steps
      width: parent.width
      height: current.implicitHeight
      clip: true
      // Never a bare "Waiting": say what for.
      readonly property string next: pill.pilot.step.startsWith("Waiting for the screen") ? "Waiting · " + pill.pilot.task
        : pill.pilot.step !== "" ? pill.pilot.step
        : (pill.pilot.phase === "acting" ? "Working" : "Thinking") + (pill.pilot.task !== "" ? " · " + pill.pilot.task : "")
      property string now: ""
      property string before: ""
      property real progress: 1
      function swap() {
        if (next === now || change.running || hold.running) return
        before = now
        now = next
        hold.restart()
        change.restart()
      }
      onNextChanged: swap()
      Component.onCompleted: { now = next }
      Timer { id: hold; interval: 280; onTriggered: steps.swap() }
      MotionAnimation { id: change; theme: pill.theme; target: steps; property: "progress"; from: 0; to: 1; pace: "standard" }
      StepText {
        id: current
        text: steps.now
        y: (1 - steps.progress) * height * 0.6
        opacity: steps.progress
      }
      StepText {
        text: steps.before
        visible: change.running
        y: -steps.progress * height * 0.6
        opacity: 1 - steps.progress
      }
    }
    Line {
      visible: pill.pilot.continuous
      text: pill.pilot.hearing
    }
    Line {
      visible: pill.pilot.queued.length > 0
      text: "Next: " + pill.pilot.queued.join(" · ")
    }
  }

  // Listening, or waiting on an answer: one line.
  Text {
    anchors.left: lead.right
    anchors.leftMargin: 12
    anchors.verticalCenter: lead.verticalCenter
    width: stop.visible ? Math.max(0, stop.x - x - 8) : parent.width - x - 16
    visible: pill.compact || pill.waiting
    text: pill.compact ? (pill.pilot.transcript.replace(/\s+/g, " ").trim() || "Listening…")
      : (pill.pilot.confirm ? pill.pilot.confirm.title : "")
    textFormat: Text.PlainText
    elide: pill.compact ? Text.ElideLeft : Text.ElideRight
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.Medium
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 1 }
  }

  // The reply, whole. While listening again it sits under that line.
  Flickable {
    id: said
    readonly property bool below: pill.compact
    x: below ? 24 : lead.x + lead.width + 12
    y: below ? pill.pilot.restHeight : Math.max(0, (pill.height - height) / 2)
    width: pill.pilot.messageLimit
    height: Math.min(pill.pilot.replyHeight, body.implicitHeight)
    visible: !pill.working && !pill.waiting && (!below || pill.pilot.kept !== "")
    contentHeight: body.implicitHeight
    clip: true
    interactive: contentHeight > height
    boundsBehavior: Flickable.StopAtBounds
    opacity: reveal.middleIn
    OverlayScrollbar { flickable: said; parent: said; theme: pill.theme }
    PilotReply {
      id: body
      width: said.width
      theme: pill.theme
      text: said.below ? pill.pilot.kept : pill.pilot.message
    }
    TapHandler { onTapped: pill.pilot.pillClicked() }
  }

  Rectangle {
    id: stop
    anchors.right: parent.right
    anchors.rightMargin: 10
    y: (pill.pilot.restHeight - height) / 2
    width: 26
    height: 26
    radius: 13
    visible: pill.pilot.pillCanStop
    Accessible.role: Accessible.Button
    Accessible.name: "Stop Pilot"
    Accessible.onPressAction: pill.pilot.stop()
    color: stopMouse.containsMouse ? pill.theme.fill("stronger") : pill.theme.fill("strong")
    Behavior on color { MotionColorAnimation { theme: pill.theme } }
    opacity: reveal.trailingIn
    scale: stopMouse.pressed ? 0.92 : 1
    Behavior on scale { MotionAnimation { theme: pill.theme; pace: stopMouse.pressed ? "press" : "standard" } }
    Rectangle {
      anchors.centerIn: parent
      width: 9
      height: 9
      radius: 2
      color: pill.theme.urgent
    }
    MouseArea {
      id: stopMouse
      anchors.fill: parent
      anchors.margins: -6
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.pilot.stop()
    }
    TapHandler {
      acceptedDevices: PointerDevice.TouchScreen
      gesturePolicy: TapHandler.ReleaseWithinBounds
      onTapped: pill.pilot.stop()
    }
  }

  component Line: Text {
    width: parent.width
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.theme.secondary
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.footnote
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.footnote)
  }

  component StepText: Text {
    width: steps.width
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.DemiBold
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotReply.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotReply.qml <<'ESHOS_FILE'
import QtQuick

// A reply from Pilot: its first line as the headline, the rest as rows. Long
// lines wrap; nothing is cut off. Plain text, as it can quote the screen.
// Sized from the text alone, so a hidden copy can measure it.
Item {
  id: reply
  required property var theme
  property string text: ""
  property int size: theme.size.body
  property color color: theme.text
  readonly property int split: text.indexOf("\n")
  readonly property real contentWidth: Math.ceil(Math.max(head.contentWidth, split < 0 ? 0 : rows.contentWidth))
  implicitHeight: head.implicitHeight + (split < 0 ? 0 : 4 + rows.implicitHeight)
  height: implicitHeight

  Text {
    id: head
    width: reply.width
    text: reply.split < 0 ? reply.text : reply.text.slice(0, reply.split)
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    color: reply.color
    font.family: reply.theme.textFontFamily
    font.pixelSize: reply.size
    font.weight: reply.split < 0 ? Font.Medium : Font.DemiBold
    font.letterSpacing: reply.theme.tracking(reply.theme.textFontFamily, reply.size)
  }
  Text {
    id: rows
    y: head.implicitHeight + 4
    width: reply.width
    visible: reply.split >= 0
    text: reply.split < 0 ? "" : reply.text.slice(reply.split + 1)
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    lineHeight: 1.25
    color: reply.theme.secondary
    font.family: reply.theme.textFontFamily
    font.pixelSize: reply.size
    font.letterSpacing: reply.theme.tracking(reply.theme.textFontFamily, reply.size)
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotSink.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotSink.qml <<'ESHOS_FILE'
import QtQuick

// Where Wispr Flow's words land when the field is not on screen, out of sight.
// Keys the person presses in that moment are not words from it.
TextInput {
  id: sink
  required property var pilot
  property bool wanted: false
  property bool reported: false
  readonly property bool ready: enabled && activeFocus && Window.active
  signal released()

  width: 1
  height: 1
  opacity: 0
  enabled: wanted
  function take() {
    reported = false
    clear()
    if (enabled) forceActiveFocus()
    else released()
  }
  onEnabledChanged: take()
  Component.onCompleted: if (enabled) take()
  onReadyChanged: if (ready && !reported) { reported = true; pilot.send({ op: "focused" }) }
  onTextChanged: if (enabled && text !== "") pilot.send({ op: "field", text: text, how: "paste" })
  Keys.onPressed: function(event) {
    // Escape still means what it means around it.
    if (event.key === Qt.Key_Escape) return
    if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) paste()
    event.accepted = true
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotTarget.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotTarget.qml <<'ESHOS_FILE'
import QtQuick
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
  visible: pilot.host.view !== "polkit" && (here || outline.opacity > 0.01)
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
}
ESHOS_FILE

# source: desktop/root/usr/lib/systemd/user/eshos-pilot.service
put 644 /usr/lib/systemd/user/eshos-pilot.service <<'ESHOS_FILE'
[Unit]
Description=Pilot, which works the screen for you and your agents
# Needs the compositor and the sound server, and the PATH of the session, where
# the agents' commands are.
After=graphical-session.target pipewire.service
PartOf=graphical-session.target
ConditionEnvironment=WAYLAND_DISPLAY

[Service]
Type=simple
ExecStart=/usr/bin/eshos-pilot daemon
Restart=always
RestartSec=1
# The agents it starts go with it.
KillMode=control-group
TimeoutStopSec=3

[Install]
WantedBy=graphical-session.target
ESHOS_FILE

# source: desktop/root/usr/share/licenses/eshos-pilot/Freefall
put 644 /usr/share/licenses/eshos-pilot/Freefall <<'ESHOS_FILE'
MIT License

Copyright (c) 2026 Freefall contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
ESHOS_FILE

# source: desktop/skel/.config/hypr/bindings.lua
put 644 /etc/skel/.config/hypr/bindings.lua <<'ESHOS_FILE'
local function bind(keys, description, command, options)
  hl.unbind(keys)
  o.bind(keys, description, command, options)
end

bind("SUPER + Q", "Close window", hl.dsp.window.close())
hl.unbind("SUPER + T")
bind("ALT + SPACE", "Vicinae", "vicinae toggle")

hl.unbind("SUPER + V")
bind("SUPER + V", "Clipboard manager", "eshos-shell shell toggle eshos.clipboard")
bind("SUPER + F", "Toggle window floating/tiling", hl.dsp.window.float({ action = "toggle" }))
bind("SUPER + SHIFT + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
bind("SUPER + CTRL + L", "Toggle workspace layout", "eshos-hyprland-workspace-layout-toggle")

bind("SUPER + CTRL + G", "Toggle window grouping", hl.dsp.group.toggle())

bind("SUPER + CTRL + E", "Emoji picker", "eshos-menu-emoji")

local function delete_to_boundary(boundary, delete_key)
  return function()
    hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL + SHIFT", key = boundary }))
    hl.dispatch(hl.dsp.send_shortcut({ mods = "", key = delete_key }))
  end
end

bind("ALT + BACKSPACE", "Delete text to start", delete_to_boundary("HOME", "BACKSPACE"))
bind("ALT + DELETE", "Delete text to end", delete_to_boundary("END", "DELETE"))

bind("SUPER + CTRL + S", "Toggle screensaver", "eshos-toggle-screensaver")

bind("SUPER + PRINT", "Screenshot", "eshos-capture-screenshot")
bind("PRINT", "Screenshot fullscreen", "eshos capture screenshot fullscreen copy")
bind("SHIFT + PRINT", "Screenshot selector", "eshos screenshot")
bind("CTRL + PRINT", "Color picking", "pkill hyprpicker || hyprpicker -a")
bind("ALT + PRINT", "Extract text", "eshos-capture-text")

bind("SUPER + ALT + W", "Open Weather", "eshos-notification-weather")
bind("SUPER + CTRL + T", "Tailscale devices", "eshos-shell guilhermerisu.island show tailscale")
bind("SUPER + XF86AudioMute", "Switch audio output", "eshos-audio-output-switch", { locked = true })

bind("SUPER + L", "Lock screen", "eshos-system-lock")
bind("SUPER + SHIFT + L", "Screensaver", "eshos-launch-screensaver")
bind("SUPER + RETURN", "Terminal", [[uwsm app -- $TERMINAL --working-directory="$(eshos-cmd-terminal-cwd)"]])

bind("SUPER + E", "Yazi", "uwsm app -- $TERMINAL -e yazi")
bind("SUPER + SHIFT + E", "File manager", "uwsm app -- nautilus --new-window")
bind("SUPER + W", "Browser", "zen-browser")
bind("SUPER + SHIFT + W", "Private Browser", "zen-browser --private-window")
bind("SUPER + SHIFT + R", "Activity", "uwsm app -- $TERMINAL -e btop")
hl.unbind("SUPER + M")
hl.unbind("SUPER + CTRL + V")
bind(
  "SUPER + O",
  "Obsidian",
  [[eshos-app-or-choose obsidian eshos-launch-or-focus obsidian "uwsm app -- obsidian -disable-gpu --enable-wayland-ime"]]
)
bind("SUPER + C", "OpenCode", "uwsm-app -- opencode-desktop")
bind("SUPER + T", "Zed", "eshos-app-or-choose zeditor zeditor")
bind("SUPER + N", "Neovim", "uwsm app -- $TERMINAL -e nvim")
bind("SUPER + SHIFT + S", "Music", "sonora")
bind("SUPER + S", "Spotify", "eshos-app-or-choose spotify spotify")
bind("SUPER + SHIFT + M", "kew", "uwsm app -- $TERMINAL -e kew")
bind("SUPER + ALT + S", "Share", "eshos-app-or-choose localsend localsend")
bind("SUPER + I", "Settings", "eshos-menu toggle setup")
bind("SUPER + X", "Dictation", "eshos-app-or-choose voxtype voxtype record toggle")

local repeat_locked = { locked = true, repeating = true }
bind("ALT + XF86AudioRaiseVolume", nil, "eshos-audio-output-volume raise", repeat_locked)
bind("ALT + XF86AudioLowerVolume", nil, "eshos-audio-output-volume lower", repeat_locked)
-- This HP keyboard reports Alt + volume keys as Alt + F6/F7.
bind("ALT + F6", nil, "eshos-audio-output-volume lower", repeat_locked)
bind("ALT + F7", nil, "eshos-audio-output-volume raise", repeat_locked)
-- This HP keyboard reports Alt + brightness keys as Alt + F3/F4.
bind("ALT + F3", nil, "eshos-brightness-display 1%-", repeat_locked)
bind("ALT + F4", nil, "eshos-brightness-display +1%", repeat_locked)
bind("SUPER + PAGE_UP", nil, "eshos-brightness-display +5%", repeat_locked)
bind("SUPER + PAGE_DOWN", nil, "eshos-brightness-display 5%-", repeat_locked)
bind("SUPER + ALT + PAGE_UP", nil, "eshos-brightness-display +1%", repeat_locked)
bind("SUPER + ALT + PAGE_DOWN", nil, "eshos-brightness-display 1%-", repeat_locked)

bind(
  "SUPER + ALT + B",
  "Open Battery",
  "eshos-shell shell toggle eshos.power"
)

-- The island's views.
bind("SUPER + comma", "Clear notifications", "eshos-shell guilhermerisu.island clearNotifications")
bind("SUPER + CTRL + comma", "Toggle focus", "eshos-shell guilhermerisu.island toggleFocus")
bind("SUPER + CTRL + R", "Set reminder", "eshos-shell guilhermerisu.island show reminder")
bind("SUPER + CTRL + A", "Audio", "eshos-shell guilhermerisu.island show audio")
bind("SUPER + Z", "Storage", "eshos-shell guilhermerisu.island show storage")
bind("XF86Display", "Show or hide the island", "eshos-shell guilhermerisu.island toggleAutoHide")
bind("SUPER + SLASH", "Keybindings", "eshos-shell guilhermerisu.island show keybinds")
bind("SUPER + U", "Update eshOS", "eshos-launch-floating-terminal-with-presentation eshos-update")

bind("SUPER + ALT + SPACE", "Confetti", "eshos-confetti")
bind("CTRL + ALT + TAB", "Herdr next tab", "eshos-herdr-tab next")
bind("CTRL + ALT + SHIFT + TAB", "Herdr previous tab", "eshos-herdr-tab prev")

-- eshOS ships a Quake console on this same key; drop it so the scratchpad toggles cleanly.
hl.unbind("SUPER + code:49")
hl.unbind("SUPER + SHIFT + code:49")
bind("SUPER + grave", "Toggle scratchpad", hl.dsp.workspace.toggle_special("special"))
bind("SUPER + SHIFT + grave", "Move window to scratchpad",
  hl.dsp.window.move({ workspace = "special:special", follow = false }))

-- Closing the lid should not lock, suspend, or change displays.
hl.unbind("switch:on:Lid Switch")
ESHOS_FILE

# Pilot is one program, too large for this script: fetched from the commit that
# holds it and checked before it is installed.
pin=52424b2668b2f5c98fd9239bbb9489a82e42ba54
sum=c7ba4bf696b1b922b3b5c0dd4fef105613c41123ccb6c62f119860db2c032694
curl --disable -fsSL --retry 3 --max-time 120 -o pilot.zst \
  "https://raw.githubusercontent.com/ESHAYAT102/eshOS/$pin/pilot/bin/eshos-pilot.zst"
echo "$sum  pilot.zst" | sha256sum --check --quiet
zstd -dqf pilot.zst -o pilot
install -Dm755 pilot /usr/bin/eshos-pilot.new
mv -f /usr/bin/eshos-pilot.new /usr/bin/eshos-pilot

systemctl --global enable eshos-pilot.service
# Start it, or the newer one, for whoever is signed in. Otherwise the next
# sign-in does.
for user in $(loginctl list-users --no-legend | awk '$1 >= 1000 { print $2 }'); do
  { systemctl --user -M "$user@" daemon-reload &&
    systemctl --user -M "$user@" restart eshos-pilot.service; } ||
    echo "Pilot starts the next time $user signs in."
done
