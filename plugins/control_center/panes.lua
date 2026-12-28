-- Device and system tab panes for Control Center.
local colors = require("colors")
local Shared = require("./shared")

local truncate, safeGet, maxVolumePct = Shared.truncate, Shared.safeGet, Shared.maxVolumePct
local PANE_W, BODY_H = Shared.PANE_W, Shared.BODY_H

local function paintBluetooth(pane, shell, hint)
  local bt = shell.bluetooth or {}
  local st = safeGet(bt)
  if st.available == false then
    pane:text("Bluetooth adapter unavailable.", { role = "caption", color = colors.fg_muted })
    return
  end

  local topRow = pane:split(36, 8)
  topRow.left:button(st.powered and "Bluetooth · On" or "Bluetooth · Off", {
    width = 148, height = 36,
    variant = st.powered and "primary" or "secondary",
    alignLeft = false,
    onClick = function()
      if bt.setPowered then bt.setPowered(not st.powered) end
    end,
  })
  topRow.right:button(st.discovering and "Stop scan" or "Scan", {
    width = 104, height = 36,
    variant = st.discovering and "primary" or "secondary",
    enabled = st.powered == true,
    onClick = function()
      if bt.setDiscovering then bt.setDiscovering(not st.discovering) end
    end,
  })
  topRow.right:button("", {
    icon = "svg:refresh", actionLabel = "Refresh Bluetooth devices", hint = hint,
    width = 36, height = 36, enabled = bt.refresh ~= nil,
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
    width = 132, height = 36,
    variant = wifiOn and "primary" or "secondary",
    alignLeft = false,
    onClick = function()
      if net.setWifiEnabled then net.setWifiEnabled(not wifiOn) end
    end,
  })
  topRow.right:button("Scan", {
    width = 96, height = 36,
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
      local dHead = pane:split(36, 8)
      local dHeadText = dHead.left:text(string.format("%s (%d%%)", title, pct), {
        role = "body",
        height = 36,
        clamp = PANE_W - 120,
        clampHeight = 36,
      })
      dHead.right:button("Dim 20%", {
        width = 102, height = 36,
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
        width = 102, height = 36,
        variant = "secondary",
        onClick = function() bri.cycleKeyboard() end,
      })
    end
  end

  if bri.rescan then
    pane:spacer(4)
    local rRow = pane:split(36, 8)
    rRow.left:text("Display list", { role = "caption", color = colors.fg_muted })
    rRow.right:button("", {
      icon = "svg:refresh", actionLabel = "Rescan displays", hint = hint,
      width = 36, height = 36,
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
  local outHead = pane:split(36, 8)
  local outHeadText = outHead.left:text(string.format("Output (%d%%)", math.floor((sink.percent or 0) + 0.5)), {
    role = "body",
  })
  outHead.right:button("", {
    icon = sink.muted and "svg:volume_off" or "svg:volume_high", actionId = "output_mute",
    actionLabel = sink.muted and "Unmute output" or "Mute output", hint = hint,
    width = 36, height = 36, enabled = audio.toggleMute ~= nil and (st.sink ~= nil),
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
  local inHead = pane:split(36, 8)
  local inHeadText = inHead.left:text(string.format("Microphone (%d%%)", math.floor((src.percent or 0) + 0.5)), {
    role = "body",
  })
  inHead.right:button("", {
    icon = src.muted and "svg:mic_off" or "svg:mic", actionId = "microphone_mute",
    actionLabel = src.muted and "Unmute microphone" or "Mute microphone", hint = hint,
    width = 36, height = 36, enabled = audio.toggleMute ~= nil and (st.source ~= nil),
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


return {
  paintBluetooth = paintBluetooth,
  paintWifi = paintWifi,
  paintNotifications = paintNotifications,
  paintBrightness = paintBrightness,
  paintVolume = paintVolume,
}
