-- Control Center plugin: single icon bar button opening a sidebar panel
-- with Main overview (date/time + quick toggles), Bluetooth, Wi-Fi,
-- Notifications, Brightness, Volume Center, and quick Power / Settings buttons.
local colors = require("colors")

local WIDTH = 760
local HEIGHT = 520
local PAD = 14
local GAP = 10
local INNER_W = WIDTH - PAD * 2
local INNER_H = HEIGHT - PAD * 2
local RAIL_W = 216
local PANE_W = INNER_W - RAIL_W - 1 - 28
local HEADER_H = 34
local BODY_H = INNER_H - HEADER_H - 1 - 18

local shellTrunc
local function truncate(s, n)
  if shellTrunc then return shellTrunc(s, n) end
  if type(s) ~= "string" then return "" end
  if not n or n <= 0 then return s end
  local count = utf8.len(s)
  if count and count > n then return s:sub(1, utf8.offset(s, n) - 1) .. "…" end
  return s
end

local function safeGet(svc)
  if svc and svc.get then
    local ok, st = pcall(svc.get)
    if ok and type(st) == "table" then return st end
  end
  return {}
end

local function use24h(shell)
  if shell.preferences then
    local ok, prefs = pcall(shell.preferences)
    if ok and prefs and prefs.fieldById and prefs.fieldById.format_24h then
      local val = prefs.fieldById.format_24h.base
      if val == "true" or val == true then return true end
      if val == "false" or val == false then return false end
    end
  end
  return false
end

local function formatTime(is24h)
  if is24h then return os.date("%H:%M") end
  return (os.date("%I:%M %p"):gsub("^0", ""))
end

local function maxVolumePct(audio)
  local m = audio and audio.maxVolume and audio.maxVolume()
  if type(m) ~= "number" or m <= 0 then return 150 end
  if m <= 5 then return math.floor(m * 100 + 0.5) end
  return math.floor(m + 0.5)
end

local function sidebarMeta(shell, id)
  if id == "main" then
    return formatTime(use24h(shell))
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
    local st = safeGet(shell.brightness)
    local d = st.primary or (st.displays and st.displays[1])
    if d and d.percent ~= nil then
      return string.format("%d%%", math.floor(d.percent + 0.5))
    end
    return "—"
  elseif id == "volume" then
    local st = safeGet(shell.audio)
    local sink = st.sink
    if not sink then return "—" end
    if sink.muted then return "Muted" end
    return string.format("%d%%", math.floor((sink.percent or 0) + 0.5))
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
}

local function sectionTitle(id)
  for _, sec in ipairs(SECTIONS) do
    if sec.id == id then return sec.title end
  end
  return "Control Center"
end

