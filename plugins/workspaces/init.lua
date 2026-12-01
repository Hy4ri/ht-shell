-- Workspaces for this bar's monitor. Each workspace is an item.
--   item left_click   focus that workspace
--   scroll_up/down    previous/next workspace on this monitor
local colors = require("colors")

local function render(w, st)
  local hypr = w.shell.hypr
  local active = st.active[w.output]
  local sig = {}
  for _, ws in ipairs(st.workspaces) do
    if ws.monitor == w.output then sig[#sig + 1] = ws.id .. ":" .. ws.name end
  end
  local key = table.concat(sig, ",")

  if key ~= w.data.key then
    w.data.key = key
    w:clearItems()
    local box = w:box(w.opts.gap)
    for _, ws in ipairs(st.workspaces) do
      if ws.monitor == w.output then
        local it = w:item({
          name = tostring(ws.id),
          data = ws,
          padding = w.opts.item_padding,
          content = w:text(ws.name, { async = false }),
          selected = ws.id == active,
          animate = w.opts.animate,
          tooltip = w.opts.tooltips and (ws.windows .. " window(s)") or nil,
        })
        box:add_child(it.el)
      end
    end
    w:setContent(box)
  end
  for _, it in ipairs(w.items) do it:setSelected(it.data.id == active) end
  return hypr
end

return {
  api = 1,
  defaults = { gap = 2, item_padding = 9, padding = 0, tooltips = false, animate = false },
  style = { selected = colors.accent_bg },
  setup = function(w)
    w.data = {}
    w:subscribe(w.shell.hypr, render)
  end,
  on = {
    left_click = function(w, ev)
      if ev.item and not ev.item.selected then w.shell.hypr.focusWorkspace(ev.item.data.id) end
    end,
    scroll_up = function(w) w.shell.hypr.focusWorkspace("m-1") end,
    scroll_down = function(w) w.shell.hypr.focusWorkspace("m+1") end,
  },
  actions = {
    prev = function(shell)
      if shell.hypr and shell.hypr.focusWorkspace then shell.hypr.focusWorkspace("m-1") end
    end,
    next = function(shell)
      if shell.hypr and shell.hypr.focusWorkspace then shell.hypr.focusWorkspace("m+1") end
    end,
  },
}
