-- Learn how to configure Hyprland: https://wiki.hypr.land/Configuring/Start/

-- Your own gestures replace eshOS's defaults.
eshos_default_gestures = false

hl.env("ESHOS_PATH", "/usr/share/eshos")
dofile("/usr/share/eshos/default/hypr/bootstrap.lua")
hl.permission({
  binary = "/usr/(bin|local/bin)/hyprpm",
  type = "plugin",
  mode = "allow",
})

-- eshOS defaults, then your own settings.
require("default.hypr.helpers")
local require_optional = require("default.hypr.require_optional")
require("default.hypr.monitor-workspaces")

require("default.hypr.bindings.media")
require("default.hypr.bindings.clipboard")
require("default.hypr.bindings.tiling")
require("default.hypr.bindings.utilities")
require("default.hypr.bindings.dictation")
require_optional.module("default.hypr.bindings.applications")

require("default.hypr.envs")
require("default.hypr.looknfeel")
require("default.hypr.input")
require("default.hypr.windows")
require_optional.module("eshos.current.theme.hyprland")

require("hypr.monitors")
require("hypr.input")
require("hypr.bindings")
require_optional.module("hypr.island-bindings")
require("hypr.looknfeel")
require("default.hypr.autostart")
require("hypr.autostart")
require("default.hypr.toggles")
