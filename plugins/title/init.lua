-- Active window title.
local colors = require("colors")

return {
  api = 1,
  -- iconLabel shrink-to-fit slot takes only the width the title needs up to
  -- max_width/max_chars. The AUTO RowLayout crawl that originally forced the
  -- measured slot no longer reproduces on hyprtoolkit 9733214 (measured
  -- 2026-12-11), but the slot also owns alignment and padding. async=false
  -- is safe since ea94c9fd fixed synchronous text blank-frame drops.
  defaults = {
    show_icon = true, show_app_icon = false, max_chars = 60, max_width = 440,
    empty = "", async = false, animate = false,
  },
  style = { fg = "fg_secondary" },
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
      local raw = lastTitle ~= "" and lastTitle or (w.opts.empty or "")
      local trunc = w.shell.text and w.shell.text.truncate
      local t = trunc and trunc(raw, w.opts.max_chars) or raw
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
