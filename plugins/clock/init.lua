-- Clock and alternate date view.
--   left_click   toggles between format and alt_format
local colors = require("colors")

return {
  api = 1,
  style = { bg = colors.surface, fg = colors.fg },
  defaults = {
    show_icon = true,
    format = nil,
    alt_format = nil,
    interval = 1000,
  },
  setup = function(w)
    w.data = { alt = false }
    local icons = w.shell.icons
    local use24h = w.ctx and w.ctx.format24h == true
    local defaultFmt = use24h and "%H:%M" or "%I:%M %p"
    local defaultAlt = use24h and "%a %d %b  %H:%M:%S" or "%a %d %b  %I:%M:%S %p"
    local lbl = w:iconLabel({ color = colors.sec_fg, text_color = w.style.fg })
    local symbol = (icons.resolve and icons.resolve(w.opts.icon, icons.clock)) or (w.opts.icon or icons.clock)
    local function tick()
      local fmt = w.data.alt and (w.opts.alt_format or defaultAlt) or (w.opts.format or defaultFmt)
      lbl:set(symbol, os.date(fmt))
      if w.tip then w:tip(os.date("%A %d %B %Y")) end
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
