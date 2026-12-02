local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local opts = w.opts or {}
  local symbol = opts.label or icons.clipboard
  if not st.available then return symbol, nil, colors.muted end
  local count = st.count or 0
  return symbol, opts.show_count ~= false and count > 0 and tostring(count) or nil
end

return {
  api = 1,
  id = "clipboard",
  widget = {
    defaults = { show_icon = true, tooltip = "Clipboard history", show_count = true },
    setup = function(w)
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(w.shell.clipboard, function(_, st)
        w.data.lbl:set(presentation(w, st))
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        local st = w.shell.clipboard.get() or {}
        local top = st.items and st.items[1]
        if top and w.shell.clipboard.copy then w.shell.clipboard.copy(top.id) end
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("clipboard", output) end,
    copy_latest = function(shell)
      local st = shell.clipboard and shell.clipboard.get and shell.clipboard.get() or {}
      local top = st.items and st.items[1]
      if top and shell.clipboard.copy then shell.clipboard.copy(top.id) end
    end,
  },
  panel = {
    title = "Clipboard",
    width = 420,
    height = 480,
    placement = "center",
    open = function(view, shell)
      local clip = shell.clipboard or {}
      view:bind(clip, function(v, st)
        local items = st.items or {}
        v:button("Clear", {
          variant = "danger", enabled = st.available and #items > 0 or false,
          onClick = function() if clip.clear then clip.clear() end end,
        })
        if st.last_error then v:text(st.last_error, { role = "caption" }) end
        if #items == 0 then
          v:text(st.available and "No clips yet" or "Clipboard history unavailable", { role = "caption" })
          return
        end
        local list = v:scroll({ width = 388, height = 340, gap = 6, nav = true })
        for _, item in ipairs(items) do
          local label = item.preview or item.text or ""
          if label == "" then label = item.kind == "image" and "Image" or "Clipboard item" end
          if clip.truncate then label = clip.truncate(label, 52) end
          list:button(label, {
            alignLeft = true, enabled = st.available == true,
            onClick = function()
              if clip.copy and item.id then clip.copy(item.id) end
              if shell.panel and shell.panel.close then shell.panel.close() end
            end,
          })
        end
      end)
    end,
  },
}
