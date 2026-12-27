-- Brightness service for ht-shell: internal backlight (sysfs + brightnessctl),
-- external DDC/CI monitors (ddcutil), and optional keyboard backlight (sysfs leds).
-- Reads internal backlight & keyboard LEDs directly from /sys via io.open (zero forks).
-- Debounces DDC/CI writes so slider drags and rapid scrolls stay responsive.
local util = require("lib.util")
local process = require("lib.process")
local hasFs, fs = pcall(require, "filewatch")

local M = {}

local state = {
  available = false,
  displays = {},   -- list of { id, kind, device|bus, connector, name, current, max, percent, path? }
  primary = nil,   -- preferred display (first backlight, else first display)
  keyboard = nil,  -- { device, name, current, max, path } or nil
  scanning = false,
  target = "active",
}

local cfg = {
  poll_ms = 2000,
  panel_poll_ms = 500,
  step = 5,
  min_percent = 1,
  allow_zero = false,
  ddc = true,
  ddc_debounce_ms = 120,
  keyboard = true,
}

local backend = nil
local focusedProvider = nil
local pollTimer = nil
local ddcScanTimer = nil
local ddcEpoch, detectRevision = 0, 0
local detectPending, ddcBusy = false, false
local ddcByBus, ddcOrder, backlights = {}, {}, {}
local backlightWriteTimers = {}
local pendingBacklightRaw = {}
local panelOpen = false
local lastSig = nil
local listeners = {}
local feedbackListeners = {}
local savedBeforeDim = {}
local savedBeforeSyncedDim
local idleDim = nil

local function clamp(n, lo, hi)
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function safeName(s)
  return type(s) == "string" and s:match("^[%w%-%._:]+$") ~= nil
end

