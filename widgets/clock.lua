-- Clock and alternate date view.
--   left_click   toggles between format and alt_format
--   scroll       nothing by default (override in config)
local colors = require("colors")
local icons = require("lib.bar_icons")

return {
  style = { bg = colors.surface, fg = colors.fg_strong },
  defaults = {
    format = nil,
    alt_format = nil,
    interval = 1000,
  },
  setup = function(w)
    w.data = { alt = false }
    local use24h = w.ctx and w.ctx.format24h == true
    local defaultFmt = use24h and "%H:%M" or "%I:%M %p"
    local defaultAlt = use24h and "%a %d %b  %H:%M:%S" or "%a %d %b  %I:%M:%S %p"
    local lbl = w:iconLabel({ color = colors.fg_soft, text_color = w.style.fg })
    local function tick()
      local fmt = w.data.alt and (w.opts.alt_format or defaultAlt) or (w.opts.format or defaultFmt)
      lbl:set(icons.clock, os.date(fmt))
      w:setTooltip(os.date("%A %d %B %Y"))
    end
    w.data.tick = tick
    w:every(w.opts.interval, tick, true)
  end,
  on = {
    left_click = function(w)
      w.data.alt = not w.data.alt
      w.data.tick()
    end,
  },
}
