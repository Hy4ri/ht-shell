#!/usr/bin/env lua
-- Toggle the ht-shell power menu on the running ht-shell instance (bind this in Hyprland).

local ok = os.execute('pgrep -f "ht-shell.*main\\.lua" >/dev/null 2>&1')
if ok ~= true and ok ~= 0 then
  io.stderr:write("ht-shell is not running; start it with ./run.sh first.\n")
  os.exit(1)
end

local runtime = os.getenv("XDG_RUNTIME_DIR")
if not runtime or runtime == "" then runtime = "/tmp" end
local sig = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
if not sig or sig == "" then sig = "default" end

local trigger = runtime .. "/ht-bar-" .. sig .. ".power"
local f, err = io.open(trigger, "w")
if not f then
  io.stderr:write("failed to write trigger " .. trigger .. ": " .. tostring(err) .. "\n")
  os.exit(1)
end
f:close()
