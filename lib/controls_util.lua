-- Pure text, date, color, and geometry helpers for lib/controls.lua.
local M = {}

local function escapeMarkup(text)
  return (tostring(text or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function normalizePlain(str)
  return (tostring(str or "")
    :gsub("\r\n", "\n")
    :gsub("\r", "\n")
    :gsub("\t", "  ")
    :gsub("[%z\1-\9\11-\31]", ""))
end

local function wrapPlain(str, maxChars, maxLines)
  local rows = {}
  local limit = math.max(8, maxChars or 48)
  local cap = math.max(1, maxLines or 400)
  local truncated = false
  local function pushLine(line)
    if #rows >= cap then
      truncated = true
      return false
    end
    rows[#rows + 1] = line
    return true
  end
  for part in (str .. "\n"):gmatch("([^\n]*)\n") do
    if part == "" then
      if not pushLine("") then break end
    else
      local rest = part
      while #rest > 0 do
        local ok, len = pcall(utf8.len, rest)
        if ok and len and len <= limit then
          if not pushLine(rest) then break end
          rest = ""
        elseif not ok and #rest <= limit then
          if not pushLine(rest) then break end
          rest = ""
        else
          local cut = (ok and utf8.offset(rest, limit + 1)) or (limit + 1)
          local chunk = rest:sub(1, cut - 1)
          local space = chunk:match("^(.*)%s+%S*$")
          if space and #space > 0 then
            chunk = space
            rest = rest:sub(#space + 1):gsub("^%s+", "")
          else
            rest = rest:sub(cut)
          end
          if not pushLine(chunk) then break end
        end
      end
      if truncated then break end
    end
  end
  if #rows > 1 and str:sub(-1) == "\n" and rows[#rows] == "" and not truncated then
    rows[#rows] = nil
  end
  if truncated and #rows > 0 then
    rows[#rows] = rows[#rows] .. "…"
  end
  return rows, truncated
end

local function plain(kind, props)
  return { kind = kind, props = props or {} }
end

local function entry(item, index)
  if type(item) == "table" then
    local label = item.label or item.text or item.name or tostring(item.value or index)
    local value = item.value
    if value == nil then value = item.label or item.text or item.name or item end
    return tostring(label), value
  end
  return tostring(item), item
end

local MONTHS = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}
local WEEKDAYS = { "S", "M", "T", "W", "T", "F", "S" }
local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function leap(year)
  return (year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0
end

local function daysIn(year, month)
  if month == 2 and leap(year) then return 29 end
  return MONTH_DAYS[month] or 30
end

local function weekday(year, month, day)
  local t = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }
  local y = year
  if month < 3 then y = y - 1 end
  return (y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + t[month] + day) % 7
end

local function dateMode(opts)
  local mode = opts.mode or opts.pick
  if mode == "datetime" then return "both" end
  if mode == "date" or mode == "time" or mode == "both" then return mode end
  if type(opts.date) == "boolean" or type(opts.time) == "boolean" then
    local wantDate = opts.date ~= false
    local wantTime = opts.time and true or false
    if wantDate and wantTime then return "both" end
    if wantTime then return "time" end
    return "date"
  end
  return "date"
end

local function nowParts()
  local t = os.date("*t")
  return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min }
end

local function clampParts(parts)
  parts.year = math.max(1, math.min(9999, tonumber(parts.year) or 1970))
  parts.month = math.max(1, math.min(12, tonumber(parts.month) or 1))
  parts.day = math.max(1, math.min(daysIn(parts.year, parts.month), tonumber(parts.day) or 1))
  parts.hour = math.max(0, math.min(23, tonumber(parts.hour) or 0))
  parts.minute = math.max(0, math.min(59, tonumber(parts.minute) or 0))
  return parts
end

local function parseWhen(value)
  local parts = nowParts()
  if type(value) == "table" then
    parts.year = value.year or parts.year
    parts.month = value.month or parts.month
    parts.day = value.day or parts.day
    parts.hour = value.hour or parts.hour
    parts.minute = value.minute or value.min or parts.minute
    return clampParts(parts)
  end
  if type(value) ~= "string" then return clampParts(parts) end
  local y, mo, d = value:match("(%d%d%d%d)%-(%d%d?)%-(%d%d?)")
  if y then
    parts.year, parts.month, parts.day = tonumber(y), tonumber(mo), tonumber(d)
  end
  local h, mi, ap = value:match("(%d%d?):(%d%d)%s*([AaPp][Mm])")
  if not h then h, mi = value:match("(%d%d?):(%d%d)") end
  if h then
    h, mi = tonumber(h), tonumber(mi)
    if ap then
      ap = ap:upper()
      if ap == "PM" and h < 12 then h = h + 12 end
      if ap == "AM" and h == 12 then h = 0 end
    end
    parts.hour, parts.minute = h, mi
  end
  return clampParts(parts)
end

local function formatWhen(parts, mode)
  local date = string.format("%04d-%02d-%02d", parts.year, parts.month, parts.day)
  local time = string.format("%02d:%02d", parts.hour, parts.minute)
  if mode == "time" then return time end
  if mode == "both" then return date .. " " .. time end
  return date
end

local function clampChannel(n)
  n = tonumber(n) or 0
  if n < 0 then return 0 end
  if n > 255 then return 255 end
  return math.floor(n + 0.5)
end

local function parseColor(value)
  if type(value) == "table" then
    local r = value.r or value[1]
    local g = value.g or value[2]
    local b = value.b or value[3]
    if r == nil or g == nil or b == nil then return nil end
    return { r = clampChannel(r), g = clampChannel(g), b = clampChannel(b) }
  end
  if type(value) ~= "string" then return nil end
  local hex = value:gsub("#", ""):gsub("%s", "")
  if hex:match("^%x%x%x$") then
    hex = hex:sub(1, 1):rep(2) .. hex:sub(2, 2):rep(2) .. hex:sub(3, 3):rep(2)
  elseif hex:match("^%x%x%x%x%x%x%x%x$") then
    hex = hex:sub(1, 6)
  end
  if hex:match("^%x%x%x%x%x%x$") then
    return {
      r = tonumber(hex:sub(1, 2), 16),
      g = tonumber(hex:sub(3, 4), 16),
      b = tonumber(hex:sub(5, 6), 16),
    }
  end
  local r, g, b = value:match("(%d+)%D+(%d+)%D+(%d+)")
  if not r then return nil end
  return { r = clampChannel(r), g = clampChannel(g), b = clampChannel(b) }
end

local function toHex(rgb)
  return string.format("#%02X%02X%02X", rgb.r, rgb.g, rgb.b)
end

local function hslHex(h, s, l)
  local function channel(n)
    local k = (n + h / 30) % 12
    local a = s * math.min(l, 1 - l)
    local c = l - a * math.max(-1, math.min(k - 3, 9 - k, 1))
    return clampChannel(c * 255)
  end
  return toHex({ r = channel(0), g = channel(8), b = channel(4) })
end

local function fraction(opts, value)
  if opts.fraction then
    return math.max(0, math.min(1, tonumber(value) or 0))
  end
  local min = opts.min or 0
  local max = opts.max or 100
  local n = tonumber(value)
  if n == nil then n = min end
  if max == min then return 0 end
  return math.max(0, math.min(1, (n - min) / (max - min)))
end

local function textHeight(str, opts)
  opts = opts or {}
  if opts.width and opts.height then return opts.height end
  local role = opts.role or "body"
  local lineH = role == "title" and 26 or (role == "caption" and 18 or 21)
  if opts.clamp then return lineH end
  local s = tostring(str or "")
  if s == "" then return lineH end
  local cols = role == "title" and 34 or (role == "caption" and 56 or 48)
  local lines = 0
  for part in (s .. "\n"):gmatch("([^\n]*)\n") do
    lines = lines + math.max(1, math.ceil(#part / cols))
  end
  return math.max(1, lines) * lineH
end


M.MONTHS = MONTHS
M.WEEKDAYS = WEEKDAYS
M.MONTH_DAYS = MONTH_DAYS
M.escapeMarkup = escapeMarkup
M.normalizePlain = normalizePlain
M.wrapPlain = wrapPlain
M.plain = plain
M.entry = entry
M.leap = leap
M.daysIn = daysIn
M.weekday = weekday
M.dateMode = dateMode
M.nowParts = nowParts
M.clampParts = clampParts
M.parseWhen = parseWhen
M.formatWhen = formatWhen
M.clampChannel = clampChannel
M.parseColor = parseColor
M.toHex = toHex
M.hslHex = hslHex
M.fraction = fraction
M.textHeight = textHeight

return M
