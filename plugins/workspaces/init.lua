-- Workspaces for this bar's monitor. Each workspace is an item.
--   item left_click   focus that workspace
--   scroll_up/down    previous/next workspace on this monitor
local colors = require("colors")

local function statusColor(ws, selected)
  if ws.urgent then return colors.urgent_bg end
  if selected then return nil end
  if ws.has_fullscreen then return colors.fullscreen_bg end
  if ws.windows > 0 then return colors.surface end
end

local function tooltip(ws, selected)
  local status = ws.urgent and "Urgent" or ws.has_fullscreen and "Fullscreen"
    or selected and "Active" or ws.windows > 0 and "Occupied" or "Empty"
  return string.format("%d %s · %s", ws.windows, ws.windows == 1 and "window" or "windows", status)
end

local function render(w, st)
  local active = st.active[w.output]
  local workspaces = {}
  local changed = false
  for _, ws in ipairs(st.workspaces) do
    if ws.monitor == w.output then
      workspaces[#workspaces + 1] = ws
      local item = w.items[#workspaces]
      if not item or item.data.id ~= ws.id or item.data.name ~= ws.name then changed = true end
    end
  end
  changed = changed or #workspaces ~= #w.items

  local extra = tonumber(w.opts.active_extra_padding) or 0
  extra = math.min(64, math.max(0, math.floor(extra)))
  local box
  if changed then
    w:clearItems()
    box = w:box(w.opts.gap)
  end

  local resized = false
  for i, ws in ipairs(workspaces) do
    local selected = ws.id == active
    local padding = w.opts.item_padding + (selected and extra or 0)
    local tip = w.opts.tooltips and tooltip(ws, selected) or nil
    local it = w.items[i]
    if box then
      it = w:item({
        name = tostring(ws.id),
        padding = padding,
        content = w:text(ws.name, { async = false }),
        animate = w.opts.animate,
      })
      box:add_child(it.el)
    elseif it:setPadding(padding) then
      resized = true
    end
    it.data = ws
    it:setSelected(selected, statusColor(ws, selected))
    if it.tooltip ~= tip then it:setTooltip(tip) end
  end
  if box then w:setContent(box)
  elseif resized then w:relayout() end
end

return {
  api = 1,
  defaults = { gap = 2, item_padding = 9, active_extra_padding = 0, padding = 0, tooltips = false, animate = false },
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
