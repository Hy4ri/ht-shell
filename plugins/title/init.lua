-- Active window title.
local colors = require("colors")

local function truncate(s, maxChars)
  if not s then return "" end
  if not maxChars or maxChars <= 0 then return s end
  local count = utf8.len(s)
  if count and count > maxChars then return s:sub(1, utf8.offset(s, maxChars) - 1) .. "…" end
  return s
end

return {
  api = 1,
  -- async=false renders the title synchronously instead of hyprtoolkit's
  -- idle-based draw-in, so a window change shows its new title immediately.
  -- animate=false makes the target's hover colour update instantly too.
  defaults = { max_chars = 60, empty = "", async = false, animate = false },
  style = { fg = colors.sec_fg },
  setup = function(w)
    local icons = w.shell.icons
    local lbl = w:iconLabel({ icon_size = 14, async = w.opts.async })
    w:subscribe(w.shell.hypr, function(_, st)
      local t = st.title ~= "" and st.title or w.opts.empty
      t = truncate(t, w.opts.max_chars)
      lbl:set(t ~= "" and icons.window or nil, t)
    end)
  end,
}