local function readNumber(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local raw = f:read("*a")
  f:close()
  return tonumber(raw and raw:match("%-?%d+"))
end

local function readLine(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  return line and line:gsub("^%s+", ""):gsub("%s+$", "") or nil
end

local function writeFile(path, text)
  local f = io.open(path, "w")
  if not f then return false end
  local ok = f:write(tostring(text))
  f:close()
  return ok ~= nil
end

local function toPercent(current, max)
  if not current or not max or max <= 0 then return 0 end
  return clamp(math.floor(current * 100 / max + 0.5), 0, 100)
end

local function cleanMonitorName(raw)
  if not raw or raw == "" then return nil end
  local parts = {}
  for part in raw:gmatch("[^:]+") do
    local trimmed = part:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed ~= "" then parts[#parts + 1] = trimmed end
  end
  if #parts >= 2 then return parts[2] end
  if #parts == 1 then return parts[1] end
  return nil
end

function M.parseDdcDetect(out)
  local found = {}
  if not out or out == "" then return found end

  local cur = nil
  local function flush()
    if cur and cur.valid and cur.bus then
      local label = cur.monitor or ("Display " .. tostring(cur.display or cur.bus))
      if cur.connector and cur.connector ~= "" then
        label = cur.connector .. (cur.monitor and (" · " .. cur.monitor) or "")
      end
      found[#found + 1] = {
        id = "ddc:" .. tostring(cur.bus),
        kind = "ddc",
        bus = cur.bus,
        display = cur.display,
        connector = cur.connector,
        name = label,
        current = 100,
        max = 100,
        percent = 100,
      }
    end
    cur = nil
  end

  for line in (out .. "\n"):gmatch("([^\n]*)\n") do
    local disp = line:match("^Display%s+(%d+)")
    if disp then
      flush()
      cur = { valid = true, display = tonumber(disp) }
    elseif line:match("^Invalid display") then
      flush()
      cur = { valid = false }
    elseif cur and cur.valid then
      local bus = line:match("I2C bus:%s*/dev/i2c%-(%d+)")
      if bus then cur.bus = tonumber(bus) end
      local conn = line:match("DRM connector:%s*card%d+%-([%w%-%_]+)")
      if conn then cur.connector = conn end
      local mon = line:match("Monitor:%s*(.+)$")
      if mon then cur.monitor = cleanMonitorName(mon) end
    end
  end
  flush()
  return found
end

function M.parseVcp10(out)
  if not out or out == "" then return nil, nil end
  -- Brief format: "VCP 10 C 75 100"
  local cur, max = out:match("VCP%s+10%s+%a+%s+(%d+)%s+(%d+)")
  if cur and max then
    return tonumber(cur), tonumber(max)
  end
  -- Verbose fallback: "current value =    75, max value =   100"
  cur = out:match("current value%s*=%s*(%d+)")
  max = out:match("max value%s*=%s*(%d+)")
  if cur and max then
    return tonumber(cur), tonumber(max)
  end
  return nil, nil
end

local function normalizeTarget(value)
  return value == "synced" and "synced" or "active"
end

local function stateSignature(st)
  local parts = {
    st.available and "1" or "0",
    st.scanning and "1" or "0",
    st.target or "active",
  }
  for _, d in ipairs(st.displays or {}) do
    parts[#parts + 1] = table.concat({
      d.id or "",
      d.name or "",
      d.connector or "",
      tostring(d.current or 0),
      tostring(d.max or 0),
      tostring(d.percent or 0),
    }, ":")
  end
  if st.keyboard then
    parts[#parts + 1] = "kbd:" .. tostring(st.keyboard.device) .. ":"
      .. tostring(st.keyboard.current) .. "/" .. tostring(st.keyboard.max)
  end
  return table.concat(parts, "|")
end

local function emit(force)
  local sig = stateSignature(state)
  if not force and sig == lastSig then return end
  lastSig = sig
  for i = #listeners, 1, -1 do
    local ok, err = xpcall(listeners[i], debug.traceback, state)
    if not ok then util.log("error", "brightness listener: %s", tostring(err)) end
  end
end

local function updatePrimary()
  state.primary = nil
  for _, d in ipairs(state.displays) do
    if d.kind == "backlight" then
      state.primary = d
      break
    end
  end
  if not state.primary then
    state.primary = state.displays[1]
  end
  state.available = #state.displays > 0
end

-- run.sh provides direct sysfs discovery; keep compatibility with bare Lua.
local function listDir(path)
  if hasFs and fs.list_dir then return fs.list_dir(path) or {} end
  local list = {}
  for name in util.capture("ls -1 " .. path .. " 2>/dev/null"):gmatch("[^\r\n]+") do
    list[#list + 1] = name
  end
  return list
end

local function readLink(path)
  if hasFs and fs.read_link then return fs.read_link(path) end
  return util.capture("readlink " .. util.shellQuote(path) .. " 2>/dev/null")
end

local function scanBacklights()
  local list = {}
  local rank = { raw = 1, platform = 2, firmware = 3 }
  for _, dev in ipairs(listDir("/sys/class/backlight")) do
    if safeName(dev) then
      local dir = "/sys/class/backlight/" .. dev
      local max = readNumber(dir .. "/max_brightness")
      local cur = readNumber(dir .. "/brightness") or readNumber(dir .. "/actual_brightness")
      if max and max > 0 and cur then
        local devLink = readLink(dir .. "/device")
        local conn = devLink and devLink:match("card%d+%-([%w%-%_]+)") or nil
        local btype = readLine(dir .. "/type") or "raw"
        local label = conn and (conn .. " · Built-in") or dev
        list[#list + 1] = {
          id = "backlight:" .. dev,
          kind = "backlight",
          device = dev,
          connector = conn,
          name = label,
          path = dir,
          current = cur,
          max = max,
          percent = toPercent(cur, max),
          _rank = rank[btype] or 4,
        }
      end
    end
  end
  table.sort(list, function(a, b)
    if a._rank ~= b._rank then return a._rank < b._rank end
    return a.device < b.device
  end)
  return list
end

local function scanKeyboard()
  if cfg.keyboard == false then return nil end
  local devices = listDir("/sys/class/leds")
  table.sort(devices)
  for _, dev in ipairs(devices) do
    if safeName(dev) and dev:lower():find("kbd_backlight", 1, true) then
      local dir = "/sys/class/leds/" .. dev
      local max = readNumber(dir .. "/max_brightness")
      local cur = readNumber(dir .. "/brightness")
      if max and max > 0 and cur then
        return {
          device = dev,
          name = "Keyboard backlight",
          path = dir,
          current = cur,
          max = max,
        }
      end
    end
  end
  return nil
end

local function publishDisplays()
  local displays = {}
  for _, d in ipairs(backlights) do displays[#displays + 1] = d end
  for _, slot in ipairs(ddcOrder) do
    if slot.ready then displays[#displays + 1] = slot.display end
  end
  state.displays = displays
  updatePrimary()
  emit(false)
end

local function isDdcWritePending(bus)
  local slot = ddcByBus[bus]
  return slot and (slot.nextRaw ~= nil or slot.writing) or false
end

local function clearDdc()
  ddcEpoch = ddcEpoch + 1
  detectPending = false
  for _, slot in ipairs(ddcOrder) do
    if slot.timer then slot.timer:cancel() end
  end
  ddcByBus, ddcOrder = {}, {}
  state.scanning = false
end

local function updateDdcTopology(found)
  local byBus, order = {}, {}
  for _, d in ipairs(found) do
    if not byBus[d.bus] then
      local slot = ddcByBus[d.bus]
      if slot and slot.display.connector == d.connector and slot.display.name == d.name then
        slot.display.display = d.display
      else
        if slot and slot.timer then slot.timer:cancel() end
        slot = { display = d, revision = 0 }
      end
      slot.read = true
      byBus[d.bus], order[#order + 1] = slot, slot
    end
  end
  for bus, slot in pairs(ddcByBus) do
    if not byBus[bus] and slot.timer then slot.timer:cancel() end
  end
  ddcByBus, ddcOrder = byBus, order
  publishDisplays()
end

-- One worker across all buses: detection probes the same hardware as reads and
-- writes. Keep running jobs serialized even when DDC is disabled and reenabled.
local pumpDdc
local function runDdc(argv, callback)
  local epoch = ddcEpoch
  ddcBusy = true
  process.run(backend, argv, { timeout_ms = 5000, max_output = 64 * 1024 }, function(out, err)
    if epoch == ddcEpoch and cfg.ddc ~= false then callback(out, err) end
    ddcBusy = false
    pumpDdc()
  end)
end

local function ddcCommand(slot, operation, value)
  return { "ddcutil", "--bus", tostring(slot.display.bus), "--skip-ddc-checks",
    "--noverify", operation, "10", value }
end

pumpDdc = function()
  if ddcBusy or not backend or cfg.ddc == false then return end
  if detectPending then
    detectPending = false
    local revision = detectRevision
    runDdc({ "ddcutil", "detect", "--brief" }, function(out, err)
      if revision ~= detectRevision then return end
      if err then
        util.log("warn", "ddcutil detect failed: %s", err)
      else
        updateDdcTopology(M.parseDdcDetect(out))
      end
    end)
    return
  end
  for _, slot in ipairs(ddcOrder) do
    if slot.nextRaw ~= nil and not slot.timer then
      local raw = slot.nextRaw
      slot.nextRaw, slot.writing = nil, true
      runDdc(ddcCommand(slot, "setvcp", tostring(raw)), function(_, err)
        slot.writing = false
        if err then
          util.log("warn", "ddcutil setvcp failed on bus %d: %s", slot.display.bus, err)
          slot.read = true
        end
      end)
      return
    end
  end
  for _, slot in ipairs(ddcOrder) do
    if slot.read and slot.nextRaw == nil then
      slot.read = false
      local revision = slot.revision
      local topology = detectRevision
      runDdc(ddcCommand(slot, "getvcp", "--brief"), function(out, err)
        if revision ~= slot.revision or topology ~= detectRevision then
          -- A new write or hotplug happened while this snapshot was being read.
          if not detectPending then slot.read = true end
          return
        end
        local cur, max = M.parseVcp10(out)
        if cur and max and max > 0 then
          local d = slot.display
          d.current, d.max, d.percent = cur, max, toPercent(cur, max)
          slot.ready = true
          publishDisplays()
        else
          util.log("warn", "ddcutil getvcp failed on bus %d: %s", slot.display.bus, err or "invalid reply")
        end
      end)
      return
    end
  end
  if state.scanning then
    for _, slot in ipairs(ddcOrder) do if slot.read then return end end
    state.scanning = false
    emit(false)
  end
end

-- Fast, zero-fork poll of sysfs backlights and keyboard backlight.
function M.refreshSysfs()
  local changed = false
  for _, d in ipairs(state.displays) do
    if d.kind == "backlight" and d.path then
      local cur = readNumber(d.path .. "/brightness") or readNumber(d.path .. "/actual_brightness")
      if cur and cur ~= d.current then
        d.current = cur
        d.percent = toPercent(cur, d.max)
        changed = true
      end
    end
  end
  if state.keyboard and state.keyboard.path then
    local cur = readNumber(state.keyboard.path .. "/brightness")
    if cur and cur ~= state.keyboard.current then
      state.keyboard.current = cur
      changed = true
    end
  end
  if changed then emit(false) end
  return state
end

function M.refreshDdc()
  if cfg.ddc == false then return state end
  for _, slot in ipairs(ddcOrder) do slot.read = true end
  pumpDdc()
  return state
end

function M.rescan(includeDdc)
  backlights = scanBacklights()
  state.keyboard = scanKeyboard()
  if includeDdc ~= false and cfg.ddc ~= false and backend then
    detectRevision = detectRevision + 1
    detectPending, state.scanning = true, true
  end
  publishDisplays()
  pumpDdc()
  return state
end

function M.find(target)
  if not target or target == "primary" then return state.primary end
  for _, d in ipairs(state.displays) do
    if d.id == target or d.connector == target or d.device == target then
      return d
    end
  end
  return nil
end

function M.forOutput(port)
  if port then
    for _, d in ipairs(state.displays) do
      if d.connector == port then return d end
    end
  end
  return state.primary
end

-- Explicit output for bar/panel controls; compositor focus for global actions.
function M.controlDisplay(port)
  port = port or (focusedProvider and focusedProvider())
  if not port or port == "" then return state.primary end
  for _, d in ipairs(state.displays) do
    if d.connector == port then return d end
  end
  if state.target == "synced" then return state.primary end
  -- Some laptop backlight drivers expose no DRM connector in sysfs.
  local primary = state.primary
  if primary and primary.kind == "backlight" and not primary.connector
    and (port:match("^eDP%-") or port:match("^LVDS%-") or port:match("^DSI%-")) then
    return primary
  end
end

function M.controlMinPercent(display)
  if state.target == "synced" then
    for _, d in ipairs(state.displays) do
      if d.kind == "backlight" then return M.minPercent() end
    end
    return 0
  end
  return display and display.kind == "ddc" and 0 or M.minPercent()
end

function M.step()
  return cfg.step or 5
end

function M.minPercent()
  if cfg.allow_zero then return 0 end
  return cfg.min_percent or 1
end

local function writeBacklight(d, raw)
  local key = d.id or d.device
  if d.path and writeFile(d.path .. "/brightness", raw) then
    if backlightWriteTimers[key] then
      backlightWriteTimers[key]:cancel()
      backlightWriteTimers[key], pendingBacklightRaw[key] = nil, nil
    end
    return true
  end
  if not safeName(d.device) then return false end
  if backend and backend.add_timer then
    pendingBacklightRaw[key] = raw
    if not backlightWriteTimers[key] then
      backlightWriteTimers[key] = backend:add_timer(35, function()
        backlightWriteTimers[key] = nil
        local latest = pendingBacklightRaw[key]
        pendingBacklightRaw[key] = nil
        if latest ~= nil then
          local cmd = string.format(
            "brightnessctl -q -d %s set %d >/dev/null 2>&1 &",
            util.shellQuote(d.device),
            latest
          )
          os.execute(cmd)
        end
      end)
    end
    return true
  end
  local cmd = string.format(
    "brightnessctl -q -d %s set %d >/dev/null 2>&1",
    util.shellQuote(d.device),
    raw
  )
  local ok = os.execute(cmd)
  return ok == true or ok == 0
end

local function writeDdc(d, raw)
  local slot = ddcByBus[d.bus]
  if not backend or not slot or slot.display ~= d then return false end
  slot.revision = slot.revision + 1
  slot.nextRaw = raw
  if slot.timer then slot.timer:cancel(); slot.timer = nil end
  local delay = cfg.ddc_debounce_ms or 120
  if delay > 0 then
    slot.timer = backend:add_timer(delay, function()
      slot.timer = nil
      pumpDdc()
    end)
  else
    pumpDdc()
  end
  return true
end

local function setRaw(d, raw, pct, silent)
  local ok
  if d.kind == "backlight" then ok = writeBacklight(d, raw)
  elseif d.kind == "ddc" and cfg.ddc ~= false then ok = writeDdc(d, raw) end
  if not ok then return false end
  d.current = raw
  d.percent = pct or toPercent(raw, d.max)
  if not silent then emit(false) end
  return true
end

local function notifyFeedback(display)
  if not display then return end
  for i = #feedbackListeners, 1, -1 do
    local ok, err = xpcall(feedbackListeners[i], debug.traceback, display)
    if not ok then util.log("error", "brightness feedback listener: %s", tostring(err)) end
  end
end

local function displayMinPercent(d)
  return d.kind == "backlight" and M.minPercent() or 0
end

local function asRaw(d, pct)
  local minPct = displayMinPercent(d)
  local clamped = clamp(math.floor((tonumber(pct) or 0) + 0.5), minPct, 100)
  return clamp(math.floor(d.max * clamped / 100 + 0.5), minPct > 0 and 1 or 0, d.max), clamped, minPct
end

local function setPercent(target, pct, silent)
  local d = type(target) == "table" and target or M.find(target)
  if not d or not d.max or d.max <= 0 then return false end
  if idleDim and d.id then idleDim[d.id] = nil end
  local prevPercent = d.percent
  local raw, clamped, minPct = asRaw(d, pct)
  local ok = setRaw(d, raw, clamped, silent)
  if not ok then return false end
  local changed = d.percent ~= prevPercent
  if not silent and not changed and (d.percent == minPct or d.percent == 100) then
    notifyFeedback(d)
  end
  return true, changed
end

function M.setPercent(target, pct)
  local ok = setPercent(target, pct)
  if ok then savedBeforeSyncedDim = nil end
  return ok
end

-- A separate snapshot from manual dim: preserve exact hardware values, skip
-- displays already darker, and give user brightness changes priority.
function M.beginIdleDim(pct)
  if idleDim then return idleDim end
  M.refreshSysfs()
  local saved = {}
  idleDim = saved
  for _, d in ipairs(state.displays) do
    if d.id and d.current and d.max and d.max > 0 then
      local raw = asRaw(d, pct)
      local previous = pendingBacklightRaw[d.id] or d.current
      if previous > raw and setRaw(d, raw) then
        saved[d.id] = { previous = previous, dimmed = raw, max = d.max }
      end
    end
  end
  return saved
end

function M.endIdleDim(saved)
  if idleDim ~= saved then return end
  idleDim = nil
  M.refreshSysfs()
  for id, entry in pairs(saved) do
    local d = M.find(id)
    if d and d.max == entry.max then
      local current = pendingBacklightRaw[id] or d.current
      if current == entry.dimmed or (d.kind == "ddc" and isDdcWritePending(d.bus)) then
        setRaw(d, entry.previous)
      end
    end
  end
end

function M.adjust(target, delta)
  local d = type(target) == "table" and target or M.find(target)
  if not d then return false end
  local step = tonumber(delta) or M.step()
  return M.setPercent(d, (d.percent or 0) + step)
end

function M.setAllPercent(pct, port)
  local ok, anyChanged = false, false
  for _, d in ipairs(state.displays) do
    local wrote, changed = setPercent(d, pct, true)
    if wrote then ok = true end
    if changed then anyChanged = true end
  end
  if ok then
    savedBeforeSyncedDim = nil
    emit(false)
    if not anyChanged then
      local d = M.controlDisplay(port)
      local minPct = d and M.controlMinPercent(d) or M.controlMinPercent()
      local target = clamp(math.floor((tonumber(pct) or 0) + 0.5), minPct, 100)
      if d and (target == minPct or target == 100)
          and (d.percent == minPct or d.percent == 100 or d.percent == displayMinPercent(d)) then
        notifyFeedback(d)
      end
    end
  end
  return ok
end

function M.applyPercent(pct, port)
  if state.target == "synced" then
    return M.setAllPercent(clamp(pct, M.controlMinPercent(), 100), port)
  end
  local d = M.controlDisplay(port)
  return d ~= nil and M.setPercent(d, pct)
end

function M.applyAdjust(delta, port)
  local d = M.controlDisplay(port)
  if not d then return false end
  local pct = d.percent + delta
  if state.target == "synced" then
    return M.setAllPercent(clamp(pct, M.controlMinPercent(), 100), port)
  end
  return M.setPercent(d, pct)
end

function M.applyToggleDim(dimPct, port)
  if state.target ~= "synced" then
    local d = M.controlDisplay(port)
    return d ~= nil and M.toggleDim(d, dimPct)
  end
  local previous = savedBeforeSyncedDim
  local saved, ok = {}, false
  local dim = clamp(dimPct, M.controlMinPercent(), 100)
  for _, d in ipairs(state.displays) do
    local pct = previous and previous[d.id] or (not previous and dim)
    local before = d.percent
    if pct and setPercent(d, pct, true) then
      saved[d.id], ok = before, true
    end
  end
  savedBeforeSyncedDim = not previous and ok and saved or nil
  if ok then emit(false) end
  return ok
end

function M.toggleDim(target, dimPct)
  local d = type(target) == "table" and target or M.find(target)
  if not d then return false end
  dimPct = clamp(tonumber(dimPct) or 20, M.minPercent(), 90)
  local prev = savedBeforeDim[d.id]
  if prev and (d.percent or 0) <= dimPct + 2 then
    savedBeforeDim[d.id] = nil
    return M.setPercent(d, prev)
  end
  savedBeforeDim[d.id] = d.percent or 100
  return M.setPercent(d, dimPct)
end

function M.setKeyboard(level)
  local k = state.keyboard
  if not k or not k.max or k.max <= 0 then return false end
  local val = clamp(math.floor((tonumber(level) or 0) + 0.5), 0, k.max)
  k.current = val
  emit(false)

  if k.path and writeFile(k.path .. "/brightness", val) then
    return true
  end
  if safeName(k.device) then
    os.execute(string.format(
      "brightnessctl -q -d %s set %d >/dev/null 2>&1",
      util.shellQuote(k.device),
      val
    ))
    return true
  end
  return false
end

function M.cycleKeyboard()
  local k = state.keyboard
  if not k or not k.max or k.max <= 0 then return false end
  local nextVal = ((k.current or 0) + 1) % (k.max + 1)
  return M.setKeyboard(nextVal)
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  pcall(fn, state)
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        break
      end
    end
  end
end

function M.onFeedback(fn)
  feedbackListeners[#feedbackListeners + 1] = fn
  return function()
    for i = #feedbackListeners, 1, -1 do
      if feedbackListeners[i] == fn then
        table.remove(feedbackListeners, i)
        break
      end
    end
  end
end

local function schedulePoll()
  if not backend then return end
  if pollTimer then
    pcall(function() pollTimer:cancel() end)
    pollTimer = nil
  end
  local interval = panelOpen and (cfg.panel_poll_ms or 500) or (cfg.poll_ms or 2000)
  pollTimer = backend:add_timer(interval, function()
    pollTimer = nil
    M.refreshSysfs()
    schedulePoll()
  end)
end

function M.setPanelOpen(open)
  local nextOpen = open == true
  if panelOpen == nextOpen then return end
  panelOpen = nextOpen
  if panelOpen then
    M.refreshSysfs()
    if cfg.ddc ~= false and backend then
      -- Refresh DDC values right after opening without blocking the open frame.
      backend:add_timer(20, function() M.refreshDdc() end)
    end
  end
  schedulePoll()
end

function M.configure(opts, previous)
  previous = previous or {}
  local prevMin = M.minPercent()
  local prevTarget = state.target
  local prevDdc, prevKeyboard = previous.ddc, previous.keyboard
  if prevDdc == nil then prevDdc = cfg.ddc end
  if prevKeyboard == nil then prevKeyboard = cfg.keyboard end
  cfg = util.merge(cfg, opts)
  state.target = normalizeTarget(cfg.target)
  if cfg.ddc ~= prevDdc then
    if ddcScanTimer then ddcScanTimer:cancel(); ddcScanTimer = nil end
    if cfg.ddc == false then
      clearDdc()
      M.rescan(false)
    else
      M.rescan(false)
      if backend then
        ddcScanTimer = backend:add_timer(20, function()
          ddcScanTimer = nil
          M.rescan(true)
        end)
      end
    end
  elseif cfg.keyboard ~= prevKeyboard then
    M.rescan(false)
  end
  if state.target ~= prevTarget then savedBeforeSyncedDim = nil end
  if M.minPercent() ~= prevMin then emit(true) else emit(false) end
  schedulePoll()
end

function M.init(b, userCfg, focusedFn)
  backend = b
  focusedProvider = focusedFn
  if type(userCfg) == "table" then
    cfg = util.merge(cfg, userCfg)
  end
  state.target = normalizeTarget(cfg.target)
  -- Instant sysfs discovery so the bar renders built-in brightness on frame 1.
  M.rescan(false)
  schedulePoll()

  -- Defer DDC/CI bus probe slightly so startup stays snappy.
  if cfg.ddc ~= false and backend then
    if ddcScanTimer then pcall(function() ddcScanTimer:cancel() end) end
    ddcScanTimer = backend:add_timer(300, function()
      ddcScanTimer = nil
      M.rescan(true)
    end)
  end
end

return M
