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
  -- Fixed-width centered slot avoids pinned hyprtoolkit 9b4e630's AUTO
  -- RowLayout +18px/frame multi-frame crawl (TODO: revisit after
  -- hyprtoolkit-lua#1 unblocks newer hyprtoolkit). async=true avoids the
  -- blank-frame drop on async(false) setText() in hyprwm/hyprtoolkit#182.
  defaults = { max_chars = 60, max_width = 440, empty = "", async = true, animate = false },
  style = {
    fg = colors.sec_fg,
    bg = colors.transparent,
    hover = colors.transparent,
    active = colors.transparent,
  },
  setup = function(w)
    local icons = w.shell.icons
    local lbl = w:iconLabel({
      icon_size = 14,
      async = w.opts.async,
      fixed_width = w.opts.max_width,
      align = w.opts.align,
    })
    local symbol = (icons.resolve and icons.resolve(w.opts.icon, icons.window)) or (w.opts.icon or icons.window)
    local lastTitle
    w:subscribe(w.shell.hypr, function(_, st)
      if st.title == lastTitle then return end
      lastTitle = st.title
      local t = st.title ~= "" and st.title or w.opts.empty
      t = truncate(t, w.opts.max_chars)
      lbl:set(t ~= "" and symbol or nil, t)
    end)
  end,
}
