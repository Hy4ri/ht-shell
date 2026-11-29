-- ht-bar config. Everything here is optional; see defaults in lib/config.lua.
--
-- Layout entries are enabled plugin ids, once each:
--   "clock"                                  -- plugins/clock with defaults
--   { "clock", format = "%H:%M:%S" }         -- instance options
--   { "clock", on = { right_click = "gnome-calendar" } }   -- string = shell command
--   { "clock", on = { scroll_up = function(w, ev) ... end } }
-- An inline setup function is ignored. Put a one-off UI in plugins/<id>/.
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
    background = colors.wallpaper.fallback,
    -- outputs = { ["HDMI-A-3"] = "~/Pictures/wallpapers/moon_starry_space.png" },
  },
  prayers = {
    city = "Salt",
    country = "Jordan",
  },
  bar = {
    position = "top",
    size = 34,
    padding = 4,
    spacing = 2,
    background = colors.bar.bg,
    border_color = colors.bar.border,
    border_width = 0,
  },
  style = {
    fg = colors.text.primary,
    hover = colors.bar.hover,
    active = colors.bar.pressed,
    rounding = 6,
    padding = 6,
  },
  layout = {
    start = {
      "launcher",
      "workspaces",
      "media",
    },
    center = {
      "title",
    },
    ["end"] = {
      "tray",
      "brightness",
      "volume",
      -- { "battery", hide_when_full = true } or hide_laptop_when_full / hide_devices_when_full
      "battery",
      { "bluetooth", show_name = false, show_battery = false },
      { "network", show_ssid = false },
      "idle",
      "nightlight",
      { "clipboard", show_count = false },
      "emoji",
      "notifications",
      "wallpaper",
      "weather",
      "prayers",
      {
        "clock",
        on = {
          right_click = function()
            require("lib.hypr").notify(os.date("%A %d %B %Y"))
          end,
        }
      },
      "control_center",
      "power",
    },
  },
}
