-- Stable table shared by components. lib.palette updates the theme roles in place.
local colors = { transparent = "#00000000" }
for role, value in pairs(require("palettes.default")) do colors[role] = value end
return colors
