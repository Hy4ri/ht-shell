-- Clock. Demo widget: content is a label, behaviour is all events.
--   left_click   toggles between format and alt_format
--   scroll       nothing by default (override in config)
return {
  defaults = {
    format = "%H:%M",
    alt_format = "%a %d %b  %H:%M:%S",
    interval = 1000,
  },
  setup = function(w)
    w.data = { alt = false }
    local lbl = w:label("")
    local function tick()
      local fmt = w.data.alt and w.opts.alt_format or w.opts.format
      lbl:set(os.date(fmt))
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
