-- Timer service for ht-shell: multiple named countdown timers shared by
-- every surface (bar chip, desktop card, timer panel, Control Center tab).
-- Plugins read shell.timer.get()/subscribe(); all timing lives here so the
-- surfaces can never disagree. Countdowns run off util.monoMs() deadlines,
-- so pause/resume/extend are simple deadline edits.
local util = require("lib.util")

local M = {}

local MAX_TOTAL_SEC = 99 * 3600 + 59 * 60 + 59
local TICK_MS = 250

local backendRef = nil
local nowMsFn = nil
local notifyFn = nil
local tickTimer = nil
local listeners = {}
local timers = {}
local seq = 0
local lastEmitSig = nil

local function nowMs()
  if nowMsFn then return nowMsFn() end
  return util.monoMs()
end

local function clampTotal(sec)
  sec = math.floor(tonumber(sec) or 0)
  if sec < 1 then return nil end
  if sec > MAX_TOTAL_SEC then sec = MAX_TOTAL_SEC end
  return sec
end

local function sanitizeName(name)
  local s = tostring(name or ""):gsub("%s+", " ")
  s = s:match("^%s*(.-)%s*$") or ""
  local count = utf8.len(s)
  if count and count > 40 then
    s = s:sub(1, utf8.offset(s, 41) - 1)
  end
  return s
end

local function autoName()
  local taken = {}
  for _, t in ipairs(timers) do taken[t.name] = true end
  if not taken["Timer"] then return "Timer" end
  local i = 2
  while taken[("Timer %d"):format(i)] do i = i + 1 end
  return ("Timer %d"):format(i)
end

