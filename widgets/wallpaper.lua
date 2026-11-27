-- Wallpaper bar widget: click to open picker, right-click for random, scroll to cycle.
local Wallpaper = require("lib.wallpaper")

local function cycle(w, delta)
  local app = w.bar.app
  local cfg = app.config.wallpaper or {}
  local list = Wallpaper.listDir(cfg.dir or "~/Pictures/wallpapers")
  if #list == 0 then return end
  local wp = app.wallpapers[w.bar.port]
  local cur = wp and wp.spec and wp.spec.path
  local idx = 1
  for i, item in ipairs(list) do
    if item.path == cur then idx = i; break end
  end
  local nextIdx = ((idx - 1 + delta) % #list) + 1
  app.setWallpaper(list[nextIdx].path)
end

local function randomWallpaper(w)
  local app = w.bar.app
  local cfg = app.config.wallpaper or {}
  local list = Wallpaper.listDir(cfg.dir or "~/Pictures/wallpapers")
  if #list == 0 then return end
  local wp = app.wallpapers[w.bar.port]
  local cur = wp and wp.spec and wp.spec.path
  local idx = math.random(#list)
  if #list > 1 and list[idx].path == cur then
    idx = (idx % #list) + 1
  end
  app.setWallpaper(list[idx].path)
end

local icons = require("lib.bar_icons")

return {
  defaults = { tooltip = "Wallpaper picker" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or icons.picture))
  end,
  on = {
    left_click = function(w)
      w.bar.app.togglePicker(w.bar.output)
    end,
    right_click = function(w)
      randomWallpaper(w)
    end,
    scroll_up = function(w)
      cycle(w, -1)
    end,
    scroll_down = function(w)
      cycle(w, 1)
    end,
  },
}
