-- Control Center plugin: single icon bar button opening a sidebar panel
-- with Main overview (date/time + quick toggles), Bluetooth, Wi-Fi,
-- Notifications, Brightness, Volume Center, and quick Power / Settings buttons.
local colors = require("colors")
local Shortcuts = require("./shortcuts")
local Shared = require("./shared")
local Tiles = require("./tiles")
local TimerPane = require("./timer_pane")
local Panes = require("./panes")

local WIDTH, HEIGHT, PAD, GAP = Shared.WIDTH, Shared.HEIGHT, Shared.PAD, Shared.GAP
local INNER_W, INNER_H, RAIL_W, PANE_W = Shared.INNER_W, Shared.INNER_H, Shared.RAIL_W, Shared.PANE_W
local HEADER_H, BODY_H = Shared.HEADER_H, Shared.BODY_H
local truncate, safeGet, maxVolumePct = Shared.truncate, Shared.safeGet, Shared.maxVolumePct
local paintTiles, paintShortcutEditor = Tiles.paintTiles, Tiles.paintShortcutEditor
local savedShortcuts, decodeShortcuts = Tiles.savedShortcuts, Tiles.decodeShortcuts
local paintTimer = TimerPane.paintTimer
local paintBluetooth, paintWifi = Panes.paintBluetooth, Panes.paintWifi
local paintNotifications, paintBrightness, paintVolume = Panes.paintNotifications, Panes.paintBrightness, Panes.paintVolume

