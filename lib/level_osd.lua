-- A transient level indicator, separate from the desktop notification stack.
local colors = require("colors")
local theme = require("lib.theme")
local util = require("lib.util")
local hypr = require("lib.hypr")
local OverlayOutputs = require("lib.overlay_outputs")
local ScreenPosition = require("lib.screen_position")

local Osd = {}
Osd.__index = Osd

local WIDTH, HEIGHT, INSET = 252, 60, 14
local TRACK_W, TRACK_H = WIDTH - INSET * 2, 6
local LAYER_OVERLAY, MARGIN = 3, 28

function Osd.new(app)
  return setmetatable({ app = app, ctx = app.ctx, windows = {} }, Osd)
end

function Osd:closeWindow(port)
  local surface = self.windows[port]
  if not surface then return end
  self.windows[port] = nil
  if surface.closed then surface.closed:disconnect() end
  surface.win:close()
end

function Osd:close()
  if self.timer then self.timer:cancel(); self.timer = nil end
  for port in pairs(self.windows) do self:closeWindow(port) end
end

function Osd:build(output, pos)
  local ht = self.ctx.ht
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
  local function text(align, maxW)
    local el = ht.TextBuilder.begin():text("")
      :font_size(ht.font_size(ht.HT_FONT_TEXT)):color(color(colors.fg))
      :clamp_size(ht.vec2(maxW, 20)):commence()
    el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    el:set_position_flag(align | ht.HT_POSITION_FLAG_VCENTER, true)
    header:add_child(el)
    return el
  end
  local label = text(ht.HT_POSITION_FLAG_LEFT, TRACK_W - 60)
  local value = text(ht.HT_POSITION_FLAG_RIGHT, 56)

  local track = ht.RectangleBuilder.begin():size(size(TRACK_W, TRACK_H))
    :color(color(colors.bg_deep)):rounding(TRACK_H // 2):commence()
  track:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  track:set_absolute_position(ht.vec2(INSET, HEIGHT - INSET - TRACK_H))
  card:add_child(track)
  local fill = ht.RectangleBuilder.begin():size(size(1, TRACK_H))
    :color(color(colors.transparent)):rounding(TRACK_H // 2):commence()
  track:add_child(fill)
  return {win = win, label = label, value = value, fill = fill, position = pos.name}
end

function Osd:show(label, percent, muted)
  local cfg = self.app.config.osd
  if cfg.enabled == false then return end
  local targets = OverlayOutputs.resolve(self.ctx.backend:get_outputs(), cfg.output, hypr.state and hypr.state.focused)
  local pos = ScreenPosition.layout(cfg.position, MARGIN, MARGIN, "bottom-center")
  for port, surface in pairs(self.windows) do
    if not targets[port] or surface.position ~= pos.name then self:closeWindow(port) end
  end
  if not next(targets) then self:close(); return end

  local ht = self.ctx.ht
  local fill = muted and 0 or math.max(0, math.min(100, percent))
  local width = math.max(1, math.floor(TRACK_W * fill / 100 + 0.5))
  local color = util.hex(ht, fill == 0 and colors.transparent or colors.accent)
  local value = muted and "Muted" or ("%.0f%%"):format(percent)
  for port, output in pairs(targets) do
    local surface = self.windows[port]
    local isNew = not surface
    if isNew then
      surface = self:build(output, pos)
      self.windows[port] = surface
      surface.closed = surface.win:on_layer_closed(function()
        if self.windows[port] == surface then self:closeWindow(port) end
      end)
    end
    surface.label:set_text(label)
    surface.value:set_text(value)
    surface.fill:rebuild():size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, TRACK_H))
      :color(function() return color end):commence()
    if isNew then surface.win:open() end
  end

  if self.timer then self.timer:cancel() end
  local duration = tonumber(cfg.timeout_ms) or 1400
  self.timer = self.ctx.backend:add_timer(math.floor(math.max(100, math.min(10000, duration))), function()
    self.timer = nil
    self:close()
  end)
end

return Osd
