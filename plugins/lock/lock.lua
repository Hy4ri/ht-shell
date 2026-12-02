#!/usr/bin/env lua
-- Trigger the ht-shell lock screen on the running ht-shell instance.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "../../?.lua;" .. package.path
require("lib.trigger_cli").run("lock")
