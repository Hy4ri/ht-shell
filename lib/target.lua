-- EventTarget: one hoverable/clickable box in the bar.
--
-- hyprtoolkit delivers pointer events only to the deepest element that accepts
-- mouse input (no bubbling). So every target owns exactly one mouse-receiving
-- Rectangle, and content placed inside a target must NOT receive mouse input
-- (no Buttons, no setTooltip on content) or it will steal the events.
--
-- Raw toolkit callbacks are turned into semantic events:
--   hover_enter, hover_leave, hover (motion)
--   press, release                       (ev.button, ev.modifiers)
--   left_click, right_click, middle_click, back_click, forward_click, click
--   left_double_click, ..., double_click
--   scroll (raw: ev.dx, ev.dy)
--   scroll_up, scroll_down, scroll_left, scroll_right (ev.steps)
--
-- Handlers come from `handlers` (config overrides first, then module defaults).
-- A handler is a function(target, ev) or a shell command string. Events a target
-- doesn't handle bubble to its parent target (items -> widget), with ev.item set.
local colors = require("colors")
local Palette = require("lib.palette")
local util = require("lib.util")
local theme = require("lib.theme")

local Target = {}
Target.__index = Target

-- Toolkit button codes lifted from ht.MOUSE_BUTTON_* when present. The
-- fallback numbers are the probed enum values (UNKNOWN=0, LEFT=1, RIGHT=2,
-- MIDDLE=3, BACK=4, FORWARD=5; probed 2026-12-11 on hyprtoolkit 9733214).
local function buttonNames(ht)
  return {
    [ht.MOUSE_BUTTON_LEFT or 1] = "left",
    [ht.MOUSE_BUTTON_RIGHT or 2] = "right",
    [ht.MOUSE_BUTTON_MIDDLE or 3] = "middle",
    [ht.MOUSE_BUTTON_BACK or 4] = "back",
    [ht.MOUSE_BUTTON_FORWARD or 5] = "forward",
  }
end

-- ctx: { ht, backend, palette, style, events, trace }
function Target.new(ctx, opts)
  local ht = ctx.ht
  local baseStyle = Palette.sanitizeStyle(ctx.style, "style")
  local ownStyle = Palette.sanitizeStyle(opts.style, opts.name or "target")
  local self = setmetatable({
    ctx = ctx,
    name = opts.name or "target",
    parent = opts.parent,               -- bubbling target (widget for items)
    handlers = opts.handlers or {},     -- ordered list of handler tables
    style = util.merge(baseStyle, ownStyle),
    vertical = opts.vertical,
    selected = opts.selected and true or false,
    hovered = false,
    pressed = {},                       -- button name -> {x, y}
    pos = { x = 0, y = 0 },
    lastClick = nil,
    scrollAcc = { x = 0, y = 0 },
    scrollAt = 0,
    alive = true,
    buttons = buttonNames(ht),          -- toolkit code -> semantic button name
    data = opts.data,                   -- free slot for widget code
  }, Target)

  local s = self.style
  self.colors = {
    bg = util.hex(ht, Palette.resolveVar(s.bg) or colors.transparent),
    hover = util.hex(ht, Palette.resolveVar(s.hover) or colors.hover),
    active = util.hex(ht, Palette.resolveVar(s.active) or colors.pressed),
    selected = s.selected and util.hex(ht, Palette.resolveVar(s.selected)) or nil,
  }

  local sizeW, sizeH
  if self.vertical then
    sizeW, sizeH = ht.HT_SIZE_PERCENT, (opts.length and ht.HT_SIZE_ABSOLUTE or ht.HT_SIZE_AUTO)
    self.el = ht.RectangleBuilder.begin()
      :color(function() return self:currentColor() end)
      :rounding(theme.from(ctx))
      :size(ht.dynamic_size(sizeW, sizeH, 1, opts.length or 0))
      :commence()
  else
    sizeW, sizeH = (opts.length and ht.HT_SIZE_ABSOLUTE or ht.HT_SIZE_AUTO), ht.HT_SIZE_PERCENT
    self.el = ht.RectangleBuilder.begin()
      :color(function() return self:currentColor() end)
      :rounding(theme.from(ctx))
      :size(ht.dynamic_size(sizeW, sizeH, opts.length or 0, 1))
      :commence()
  end
  self.paintedColor = self:currentColor()
  if opts.animate ~= false then
    pcall(function() self.el:animate_color(ht.Animation.fast) end)
  end

  -- Inner flow: [pad] content [pad]. Spacers pad inside the hover box;
  -- setMargin would inset the box itself, shrinking the clickable area.
  local Layout = self.vertical and ht.ColumnLayoutBuilder or ht.RowLayoutBuilder
  self.inner = Layout.begin()
    :gap(0)
    :size(self.vertical and ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)
                         or ht.dynamic_size(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
    :commence()
  self.inner:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  local align = opts.align or "center"
  local flag = ht.HT_POSITION_FLAG_CENTER
  if not self.vertical and align == "left" then
    flag = ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER
  elseif not self.vertical and align == "right" then
    flag = ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER
  elseif self.vertical and align == "left" then
    flag = ht.HT_POSITION_FLAG_TOP | ht.HT_POSITION_FLAG_HCENTER
  elseif self.vertical and align == "right" then
    flag = ht.HT_POSITION_FLAG_BOTTOM | ht.HT_POSITION_FLAG_HCENTER
  end
  self.inner:set_position_flag(flag, true)
  self.el:add_child(self.inner)

  self.padding = opts.padding or s.padding or 8
  self:setContent(nil)

  if opts.tooltip then self:setTooltip(opts.tooltip) end
  self:wire()
  return self
end

function Target:spacer()
  local ht = self.ctx.ht
  local w, h = self.padding, 1
  if self.vertical then w, h = 1, self.padding end
  return ht.NullBuilder.begin():size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h)):commence()
