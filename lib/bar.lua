-- Bar: one layer-shell surface per output with start/center/end sections.
--
-- Layout (horizontal bar; vertical swaps axes):
--   window root
--   └ bg Rectangle (full size, bar colour/border)
--     └ area Null (inset by padding via margin, which shrinks it: exactly what we want here)
--       ├ start  Row  ABSOLUTE LEFT|VCENTER
--       ├ center Row  ABSOLUTE CENTER       (offset only to avoid the sides)
--       └ end    Row  ABSOLUTE RIGHT|VCENTER
local Widget = require("lib.widget")
local util = require("lib.util")
local theme = require("lib.theme")
local hypr = require("lib.hypr")

local Bar = {}
Bar.__index = Bar

-- wlr-layer-shell enums (hyprtoolkit takes the raw protocol values)
local LAYERS = { background = 0, bottom = 1, top = 2, overlay = 3 }
local A_TOP, A_BOTTOM, A_LEFT, A_RIGHT = 1, 2, 4, 8
local EDGES = {
  top    = { edge = A_TOP,    anchor = A_TOP | A_LEFT | A_RIGHT,    vertical = false },
  bottom = { edge = A_BOTTOM, anchor = A_BOTTOM | A_LEFT | A_RIGHT, vertical = false },
  left   = { edge = A_LEFT,   anchor = A_LEFT | A_TOP | A_BOTTOM,   vertical = true },
  right  = { edge = A_RIGHT,  anchor = A_RIGHT | A_TOP | A_BOTTOM,  vertical = true },
}

