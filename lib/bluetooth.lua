-- Bluetooth state service for ht-shell.
-- Event-driven via BlueZ (org.bluez) on the system D-Bus, attached to backend:add_fd.
local dbus = require("lib.dbus")
local util = require("lib.util")

local M = {}

local BLUEZ_BUS     = "org.bluez"
local OBJMGR_IFACE  = "org.freedesktop.DBus.ObjectManager"
local PROPS_IFACE   = "org.freedesktop.DBus.Properties"
local ADAPTER_IFACE = "org.bluez.Adapter1"
local DEVICE_IFACE  = "org.bluez.Device1"
local BATTERY_IFACE = "org.bluez.Battery1"

local SYSTEM_BUS_ADDR = "unix:path=/run/dbus/system_bus_socket"

local ICON_KINDS = {
  ["audio-headset"]    = "Headset",
  ["audio-headphones"] = "Headphones",
  ["audio-card"]       = "Audio",
  ["audio-speakers"]   = "Speaker",
  ["input-mouse"]      = "Mouse",
  ["input-keyboard"]   = "Keyboard",
  ["input-gaming"]     = "Gamepad",
  ["input-tablet"]     = "Tablet",
  ["phone"]            = "Phone",
  ["computer"]         = "PC",
  ["camera-photo"]     = "Camera",
  ["camera-video"]     = "Camera",
  ["printer"]          = "Printer",
  ["network-wireless"] = "Network",
  ["modem"]            = "Modem",
  ["multimedia-player"] = "Media",
}

local conn = nil
local backendRef = nil
local listeners = {}
local debounceTimer = nil
local busyMap = {}

local state = {
  available = false,
  powered = false,
  discovering = false,
  discoverable = false,
  adapter = nil,
  adapters = {},
  devices = {},
  connected = {},
  paired = {},
  discovered = {},
  busy = {},
  last_error = nil,
}

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "bluetooth listener: %s", tostring(err)) end
    end
  end
end

local function isMacLike(s)
  if type(s) ~= "string" then return true end
  return s:match("^%x%x[:-]%x%x[:-]%x%x[:-]%x%x[:-]%x%x[:-]%x%x$") ~= nil
end

function M.formatKind(icon)
  if not icon or icon == "" then return "Device" end
  if ICON_KINDS[icon] then return ICON_KINDS[icon] end
  if icon:find("audio", 1, true) then return "Audio" end
  if icon:find("input", 1, true) then return "Input" end
  return "Device"
end

local function formatDbusError(msg)
  if not msg then return "D-Bus timeout" end
  local detail = msg.body and msg.body[1]
  if type(detail) == "string" and detail ~= "" then
    return detail
  end
  if type(msg.error) == "string" and msg.error ~= "" then
    return msg.error:match("[^.]+$") or msg.error
  end
  return "Bluetooth request failed"
end

local function sortDevices(a, b)
  if a.connected ~= b.connected then return a.connected end
  if a.paired ~= b.paired then return a.paired end
  if a.named ~= b.named then return a.named end
  local ra = a.rssi or -999
  local rb = b.rssi or -999
  if not a.paired and ra ~= rb then return ra > rb end
  return (a.name or ""):lower() < (b.name or ""):lower()
end

local function cloneBusy()
  local out = {}
  for k, v in pairs(busyMap) do out[k] = v end
  return out
end

