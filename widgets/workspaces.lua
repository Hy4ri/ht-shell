-- Workspaces for this bar's monitor. Each workspace is an item (own hover/click
-- state); unhandled item events bubble to the widget with ev.item set.
--   item left_click   focus that workspace
--   scroll_up/down    previous/next workspace on this monitor (on the whole widget)
local colors = require("colors")
local hypr = require("lib.hypr")

local function render(w, st)
  local active = st.active[w.output]
  local sig = {}
  for _, ws in ipairs(st.workspaces) do
    if ws.monitor == w.output then sig[#sig + 1] = ws.id .. ":" .. ws.name end
  end
  local key = table.concat(sig, ",")

  -- Only rebuild items when the set changes; selection is a repaint.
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
          content = w:text(ws.name),
          tooltip = w.opts.tooltips and (ws.windows .. " window(s)") or nil,
        })
        box:addChild(it.el)
      end
    end
    w:setContent(box)
  end
  for _, it in ipairs(w.items) do it:setSelected(it.data.id == active) end
end

return {
  defaults = { gap = 2, item_padding = 9, padding = 0, tooltips = false },
  style = { selected = colors.bar_selected },
  setup = function(w)
    w.data = {}
    w:subscribe(hypr, render)
  end,
  on = {
    -- Bubbled from items: ev.item.data is the workspace.
    left_click = function(_, ev)
      -- Focusing the active workspace triggers back-and-forth in many configs.
      if ev.item and not ev.item.selected then hypr.focusWorkspace(ev.item.data.id) end
    end,
    scroll_up = function() hypr.focusWorkspace("m-1") end,
    scroll_down = function() hypr.focusWorkspace("m+1") end,
  },
}