-- app: { ctx, config, loadWidget }; output: ht output handle
function Bar.new(app, output)
  local ht, cfg = app.ctx.ht, app.config.bar
  local e = EDGES[cfg.position]
  local self = setmetatable({
    app = app,
    ctx = app.ctx,
    output = output,
    port = output:port(),
    vertical = e.vertical,
    widgets = {},
    sections = {},
    conns = {},
    centerX = 0,
    centerY = 0,
  }, Bar)

  local m = cfg.margin
  local size = e.vertical and ht.vec2(cfg.size, 0) or ht.vec2(0, cfg.size)
  local exclusive = cfg.exclusive and cfg.size or 0
  if exclusive > 0 then
    -- reserve the bar plus the gap to the windows below it
    local gap = ({ top = m.bottom, bottom = m.top, left = m.right, right = m.left })[cfg.position]
    exclusive = exclusive + (gap or 0)
  end

  self.win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :app_title("ht-bar")
    :app_class(cfg.namespace)
    :preferred_output(output)
    :preferred_size(size)
    :layer(LAYERS[cfg.layer] or LAYERS.top)
    :anchor(e.anchor)
    :exclusive_edge(e.edge)
    :exclusive_zone(exclusive)
    :margin_top_left(ht.vec2(m.left, m.top))
    :margin_bottom_right(ht.vec2(m.right, m.bottom))
    :kb_interactive(0)
    :commence())

  local bgColor = util.hex(ht, cfg.background) or app.ctx.palette:background()
  local borderColor = util.hex(ht, cfg.border_color) or app.ctx.palette:accent()
  self.bg = ht.RectangleBuilder.begin()
    :color(function() return bgColor end)
    :border_color(function() return borderColor end)
    :border_thickness(cfg.border_width)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()

  self.area = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.area:set_margin(cfg.padding)
  self.bg:add_child(self.area)

  local L = e.vertical and ht.ColumnLayoutBuilder or ht.RowLayoutBuilder
  local sectionSize = e.vertical and ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)
                                  or ht.dynamic_size(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1)
  local flags = e.vertical and {
    start = ht.HT_POSITION_FLAG_TOP | ht.HT_POSITION_FLAG_HCENTER,
    center = ht.HT_POSITION_FLAG_CENTER,
    ["end"] = ht.HT_POSITION_FLAG_BOTTOM | ht.HT_POSITION_FLAG_HCENTER,
  } or {
    start = ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER,
    center = ht.HT_POSITION_FLAG_CENTER,
    ["end"] = ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER,
  }
  for _, name in ipairs({ "start", "center", "end" }) do
    local sec = L.begin():gap(cfg.spacing):size(sectionSize):commence()
    sec:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    sec:set_position_flag(flags[name], true)
    self.area:add_child(sec)
    self.sections[name] = sec
  end

  self.win:root():add_child(self.bg)

  -- Widgets
  local layout = app.config.layout
  for _, name in ipairs({ "start", "center", "end" }) do
    for _, raw in ipairs(layout[name] or {}) do
      self:addWidget(name, raw)
    end
  end

  self.conns[#self.conns + 1] = self.win:on_resized(function() self:positionCenter() end)
  self.conns[#self.conns + 1] = self.win:on_layer_closed(function() self:destroy() end)
  self.conns[#self.conns + 1] = output:on_removed(function() self:destroy() end)
  self.win:open()
  return self
end

function Bar:addWidget(section, raw)
  local spec = self.app.normalizeSpec(raw)
  if not spec then return end
  if spec.widget then
    self.seen = self.seen or {}
    if self.seen[spec.widget] then
      util.log("error", "duplicate layout id %s skipped", spec.widget)
      return
    end
    self.seen[spec.widget] = true
  end
  if spec.outputs and not spec.outputs[self.port] then return end
  local mod = self.app.loadWidget(spec)
  if not mod then return end
  local w = Widget.new(self, spec, mod)
  w.section = section
  self.sections[section]:add_child(w.el)
  self.widgets[#self.widgets + 1] = w
  w.attached = true
end

-- Map the live widget bounds in the bar surface onto its output. Use the
-- widget center on the long axis and the inward bar edge on the short axis.
function Bar:panelAnchor(widget)
  if self.dead or not widget.attached then return nil end
  local monitors = hypr.state and hypr.state.output_sizes
  local monitor = monitors and monitors[self.port]
  local section = self.sections[widget.section]
  if not monitor or not section then return nil end
  local axis = self.vertical and "y" or "x"
  local length = widget.el:size()[axis]
  if length <= 0 then return nil end
  local cfg = self.app.config.bar
  local m = cfg.margin
  local along = (self.vertical and m.top or m.left) + length / 2
  for _, el in ipairs({ self.bg, self.area, section, widget.el }) do
    along = along + el:pos_from_parent()[axis]
  end
  local size = self.bg:size()[self.vertical and "x" or "y"]
  local side = cfg.position
  if size <= 0 then return nil end
  local edge = side == "top" and (m.top + size)
    or side == "bottom" and (monitor.h - m.bottom - size)
    or side == "left" and (m.left + size)
    or (monitor.w - m.right - size)
  return { side = side, along = along, edge = edge, w = monitor.w, h = monitor.h }
end

-- Keep center at the output midpoint if possible. On a crowded bar, use
-- the closest position between the side sections without covering either.
function Bar:positionCenter()
  if self.dead then return end
  local axis = self.vertical and "y" or "x"
  local span = self.area:size()[axis]
  if span <= 0 then return end -- not yet configured by the compositor
  local sections, cfg = self.sections, self.app.config.bar
  local center = sections.center:size()[axis]
  local x, y = 0, 0
  if center > 0 then
    local start, ending = sections.start:size()[axis], sections["end"]:size()[axis]
    local min = math.ceil(start > 0 and start + cfg.spacing or 0)
    local max = math.floor(span - center - (ending > 0 and ending + cfg.spacing or 0))
    if min <= max then
      -- Match hyprtoolkit's rounding of the centered base position.
      local base = math.floor((span - center) / 2 + 0.5)
      local offset = math.max(min, math.min(base, max)) - base
      if self.vertical then y = offset else x = offset end
    else
      -- No visibility API on this toolkit. Park the center outside the
      -- surface, keeping it measurable but out of rendering and hit testing.
      if self.vertical then x = cfg.size + 1 else y = cfg.size + 1 end
    end
  end
  if x == self.centerX and y == self.centerY then return end
  sections.center:set_absolute_position(self.ctx.ht.vec2(x, y))
  self.centerX, self.centerY = x, y
end

-- Reflow after a widget's content changes size. hyprtoolkit re-lays-out only
-- the topmost AUTO-sized ancestor using its *old* box, so a longer label wraps
-- or ellipsizes instead of growing its section (UPSTREAM.md #9).
--
-- Repositioning the whole `area` walks every section and widget, which costs
-- ~20-35 ms on a busy bar. When we know which widget changed, repositioning
-- just its element reflows that widget inside its section with fresh preferred
-- sizes; the result is pixel-identical and takes ~1-4 ms.
function Bar:relayout(widget)
  if self.dead then return end
  local target = widget and widget.section and self.sections[widget.section]
    or (widget and widget.el)
    or self.area
  target:force_reposition()
  self:positionCenter()
end

function Bar:destroy()
  if self.dead then return end
  self.dead = true
  for _, w in ipairs(self.widgets) do w:destroy() end
  self.widgets = {}
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.app.bars[self.port] = nil
  pcall(function() self.win:close() end)
end

return Bar
