local colors = require("colors")

local M = {}

M.choices = {
  { "bg", "Shell" }, { "surface", "Surface" }, { "accent_bg", "Accent" },
}

function M.validBackground(role)
  for _, choice in ipairs(M.choices) do
    if role == choice[1] then return true end
  end
  return false
end

function M.validOpacity(opacity)
  return type(opacity) == "number" and math.tointeger(opacity) ~= nil
    and opacity >= 0 and opacity <= 100
end

function M.resolve(def, role, opacity)
  local custom = role ~= nil or opacity ~= nil
  opacity = opacity or (not custom and def.unframed and 0 or 100)
  local fill = colors[role or "bg"]
  if opacity == 0 then return colors.transparent, nil, opacity end
  local border = not custom and colors.border or nil
  if opacity == 100 then return fill, border, opacity end
  local alpha = tonumber(fill:sub(8, 9), 16) or 255
  return fill:sub(1, 7) .. ("%02x"):format(math.floor(alpha * opacity / 100 + 0.5)), border, opacity
end

return M
