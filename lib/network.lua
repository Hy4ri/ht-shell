-- Network state service for ht-shell.
-- Event-driven via NetworkManager on the system D-Bus (attached to backend:add_fd)
-- with pure-Lua /proc + /sys fallback and zero-fork /proc/net/dev rate sampling.
local dbus = require("lib.dbus")
local util = require("lib.util")

local M = {}

local NM_BUS   = "org.freedesktop.NetworkManager"
local NM_PATH  = "/org/freedesktop/NetworkManager"
local NM_IFACE = "org.freedesktop.NetworkManager"
local NM_DEV   = "org.freedesktop.NetworkManager.Device"
local NM_WIFI  = "org.freedesktop.NetworkManager.Device.Wireless"
local NM_AP    = "org.freedesktop.NetworkManager.AccessPoint"
local NM_AC    = "org.freedesktop.NetworkManager.Connection.Active"
local NM_IP4   = "org.freedesktop.NetworkManager.IP4Config"
local NM_SET   = "org.freedesktop.NetworkManager.Settings"
local NM_CONN  = "org.freedesktop.NetworkManager.Settings.Connection"
local PROPS_IF = "org.freedesktop.DBus.Properties"

local SYSTEM_BUS_ADDR = "unix:path=/run/dbus/system_bus_socket"

local DEV_TYPES = {
  [1]  = "ethernet",
  [2]  = "wifi",
  [5]  = "bluetooth",
  [14] = "generic",
  [16] = "tun",
  [29] = "wireguard",
  [32] = "loopback",
}

local function devStateName(code)
  if code == 100 then return "connected"
  elseif code == 110 then return "disconnecting"
  elseif code >= 40 and code < 100 then return "connecting"
  elseif code == 30 then return "disconnected"
  elseif code == 20 then return "unavailable"
  elseif code == 10 then return "unmanaged"
  else return "unknown" end
end

local function nmStateName(code)
  if code == 70 or code == 60 or code == 50 then return "connected"
  elseif code == 40 then return "connecting"
  elseif code == 20 or code == 30 then return "disconnected"
  elseif code == 10 then return "asleep"
  else return "unknown" end
end

local function connTypeName(t)
  if not t or t == "" then return "other" end
  if t == "802-3-ethernet" then return "ethernet" end
  if t == "802-11-wireless" then return "wifi" end
  if t == "vpn" or t == "wireguard" or t == "tun" then return "vpn" end
  return t
end

local function isNullPath(p)
  return not p or p == "" or p == "/"
end

local conn = nil
local backendRef = nil
local listeners = {}
local debounceTimer = nil
local watchApsCount = 0
local rateListeners, rateTimer = 0, nil
local includeApsOnRefresh = false
local savedSsids = {}

local prevSample = { iface = nil, rx = 0, tx = 0, ts = 0 }

local state = {
  backend = "none",
  connected = false,
  connecting = false,
  state = "disconnected",
  wifi_enabled = false,
  has_wifi = false,
  wifi_device_path = nil,
  wifi_iface = nil,
  primary = nil,
  vpn = nil,
  devices = {},
  wifi_aps = {},
  rates_available = false,
  rx_rate = 0,
  tx_rate = 0,
  rx_bytes = 0,
  tx_bytes = 0,
}

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "network listener: %s", tostring(err)) end
    end
  end
end

