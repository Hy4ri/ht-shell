-- Night Light service for ht-shell.
-- Uses native Wayland hyprland_ctm_control_manager_v1 via lib/ctm.so
-- to apply warm color temperature (Kelvin) and optional brightness/gamma scaling
-- across all active Hyprland outputs with zero external daemon dependencies.
--
-- Supports:
--   - Manual mode: fixed color temperature & brightness
--   - Auto mode: smooth cosine transition between day_temp and night_temp
--     over transition_min minutes at dusk and dawn, using either live
--     sunrise/sunset from lib.weather ("sun") or custom times ("custom").
local util = require("lib.util")

local okNative, ctm = pcall(require, "ctm")
if not okNative then ctm = nil end

local okWeather, weather = pcall(require, "lib.weather")
if not okWeather then weather = nil end

local M = {}

local MIN_TEMP  = 1500
local MAX_TEMP  = 6500
local MIN_GAMMA = 50
local MAX_GAMMA = 100
local MIN_RAMP  = 15
local MAX_RAMP  = 180

local backendRef = nil
local autoTimer = nil
local weatherUnsub = nil
local listeners = {}
local lastAppliedKey = nil -- "r:g:b" string to skip redundant CTM commits

local cfg = {
  enabled = false,
  temp = 3500,
  gamma = 100,
  step = 250,
  gamma_step = 5,
  auto = false,
  auto_source = "sun", -- "sun" (from lib.weather) | "custom"
  day_temp = 6500,
  night_temp = 3500,
  transition_min = 60,
  schedule_start = "18:30", -- fallback / custom dusk
  schedule_stop = "06:30",  -- fallback / custom dawn
  persist = true,
  format_24h = false,
}

