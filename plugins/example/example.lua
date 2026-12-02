#!/usr/bin/env lua
-- Trigger an action on a running ht-shell instance (or use ./ht-ctl.lua <plugin> [action]).
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "../../?.lua;" .. package.path
require("lib.trigger_cli").run("example", arg[1] or "toggle")
