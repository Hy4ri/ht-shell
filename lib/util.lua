-- Small helpers shared by the bar core and widgets.
local M = {}

-- Logging goes to stderr so it shows up in the runner's output / journal.
function M.log(level, fmt, ...)
  local ok, msg = pcall(string.format, fmt, ...)
  io.stderr:write(string.format("[ht-bar] %s: %s\n", level, ok and msg or fmt))
end

-- Run a shell command without blocking the event loop.
function M.spawn(cmd)
  os.execute("(" .. cmd .. ") >/dev/null 2>&1 &")
end

function M.shellQuote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Run a command and return its stdout. Blocks: keep it for fast commands.
function M.capture(cmd)
  local p = io.popen(cmd, "r")
  if not p then return "" end
  local out = p:read("a") or ""
  p:close()
  return out
end

-- Validate RGB/RGBA hex and supply the leading # if missing.
function M.colorHex(value)
  if type(value) ~= "string" then return nil end
  local h = value:gsub("^#", "")
  if h:match("^%x+$") and (#h == 6 or #h == 8) then return "#" .. h end
end

-- Parse "#RRGGBB" / "#RRGGBBAA" into an ht color. Returns nil on bad input.
function M.hex(ht, s)
  local hex = M.colorHex(s)
  if not hex then return nil end
  local h = hex:sub(2)
  local r = tonumber(h:sub(1, 2), 16) / 255
  local g = tonumber(h:sub(3, 4), 16) / 255
  local b = tonumber(h:sub(5, 6), 16) / 255
  local a = #h == 8 and tonumber(h:sub(7, 8), 16) / 255 or 1
  return ht.color(r, g, b, a)
end

-- Limit user/device labels without cutting a UTF-8 code point in half.
function M.truncate(s, maxChars)
  if type(s) ~= "string" then return "" end
  if not maxChars or maxChars <= 0 then return s end
  local count = utf8.len(s)
  if count then
    if count > maxChars then return s:sub(1, utf8.offset(s, maxChars) - 1) .. "…" end
    return s
  end
  if #s > maxChars then return s:sub(1, math.max(0, maxChars - 1)) .. "…" end
  return s
end

-- Shallow-merge tables left to right into a new table.
function M.merge(...)
  local out = {}
  for i = 1, select("#", ...) do
    local t = select(i, ...)
    if t then
      for k, v in pairs(t) do out[k] = v end
    end
  end
  return out
end

-- Deep merge for config: tables merge recursively, arrays and scalars replace.
local function isArray(t)
  return type(t) == "table" and (#t > 0 or next(t) == nil)
end

function M.deepMerge(base, over)
  if type(base) ~= "table" or type(over) ~= "table" or isArray(over) then
    if over == nil then return base end
    return over
  end
  local out = {}
  for k, v in pairs(base) do out[k] = v end
  for k, v in pairs(over) do out[k] = M.deepMerge(base[k], v) end
  return out
end

-- Monotonic milliseconds via /proc/uptime (no fork, no FFI). 10ms resolution,
-- which is plenty for double-click and scroll-idle detection.
function M.monoMs()
  local f = io.open("/proc/uptime", "r")
  if not f then return os.time() * 1000 end
  local s = f:read("n")
  f:close()
  return math.floor((s or 0) * 1000)
end

-- Format "HH:MM" (or "HH:MM (...)") as 12h ("1:30 PM") or 24h ("13:30").
-- Defaults to 12h when use24h is falsy.
function M.formatClock(hhmm, use24h)
  if type(hhmm) ~= "string" then return "--:--" end
  local h, m = hhmm:match("^(%d%d?):(%d%d)")
  h, m = tonumber(h), tonumber(m)
  if not h or not m or h < 0 or h > 23 or m < 0 or m > 59 then return "--:--" end
  if use24h == true then
    return string.format("%02d:%02d", h, m)
  end
  local suffix = h >= 12 and "PM" or "AM"
  local h12 = h % 12
  if h12 == 0 then h12 = 12 end
  return string.format("%d:%02d %s", h12, m, suffix)
end

return M
