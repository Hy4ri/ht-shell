#!/usr/bin/env lua
-- Trigger any plugin action on the running ht-shell instance.
-- Usage:
--   ./ht-ctl.lua <plugin> [action] [args...]
--   ./ht-ctl.lua <plugin>.<action> [args...]
-- Examples:
--   ./ht-ctl.lua settings
--   ./ht-ctl.lua volume toggle_mute
--   ./ht-ctl.lua volume set 63
--   ./ht-ctl.lua brightness set 100
--   ./ht-ctl.lua notifications.toggle_dnd

local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "?.lua;" .. here .. "?/init.lua;" .. package.path

local target = arg[1]
if not target or target == "-h" or target == "--help" then
  io.stderr:write("Usage: ht-ctl.lua <plugin> [action] [args...]\n")
  os.exit(target and 0 or 1)
end

local cli = require("lib.trigger_cli")
local parsedTarget, action, args = cli.parseCli(arg)
cli.run(parsedTarget, action, { args = args })
