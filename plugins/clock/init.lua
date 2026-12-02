-- Clock and alternate date view.
--   left_click   toggles between format and alt_format
local colors = require("colors")

return {
  api = 1,
  desktop = {
    title = "Clock",
    height = 104,
    min_width = 172,
    min_height = 92,
    setup = function(view, shell, opts, bounds)
      local width = bounds.content_width
      local font = math.max(16, math.min(30, math.floor(width / 6.6)))
      local time = view:text("", { font_pt = font, clamp = width, clampHeight = 50 })
      local date = view:text("", { role = "caption", clamp = width })
      view:every(1000, function()
        local now = os.time()
        time:set(opts.format and os.date(opts.format, now)
          or shell.text.formatClock(os.date("%H:%M", now), opts.format_24h))
        date:set(os.date(opts.date_format or "%A, %d %B", now))
      end, true)
    end,
  },
  style = { bg = "surface", fg = "fg" },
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
