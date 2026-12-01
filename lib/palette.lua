-- Shell palette overrides are loaded before config.lua and plugins take
-- copies of individual colors. The active palette stays fixed until restart.
local colors = require("colors")
local util = require("lib.util")

local M = {}
local roles = {
  {"bg", "Shell background"},
  {"sec_bg", "Panel background"},
  {"bg_deep", "Input background"},
  {"surface", "Raised controls"},
  {"fg", "Primary text"},
  {"sec_fg", "Secondary text"},
  {"muted", "Muted text"},
  {"accent", "Accent"},
  {"accent_bg", "Selected background"},
  {"hover", "Hover"},
  {"pressed", "Pressed"},
  {"border", "Borders"},
  {"scrim", "Backdrop"},
  {"danger", "Destructive actions"},
  {"warning", "Warning text"},
  {"error", "Error text"},
  {"active", "Active status"},
}

M.fields = {}
local listed = {}
local function add(key, label)
  M.fields[#M.fields + 1] = { key = key, label = label, id = "colors." .. key, default = colors[key] }
  listed[key] = true
end
for _, role in ipairs(roles) do add(table.unpack(role)) end

-- Include future theme roles without surfacing structural transparency or ink.
local extra = {}
for key in pairs(colors) do
  if not listed[key] and key ~= "transparent" and not key:match("^annotation_") then
    extra[#extra + 1] = key
  end
end
table.sort(extra)
for _, key in ipairs(extra) do
  add(key, key:gsub("_bg$", "_background"):gsub("_", " "):gsub("^%l", string.upper))
end

local function resolve(field, values)
  local hex = util.colorHex(values[field.id])
  return hex and hex:lower() or field.default
end

function M.activate(values)
  for _, field in ipairs(M.fields) do
    local raw = values[field.id]
    if raw ~= nil and not util.colorHex(raw) then
      util.log("warn", "ignoring saved setting %s: Use #RRGGBB or #RRGGBBAA.", field.id)
    end
    colors[field.key] = resolve(field, values)
  end
end

function M.pending(values)
  for _, field in ipairs(M.fields) do
    if resolve(field, values) ~= colors[field.key] then return true end
  end
  return false
end

return M
