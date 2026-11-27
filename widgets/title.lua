-- Active window title.
local colors = require("colors")
local icons = require("lib.bar_icons")
local hypr = require("lib.hypr")
local util = require("lib.util")

return {
  defaults = { max_chars = 60, empty = "" },
  style = { fg = colors.fg_soft },
  setup = function(w)
    local lbl = w:iconLabel({ icon_size = 14 })
    w:subscribe(hypr, function(_, st)
      local t = st.title ~= "" and st.title or w.opts.empty
      t = util.truncate(t, w.opts.max_chars)
      lbl:set(t ~= "" and icons.window or nil, t)
    end)
  end,
}
