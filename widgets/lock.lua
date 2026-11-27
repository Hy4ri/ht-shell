-- Lock screen bar widget: click to lock the session.
local icons = require("lib.bar_icons")

return {
  defaults = { tooltip = "Lock session" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or icons.lock))
  end,
  on = {
    left_click = function(w)
      w.bar.app.lock()
    end,
  },
}
