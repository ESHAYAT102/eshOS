-- Open the window at 90% of the screen, keeping the video's shape. This is set
-- before the window exists, so it never opens at one size and then changes.
local utils = require("mp.utils")

local result = mp.command_native({
  name = "subprocess", args = { "hyprctl", "monitors", "-j" },
  capture_stdout = true, playback_only = false,
})
local monitors = result.status == 0 and utils.parse_json(result.stdout) or {}

for _, monitor in ipairs(monitors) do
  if monitor.focused then
    -- A size in pixels, which mpv divides by the next whole scale. Its own
    -- percentages come out too small on a fractionally scaled screen.
    local factor = 0.9 * math.ceil(monitor.scale) / monitor.scale
    local width, height = monitor.width, monitor.height
    if monitor.transform % 2 == 1 then width, height = height, width end
    mp.set_property("options/autofit", string.format("%dx%d", math.floor(width * factor), math.floor(height * factor)))
  end
end
