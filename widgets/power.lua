-- Power menu bar widget: left-click opens the power menu, right-click locks immediately.
local icons = require("lib.bar_icons")

return {
  defaults = { tooltip = "Power menu" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or icons.power))
  end,
  on = {
    left_click = function(w)
      w.bar.app.togglePower(w.bar.output)
    end,
    right_click = function(w)
      w.bar.app.lock()
    end,
  },
}
