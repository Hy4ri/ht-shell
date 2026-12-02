#!/usr/bin/env lua
-- Toggle the ht-shell audio & volume panel on the running ht-shell instance.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "../../?.lua;" .. package.path
require("lib.trigger_cli").run("audio")
