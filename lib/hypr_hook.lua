-- Runs inside Hyprland's Lua VM (loaded via hyprctl eval).
-- Subscribes to native hl.on(...) events and atomically writes a TSV snapshot
-- to tmpfs so ht-bar reads state in pure Lua with zero polling forks.
local EVENTS = {
  "window.active",
  "window.title",
  "window.class",
  "window.open",
  "window.close",
  "window.destroy",
  "window.move_to_workspace",
  "window.fullscreen",
  "window.update_state",
  "workspace.active",
  "workspace.created",
  "workspace.removed",
  "workspace.move_to_monitor",
  "monitor.focused",
  "monitor.added",
  "monitor.removed",
  "monitor.layout_changed",
  "keybinds.submap",
}

local function clean(s)
  if s == nil then return "" end
  return (tostring(s):gsub("[\r\n\t]", " "))
end

local function atomicWrite(path, content)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return end
  f:write(content)
  f:close()
  os.rename(tmp, path)
end

local function buildSnapshot()
  local lines = {}

  local aw = hl.get_active_window()
  if aw then
    lines[#lines + 1] = "TITLE\t" .. clean(aw.title)
    lines[#lines + 1] = "CLASS\t" .. clean(aw.class)
    lines[#lines + 1] = string.format("WINFLAGS\t%s\t%d", aw.floating and "true" or "false", tonumber(aw.fullscreen) or 0)
  else
    lines[#lines + 1] = "TITLE\t"
    lines[#lines + 1] = "CLASS\t"
    lines[#lines + 1] = "WINFLAGS\tfalse\t0"
  end

  local submap = hl.get_current_submap and hl.get_current_submap() or ""
  lines[#lines + 1] = "SUBMAP\t" .. clean(submap)

  local mons = hl.get_monitors() or {}
  for _, m in ipairs(mons) do
    local wsId = m.active_workspace and m.active_workspace.id or 0
    local w, h, scale = m.width or 0, m.height or 0, m.scale or 1
    if scale <= 0 then scale = 1 end
    if (m.transform or 0) % 2 == 1 then w, h = h, w end
    local r = m.reserved or {}
    lines[#lines + 1] = string.format("MON\t%s\t%d\t%s\t%d\t%d\t%.3f\t%.3f\t%.3f\t%.3f", clean(m.name),
      tonumber(wsId) or 0, m.focused and "true" or "false", math.floor(w / scale), math.floor(h / scale),
      r.top or 0, r.right or 0, r.bottom or 0, r.left or 0)
  end

  local wss = {}
  for _, ws in ipairs(hl.get_workspaces() or {}) do
    local id = tonumber(ws.id)
    if id and id > 0 then wss[#wss + 1] = ws end
  end
  table.sort(wss, function(a, b) return a.id < b.id end)
  for _, ws in ipairs(wss) do
    local monName = ws.monitor and ws.monitor.name or ""
    lines[#lines + 1] = string.format(
      "WS\t%d\t%s\t%s\t%d\t%s\t%s",
      ws.id,
      clean(ws.name),
      clean(monName),
      tonumber(ws.windows) or 0,
      ws.has_fullscreen and "true" or "false",
      ws.has_urgent and "true" or "false"
    )
  end

  for _, w in ipairs(hl.get_windows and hl.get_windows() or {}) do
    if w.inhibiting_idle then
      lines[#lines + 1] = string.format("INHIBIT\t%s\t%s", clean(w.class), clean(w.title))
    end
  end

  return table.concat(lines, "\n") .. "\n"
end

return function(statePath)
  _G.__ht_bar_path = statePath

  _G.__ht_bar_dump = function()
    local path = _G.__ht_bar_path
    if not path then return end
    local ok, data = pcall(buildSnapshot)
    if ok and data then atomicWrite(path, data) end
  end

  _G.__ht_bar_unload = function()
    local path = _G.__ht_bar_path
    if path then pcall(atomicWrite, path, "RELOAD\n") end
  end

  local function onStateChange(ev)
    pcall(hl.on, ev, function()
      if _G.__ht_bar_dump then _G.__ht_bar_dump() end
    end)
  end

  -- Install separately so a bar restart also updates a hook already resident
  -- in Hyprland's VM, without duplicating all the existing listeners.
  if not _G.__ht_bar_urgent_hooked then
    _G.__ht_bar_urgent_hooked = true
    onStateChange("window.urgent")
  end
  if not _G.__ht_bar_layer_hooked then
    _G.__ht_bar_layer_hooked = true
    onStateChange("layer.opened")
    onStateChange("layer.closed")
  end
  if not _G.__ht_bar_hooked then
    _G.__ht_bar_hooked = true
    for _, ev in ipairs(EVENTS) do onStateChange(ev) end
    pcall(hl.on, "config.unload", function()
      if _G.__ht_bar_unload then _G.__ht_bar_unload() end
    end)
  end

  _G.__ht_bar_dump()
end
