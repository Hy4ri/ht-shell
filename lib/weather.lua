-- Weather service for ht-shell.
-- Non-blocking async Open-Meteo fetcher with IP/geocoding location resolution,
-- disk caching, unit conversion (°C/°F), retry backoff, and pub/sub updates.
local util = require("lib.util")

local M = {}

local DEFAULT_INTERVAL_MS = 15 * 60 * 1000 -- 15 minutes
local CACHE_MAX_AGE_SEC   = 60 * 60        -- 1 hour
local FETCH_TIMEOUT_MS    = 16000
local POLL_INTERVAL_MS    = 120

local backendRef = nil
local listeners = {}
local refreshTimer = nil
local retryTimer = nil
local inFlight = nil
local fetchGen = 0
local fileSeq = 0
local failCount = 0

local cfg = {
  location = nil, -- nil = auto via IP; string = city name to geocode
  lat = nil,      -- optional explicit latitude
  lon = nil,      -- optional explicit longitude
  units = "metric", -- "metric" (°C, km/h) | "imperial" (°F, mph)
  interval_ms = DEFAULT_INTERVAL_MS,
  format_24h = false,
}

local resolvedLoc = nil -- { name, country, lat, lon, timezone, source }

local state = {
  loading = false,
  ready = false,
  stale = false,
  error = nil,
  units = "metric",
  format_24h = false,
  location = nil,
  country = nil,
  lat = nil,
  lon = nil,
  timezone = nil,
  updated_at = nil, -- os.time() epoch seconds
  current = nil,
  hourly = {},
  daily = {},
}

-- ============================================================================
-- Minimal pure-Lua JSON decoder & encoder (for Open-Meteo + cache file)
-- ============================================================================

local function utf8Encode(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + (cp % 0x40))
  elseif cp < 0x10000 then
    return string.char(
      0xE0 + math.floor(cp / 0x1000),
      0x80 + (math.floor(cp / 0x40) % 0x40),
      0x80 + (cp % 0x40)
    )
  else
    return string.char(
      0xF0 + math.floor(cp / 0x40000),
      0x80 + (math.floor(cp / 0x1000) % 0x40),
      0x80 + (math.floor(cp / 0x40) % 0x40),
      0x80 + (cp % 0x40)
    )
  end
end

