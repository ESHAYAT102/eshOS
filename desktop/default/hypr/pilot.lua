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
