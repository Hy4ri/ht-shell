-- Audio service for ht-shell: PipeWire / WirePlumber control via wpctl.
-- Tracks default output sink, default input source, all sinks/sources, and active app streams.
-- Provides instant refresh after local mutations and lightweight diffed polling.
local util = require("lib.util")

local M = {}

local state = {
  available = false,
  sink = nil,
  source = nil,
  sinks = {},
  sources = {},
  streams = {},
}

local cfg = {
  poll_ms = 2000,
  panel_poll_ms = 1000,
  step = 5,
  max_volume = 1.5, -- 150% max (1.0 = 100%)
}

local ctx = nil
local pollTimer = nil
local volumeTimers = {}
local pendingVolumes = {}
local refreshTimer = nil
local panelOpen = false
local lastSig = nil
local listeners = {}

function M.truncate(s, maxLen)
  if not s then return "" end
  if not maxLen or maxLen <= 0 or #s <= maxLen then return s end
  if maxLen <= 3 then return s:sub(1, maxLen) end
  return s:sub(1, maxLen - 2) .. ".."
end

function M.maxVolume()
  return cfg.max_volume or 1.5
end

function M.step()
  return cfg.step or 5
end

local function validTarget(target)
  if target == "@DEFAULT_AUDIO_SINK@" or target == "@DEFAULT_AUDIO_SOURCE@" then
    return target
  end
  local n = tonumber(target)
  if n and n > 0 and n == math.floor(n) then
    return tostring(n)
  end
  return nil
end

local function parseEndpointLine(line)
  local idStr, rest = line:match("(%d+)%.%s+(.+)$")
  if not idStr then return nil end
  local id = tonumber(idStr)
  local isDefault = line:match("%*%s+" .. idStr .. "%.") ~= nil

  local name, volBlock = rest:match("^(.-)%s*%[vol:%s*([^%]]+)%]%s*$")
  local vol, muted = 1.0, false
  if name and volBlock then
    vol = tonumber(volBlock:match("([%d%.]+)")) or 0
    muted = volBlock:find("MUTED", 1, true) ~= nil
  else
    name = rest:gsub("%s+$", "")
  end

  return {
    id = id,
    name = name:gsub("%s+$", ""),
    volume = vol,
    percent = math.floor(vol * 100 + 0.5),
    muted = muted,
    is_default = isDefault,
  }
end