function M.refresh()
  if not conn then
    state.available = false
    state.powered = false
    state.discovering = false
    state.discoverable = false
    state.adapter = nil
    state.adapters = {}
    state.devices = {}
    state.connected = {}
    state.paired = {}
    state.discovered = {}
    state.busy = cloneBusy()
    notify()
    return state
  end

  local res = conn:callSync(BLUEZ_BUS, "/", OBJMGR_IFACE, "GetManagedObjects", "", {}, 2000)
  if not res or res.type ~= dbus.MSG_METHOD_RETURN or type(res.body[1]) ~= "table" then
    state.available = false
    state.powered = false
    state.discovering = false
    state.discoverable = false
    state.adapter = nil
    state.adapters = {}
    state.devices = {}
    state.connected = {}
    state.paired = {}
    state.discovered = {}
    state.busy = cloneBusy()
    notify()
    return state
  end

  local objects = res.body[1]
  local adapters = {}
  local rawDevices = {}

  for path, ifaces in pairs(objects) do
    if type(ifaces) == "table" then
      local aProps = ifaces[ADAPTER_IFACE]
      if type(aProps) == "table" then
        adapters[#adapters + 1] = {
          path = path,
          address = aProps.Address or "",
          name = aProps.Name or path:match("[^/]+$") or "hci0",
          alias = aProps.Alias or aProps.Name or "Bluetooth",
          powered = aProps.Powered == true,
          discovering = aProps.Discovering == true,
          discoverable = aProps.Discoverable == true,
          pairable = aProps.Pairable == true,
        }
      end

      local dProps = ifaces[DEVICE_IFACE]
      if type(dProps) == "table" then
        local bProps = ifaces[BATTERY_IFACE]
        local rawName = (type(dProps.Name) == "string" and dProps.Name ~= "") and dProps.Name or nil
        local alias = (type(dProps.Alias) == "string" and dProps.Alias ~= "") and dProps.Alias or nil
        local displayName = alias or rawName or dProps.Address or "Unknown"
        local named = rawName ~= nil or (alias ~= nil and not isMacLike(alias))
        rawDevices[#rawDevices + 1] = {
          path = path,
          adapter = dProps.Adapter or "",
          address = dProps.Address or "",
          name = displayName,
          raw_name = rawName,
          named = named,
          icon = dProps.Icon or "",
          kind = M.formatKind(dProps.Icon),
          paired = dProps.Paired == true,
          bonded = dProps.Bonded == true,
          trusted = dProps.Trusted == true,
          blocked = dProps.Blocked == true,
          connected = dProps.Connected == true,
          rssi = type(dProps.RSSI) == "number" and dProps.RSSI or nil,
          battery = (type(bProps) == "table" and type(bProps.Percentage) == "number") and bProps.Percentage or nil,
        }
      end
    end
  end

  table.sort(adapters, function(a, b) return a.path < b.path end)

  -- Prefer a powered adapter if multiple exist, else first adapter.
  local primary = adapters[1]
  for _, a in ipairs(adapters) do
    if a.powered then
      primary = a
      break
    end
  end

  local devices = {}
  local connected = {}
  local paired = {}
  local discovered = {}
  for _, dev in ipairs(rawDevices) do
    if not primary or dev.adapter == "" or dev.adapter == primary.path then
      devices[#devices + 1] = dev
    end
  end
  table.sort(devices, sortDevices)

  for _, dev in ipairs(devices) do
    if dev.connected then connected[#connected + 1] = dev end
    if dev.paired then
      paired[#paired + 1] = dev
    else
      discovered[#discovered + 1] = dev
    end
  end

  state.available = primary ~= nil
  state.adapter = primary
  state.adapters = adapters
  state.powered = primary ~= nil and primary.powered or false
  state.discovering = primary ~= nil and primary.discovering or false
  state.discoverable = primary ~= nil and primary.discoverable or false
  state.devices = devices
  state.connected = connected
  state.paired = paired
  state.discovered = discovered
  state.busy = cloneBusy()

  notify()
  return state
end

local function scheduleRefresh()
  if debounceTimer then return end
  if not backendRef then
    M.refresh()
    return
  end
  debounceTimer = backendRef:add_timer(80, function()
    debounceTimer = nil
    M.refresh()
  end)
end

local function onBusMessage(msg)
  if msg.type ~= dbus.MSG_SIGNAL then return end
  local iface = msg.interface
  local member = msg.member
  if iface == OBJMGR_IFACE and (member == "InterfacesAdded" or member == "InterfacesRemoved") then
    scheduleRefresh()
  elseif iface == PROPS_IFACE and member == "PropertiesChanged" then
    local changedIface = msg.body[1]
    if changedIface == ADAPTER_IFACE or changedIface == DEVICE_IFACE or changedIface == BATTERY_IFACE then
      scheduleRefresh()
    end
  end
end

function M.setPowered(enabled, cb)
  if not conn or not state.adapter then
    if cb then cb(false, "No Bluetooth adapter") end
    return false
  end
  local val = enabled and true or false
  local path = state.adapter.path
  conn:call(BLUEZ_BUS, path, PROPS_IFACE, "Set", "ssv", {
    ADAPTER_IFACE,
    "Powered",
    dbus.variant("b", val),
  }, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    state.last_error = err
    M.refresh()
    if backendRef then
      backendRef:add_timer(400, function() M.refresh() end)
    end
    if cb then cb(ok, err) end
  end)
  return true
end

function M.setDiscoverable(enabled, cb)
  if not conn or not state.adapter then
    if cb then cb(false, "No Bluetooth adapter") end
    return false
  end
  local val = enabled and true or false
  conn:call(BLUEZ_BUS, state.adapter.path, PROPS_IFACE, "Set", "ssv", {
    ADAPTER_IFACE,
    "Discoverable",
    dbus.variant("b", val),
  }, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    state.last_error = err
    M.refresh()
    if cb then cb(ok, err) end
  end)
  return true
end

function M.setDiscovering(enabled, cb)
  if not conn or not state.adapter then
    if cb then cb(false, "No Bluetooth adapter") end
    return false
  end
  local method = enabled and "StartDiscovery" or "StopDiscovery"
  conn:call(BLUEZ_BUS, state.adapter.path, ADAPTER_IFACE, method, "", {}, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    -- Ignore benign "InProgress" or "No discovery started" errors
    if err and (err:find("InProgress", 1, true) or err:find("No discovery", 1, true)) then
      ok = true
      err = nil
    end
    state.last_error = err
    M.refresh()
    if cb then cb(ok, err) end
  end)
  return true
end

function M.connect(devPath, cb)
  if not conn or not devPath or devPath == "" then
    if cb then cb(false, "Invalid device") end
    return false
  end
  busyMap[devPath] = "connecting"
  state.busy = cloneBusy()
  notify()

  conn:call(BLUEZ_BUS, devPath, DEVICE_IFACE, "Connect", "", {}, function(msg)
    busyMap[devPath] = nil
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    state.last_error = err
    M.refresh()
    if cb then cb(ok, err) end
  end)
  return true
end

function M.disconnect(devPath, cb)
  if not conn or not devPath or devPath == "" then
    if cb then cb(false, "Invalid device") end
    return false
  end
  busyMap[devPath] = "disconnecting"
  state.busy = cloneBusy()
  notify()

  conn:call(BLUEZ_BUS, devPath, DEVICE_IFACE, "Disconnect", "", {}, function(msg)
    busyMap[devPath] = nil
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    state.last_error = err
    M.refresh()
    if cb then cb(ok, err) end
  end)
  return true
end

function M.setTrusted(devPath, trusted, cb)
  if not conn or not devPath or devPath == "" then
    if cb then cb(false, "Invalid device") end
    return false
  end
  conn:call(BLUEZ_BUS, devPath, PROPS_IFACE, "Set", "ssv", {
    DEVICE_IFACE,
    "Trusted",
    dbus.variant("b", trusted and true or false),
  }, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    M.refresh()
    if cb then cb(ok, err) end
  end)
  return true
end

function M.pair(devPath, cb)
  if not conn or not devPath or devPath == "" then
    if cb then cb(false, "Invalid device") end
    return false
  end
  busyMap[devPath] = "pairing"
  state.busy = cloneBusy()
  notify()

  conn:call(BLUEZ_BUS, devPath, DEVICE_IFACE, "Pair", "", {}, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    if ok then
      -- Trust and auto-connect after successful pairing.
      M.setTrusted(devPath, true)
      busyMap[devPath] = "connecting"
      state.busy = cloneBusy()
      notify()
      conn:call(BLUEZ_BUS, devPath, DEVICE_IFACE, "Connect", "", {}, function(cmsg)
        busyMap[devPath] = nil
        local cok = cmsg ~= nil and cmsg.type == dbus.MSG_METHOD_RETURN
        local cerr = not cok and formatDbusError(cmsg) or nil
        state.last_error = cerr
        M.refresh()
        if cb then cb(true, cerr) end
      end)
    else
      busyMap[devPath] = nil
      local err = formatDbusError(msg)
      state.last_error = err
      M.refresh()
      if cb then cb(false, err) end
    end
  end)
  return true
end

function M.remove(devPath, cb)
  if not conn or not state.adapter or not devPath or devPath == "" then
    if cb then cb(false, "No Bluetooth adapter") end
    return false
  end
  busyMap[devPath] = "removing"
  state.busy = cloneBusy()
  notify()

  conn:call(BLUEZ_BUS, state.adapter.path, ADAPTER_IFACE, "RemoveDevice", "o", { devPath }, function(msg)
    busyMap[devPath] = nil
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    state.last_error = err
    M.refresh()
    if cb then cb(ok, err) end
  end)
  return true
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "bluetooth initial notify: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        break
      end
    end
  end
end

function M.init(backend)
  backendRef = backend
  local c, err = dbus.connect(SYSTEM_BUS_ADDR)
  if not c then
    util.log("warn", "bluetooth: system D-Bus unavailable (%s)", tostring(err))
    return
  end
  conn = c

  conn:callSync(
    "org.freedesktop.DBus",
    "/org/freedesktop/DBus",
    "org.freedesktop.DBus",
    "AddMatch",
    "s",
    { "type='signal',sender='org.bluez'" },
    1000
  )

  conn:attach(backend, onBusMessage)
  M.refresh()
end

return M
