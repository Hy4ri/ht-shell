-- ht-bar entry point. Run with the hyprtoolkit-lua runner:
--   hyprtoolkit-lua ~/.config/hypr/ht-bar/main.lua
-- Env:
--   HT_BAR_CONFIG=/path/config.lua   use another config file
--   HT_BAR_TRACE=1                   log every dispatched event to stderr
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "?.lua;" .. here .. "?/init.lua;" .. package.path

-- The runner only sets the global (UPSTREAM.md #3); plain `lua` needs require.
local ht = rawget(_G, "hyprtoolkit") or require("hyprtoolkit")
package.loaded["hyprtoolkit"] = ht

local util = require("lib.util")
local Config = require("lib.config")
local config, preferences = Config.startup(os.getenv("HT_BAR_CONFIG") or (here .. "config.lua"))
local App = require("lib.app")
local Triggers = require("lib.triggers")

local backend = assert(ht.Backend.create())
backend:set_log_fn(function(level, msg)
  if level >= (ht.HT_LOG_ERROR or 3) then util.log("toolkit", "%s", msg) end
end)

local app = App.start(ht, backend, config, os.getenv("HT_BAR_TRACE") == "1", preferences)
Triggers.start(backend, app)
backend:enter_loop()
require("lib.idle").shutdown()

-- Skip lua_close: collecting window handles after the backend is gone
-- segfaults inside libwayland (UPSTREAM.md #1).
local _ = app -- Keep output callbacks and their owning app alive through enterLoop.
io.stdout:flush(); io.stderr:flush()
os.exit(0, false)
