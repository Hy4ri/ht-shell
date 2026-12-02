local util = require("lib.util")
local M = {}

local names = {"Thin", "Extra Light", "Light", "Regular", "Medium", "Semibold", "Bold", "Extra Bold", "Black"}
M.weightChoices = {{"", "From font description"}}
for i, name in ipairs(names) do
  M.weightChoices[#M.weightChoices + 1] = {tostring(i * 100), name}
end

function M.validWeight(weight)
  return type(weight) == "number" and weight % 100 == 0 and names[weight / 100] ~= nil
end

function M.description(defaultFamily, font)
  local description = font and font.family or defaultFamily
  if not font or font.weight == nil then return description end
  local ok, withWeight = pcall(require, "font_description")
  if not ok then
    util.log("warn", "font weight unavailable: %s", tostring(withWeight))
    return description
  end
  return withWeight(description, font.weight)
end

return M
