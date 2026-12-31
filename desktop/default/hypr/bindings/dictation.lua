-- Personal bindings can check whether the selected dictation backend is installed.
local paths = require("default.hypr.paths")

local function default_dictation()
  local file = io.open(paths.config_home .. "/eshos/defaults/dictation", "r")
  if not file then
    return nil
  end

  local backend = file:read("*l")
  file:close()
  if backend == "voxtype" then return "hex" end

  if backend and backend:match("^[a-z0-9][a-z0-9-]*$") then
    return backend
  end

  return nil
end

function o.dictation_installed()
  local backend = default_dictation()
  return backend ~= nil and not o.cmd_missing(backend)
end
