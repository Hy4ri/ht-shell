-- Shared trigger schema for config, the Settings draft, and the runtime.
local M = {
  limit = 10,
  maxSeconds = 86400,
  options = {{"lock", "Lock"}, {"dim", "Dim"}, {"sleep", "Sleep"},
    {"shutdown", "Shut down"}, {"command", "Run shell command"}},
}
local known = {}
for _, item in ipairs(M.options) do known[item[1]] = true end

function M.defaults()
  return {{after = 300, action = "lock"}, {after = 600, action = "dim"}, {after = 1800, action = "sleep"}}
end

function M.normalize(rows)
  if type(rows) ~= "table" or #rows > M.limit then return nil, "Use at most 10 triggers." end
  for key in pairs(rows) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #rows then
      return nil, "Triggers must be a list."
    end
  end
  local out = {}
  for i = 1, #rows do
    local row = rows[i]
    if type(row) ~= "table" then return nil, "Invalid trigger.", i end
    local after = (type(row.after) == "string" or type(row.after) == "number") and math.tointeger(tonumber(row.after))
    if not after or after < 1 or after > M.maxSeconds then return nil, "Enter 1 to 86400 whole seconds.", i end
    if not known[row.action] then return nil, "Choose an action.", i end
    if row.enabled ~= nil and type(row.enabled) ~= "boolean" then return nil, "Invalid enabled state.", i end
    local command
    if row.action == "command" then
      command = row.command
      if type(command) ~= "string" or #command > 1024 or not utf8.len(command)
        or command:find("%c") or not command:find("%S") then
        return nil, "Enter a single-line shell command (up to 1024 bytes).", i
      end
    end
    out[i] = {after = after, action = row.action, enabled = row.enabled ~= false, command = command}
  end
  return out
end

function M.ordered(rows, includeDisabled)
  local order, out = {}, {}
  for i, row in ipairs(rows) do if includeDisabled or row.enabled ~= false then order[#order + 1] = i end end
  table.sort(order, function(a, b)
    return rows[a].after < rows[b].after or (rows[a].after == rows[b].after and a < b)
  end)
  for i, source in ipairs(order) do out[i] = rows[source] end
  return out
end

-- The settings store hex-encodes values. This inner record format also escapes
-- line breaks so partially edited command/time fields cannot synthesize a row.
local function escape(s)
  return (tostring(s or ""):gsub("[%%:\n\r]", function(c) return ("%%%02x"):format(c:byte()) end))
end
local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

function M.encode(rows)
  local lines = {}
  for i, row in ipairs(rows) do
    lines[i] = table.concat({row.enabled == false and "0" or "1", escape(row.after),
      escape(row.action), escape(row.command)}, ":")
  end
  return table.concat(lines, "\n")
end

function M.decode(raw)
  if type(raw) ~= "string" or #raw > 65536 then return nil, "Invalid trigger list." end
  local rows = {}
  if raw == "" then return rows end
  for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
    if #rows >= M.limit then return nil, "Use at most 10 triggers." end
    local on, after, action, command = line:match("^([01]):([^:]*):([^:]*):([^:]*)$")
    if not on then return nil, "Invalid trigger list." end
    rows[#rows + 1] = {enabled = on == "1", after = unescape(after), action = unescape(action), command = unescape(command)}
  end
  return rows
end

return M
