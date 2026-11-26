-- ht-bar config. Everything here is optional; see DEFAULTS in main.lua.
--
-- Widget entries:
--   "clock"                                  -- widgets/clock.lua with defaults
--   { "clock", format = "%H:%M:%S" }         -- options override module defaults
--   { "clock", on = { right_click = "gnome-calendar" } }   -- string = shell command
--   { "clock", on = { scroll_up = function(w, ev) ... end } }
--   { name = "hello", setup = function(w) w:label("hi") end, on = { ... } }  -- inline
--
-- Per-widget layout/look: padding, width (fixed length), align ("left"|"center"|"right"),
-- tooltip, style = { bg, hover, active, selected, fg, rounding }, outputs = { "eDP-1" }.
--
-- Events: hover_enter hover_leave hover press release
--         left_click right_click middle_click click
--         left_double_click right_double_click middle_double_click double_click
--         scroll scroll_up scroll_down scroll_left scroll_right
-- ev fields: name, button, x, y, steps, dx, dy, widget, item, target
local colors = require("colors")

return {
  wallpaper = {
    dir = "~/Pictures/wallpapers",
    path = "~/Pictures/wallpapers/cat_window_night.png",
    fit = "cover", -- cover | contain | stretch | tile
    background = colors.bg,
    -- outputs = { ["HDMI-A-3"] = "~/Pictures/wallpapers/moon_starry_space.png" },
  },
  prayers = {
    city = "Salt",
    country = "Jordan",
  },
  bar = {
    position = "top",
    size = 32,
    background = colors.bg,
    border_color = colors.accent,
    border_width = 0,
  },
  style = {
    fg = colors.fg,
    hover = colors.hover,
    active = colors.accent_alpha,
  },
  layout = {
    start = {
      "workspaces",
    },
    center = {
      "title",
    },
    ["end"] = {
      "tray",
      -- { "battery", hide_when_full = true } or hide_laptop_when_full / hide_devices_when_full
      "battery",
      "bluetooth",
      "network",
      "idle",
      "wallpaper",
      "weather",
      "prayers",
      { "clock", on = {
        right_click = function()
          require("lib.hypr").notify(os.date("%A %d %B %Y"))
        end,
      } },
    },
  },
}