local function decodeJson(str)
  if type(str) ~= "string" or str == "" then return nil, "empty input" end
  local pos = 1
  local len = #str

  local function skipWs()
    local _, e = str:find("^[ \t\r\n]+", pos)
    if e then pos = e + 1 end
  end

  local parseValue

  local function parseString()
    pos = pos + 1 -- skip opening quote
    local out = {}
    while pos <= len do
      local c = str:sub(pos, pos)
      if c == '"' then
        pos = pos + 1
        return table.concat(out)
      elseif c == "\\" then
        pos = pos + 1
        local esc = str:sub(pos, pos)
        if esc == '"' or esc == "\\" or esc == "/" then
          out[#out + 1] = esc; pos = pos + 1
        elseif esc == "b" then out[#out + 1] = "\b"; pos = pos + 1
        elseif esc == "f" then out[#out + 1] = "\f"; pos = pos + 1
        elseif esc == "n" then out[#out + 1] = "\n"; pos = pos + 1
        elseif esc == "r" then out[#out + 1] = "\r"; pos = pos + 1
        elseif esc == "t" then out[#out + 1] = "\t"; pos = pos + 1
        elseif esc == "u" then
          local hex = str:sub(pos + 1, pos + 4)
          local cp = tonumber(hex, 16)
          if not cp then return nil, "bad unicode escape" end
          pos = pos + 5
          if cp >= 0xD800 and cp <= 0xDBFF and str:sub(pos, pos + 1) == "\\u" then
            local low = tonumber(str:sub(pos + 2, pos + 5), 16)
            if low and low >= 0xDC00 and low <= 0xDFFF then
              cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
              pos = pos + 6
            end
          end
          out[#out + 1] = utf8Encode(cp)
        else
          return nil, "bad escape"
        end
      else
        local s, e = str:find('^[^"\\]+', pos)
        if s then
          out[#out + 1] = str:sub(s, e)
          pos = e + 1
        else
          return nil, "unterminated string"
        end
      end
    end
    return nil, "unterminated string"
  end

  local function parseNumber()
    local s, e = str:find("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
    if not s then return nil, "bad number" end
    local num = tonumber(str:sub(s, e))
    if not num then return nil, "bad number" end
    pos = e + 1
    return num
  end

  local function parseArray()
    pos = pos + 1
    local arr = {}
    skipWs()
    if str:sub(pos, pos) == "]" then pos = pos + 1; return arr end
    local idx = 1
    while pos <= len do
      local v, err = parseValue()
      if err then return nil, err end
      arr[idx] = v
      idx = idx + 1
      skipWs()
      local c = str:sub(pos, pos)
      if c == "]" then pos = pos + 1; return arr end
      if c ~= "," then return nil, "expected ',' or ']'" end
      pos = pos + 1
    end
    return nil, "unterminated array"
  end

  local function parseObject()
    pos = pos + 1
    local obj = {}
    skipWs()
    if str:sub(pos, pos) == "}" then pos = pos + 1; return obj end
    while pos <= len do
      skipWs()
      if str:sub(pos, pos) ~= '"' then return nil, "expected key" end
      local k, kerr = parseString()
      if kerr then return nil, kerr end
      skipWs()
      if str:sub(pos, pos) ~= ":" then return nil, "expected ':'" end
      pos = pos + 1
      local v, verr = parseValue()
      if verr then return nil, verr end
      obj[k] = v
      skipWs()
      local c = str:sub(pos, pos)
      if c == "}" then pos = pos + 1; return obj end
      if c ~= "," then return nil, "expected ',' or '}'" end
      pos = pos + 1
    end
    return nil, "unterminated object"
  end

  parseValue = function()
    skipWs()
    local c = str:sub(pos, pos)
    if c == '"' then return parseString()
    elseif c == "{" then return parseObject()
    elseif c == "[" then return parseArray()
    elseif c == "t" and str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
    elseif c == "f" and str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
    elseif c == "n" and str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
    elseif c == "-" or (c >= "0" and c <= "9") then return parseNumber()
    else return nil, "unexpected char at " .. pos end
  end

  local val, err = parseValue()
  if err then return nil, err end
  return val
end

local function encodeJsonStr(s)
  return '"' .. tostring(s)
    :gsub("\\", "\\\\")
    :gsub('"', '\\"')
    :gsub("\n", "\\n")
    :gsub("\r", "\\r")
    :gsub("\t", "\\t") .. '"'
end

local function encodeJson(v)
  local t = type(v)
  if v == nil then return "null"
  elseif t == "boolean" then return v and "true" or "false"
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    return tostring(v)
  elseif t == "string" then return encodeJsonStr(v)
  elseif t == "table" then
    local n = #v
    local isArr = n > 0
    if isArr then
      for k in pairs(v) do
        if type(k) ~= "number" or k < 1 or k > n or math.floor(k) ~= k then
          isArr = false; break
        end
      end
    end
    local parts = {}
    if isArr then
      for i = 1, n do parts[i] = encodeJson(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    else
      for k, val in pairs(v) do
        if type(k) == "string" and val ~= nil then
          parts[#parts + 1] = encodeJsonStr(k) .. ":" .. encodeJson(val)
        end
      end
      return "{" .. table.concat(parts, ",") .. "}"
    end
  end
  return "null"
end

M._decodeJson = decodeJson
M._encodeJson = encodeJson

-- ============================================================================
-- WMO weather codes & formatting helpers
-- ============================================================================

local WMO_TABLE = {
  [0]  = { key = "clear",         short = "CLR",  label = "Clear sky" },
  [1]  = { key = "clear",         short = "CLR",  label = "Mainly clear" },
  [2]  = { key = "partly_cloudy", short = "PCLD", label = "Partly cloudy" },
  [3]  = { key = "overcast",      short = "CLD",  label = "Overcast" },
  [45] = { key = "fog",           short = "FOG",  label = "Fog" },
  [48] = { key = "fog",           short = "FOG",  label = "Rime fog" },
  [51] = { key = "drizzle",       short = "DRZ",  label = "Light drizzle" },
  [53] = { key = "drizzle",       short = "DRZ",  label = "Drizzle" },
  [55] = { key = "drizzle",       short = "DRZ",  label = "Dense drizzle" },
  [56] = { key = "freezing_rain", short = "FRZ",  label = "Freezing drizzle" },
  [57] = { key = "freezing_rain", short = "FRZ",  label = "Heavy freezing drizzle" },
  [61] = { key = "rain",          short = "RAIN", label = "Light rain" },
  [63] = { key = "rain",          short = "RAIN", label = "Rain" },
  [65] = { key = "rain",          short = "RAIN", label = "Heavy rain" },
  [66] = { key = "freezing_rain", short = "FRZ",  label = "Freezing rain" },
  [67] = { key = "freezing_rain", short = "FRZ",  label = "Heavy freezing rain" },
  [71] = { key = "snow",          short = "SNOW", label = "Light snow" },
  [73] = { key = "snow",          short = "SNOW", label = "Snow" },
  [75] = { key = "snow",          short = "SNOW", label = "Heavy snow" },
  [77] = { key = "snow",          short = "SNOW", label = "Snow grains" },
  [80] = { key = "showers",       short = "SHWR", label = "Light showers" },
  [81] = { key = "showers",       short = "SHWR", label = "Showers" },
  [82] = { key = "showers",       short = "SHWR", label = "Heavy showers" },
  [85] = { key = "snow",          short = "SNOW", label = "Snow showers" },
  [86] = { key = "snow",          short = "SNOW", label = "Heavy snow showers" },
  [95] = { key = "thunderstorm",  short = "STRM", label = "Thunderstorm" },
  [96] = { key = "thunderstorm",  short = "STRM", label = "Storm + hail" },
  [99] = { key = "thunderstorm",  short = "STRM", label = "Heavy storm + hail" },
}

function M.wmoInfo(code, isDay)
  local info = WMO_TABLE[tonumber(code) or -1]
  if not info then
    return { key = "overcast", short = "WTH", label = "Unknown" }
  end
  if info.key == "clear" then
    if isDay == 1 or isDay == true then
      return { key = "clear_day", short = "SUN", label = info.label }
    else
      return { key = "clear_night", short = "CLR", label = info.label }
    end
  end
  return info
end

function M.tempValue(tempC, units)
  if type(tempC) ~= "number" then return nil end
  local u = units or state.units
  if u == "imperial" then
    return math.floor((tempC * 9 / 5 + 32) + 0.5)
  end
  return math.floor(tempC + 0.5)
end

function M.formatTemp(tempC, units)
  local v = M.tempValue(tempC, units)
  if not v then return "--°" end
  local u = (units or state.units) == "imperial" and "°F" or "°C"
  return string.format("%d%s", v, u)
end

function M.formatTempShort(tempC, units)
  local v = M.tempValue(tempC, units)
  if not v then return "--°" end
  return string.format("%d°", v)
end

function M.formatWind(kmh, units)
  if type(kmh) ~= "number" then return "--" end
  if (units or state.units) == "imperial" then
    return string.format("%d mph", math.floor(kmh * 0.621371 + 0.5))
  end
  return string.format("%d km/h", math.floor(kmh + 0.5))
end

local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
function M.windCompass(deg)
  if type(deg) ~= "number" then return "" end
  local idx = (math.floor(((deg % 360) + 22.5) / 45) % 8) + 1
  return COMPASS[idx] or ""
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

local function formatDayName(isoDate, idx)
  if idx == 1 then return "Today" end
  if type(isoDate) ~= "string" then return "--" end
  local y, m, d = isoDate:match("^(%d+)%-(%d+)%-(%d+)$")
  if not y then return isoDate end
  local t = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
  return t and os.date("%a", t) or isoDate
end

local function extractHHMM(iso)
  if type(iso) ~= "string" then return "--:--" end
  return iso:match("T(%d%d:%d%d)") or "--:--"
end

local function urlEncode(s)
  return (tostring(s):gsub("([^%w%-_%.~])", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

-- ============================================================================
-- Persistence (disk cache in ~/.cache/ht-bar/weather-cache.json)
-- ============================================================================

local function cachePath()
  local xdg = os.getenv("XDG_CACHE_HOME")
  local base = (xdg and xdg ~= "") and xdg or ((os.getenv("HOME") or "/tmp") .. "/.cache")
  return base .. "/ht-bar/weather-cache.json"
end

local function runtimeDir()
  local d = os.getenv("XDG_RUNTIME_DIR")
  return (d and d ~= "") and d or "/tmp"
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
  if type(cfg.lat) == "number" and type(cfg.lon) == "number" then
    return string.format("coords:%.4f,%.4f", cfg.lat, cfg.lon)
  elseif type(cfg.location) == "string" and cfg.location ~= "" then
    return "loc:" .. cfg.location:lower()
  else
    return "auto"
  end
end

-- ============================================================================
-- Listeners & state updates
-- ============================================================================

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "weather listener: %s", tostring(err)) end
    end
  end
end

local function applyForecast(loc, data, fetchedAt, isStale)
  if type(data) ~= "table" or type(data.current) ~= "table" then
    return false, "invalid forecast payload"
  end
  local c = data.current
  local wmo = M.wmoInfo(c.weather_code, c.is_day)

  state.location = loc.name or "Unknown"
  state.country = loc.country or ""
  state.lat = loc.lat
  state.lon = loc.lon
  state.timezone = data.timezone or loc.timezone or ""
  state.updated_at = fetchedAt or os.time()
  state.ready = true
  state.stale = isStale == true
  state.error = nil

  state.current = {
    temp_c = tonumber(c.temperature_2m),
    feels_c = tonumber(c.apparent_temperature),
    humidity = tonumber(c.relative_humidity_2m),
    weather_code = tonumber(c.weather_code) or 0,
    is_day = c.is_day == 1,
    wind_kmh = tonumber(c.wind_speed_10m),
    wind_dir = tonumber(c.wind_direction_10m),
    precip_mm = tonumber(c.precipitation) or 0,
    cloud_cover = tonumber(c.cloud_cover),
    pressure_hpa = tonumber(c.surface_pressure),
    key = wmo.key,
    short = wmo.short,
    label = wmo.label,
  }

  local hourly = {}
  if type(data.hourly) == "table" and type(data.hourly.time) == "table" then
    local h = data.hourly
    local times = h.time
    local temps = h.temperature_2m or {}
    local codes = h.weather_code or {}
    local probs = h.precipitation_probability or {}
    local days  = h.is_day or {}
    local count = math.min(#times, 12)
    for i = 1, count do
      local hw = M.wmoInfo(codes[i], days[i])
      hourly[#hourly + 1] = {
        time = extractHHMM(times[i]),
        temp_c = tonumber(temps[i]),
        precip_prob = tonumber(probs[i]) or 0,
        weather_code = tonumber(codes[i]) or 0,
        key = hw.key,
        short = hw.short,
        label = hw.label,
      }
    end
  end
  state.hourly = hourly

  local daily = {}
  if type(data.daily) == "table" and type(data.daily.time) == "table" then
    local d = data.daily
    local times = d.time
    local codes = d.weather_code or {}
    local tmax  = d.temperature_2m_max or {}
    local tmin  = d.temperature_2m_min or {}
    local pprob = d.precipitation_probability_max or {}
    local srise = d.sunrise or {}
    local sset  = d.sunset or {}
    local uvs   = d.uv_index_max or {}
    local winds = d.wind_speed_10m_max or {}
    local count = math.min(#times, 5)
    for i = 1, count do
      local dw = M.wmoInfo(codes[i], 1)
      daily[#daily + 1] = {
        date = times[i],
        day = formatDayName(times[i], i),
        temp_max_c = tonumber(tmax[i]),
        temp_min_c = tonumber(tmin[i]),
        precip_prob = tonumber(pprob[i]) or 0,
        sunrise = extractHHMM(srise[i]),
        sunset = extractHHMM(sset[i]),
        uv_max = tonumber(uvs[i]),
        wind_max_kmh = tonumber(winds[i]),
        weather_code = tonumber(codes[i]) or 0,
        key = dw.key,
        short = dw.short,
        label = dw.label,
      }
    end
  end
  state.daily = daily
  return true
end

local function loadCache()
  local raw = readFile(cachePath())
  if not raw then return false end
  local obj = decodeJson(raw)
  if type(obj) ~= "table" or obj.key ~= cacheKey() then return false end
  if type(obj.fetched_at) ~= "number" or (os.time() - obj.fetched_at) > CACHE_MAX_AGE_SEC then
    return false
  end
  if type(obj.loc) ~= "table" or type(obj.forecast) ~= "table" then return false end
  resolvedLoc = obj.loc
  local ok = applyForecast(obj.loc, obj.forecast, obj.fetched_at, false)
  return ok
end

local function saveCache(loc, forecast, fetchedAt)
  local payload = encodeJson({
    key = cacheKey(),
    fetched_at = fetchedAt,
    loc = loc,
    forecast = forecast,
  })
  writeFileAtomic(cachePath(), payload)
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
  local base = string.format("%s/ht-bar-weather-%d-%d", runtimeDir(), util.monoMs(), fileSeq)
  local outPath = base .. ".json"
  local tmpPath = base .. ".tmp"
  local errPath = base .. ".err"
  local errTmp  = base .. ".errtmp"

  local cmd = string.format(
    "err=$(curl -fsSL --max-time 12 -A 'ht-shell/weather' %s -o %s 2>&1) && mv -f %s %s || { rc=$?; rm -f %s; printf '%%s (exit %%d)' \"$err\" \"$rc\" > %s && mv -f %s %s; }",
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

-- ============================================================================
-- Scheduling & fetch pipeline
-- ============================================================================

local function cancelTimers()
  if refreshTimer then pcall(function() refreshTimer:cancel() end); refreshTimer = nil end
  if retryTimer then pcall(function() retryTimer:cancel() end); retryTimer = nil end
end

local function scheduleNext(ms)
  if not backendRef then return end
  cancelTimers()
  refreshTimer = backendRef:add_timer(ms, function()
    refreshTimer = nil
    M.refresh(false)
  end)
end

local function onFetchError(msg)
  failCount = failCount + 1
  state.loading = false
  state.error = msg or "weather fetch failed"
  if state.ready then state.stale = true end
  util.log("warn", "weather: %s", state.error)
  notify()
  local backoff = math.min(cfg.interval_ms or DEFAULT_INTERVAL_MS, 60000 * (2 ^ math.min(failCount - 1, 3)))
  scheduleNext(backoff)
end

local function fetchForecast(loc, gen)
  local url = string.format(
    "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
      .. "&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,wind_direction_10m,precipitation,cloud_cover,surface_pressure,is_day"
      .. "&hourly=temperature_2m,weather_code,precipitation_probability,is_day"
      .. "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max,wind_speed_10m_max"
      .. "&forecast_days=5&forecast_hours=12&timezone=auto",
    loc.lat, loc.lon
  )
  fetchJsonAsync(url, gen, function(data, err)
    if gen ~= fetchGen then return end
    if err or not data then
      onFetchError(err or "forecast unavailable")
      return
    end
    local now = os.time()
    local ok, aerr = applyForecast(loc, data, now, false)
    if not ok then
      onFetchError(aerr)
      return
    end
    failCount = 0
    state.loading = false
    saveCache(loc, data, now)
    notify()
    scheduleNext(cfg.interval_ms or DEFAULT_INTERVAL_MS)
  end)
end

local function resolveLocationAndFetch(gen)
  -- 1. Explicit lat/lon in config
  if type(cfg.lat) == "number" and type(cfg.lon) == "number" then
    resolvedLoc = {
      name = (type(cfg.location) == "string" and cfg.location ~= "") and cfg.location
        or string.format("%.2f, %.2f", cfg.lat, cfg.lon),
      country = "",
      lat = cfg.lat,
      lon = cfg.lon,
      source = "config",
    }
    fetchForecast(resolvedLoc, gen)
    return
  end

  -- 2. Already resolved in this session
  if resolvedLoc and type(resolvedLoc.lat) == "number" and type(resolvedLoc.lon) == "number" then
    fetchForecast(resolvedLoc, gen)
    return
  end

  -- 3. Explicit city name -> Open-Meteo Geocoding API
  if type(cfg.location) == "string" and cfg.location ~= "" then
    local url = "https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&format=json&name=" .. urlEncode(cfg.location)
    fetchJsonAsync(url, gen, function(data, err)
      if gen ~= fetchGen then return end
      if err or not data or type(data.results) ~= "table" or not data.results[1] then
        onFetchError(err or ("location not found: " .. cfg.location))
        return
      end
      local r = data.results[1]
      resolvedLoc = {
        name = r.name or cfg.location,
        country = r.country or "",
        lat = tonumber(r.latitude),
        lon = tonumber(r.longitude),
        timezone = r.timezone,
        source = "geocoding",
      }
      if not resolvedLoc.lat or not resolvedLoc.lon then
        onFetchError("invalid coordinates for " .. cfg.location)
        return
      end
      fetchForecast(resolvedLoc, gen)
    end)
    return
  end

  -- 4. Auto IP geolocation (ipwho.is with ip-api.com fallback)
  fetchJsonAsync("https://ipwho.is/", gen, function(data, err)
    if gen ~= fetchGen then return end
    if data and data.success ~= false and tonumber(data.latitude) and tonumber(data.longitude) then
      resolvedLoc = {
        name = data.city or data.region or "Local",
        country = data.country or "",
        lat = tonumber(data.latitude),
        lon = tonumber(data.longitude),
        source = "ipwho",
      }
      fetchForecast(resolvedLoc, gen)
      return
    end
    fetchJsonAsync("http://ip-api.com/json/?fields=status,city,country,lat,lon,timezone", gen, function(d2, e2)
      if gen ~= fetchGen then return end
      if d2 and d2.status == "success" and tonumber(d2.lat) and tonumber(d2.lon) then
        resolvedLoc = {
          name = d2.city or "Local",
          country = d2.country or "",
          lat = tonumber(d2.lat),
          lon = tonumber(d2.lon),
          timezone = d2.timezone,
          source = "ip-api",
        }
        fetchForecast(resolvedLoc, gen)
        return
      end
      onFetchError(e2 or err or "could not determine location")
    end)
  end)
end

-- ============================================================================
-- Public API
-- ============================================================================

function M.refresh(force)
  if not backendRef then return end
  if state.loading and not force then return end
  if force then
    cancelInFlight()
  end
  fetchGen = fetchGen + 1
  local gen = fetchGen
  state.loading = true
  notify()
  resolveLocationAndFetch(gen)
end

function M.setUnits(units)
  if units ~= "metric" and units ~= "imperial" then return end
  if state.units == units then return end
  state.units = units
  cfg.units = units
  notify()
end

function M.toggleUnits()
  M.setUnits(state.units == "metric" and "imperial" or "metric")
  return state.units
end

function M.setLocation(loc)
  if type(loc) == "string" and loc ~= "" then
    cfg.location = loc
    cfg.lat = nil
    cfg.lon = nil
  else
    cfg.location = nil
    cfg.lat = nil
    cfg.lon = nil
  end
  resolvedLoc = nil
  M.refresh(true)
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "weather subscriber: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then table.remove(listeners, i); break end
    end
  end
end

function M.configure(opts, previous)
  local locationChanged = opts.location ~= previous.location or opts.lat ~= previous.lat or opts.lon ~= previous.lon
  if locationChanged then
    cfg.location, cfg.lat, cfg.lon = opts.location, opts.lat, opts.lon
    resolvedLoc = nil
    state.ready, state.stale = false, false
  end
  if opts.units ~= previous.units then cfg.units, state.units = opts.units, opts.units end
  cfg.format_24h, state.format_24h = opts.format_24h, opts.format_24h
  cfg.interval_ms = type(opts.interval_ms) == "number" and math.max(60000, opts.interval_ms) or DEFAULT_INTERVAL_MS
  if locationChanged then
    cancelTimers()
    M.refresh(true)
  else
    if opts.interval_ms ~= previous.interval_ms and not state.loading then scheduleNext(cfg.interval_ms) end
    notify()
  end
end

function M.init(backend, opts)
  backendRef = backend
  if type(opts) == "table" then
    if opts.location ~= nil then cfg.location = opts.location end
    if type(opts.lat) == "number" then cfg.lat = opts.lat end
    if type(opts.lon) == "number" then cfg.lon = opts.lon end
    if opts.units == "metric" or opts.units == "imperial" then cfg.units = opts.units end
    if type(opts.interval_ms) == "number" then
      cfg.interval_ms = math.max(60000, opts.interval_ms)
    end
    if opts.format_24h ~= nil then cfg.format_24h = opts.format_24h == true end
  end
  state.units = cfg.units
  state.format_24h = cfg.format_24h

  local hadCache = loadCache()
  if hadCache then
    notify()
    local ageMs = math.max(0, (os.time() - (state.updated_at or 0)) * 1000)
    local remaining = math.max(2000, (cfg.interval_ms or DEFAULT_INTERVAL_MS) - ageMs)
    scheduleNext(remaining)
  else
    -- Kick off first fetch slightly after startup so the bar paints immediately.
    scheduleNext(200)
  end
end

return M
