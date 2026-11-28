-- Brightness bar widget: display brightness for this output (internal backlight or DDC/CI).
--   left_click    toggle Brightness modal panel
--   right_click   toggle dim (20% / previous level)
--   middle_click  cycle keyboard backlight (if available)
--   scroll_up     increase brightness
--   scroll_down   decrease brightness
local colors = require("colors")
local hypr = require("lib.hypr")
local brightness = require("lib.brightness")
local icons = require("lib.bar_icons")

local function targetDisplay(w, st)
  local port = w.bar and w.bar.output and w.bar.output:port()
  if port and brightness.forOutput then
    local d = brightness.forOutput(port)
    if d then return d end
  end
  return st and st.primary
end

local function presentation(w, st)
  local custom = w.opts.icons
  local d = targetDisplay(w, st)
  if not st or not st.available or not d then
    return icons.pick(custom, "unavailable", "brightness_low"), nil, colors.fg_muted
  end
  local pct = d.percent or 0
  local key = pct <= 33 and "low" or pct <= 66 and "mid" or "high"
  local symbol = pct <= 33 and "brightness_low" or pct <= 66 and "brightness_mid" or "brightness_high"
  local value = string.format("%d%%", pct)
  return icons.pick(custom, key, symbol), value
end

return {
  defaults = {
    step = 5,
    dim_percent = 20,
    tooltip = "Brightness",
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(brightness, function(_, st)
      w.data.lbl:set(presentation(w, st))
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleBrightness(w.bar.output)
    end,
    right_click = function(w)
      local d = targetDisplay(w, brightness.get())
      if d then brightness.toggleDim(d, w.opts.dim_percent) end
    end,
    middle_click = function()
      local st = brightness.get()
      if st and st.keyboard then
        brightness.cycleKeyboard()
        local k = brightness.get().keyboard
        if k then
          hypr.notify(string.format("Keyboard backlight: %d/%d", k.current or 0, k.max or 0))
        end
      end
    end,
    scroll_up = function(w, ev)
      local d = targetDisplay(w, brightness.get())
      if not d then return end
      local step = (w.opts.step or brightness.step()) * math.max(1, ev.steps or 1)
      brightness.adjust(d, step)
    end,
    scroll_down = function(w, ev)
      local d = targetDisplay(w, brightness.get())
      if not d then return end
      local step = (w.opts.step or brightness.step()) * math.max(1, ev.steps or 1)
      brightness.adjust(d, -step)
    end,
  },
}
