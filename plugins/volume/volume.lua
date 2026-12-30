#!/usr/bin/env lua
-- Trigger the ht-shell audio & volume panel or an action on the running instance.
-- Examples: ./volume.lua | ./volume.lua set 63 | ./volume.lua toggle_mute
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "../../?.lua;" .. package.path
local cli = require("lib.trigger_cli")
if arg[1] then
  local args = {}
  for i = 2, #arg do args[#args + 1] = arg[i] end
  cli.run("volume", arg[1], { args = args })
else
  cli.run("audio")
end
