-- Browser tags and styling.
o.window(o.chromium_browsers, { tag = "+chromium-based-browser" })
o.window("([fF]irefox|zen|librewolf)", { tag = "+firefox-based-browser" })
o.window({ tag = "chromium-based-browser" }, { tile = true })

-- Video apps: remove the chromium browser tag so they can float.
o.window("(^.+-youtube\\.com__.*$|^.+-www\\.bilibili\\.com__.*$|^.+-www\\.netflix\\.com__.*$|^.+-app\\.zoom\\.us__wc_home.*$)", { tag = "-chromium-based-browser" })

-- Hide screen sharing notification windows.
o.window({ title = ".*is sharing.*" }, { workspace = "special silent" })

-- Zen's Little Zen windows float. Zen gives them that name only once they are
-- open, too late for a window rule, so each one floats as it takes the name.
-- Once per window: it can still be tiled afterwards (SUPER + T).
local little_zen_seen = {}

local function float_little_zen(window)
  if not window or little_zen_seen[window.address] or not (window.class or ""):match("^zen") then return end
  local title, suffix = window.title or "", " — Little Zen"
  if title ~= "Little Zen" and title:sub(-#suffix) ~= suffix then return end
  little_zen_seen[window.address] = true
  if window.floating then return end
  hl.dispatch(hl.dsp.window.float({ action = "set", window = window }))
  -- A loop later, once it floats at the size Zen asked for. That size suits a
  -- large screen, so keep it within this one, then center it.
  hl.timer(function()
    local monitor, size = window.monitor, window.size
    if not (monitor and size) then return end
    local width, height = monitor.width / monitor.scale, monitor.height / monitor.scale
    if monitor.transform % 2 == 1 then width, height = height, width end
    local fit_width, fit_height = math.floor(width * 0.75), math.floor(height * 0.85)
    if size.x > fit_width or size.y > fit_height then
      hl.dispatch(hl.dsp.window.resize({ x = math.min(size.x, fit_width), y = math.min(size.y, fit_height), window = window }))
    end
    hl.dispatch(hl.dsp.window.center({ window = window }))
  end, { timeout = 1, type = "oneshot" })
end

hl.on("window.open", float_little_zen)
hl.on("window.title", float_little_zen)
hl.on("window.close", function(window)
  if window then little_zen_seen[window.address] = nil end
end)