local function sidebarMeta(shell, id, port)
  if id == "main" then
    return shell.controlCenterTime()
  elseif id == "bluetooth" then
    local st = safeGet(shell.bluetooth)
    if not st.available then return "N/A" end
    if not st.powered then return "Off" end
    local conn = st.connected or {}
    if #conn == 1 and conn[1].name and conn[1].name ~= "" then
      return truncate(conn[1].name, 10)
    elseif #conn > 1 then
      return tostring(#conn) .. " on"
    end
    return st.discovering and "Scan…" or "On"
  elseif id == "wifi" then
    local st = safeGet(shell.network)
    if st.wifi_enabled == false then return "Off" end
    if st.connecting then return "…" end
    local p = st.primary
    if st.connected and p then
      if p.type == "wifi" and p.ssid and p.ssid ~= "" then
        return truncate(p.ssid, 11)
      elseif p.type == "ethernet" then
        return "Wired"
      elseif p.type == "vpn" then
        return "VPN"
      end
      return truncate(p.name or p.iface or "On", 11)
    end
    return "Offline"
  elseif id == "notifications" then
    local st = safeGet(shell.notifications)
    if st.dnd then return "DND" end
    local n = st.unread or st.count or (st.items and #st.items) or 0
    return tostring(n)
  elseif id == "brightness" then
    local bri = shell.brightness
    local d = bri and bri.controlDisplay(port)
    if d and d.percent ~= nil then
      return string.format("%d%%", math.floor(d.percent + 0.5))
    end
    return "N/A"
  elseif id == "volume" then
    local st = safeGet(shell.audio)
    local sink = st.sink
    if not sink then return "N/A" end
    if sink.muted then return "Muted" end
    return string.format("%d%%", math.floor((sink.percent or 0) + 0.5))
  elseif id == "timer" then
    local st = safeGet(shell.timer)
    if (st.done or 0) > 0 then return "Done" end
    if st.next and st.next.remaining_label then return st.next.remaining_label end
    if (st.count or 0) > 0 then return (st.paused or 0) .. " paused" end
    return ""
  end
  return ""
end

local SECTIONS = {
  { id = "main",          label = "Main",          title = "Control Center" },
  { id = "bluetooth",     label = "Bluetooth",     title = "Bluetooth" },
  { id = "wifi",          label = "Wi-Fi",         title = "Wi-Fi" },
  { id = "notifications", label = "Notifications", title = "Notifications" },
  { id = "brightness",    label = "Brightness",    title = "Brightness" },
  { id = "volume",        label = "Volume",        title = "Volume" },
  { id = "timer",         label = "Timer",         title = "Timers" },
}

local function sectionTitle(id)
  for _, sec in ipairs(SECTIONS) do
    if sec.id == id then return sec.title end
  end
  return "Control Center"
end


local function paintMain(pane, shell, port, ids, openShortcutPanel, hint)
  local timeStr = shell.controlCenterTime()
  local dateStr = os.date("%A, %d %B %Y")

  -- Date & Time header
  pane:heading(timeStr)
  local metaParts = { dateStr }
  local bat = safeGet(shell.battery)
  if bat.available and bat.laptop and bat.laptop.percent ~= nil then
    local bStr = string.format("Battery %d%%", math.floor(bat.laptop.percent + 0.5))
    if bat.laptop.charging then bStr = bStr .. " (charging)" end
    metaParts[#metaParts + 1] = bStr
  end
  if shell.power and shell.power.formatUptime then
    local up = shell.power.formatUptime()
    if up and up ~= "" then metaParts[#metaParts + 1] = up end
  end
  pane:text(table.concat(metaParts, "  ·  "), {
    role = "caption",
    color = colors.fg_secondary,
    clamp = PANE_W - 8,
  })

  pane:separator()

  local audio = shell.audio or {}
  local audioState = safeGet(audio)
  local sink = audioState.sink or {}
  paintTiles(pane, shell, port, ids, audioState, openShortcutPanel, hint)

  pane:spacer(2)
  pane:separator()
  pane:spacer(2)

  -- Quick Sliders (Volume + Brightness)
  local volStep = (shell.config and shell.config("volume", "step")) or 5
  pane:slider({
    label = string.format("Volume (%d%%)", math.floor((sink.percent or 0) + 0.5)),
    formatLabel = function(n) return string.format("Volume (%d%%)", math.floor(n + 0.5)) end,
    value = sink.percent or 0,
    min = 0,
    max = maxVolumePct(audio),
    step = type(volStep) == "number" and volStep or 5,
    onChange = function(n)
      if audio.setVolume then audio.setVolume("@DEFAULT_AUDIO_SINK@", n) end
    end,
  })

  local bri = shell.brightness
  local disp = bri and bri.controlDisplay(port)
  if disp then
    pane:spacer(2)
    local label = safeGet(bri).target == "synced" and "Brightness · All displays" or "Brightness"
    local function formatLabel(n) return string.format("%s (%d%%)", label, math.floor(n + 0.5)) end
    pane:slider({
      label = formatLabel(disp.percent or 0),
      formatLabel = formatLabel,
      value = disp.percent or 0,
      min = bri.controlMinPercent(disp),
      max = 100,
      step = (bri.step and bri.step()) or 5,
      onChange = function(n)
        bri.applyPercent(n, port)
      end,
    })
  end
end


local currentController = nil
local initialTab = "main"

local function openPanel(view, shell, port)
  if currentController then currentController.cleanup() end
  local activeTab = initialTab or "main"
  initialTab = "main"
  local closed = false
  local unsubs = {}
  local draft, draftSource, draftBase, saveError
  local timerForm = { name = "", h = "0", m = "25", s = "0", error = nil }
  local timerRailMeta = nil

  local function setWatchingWifi(on)
    if shell.network and shell.network.setWatchAps then
      pcall(shell.network.setWatchAps, on)
    end
  end

  local function cleanup()
    if closed then return end
    closed = true
    timerRailMeta = nil
    if currentController and currentController.cleanup == cleanup then
      currentController = nil
    end
    setWatchingWifi(false)
    for _, fn in ipairs(unsubs) do
      pcall(fn)
    end
    unsubs = {}
  end

  local function openShortcutPanel(id)
    local plugins = shell.plugins and shell.plugins()
    local plugin = plugins and plugins.byId[id]
    if not (plugin and plugin.panel and shell.panel and shell.panel.toggle) then return end
    return function()
      cleanup()
      shell.panel.toggle(id, port)
    end
  end

  local paint
  local function switchTab(nextTab)
    if activeTab == nextTab then return end
    if activeTab == "wifi" then setWatchingWifi(false) end
    if nextTab == "shortcuts" then
      draftSource = savedShortcuts(shell)
      local saved = Shortcuts.decode(draftSource)
      draft = saved or Shortcuts.decode()
      draftBase, saveError = saved and Shortcuts.encode(saved) or draftSource, nil
    else
      draft, draftSource, draftBase, saveError = nil, nil, nil, nil
    end
    activeTab = nextTab
    if activeTab == "wifi" then setWatchingWifi(true) end
    paint()
  end

  Shared.setTrunc(shell and shell.text and shell.text.truncate or nil)

  paint = function()
    if closed then return end
    if shell.panel and shell.panel.openId and shell.panel.openId() ~= "control_center" then
      cleanup()
      return
    end
    if view:clear(paint) == false then return end

    local mainRow = view:row({ gap = 14, width = INNER_W, height = INNER_H })

    -- Left sidebar: menu items with live info + bottom Power/Settings buttons
    local rail = mainRow:column({ gap = 6, width = RAIL_W, height = INNER_H })
    local railTab = activeTab == "shortcuts" and "main" or activeTab
    for _, sec in ipairs(SECTIONS) do
      if sec.id == "timer" then
        -- Full-width click target: the button spans the whole rail and the
        -- live meta text overlays its right end. Text elements do not
        -- receive mouse events, so clicks anywhere on the row (label,
        -- meta, or empty space) hit the button, while the meta keeps its
        -- own handle so per-second ticks update it in place instead of
        -- repainting the whole panel.
        local row = rail:split(36, 6)
        row.left:button(sec.label, {
          width = RAIL_W,
          height = 36,
          variant = railTab == sec.id and "active" or "ghost",
          alignLeft = true,
          onClick = function() switchTab(sec.id) end,
        })
        timerRailMeta = row.right:text(sidebarMeta(shell, sec.id, port), {
          width = RAIL_W - 118,
          color = colors.fg_secondary,
          font_pt = 11,
        })
      else
        local meta = sidebarMeta(shell, sec.id, port)
        local label = (meta and meta ~= "") and (sec.label .. " · " .. meta) or sec.label
        rail:button(label, {
          width = RAIL_W,
          height = 36,
          variant = railTab == sec.id and "active" or "ghost",
          alignLeft = true,
          onClick = function() switchTab(sec.id) end,
        })
      end
    end

    -- Push Power & Settings buttons to bottom of sidebar
    local usedH = #SECTIONS * 36 + (#SECTIONS - 1) * 6
    local bottomH = 1 + 36 + 40 + 18
    local fillGap = math.max(8, INNER_H - usedH - bottomH)
    rail:spacer(fillGap)
    rail:separator()
    if shell.desktop then
      rail:button("Edit desktop", {
        width = RAIL_W, height = 36, variant = "secondary",
        onClick = function() shell.desktop.edit() end,
      })
    end


    mainRow:separator({ vertical = true, height = INNER_H })

    -- Right content pane
    local pane = mainRow:column({ gap = 8, width = PANE_W, height = INNER_H })
    local head = pane:split(HEADER_H, 8)
    local hint = head.left:text(activeTab == "shortcuts" and "Edit shortcuts" or sectionTitle(activeTab), {
      role = "heading", clamp = PANE_W - 100,
    })
    local footBtnW = math.floor((RAIL_W - 8) / 2)
    local footRow = rail:row({ gap = 8, width = RAIL_W, height = 36 })
    footRow:button("", {
      icon = "svg:power", actionLabel = "Power menu", hint = hint,
      width = footBtnW,
      height = 36,
      variant = "danger",
      alignLeft = false,
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.toggle then shell.panel.toggle("power") end
      end,
    })
    footRow:button("", {
      icon = "svg:settings", actionLabel = "Open Settings", hint = hint,
      width = footBtnW,
      height = 36,
      variant = "secondary",
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.toggle then shell.panel.toggle("settings") end
      end,
    })

    if activeTab == "main" and shell.saveSettings then
      head.right:button("", {
        icon = "svg:pen", actionLabel = "Edit shortcuts", hint = hint,
        width = 36, height = 36, variant = "secondary",
        onClick = function() switchTab("shortcuts") end,
      })
    end
    head.right:button("", {
      icon = "svg:close", actionLabel = "Close Control Center", hint = hint,
      width = 36, height = 36,
      variant = "ghost",
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.close then shell.panel.close() end
      end,
    })
    pane:separator()

    if activeTab == "main" then
      paintMain(pane, shell, port, decodeShortcuts(savedShortcuts(shell)), openShortcutPanel, hint)
    elseif activeTab == "shortcuts" then
      paintShortcutEditor(pane, draft, draftBase, saveError, function(index, id)
        if id then draft[index] = id else table.remove(draft, index) end
        saveError = nil
        paint()
      end, function() switchTab("main") end, function()
        local ok, err = shell.saveSettings({ [Shortcuts.key] = Shortcuts.encode(draft) },
          { base = { [Shortcuts.key] = draftSource } })
        if ok then
          switchTab("main")
        else
          saveError = err or "Could not save shortcuts."
          paint()
        end
      end)
    elseif activeTab == "bluetooth" then
      paintBluetooth(pane, shell, hint)
    elseif activeTab == "wifi" then
      paintWifi(pane, shell)
    elseif activeTab == "notifications" then
      paintNotifications(pane, shell, hint)
    elseif activeTab == "brightness" then
      paintBrightness(pane, shell, hint)
    elseif activeTab == "volume" then
      paintVolume(pane, shell, hint)
    elseif activeTab == "timer" then
      paintTimer(pane, shell, hint, timerForm)
    end

    if view.relayout then view:relayout() end
  end

  -- Subscribe to live service updates (skip initial synchronous callback so we paint once)
  local ready = false
  local function onUpdate()
    if not ready or closed or activeTab == "shortcuts" or activeTab == "timer" then return end
    paint()
  end

  -- Timer ticks every second: update the rail meta in place. Repainting
  -- the whole panel here flickered every tab each second; the Timer tab's
  -- list has its own handle-based updates and must never rebuild either
  -- (its inputs would lose focus).
  local function onTimerUpdate()
    if not ready or closed then return end
    if timerRailMeta then
      pcall(function() timerRailMeta:set(sidebarMeta(shell, "timer", port)) end)
      return
    end
    paint()
  end

  local services = {
    shell.bluetooth, shell.network, shell.notifications,
    shell.brightness, shell.audio, shell.idle, shell.nightlight, shell.battery, shell.power_profiles,
  }
  for _, svc in pairs(services) do
    if svc and svc.subscribe then
      local ok, unsub = pcall(svc.subscribe, onUpdate)
      if ok and type(unsub) == "function" then
        unsubs[#unsubs + 1] = unsub
      end
    end
  end
  if shell.timer and shell.timer.subscribe then
    local ok, unsub = pcall(shell.timer.subscribe, onTimerUpdate)
    if ok and type(unsub) == "function" then
      unsubs[#unsubs + 1] = unsub
    end
  end
  currentController = { switchTab = switchTab, cleanup = cleanup }
  if activeTab == "wifi" then setWatchingWifi(true) end
  ready = true
  paint()
end

local function openTabAction(tabId)
  return function(shell, output)
    if shell.panel and shell.panel.openId and shell.panel.openId() == "control_center"
      and currentController and currentController.switchTab then
      currentController.switchTab(tabId)
      return
    end
    initialTab = tabId
    shell.panel.toggle("control_center", output)
  end
end

local function usageCard(kind)
  local cpu = kind == "CPU"
  return {
    title = kind,
    icon = cpu and "cpu" or "memory",
    unframed = true,
    height = 148,
    min_width = 180,
    min_height = 122,
    toggle = { key = "graph", title = "Graph", default = false },
    setup = function(view, shell, opts, bounds)
      local width = bounds.content_width
      local ink = cpu and colors.accent or colors.fg_secondary
      local stack = view:column({ gap = 1 })
      stack:text(kind == "CPU" and "PROCESSOR" or "MEMORY", { role = "caption", color = ink, clamp = width })
      local small = bounds.height < 140
      local valueHeight = small and 34 or 44
      local value = stack:text("", { font_pt = small and 25 or 34, clamp = width, clampHeight = valueHeight })
      local detail = stack:text(" ", { role = "caption", width = width, height = 20 })
      local graph
      if opts.graph == true then
        graph = stack:sparkline({ width = width, height = math.max(12, math.min(120, bounds.height - 73 - valueHeight)),
          color = ink, background = false })
      end
      view:subscribe(shell.system, function(st)
        local percent = cpu and st.cpu_percent or (not cpu and st.memory_percent)
        value:set(percent and ("%.0f%%"):format(percent) or "No sample")
        if cpu then
          detail:set(graph and "Last 60 seconds" or "Across all cores")
        elseif st.memory_used_kib then
          detail:set(("%.1f / %.1f GiB used"):format(st.memory_used_kib / 1048576, st.memory_total_kib / 1048576))
        else
          detail:set("RAM unavailable")
        end
        if graph then
          if cpu then graph:set(st.cpu_history) else graph:set(st.memory_history) end
        end
      end)
    end,
  }
end

return {
  api = 1,
  id = "control_center",
  desktop = usageCard("CPU"),
  desktops = { ram = usageCard("RAM") },
  widget = {
    defaults = { tooltip = "Control Center" },
    setup = function(w)
      w:setContent(w:iconOrText(w.opts.label or w.shell.icons.sliders, "Controls"))
    end,
  },
  actions = {
    toggle = function(shell, output)
      initialTab = "main"
      shell.panel.toggle("control_center", output)
    end,
    main = openTabAction("main"),
    bluetooth = openTabAction("bluetooth"),
    wifi = openTabAction("wifi"),
    notifications = openTabAction("notifications"),
    brightness = openTabAction("brightness"),
    volume = openTabAction("volume"),
    timer = openTabAction("timer"),
  },
  panel = {
    title = "Control Center",
    header = false,
    fixed_height = true,
    width = WIDTH,
    height = HEIGHT,
    padding = PAD,
    gap = GAP,
    open = openPanel,
  },
}