end

-- Replace the content. `el` may be nil (empty target keeps its padding).
function Target:setContent(el)
  self.content = el
  self.inner:clear_children()
  if self.padding > 0 then self.inner:add_child(self:spacer()) end
  if el then self.inner:add_child(el) end
  if self.padding > 0 then self.inner:add_child(self:spacer()) end
  if self.onContentChanged then self.onContentChanged() end
end

-- Change padding in place without replacing the mouse target. Returns true
-- when the owning widget needs to relayout its item row.
function Target:setPadding(px)
  if self.padding == px then return false end
  self.padding = px
  self:setContent(self.content)
  return true
end

function Target:currentColor()
  if next(self.pressed) then return self.colors.active end
  if self.hovered then return self.colors.hover end
  if self.colors.status then return self.colors.status end
  if self.selected and self.colors.selected then return self.colors.selected end
  return self.colors.bg
end

-- Re-evaluate the color function. rebuild():commence() replays builder data,
-- which calls our color fn again; there is no lighter "recheck" in the API.
function Target:repaint()
  if not self.alive then return end
  -- A selection change under hover, or a second pressed button, does not
  -- change the effective paint. Leave the in-flight animation alone.
  local color = self:currentColor()
  if color == self.paintedColor then return end
  self.el:rebuild():commence()
  self.paintedColor = color
end

-- An optional status fill overrides the normal selected/idle fill, while
-- keeping the selected flag (e.g. the current workspace can still be urgent).
function Target:setSelected(on, statusColor)
  on = on and true or false
  if self.selected == on and self.statusColor == statusColor then return end
  self.selected = on
  if self.statusColor ~= statusColor then
    self.statusColor = statusColor
    self.colors.status = util.hex(self.ctx.ht, Palette.resolveVar(statusColor) or statusColor)
  end
  self:repaint()
end

