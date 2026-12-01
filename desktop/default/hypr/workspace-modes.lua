-- A workspace is tiled (Hyprland's dwindle) or scrolling. Saved choices call
-- o.workspace_mode; a default applies to every workspace without its own.

require("default.hypr.helpers")

function o.workspace_mode(spec)
  if spec.default then
    hl.config({ general = { layout = spec.default } })
    return
  end

  hl.workspace_rule({ workspace = tostring(spec.workspace), layout = spec.mode })
end
