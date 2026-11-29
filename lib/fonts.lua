-- System font families, queried through fontconfig. Host-only module; plugins
-- get the list through shell.fonts.list(), never by requiring lib.*.
local util = require("lib.util")

local M = {}
local cache

local function trim(s)
  return s:match("^%s*(.-)%s*$")
end

-- One fc-list line can hold several comma-separated families.
function M.parse(out)
  local seen, list = {}, {}
  for line in (out or ""):gmatch("[^\n]+") do
    for name in (line .. ","):gmatch("(.-),") do
      local family = trim(name)
      if family ~= "" and not seen[family] then
        seen[family] = true
        list[#list + 1] = family
      end
    end
  end
  table.sort(list)
  return list
end

function M.families()
  if not cache then
    local ok, out = pcall(util.capture, "fc-list : family 2>/dev/null")
    cache = ok and M.parse(out) or {}
  end
  return cache
end

function M.match(query, limit)
  local needle = trim(tostring(query or "")):lower()
  local out = {}
  for _, family in ipairs(M.families()) do
    if needle == "" or family:lower():find(needle, 1, true) then
      out[#out + 1] = family
      if limit and #out >= limit then break end
    end
  end
  return out
end

function M.invalidate()
  cache = nil
end

return M