function M.formatRemaining(sec)
  sec = math.floor(tonumber(sec) or 0)
  if sec < 0 then sec = 0 end
  if sec < 3600 then
    return ("%d:%02d"):format(sec // 60, sec % 60)
  end
  return ("%d:%02d:%02d"):format(sec // 3600, (sec % 3600) // 60, sec % 60)
end

local function remainingMs(t, now)
  if t.status == "running" then return math.max(t.ends_at_ms - now, 0) end
  if t.status == "paused" then return math.max(t.remaining_ms, 0) end
  return 0
end

local function snapshotTimer(t, now)
  local rem_ms = remainingMs(t, now)
  local rem_sec = math.ceil(rem_ms / 1000)
  if t.status == "running" and rem_sec < 1 and rem_ms > 0 then rem_sec = 1 end
  local total = t.total_sec
  local elapsed = total - rem_sec
  if elapsed < 0 then elapsed = 0 end
  if elapsed > total then elapsed = total end
  return {
    id = t.id,
    name = t.name,
    status = t.status,
    total_sec = total,
    remaining_sec = rem_sec,
    elapsed_sec = elapsed,
    progress = total > 0 and (elapsed / total) or 0,
    remaining_label = M.formatRemaining(rem_sec),
    total_label = M.formatRemaining(total),
    ends_at_wall = t.status == "running" and (os.time() + rem_sec) or nil,
  }
end

local function statusRank(t)
  if t.status == "done" then return 1 end
  if t.status == "running" then return 2 end
  return 3
end

function M.get()
  local now = nowMs()
  local list, running, paused, done = {}, 0, 0, 0
  local nextTimer = nil
  for _, t in ipairs(timers) do
    local snap = snapshotTimer(t, now)
    list[#list + 1] = { snap = snap, rank = statusRank(t), seq = t.id }
    if t.status == "running" then
      running = running + 1
      if not nextTimer or snap.remaining_sec < nextTimer.remaining_sec then
        nextTimer = snap
      end
    elseif t.status == "paused" then
      paused = paused + 1
    else
      done = done + 1
    end
  end
  -- Finished first (needs attention), then soonest running, then paused.
  table.sort(list, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.rank == 1 then return a.seq > b.seq end
    if a.snap.remaining_sec ~= b.snap.remaining_sec then
      return a.snap.remaining_sec < b.snap.remaining_sec
    end
    return a.seq < b.seq
  end)
  local out = {}
  for i, entry in ipairs(list) do out[i] = entry.snap end
  return {
    timers = out,
    count = #out,
    running = running,
    paused = paused,
    done = done,
    next = nextTimer,
  }
end

local function signature(st)
  local parts = {}
  for i, t in ipairs(st.timers) do
    parts[i] = t.id .. ":" .. t.status .. ":" .. t.remaining_sec
  end
  return table.concat(parts, ",")
end

local function emit(force)
  local st = M.get()
  local sig = signature(st)
  if not force and sig == lastEmitSig then return st end
  lastEmitSig = sig
  local copy = {}
  for i, fn in ipairs(listeners) do copy[i] = fn end
  for _, fn in ipairs(copy) do pcall(fn, st) end
  return st
end

-- Force a repaint with unchanged state (e.g. after a form validation error).
function M.refresh()
  return emit(true)
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, M.get())
  if not ok then util.log("error", "timer subscriber init: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        return
      end
    end
  end
end

local function findTimer(id)
  id = tonumber(id)
  if not id then return nil end
  for i, t in ipairs(timers) do
    if t.id == id then return t, i end
  end
  return nil
end

local function defaultNotify(snap)
  local ok, notifications = pcall(require, "lib.notifications")
  if not ok or not notifications.push then return end
  local summary = snap.name ~= "Timer" and (snap.name .. " finished") or "Timer finished"
  pcall(notifications.push, {
    summary = summary,
    body = "Duration " .. snap.total_label,
  })
end

local tick

local function anyRunning()
  for _, t in ipairs(timers) do
    if t.status == "running" then return true end
  end
  return false
end

local function ensureTick()
  if tickTimer or not backendRef or not anyRunning() then return end
  tickTimer = backendRef:add_timer(TICK_MS, tick)
end

local function finishTimer(t, now)
  t.status = "done"
  t.remaining_ms = 0
  t.ends_at_ms = nil
  local snap = snapshotTimer(t, now)
  if notifyFn then
    pcall(notifyFn, snap)
  else
    defaultNotify(snap)
  end
end

tick = function()
  tickTimer = nil
  local now = nowMs()
  for _, t in ipairs(timers) do
    if t.status == "running" and t.ends_at_ms <= now then
      finishTimer(t, now)
    end
  end
  emit(false)
  ensureTick()
end

function M.start(name, seconds)
  local total = clampTotal(seconds)
  if not total then return nil, "Duration must be at least 1 second." end
  local clean = sanitizeName(name)
  if clean == "" then clean = autoName() end
  seq = seq + 1
  local t = {
    id = seq,
    name = clean,
    total_sec = total,
    status = "running",
    ends_at_ms = nowMs() + total * 1000,
    remaining_ms = total * 1000,
  }
  timers[#timers + 1] = t
  ensureTick()
  local st = emit(true)
  for _, snap in ipairs(st.timers) do
    if snap.id == t.id then return snap end
  end
  return snapshotTimer(t, nowMs())
end

function M.pause(id)
  local t = findTimer(id)
  if not t or t.status ~= "running" then return false end
  local now = nowMs()
  if t.ends_at_ms <= now then
    finishTimer(t, now)
  else
    t.remaining_ms = t.ends_at_ms - now
    t.ends_at_ms = nil
    t.status = "paused"
  end
  emit(true)
  return true
end

function M.resume(id)
  local t = findTimer(id)
  if not t or t.status ~= "paused" then return false end
  t.ends_at_ms = nowMs() + t.remaining_ms
  t.status = "running"
  ensureTick()
  emit(true)
  return true
end

function M.toggle(id)
  local t = findTimer(id)
  if not t then return false end
  if t.status == "running" then return M.pause(id) end
  if t.status == "paused" then return M.resume(id) end
  return false
end

function M.extend(id, deltaSec)
  local t = findTimer(id)
  local delta = math.floor(tonumber(deltaSec) or 0)
  if not t or delta == 0 then return false end
  local now = nowMs()
  if t.status == "done" then
    -- Extending a finished timer revives it with the added time.
    if delta < 1 then return false end
    local total = clampTotal(delta)
    t.total_sec = total
    t.remaining_ms = total * 1000
    t.ends_at_ms = now + total * 1000
    t.status = "running"
  elseif t.status == "running" then
    t.ends_at_ms = t.ends_at_ms + delta * 1000
    local newTotal = clampTotal(t.total_sec + delta)
    if newTotal then
      t.total_sec = newTotal
      -- Keep remaining within the (clamped) total on huge extends.
      local maxEnds = now + newTotal * 1000
      if t.ends_at_ms > maxEnds then t.ends_at_ms = maxEnds end
    end
    if t.ends_at_ms <= now then finishTimer(t, now) end
  else
    t.remaining_ms = math.max(t.remaining_ms + delta * 1000, 0)
    local newTotal = clampTotal(t.total_sec + delta)
    if newTotal then
      t.total_sec = newTotal
      if t.remaining_ms > newTotal * 1000 then t.remaining_ms = newTotal * 1000 end
    end
    if t.remaining_ms <= 0 then finishTimer(t, now) end
  end
  ensureTick()
  emit(true)
  return true
end

function M.restart(id)
  local t = findTimer(id)
  if not t then return false end
  t.remaining_ms = t.total_sec * 1000
  t.ends_at_ms = nowMs() + t.remaining_ms
  t.status = "running"
  ensureTick()
  emit(true)
  return true
end

function M.cancel(id)
  local _, i = findTimer(id)
  if not i then return false end
  table.remove(timers, i)
  emit(true)
  return true
end

function M.dismiss(id)
  local t = findTimer(id)
  if not t or t.status ~= "done" then return false end
  return M.cancel(id)
end

function M.clearFinished()
  local removed = false
  for i = #timers, 1, -1 do
    if timers[i].status == "done" then
      table.remove(timers, i)
      removed = true
    end
  end
  if removed then emit(true) end
  return removed
end

function M.clear()
  if #timers == 0 then return false end
  timers = {}
  emit(true)
  return true
end

function M.init(backend, opts)
  backendRef = backend
  if type(opts) == "table" then
    nowMsFn = opts.nowMs
    notifyFn = opts.notify
  end
  ensureTick()
end

return M