local function paintMain(pane, shell)
  local is24h = use24h(shell)
  local timeStr = formatTime(is24h)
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
    color = colors.sec_fg,
    clamp = PANE_W - 8,
  })

  pane:separator()

  -- Quick Toggles (2-column grid)
  local tileW = math.floor((PANE_W - 10) / 2)
  local net = shell.network or {}
  local netSt = safeGet(net)
  local wifiOn = netSt.wifi_enabled ~= false
  local wifiSub = (netSt.connected and netSt.primary and netSt.primary.ssid)
    and truncate(netSt.primary.ssid, 12) or (wifiOn and "On" or "Off")

  local bt = shell.bluetooth or {}
  local btSt = safeGet(bt)
  local btOn = btSt.powered == true
  local btConn = btSt.connected and #btSt.connected or 0
  local btSub = btOn and (btConn > 0 and (tostring(btConn) .. " linked") or "On") or "Off"

  local idle = shell.idle or {}
  local idleSt = safeGet(idle)
  local idleOn = idleSt.enabled == true
  local idleSub = idleOn and "Awake" or "Auto"
  if idleOn and idle.formatRemaining and idleSt.remaining then
    idleSub = idle.formatRemaining(idleSt.remaining)
  end

  local nl = shell.nightlight or {}
  local nlSt = safeGet(nl)
  local nlOn = nlSt.enabled == true
  local nlSub = nlOn and (nlSt.temp and (tostring(nlSt.temp) .. "K") or "On") or "Off"

  local notes = shell.notifications or {}
  local notesSt = safeGet(notes)
  local dndOn = notesSt.dnd == true

  local audio = shell.audio or {}
  local audioSt = safeGet(audio)
  local sink = audioSt.sink or {}
  local muted = sink.muted == true

  local row1 = pane:row({ gap = 10, width = PANE_W, height = 40 })
  row1:button("Wi-Fi · " .. wifiSub, {
    width = tileW, height = 38,
    variant = wifiOn and "primary" or "secondary",
    alignLeft = true,
    onClick = function()
      if net.setWifiEnabled then net.setWifiEnabled(not wifiOn) end
    end,
  })
  row1:button("Bluetooth · " .. btSub, {
    width = tileW, height = 38,
    variant = btOn and "primary" or "secondary",
    alignLeft = true,
    onClick = function()
      if bt.setPowered then bt.setPowered(not btOn) end
    end,
  })

  local row2 = pane:row({ gap = 10, width = PANE_W, height = 40 })
  row2:button("Keep Awake · " .. idleSub, {
    width = tileW, height = 38,
    variant = idleOn and "primary" or "secondary",
    alignLeft = true,
    onClick = function()
      if idle.toggle then idle.toggle() end
    end,
  })
  row2:button("Night Light · " .. nlSub, {
    width = tileW, height = 38,
    variant = nlOn and "primary" or "secondary",
    alignLeft = true,
    onClick = function()
      if nl.toggle then nl.toggle() end
    end,
  })

  local row3 = pane:row({ gap = 10, width = PANE_W, height = 40 })
  row3:button("Do Not Disturb · " .. (dndOn and "On" or "Off"), {
    width = tileW, height = 38,
    variant = dndOn and "primary" or "secondary",
    alignLeft = true,
    onClick = function()
      if notes.toggleDnd then notes.toggleDnd() end
    end,
  })
  row3:button(muted and "Sound · Muted" or "Sound · On", {
    width = tileW, height = 38,
    variant = muted and "danger" or "secondary",
    alignLeft = true,
    onClick = function()
      if audio.toggleMute then audio.toggleMute("@DEFAULT_AUDIO_SINK@") end
    end,
  })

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

  local bri = shell.brightness or {}
  local briSt = safeGet(bri)
  local disp = briSt.primary or (briSt.displays and briSt.displays[1])
  if disp then
    pane:spacer(2)
    pane:slider({
      label = string.format("Brightness (%d%%)", math.floor((disp.percent or 0) + 0.5)),
      formatLabel = function(n) return string.format("Brightness (%d%%)", math.floor(n + 0.5)) end,
      value = disp.percent or 0,
      min = (bri.minPercent and bri.minPercent()) or 1,
      max = 100,
      step = (bri.step and bri.step()) or 5,
      onChange = function(n)
        if bri.setPercent then bri.setPercent(disp, n) end
      end,
    })
  end
end