local function readProcNetDev()
  local f = io.open("/proc/net/dev", "r")
  if not f then return {} end
  local out = {}
  for line in f:lines() do
    local iface, rest = line:match("^%s*([^:%s]+):%s*(.+)$")
    if iface and rest then
      local nums = {}
      for n in rest:gmatch("%d+") do
        nums[#nums + 1] = tonumber(n)
      end
      if #nums >= 9 then
        out[iface] = { rx = nums[1] or 0, tx = nums[9] or 0 }
      end
    end
  end
  f:close()
  return out
end

local function readDefaultRoute()
  local f = io.open("/proc/net/route", "r")
  if not f then return nil, nil end
  local _ = f:read("*l")
  for line in f:lines() do
    local iface, dest, gw = line:match("^(%S+)%s+(%x+)%s+(%x+)")
    if iface and dest == "00000000" then
      f:close()
      local g = tonumber(gw, 16)
      local gwStr = nil
      if g and g ~= 0 then
        gwStr = string.format("%d.%d.%d.%d", g & 255, (g >> 8) & 255, (g >> 16) & 255, (g >> 24) & 255)
      end
      return iface, gwStr
    end
  end
  f:close()
  return nil, nil
end

local function readFileTrim(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s and s:gsub("%s+$", "") or nil
end

function M.sampleRates(emit)
  local devStats = readProcNetDev()
  local targetIface = state.primary and state.primary.iface or nil
  local rx, tx = 0, 0
  if targetIface and devStats[targetIface] then
    rx = devStats[targetIface].rx
    tx = devStats[targetIface].tx
  else
    targetIface = "*"
    for name, st in pairs(devStats) do
      if name ~= "lo" then
        rx = rx + st.rx
        tx = tx + st.tx
      end
    end
  end

  local now = util.monoMs()
  state.rates_available = targetIface ~= "*" and prevSample.iface == targetIface
    and prevSample.ts > 0 and now > prevSample.ts
  if prevSample.iface == targetIface and prevSample.ts > 0 and now > prevSample.ts then
    local dt = (now - prevSample.ts) / 1000
    local drx = rx - prevSample.rx
    local dtx = tx - prevSample.tx
    if drx < 0 then drx = 0 end
    if dtx < 0 then dtx = 0 end
    state.rx_rate = drx / dt
    state.tx_rate = dtx / dt
  else
    state.rx_rate = 0
    state.tx_rate = 0
  end
  state.rx_bytes = rx
  state.tx_bytes = tx
  prevSample = { iface = targetIface, rx = rx, tx = tx, ts = now }
  if emit then notify() end
  return state.rx_rate, state.tx_rate
end

function M.formatRate(bps)
  bps = tonumber(bps) or 0
  if bps < 1024 then
    return string.format("%dB/s", math.floor(bps + 0.5))
  elseif bps < 1024 * 1024 then
    local k = bps / 1024
    return k >= 100 and string.format("%dK/s", math.floor(k + 0.5)) or string.format("%.1fK/s", k)
  elseif bps < 1024 * 1024 * 1024 then
    local m = bps / (1024 * 1024)
    return m >= 100 and string.format("%dM/s", math.floor(m + 0.5)) or string.format("%.1fM/s", m)
  else
    return string.format("%.2fG/s", bps / (1024 * 1024 * 1024))
  end
end

function M.formatBytes(b)
  b = tonumber(b) or 0
  if b < 1024 then return string.format("%d B", math.floor(b))
  elseif b < 1024 * 1024 then return string.format("%.1f KB", b / 1024)
  elseif b < 1024 * 1024 * 1024 then return string.format("%.1f MB", b / (1024 * 1024))
  else return string.format("%.2f GB", b / (1024 * 1024 * 1024)) end
end

local function getAllProps(path, iface)
  if not conn then return nil end
  local res = conn:callSync(NM_BUS, path, PROPS_IF, "GetAll", "s", { iface }, 800)
  if res and res.type == dbus.MSG_METHOD_RETURN and type(res.body[1]) == "table" then
    return res.body[1]
  end
  return nil
end

local function refreshSavedSsids()
  savedSsids = {}
  if not conn then return end
  local res = conn:callSync(NM_BUS, "/org/freedesktop/NetworkManager/Settings", NM_SET, "ListConnections", "", {}, 800)
  if not res or res.type ~= dbus.MSG_METHOD_RETURN or type(res.body[1]) ~= "table" then return end
  for _, cpath in ipairs(res.body[1]) do
    local sres = conn:callSync(NM_BUS, cpath, NM_CONN, "GetSettings", "", {}, 500)
    if sres and sres.type == dbus.MSG_METHOD_RETURN and type(sres.body[1]) == "table" then
      local settings = sres.body[1]
      local w = settings["802-11-wireless"]
      if type(w) == "table" and type(w.ssid) == "string" and w.ssid ~= "" then
        savedSsids[w.ssid] = true
      end
    end
  end
end

local function readIp4Config(ip4Path)
  if isNullPath(ip4Path) then return nil, nil, nil end
  local props = getAllProps(ip4Path, NM_IP4)
  if not props then return nil, nil, nil end
  local ip, prefix
  if type(props.AddressData) == "table" and type(props.AddressData[1]) == "table" then
    ip = props.AddressData[1].address
    prefix = props.AddressData[1].prefix
  end
  local gw = (type(props.Gateway) == "string" and props.Gateway ~= "") and props.Gateway or nil
  return ip, prefix, gw
end

local function readApInfo(apPath)
  if isNullPath(apPath) then return nil end
  local props = getAllProps(apPath, NM_AP)
  if not props then return nil end
  local ssid = type(props.Ssid) == "string" and props.Ssid or ""
  local flags = tonumber(props.Flags) or 0
  local wpa = tonumber(props.WpaFlags) or 0
  local rsn = tonumber(props.RsnFlags) or 0
  local secured = ((flags & 1) ~= 0) or (wpa ~= 0) or (rsn ~= 0)
  return {
    ap_path = apPath,
    ssid = ssid,
    signal = tonumber(props.Strength) or 0,
    secured = secured,
    saved = savedSsids[ssid] == true,
    freq = tonumber(props.Frequency) or 0,
  }
end

local function refreshSysfs()
  local defIface, defGw = readDefaultRoute()
  local devStats = readProcNetDev()
  local devices = {}
  local primary = nil
  local vpn = nil

  for iface in pairs(devStats) do
    if iface ~= "lo" then
      local oper = readFileTrim("/sys/class/net/" .. iface .. "/operstate") or "unknown"
      local wf = io.open("/sys/class/net/" .. iface .. "/phy80211/name", "r")
      local isWifi = wf ~= nil
      if wf then wf:close() end
      local dtype = isWifi and "wifi" or ((iface:match("^tailscale") or iface:match("^wg") or iface:match("^tun")) and "vpn" or "ethernet")
      local isUp = (oper == "up") or (iface == defIface)
      local d = {
        iface = iface,
        type = dtype,
        state = isUp and "connected" or "disconnected",
        state_code = isUp and 100 or 30,
        name = iface,
        gateway = (iface == defIface) and defGw or nil,
      }
      devices[#devices + 1] = d
      if iface == defIface then primary = d end
      if dtype == "vpn" and (oper == "up" or oper == "unknown") and not vpn then vpn = d end
    end
  end
  table.sort(devices, function(a, b) return a.iface < b.iface end)

  state.backend = "sysfs"
  state.connected = primary ~= nil
  state.connecting = false
  state.state = primary and "connected" or "disconnected"
  state.wifi_enabled = false
  state.has_wifi = false
  state.wifi_device_path = nil
  state.wifi_iface = nil
  state.primary = primary
  state.vpn = vpn
  state.devices = devices
  state.wifi_aps = {}
  M.sampleRates(false)
end

local function refreshNM(includeAps)
  local nmProps = getAllProps(NM_PATH, NM_IFACE)
  if not nmProps then
    refreshSysfs()
    return
  end

  local nmState = tonumber(nmProps.State) or 0
  local primaryConnPath = nmProps.PrimaryConnection
  local primaryConnType = connTypeName(nmProps.PrimaryConnectionType)
  local wifiEnabled = nmProps.WirelessEnabled == true

  local activeConns = {}
  if type(nmProps.ActiveConnections) == "table" then
    for _, acPath in ipairs(nmProps.ActiveConnections) do
      if not isNullPath(acPath) then
        local acProps = getAllProps(acPath, NM_AC)
        if acProps then
          activeConns[acPath] = {
            id = acProps.Id or "",
            type = connTypeName(acProps.Type),
            state = tonumber(acProps.State) or 0,
            default = acProps.Default == true,
          }
        end
      end
    end
  end

  local devices = {}
  local primary = nil
  local vpn = nil
  local wifiDevPath = nil
  local wifiIface = nil
  local wifiActiveAp = nil
  local wifiApPaths = nil

  if type(nmProps.Devices) == "table" then
    for _, devPath in ipairs(nmProps.Devices) do
      local dp = getAllProps(devPath, NM_DEV)
      if dp then
        local iface = dp.Interface or ""
        local dtype = DEV_TYPES[tonumber(dp.DeviceType) or 0] or "other"
        if iface ~= "lo" and dtype ~= "loopback" then
          local scode = tonumber(dp.State) or 0
          local acPath = dp.ActiveConnection
          local ac = (not isNullPath(acPath)) and activeConns[acPath] or nil
          local ip4, prefix, gw = nil, nil, nil
          if scode == 100 then
            ip4, prefix, gw = readIp4Config(dp.Ip4Config)
          end

          local ssid, signal = nil, nil
          if dtype == "wifi" then
            wifiDevPath = devPath
            wifiIface = iface
            local wp = getAllProps(devPath, NM_WIFI)
            if wp then
              wifiActiveAp = wp.ActiveAccessPoint
              if includeAps and wifiEnabled then
                wifiApPaths = wp.AccessPoints
              end
              if scode == 100 and not isNullPath(wifiActiveAp) then
                local ap = readApInfo(wifiActiveAp)
                if ap then
                  ssid = ap.ssid
                  signal = ap.signal
                end
              end
            end
          end

          local isVpn = (dtype == "tun" or dtype == "wireguard") or (ac and ac.type == "vpn")
          local devEntry = {
            dev_path = devPath,
            iface = iface,
            type = isVpn and "vpn" or dtype,
            raw_type = dtype,
            state = devStateName(scode),
            state_code = scode,
            name = (ssid and ssid ~= "") and ssid or (ac and ac.id ~= "" and ac.id) or iface,
            conn_name = ac and ac.id or nil,
            active_conn_path = (not isNullPath(acPath)) and acPath or nil,
            ip4 = ip4,
            prefix = prefix,
            gateway = gw,
            ssid = ssid,
            signal = signal,
          }
          devices[#devices + 1] = devEntry

          if not isNullPath(primaryConnPath) and acPath == primaryConnPath then
            primary = devEntry
          elseif isVpn and scode == 100 and not vpn then
            vpn = devEntry
          end
        end
      end
    end
  end

  if not primary then
    for _, d in ipairs(devices) do
      if d.state_code == 100 and d.type ~= "vpn" then
        primary = d
        break
      end
    end
  end
  if not primary and vpn then
    primary = vpn
  end

  local typeRank = { ethernet = 1, wifi = 2, vpn = 3, tun = 3, wireguard = 3 }
  table.sort(devices, function(a, b)
    if a == primary then return true end
    if b == primary then return false end
    local ra, rb = typeRank[a.type] or 9, typeRank[b.type] or 9
    if ra ~= rb then return ra < rb end
    return a.iface < b.iface
  end)

  local aps = {}
  if includeAps and wifiEnabled and type(wifiApPaths) == "table" then
    local bySsid = {}
    for _, apPath in ipairs(wifiApPaths) do
      local info = readApInfo(apPath)
      if info and info.ssid ~= "" then
        info.active = (apPath == wifiActiveAp)
        local cur = bySsid[info.ssid]
        if not cur or info.active or (not cur.active and info.signal > cur.signal) then
          bySsid[info.ssid] = info
        end
      end
    end
    for _, info in pairs(bySsid) do
      aps[#aps + 1] = info
    end
    table.sort(aps, function(a, b)
      if a.active ~= b.active then return a.active end
      if a.signal ~= b.signal then return a.signal > b.signal end
      return a.ssid:lower() < b.ssid:lower()
    end)
  elseif not wifiEnabled then
    aps = {}
  else
    aps = state.wifi_aps
  end

  local stName = nmStateName(nmState)
  if stName == "unknown" and primary and primary.state == "connected" then
    stName = "connected"
  end

  state.backend = "nm"
  state.connected = (stName == "connected") or (primary ~= nil and primary.state_code == 100)
  state.connecting = (stName == "connecting")
  state.state = state.connected and "connected" or (state.connecting and "connecting" or "disconnected")
  state.primary_type = primary and primary.type or primaryConnType
  state.wifi_enabled = wifiEnabled
  state.has_wifi = wifiDevPath ~= nil
  state.wifi_device_path = wifiDevPath
  state.wifi_iface = wifiIface
  state.primary = primary
  state.vpn = (vpn and vpn ~= primary) and vpn or nil
  state.devices = devices
  state.wifi_aps = aps
  M.sampleRates(false)
end

function M.refresh(includeAps)
  local wantAps = (includeAps == true) or (watchApsCount > 0)
  if conn then
    local ok, err = pcall(refreshNM, wantAps)
    if not ok then
      util.log("error", "network NM refresh: %s", tostring(err))
      pcall(refreshSysfs)
    end
  else
    pcall(refreshSysfs)
  end
  notify()
  return state
end

function M.setWatchAps(enabled)
  if enabled then
    watchApsCount = watchApsCount + 1
    pcall(refreshSavedSsids)
  else
    watchApsCount = math.max(0, watchApsCount - 1)
  end
end

local function scheduleRefresh(includeAps)
  if includeAps or watchApsCount > 0 then includeApsOnRefresh = true end
  if debounceTimer then return end
  if not backendRef then
    M.refresh(includeApsOnRefresh)
    includeApsOnRefresh = false
    return
  end
  debounceTimer = backendRef:add_timer(100, function()
    debounceTimer = nil
    local wantAps = includeApsOnRefresh
    includeApsOnRefresh = false
    M.refresh(wantAps)
  end)
end

local function onBusMessage(msg)
  if msg.type ~= dbus.MSG_SIGNAL then return end
  local iface = msg.interface
  local member = msg.member
  if iface == NM_IFACE or iface == NM_DEV or iface == NM_WIFI or iface == NM_AC then
    scheduleRefresh(watchApsCount > 0)
  elseif iface == PROPS_IF and member == "PropertiesChanged" then
    local changedIface = msg.body[1]
    if changedIface == NM_IFACE or changedIface == NM_DEV or changedIface == NM_WIFI or changedIface == NM_AC then
      scheduleRefresh(watchApsCount > 0 or changedIface == NM_WIFI)
    end
  end
end

function M.setWifiEnabled(enabled)
  local val = enabled and true or false
  local ok = false
  if conn then
    local res = conn:callSync(NM_BUS, NM_PATH, PROPS_IF, "Set", "ssv", {
      NM_IFACE,
      "WirelessEnabled",
      dbus.variant("b", val),
    }, 1500)
    ok = res ~= nil and res.type == dbus.MSG_METHOD_RETURN
  end
  if not ok then
    util.spawn("nmcli radio wifi " .. (val and "on" or "off"))
  end
  -- Immediately reflect the change in state & listeners, then follow up as hardware settles.
  M.refresh(true)
  if backendRef then
    if val then
      backendRef:add_timer(900, function()
        M.refresh(true)
        M.requestScan()
      end)
      backendRef:add_timer(2500, function() M.refresh(true) end)
      backendRef:add_timer(4500, function() M.refresh(true) end)
    else
      backendRef:add_timer(400, function() M.refresh(true) end)
    end
  end
  return true
end

function M.requestScan()
  if conn and state.wifi_device_path and state.wifi_enabled then
    conn:call(NM_BUS, state.wifi_device_path, NM_WIFI, "RequestScan", "a{sv}", { {} }, function()
      if backendRef then
        backendRef:add_timer(1200, function() M.refresh(true) end)
        backendRef:add_timer(3000, function() M.refresh(true) end)
      end
    end)
    return true
  end
  return false
end

function M.disconnectDevice(devPath, iface)
  if conn and devPath and not isNullPath(devPath) then
    conn:call(NM_BUS, devPath, NM_DEV, "Disconnect", "", {}, function()
      M.refresh(true)
    end)
  elseif iface and iface ~= "" then
    util.spawn("nmcli dev disconnect " .. util.shellQuote(iface))
  else
    return false
  end
  if backendRef then
    backendRef:add_timer(600, function() M.refresh(true) end)
    backendRef:add_timer(1800, function() M.refresh(true) end)
  end
  return true
end

function M.connectDevice(iface)
  if not iface or iface == "" then return false end
  util.spawn("nmcli dev connect " .. util.shellQuote(iface))
  if backendRef then
    backendRef:add_timer(800, function() M.refresh(true) end)
    backendRef:add_timer(2200, function() M.refresh(true) end)
  end
  return true
end

function M.connectWifi(ssid, password)
  if not ssid or ssid == "" then return false end
  local cmd = "nmcli dev wifi connect " .. util.shellQuote(ssid)
  if password and password ~= "" then
    cmd = cmd .. " password " .. util.shellQuote(password)
  end
  util.spawn(cmd)
  if backendRef then
    backendRef:add_timer(1200, function()
      pcall(refreshSavedSsids)
      M.refresh(true)
    end)
    backendRef:add_timer(3000, function() M.refresh(true) end)
    backendRef:add_timer(5500, function() M.refresh(true) end)
  end
  return true
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "network initial notify: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        break
      end
    end
  end
end

local function scheduleRates()
  if not backendRef or rateListeners == 0 then return end
  rateTimer = backendRef:add_timer(1000, function()
    rateTimer = nil
    M.sampleRates(true)
    if not rateTimer then scheduleRates() end
  end)
end

function M.subscribeRates(fn)
  rateListeners = rateListeners + 1
  if rateListeners == 1 then
    M.sampleRates(false)
    scheduleRates()
  end
  local stop = M.subscribe(fn)
  return function()
    if not stop then return end
    stop()
    stop = nil
    rateListeners = rateListeners - 1
    if rateListeners == 0 and rateTimer then
      rateTimer:cancel()
      rateTimer = nil
    end
  end
end

function M.init(backend)
  backendRef = backend
  if not rateTimer then scheduleRates() end
  local c, err = dbus.connect(SYSTEM_BUS_ADDR)
  if not c then
    util.log("warn", "network: system D-Bus unavailable (%s), falling back to sysfs", tostring(err))
    pcall(refreshSysfs)
    return
  end
  conn = c

  conn:callSync(
    "org.freedesktop.DBus",
    "/org/freedesktop/DBus",
    "org.freedesktop.DBus",
    "AddMatch",
    "s",
    { "type='signal',sender='org.freedesktop.NetworkManager'" },
    1000
  )

  conn:attach(backend, onBusMessage)
  M.refresh(false)
end

return M