local function fetchStreamVolumes(streams)
  if #streams == 0 then return end
  local ids = {}
  for _, st in ipairs(streams) do
    ids[#ids + 1] = tostring(st.id)
  end
  local cmd = "for id in " .. table.concat(ids, " ")
    .. "; do printf '%s\\t' \"$id\"; wpctl get-volume \"$id\" 2>/dev/null || echo; done"
  local out = util.capture(cmd)
  local byId = {}
  for _, st in ipairs(streams) do byId[st.id] = st end
  for line in (out .. "\n"):gmatch("([^\n]*)\n") do
    local idStr, rest = line:match("^(%d+)\t(.*)$")
    local st = idStr and byId[tonumber(idStr)]
    if st and rest then
      local v = tonumber(rest:match("Volume:%s*([%d%.]+)"))
      if v then
        st.volume = v
        st.percent = math.floor(v * 100 + 0.5)
      end
      st.muted = rest:find("MUTED", 1, true) ~= nil
    end
  end
end

local function parseWpctlStatus(out)
  if not out or out == "" or not out:find("Audio", 1, true) then
    return {
      available = false,
      sink = nil,
      source = nil,
      sinks = {},
      sources = {},
      streams = {},
    }
  end

  local sinks, sources, streams = {}, {}, {}
  local defaultSink, defaultSource = nil, nil
  local section = nil
  local sub = nil
  local currentStream = nil

  for line in (out .. "\n"):gmatch("([^\n]*)\n") do
    local top = line:match("^([A-Za-z][A-Za-z0-9_%-]*)%s*$")
    if top then
      section = top
      sub = nil
      currentStream = nil
    elseif section == "Audio" then
      local subName = line:match("[%s\128-\255]+(Devices|Sinks|Sources|Filters|Streams):%s*$")
        or line:match("(Devices):%s*$")
        or line:match("(Sinks):%s*$")
        or line:match("(Sources):%s*$")
        or line:match("(Filters):%s*$")
        or line:match("(Streams):%s*$")
      if subName then
        sub = subName
        currentStream = nil
      elseif sub == "Sinks" then
        local item = parseEndpointLine(line)
        if item then
          sinks[#sinks + 1] = item
          if item.is_default then defaultSink = item end
        end
      elseif sub == "Sources" then
        local item = parseEndpointLine(line)
        if item then
          sources[#sources + 1] = item
          if item.is_default then defaultSource = item end
        end
      elseif sub == "Streams" then
        local idStr, rest = line:match("(%d+)%.%s+(.+)$")
        if idStr and rest then
          if rest:find("[<>]") then
            if currentStream and rest:find("[active]", 1, true) then
              currentStream.active = true
            end
          else
            local name = rest:gsub("%s+$", "")
            currentStream = {
              id = tonumber(idStr),
              name = name,
              volume = 1.0,
              percent = 100,
              muted = false,
              active = false,
            }
            streams[#streams + 1] = currentStream
          end
        end
      end
    end
  end

  if not defaultSink and #sinks > 0 then defaultSink = sinks[1] end
  if not defaultSource and #sources > 0 then defaultSource = sources[1] end

  if panelOpen and #streams > 0 then
    fetchStreamVolumes(streams)
  end

  return {
    available = true,
    sink = defaultSink,
    source = defaultSource,
    sinks = sinks,
    sources = sources,
    streams = streams,
  }
end

local function computeSig(st)
  local parts = { st.available and "1" or "0" }
  local function addList(tag, list)
    parts[#parts + 1] = tag
    for _, x in ipairs(list or {}) do
      parts[#parts + 1] = string.format(
        "%d:%s:%d:%s:%s:%s",
        x.id or 0,
        x.name or "",
        x.percent or 0,
        x.muted and "M" or "",
        x.is_default and "D" or "",
        x.active and "A" or ""
      )
    end
  end
  addList("S", st.sinks)
  addList("I", st.sources)
  addList("A", st.streams)
  return table.concat(parts, "|")
end

local function notify()
  for fn in pairs(listeners) do
    local ok, err = pcall(fn, state)
    if not ok then
      util.log("error", "audio listener: %s", tostring(err))
    end
  end
end

function M.refresh(forceNotify)
  local out = util.capture("wpctl status 2>/dev/null")
  local nextState = parseWpctlStatus(out)
  local sig = computeSig(nextState)
  state = nextState
  if forceNotify or sig ~= lastSig then
    lastSig = sig
    notify()
  end
  return state
end

local function schedulePoll()
  if pollTimer then
    pcall(function() pollTimer:cancel() end)
    pollTimer = nil
  end
  if not ctx or not ctx.backend then return end
  local ms = panelOpen and (cfg.panel_poll_ms or 1000) or (cfg.poll_ms or 2000)
  pollTimer = ctx.backend:addTimer(ms, function()
    pollTimer = nil
    M.refresh(false)
    schedulePoll()
  end)
end

function M.configure(opts)
  cfg = util.merge(cfg, opts)
  schedulePoll()
end

function M.init(appCtx, opts)
  ctx = appCtx
  if type(opts) == "table" then
    if opts.poll_ms then cfg.poll_ms = opts.poll_ms end
    if opts.panel_poll_ms then cfg.panel_poll_ms = opts.panel_poll_ms end
    if opts.step then cfg.step = opts.step end
    if opts.max_volume then cfg.max_volume = opts.max_volume end
  end
  M.refresh(true)
  schedulePoll()
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[fn] = true
  pcall(fn, state)
  return function() listeners[fn] = nil end
end

function M.setPanelOpen(open)
  local nextOpen = open == true
  if panelOpen == nextOpen then return end
  panelOpen = nextOpen
  if panelOpen then
    M.refresh(true)
  end
  schedulePoll()
end

local function applyOptimisticVolume(t, clamped)
  local vol = clamped / 100
  local updated = false
  if t == "@DEFAULT_AUDIO_SINK@" and state.sink then
    state.sink.percent = clamped
    state.sink.volume = vol
    updated = true
  elseif t == "@DEFAULT_AUDIO_SOURCE@" and state.source then
    state.source.percent = clamped
    state.source.volume = vol
    updated = true
  else
    local id = tonumber(t)
    if id then
      for _, list in ipairs({ state.sinks, state.sources, state.streams }) do
        for _, item in ipairs(list or {}) do
          if item.id == id then
            item.percent = clamped
            item.volume = vol
            updated = true
          end
        end
      end
    end
  end
  if updated then
    local sig = computeSig(state)
    if sig ~= lastSig then
      lastSig = sig
      notify()
    end
  end
end

local function scheduleDeferredRefresh(delayMs)
  if not (ctx and ctx.backend and ctx.backend.addTimer) then return end
  if refreshTimer then
    pcall(function() refreshTimer:cancel() end)
    refreshTimer = nil
  end
  refreshTimer = ctx.backend:addTimer(delayMs or 200, function()
    refreshTimer = nil
    M.refresh(false)
  end)
end

function M.setVolume(target, pct)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  local maxPct = math.floor((cfg.max_volume or 1.5) * 100 + 0.5)
  local clamped = math.max(0, math.min(maxPct, math.floor((tonumber(pct) or 0) + 0.5)))
  local val = string.format("%.2f", clamped / 100)

  applyOptimisticVolume(t, clamped)

  if ctx and ctx.backend and ctx.backend.addTimer then
    pendingVolumes[t] = val
    if not volumeTimers[t] then
      volumeTimers[t] = ctx.backend:addTimer(35, function()
        volumeTimers[t] = nil
        local latest = pendingVolumes[t]
        pendingVolumes[t] = nil
        if latest then
          os.execute(string.format("wpctl set-volume %s %s >/dev/null 2>&1 &", t, latest))
        end
      end)
    end
    scheduleDeferredRefresh(220)
    return true
  end

  os.execute(string.format("wpctl set-volume %s %s >/dev/null 2>&1", t, val))
  M.refresh(false)
  return true
end

function M.adjustVolume(target, deltaPct)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  local d = tonumber(deltaPct) or 0
  if d == 0 then return true end
  local sign = d > 0 and "+" or "-"
  local mag = math.abs(d)
  local lim = string.format("%.2f", cfg.max_volume or 1.5)
  os.execute(string.format("wpctl set-volume -l %s %s %g%%%s >/dev/null 2>&1", lim, t, mag, sign))
  M.refresh(false)
  return true
end

function M.toggleMute(target)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  os.execute(string.format("wpctl set-mute %s toggle >/dev/null 2>&1", t))
  M.refresh(false)
  return true
end

function M.setMute(target, muted)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  os.execute(string.format("wpctl set-mute %s %d >/dev/null 2>&1", t, muted and 1 or 0))
  M.refresh(false)
  return true
end

function M.setDefault(id)
  local t = validTarget(id)
  if not t or t:sub(1, 1) == "@" then return false end
  os.execute(string.format("wpctl set-default %s >/dev/null 2>&1", t))
  M.refresh(false)
  return true
end

return M
