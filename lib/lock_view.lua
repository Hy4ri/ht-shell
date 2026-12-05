-- Shared visuals for the lock surface and its unlocked preview. No input,
-- authentication or plugin actions run here.
local colors = require("colors")
local util = require("lib.util")
local Wallpaper = require("lib.wallpaper")
local Layout = require("lib.lock_layout")

local M = {}

function M.size(ht, w, h)
  return ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h)
end

function M.place(ht, parent, el, x, y)
  el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  el:set_absolute_position(ht.vec2(x, y))
  parent:add_child(el)
  return el
end

function M.center(ht, parent, el)
  el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  el:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  parent:add_child(el)
  return el
end

function M.backdrop(ht, root, spec)
  local full = ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1)
  local function layer(fill)
    local col = util.hex(ht, fill)
    local el = ht.RectangleBuilder.begin():size(full):color(function() return col end)
      :border_thickness(0):rounding(0):commence()
    root:add_child(el)
    return el
  end
  local bg = layer(spec and spec.background or colors.bg)
  bg:set_grouped(true)
  if spec and spec.path and Wallpaper.fileReadable(spec.path) then
    local fit = type(spec.fit) == "string" and spec.fit:upper() or "COVER"
    local mode = ht["IMAGE_FIT_MODE_" .. fit] or ht.IMAGE_FIT_MODE_COVER
    bg:add_child(ht.ImageBuilder.begin():path(spec.path):fit_mode(mode):size(full):commence())
  end
  return layer(colors.scrim)
end

function M.inputBox(ht, w, h, rounding)
  local bg, border = util.hex(ht, colors.bg_deep), util.hex(ht, colors.border)
  return ht.RectangleBuilder.begin():size(M.size(ht, w, h)):rounding(rounding)
    :color(function() return bg end):border_color(function() return border end)
    :border_thickness(1):commence()
end

function M.label(ht, text, fill, font, w, h, align)
  local color = util.hex(ht, fill)
  local b = ht.TextBuilder.begin():text(text):align(align or ht.HT_FONT_ALIGN_CENTER)
    :color(function() return color end):font_size(font)
  if w then b:clamp_size(ht.vec2(w, h)) end
  return b:commence()
end

function M.font(def, w, h, scale)
  local limit = def.id == "clock" and math.floor(w / 5.8) or w
  return math.max(1, math.min(math.floor(def.font * scale + 0.5), math.floor(h * 0.8), limit))
end

function M.widget(ht, parent, def, rect, text, scale)
  local color = def.id == "date" and colors.fg_secondary or colors.fg
  local font = ht.font_size(ht.HT_FONT_ABSOLUTE, M.font(def, rect.w, rect.h, scale))
  return M.center(ht, parent, M.label(ht, text, color, font, rect.w, rect.h))
end

function M.previewInput(ht, parent, def, logical, rect, placeholder, scale, rounding)
  local h = math.max(1, math.floor(Layout.inputHeight(def, logical) * scale + 0.5))
  local input = M.place(ht, parent, M.inputBox(ht, rect.w, h, rounding), 0, 0)
  local font = ht.font_size(ht.HT_FONT_ABSOLUTE, math.max(1, math.floor(14 * scale + 0.5)))
  local pad = math.floor(8 * scale + 0.5)
  local innerW, innerH = math.max(1, rect.w - 2 * pad), math.max(1, h - math.floor(10 * scale + 0.5))
  local inner = M.center(ht, input, M.inputBox(ht, innerW, innerH, rounding))
  local label = M.label(ht, placeholder, colors.fg_muted, font, math.max(1, innerW - 2), innerH, ht.HT_FONT_ALIGN_LEFT)
  label:set_margin(2)
  label:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  inner:add_child(label)
end

return M
