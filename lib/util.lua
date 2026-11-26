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

-- Parse "#RRGGBB" / "#RRGGBBAA" into an ht color. Returns nil on bad input.
function M.hex(ht, s)
  if type(s) ~= "string" then return nil end
  local h = s:gsub("^#", "")
  if not h:match("^%x+$") or (#h ~= 6 and #h ~= 8) then return nil end
  local r = tonumber(h:sub(1, 2), 16) / 255
  local g = tonumber(h:sub(3, 4), 16) / 255
  local b = tonumber(h:sub(5, 6), 16) / 255
  local a = #h == 8 and tonumber(h:sub(7, 8), 16) / 255 or 1
  return ht.color(r, g, b, a)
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

return M