local state = {
  enabled = false,
  temp = 3500,
  gamma = 100,
  r = 1.0,
  g = 1.0,
  b = 1.0,
  auto = false,
  auto_source = "sun",
  day_temp = 6500,
  night_temp = 3500,
  transition_min = 60,
  auto_phase = "manual", -- "manual" | "day" | "dusk" | "night" | "dawn"
  auto_progress = 0,     -- 0..100 (0 = day, 100 = night)
  sun_dusk = nil,        -- "HH:MM" from weather
  sun_dawn = nil,        -- "HH:MM" from weather
  effective_start = "18:30",
  effective_stop = "06:30",
  schedule_start = "18:30",
  schedule_stop = "06:30",
  available = ctm ~= nil,
  blocked = false,
  outputs = 0,
  err = nil,
  format_24h = false,
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function round(v)
  return math.floor(v + 0.5)
end

-- Tanner Helland blackbody approximation, normalized so 6500K == (1.0, 1.0, 1.0).
local function kelvinToRawRgb(kelvin)
  local t = clamp(kelvin, 1000, 40000) / 100.0
  local r, g, b
  if t <= 66 then
    r = 255
    g = 99.4708025861 * math.log(t) - 161.1195681661
    if t <= 19 then
      b = 0
    else
      b = 138.5177312231 * math.log(t - 10) - 305.0447927307
    end
  else
    r = 329.698727446 * ((t - 60) ^ -0.1332047592)
    g = 288.1221695283 * ((t - 60) ^ -0.0755148492)
    b = 255
  end
  return clamp(r / 255, 0, 1), clamp(g / 255, 0, 1), clamp(b / 255, 0, 1)
end

local REF_R, REF_G, REF_B = kelvinToRawRgb(6500)

function M.kelvinToRgb(kelvin, gammaPct)
  local scale = clamp((gammaPct or 100) / 100.0, 0.2, 1.0)
  if kelvin >= MAX_TEMP then
    return scale, scale, scale
  end
  local r, g, b = kelvinToRawRgb(kelvin)
  r = clamp(r / REF_R, 0, 1) * scale
  g = clamp(g / REF_G, 0, 1) * scale
  b = clamp(b / REF_B, 0, 1) * scale
  return r, g, b
end

function M.tempLabel(kelvin)
  if kelvin >= 6000 then return "Neutral"
  elseif kelvin >= 4500 then return "Mild"
  elseif kelvin >= 3300 then return "Warm Evening"
  elseif kelvin >= 2300 then return "Deep Night"
  else return "Candle"
  end
end

local function parseMinutes(hhmm)
  if type(hhmm) ~= "string" then return nil end
  local h, m = hhmm:match("^(%d%d?):(%d%d)$")
  h, m = tonumber(h), tonumber(m)
  if not h or not m or h < 0 or h > 23 or m < 0 or m > 59 then return nil end
  return h * 60 + m
end

local function formatMinutes(mins)
  mins = mins % (24 * 60)
  if mins < 0 then mins = mins + 24 * 60 end
  return string.format("%02d:%02d", math.floor(mins / 60), mins % 60)
end

-- Forward modular distance in minutes from a to b in [0, 1440).
local function fwdDist(a, b)
  local d = (b - a) % 1440
  if d < 0 then d = d + 1440 end
  return d
end

-- Smooth cosine ease in [0, 1].
local function smoothstep(t)
  t = clamp(t, 0, 1)
  return 0.5 - 0.5 * math.cos(math.pi * t)
end

-- Compute auto-mode (temp, phase, progress_0_1) for a given time in minutes since midnight.
-- Dusk ramp: [dusk, dusk + ramp] transitions day_temp -> night_temp.
-- Dawn ramp: [dawn, dawn + ramp] transitions night_temp -> day_temp.
function M.computeAutoAt(nowMin, duskStr, dawnStr, rampMin, dayTemp, nightTemp)
  local dusk = parseMinutes(duskStr) or (18 * 60 + 30)
  local dawn = parseMinutes(dawnStr) or (6 * 60 + 30)
  local ramp = clamp(rampMin or 60, MIN_RAMP, MAX_RAMP)

  local nightLen = fwdDist(dusk, dawn)
  local dayLen = 1440 - nightLen
  if nightLen <= 0 or dayLen <= 0 then
    return nightTemp, "night", 1.0
  end

  local duskRamp = math.min(ramp, nightLen)
  local dawnRamp = math.min(ramp, dayLen)

  local sinceDusk = fwdDist(dusk, nowMin)
  local sinceDawn = fwdDist(dawn, nowMin)

  local phase, rawT
  if sinceDusk < nightLen then
    -- Between dusk and dawn (evening ramp -> full night)
    if duskRamp > 0 and sinceDusk < duskRamp then
      phase = "dusk"
      rawT = sinceDusk / duskRamp
    else
      phase = "night"
      rawT = 1.0
    end
  else
    -- Between dawn and dusk (morning ramp -> full day)
    if dawnRamp > 0 and sinceDawn < dawnRamp then
      phase = "dawn"
      rawT = 1.0 - (sinceDawn / dawnRamp)
    else
      phase = "day"
      rawT = 0.0
    end
  end

  local eased = smoothstep(rawT)
  local temp = clamp(round(dayTemp + (nightTemp - dayTemp) * eased), MIN_TEMP, MAX_TEMP)
  return temp, phase, eased
end

local function effectiveTimes()
  if state.auto_source == "sun" and state.sun_dusk and state.sun_dawn then
    return state.sun_dusk, state.sun_dawn
  end
  return state.schedule_start, state.schedule_stop
end

-- Persistence under $XDG_STATE_HOME/ht-shell/nightlight.lua
local function stateDir()
  local xdg = os.getenv("XDG_STATE_HOME")
  if xdg and xdg ~= "" then return xdg .. "/ht-shell" end
  local home = os.getenv("HOME") or "/tmp"
  return home .. "/.local/state/ht-shell"
end

local function statePath()
  return stateDir() .. "/nightlight.lua"
end

local function loadPersisted()
  if not cfg.persist then return nil end
  local chunk = loadfile(statePath(), "t", {})
  if not chunk then return nil end
  local ok, res = pcall(chunk)
  if ok and type(res) == "table" then return res end
  return nil
end

local function savePersisted()
  if not cfg.persist then return end
  local dir = stateDir()
  os.execute("mkdir -p " .. util.shellQuote(dir))
  local path = statePath()
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return end
  f:write("return {\n")
  f:write(string.format("  enabled = %s,\n", state.enabled and "true" or "false"))
  f:write(string.format("  temp = %d,\n", state.temp))
  f:write(string.format("  gamma = %d,\n", state.gamma))
  f:write(string.format("  auto = %s,\n", state.auto and "true" or "false"))
  f:write(string.format("  auto_source = %q,\n", state.auto_source))
  f:write(string.format("  day_temp = %d,\n", state.day_temp))
  f:write(string.format("  night_temp = %d,\n", state.night_temp))
  f:write(string.format("  transition_min = %d,\n", state.transition_min))
  f:write(string.format("  schedule_start = %q,\n", state.schedule_start))
  f:write(string.format("  schedule_stop = %q,\n", state.schedule_stop))
  f:write("}\n")
  f:close()
  os.rename(tmp, path)
end

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "nightlight listener: %s", tostring(err)) end
    end
  end
