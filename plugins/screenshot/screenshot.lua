#!/home/m57/.cache/ht-bar/result/bin/hyprtoolkit-lua
-- Pure-Lua screenshot entry point for ht-shell (no grim, no slurp, no bash).
-- Default (no HT_SCREENSHOT_* env): opens the interactive ht-shell overlay.
-- Headless (HT_SCREENSHOT_MODE=focused|output|window|region): captures via
-- zwlr_screencopy_manager_v1 and prints the saved PNG path to stdout.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local root = here .. "../../"
package.path = root .. "?.lua;" .. root .. "?/init.lua;" .. package.path
local cache = (os.getenv("XDG_CACHE_HOME") or ((os.getenv("HOME") or "/tmp") .. "/.cache")) .. "/ht-bar"
package.cpath = cache .. "/?.so;" .. package.cpath

local mode = os.getenv("HT_SCREENSHOT_MODE")
local out = os.getenv("HT_SCREENSHOT_OUT")
local output = os.getenv("HT_SCREENSHOT_OUTPUT")
local regionStr = os.getenv("HT_SCREENSHOT_REGION")
local copy = os.getenv("HT_SCREENSHOT_COPY") == "1"

if not mode and not out and not output and not regionStr then
  local runtime = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
  local sig = os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "default"
  local trigger = runtime .. "/ht-bar-" .. sig .. ".screenshot"
  local f, err = io.open(trigger, "w")
  if not f then
    io.stderr:write("failed to write trigger " .. trigger .. ": " .. tostring(err) .. "\n")
    os.exit(1)
  end
  f:close()
  os.exit(0)
end

local opts = { mode = mode, output = output, out = out, copy = copy }
if regionStr and regionStr ~= "" then
  local x, y, w, h = regionStr:match("^(-?%d+),(-?%d+),(%d+),(%d+)$")
  if not x then x, y, w, h = regionStr:match("^(-?%d+),(-?%d+)%s+(%d+)x(%d+)$") end
  if not x then
    io.stderr:write("error: invalid HT_SCREENSHOT_REGION: " .. regionStr .. "\n")
    os.exit(2)
  end
  opts.mode = opts.mode or "region"
  opts.region = { tonumber(x), tonumber(y), tonumber(w), tonumber(h) }
end

local Screenshot = require("lib.screenshot")
local path, err = Screenshot.captureHeadless(opts)
if not path then
  io.stderr:write("error: " .. tostring(err) .. "\n")
  os.exit(1)
end
print(path)
