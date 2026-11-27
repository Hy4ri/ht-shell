-- App Launcher bar widget:
--   left_click    toggle app launcher modal
--   right_click   rescan XDG desktop entries and notify count
--   middle_click  notify top most-used apps
local hypr = require("lib.hypr")
local launcher = require("lib.launcher")

local icons = require("lib.bar_icons")

return {
  defaults = { tooltip = "App launcher" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or icons.apps))
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleLauncher(w.bar.output)
    end,
    right_click = function()
      local list = launcher.scan()
      hypr.notify(string.format("Launcher rescanned: %d apps", #list))
    end,
    middle_click = function()
      local top = launcher.topUsed(5)
      if #top == 0 then
        hypr.notify("No app usage history yet")
        return
      end
      local parts = {}
      for _, it in ipairs(top) do
        parts[#parts + 1] = string.format("%s (%dx)", it.app.name, it.count)
      end
      hypr.notify("Most used: " .. table.concat(parts, ", "))
    end,
  },
}