end

local function applyCtm(force)
  if not ctm then
    state.available = false
    state.err = "native ctm.so unavailable"
    state.r, state.g, state.b = 1.0, 1.0, 1.0
    return false
  end

  local isIdentity = (not state.enabled) or (state.temp >= MAX_TEMP and state.gamma >= MAX_GAMMA)
  if isIdentity then
    if not force and lastAppliedKey == "identity" then
      return true
    end
    local ok, st = ctm.reset()
    state.available = st.available ~= false
    state.blocked = st.blocked == true
    state.r, state.g, state.b = 1.0, 1.0, 1.0
    state.err = st.err
    lastAppliedKey = "identity"
    return ok
  end

  local r, g, b = M.kelvinToRgb(state.temp, state.gamma)
  local key = string.format("%d:%d:%d", round(r * 256), round(g * 256), round(b * 256))
  if not force and key == lastAppliedKey then
    return true
  end

  local ok, st = ctm.set(r, g, b)
  state.available = st.available ~= false
  state.blocked = st.blocked == true
  state.outputs = st.outputs or state.outputs
  state.err = st.err
  if ok then
    state.r, state.g, state.b = st.r or r, st.g or g, st.b or b
    lastAppliedKey = key
  else
    lastAppliedKey = nil
    util.log("warn", "nightlight CTM apply failed: %s", tostring(st.err or "unknown"))
  end
  return ok
end

local function evaluateAuto(forceApply)
  local dusk, dawn = effectiveTimes()
  state.effective_start = dusk
  state.effective_stop = dawn

  if not state.auto then
    state.auto_phase = "manual"
    state.auto_progress = 0
    return false
  end

  local now = os.date("*t")
  local nowMin = now.hour * 60 + now.min + (now.sec / 60.0)
  local newTemp, phase, prog = M.computeAutoAt(
    nowMin, dusk, dawn, state.transition_min, state.day_temp, state.night_temp
  )

  local changed = (state.temp ~= newTemp)
    or (state.auto_phase ~= phase)
    or (state.auto_progress ~= round(prog * 100))

  state.temp = newTemp
  state.auto_phase = phase
  state.auto_progress = round(prog * 100)

  if state.enabled then
    applyCtm(forceApply)
  elseif forceApply then
    applyCtm(true)
  end

  return changed
end

local function autoTick()
  autoTimer = nil
  if state.auto then
    local changed = evaluateAuto(false)
    if changed then notify() end
  end
  if backendRef then
    autoTimer = backendRef:add_timer(30000, autoTick)
  end
end

local function updateSunTimes(wst)
  if type(wst) ~= "table" or type(wst.daily) ~= "table" or not wst.daily[1] then return end
  local d1 = wst.daily[1]
  local sunset = parseMinutes(d1.sunset) and d1.sunset or nil
  local sunrise = parseMinutes(d1.sunrise) and d1.sunrise or nil
  if sunset and sunrise and (sunset ~= state.sun_dusk or sunrise ~= state.sun_dawn) then
    state.sun_dusk = sunset
    state.sun_dawn = sunrise
    if state.auto and state.auto_source == "sun" then
      evaluateAuto(false)
      notify()
    end
  end
end

function M.get()
  return state
end

function M.isFiltering()
  return state.enabled and (state.temp < MAX_TEMP or state.gamma < MAX_GAMMA)
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "nightlight listener: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then table.remove(listeners, i); return end
    end
  end
end

function M.setEnabled(on)
  state.enabled = on == true
  if state.auto then
    evaluateAuto(true)
  else
    applyCtm(true)
  end
  savePersisted()
  notify()
  return state.enabled
end

function M.toggle()
  return M.setEnabled(not state.enabled)
end

function M.setTemp(kelvin, autoEnable)
  kelvin = clamp(round(kelvin), MIN_TEMP, MAX_TEMP)
  -- Manual temperature adjustment leaves auto mode so the user's pick sticks.
  state.auto = false
  state.auto_phase = "manual"
  state.auto_progress = 0
  state.temp = kelvin
  if autoEnable and not state.enabled then
    state.enabled = true
  end
  if state.enabled then
    applyCtm(false)
  end
  savePersisted()
  notify()
  return state.temp
