-- Test config: every event visible.
--   HT_BAR_CONFIG=~/.config/hypr/ht-bar/test-config.lua HT_BAR_TRACE=1 hyprtoolkit-lua main.lua
-- HT_BAR_POS overrides the position so the same config tests vertical bars.
local colors = require("colors")

return {
  bar = {
    position = os.getenv("HT_BAR_POS") or "top",
    layer = "overlay", size = 32, background = colors.bar.bg,
    border_width = 1, border_color = colors.bar.border,
    exclusive = false, outputs = { "eDP-1" },
  },
  style = { fg = colors.text.primary, hover = colors.hover_strong, active = colors.bar.pressed },
  layout = {
    start = { "workspaces", "events" },
    center = { "title" },
    ["end"] = {
      { "clock", width = 120, align = "right" },
      { name = "inline", setup = function(w) w:label("inline") end,
        on = {
          left_click = function(w) w:setTooltip("clicked " .. os.date("%T")) end,
          right_click = function() error("deliberate handler error") end,
          middle_click = "touch /tmp/ht-probe/middle-click-ran",
        } },
    },
  },
}
