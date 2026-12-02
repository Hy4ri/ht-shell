-- One transient level indicator, separate from the desktop notification stack.
local colors = require("colors")
local theme = require("lib.theme")
local util = require("lib.util")
local ScreenPosition = require("lib.screen_position")

local Osd = {}
Osd.__index = Osd

local WIDTH, HEIGHT, INSET = 252, 60, 14
local TRACK_W, TRACK_H = WIDTH - INSET * 2, 6
local LAYER_OVERLAY, MARGIN = 3, 28

function Osd.new(app, pickOutput)
  return setmetatable({ app = app, ctx = app.ctx, pickOutput = pickOutput }, Osd)
end

function Osd:close()
  if self.timer then self.timer:cancel(); self.timer = nil end
  if self.closed then self.closed:disconnect(); self.closed = nil end
  local win = self.win
  self.win, self.port, self.position, self.label, self.value, self.fill = nil, nil, nil, nil, nil, nil
  if win then win:close() end
end

function Osd:open(output, pos)
  local ht = self.ctx.ht
  pos = pos or ScreenPosition.layout(self.app.config.osd and self.app.config.osd.position, MARGIN, MARGIN, "bottom-center")
  local function size(w, h) return ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h) end
  local function color(hex)
    local c = util.hex(ht, hex)
    return function() return c end
  end
  local radius = theme.from(self.ctx)
  local win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :app_title("ht-level-osd")
    :app_class("ht-level-osd")
    :preferred_output(output)
    :preferred_size(ht.vec2(WIDTH, HEIGHT))
    :layer(LAYER_OVERLAY)
    :anchor(pos.anchor)
    :exclusive_zone(0)
    :margin_top_left(ht.vec2(pos.left, pos.top))
    :margin_bottom_right(ht.vec2(pos.right, pos.bottom))
    :kb_interactive(0)
    :commence())

  local card = ht.RectangleBuilder.begin():size(size(WIDTH, HEIGHT))
    :color(color(colors.bg)):border_color(color(colors.border)):border_thickness(1)
    :rounding(radius):commence()
  win:root():add_child(card)

  local header = ht.NullBuilder.begin():size(size(TRACK_W, 22)):commence()
  header:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  header:set_absolute_position(ht.vec2(INSET, 10))
  card:add_child(header)
  local function text(align)
    local el = ht.TextBuilder.begin():text("")
      :font_size(ht.font_size(ht.HT_FONT_TEXT)):color(color(colors.fg)):commence()
    el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    el:set_position_flag(align | ht.HT_POSITION_FLAG_VCENTER, true)
    header:add_child(el)
    return el
  end
  self.label = text(ht.HT_POSITION_FLAG_LEFT)
  self.value = text(ht.HT_POSITION_FLAG_RIGHT)

  local track = ht.RectangleBuilder.begin():size(size(TRACK_W, TRACK_H))
    :color(color(colors.bg_deep)):rounding(TRACK_H // 2):commence()
  track:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  track:set_absolute_position(ht.vec2(INSET, HEIGHT - INSET - TRACK_H))
  card:add_child(track)
  self.fill = ht.RectangleBuilder.begin():size(size(1, TRACK_H))
    :color(color(colors.transparent)):rounding(TRACK_H // 2):commence()
  track:add_child(self.fill)

  self.win, self.port, self.position = win, output:port(), pos.name
  self.closed = win:on_layer_closed(function()
    if self.win == win then self:close() end
  end)
  return win
end

function Osd:show(label, percent, muted, connector)
  local cfg = self.app.config.osd
  if cfg.enabled == false then return end
  local output = self.pickOutput(connector)
  if not output then return end
  local pos = ScreenPosition.layout(cfg.position, MARGIN, MARGIN, "bottom-center")
  local win
  if not self.win or self.port ~= output:port() or self.position ~= pos.name then
    self:close()
    win = self:open(output, pos)
  end

  local ht = self.ctx.ht
  local fill = muted and 0 or math.max(0, math.min(100, percent))
  local width = math.max(1, math.floor(TRACK_W * fill / 100 + 0.5))
  local color = util.hex(ht, fill == 0 and colors.transparent or colors.accent)
  self.label:set_text(label)
  self.value:set_text(muted and "Muted" or ("%.0f%%"):format(percent))
  self.fill:rebuild():size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, TRACK_H))
    :color(function() return color end):commence()
  if win then
    self.position = pos.name
    win:open()
  end

  if self.timer then self.timer:cancel() end
  local duration = tonumber(cfg.timeout_ms) or 1400
  self.timer = self.ctx.backend:add_timer(math.floor(math.max(100, math.min(10000, duration))), function()
    self.timer = nil
    self:close()
  end)
end

return Osd