end

function M.adjustTemp(delta, autoEnable)
  return M.setTemp(state.temp + (delta or 0), autoEnable)
end

function M.setGamma(pct, autoEnable)
  pct = clamp(round(pct), MIN_GAMMA, MAX_GAMMA)
  state.gamma = pct
  if autoEnable and not state.enabled then
    state.enabled = true
  end
  if state.enabled then
    applyCtm(false)
  end
  savePersisted()
  notify()
  return state.gamma
end

function M.adjustGamma(delta, autoEnable)
  return M.setGamma(state.gamma + (delta or 0), autoEnable)
end

function M.resetDefaults()
  state.temp = cfg.temp or 3500
  state.gamma = cfg.gamma or 100
  state.day_temp = cfg.day_temp or 6500
  state.night_temp = cfg.night_temp or 3500
  state.transition_min = cfg.transition_min or 60
  if state.auto then
    evaluateAuto(true)
  elseif state.enabled then
    applyCtm(true)
  end
  savePersisted()
  notify()
end

function M.setAuto(enabled)
  state.auto = enabled == true
  if state.auto then
    state.enabled = true
    evaluateAuto(true)
  else
    state.auto_phase = "manual"
    state.auto_progress = 0
    if state.enabled then applyCtm(false) end
  end
  savePersisted()
  notify()
  return state.auto
end

function M.toggleAuto()
  return M.setAuto(not state.auto)
end

function M.setAutoSource(src)
  if src ~= "sun" and src ~= "custom" then return state.auto_source end
  state.auto_source = src
  if state.auto then
    evaluateAuto(false)
  else
    local dusk, dawn = effectiveTimes()
    state.effective_start = dusk
    state.effective_stop = dawn
  end
  savePersisted()
  notify()
  return state.auto_source
end

function M.toggleAutoSource()
  return M.setAutoSource(state.auto_source == "sun" and "custom" or "sun")
end

function M.setDayTemp(kelvin)
  state.day_temp = clamp(round(kelvin), MIN_TEMP, MAX_TEMP)
  if state.auto then evaluateAuto(false) end
  savePersisted()
  notify()
  return state.day_temp
end

function M.adjustDayTemp(delta)
  return M.setDayTemp(state.day_temp + (delta or 0))
end

function M.setNightTemp(kelvin)
  state.night_temp = clamp(round(kelvin), MIN_TEMP, MAX_TEMP)
  if state.auto then evaluateAuto(false) end
  savePersisted()
  notify()
  return state.night_temp
end

function M.adjustNightTemp(delta)
  return M.setNightTemp(state.night_temp + (delta or 0))
end

function M.setTransitionMin(mins)
  state.transition_min = clamp(round(mins), MIN_RAMP, MAX_RAMP)
  if state.auto then evaluateAuto(false) end
  savePersisted()
  notify()
  return state.transition_min
end

function M.adjustTransitionMin(delta)
  return M.setTransitionMin(state.transition_min + (delta or 0))
end

function M.shiftSchedule(which, deltaMinutes)
  -- Adjusting start/stop explicitly switches source to "custom" so changes take effect immediately.
  state.auto_source = "custom"
  local key = which == "start" and "schedule_start" or "schedule_stop"
  local cur = parseMinutes(state[key]) or (which == "start" and 18 * 60 + 30 or 6 * 60 + 30)
  state[key] = formatMinutes(cur + deltaMinutes)
  if state.auto then
    evaluateAuto(false)
  else
    local dusk, dawn = effectiveTimes()
    state.effective_start = dusk
    state.effective_stop = dawn
  end
  savePersisted()
  notify()
end

function M.reapply()
  if state.enabled then
    applyCtm(true)
    notify()
  end
end

function M.formatWindow()
  local dusk, dawn = effectiveTimes()
  return util.formatClock(dusk, state.format_24h)
    .. " - "
    .. util.formatClock(dawn, state.format_24h)
end

function M.phaseLabel()
  if not state.auto then return "Manual" end
  if state.auto_phase == "dusk" then
    return string.format("Auto · Warming (%d%%)", state.auto_progress)
  elseif state.auto_phase == "dawn" then
    return string.format("Auto · Cooling (%d%%)", 100 - state.auto_progress)
  elseif state.auto_phase == "night" then
    return "Auto · Night"
  else
    return "Auto · Day"
  end
