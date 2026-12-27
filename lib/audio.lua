-- Audio service for ht-shell: PipeWire / WirePlumber control via wpctl.
-- Tracks default output sink, default input source, all sinks/sources, and active app streams.
-- Provides nonblocking async refresh, serialized mutations, coalesced slider/scroll writes,
-- optimistic state updates with stale-snapshot protection, and recovery on failure.
local util = require("lib.util")
local process = require("lib.process")
local nativeOk, native = pcall(require, "subprocess")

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
-- Event-driven watcher: long-lived pw-mon instead of forking wpctl every poll tick.
local watcherJob, watcherFd, watcherActive = nil, nil, false
local watcherRestartTimer, watcherDebounceTimer, watcherTail = nil, nil, ""
local panelOpen = false
local lastSig = nil
local listeners = {}
local feedbackListeners = {}

local queue, batchTimer = {}, nil
local busy, refreshWanted, forceWanted = false, false, false
local revision = 0
local MAX_QUEUE, BATCH_MS, TIMEOUT_MS = 64, 35, 1500

function M.truncate(s, maxLen)
  if not s then return "" end
  return util.truncate(tostring(s), maxLen)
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
  if n and n > 0 and n <= 0xffffffff and n == math.floor(n) then
    return string.format("%d", n)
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

local function applyStreamVolumesOutput(streams, out)
  if not out or out == "" then return end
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

local function commitState(nextState, forceNotify)
  local sig = computeSig(nextState)
  state = nextState
  if forceNotify or sig ~= lastSig then
    lastSig = sig
    notify()
  end
end

local pump

