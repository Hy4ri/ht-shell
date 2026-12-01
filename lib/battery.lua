-- Battery & device power state service for ht-shell.
-- Event-driven via UPower on the system D-Bus (attached to backend:add_fd)
-- with a /sys/class/power_supply fallback when UPower is unavailable.
local dbus = require("lib.dbus")
local util = require("lib.util")

local M = {}

local UP_BUS   = "org.freedesktop.UPower"
local UP_PATH  = "/org/freedesktop/UPower"
local UP_IFACE = "org.freedesktop.UPower"
local UP_DEV   = "org.freedesktop.UPower.Device"
local PROPS_IF = "org.freedesktop.DBus.Properties"

local SYSTEM_BUS_ADDR = "unix:path=/run/dbus/system_bus_socket"

local DEVICE_TYPES = {
  [0]  = "unknown",
  [1]  = "line_power",
  [2]  = "battery",
  [3]  = "ups",
  [4]  = "monitor",
  [5]  = "mouse",
  [6]  = "keyboard",
  [7]  = "pda",
  [8]  = "phone",
  [9]  = "media_player",
  [10] = "tablet",
  [11] = "computer",
  [12] = "gaming_input",
  [13] = "pen",
  [14] = "touchpad",
  [15] = "modem",
  [16] = "network",
  [17] = "headset",
  [18] = "speakers",
  [19] = "headphones",
  [20] = "video",
  [21] = "other_audio",
  [22] = "remote_control",
  [23] = "printer",
  [24] = "scanner",
  [25] = "camera",
  [26] = "wearable",
  [27] = "toy",
  [28] = "bluetooth_generic",
}

local DEVICE_STATES = {
  [0] = "unknown",
  [1] = "charging",
  [2] = "discharging",
  [3] = "empty",
  [4] = "fully_charged",
  [5] = "pending_charge",
  [6] = "pending_discharge",
}

local WARNING_LEVELS = {
  [0] = "unknown",
  [1] = "none",
  [2] = "discharging",
  [3] = "low",
  [4] = "critical",
  [5] = "action",
}

local conn = nil
local backendRef = nil
local listeners = {}
local debounceTimer = nil
local fallbackTimer = nil

-- Runtime display preference overrides (nil = defer to widget config).
local prefs = {
  hide_laptop_when_full = nil,
  hide_devices_when_full = nil,
}

local state = {
  backend = "none",
  on_battery = false,
  ac_online = false,
  primary = nil,    -- first laptop/system battery
  laptop = {},      -- list of laptop/system batteries
  devices = {},     -- list of peripheral battery devices
  all = {},         -- laptop batteries followed by peripheral devices
}

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "battery listener: %s", tostring(err)) end
    end
  end
end

