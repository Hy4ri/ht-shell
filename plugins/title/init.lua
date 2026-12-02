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
  -- Clamped shrink-to-fit slot avoids pinned hyprtoolkit 9b4e630's AUTO
  -- RowLayout +18px/frame multi-frame crawl (TODO: revisit after
  -- hyprtoolkit-lua#1 unblocks newer hyprtoolkit) while taking only the width
  -- the title needs up to max_width/max_chars. async=false is safe since
  -- ea94c9fd fixed synchronous text blank-frame drops.
  defaults = {
    show_icon = true, show_app_icon = false, max_chars = 60, max_width = 440,
    empty = "", async = false, animate = false,
  },
  style = { fg = colors.sec_fg },
  setup = function(w)
    local icons = w.shell.icons
    local lbl = w:iconLabel({
      icon_size = 14,
      async = w.opts.async,
      max_width = w.opts.max_width,
      align = w.opts.align,
    })
    local symbol = (icons.resolve and icons.resolve(w.opts.icon, icons.window)) or (w.opts.icon or icons.window)
    local launcher = w.opts.show_icon ~= false and w.opts.show_app_icon and w.shell.launcher
    local lastTitle, lastClass, appIcon

    local function refreshIcon()
      local desc, path
      if launcher and launcher.resolveWindowIcon then
        desc, path = launcher.resolveWindowIcon(lastClass)
      end
      if not desc and not path then
        appIcon = nil
      elseif not appIcon or appIcon.image.desc ~= desc or appIcon.image.path ~= path then
        appIcon = { image = { desc = desc, path = path } }
      end
    end

    local function render()
      local t = truncate(lastTitle ~= "" and lastTitle or w.opts.empty, w.opts.max_chars)
      lbl:set(t ~= "" and (appIcon or symbol) or nil, t)
    end

    w:subscribe(w.shell.hypr, function(_, st)
      local class = launcher and st.class or ""
      if st.title == lastTitle and class == lastClass then return end
      lastTitle = st.title
      if class ~= lastClass then
        lastClass = class
        refreshIcon()
      end
      render()
    end)
    if launcher and launcher.subscribe then
      w:subscribe(launcher, function()
        if lastTitle == nil then return end
        local previous = appIcon
        refreshIcon()
        if appIcon ~= previous then render() end
      end)
    end
  end,
}
