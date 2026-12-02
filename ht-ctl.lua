#!/usr/bin/env lua
-- Trigger any plugin action on the running ht-shell instance.
-- Usage:
--   ./ht-ctl.lua <plugin> [action]
--   ./ht-ctl.lua <plugin>.<action>
-- Examples:
--   ./ht-ctl.lua settings
--   ./ht-ctl.lua volume toggle_mute
--   ./ht-ctl.lua notifications.toggle_dnd

local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "?.lua;" .. here .. "?/init.lua;" .. package.path

local target, action = arg[1], arg[2]
if not target or target == "-h" or target == "--help" then
  io.stderr:write("Usage: ht-ctl.lua <plugin> [action]\n")
  os.exit(target and 0 or 1)
end

require("lib.trigger_cli").run(target, action)
