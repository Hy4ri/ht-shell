-- Clock display patterns. Lua's os.date accepts strftime codes, but not %-I
-- (an unpadded 12-hour hour), which the desktop and lock clocks use by default.
local M = {}

function M.default(use24h, padded)
  if use24h then return "%H:%M" end
  return padded and "%I:%M %p" or "%-I:%M %p"
end

local function render(pattern, now)
  if pattern:find("%-I", 1, true) then
    local hourFormat = pattern:sub(1, 1) == "!" and "!%I" or "%I"
    pattern = pattern:gsub("%%%-?.", function(code)
      if code == "%-I" then return (os.date(hourFormat, now):gsub("^0", "")) end
      return code
    end)
  end
  return os.date(pattern, now)
end

function M.valid(pattern)
  local ok, result = pcall(render, pattern)
  return ok and type(result) == "string"
end

function M.text(pattern, use24h, padded, now)
  if type(pattern) == "string" and pattern ~= "" then
    local ok, result = pcall(render, pattern, now)
    if ok and type(result) == "string" then return result end
  end
  return render(M.default(use24h, padded), now)
end

return M
