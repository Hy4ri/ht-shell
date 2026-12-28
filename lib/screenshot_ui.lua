-- Stateless hyprtoolkit UI builders for the screenshot overlay.
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local icons = require("lib.bar_icons")

local M = {}

local function buildSvgImage(ht, iconName, colorHex, px)
  local spec = icons[iconName]
  if not spec or not spec.path then return nil end
  local svg = icons.svg(spec, colorHex or colors.fg, px or 16)
  if not svg then return nil end
  local ok, el = pcall(function()
    return ht.ImageBuilder.begin()
      :data(svg)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px or 16, px or 16))
      :commence()
  end)
  return ok and el or nil
end

local function makeDivider(ht)
  local wrap = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 5, 30))
    :commence()
  local bdCol = util.hex(ht, colors.border)
  local line = ht.RectangleBuilder.begin()
    :color(function() return bdCol end)
    :border_thickness(0)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 1, 18))
    :commence()
  line:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  line:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  wrap:add_child(line)
  return wrap
end

local function makeIconButton(ht, opts)
  opts = opts or {}
  local selected = opts.selected == true
  local primary = opts.primary == true
  local danger = opts.danger == true
  local w = opts.width or 36
  local h = opts.height or 36
  local radius = opts.rounding or (opts.ctx and theme.from(opts.ctx)) or 8
  local actionLabel = opts.actionLabel or opts.label

  local bgNorm = util.hex(ht, primary and colors.accent or (selected and colors.accent_bg or colors.surface))
  local bgHov = util.hex(ht, primary and colors.accent_bg or (danger and colors.danger or colors.hover))
  local bgAct = util.hex(ht, colors.pressed)
  local bdCol = util.hex(ht, (selected or primary) and colors.accent or colors.border)

  local hovered, pressed = false, false
  local box = ht.RectangleBuilder.begin()
    :color(function()
      if pressed then return bgAct end
      return hovered and bgHov or bgNorm
    end)
    :border_color(function() return bdCol end)
    :border_thickness(1)
    :rounding(radius)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()

  local iconFg = primary and colors.on_accent or colors.fg
  if opts.dot then
    local d = opts.dot
    local dotCol = util.hex(ht, iconFg)
    local dot = ht.RectangleBuilder.begin()
      :color(function() return dotCol end)
      :border_thickness(0)
      :rounding(math.ceil(d * 0.5))
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, d, d))
      :commence()
    dot:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    dot:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    box:add_child(dot)
  elseif opts.icons and #opts.icons == 2 then
    local px = opts.icon_size or 15
    local row = ht.RowLayoutBuilder.begin()
      :gap(4)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px * 2 + 4, px))
      :commence()
    row:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    row:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    for _, name in ipairs(opts.icons) do
      local el = buildSvgImage(ht, name, iconFg, px)
      if el then row:add_child(el) end
    end
    box:add_child(row)
  elseif opts.icon then
    local el = buildSvgImage(ht, opts.icon, iconFg, opts.icon_size or 16)
    if el then
      el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
      el:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
      box:add_child(el)
    end
  end

  box:set_receives_mouse(true)
  box:set_mouse_enter(function()
    hovered = true
    box:rebuild():commence()
    if opts.on_hover then opts.on_hover(true, box) end
  end)
  box:set_mouse_leave(function()
    hovered = false
    pressed = false
    box:rebuild():commence()
    if opts.on_hover then opts.on_hover(false, box) end
  end)
  box:set_mouse_button(function(btn, down)
    if btn ~= 1 then return end
    if down then
      pressed = true
      box:rebuild():commence()
    else
      local fire = pressed and hovered
      pressed = false
      box:rebuild():commence()
      if fire and opts.on_click then opts.on_click() end
    end
  end)
  return box
end

local function makeSwatch(ht, hex, selected, onClick, onHover, ctx)
  local col = util.hex(ht, hex)
  local bd = util.hex(ht, selected and colors.fg or colors.border)
  local radius = ctx and theme.from(ctx) or 8
  local box = ht.RectangleBuilder.begin()
    :color(function() return col end)
    :border_color(function() return bd end)
    :border_thickness(selected and 2 or 1)
    :rounding(radius)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 22, 22))
    :commence()
  box:set_receives_mouse(true)
  if onHover then
    box:set_mouse_enter(function() onHover(true, box) end)
    box:set_mouse_leave(function() onHover(false, box) end)
  end
  box:set_mouse_button(function(btn, down)
    if btn == 1 and not down and onClick then onClick() end
  end)
  return box
end


local function setRectBox(ht, el, x, y, w, h)
  w = math.max(0, math.floor(w + 0.5))
  h = math.max(0, math.floor(h + 0.5))
  el:rebuild()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()
  el:set_absolute_position(ht.vec2(math.floor(x + 0.5), math.floor(y + 0.5)))
end


M.buildSvgImage = buildSvgImage
M.makeDivider = makeDivider
M.makeIconButton = makeIconButton
M.makeSwatch = makeSwatch
M.setRectBox = setRectBox

return M