local function readSnapshot(forceNotify)
  busy = true
  local startedAt = revision
  local function finish(nextState)
    if startedAt == revision then commitState(nextState, forceNotify) end
    busy = false
    pump()
  end
  process.run(ctx.backend, { "wpctl", "status" }, { timeout_ms = TIMEOUT_MS }, function(out)
    local nextState = parseWpctlStatus(out)
    if startedAt ~= revision or not panelOpen or #nextState.streams == 0 then
      finish(nextState)
      return
    end
    -- Preserve the mixer details path without blocking or spawning in parallel.
    -- Arguments are passed positionally, never interpolated into the script.
    local argv = { "sh", "-c", [[for id do
      printf '%s\t' "$id"; wpctl get-volume "$id" || echo
    done]], "ht-shell-audio" }
    for i = 1, math.min(#nextState.streams, 64) do
      argv[#argv + 1] = tostring(nextState.streams[i].id)
    end
    process.run(ctx.backend, argv, { timeout_ms = TIMEOUT_MS }, function(volumes)
      applyStreamVolumesOutput(nextState.streams, volumes)
      finish(nextState)
    end)
  end)
end

local schedulePoll -- forward: defined below watcher

local function chunkRelevant(text)
  return text:find('media.class = "Audio/', 1, true) ~= nil
    or text:find("PipeWire:Interface:Metadata", 1, true) ~= nil
    or text:find("default.audio.sink", 1, true) ~= nil
    or text:find("default.audio.source", 1, true) ~= nil
end

local function scheduleWatcherRefresh()
  if watcherDebounceTimer then watcherDebounceTimer:cancel() end
  if not ctx or not ctx.backend then return end
  watcherDebounceTimer = ctx.backend:add_timer(200, function()
    watcherDebounceTimer = nil
    M.refresh(false)
  end)
end

local function stopWatcher()
  if watcherDebounceTimer then watcherDebounceTimer:cancel(); watcherDebounceTimer = nil end
  local job, fd, backend = watcherJob, watcherFd, ctx and ctx.backend
  watcherJob, watcherFd, watcherActive, watcherTail = nil, nil, false, ""
  if job then
    pcall(function() native.kill(job) end)
    if backend and backend.add_idle and fd then
      backend:add_idle(function()
        pcall(function() backend:remove_fd(fd) end)
      end)
    end
  end
end

local function scheduleWatcherRestart()
  if watcherRestartTimer or not ctx or not ctx.backend then return end
  watcherRestartTimer = ctx.backend:add_timer(5000, function()
    watcherRestartTimer = nil
    M._startWatcher()
  end)
end

function M._startWatcher()
  if watcherActive or not nativeOk or not ctx or not ctx.backend then return end
  if cfg.event_watcher == false then return end
  local backend = ctx.backend
  if not (backend.add_fd and backend.remove_fd and backend.add_idle) then return end
  local job, err = native.spawn({ "pw-mon", "-N" })
  if not job then
    util.log("warn", "audio watcher spawn failed: %s; using polling", tostring(err))
    schedulePoll()
    return
  end
  local fd = native.fd(job)
  if not fd or fd < 0 then
    pcall(function() native.kill(job) end)
    schedulePoll()
    return
  end
  watcherJob, watcherFd, watcherTail = job, fd, ""
  local ok, attachErr = pcall(backend.add_fd, backend, fd, function()
    if watcherJob ~= job then return end
    local relevant = false
    for _ = 1, 8 do
      local chunk, readErr = native.read(job, 32768)
      if chunk == false then break end -- EAGAIN: drained for now
      if chunk == "" or readErr then
        -- EOF / child died: detach after dispatch, then restart with backoff.
        watcherJob, watcherFd, watcherActive = nil, nil, false
        backend:add_idle(function()
          pcall(function() backend:remove_fd(fd) end)
          pcall(function() native.kill(job) end)
        end)
        schedulePoll()
        scheduleWatcherRestart()
        return
      end
      local text = watcherTail .. chunk
      watcherTail = text:sub(-64)
      if chunkRelevant(text) then relevant = true end
    end
    if relevant then scheduleWatcherRefresh() end
  end)
  if not ok then
    watcherJob, watcherFd, watcherActive = nil, nil, false
    pcall(function() native.kill(job) end)
    util.log("warn", "Could not attach audio watcher: %s; using polling", tostring(attachErr))
    schedulePoll()
    return
  end
  watcherActive = true
  -- Drain whatever pw-mon already emitted so its fd does not stay readable.
  scheduleWatcherRefresh()
end


function M.refresh(forceNotify)
  if not (ctx and ctx.backend) then return state end
  refreshWanted = true
  forceWanted = forceWanted or forceNotify == true
  pump()
  return state
end

schedulePoll = function()
  if pollTimer then
    pcall(function() pollTimer:cancel() end)
    pollTimer = nil
  end
  if not ctx or not ctx.backend then return end
  local ms
  if watcherActive then
    -- Safety net only; pw-mon events drive normal refreshes.
    ms = panelOpen and 5000 or 30000
  else
    ms = panelOpen and (cfg.panel_poll_ms or 1000) or (cfg.poll_ms or 2000)
  end
  pollTimer = ctx.backend:add_timer(ms, function()
    pollTimer = nil
    M.refresh(false)
    schedulePoll()
  end)
end

function M.configure(opts)
  local wasWatching = watcherActive
  cfg = util.merge(cfg, opts)
  if cfg.event_watcher == false and wasWatching then stopWatcher() end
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
  M._startWatcher()
  if not watcherActive then schedulePoll() else schedulePoll() end
end

function M.get()
  return state
end

local function notifyFeedback(sink)
  if not sink then return end
  for fn in pairs(feedbackListeners) do
    local ok, err = pcall(fn, sink)
    if not ok then
      util.log("error", "audio feedback listener: %s", tostring(err))
    end
  end
end

function M.subscribe(fn)
  listeners[fn] = true
  pcall(fn, state)
  return function() listeners[fn] = nil end
end

function M.onFeedback(fn)
  feedbackListeners[fn] = true
  return function() feedbackListeners[fn] = nil end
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

local function findTargetItems(t)
  local items = {}
  if t == "@DEFAULT_AUDIO_SINK@" then
    if state.sink then items[#items + 1] = state.sink end
  elseif t == "@DEFAULT_AUDIO_SOURCE@" then
    if state.source then items[#items + 1] = state.source end
  else
    local id = tonumber(t)
    if id then
      for _, list in ipairs({ state.sinks, state.sources, state.streams }) do
        for _, item in ipairs(list or {}) do
          if item.id == id then
            items[#items + 1] = item
          end
        end
      end
    end
  end
  return items
end

local function applyOptimisticVolume(t, clamped)
  local maxPct = math.floor((cfg.max_volume or 1.5) * 100 + 0.5)
  local vol = clamped / 100
  local updated = false
  local sinkAtBound = false
  for _, item in ipairs(findTargetItems(t)) do
    if item == state.sink and item.percent == clamped and (clamped == 0 or clamped == maxPct) then
      sinkAtBound = true
    end
    item.percent = clamped
    item.volume = vol
    updated = true
  end
  if updated then
    local sig = computeSig(state)
    if sig ~= lastSig then
      lastSig = sig
      notify()
    elseif sinkAtBound and state.sink then
      notifyFeedback(state.sink)
    end
  end
end

local function applyOptimisticAdjust(t, deltaPct)
  local maxPct = math.floor((cfg.max_volume or 1.5) * 100 + 0.5)
  local updated = false
  local sinkAtBound = false
  for _, item in ipairs(findTargetItems(t)) do
    if type(item.percent) == "number" then
      local prev = item.percent
      local clamped = math.max(0, math.min(maxPct, math.floor(prev + deltaPct + 0.5)))
      if item == state.sink and clamped == prev
          and ((clamped == 0 and deltaPct < 0) or (clamped == maxPct and deltaPct > 0)) then
        sinkAtBound = true
      end
      item.percent = clamped
      item.volume = clamped / 100
      updated = true
    end
  end
  if updated then
    local sig = computeSig(state)
    if sig ~= lastSig then
      lastSig = sig
      notify()
    elseif sinkAtBound and state.sink then
      notifyFeedback(state.sink)
    end
  end
end

local function applyOptimisticMute(t, muted)
  local updated = false
  for _, item in ipairs(findTargetItems(t)) do
    local nextMuted = muted
    if nextMuted == nil then
      nextMuted = not (item.muted == true)
    end
    item.muted = nextMuted
    updated = true
  end
  if updated then
    local sig = computeSig(state)
    if sig ~= lastSig then
      lastSig = sig
      notify()
    end
  end
end

local function applyOptimisticDefault(id)
  local numId = tonumber(id)
  if not numId then return end
  local updated = false
  for _, item in ipairs(state.sinks or {}) do
    if item.id == numId then
      for _, s in ipairs(state.sinks) do s.is_default = (s.id == numId) end
      state.sink = item
      updated = true
      break
    end
  end
  if not updated then
    for _, item in ipairs(state.sources or {}) do
      if item.id == numId then
        for _, s in ipairs(state.sources) do s.is_default = (s.id == numId) end
        state.source = item
        updated = true
        break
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

local function commandFor(job)
  if job.kind == "volume" then
    return { "wpctl", "set-volume", job.target, string.format("%.2f", job.value / 100) }
  elseif job.kind == "adjust" then
    local limit = string.format("%.2f", job.limit)
    local relative = string.format("%g%%%s", math.abs(job.value), job.value > 0 and "+" or "-")
    return { "wpctl", "set-volume", "-l", limit, job.target, relative }
  elseif job.kind == "mute" then
    local value = job.value == nil and "toggle" or (job.value and "1" or "0")
    return { "wpctl", "set-mute", job.target, value }
  end
  return { "wpctl", "set-default", job.target }
end

pump = function()
  if busy or batchTimer then return end
  local job = table.remove(queue, 1)
  if job then
    busy = true
    process.run(ctx.backend, commandFor(job), { timeout_ms = TIMEOUT_MS }, function(_, err)
      if err then util.log("warn", "audio %s failed: %s", job.kind, err) end
      busy = false
      pump()
    end)
  elseif refreshWanted then
    local force = forceWanted
    refreshWanted, forceWanted = false, false
    readSnapshot(force)
  end
end

local function enqueue(job, optimistic)
  if not (ctx and ctx.backend) then return false end
  local tail = queue[#queue]
  local canBatch = job.kind == "volume" or job.kind == "adjust"
  if canBatch and tail and tail.target == job.target and tail.kind == job.kind
      and (job.kind == "volume" or (tail.limit == job.limit and (tail.value > 0) == (job.value > 0))) then
    -- Opposite-direction scrolls are never combined: intermediate clamping matters.
    tail.value = job.kind == "volume" and job.value or tail.value + job.value
  elseif #queue < MAX_QUEUE then
    queue[#queue + 1] = job
  else
    return false
  end
  revision = revision + 1
  refreshWanted = true
  if canBatch and not batchTimer and not busy then
    batchTimer = ctx.backend:add_timer(BATCH_MS, function()
      batchTimer = nil
      pump()
    end)
  elseif not canBatch and batchTimer then
    batchTimer:cancel()
    batchTimer = nil
  end
  optimistic()
  pump()
  return true
end

function M.setVolume(target, pct)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  local value = tonumber(pct) or 0
  if value ~= value or math.abs(value) == math.huge then return false end
  local maxPct = math.floor(M.maxVolume() * 100 + 0.5)
  local clamped = math.max(0, math.min(maxPct, math.floor(value + 0.5)))
  return enqueue({ kind = "volume", target = t, value = clamped }, function()
    applyOptimisticVolume(t, clamped)
  end)
end

function M.adjustVolume(target, deltaPct)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  local d = tonumber(deltaPct) or 0
  if d ~= d or math.abs(d) == math.huge then return false end
  if d == 0 then return true end
  return enqueue({ kind = "adjust", target = t, value = d, limit = M.maxVolume() }, function()
    applyOptimisticAdjust(t, d)
  end)
end

local function setMute(target, muted)
  local t = validTarget(target or "@DEFAULT_AUDIO_SINK@")
  if not t then return false end
  return enqueue({ kind = "mute", target = t, value = muted }, function()
    applyOptimisticMute(t, muted)
  end)
end

function M.toggleMute(target) return setMute(target, nil) end
function M.setMute(target, muted) return setMute(target, muted == true) end

function M.setDefault(id)
  local t = validTarget(id)
  if not t or t:sub(1, 1) == "@" then return false end
  return enqueue({ kind = "default", target = t }, function()
    applyOptimisticDefault(t)
  end)
end

return M