end

function M.configure(opts, previous)
  local liveChanged = false
  for _, key in ipairs({"enabled", "auto", "auto_source", "temp", "gamma", "day_temp",
      "night_temp", "transition_min", "schedule_start", "schedule_stop"}) do
    if opts[key] ~= previous[key] then
      state[key] = opts[key]
      liveChanged = true
    end
  end
  cfg = util.merge(cfg, opts)
  state.format_24h = cfg.format_24h == true
  if liveChanged then
    if state.auto then
      evaluateAuto(true)
    else
      evaluateAuto(false) -- refresh the effective schedule and clear the auto phase
      applyCtm(true)
    end
  end
  if liveChanged or (opts.persist and not previous.persist) then savePersisted() end
  notify()
end

function M.init(backend, opts)
  backendRef = backend
  if type(opts) == "table" then
    for k, v in pairs(opts) do
      if v ~= nil then cfg[k] = v end
    end
  end

  state.format_24h = cfg.format_24h == true
  state.enabled = cfg.enabled == true
  state.temp = clamp(round(cfg.temp or 3500), MIN_TEMP, MAX_TEMP)
  state.gamma = clamp(round(cfg.gamma or 100), MIN_GAMMA, MAX_GAMMA)
  state.auto = cfg.auto == true
  state.auto_source = (cfg.auto_source == "custom") and "custom" or "sun"
  state.day_temp = clamp(round(cfg.day_temp or 6500), MIN_TEMP, MAX_TEMP)
  state.night_temp = clamp(round(cfg.night_temp or 3500), MIN_TEMP, MAX_TEMP)
  state.transition_min = clamp(round(cfg.transition_min or 60), MIN_RAMP, MAX_RAMP)
  if parseMinutes(cfg.schedule_start) then state.schedule_start = cfg.schedule_start end
  if parseMinutes(cfg.schedule_stop) then state.schedule_stop = cfg.schedule_stop end

  local saved = loadPersisted()
  if saved then
    if type(saved.enabled) == "boolean" then state.enabled = saved.enabled end
    if type(saved.temp) == "number" then state.temp = clamp(round(saved.temp), MIN_TEMP, MAX_TEMP) end
    if type(saved.gamma) == "number" then state.gamma = clamp(round(saved.gamma), MIN_GAMMA, MAX_GAMMA) end
    if type(saved.auto) == "boolean" then state.auto = saved.auto end
    if saved.auto_source == "sun" or saved.auto_source == "custom" then state.auto_source = saved.auto_source end
    if type(saved.day_temp) == "number" then state.day_temp = clamp(round(saved.day_temp), MIN_TEMP, MAX_TEMP) end
    if type(saved.night_temp) == "number" then state.night_temp = clamp(round(saved.night_temp), MIN_TEMP, MAX_TEMP) end
    if type(saved.transition_min) == "number" then state.transition_min = clamp(round(saved.transition_min), MIN_RAMP, MAX_RAMP) end
    if parseMinutes(saved.schedule_start) then state.schedule_start = saved.schedule_start end
    if parseMinutes(saved.schedule_stop) then state.schedule_stop = saved.schedule_stop end
  end

  if ctm then
    local ok, st = ctm.probe()
    state.available = st.available == true
    state.blocked = st.blocked == true
    state.outputs = st.outputs or 0
    if not ok and st.err then
      state.err = st.err
      util.log("warn", "nightlight probe: %s", st.err)
    end
  else
    state.available = false
    state.err = "native ctm.so unavailable"
  end

  if weather and type(weather.subscribe) == "function" then
    if weatherUnsub then weatherUnsub() end
    weatherUnsub = weather.subscribe(updateSunTimes)
  end

  if state.auto then
    evaluateAuto(true)
  else
    local dusk, dawn = effectiveTimes()
    state.effective_start = dusk
    state.effective_stop = dawn
    if state.enabled then
      applyCtm(true)
    end
  end

  if backendRef then
    if autoTimer then pcall(function() autoTimer:cancel() end) end
    autoTimer = backendRef:add_timer(30000, autoTick)
  end

  notify()
end

M.MIN_TEMP = MIN_TEMP
M.MAX_TEMP = MAX_TEMP
M.MIN_GAMMA = MIN_GAMMA
M.MAX_GAMMA = MAX_GAMMA
M.MIN_RAMP = MIN_RAMP
M.MAX_RAMP = MAX_RAMP

return M
