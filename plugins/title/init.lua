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
  -- No chip behind the title: hyprtoolkit sizes a text target by rendering it
  -- against its *current* box, so a growing title makes the box crawl over
  -- several frames even though the text itself is already instant. A tight
  -- transparent box leaves only the text visible, which updates in one frame.
  style = { fg = colors.sec_fg, bg = colors.transparent },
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
