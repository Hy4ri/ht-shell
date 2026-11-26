-- Widget: a Target plus lifecycle (timers, subscriptions, items) bound to one bar.
--
-- A widget module (widgets/<name>.lua) returns:
--   {
--     defaults = { ... },            -- default options, overridable from config
--     setup    = function(w) end,    -- build content, start timers/subscriptions
--     on       = { left_click = function(w, ev) end, ... },  -- default handlers
--     destroy  = function(w) end,    -- optional extra cleanup
--   }
--
-- Config handlers (spec.on) win over module handlers for the same event.
-- Inside a handler, `w:default(ev)` runs the module's handler for that event.
local Target = require("lib.target")
local util = require("lib.util")

local Widget = setmetatable({}, { __index = Target })
Widget.__index = Widget

-- bar: the owning bar; spec: normalized config entry; mod: widget module
function Widget.new(bar, spec, mod)
  local opts = util.merge(mod.defaults, spec)
  local handlers = {}
  if spec.on then handlers[#handlers + 1] = spec.on end
  if mod.on then handlers[#handlers + 1] = mod.on end

  local self = Target.new(bar.ctx, {
    name = spec.name,
    handlers = handlers,
    style = util.merge(mod.style, spec.style),
    vertical = bar.vertical,
    padding = opts.padding,
    length = opts.width,
    align = opts.align,
    tooltip = opts.tooltip,
  })
  setmetatable(self, Widget)
  self.bar = bar
  self.output = bar.port
  self.opts = opts
  self.mod = mod
  self.timers = {}
  self.unsubs = {}
  self.items = {}
  -- setContent during setup runs before the widget is attached; the bar lays
  -- out once after all widgets exist, later changes relayout immediately.
  self.onContentChanged = function() if self.attached then bar:relayout() end end

  if mod.setup then
    local ok, err = pcall(mod.setup, self)
    if not ok then
      util.log("error", "%s.setup: %s", self.name, tostring(err))
      self:setContent(self:text("!" .. self.name))
    end
  end
  return self
end

function Widget:default(ev)
  local h = self.mod.on and self.mod.on[ev.name]
  if type(h) == "function" then return h(self, ev) end
  if type(h) == "string" then util.spawn(h) end
end

-- Repeating timer, cancelled automatically when the widget goes away.
-- fn(w) runs every `ms`; pass immediate=true to also run it now.
function Widget:every(ms, fn, immediate)
  local backend = self.ctx.backend
  local slot = {}
  local function tick()
    if not self.alive then return end
    local ok, err = pcall(fn, self)
    if not ok then util.log("error", "%s timer: %s", self.name, tostring(err)) end
    if self.alive and not slot.cancelled then slot.timer = backend:addTimer(ms, tick) end
  end
  if immediate then tick() else slot.timer = backend:addTimer(ms, tick) end
  self.timers[#self.timers + 1] = slot
  return slot
end

function Widget:after(ms, fn)
  local slot = {}
  slot.timer = self.ctx.backend:addTimer(ms, function()
    if self.alive and not slot.cancelled then fn(self) end
  end)
  self.timers[#self.timers + 1] = slot
  return slot
end

-- Subscribe to a shared service (see lib/hypr.lua); unsubscribed on destroy.
function Widget:subscribe(service, fn)
  local unsub = service.subscribe(function(...)
    if not self.alive then return end
    local ok, err = pcall(fn, self, ...)
    if not ok then util.log("error", "%s subscriber: %s", self.name, tostring(err)) end
  end)
  self.unsubs[#self.unsubs + 1] = unsub
end

-- Text element in the bar's font/colour. Content helper, never receives mouse.
function Widget:text(str, o)
  o = o or {}
  local ht, palette = self.ctx.ht, self.ctx.palette
  local color = util.hex(ht, o.color or self.style.fg)
  return ht.TextBuilder.begin()
    :text(str or "")
    :color(function() return color or palette:text() end)
    :fontSize(ht.fontSize(o.size or ht.HT_FONT_SMALL))
    :commence()
  -- Not noEllipsize(true): in hyprtoolkit that also enables wrapping, and a
  -- wrapped bar label grows taller than the bar (UPSTREAM.md #10).
end

-- A text content with a cheap setter: w:label("x") then lbl:set("y").
function Widget:label(str, o)
  local el = self:text(str, o)
  self:setContent(el)
  local current = str or ""
  return {
    el = el,
    set = function(_, s)
      s = s or ""
      if s ~= current then
        current = s
        el:setText(s)
        self.onContentChanged()
      end
    end,
  }
end

-- Sub-target with its own hover/click/scroll state (e.g. one workspace).
-- Unhandled events bubble to the widget with ev.item = the item.
function Widget:item(o)
  o = o or {}
  local handlers = {}
  if o.on then handlers[1] = o.on end
  local it = Target.new(self.ctx, {
    name = self.name .. ":" .. (o.name or tostring(#self.items + 1)),
    parent = self,
    handlers = handlers,
    style = util.merge(self.style, o.style),
    vertical = self.vertical,
    padding = o.padding,
    length = o.width,
    align = o.align,
    tooltip = o.tooltip,
    data = o.data,
  })
  if o.content then it:setContent(o.content) end
  self.items[#self.items + 1] = it
  return it
end

-- Row (or column on vertical bars) holding several items as widget content.
function Widget:box(gap)
  local ht = self.ctx.ht
  local L = self.vertical and ht.ColumnLayoutBuilder or ht.RowLayoutBuilder
  return L.begin():gap(gap or 2)
    :size(self.vertical and ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)
                         or ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
    :commence()
end

-- Drop items (call before rebuilding item lists).
function Widget:clearItems()
  for _, it in ipairs(self.items) do it:destroy() end
  self.items = {}
end

-- Call after changing content size yourself (setContent, items, setText).
function Widget:relayout() self.onContentChanged() end

function Widget:spawn(cmd) util.spawn(cmd) end

function Widget:destroy()
  if not self.alive then return end
  if self.mod.destroy then pcall(self.mod.destroy, self) end
  for _, slot in ipairs(self.timers) do
    slot.cancelled = true
    if slot.timer then pcall(function() slot.timer:cancel() end) end
  end
  for _, u in ipairs(self.unsubs) do pcall(u) end
  self:clearItems()
  Target.destroy(self)
end

return Widget