local function trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function readFile(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local content = f:read("*a")
  f:close()
  return content and trim(content) or nil
end

local function clampPct(v)
  if type(v) ~= "number" or v ~= v then return 0 end
  if v < 0 then return 0 end
  if v > 100 then return 100 end
  return math.floor(v + 0.5)
end

local function friendlyName(model, vendor, nativePath, kind)
  local m = trim(model)
  local v = trim(vendor)
  if m ~= "" then
    return m
  end
  if v ~= "" then
    return v
  end
  local np = trim(nativePath)
  if np ~= "" then
    return np
  end
  return (kind or "device"):gsub("_", " ")
end

function M.formatState(st)
  if st == "charging" then return "Charging"
  elseif st == "discharging" then return "Discharging"
  elseif st == "fully_charged" then return "Fully charged"
  elseif st == "pending_charge" then return "Not charging"
  elseif st == "pending_discharge" then return "Pending discharge"
  elseif st == "empty" then return "Empty"
  else return "Unknown" end
end

function M.formatKind(kind)
  local map = {
    battery = "Laptop",
    ups = "UPS",
    mouse = "Mouse",
    keyboard = "Keyboard",
    gaming_input = "Controller",
    headphones = "Headphones",
    headset = "Headset",
    speakers = "Speakers",
    phone = "Phone",
    tablet = "Tablet",
    pen = "Stylus",
    touchpad = "Touchpad",
    wearable = "Wearable",
    bluetooth_generic = "Bluetooth",
    remote_control = "Remote",
    camera = "Camera",
  }
  return map[kind] or ((kind or "Device"):gsub("_", " "):gsub("^%l", string.upper))
end

function M.formatDuration(secs)
  if type(secs) ~= "number" or secs <= 0 or secs > 48 * 3600 then
    return nil
  end
  local mins = math.floor(secs / 60 + 0.5)
  local h = math.floor(mins / 60)
  local m = mins % 60
  if h > 0 then
    return string.format("%dh %02dm", h, m)
  end
  return string.format("%dm", m)
end

-- Determine whether a battery device should be considered "full" for hide-when-full.
function M.isFull(dev, fullThreshold)
  if not dev then return false end
  local thresh = tonumber(fullThreshold) or 100
  local pct = dev.percentage or 0
  local st = dev.state

  if st == "fully_charged" then
    return true
  end

  if dev.is_laptop then
    if st == "discharging" or st == "empty" then
      return false
    end
    if dev.charge_threshold_enabled and dev.charge_end_threshold and dev.charge_end_threshold > 0 then
      if st == "pending_charge" and pct >= dev.charge_end_threshold then
        return true
      end
    end
    return pct >= thresh
  end

  -- Peripheral devices often report discharging or unknown even at 100%.
  return pct >= thresh
end

-- Runtime preference helpers (shared across bar widgets and BatteryPanel).
function M.getPrefs()
  return prefs
end

function M.effectiveHideLaptop(opts)
  if prefs.hide_laptop_when_full ~= nil then
    return prefs.hide_laptop_when_full
  end
  if opts and opts.hide_laptop_when_full ~= nil then
    return opts.hide_laptop_when_full == true
  end
  return opts and opts.hide_when_full == true or false
end

function M.effectiveHideDevices(opts)
  if prefs.hide_devices_when_full ~= nil then
    return prefs.hide_devices_when_full
  end
  if opts and opts.hide_devices_when_full ~= nil then
    return opts.hide_devices_when_full == true
  end
  return opts and opts.hide_when_full == true or false
end

function M.setPrefs(patch)
  if type(patch) ~= "table" then return end
  if patch.hide_laptop_when_full ~= nil then
    prefs.hide_laptop_when_full = patch.hide_laptop_when_full and true or false
  end
  if patch.hide_devices_when_full ~= nil then
    prefs.hide_devices_when_full = patch.hide_devices_when_full and true or false
  end
  notify()
end

local function sortDevices(laptop, devices)
  table.sort(laptop, function(a, b)
    return (a.native_path or a.id or "") < (b.native_path or b.id or "")
  end)
  table.sort(devices, function(a, b)
    if a.kind ~= b.kind then return (a.kind or "") < (b.kind or "") end
    return (a.name or ""):lower() < (b.name or ""):lower()
  end)
end

local function refreshUPower()
  if not conn then return end

  local onBatRes = conn:callSync(UP_BUS, UP_PATH, PROPS_IF, "Get", "ss", { UP_IFACE, "OnBattery" }, 1500)
  local onBattery = false
  if onBatRes and onBatRes.type == dbus.MSG_METHOD_RETURN and type(onBatRes.body[1]) == "boolean" then
    onBattery = onBatRes.body[1]
  end

  local enumRes = conn:callSync(UP_BUS, UP_PATH, UP_IFACE, "EnumerateDevices", nil, nil, 1500)
  if not enumRes or enumRes.type ~= dbus.MSG_METHOD_RETURN or type(enumRes.body[1]) ~= "table" then
    error("UPower EnumerateDevices failed")
  end

  local laptop = {}
  local devices = {}
  local acOnline = false

  for _, path in ipairs(enumRes.body[1]) do
    if type(path) == "string" and not path:match("DisplayDevice$") then
      local pRes = conn:callSync(UP_BUS, path, PROPS_IF, "GetAll", "s", { UP_DEV }, 1500)
      local props = (pRes and pRes.type == dbus.MSG_METHOD_RETURN and type(pRes.body[1]) == "table") and pRes.body[1] or nil
      if props then
        local kind = DEVICE_TYPES[props.Type or 0] or "unknown"
        if kind == "line_power" then
          if props.Online then acOnline = true end
        else
          local isPowerSupply = props.PowerSupply == true
          local isLaptop = isPowerSupply and (kind == "battery" or kind == "ups")
          local isPresent = props.IsPresent
          -- UPower only reliably sets IsPresent on system batteries; peripheral
          -- HID/BT devices in EnumerateDevices are active while present.
          if not (isLaptop and isPresent == false) then
            local entry = {
              id = path,
              native_path = props.NativePath or "",
              vendor = trim(props.Vendor),
              model = trim(props.Model),
              serial = trim(props.Serial),
              kind = kind,
              is_laptop = isLaptop,
              present = isPresent ~= false,
              rechargeable = props.IsRechargeable ~= false,
              percentage = clampPct(props.Percentage or 0),
              state = DEVICE_STATES[props.State or 0] or "unknown",
              warning_level = WARNING_LEVELS[props.WarningLevel or 0] or "none",
              energy = tonumber(props.Energy) or 0,
              energy_full = tonumber(props.EnergyFull) or 0,
              energy_full_design = tonumber(props.EnergyFullDesign) or 0,
              energy_rate = tonumber(props.EnergyRate) or 0,
              voltage = tonumber(props.Voltage) or 0,
              temperature = tonumber(props.Temperature) or 0,
              health = tonumber(props.Capacity) or 0,
              time_to_empty = tonumber(props.TimeToEmpty) or 0,
              time_to_full = tonumber(props.TimeToFull) or 0,
              charge_threshold_enabled = props.ChargeThresholdEnabled == true,
              charge_start_threshold = tonumber(props.ChargeStartThreshold),
              charge_end_threshold = tonumber(props.ChargeEndThreshold),
              icon_name = props.IconName or "",
            }
            entry.name = friendlyName(entry.model, entry.vendor, entry.native_path, entry.kind)
            if isLaptop then
              laptop[#laptop + 1] = entry
            else
              devices[#devices + 1] = entry
            end
          end
        end
      end
    end
  end

  sortDevices(laptop, devices)
  local all = {}
  for _, d in ipairs(laptop) do all[#all + 1] = d end
  for _, d in ipairs(devices) do all[#all + 1] = d end

  state.backend = "upower"
  state.on_battery = onBattery
  state.ac_online = acOnline or (not onBattery and #laptop > 0)
  state.laptop = laptop
  state.devices = devices
  state.primary = laptop[1]
  state.all = all
end

local function parseSysfsStatus(s)
  local low = (s or ""):lower()
  if low == "charging" then return "charging"
  elseif low == "discharging" then return "discharging"
  elseif low == "full" then return "fully_charged"
  elseif low == "not charging" then return "pending_charge"
  else return "unknown" end
end

local function inferSysfsKind(name, scope)
  if scope ~= "Device" then return "battery" end
  local low = (name or ""):lower()
  if low:find("controller", 1, true) or low:find("dualshock", 1, true) or low:find("dualsense", 1, true) or low:find("xbox", 1, true) or low:find("joycon", 1, true) then
    return "gaming_input"
  elseif low:find("mouse", 1, true) then
    return "mouse"
  elseif low:find("kbd", 1, true) or low:find("keyboard", 1, true) then
    return "keyboard"
  elseif low:find("headset", 1, true) then
    return "headset"
  elseif low:find("headphone", 1, true) then
    return "headphones"
  elseif low:find("touchpad", 1, true) or low:find("trackpad", 1, true) then
    return "touchpad"
  elseif low:find("pen", 1, true) or low:find("stylus", 1, true) then
    return "pen"
  end
  return "bluetooth_generic"
end

local function refreshSysfs()
  local p = io.popen("ls -1 /sys/class/power_supply 2>/dev/null")
  if not p then return end
  local names = {}
  for line in p:lines() do
    if line ~= "" then names[#names + 1] = line end
  end
  p:close()

  local laptop = {}
  local devices = {}
  local acOnline = false

  for _, name in ipairs(names) do
    local base = "/sys/class/power_supply/" .. name
    local typ = readFile(base .. "/type")
    if typ == "Mains" or typ == "USB" then
      if readFile(base .. "/online") == "1" then acOnline = true end
    elseif typ == "Battery" then
      local present = readFile(base .. "/present")
      local scope = readFile(base .. "/scope") or "System"
      local isLaptop = (scope ~= "Device")
      if not (isLaptop and present == "0") then
        local pct = clampPct(tonumber(readFile(base .. "/capacity")) or 0)
        local st = parseSysfsStatus(readFile(base .. "/status"))
        local model = readFile(base .. "/model_name") or ""
        local vendor = readFile(base .. "/manufacturer") or ""
        local endThresh = tonumber(readFile(base .. "/charge_control_end_threshold"))
        local startThresh = tonumber(readFile(base .. "/charge_control_start_threshold"))
        local threshEnabled = endThresh ~= nil and endThresh > 0 and endThresh < 100

        -- If AC is online and laptop status is "Not charging" near/above threshold, treat as fully_charged.
        if isLaptop and st == "pending_charge" and (pct >= 100 or (threshEnabled and pct >= endThresh)) then
          st = "fully_charged"
        end

        local powerNow = tonumber(readFile(base .. "/power_now"))
        local voltNow = tonumber(readFile(base .. "/voltage_now"))
        local currNow = tonumber(readFile(base .. "/current_now"))
        local energyRate = 0
        if powerNow then
          energyRate = math.abs(powerNow) / 1e6
        elseif voltNow and currNow then
          energyRate = (math.abs(voltNow) * math.abs(currNow)) / 1e12
        end

        local kind = inferSysfsKind(name, scope)
        local entry = {
          id = base,
          native_path = name,
          vendor = vendor,
          model = model,
          serial = readFile(base .. "/serial_number") or "",
          kind = kind,
          is_laptop = isLaptop,
          present = present ~= "0",
          rechargeable = true,
          percentage = pct,
          state = st,
          warning_level = pct <= 10 and "critical" or (pct <= 20 and "low" or "none"),
          energy = 0,
          energy_full = 0,
          energy_full_design = 0,
          energy_rate = energyRate,
          voltage = voltNow and (voltNow / 1e6) or 0,
          temperature = (tonumber(readFile(base .. "/temp")) or 0) / 10,
          health = 0,
          time_to_empty = 0,
          time_to_full = 0,
          charge_threshold_enabled = threshEnabled,
          charge_start_threshold = startThresh,
          charge_end_threshold = endThresh,
          icon_name = "",
        }
        entry.name = friendlyName(entry.model, entry.vendor, entry.native_path, entry.kind)
        if isLaptop then
          laptop[#laptop + 1] = entry
        else
          devices[#devices + 1] = entry
        end
      end
    end
  end

  sortDevices(laptop, devices)
  local all = {}
  for _, d in ipairs(laptop) do all[#all + 1] = d end
  for _, d in ipairs(devices) do all[#all + 1] = d end

  state.backend = "sysfs"
  state.ac_online = acOnline
  state.on_battery = (not acOnline) and (#laptop > 0)
  state.laptop = laptop
  state.devices = devices
  state.primary = laptop[1]
  state.all = all
end

function M.refresh()
  if conn then
    local ok, err = pcall(refreshUPower)
    if not ok then
      util.log("error", "battery UPower refresh: %s", tostring(err))
      pcall(refreshSysfs)
    end
  else
    pcall(refreshSysfs)
  end
  notify()
  return state
end

local function scheduleRefresh()
  if debounceTimer then return end
  if not backendRef then
    M.refresh()
    return
  end
  debounceTimer = backendRef:add_timer(100, function()
    debounceTimer = nil
    M.refresh()
  end)
end

local function onBusMessage(msg)
  if msg.type ~= dbus.MSG_SIGNAL then return end
  local iface = msg.interface
  local member = msg.member
  if iface == UP_IFACE or iface == UP_DEV then
    scheduleRefresh()
  elseif iface == PROPS_IF and member == "PropertiesChanged" then
    local changedIface = msg.body[1]
    if changedIface == UP_IFACE or changedIface == UP_DEV then
      scheduleRefresh()
    end
  end
end

local function startFallbackPoll()
  if fallbackTimer or not backendRef then return end
  local function tick()
    fallbackTimer = nil
    M.refresh()
    fallbackTimer = backendRef:add_timer(15000, tick)
  end
  fallbackTimer = backendRef:add_timer(15000, tick)
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "battery initial notify: %s", tostring(err)) end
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
    util.log("warn", "battery: system D-Bus unavailable (%s), falling back to sysfs", tostring(err))
    pcall(refreshSysfs)
    startFallbackPoll()
    return
  end
  conn = c

  conn:callSync(
    "org.freedesktop.DBus",
    "/org/freedesktop/DBus",
    "org.freedesktop.DBus",
    "AddMatch",
    "s",
    { "type='signal',sender='org.freedesktop.UPower'" },
    1000
  )

  if backend then conn:attach(backend, onBusMessage) end
  M.refresh()
end

return M
