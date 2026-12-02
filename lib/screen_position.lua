-- Shared 9-point screen placement for floating layer-shell overlays (toasts, OSD).
local M = {}

local A_TOP, A_BOTTOM, A_LEFT, A_RIGHT = 1, 2, 4, 8

M.CHOICES = {
  { "top-left",      "Top left" },
  { "top-center",    "Top center" },
  { "top-right",     "Top right" },
  { "center-left",   "Center left" },
  { "center",        "Center" },
  { "center-right",  "Center right" },
  { "bottom-left",   "Bottom left" },
  { "bottom-center", "Bottom center" },
  { "bottom-right",  "Bottom right" },
}

local SPECS = {
  ["top-left"]      = { anchor = A_TOP | A_LEFT,     top = true,  bottom = false, left = true,  right = false },
  ["top-center"]    = { anchor = A_TOP,              top = true,  bottom = false, left = false, right = false },
  ["top-right"]     = { anchor = A_TOP | A_RIGHT,    top = true,  bottom = false, left = false, right = true },
  ["center-left"]   = { anchor = A_LEFT,             top = false, bottom = false, left = true,  right = false },
  ["center"]        = { anchor = 0,                  top = false, bottom = false, left = false, right = false },
  ["center-right"]  = { anchor = A_RIGHT,            top = false, bottom = false, left = false, right = true },
  ["bottom-left"]   = { anchor = A_BOTTOM | A_LEFT,  top = false, bottom = true,  left = true,  right = false },
  ["bottom-center"] = { anchor = A_BOTTOM,           top = false, bottom = true,  left = false, right = false },
  ["bottom-right"]  = { anchor = A_BOTTOM | A_RIGHT, top = false, bottom = true,  left = false, right = true },
}

local ALIASES = {
  top             = "top-center",
  ["center-top"]  = "top-center",
  bottom          = "bottom-center",
  down            = "bottom-center",
  ["down-center"] = "bottom-center",
  ["center-bottom"] = "bottom-center",
  ["center-down"] = "bottom-center",
  left            = "center-left",
  ["left-center"] = "center-left",
  ["middle-left"] = "center-left",
  right           = "center-right",
  ["right-center"] = "center-right",
  ["middle-right"] = "center-right",
  middle          = "center",
  ["center-center"] = "center",
  ["left-top"]    = "top-left",
  ["right-top"]   = "top-right",
  ["left-bottom"] = "bottom-left",
  ["down-left"]   = "bottom-left",
  ["left-down"]   = "bottom-left",
  ["right-bottom"] = "bottom-right",
  ["down-right"]  = "bottom-right",
  ["right-down"]  = "bottom-right",
}

function M.normalize(value, fallback)
  if type(value) == "string" then
    local key = value:gsub("^%s+", ""):gsub("%s+$", ""):lower():gsub("[%s_]+", "-")
    if SPECS[key] then return key, true end
    local alias = ALIASES[key]
    if alias then return alias, true end
  end
  return fallback, false
end

function M.layout(position, marginX, marginY, fallback)
  local name = M.normalize(position, fallback or "top-right")
  local spec = SPECS[name] or SPECS["top-right"]
  local mx = marginX or 0
  local my = marginY or mx
  return {
    name = name,
    anchor = spec.anchor,
    left = spec.left and mx or 0,
    top = spec.top and my or 0,
    right = spec.right and mx or 0,
    bottom = spec.bottom and my or 0,
    bottom_up = spec.bottom,
  }
end

return M
