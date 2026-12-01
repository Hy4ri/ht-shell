-- Prayer times service for ht-shell (Aladhan API).
-- Non-blocking async fetcher with per-day disk cache, next-prayer countdown
-- (including rollover to tomorrow's Fajr after Isha), minute-aligned ticks,
-- retry backoff, and pub/sub updates.
local util = require("lib.util")
local weather = require("lib.weather")

local decodeJson = weather._decodeJson
local encodeJson = weather._encodeJson

local M = {}

local FETCH_TIMEOUT_MS = 16000
local POLL_INTERVAL_MS = 120

local PRAYER_ORDER = {
  { key = "Fajr",    name = "Fajr",    is_fard = true },
  { key = "Sunrise", name = "Sunrise", is_fard = false },
  { key = "Dhuhr",   name = "Dhuhr",   is_fard = true },
  { key = "Asr",     name = "Asr",     is_fard = true },
  { key = "Maghrib", name = "Maghrib", is_fard = true },
  { key = "Isha",    name = "Isha",    is_fard = true },
}

local backendRef = nil
local listeners = {}
local tickTimer = nil
local retryTimer = nil
local inFlight = nil
local fetchGen = 0
local fileSeq = 0
local failCount = 0

local cfg = {
  city = "Salt",
  country = "Jordan",
  method = nil,
  school = nil,
  format_24h = false,
  include_sunrise_in_next = false,
}

local state = {
  loading = false,
  ready = false,
  stale = false,
  error = nil,
  city = "Salt",
  country = "Jordan",
  format_24h = false,
  date_key = nil,      -- "YYYY-MM-DD"
  date_readable = nil, -- "27 Nov 2026"
  hijri = nil,         -- "17 Jumādā al-ākhirah 1448 AH"
  method_name = nil,
  updated_at = nil,    -- os.time() epoch seconds
  prayers = {},        -- ordered list of 6 daily entries
  tomorrow_date_key = nil,
  tomorrow_fajr = nil, -- "HH:MM"
  next_prayer = nil,   -- { key, name, time, epoch, tomorrow, remaining_sec }
}

local lastEmittedSig = nil

-- ============================================================================
-- Helpers
-- ============================================================================

local function urlEncode(s)
  return (tostring(s):gsub("([^%w%-_%.~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

local function runtimeDir()
  local d = os.getenv("XDG_RUNTIME_DIR")
  return (d and d ~= "") and d or "/tmp"
end

local function cachePath()
  local xdg = os.getenv("XDG_CACHE_HOME")
  local base = (xdg and xdg ~= "") and xdg or ((os.getenv("HOME") or "/tmp") .. "/.cache")
  return base .. "/ht-bar/prayers-cache.json"
end

local function readFile(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

local function writeFileAtomic(path, content)
  local dir = path:match("^(.+)/[^/]+$")
  if dir then os.execute("mkdir -p " .. util.shellQuote(dir)) end
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  f:write(content)
  f:close()
  return os.rename(tmp, path) == true
end

local function cacheKey()
  return string.format(
    "%s|%s|%s|%s",
    tostring(cfg.city or ""):lower(),
    tostring(cfg.country or ""):lower(),
    tostring(cfg.method or ""),
    tostring(cfg.school or "")
  )
end

local function dateKeyFor(ts)
  return os.date("%Y-%m-%d", ts)
end

local function apiDateFor(ts)
  return os.date("%d-%m-%Y", ts)
end

local function parseHHMM(raw)
  if type(raw) ~= "string" then return nil end
  local h, m = raw:match("(%d%d?):(%d%d)")
  if not h then return nil end
  local hn, mn = tonumber(h), tonumber(m)
  if not hn or not mn or hn < 0 or hn > 23 or mn < 0 or mn > 59 then return nil end
  return hn, mn, string.format("%02d:%02d", hn, mn)
end

local function epochForDateHHMM(dateKey, hhmm)
  local y, mo, d = tostring(dateKey or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  local h, mi = parseHHMM(hhmm)
  if not y or not h then return nil end
  return os.time({
    year = tonumber(y),
    month = tonumber(mo),
    day = tonumber(d),
    hour = h,
    min = mi,
    sec = 0,
  })
end

function M.formatClock(hhmm, use24h)
  if use24h == nil then use24h = state.format_24h end
  return util.formatClock(hhmm, use24h == true)
end

function M.formatRemaining(sec)
  if type(sec) ~= "number" then return "--" end
  if sec <= 0 then return "Now" end
  if sec < 60 then return "<1m" end
  local mins = math.ceil(sec / 60)
  local h = math.floor(mins / 60)
  local m = mins % 60
  if h > 0 then
    return string.format("%dh %02dm", h, m)
  end
  return string.format("%dm", m)
end

function M.formatUpdatedAgo(ts)
  if type(ts) ~= "number" then return "never" end
  local diff = math.max(0, os.time() - ts)
  if diff < 60 then return "just now" end
  local mins = math.floor(diff / 60)
  if mins < 60 then return string.format("%dm ago", mins) end
  local hrs = math.floor(mins / 60)
  return string.format("%dh %dm ago", hrs, mins % 60)
end

-- ============================================================================
-- Listeners & computation
-- ============================================================================

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "prayers listener: %s", tostring(err)) end
    end
  end
end

local function recomputeNext(now)
  now = now or os.time()
  if not state.ready or #state.prayers == 0 then
    state.next_prayer = nil
    return false
  end

  local nextEntry = nil
  for _, p in ipairs(state.prayers) do
    p.passed = (type(p.epoch) == "number") and (p.epoch <= now) or false
    p.is_next = false
    local eligible = p.is_fard or cfg.include_sunrise_in_next
    if eligible and not nextEntry and type(p.epoch) == "number" and p.epoch > now then
      nextEntry = p
    end
  end

  if nextEntry then
    nextEntry.is_next = true
    state.next_prayer = {
      key = nextEntry.key,
      name = nextEntry.name,
      time = nextEntry.time,
      epoch = nextEntry.epoch,
      tomorrow = false,
      remaining_sec = math.max(0, nextEntry.epoch - now),
    }
  else
    -- Past today's Isha: countdown to tomorrow's Fajr.
    local tomorrowKey = dateKeyFor(now + 86400)
    local fajrTime = (state.tomorrow_date_key == tomorrowKey and state.tomorrow_fajr)
      or (state.prayers[1] and state.prayers[1].time)
    local fajrEpoch = epochForDateHHMM(tomorrowKey, fajrTime)
    if not fajrEpoch and state.prayers[1] and state.prayers[1].epoch then
      fajrEpoch = state.prayers[1].epoch + 86400
    end
    state.next_prayer = {
      key = "Fajr",
      name = "Fajr",
      time = fajrTime or "--:--",
      epoch = fajrEpoch,
      tomorrow = true,
      remaining_sec = fajrEpoch and math.max(0, fajrEpoch - now) or nil,
    }
  end

  local np = state.next_prayer
  local sig = string.format(
    "%s|%s|%s|%s|%s",
    tostring(state.date_key),
    tostring(state.loading),
    tostring(state.error),
    np and np.key or "",
    np and M.formatRemaining(np.remaining_sec) or ""
  )
  local changed = sig ~= lastEmittedSig
  lastEmittedSig = sig
  return changed
end

local function buildHijriString(dateObj)
  if type(dateObj) ~= "table" or type(dateObj.hijri) ~= "table" then return nil end
  local h = dateObj.hijri
  local month = type(h.month) == "table" and h.month.en or nil
  if h.day and month and h.year then
    return string.format("%s %s %s AH", tostring(h.day), tostring(month), tostring(h.year))
  end
  return h.date
end

local function applyDayPayload(dateKey, data, fetchedAt, isStale)
  if type(data) ~= "table" or type(data.timings) ~= "table" then
    return false, "invalid Aladhan payload"
  end

  local list = {}
  for _, spec in ipairs(PRAYER_ORDER) do
    local _, _, clean = parseHHMM(data.timings[spec.key])
    if not clean then
      return false, "missing timing for " .. spec.key
    end
    list[#list + 1] = {
      key = spec.key,
      name = spec.name,
      is_fard = spec.is_fard,
      time = clean,
      epoch = epochForDateHHMM(dateKey, clean),
      passed = false,
      is_next = false,
    }
  end

  state.city = cfg.city
  state.country = cfg.country
  state.format_24h = cfg.format_24h == true
  state.date_key = dateKey
  state.date_readable = (type(data.date) == "table" and data.date.readable) or dateKey
  state.hijri = buildHijriString(data.date)
  state.method_name = (type(data.meta) == "table" and type(data.meta.method) == "table" and data.meta.method.name) or nil
  state.updated_at = fetchedAt or os.time()
  state.prayers = list
  state.ready = true
  state.stale = isStale == true
  state.error = nil

  recomputeNext(os.time())
  return true
end

-- ============================================================================
-- Disk cache
-- ============================================================================

local function saveCache(dayPayload)
  if not dayPayload then return end
  local payload = encodeJson({
    key = cacheKey(),
    date_key = state.date_key,
    fetched_at = state.updated_at,
    day = dayPayload,
    tomorrow_date_key = state.tomorrow_date_key,
    tomorrow_fajr = state.tomorrow_fajr,
  })
  writeFileAtomic(cachePath(), payload)
end

local lastDayPayload = nil

local function loadCache()
  local raw = readFile(cachePath())
  if not raw then return false end
  local obj = decodeJson(raw)
  if type(obj) ~= "table" or obj.key ~= cacheKey() then return false end
  local todayKey = dateKeyFor(os.time())
  if obj.date_key ~= todayKey then return false end
  if type(obj.day) ~= "table" then return false end
  if type(obj.tomorrow_date_key) == "string" and type(obj.tomorrow_fajr) == "string" then
    state.tomorrow_date_key = obj.tomorrow_date_key
    state.tomorrow_fajr = obj.tomorrow_fajr
  end
  lastDayPayload = obj.day
  return applyDayPayload(todayKey, obj.day, obj.fetched_at, false)
end

-- ============================================================================
-- Non-blocking async curl transport
-- ============================================================================

local function cancelInFlight()
  if not inFlight then return end
  if inFlight.pollTimer then
    pcall(function() inFlight.pollTimer:cancel() end)
  end
  os.remove(inFlight.outPath)
  os.remove(inFlight.errPath)
  os.remove(inFlight.tmpPath)
  os.remove(inFlight.errTmp)
  inFlight = nil
end

local function fetchJsonAsync(url, gen, onDone)
  if not backendRef then
    onDone(nil, "backend not initialized")
    return
  end
  cancelInFlight()
  fileSeq = fileSeq + 1
  local base = string.format("%s/ht-bar-prayers-%d-%d", runtimeDir(), util.monoMs(), fileSeq)
  local outPath = base .. ".json"
  local tmpPath = base .. ".tmp"
  local errPath = base .. ".err"
  local errTmp  = base .. ".errtmp"

  local cmd = string.format(
    "err=$(curl -fsSL --max-time 12 -A 'ht-shell/prayers' %s -o %s 2>&1) && mv -f %s %s || { rc=$?; rm -f %s; printf '%%s (exit %%d)' \"$err\" \"$rc\" > %s && mv -f %s %s; }",
    util.shellQuote(url),
    util.shellQuote(tmpPath),
    util.shellQuote(tmpPath), util.shellQuote(outPath),
    util.shellQuote(tmpPath),
    util.shellQuote(errTmp),
    util.shellQuote(errTmp), util.shellQuote(errPath)
  )

  local req = {
    gen = gen,
    outPath = outPath,
    tmpPath = tmpPath,
    errPath = errPath,
    errTmp = errTmp,
    startedMs = util.monoMs(),
    pollTimer = nil,
  }
  inFlight = req
  util.spawn(cmd)

  local function poll()
    req.pollTimer = nil
    if gen ~= fetchGen or inFlight ~= req then
      os.remove(outPath); os.remove(errPath); os.remove(tmpPath); os.remove(errTmp)
      return
    end
    local raw = readFile(outPath)
    if raw ~= nil then
      cancelInFlight()
      local parsed, perr = decodeJson(raw)
      if parsed then onDone(parsed, nil) else onDone(nil, "JSON parse error: " .. tostring(perr)) end
      return
    end
    local errText = readFile(errPath)
    if errText ~= nil then
      cancelInFlight()
      local msg = errText:gsub("[\r\n]+", " "):sub(1, 120)
      onDone(nil, msg ~= "" and msg or "network error")
      return
    end
    if util.monoMs() - req.startedMs >= FETCH_TIMEOUT_MS then
      cancelInFlight()
      onDone(nil, "request timed out")
      return
    end
    req.pollTimer = backendRef:add_timer(POLL_INTERVAL_MS, poll)
  end

  req.pollTimer = backendRef:add_timer(POLL_INTERVAL_MS, poll)
end

local function buildUrl(ts)
  local url = string.format(
    "https://api.aladhan.com/v1/timingsByCity/%s?city=%s&country=%s",
    apiDateFor(ts),
    urlEncode(cfg.city or "Salt"),
    urlEncode(cfg.country or "Jordan")
  )
  if cfg.method ~= nil then
    url = url .. "&method=" .. urlEncode(cfg.method)
  end
  if cfg.school ~= nil then
    url = url .. "&school=" .. urlEncode(cfg.school)
  end
  return url
end

-- ============================================================================
-- Fetch pipeline & minute-aligned tick
-- ============================================================================

local function cancelRetry()
  if retryTimer then pcall(function() retryTimer:cancel() end); retryTimer = nil end
end

local function scheduleRetry()
  if not backendRef then return end
  cancelRetry()
  local delayMs = math.min(10 * 60 * 1000, 15000 * (2 ^ math.min(failCount - 1, 5)))
  retryTimer = backendRef:add_timer(delayMs, function()
    retryTimer = nil
    M.refresh(false)
  end)
end

local function fetchTomorrowFajr(gen)
  local tomorrowTs = os.time() + 86400
  local tomorrowKey = dateKeyFor(tomorrowTs)
  if state.tomorrow_date_key == tomorrowKey and state.tomorrow_fajr then return end

  fetchJsonAsync(buildUrl(tomorrowTs), gen, function(resp, err)
    if gen ~= fetchGen then return end
    if err or type(resp) ~= "table" or resp.code ~= 200 or type(resp.data) ~= "table" or type(resp.data.timings) ~= "table" then
      return
    end
    local _, _, clean = parseHHMM(resp.data.timings.Fajr)
    if clean then
      state.tomorrow_date_key = tomorrowKey
      state.tomorrow_fajr = clean
      saveCache(lastDayPayload)
      recomputeNext(os.time())
      notify()
    end
  end)
end

local function scheduleTick()
  if not backendRef then return end
  if tickTimer then pcall(function() tickTimer:cancel() end); tickTimer = nil end
  local sec = tonumber(os.date("%S")) or 0
  local delayMs = (60 - sec) * 1000 + 200
  tickTimer = backendRef:add_timer(delayMs, function()
    tickTimer = nil
    local now = os.time()
    local todayKey = dateKeyFor(now)
    if state.ready and state.date_key ~= todayKey then
      M.refresh(false)
    else
      local changed = recomputeNext(now)
      if state.ready and state.next_prayer and state.next_prayer.tomorrow then
        local tomorrowKey = dateKeyFor(now + 86400)
        if state.tomorrow_date_key ~= tomorrowKey and not state.loading then
          fetchGen = fetchGen + 1
          fetchTomorrowFajr(fetchGen)
        end
      end
      if changed then notify() end
    end
    scheduleTick()
  end)
end

function M.refresh(force)
  if not backendRef then return end
  if state.loading and not force then return end
  if force then cancelInFlight() end
  cancelRetry()

  fetchGen = fetchGen + 1
  local gen = fetchGen
  local now = os.time()
  local todayKey = dateKeyFor(now)

  state.loading = true
  notify()

  fetchJsonAsync(buildUrl(now), gen, function(resp, err)
    if gen ~= fetchGen then return end
    if err or type(resp) ~= "table" or resp.code ~= 200 or type(resp.data) ~= "table" then
      failCount = failCount + 1
      state.loading = false
      state.error = err or (type(resp) == "table" and tostring(resp.status or resp.data)) or "Aladhan request failed"
      if state.ready then state.stale = true end
      util.log("warn", "prayers: %s", state.error)
      notify()
      scheduleRetry()
      return
    end

    local ok, aerr = applyDayPayload(todayKey, resp.data, os.time(), false)
    if not ok then
      failCount = failCount + 1
      state.loading = false
      state.error = aerr or "invalid prayer timings"
      util.log("warn", "prayers: %s", state.error)
      notify()
      scheduleRetry()
      return
    end

    failCount = 0
    state.loading = false
    lastDayPayload = resp.data
    saveCache(resp.data)
    notify()

    -- If today's Isha already passed, fetch exact tomorrow's Fajr as well.
    if state.next_prayer and state.next_prayer.tomorrow then
      fetchTomorrowFajr(gen)
    end
  end)
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "prayers subscriber: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then table.remove(listeners, i); break end
    end
  end
end

function M.configure(opts, previous)
  local locationChanged = opts.city ~= previous.city or opts.country ~= previous.country
    or opts.method ~= previous.method or opts.school ~= previous.school
  cfg.city, cfg.country, cfg.method, cfg.school = opts.city, opts.country, opts.method, opts.school
  cfg.format_24h, state.format_24h = opts.format_24h, opts.format_24h
  if locationChanged then
    state.city, state.country = cfg.city, cfg.country
    state.ready, state.stale, state.next_prayer = false, false, nil
    state.tomorrow_date_key, state.tomorrow_fajr = nil, nil
    M.refresh(true)
  else
    notify()
  end
end

function M.init(backend, opts)
  backendRef = backend
  if type(opts) == "table" then
    if type(opts.city) == "string" and opts.city ~= "" then cfg.city = opts.city end
    if type(opts.country) == "string" and opts.country ~= "" then cfg.country = opts.country end
    if opts.method ~= nil then cfg.method = opts.method end
    if opts.school ~= nil then cfg.school = opts.school end
    if opts.format_24h ~= nil then cfg.format_24h = opts.format_24h == true end
    if opts.include_sunrise_in_next ~= nil then
      cfg.include_sunrise_in_next = opts.include_sunrise_in_next == true
    end
  end
  state.city = cfg.city
  state.country = cfg.country
  state.format_24h = cfg.format_24h

  local hadCache = loadCache()
  if hadCache then
    notify()
    if state.next_prayer and state.next_prayer.tomorrow then
      local tomorrowKey = dateKeyFor(os.time() + 86400)
      if state.tomorrow_date_key ~= tomorrowKey then
        fetchGen = fetchGen + 1
        fetchTomorrowFajr(fetchGen)
      end
    end
  else
    backendRef:add_timer(250, function()
      M.refresh(false)
    end)
  end

  scheduleTick()
end

return M