local function paintBluetooth(pane, shell)
  local bt = shell.bluetooth or {}
  local st = safeGet(bt)
  if st.available == false then
    pane:text("Bluetooth adapter unavailable.", { role = "caption", color = colors.muted })
    return
  end

  local topRow = pane:split(36, 8)
  topRow.left:button(st.powered and "Bluetooth · On" or "Bluetooth · Off", {
    width = 148, height = 34,
    variant = st.powered and "primary" or "secondary",
    alignLeft = false,
    onClick = function()
      if bt.setPowered then bt.setPowered(not st.powered) end
    end,
  })
  topRow.right:button(st.discovering and "Stop scan" or "Scan", {
    width = 104, height = 34,
    variant = st.discovering and "primary" or "secondary",
    enabled = st.powered == true,
    onClick = function()
      if bt.setDiscovering then bt.setDiscovering(not st.discovering) end
    end,
  })
  topRow.right:button("Refresh", {
    width = 96, height = 34,
    variant = "secondary",
    onClick = function()
      if bt.refresh then bt.refresh() end
    end,
  })

  pane:separator()

  local seen, devices = {}, {}
  local function collect(list)
    for _, dev in ipairs(list or {}) do
      local key = dev.path or dev.address or dev.name
      if key and not seen[key] then
        seen[key] = true
        devices[#devices + 1] = dev
      end
    end
  end
  collect(st.connected)
  collect(st.paired)
  collect(st.devices)

  if #devices == 0 then
    pane:text(st.powered and "No devices found. Click Scan to discover nearby devices."
      or "Bluetooth is off.", {
      role = "caption", color = colors.muted,
    })
    return
  end

  pane:text(string.format("Devices (%d)", #devices), { role = "caption", color = colors.muted })

  local form = pane:form({ width = PANE_W, height = BODY_H - 90, rowHeight = 42, scrollGap = 10 })
  for _, dev in ipairs(devices) do
    local row = form:row()
    local name = truncate(dev.name or dev.address or "Device", 34)
    local suffix = {}
    if dev.connected then suffix[#suffix + 1] = "connected" end
    if dev.battery then suffix[#suffix + 1] = string.format("%d%%", dev.battery) end
    local label = #suffix > 0 and (name .. "  ·  " .. table.concat(suffix, ", ")) or name
    row.left:button(label, {
      width = form.width,
      height = 36,
      variant = dev.connected and "primary" or "row",
      alignLeft = true,
      onClick = function()
        if dev.connected and bt.disconnect then
          bt.disconnect(dev.path)
        elseif bt.connect then
          bt.connect(dev.path)
        end
      end,
    })
  end
  form:finish(1)
end

local function paintWifi(pane, shell)
  local net = shell.network or {}
  local st = safeGet(net)
  local p = st.primary
  local wifiOn = st.wifi_enabled ~= false

  local topRow = pane:split(36, 8)
  topRow.left:button(wifiOn and "Wi-Fi · On" or "Wi-Fi · Off", {
    width = 132, height = 34,
    variant = wifiOn and "primary" or "secondary",
    alignLeft = false,
    onClick = function()
      if net.setWifiEnabled then net.setWifiEnabled(not wifiOn) end
    end,
  })
  topRow.right:button("Scan", {
    width = 96, height = 34,
    variant = "secondary",
    enabled = wifiOn,
    onClick = function()
      if net.requestScan then net.requestScan() end
    end,
  })

  if st.connected and p then
    local connRow = pane:split(36, 8)
    local info = p.ssid or p.name or p.iface or "Connected"
    if p.signal then info = info .. string.format(" · %d%%", p.signal) end
    if p.ip4 then info = info .. " · " .. p.ip4 end
    connRow.left:text(info, { role = "caption", color = colors.sec_fg, clamp = PANE_W - 140 })
    if p.iface and net.disconnectDevice then
      connRow.right:button("Disconnect", {
        width = 124, height = 32,
        variant = "danger",
        alignLeft = false,
        onClick = function()
          net.disconnectDevice(p.path, p.iface)
        end,
      })
    end
  end

  pane:separator()

  if not wifiOn then
    pane:text("Turn on Wi-Fi to browse nearby networks.", {
      role = "caption", color = colors.muted,
    })
    return
  end

  local aps = st.access_points or st.aps or {}
  if #aps == 0 then
    pane:text("No Wi-Fi networks found. Click Scan to refresh.", {
      role = "caption", color = colors.muted,
    })
    return
  end

  pane:text(string.format("Available networks (%d)", #aps), { role = "caption", color = colors.muted })
  local formH = BODY_H - (st.connected and p and 132 or 90)
  local form = pane:form({ width = PANE_W, height = formH, rowHeight = 42, scrollGap = 10 })
  for _, ap in ipairs(aps) do
    local row = form:row()
    local ssid = ap.ssid or ap.name or "Hidden network"
    local isCurrent = p and p.ssid and p.ssid == ssid
    local parts = { truncate(ssid, 30) }
    if ap.signal then parts[#parts + 1] = string.format("%d%%", ap.signal) end
    if isCurrent then parts[#parts + 1] = "connected" end
    row.left:button(table.concat(parts, "  ·  "), {
      width = form.width,
      height = 36,
      variant = isCurrent and "primary" or "row",
      alignLeft = true,
      onClick = function()
        if net.connectWifi then net.connectWifi(ap.ssid or ssid) end
      end,
    })
  end
  form:finish(1)
end

local function paintNotifications(pane, shell)
  local notes = shell.notifications or {}
  local st = safeGet(notes)
  local items = st.items or {}
  local hasItems = #items > 0

  local topRow = pane:split(36, 8)
  topRow.left:button(st.dnd and "DND · On" or "DND · Off", {
    width = 112, height = 34,
    variant = st.dnd and "primary" or "secondary",
    alignLeft = false,
    onClick = function()
      if notes.toggleDnd then notes.toggleDnd() end
    end,
  })
  topRow.right:button("Mark read", {
    width = 110, height = 34,
    variant = "secondary",
    enabled = hasItems,
    onClick = function()
      if notes.markAllRead then notes.markAllRead() end
    end,
  })
  topRow.right:button("Clear all", {
    width = 104, height = 34,
    variant = hasItems and "danger" or "secondary",
    alignLeft = false,
    enabled = hasItems,
    onClick = function()
      if notes.clearAll then notes.clearAll() end
    end,
  })

  pane:separator()

  if not hasItems then
    pane:text("No notifications.", { role = "caption", color = colors.muted })
    return
  end

  local form = pane:form({ width = PANE_W, height = BODY_H - 64, rowHeight = 44, scrollGap = 10 })
  for _, item in ipairs(items) do
    local row = form:row()
    local appName = item.app_name or item.app
    local summary = item.summary or item.title or "Notification"
    local prefix = (appName and appName ~= "") and (truncate(appName, 14) .. ": ") or ""
    local age = (notes.formatAge and item.timestamp) and (" · " .. notes.formatAge(item.timestamp)) or ""
    local label = prefix .. truncate(summary, 32) .. age
    row.left:button(label, {
      width = form.width,
      height = 38,
      variant = "row",
      alignLeft = true,
      onClick = function()
        if notes.dismiss and item.id then notes.dismiss(item.id) end
      end,
    })
  end
  form:finish(1)
end

local function paintBrightness(pane, shell)
  local bri = shell.brightness or {}
  local st = safeGet(bri)
  local displays = (st.displays and #st.displays > 0) and st.displays
    or (st.primary and { st.primary } or {})

  if #displays == 0 then
    pane:text("No controllable displays detected.", { role = "caption", color = colors.muted })
  else
    local minPct = (bri.minPercent and bri.minPercent()) or 1
    local step = (bri.step and bri.step()) or 5
    for i, d in ipairs(displays) do
      if i > 1 then pane:spacer(4) end
      local title = d.label or d.name or d.port or "Display"
      local pct = math.floor((d.percent or 0) + 0.5)
      local dHead = pane:split(32, 8)
      local dHeadText = dHead.left:text(string.format("%s (%d%%)", title, pct), {
        role = "body",
        clamp = PANE_W - 120,
      })
      dHead.right:button("Dim 20%", {
        width = 102, height = 30,
        variant = "secondary",
        onClick = function()
          if bri.toggleDim then bri.toggleDim(d, 20) end
        end,
      })
      pane:slider({
        value = pct,
        min = minPct,
        max = 100,
        step = step,
        onChange = function(n)
          dHeadText:set(string.format("%s (%d%%)", title, math.floor(n + 0.5)))
          if bri.setPercent then bri.setPercent(d, n) end
        end,
      })
    end
  end

  if st.keyboard then
    pane:spacer(4)
    pane:separator()
    local k = st.keyboard
    local kRow = pane:split(36, 8)
    kRow.left:text(string.format("Keyboard backlight: %d / %d", k.current or 0, k.max or 0), {
      role = "body",
      clamp = PANE_W - 130,
    })
    if bri.cycleKeyboard then
      kRow.right:button("Cycle", {
        width = 102, height = 32,
        variant = "secondary",
        onClick = function() bri.cycleKeyboard() end,
      })
    end
  end

  if bri.rescan then
    pane:spacer(4)
    local rRow = pane:split(34, 8)
    rRow.left:text("Display list", { role = "caption", color = colors.muted })
    rRow.right:button("Rescan", {
      width = 102, height = 32,
      variant = "secondary",
      onClick = function() bri.rescan(true) end,
    })
  end
end

local function paintVolume(pane, shell)
  local audio = shell.audio or {}
  local st = safeGet(audio)
  local step = (shell.config and shell.config("volume", "step")) or 5
  step = type(step) == "number" and step or 5

  -- Output section
  local sink = st.sink or {}
  local outHead = pane:split(34, 8)
  local outHeadText = outHead.left:text(string.format("Output (%d%%)", math.floor((sink.percent or 0) + 0.5)), {
    role = "body",
  })
  outHead.right:button(sink.muted and "Unmute" or "Mute", {
    width = 96, height = 32,
    variant = sink.muted and "danger" or "secondary",
    alignLeft = false,
    onClick = function()
      if audio.toggleMute then audio.toggleMute("@DEFAULT_AUDIO_SINK@") end
    end,
  })

  pane:slider({
    value = sink.percent or 0,
    min = 0,
    max = maxVolumePct(audio),
    step = step,
    onChange = function(n)
      outHeadText:set(string.format("Output (%d%%)", math.floor(n + 0.5)))
      if audio.setVolume then audio.setVolume("@DEFAULT_AUDIO_SINK@", n) end
    end,
  })

  if st.sinks and #st.sinks > 0 then
    local opts = {}
    local curVal = sink.id
    for _, item in ipairs(st.sinks) do
      local label = truncate(item.name or item.description or tostring(item.id or "Output"), 30)
      opts[#opts + 1] = { label = label, value = item.id }
      if item.is_default then curVal = item.id end
    end
    local devRow = pane:split(36, 8)
    devRow.left:text("Output device", { role = "caption", color = colors.sec_fg, clamp = 124 })
    devRow.right:select(opts, {
      value = curVal,
      width = PANE_W - 134,
      onChange = function(id)
        if audio.setDefault and id then audio.setDefault(id) end
      end,
    })
  end

  pane:spacer(4)
  pane:separator()
  pane:spacer(4)

  -- Input / Microphone section
  local src = st.source or {}
  local inHead = pane:split(34, 8)
  local inHeadText = inHead.left:text(string.format("Microphone (%d%%)", math.floor((src.percent or 0) + 0.5)), {
    role = "body",
  })
  inHead.right:button(src.muted and "Unmute" or "Mute", {
    width = 96, height = 32,
    variant = src.muted and "danger" or "secondary",
    alignLeft = false,
    onClick = function()
      if audio.toggleMute then audio.toggleMute("@DEFAULT_AUDIO_SOURCE@") end
    end,
  })

  pane:slider({
    value = src.percent or 0,
    min = 0,
    max = 100,
    step = step,
    onChange = function(n)
      inHeadText:set(string.format("Microphone (%d%%)", math.floor(n + 0.5)))
      if audio.setVolume then audio.setVolume("@DEFAULT_AUDIO_SOURCE@", n) end
    end,
  })

  if st.sources and #st.sources > 0 then
    local opts = {}
    local curVal = src.id
    for _, item in ipairs(st.sources) do
      local label = truncate(item.name or item.description or tostring(item.id or "Input"), 30)
      opts[#opts + 1] = { label = label, value = item.id }
      if item.is_default then curVal = item.id end
    end
    local micRow = pane:split(36, 8)
    micRow.left:text("Input device", { role = "caption", color = colors.sec_fg, clamp = 124 })
    micRow.right:select(opts, {
      value = curVal,
      width = PANE_W - 134,
      onChange = function(id)
        if audio.setDefault and id then audio.setDefault(id) end
      end,
    })
  end
end

local currentController = nil
local initialTab = "main"

local function openPanel(view, shell)
  local activeTab = initialTab or "main"
  initialTab = "main"
  local closed = false
  local unsubs = {}

  local function setWatchingWifi(on)
    if shell.network and shell.network.setWatchAps then
      pcall(shell.network.setWatchAps, on)
    end
  end

  local function cleanup()
    if closed then return end
    closed = true
    if currentController and currentController.cleanup == cleanup then
      currentController = nil
    end
    setWatchingWifi(false)
    for _, fn in ipairs(unsubs) do
      pcall(fn)
    end
    unsubs = {}
  end

  local paint
  local function switchTab(nextTab)
    if activeTab == nextTab then return end
    if activeTab == "wifi" then setWatchingWifi(false) end
    activeTab = nextTab
    if activeTab == "wifi" then setWatchingWifi(true) end
    paint()
  end

  shellTrunc = shell and shell.text and shell.text.truncate or nil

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
    for _, sec in ipairs(SECTIONS) do
      local meta = sidebarMeta(shell, sec.id)
      local label = (meta and meta ~= "") and (sec.label .. " · " .. meta) or sec.label
      rail:button(label, {
        width = RAIL_W,
        height = 38,
        variant = activeTab == sec.id and "active" or "ghost",
        alignLeft = true,
        onClick = function() switchTab(sec.id) end,
      })
    end

    -- Push Power & Settings buttons to bottom of sidebar
    local usedH = #SECTIONS * 38 + (#SECTIONS - 1) * 6
    local bottomH = 1 + 34 + 40 + 18
    local fillGap = math.max(8, INNER_H - usedH - bottomH)
    rail:spacer(fillGap)
    rail:separator()
    if shell.desktop then
      rail:button("Edit desktop", {
        width = RAIL_W, height = 34, variant = "secondary",
        onClick = function() shell.desktop.edit() end,
      })
    end

    local footBtnW = math.floor((RAIL_W - 8) / 2)
    local footRow = rail:row({ gap = 8, width = RAIL_W, height = 34 })
    footRow:button("Power", {
      width = footBtnW,
      height = 34,
      variant = "danger",
      alignLeft = false,
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.toggle then shell.panel.toggle("power") end
      end,
    })
    footRow:button("Settings", {
      width = footBtnW,
      height = 34,
      variant = "secondary",
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.toggle then shell.panel.toggle("settings") end
      end,
    })

    mainRow:separator({ vertical = true, height = INNER_H })

    -- Right content pane
    local pane = mainRow:column({ gap = 8, width = PANE_W, height = INNER_H })
    local head = pane:split(HEADER_H, 8)
    head.left:text(sectionTitle(activeTab), { role = "heading" })
    head.right:button("", {
      icon = "svg:close",
      width = 32, height = 32,
      variant = "ghost",
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.close then shell.panel.close() end
      end,
    })
    pane:separator()

    if activeTab == "main" then
      paintMain(pane, shell)
    elseif activeTab == "bluetooth" then
      paintBluetooth(pane, shell)
    elseif activeTab == "wifi" then
      paintWifi(pane, shell)
    elseif activeTab == "notifications" then
      paintNotifications(pane, shell)
    elseif activeTab == "brightness" then
      paintBrightness(pane, shell)
    elseif activeTab == "volume" then
      paintVolume(pane, shell)
    end

    if view.relayout then view:relayout() end
  end

  -- Subscribe to live service updates (skip initial synchronous callback so we paint once)
  local ready = false
  local function onUpdate()
    if not ready or closed then return end
    paint()
  end

  local services = {
    shell.bluetooth, shell.network, shell.notifications,
    shell.brightness, shell.audio, shell.idle, shell.nightlight, shell.battery,
  }
  for _, svc in ipairs(services) do
    if svc and svc.subscribe then
      local ok, unsub = pcall(svc.subscribe, onUpdate)
      if ok and type(unsub) == "function" then
        unsubs[#unsubs + 1] = unsub
      end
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
      local ink = cpu and colors.active or colors.sec_fg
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
      w:setContent(w:icon(w.opts.label or w.shell.icons.sliders))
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
