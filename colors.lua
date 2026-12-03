-- Stable table shared by components. lib.palette updates the role values in place.
local colors = {}
for role, value in pairs(require("palettes.default")) do colors[role] = value end
return colors
