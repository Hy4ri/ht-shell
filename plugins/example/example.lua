#!/usr/bin/env lua
-- Trigger an action on a running ht-shell instance (for Hyprland keybinds).
--
-- Usage (after copying plugins/example/ to your own enabled plugin id):
--   ./plugins/<your_id>/<your_id>.lua           -- runs the "toggle" action
--   ./plugins/<your_id>/<your_id>.lua increment -- runs the "increment" action
--
-- Note: plugins/example itself sets ignored = true, so this script is a
-- template for your copied plugin.

local PLUGIN_ID = "example"
local action = arg[1] or "toggle"

local ok = os.execute('pgrep -f "ht-shell.*main\\.lua" >/dev/null 2>&1')
if ok ~= true and ok ~= 0 then
  io.stderr:write("ht-shell is not running; start it with ./run.sh first.\n")
  os.exit(1)
end

local runtime = os.getenv("XDG_RUNTIME_DIR")
if not runtime or runtime == "" then runtime = "/tmp" end
local sig = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
if not sig or sig == "" then sig = "default" end

local trigger = string.format("%s/ht-bar-%s.%s.%s", runtime, sig, PLUGIN_ID, action)
local f, err = io.open(trigger, "w")
if not f then
  io.stderr:write("failed to write trigger " .. trigger .. ": " .. tostring(err) .. "\n")
  os.exit(1)
end
f:close()
