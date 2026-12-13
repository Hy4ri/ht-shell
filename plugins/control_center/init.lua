-- Control Center plugin: single icon bar button opening a sidebar panel
-- with Main overview (date/time + quick toggles), Bluetooth, Wi-Fi,
-- Notifications, Brightness, Volume Center, and quick Power / Settings buttons.
local colors = require("colors")
local Shortcuts = require("./shortcuts")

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

local function maxVolumePct(audio)
  local m = audio and audio.maxVolume and audio.maxVolume()
  if type(m) ~= "number" or m <= 0 then return 150 end
  if m <= 5 then return math.floor(m * 100 + 0.5) end
  return math.floor(m + 0.5)
end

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
    return "—"
  elseif id == "volume" then
    local st = safeGet(shell.audio)
    local sink = st.sink
    if not sink then return "—" end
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

local function onOff(on)
  return on and "On" or "Off"
end

local function toggleTile(method, subtitle, active, ...)
  local args = table.pack(...)
  return subtitle, active and "primary" or "secondary",
    method and function() method(table.unpack(args, 1, args.n)) end
end

local function audioTile(audio, device, target)
  if not device or not audio.toggleMute then return end
  return device.muted and "Muted" or "On", device.muted and "danger" or "secondary",
    function() audio.toggleMute(target) end
end

local TILES = {
  wifi = function(shell)
    local net = shell.network or {}
    local st = safeGet(net)
    if st.has_wifi == false then return end
    local on = st.wifi_enabled == true
    local ssid = on and st.connected and st.primary and st.primary.ssid
    return toggleTile(net.setWifiEnabled, ssid and truncate(ssid, 12) or onOff(on), on, not on)
  end,
  bluetooth = function(shell)
    local bt = shell.bluetooth or {}
    local st = safeGet(bt)
    if st.available == false then return end
    local on = st.powered == true
    local count = #(st.connected or {})
    return toggleTile(bt.setPowered, on and count > 0 and (count .. " linked") or onOff(on), on, not on)
  end,
  keep_awake = function(shell)
    local idle = shell.idle or {}
    local st = safeGet(idle)
    local on = st.enabled == true
    local remaining = on and idle.formatRemaining and st.remaining and idle.formatRemaining(st.remaining)
    return toggleTile(idle.toggle, remaining or (on and "Awake" or "Auto"), on)
  end,
  night_light = function(shell)
    local nl = shell.nightlight or {}
    local st = safeGet(nl)
    local on = st.enabled == true
    return toggleTile(nl.toggle, on and st.temp and (st.temp .. "K") or onOff(on), on)
  end,
  dnd = function(shell)
    local notes = shell.notifications or {}
    local on = safeGet(notes).dnd == true
    return toggleTile(notes.toggleDnd, onOff(on), on)
  end,
  sound = function(shell, _, audioState)
    return audioTile(shell.audio or {}, audioState.sink, "@DEFAULT_AUDIO_SINK@")
  end,
  microphone = function(shell, _, audioState)
    return audioTile(shell.audio or {}, audioState.source, "@DEFAULT_AUDIO_SOURCE@")
  end,
  dim_display = function(shell, port)
    local bri = shell.brightness or {}
    local display = bri.controlDisplay and bri.controlDisplay(port)
    if not display or not bri.applyToggleDim then return end
    local percent = math.floor((display.percent or 0) + 0.5)
    return toggleTile(bri.applyToggleDim, percent .. "%", false, 20, port)
  end,
  keyboard_backlight = function(shell)
    local bri = shell.brightness or {}
    local keyboard = safeGet(bri).keyboard
    if not keyboard or not bri.cycleKeyboard then return end
    return toggleTile(bri.cycleKeyboard, ("%d/%d"):format(keyboard.current, keyboard.max), keyboard.current > 0)
  end,
}

local TILE_ICONS = {
  wifi = "wifi", bluetooth = "bluetooth", keep_awake = "awake", night_light = "moon",
  dnd = "bell", sound = "volume_high", microphone = "mic",
  dim_display = "brightness_low", keyboard_backlight = "keyboard",
  power_profiles = "scales", media = "music", clipboard = "clipboard",
}

local PANEL_TILES = { media = true, clipboard = true }

