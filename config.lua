-- ht-bar config. Everything here is optional; see defaults in lib/config.lua.
--
-- Layout entries are enabled plugin ids, once each:
--   "clock"                                  -- plugins/clock with defaults
--   { "clock", format = "%H:%M:%S" }         -- instance options
--   { "clock", on = { right_click = "gnome-calendar" } }   -- string = shell command
--   { "media", on = { left_click = "action:next", right_click = "action:play_pause" } }
--   { "clock", on = { right_click = "none" } }             -- disable a click handler
--   { "clock", on = { scroll_up = function(w, ev) ... end } }
-- An inline setup function is ignored. Put a one-off UI in plugins/<id>/.
--
-- Hide icons per bar widget: { "clock", show_icon = false }.
-- Icon-only buttons use text instead, so they remain clickable.
-- Per-widget layout/look: padding, width (fixed length), align ("left"|"center"|"right"),
-- tooltip, style = { bg, hover, active, selected, fg } (color var names from colors.lua), outputs = { "eDP-1" }.
--
-- One corner radius for everything: set `rounding` once below. Bars, widget
-- targets, panels, toasts, menus and inputs all use this value. Full-bleed
-- surfaces (wallpaper, lock-screen backgrounds) stay square on purpose.
--
-- Events: hover_enter hover_leave hover press release
--         left_click right_click middle_click click
--         left_double_click right_double_click middle_double_click double_click
--         scroll scroll_up scroll_down scroll_left scroll_right
-- ev fields: name, button, x, y, steps, dx, dy, widget, item, target
local colors = require("colors")

return {
  rounding = 8,
  -- Optional desktop cards from enabled plugins, independent of bar layout.
  desktop = { widgets = {
    "timer",
  } },
  -- font = { family = "Sans Serif", weight = 600 }, -- omit weight to keep the description's weight
  -- panels = { volume = "bar", launcher = "center" }, -- override placement per panel
  -- Opt in if no other daemon owns these actions. Seconds since last input.
  -- idle = { enabled = true }, -- 5 min lock, 10 min dim, 30 min sleep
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
    size = 34,
    padding = 4,
    spacing = 2,
    background = colors.bg,
    border_color = colors.accent,
    border_width = 0,
  },
  style = {
    fg = "fg",
    bg = "surface", -- raised-control fill behind every bar widget
    hover = "hover",
    active = "pressed",
    padding = 6,
  },
  layout = {
    start = {
      "launcher",
      "workspaces", -- or { "workspaces", active_extra_padding = 6 }
      { "media", style = { fg = "accent" } },
    },
    center = {
      "title", -- or { "title", show_app_icon = true }
    },
    ["end"] = {
      "tray",
      "brightness",
      "volume",
      -- { "battery", hide_when_full = true } or hide_laptop_when_full / hide_devices_when_full
      "battery",
      "power_profiles", -- or { "power_profiles", show_label = true }
      { "bluetooth", show_name = false, show_battery = false },
      { "network", show_ssid = false }, -- show_signal = false hides %, show_speed = true shows live ↓/↑
      "idle",
      "nightlight",
      "screenshot",
      { "clipboard", show_count = false },
      "emoji",
      "notifications",
      "wallpaper",
      "weather",
      "prayers",
      { "timer", hide_when_idle = false }, -- or hide_when_idle = true to only show while a timer is active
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
