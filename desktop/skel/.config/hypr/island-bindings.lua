-- Island keybindings, written by Island's setup. Change them in Island's
-- Settings → Keybinds; removing one gives the key back to eshOS.
local function island(keys, description, command)
  hl.unbind(keys)
  o.bind(keys, description, "eshos-shell guilhermerisu.island " .. command)
end

-- format: 2
-- addons: agents,ask,audio,calendar,displays,faceunlock,polkit,stats,storage,tailscale,tray,updates,voxtype,weather,zapfast
island("SUPER + SPACE", "eshOS Menu", "show menu")
island("SUPER + K", "Keybindings", "show keybinds")
island("SUPER + CTRL + E", "Emoji", "show emoji")
island("SUPER + V", "Clipboard", "show clipboard")
island("SUPER + SHIFT + CTRL + SPACE", "Themes", "themes")
island("SUPER + CTRL + SPACE", "Wallpapers", "wallpapers")
island("SUPER + ESCAPE", "Power Menu", "power")
island("SUPER + A", "Control Center", "toggle")
island("SUPER + I", "Island Settings", "show settings")

-- While Settings records a shortcut, the island switches to this submap so
-- the keys reach it instead of running their bindings. Its one bind leaves it.
hl.define_submap("island-record", function()
  hl.bind("SUPER + SHIFT + CTRL + ALT + ESCAPE", hl.dsp.submap("reset"))
end)