local function powerProfileTile(service)
  local st = safeGet(service)
  if not st.active then return st.loading and "Loading…" or "N/A" end
  local label, icon = service.describe(st.active)
  local profiles = st.profiles or {}
  if not st.pending and service.setProfile and #profiles > 1 then
    for i, id in ipairs(profiles) do
      if id == st.active then
        local nextProfile = profiles[i % #profiles + 1]
        return label, icon, function() service.setProfile(nextProfile) end
      end
    end
  end
  return label, icon
end

local function paintTiles(pane, shell, port, ids, audioState, openShortcutPanel, hint)
  if #ids == 0 then
    pane:text("No shortcuts added.", { role = "caption", color = colors.fg_muted })
    return
  end
  local width = math.floor((PANE_W - 10) / 2)
  local row
  for i, id in ipairs(ids) do
    if i % 2 == 1 then row = pane:row({ gap = 10, width = PANE_W, height = 40 }) end
    local label = Shortcuts.labels[id]
    local subtitle, variant, invoke
    local icon = TILE_ICONS[id]
    if id == "power_profiles" then
      label = "Profile"
      subtitle, icon, invoke = powerProfileTile(shell.power_profiles)
      icon = icon or TILE_ICONS[id]
    elseif PANEL_TILES[id] then
      invoke = openShortcutPanel(id)
    else
      subtitle, variant, invoke = TILES[id](shell, port, audioState)
    end
    local suffix = (invoke or id == "power_profiles") and subtitle or (not invoke and "N/A")
    local actionLabel = suffix and (label .. " · " .. suffix) or label
    if id == "wifi" and subtitle == "Off" then icon = "wifi_off"
    elseif id == "bluetooth" and subtitle == "Off" then icon = "bluetooth_off"
    elseif id == "night_light" and subtitle == "Off" then icon = "moon_off"
    elseif id == "dnd" and subtitle == "On" then icon = "bell_off"
    elseif id == "sound" and subtitle == "Muted" then icon = "volume_off"
    elseif id == "microphone" and subtitle == "Muted" then icon = "mic_off" end
    row:button(invoke and (subtitle or label) or actionLabel, {
      width = width, height = 38, variant = invoke and variant or "secondary",
      icon = "svg:" .. icon, actionLabel = actionLabel, actionId = id, hint = hint,
      alignLeft = true, enabled = invoke ~= nil, onClick = invoke,
    })
  end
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

local TIMER_PRESETS = {
  { "1m", 60 }, { "5m", 300 }, { "10m", 600 }, { "15m", 900 },
  { "25m", 1500 }, { "45m", 2700 }, { "1h", 3600 },
}

local function timerMetaLine(shell, t)
  if t.status == "done" then return "Finished · was " .. t.total_label end
  if t.status == "paused" then return "Paused · of " .. t.total_label .. " total" end
  local ends = ""
  if shell.text and shell.text.clock and t.ends_at_wall then
    ends = shell.text.clock(nil, nil, false, t.ends_at_wall)
  end
  return (ends ~= "" and ("Ends " .. ends) or "Running")
    .. " · of " .. t.total_label .. " total"
end

-- The form inputs live outside the bound list so the per-second tick never
-- rebuilds them; openPanel skips full repaints while this tab is active.
local function paintTimer(pane, shell, hint, form)
  local timer = shell.timer
  if not timer or not timer.start then
    pane:text("Timer service unavailable.", { role = "caption", color = colors.fg_muted })
    return
  end
  local function parsePart(txt)
    local s = tostring(txt or ""):match("^%s*(.-)%s*$") or ""
    if s == "" then return 0 end
    local n = tonumber(s)
    if n == nil or n < 0 or n ~= math.floor(n) then return nil end
    return n
  end
  local function startCustom()
    local h, m, s = parsePart(form.h), parsePart(form.m), parsePart(form.s)
    if not h or not m or not s then
      form.error = "Enter hours, minutes and seconds as whole numbers."
      if timer.refresh then timer.refresh() end
      return
    end
    form.error = nil
    local snap, err = timer.start(form.name, h * 3600 + m * 60 + s)
    if not snap then
      form.error = err or "Could not start the timer."
      if timer.refresh then timer.refresh() end
    end
  end

  pane:text("NEW TIMER", { role = "caption", color = colors.fg_secondary, clamp = PANE_W })
  pane:input({
    width = PANE_W, height = 34, value = form.name,
    placeholder = "Timer name (optional)",
    onChange = function(txt) form.name = txt or "" end,
    onSubmit = function(txt) form.name = txt or ""; startCustom() end,
  })

  local presets = pane:row(6)
  local presetW = math.floor((PANE_W - 6 * 6) / 7)
  for _, preset in ipairs(TIMER_PRESETS) do
    local secs = preset[2]
    presets:button(preset[1], {
      width = presetW, height = 32, variant = "secondary", font_pt = 11,
      onClick = function()
        form.error = nil
        local snap, err = timer.start(form.name, secs)
        if not snap then
          form.error = err
          if timer.refresh then timer.refresh() end
        end
      end,
    })
  end

  local custom = pane:row(8)
  local function partInput(key, placeholder)
    custom:input({
      width = 76, height = 34, value = form[key], placeholder = placeholder,
      onChange = function(txt) form[key] = txt or "" end,
      onSubmit = function(txt) form[key] = txt or ""; startCustom() end,
    })
  end
  partInput("h", "0h")
  partInput("m", "25m")
  partInput("s", "0s")
  custom:button("Start custom", {
    width = 150, height = 34, variant = "primary", font_pt = 12, onClick = startCustom,
  })

  pane:separator()

  local nameW = PANE_W - 160
  local list = pane:scroll({ width = PANE_W, height = BODY_H - 154, gap = 10, nav = true })
  local inner = list:column({ gap = 10, width = PANE_W })
  -- Anti-flicker: the service emits every second while a timer runs, so
  -- rebuild only when the list shape changes and otherwise update the
  -- countdown/meta/progress handles in place (see plugins/timer).
  -- Subscribe on `list`, clear only `inner`: clearing the subscribing
  -- view kills its own subscription and freezes the list (see timer).
  local paintedShape, handles
  local renderList
  local function listShape(st)
    local parts = { form.error or "", st.count, st.done }
    for _, t in ipairs(st.timers) do parts[#parts + 1] = t.id .. ":" .. t.status end
    return table.concat(parts, "|")
  end
  local function rebuildList(v, st)
    handles = {}
    if form.error then
      v:text(form.error, { role = "caption", color = colors.error, clamp = PANE_W })
    end
    if st.count == 0 then
      v:text("No timers yet. Pick a preset above.", {
        role = "caption", color = colors.fg_muted, clamp = PANE_W,
      })
      return
    end
    local head = v:split(24, 8)
    local label = st.count == 1 and "1 TIMER" or (st.count .. " TIMERS")
    head.left:text(label, { role = "caption", color = colors.fg_secondary, clamp = PANE_W - 140 })
    if st.done > 0 then
      head.right:button("Clear finished", {
        width = 128, height = 28, variant = "ghost", font_pt = 11, hint = hint,
        onClick = function() timer.clearFinished() end,
      })
    end
    for i, t in ipairs(st.timers) do
      if i > 1 then v:spacer(4) end
      local block = v:column({ gap = 4, width = PANE_W })
      local title = block:row(8)
      title:text(t.name, {
        width = nameW, clamp = nameW, font_pt = 13,
        color = t.status == "done" and colors.warning or colors.fg,
      })
      local remaining = title:text(t.status == "done" and "Done" or t.remaining_label, {
        width = PANE_W - nameW - 8, center = true, font_pt = 20,
        color = t.status == "done" and colors.warning
          or (t.status == "paused" and colors.fg_secondary or colors.fg),
      })
      local bar = block:progress({ value = t.progress, fraction = true, height = 6 })
      local meta = block:text(timerMetaLine(shell, t), {
        role = "caption", color = colors.fg_muted, clamp = PANE_W,
      })
      handles[t.id] = { remaining = remaining, meta = meta, progress = bar }
      local row = block:row(6)
      if t.status == "done" then
        row:button("Restart", {
          width = 92, height = 32, variant = "primary", hint = hint,
          onClick = function() timer.restart(t.id) end,
        })
        row:button("+1m", {
          width = 60, height = 32, variant = "secondary", hint = hint, font_pt = 12,
          onClick = function() timer.extend(t.id, 60) end,
        })
        row:button("Dismiss", {
          width = 92, height = 32, variant = "secondary", hint = hint,
          onClick = function() timer.dismiss(t.id) end,
        })
      else
        row:button(t.status == "running" and "Pause" or "Resume", {
          width = 88, height = 32, hint = hint,
          variant = t.status == "paused" and "primary" or "secondary",
          onClick = function() timer.toggle(t.id) end,
        })
        row:button("+1m", {
          width = 60, height = 32, variant = "secondary", hint = hint, font_pt = 12,
          onClick = function() timer.extend(t.id, 60) end,
        })
        row:button("+5m", {
          width = 60, height = 32, variant = "secondary", hint = hint, font_pt = 12,
          onClick = function() timer.extend(t.id, 300) end,
        })
        row:button("Restart", {
          width = 84, height = 32, variant = "ghost", hint = hint,
          onClick = function() timer.restart(t.id) end,
        })
        row:button("Cancel", {
          width = 80, height = 32, variant = "danger", hint = hint,
          onClick = function() timer.cancel(t.id) end,
        })
      end
    end
  end
  renderList = function(st)
    local shape = listShape(st)
    if shape ~= paintedShape then
      if inner:clear(function() renderList(timer.get()) end) == false then return end
      paintedShape = shape
      rebuildList(inner, st)
    else
      for _, t in ipairs(st.timers) do
        local h = handles and handles[t.id]
        if h then
          h.remaining:set(t.status == "done" and "Done" or t.remaining_label)
          h.meta:set(timerMetaLine(shell, t))
          h.progress:set(t.progress)
        end
      end
    end
  end
  list:subscribe(timer, renderList)
end

local function paintBluetooth(pane, shell, hint)
  local bt = shell.bluetooth or {}
  local st = safeGet(bt)
  if st.available == false then
    pane:text("Bluetooth adapter unavailable.", { role = "caption", color = colors.fg_muted })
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
  topRow.right:button("", {
    icon = "svg:refresh", actionLabel = "Refresh Bluetooth devices", hint = hint,
    width = 44, height = 34, enabled = bt.refresh ~= nil,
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
      role = "caption", color = colors.fg_muted,
    })
    return
  end

  pane:text(string.format("Devices (%d)", #devices), { role = "caption", color = colors.fg_muted })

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
    connRow.left:text(info, { role = "caption", color = colors.fg_secondary, clamp = PANE_W - 140 })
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
      role = "caption", color = colors.fg_muted,
    })
    return
  end

  local aps = st.access_points or st.aps or {}
  if #aps == 0 then
    pane:text("No Wi-Fi networks found. Click Scan to refresh.", {
      role = "caption", color = colors.fg_muted,
    })
    return
  end

  pane:text(string.format("Available networks (%d)", #aps), { role = "caption", color = colors.fg_muted })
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

local function paintNotifications(pane, shell, hint)
  local notes = shell.notifications or {}
  local st = safeGet(notes)
  local items = st.items or {}
  local hasItems = #items > 0
  local hasUnread = (st.unread or 0) > 0
  for _, item in ipairs(items) do if item.unread then hasUnread = true; break end end

  local topRow = pane:split(36, 8)
  topRow.left:button("", {
    icon = st.dnd and "svg:bell_off" or "svg:bell", actionId = "dnd",
    actionLabel = st.dnd and "Turn off Do Not Disturb" or "Turn on Do Not Disturb", hint = hint,
    width = 44, height = 34, enabled = notes.toggleDnd ~= nil,
    variant = st.dnd and "primary" or "secondary",
    alignLeft = false,
    onClick = function()
      if notes.toggleDnd then notes.toggleDnd() end
    end,
  })
  topRow.right:button("", {
    icon = "svg:mark_read", actionLabel = "Mark all as read", hint = hint,
    width = 44, height = 34,
    variant = "secondary",
    enabled = hasUnread and notes.markAllRead ~= nil,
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
    pane:text("No notifications.", { role = "caption", color = colors.fg_muted })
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

local function paintBrightness(pane, shell, hint)
  local bri = shell.brightness or {}
  local st = safeGet(bri)
  local displays = (st.displays and #st.displays > 0) and st.displays
    or (st.primary and { st.primary } or {})

  if #displays == 0 then
    pane:text("No controllable displays detected.", { role = "caption", color = colors.fg_muted })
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
    rRow.left:text("Display list", { role = "caption", color = colors.fg_muted })
    rRow.right:button("", {
      icon = "svg:refresh", actionLabel = "Rescan displays", hint = hint,
      width = 44, height = 34,
      variant = "secondary",
      onClick = function() bri.rescan(true) end,
    })
  end
end

local function paintVolume(pane, shell, hint)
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
  outHead.right:button("", {
    icon = sink.muted and "svg:volume_off" or "svg:volume_high", actionId = "output_mute",
    actionLabel = sink.muted and "Unmute output" or "Mute output", hint = hint,
    width = 44, height = 34, enabled = audio.toggleMute ~= nil and (st.sink ~= nil),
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
    devRow.left:text("Output device", { role = "caption", color = colors.fg_secondary, clamp = 124 })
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
  inHead.right:button("", {
    icon = src.muted and "svg:mic_off" or "svg:mic", actionId = "microphone_mute",
    actionLabel = src.muted and "Unmute microphone" or "Mute microphone", hint = hint,
    width = 44, height = 34, enabled = audio.toggleMute ~= nil and (st.source ~= nil),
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
    micRow.left:text("Input device", { role = "caption", color = colors.fg_secondary, clamp = 124 })
    micRow.right:select(opts, {
      value = curVal,
      width = PANE_W - 134,
      onChange = function(id)
        if audio.setDefault and id then audio.setDefault(id) end
      end,
    })
  end
end

local function paintShortcutEditor(pane, draft, base, saveError, update, cancel, save)
  pane:text(("%d of %d shortcuts"):format(#draft, Shortcuts.limit), {
    role = "caption", color = colors.fg_secondary,
  })
  local selected = {}
  for _, id in ipairs(draft) do selected[id] = true end
  local function optionsFor(current)
    local options = {}
    if not current then options[1] = { value = "", label = "Add shortcut…" } end
    for _, option in ipairs(Shortcuts.options) do
      if option.value == current or not selected[option.value] then
        options[#options + 1] = option
      end
    end
    return options
  end

  -- Add uses the first free row, so the editor never needs more than six rows.
  for i, id in ipairs(draft) do
    local row = pane:split(36, 8)
    row.left:select(optionsFor(id), {
      value = id, width = PANE_W - 110, height = 34,
      onChange = function(value) update(i, value) end,
    })
    row.right:button("Remove", {
      width = 94, height = 34, variant = "secondary",
      onClick = function() update(i) end,
    })
  end
  if #draft < Shortcuts.limit then
    local row = pane:row({ width = PANE_W, height = 36 })
    row:select(optionsFor(), {
      value = "", width = PANE_W - 110, height = 34,
      onChange = function(value) if value ~= "" then update(#draft + 1, value) end end,
    })
  end

  pane:separator()
  local actions = pane:split(38, 8)
  actions.right:button("Cancel", { width = 110, height = 34, onClick = cancel })
  actions.right:button("Save", {
    width = 88, height = 34, variant = "primary",
    enabled = Shortcuts.encode(draft) ~= base, onClick = save,
  })
  if saveError then pane:text(saveError, { role = "caption", color = colors.error, clamp = PANE_W }) end
end

local function savedShortcuts(shell)
  local prefs = shell.preferences and shell.preferences()
  return prefs and prefs.saved and prefs.saved[Shortcuts.key]
end

local function decodeShortcuts(raw)
  return Shortcuts.decode(raw) or Shortcuts.decode()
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
    local railTab = activeTab == "shortcuts" and "main" or activeTab
    for _, sec in ipairs(SECTIONS) do
      if sec.id == "timer" then
        -- Full-width click target: the button spans the whole rail and the
        -- live meta text overlays its right end. Text elements do not
        -- receive mouse events, so clicks anywhere on the row (label,
        -- meta, or empty space) hit the button, while the meta keeps its
        -- own handle so per-second ticks update it in place instead of
        -- repainting the whole panel.
        local row = rail:split(38, 6)
        row.left:button(sec.label, {
          width = RAIL_W,
          height = 38,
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
          height = 38,
          variant = railTab == sec.id and "active" or "ghost",
          alignLeft = true,
          onClick = function() switchTab(sec.id) end,
        })
      end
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


    mainRow:separator({ vertical = true, height = INNER_H })

    -- Right content pane
    local pane = mainRow:column({ gap = 8, width = PANE_W, height = INNER_H })
    local head = pane:split(HEADER_H, 8)
    local hint = head.left:text(activeTab == "shortcuts" and "Edit shortcuts" or sectionTitle(activeTab), {
      role = "heading", clamp = PANE_W - 100,
    })
    local footBtnW = math.floor((RAIL_W - 8) / 2)
    local footRow = rail:row({ gap = 8, width = RAIL_W, height = 34 })
    footRow:button("", {
      icon = "svg:power", actionLabel = "Power menu", hint = hint,
      width = footBtnW,
      height = 34,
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
      height = 34,
      variant = "secondary",
      onClick = function()
        cleanup()
        if shell.panel and shell.panel.toggle then shell.panel.toggle("settings") end
      end,
    })

    if activeTab == "main" and shell.saveSettings then
      head.right:button("", {
        icon = "svg:pen", actionLabel = "Edit shortcuts", hint = hint,
        width = 44, height = 34, variant = "secondary",
        onClick = function() switchTab("shortcuts") end,
      })
    end
    head.right:button("", {
      icon = "svg:close", actionLabel = "Close Control Center", hint = hint,
      width = 40, height = 34,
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
