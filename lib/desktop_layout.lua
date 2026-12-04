-- Logical rectangles relative to an output layout area, and their persisted overrides.
local Appearance = require("lib.desktop_appearance")
local util = require("lib.util")
local Settings = require("lib.settings")
local M = {}

local function round(n) return math.floor(n + 0.5) end
local function clamp(n, lo, hi) return math.max(lo, math.min(round(n), hi)) end

function M.area(monitor)
  if not monitor then return end
  local r = monitor.reserved or {}
  local w = round(monitor.w - (r.left or 0) - (r.right or 0))
  local h = round(monitor.h - (r.top or 0) - (r.bottom or 0))
  if w > 0 and h > 0 then return { w = w, h = h } end
end

local function dimension(value, minimum, available)
  local max = math.min(available, 2048)
  return clamp(value, math.min(minimum, max), max)
end

function M.fit(def, area, rect)
  local w = dimension(rect.w, def.min_width or def.width, area.w)
  local h = dimension(rect.h, def.min_height or def.height, area.h)
  return util.merge(rect, { w = w, h = h,
    x = clamp(rect.x, 0, area.w - w), y = clamp(rect.y, 0, area.h - h) })
end

function M.seed(card, area)
  local w, h, p = card.width, card.height, card.pos
  local x = p.anchor & 4 ~= 0 and p.left or area.w - p.right - w
  local y = p.anchor & 1 ~= 0 and p.top or area.h - p.bottom - h
  return M.fit(card, area, { id = card.id, w = w, h = h, x = x, y = y })
end

function M.resize(def, area, rect, w, h)
  return util.merge(rect, {
    w = dimension(w, def.min_width or def.width, area.w - rect.x),
    h = dimension(h, def.min_height or def.height, area.h - rect.y),
  })
end

function M.hit(rect, x, y)
  return x >= rect.x and x < rect.x + rect.w and y >= rect.y and y < rect.y + rect.h
end

local function hex(str)
  return (str:gsub(".", function(ch) return ("%02x"):format(ch:byte()) end))
end

local function unhex(str)
  if #str == 0 or #str % 2 ~= 0 then return end
  return (str:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end

local function decode(values)
  local saved = {}
  for key, blob in pairs(values) do
    local port = key:match("^output%.(%x+)$")
    port = port and unhex(port)
    if not port or saved[port] or (blob ~= "" and blob:sub(-1) ~= "\n") then
      return nil, "Invalid layout file."
    end
    local list, seen = {}, {}
    for line in blob:gmatch("([^\n]*)\n") do
      local fields, role, alpha = line:match("^(.*)\tbackground=([%w_]*)\topacity=(%d*)$")
      local opacity
      if fields then
        role = role ~= "" and role or nil
        opacity = alpha ~= "" and tonumber(alpha) or nil
        if (role and not Appearance.validBackground(role)) or (opacity and not Appearance.validOpacity(opacity)) then
          return nil, "Invalid widget appearance."
        end
      end
      local geometry = fields or line
      local id, x, y, w, h, flag = geometry:match("^(%x+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)\t([01])$")
      if not id then id, x, y, w, h = geometry:match("^(%x+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)$") end
      id = id and unhex(id)
      x, y, w, h = math.tointeger(x), math.tointeger(y), math.tointeger(w), math.tointeger(h)
      if not id or seen[id] or not (x and y and w and h and w > 0 and h > 0) then
        return nil, "Invalid widget geometry."
      end
      seen[id] = true
      local rect = { id = id, x = x, y = y, w = w, h = h, background = role, opacity = opacity }
      if flag ~= nil then rect.toggle = flag == "1" end
      list[#list + 1] = rect
    end
    saved[port] = list
  end
  return saved
end

function M.read(path)
  local values, err = Settings.read(path)
  if not values then return nil, err end
  return decode(values)
end

function M.write(path, port, rects)
  local values, revision = Settings.read(path)
  if not values then return nil, revision end
  local _, err = decode(values)
  if err then return nil, err end
  local key = "output." .. hex(port)
  if rects == nil then
    values[key] = nil
  else
    local lines = {}
    for _, r in ipairs(rects) do
      local flag = r.toggle == nil and "" or (r.toggle and "\t1" or "\t0")
      local style = ""
      if r.background ~= nil or r.opacity ~= nil then
        if (r.background ~= nil and not Appearance.validBackground(r.background))
            or (r.opacity ~= nil and not Appearance.validOpacity(r.opacity)) then
          return nil, "Invalid widget appearance."
        end
        style = ("\tbackground=%s\topacity=%s"):format(r.background or "", r.opacity and ("%d"):format(r.opacity) or "")
      end
      lines[#lines + 1] = ("%s\t%d\t%d\t%d\t%d%s%s\n"):format(hex(r.id), r.x, r.y, r.w, r.h, flag, style)
    end
    values[key] = table.concat(lines)
  end
  return Settings.save(path, values, revision)
end

return M