-- Native hyprtoolkit tooltips are opt-in via bar.native_tooltips (the old
-- tooltip UAF in hyprtoolkit#166/#167/#171 is fixed, so opting in is safe).
-- Measured 2026-12-11 on hyprtoolkit 9733214: repro/r12 (hover, leave
-- tooltip) stays alive exit 0; repro/r07 parent clicks pass through a
-- tooltip-bearing child. Default stays off pending an explicit flip.
-- The text is always kept in self.tooltip for widgets that want to show it themselves.
function Target:setTooltip(text)
  self.tooltip = text
  if self.ctx.nativeTooltips then self.el:set_tooltip(text or "") end
end

-- Find the handler for an event name, walking this target then its parents.
function Target:findHandler(name)
  local t = self
  while t do
    for _, set in ipairs(t.handlers) do
      local h = set[name]
      if h ~= nil and h ~= "" then return h, t end
    end
    t = t.parent
  end
end

-- Run a resolved handler on this target.
-- Supported values:
--   false / "none"       -> explicitly disabled (no-op)
--   "action:<name>"      -> invoke plugin action (or "<plugin>.<action>")
--   "cmd:<command>"      -> spawn shell command
--   "<command>"          -> spawn shell command
--   function(owner, ev)  -> Lua callback
function Target:runHandler(h, ev, name)
  if h == nil or h == "" or h == false or h == "none" then return end
  if type(h) == "string" then
    if h:sub(1, 7) == "action:" then
      local act = h:sub(8):match("^%s*(.-)%s*$")
      local widget = (ev and ev.widget) or self
      if act == "" then
        util.log("warn", "%s.%s: empty action name", self.name, tostring(name))
      elseif type(widget.action) == "function" then
        local actName
        local args = {}
        for token in act:gmatch("%S+") do
          if not actName then actName = token else args[#args + 1] = token end
        end
        if #args > 0 then
          local unpack = table.unpack or unpack
          widget:action(actName, unpack(args, 1, #args))
        else
          widget:action(actName)
        end
      else
        util.log("warn", "%s.%s: target has no action dispatcher for %q", self.name, tostring(name), act)
      end
      return
    end
    if h:sub(1, 4) == "cmd:" then
      local cmd = h:sub(5):match("^%s*(.-)%s*$")
      if cmd ~= "" then util.spawn(cmd) end
      return
    end
    util.spawn(h)
  elseif type(h) == "function" then
    local ok, err = pcall(h, self, ev)
    if not ok then util.log("error", "%s.%s: %s", self.name, tostring(name), tostring(err)) end
  end
end

function Target:emit(name, ev)
  ev = ev or {}
  ev.name = name
  ev.target = self
  ev.item = self.parent and self or nil
  local root = self
  while root.parent do root = root.parent end
  ev.widget = root
  if self.ctx.trace then
    local detail = ev.button or (ev.steps and ("steps=" .. ev.steps))
      or ((ev.dx or ev.dy) and string.format("dx=%g dy=%g", ev.dx, ev.dy)) or ""
    util.log("event", "%s %s %s", self.name, name, detail)
  end
  local h, owner = self:findHandler(name)
  if h == nil then return false end
  local app = root.bar and root.bar.app
  if app and (name == "click" or name:sub(-6) == "_click") then
    -- Scope the source to this synchronous dispatch, including action aliases
    -- and custom handlers that call shell.panel directly.
    local previous = app.barClick
    app.barClick = root
    local ok, err = pcall(owner.runHandler, owner, h, ev, name)
    app.barClick = previous
    if not ok then error(err, 0) end
  else
    owner:runHandler(h, ev, name)
  end
  return true
end

function Target:inside(x, y)
  local sz = self.el:size()
  return x >= 0 and y >= 0 and x <= sz.x and y <= sz.y
end

function Target:wire()
  local el = self.el
  local cfg = self.ctx.events
  el:set_receives_mouse(true)

  el:set_mouse_enter(function(p)
    if not self.alive then return end
    self.hovered = true
    self.pos.x, self.pos.y = p.x, p.y
    self:repaint()
    self:emit("hover_enter", { x = p.x, y = p.y })
  end)

  el:set_mouse_leave(function()
    if not self.alive then return end
    self.hovered = false
    self.pressed = {}
    self.scrollAcc.x, self.scrollAcc.y = 0, 0
    self:repaint()
    self:emit("hover_leave", {})
  end)

  el:set_mouse_move(function(p)
    if not self.alive then return end
    self.pos.x, self.pos.y = p.x, p.y
    -- motion is hot: only build an event if someone listens
    if self:findHandler("hover") then self:emit("hover", { x = p.x, y = p.y }) end
  end)

  el:set_mouse_button(function(code, down)
    if not self.alive then return end
    local button = self.buttons[code] or ("button" .. tostring(code))
    -- Held-modifier mask from the backend (probed: backend:current_modifiers()
    -- returns a number, 0 when nothing is held). Older/back-end-less contexts
    -- simply report 0.
    local mods = 0
    local be = self.ctx.backend
    if be and be.current_modifiers then
      local ok, m = pcall(function() return be:current_modifiers() end)
      if ok and type(m) == "number" then mods = m end
    end
    local x, y = self.pos.x, self.pos.y
    if down then
      self.pressed[button] = { x = x, y = y }
      self:repaint()
      self:emit("press", { button = button, x = x, y = y, modifiers = mods })
      return
    end

    local start = self.pressed[button]
    self.pressed[button] = nil
    self:repaint()
    self:emit("release", { button = button, x = x, y = y, modifiers = mods })
    -- Pointer focus is locked while a button is held, so a release outside the
    -- box still lands here. Only count it as a click if it ended inside.
    if not start or not self:inside(x, y) then return end

    local ev = { button = button, x = x, y = y, modifiers = mods }
    self:emit(button .. "_click", ev)
    self:emit("click", { button = button, x = x, y = y })

    local now = util.monoMs()
    local last = self.lastClick
    if last and last.button == button and now - last.t <= cfg.double_click_ms
        and math.abs(last.x - x) <= cfg.double_click_slop and math.abs(last.y - y) <= cfg.double_click_slop then
      self.lastClick = nil
      self:emit(button .. "_double_click", { button = button, x = x, y = y })
      self:emit("double_click", { button = button, x = x, y = y })
    else
      self.lastClick = { button = button, t = now, x = x, y = y }
    end
  end)

  el:set_mouse_axis(function(axis, amount, value120, source)
    -- axis_stop arrives as a 0 delta; it carries no motion
    if not self.alive or (amount == 0 and (not value120 or value120 == 0)) then return end
    local now = util.monoMs()
    if now - self.scrollAt > cfg.scroll_reset_ms then
      self.scrollAcc.x, self.scrollAcc.y = 0, 0
    end
    self.scrollAt = now

    local horizontal = (axis == self.ctx.ht.AXIS_AXIS_HORIZONTAL)
    self:emit("scroll", { dx = horizontal and amount or 0, dy = horizontal and 0 or amount })

    local steps = 0
    local key = horizontal and "x" or "y"
    if (source == self.ctx.ht.AXIS_SOURCE_WHEEL or (value120 and value120 ~= 0)) and value120 and value120 ~= 0 then
      local acc = (self.scrollAcc[key] or 0) + (value120 / 120)
      steps = (acc >= 0) and math.floor(acc) or -math.floor(-acc)
      self.scrollAcc[key] = acc - steps
    else
      -- Accumulate continuous deltas into discrete steps so touchpad swipes
      -- produce sane scroll_* events.
      local acc = self.scrollAcc[key] + amount
      local step = cfg.scroll_step
      steps = (acc >= 0) and math.floor(acc / step) or -math.floor(-acc / step)
      if steps ~= 0 then acc = acc - steps * step end
      self.scrollAcc[key] = acc
    end

    if steps ~= 0 then
      local name
      if horizontal then name = steps > 0 and "scroll_right" or "scroll_left"
      else name = steps > 0 and "scroll_down" or "scroll_up" end
      self:emit(name, { steps = math.abs(steps) })
    end
  end)
end

function Target:destroy()
  self.alive = false
  local el = self.el
  el:set_mouse_enter(nil); el:set_mouse_leave(nil); el:set_mouse_move(nil)
  el:set_mouse_button(nil); el:set_mouse_axis(nil)
end

return Target
