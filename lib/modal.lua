-- Modal: reusable centered overlay layer-shell window for ht-shell.
--
-- Usage:
--   local Modal = require("lib.modal")
--   local m = Modal.new(ctx, {
--     output = output,
--     title = "My Window",
--     namespace = "ht-my-window",
--     width = 640,
--     height = 420,
--     on_key = function(ev) ... end,
--     on_scroll = function(axis, delta) ... end,
--     on_close = function() ... end,
--   })
--   m.body:addChild(...)
--   m:open()
local colors = require("colors")
local util = require("lib.util")

local Modal = {}
Modal.__index = Modal

local LAYERS = { background = 0, bottom = 1, top = 2, overlay = 3 }
local ANCHOR_ALL = 1 | 2 | 4 | 8

Modal.THEME = {
  backdrop       = colors.card.backdrop,
  bg             = colors.card.bg,
  border         = colors.card.border,
  surface        = colors.button.bg,
  surface_hover  = colors.button.hover,
  surface_active = colors.button.pressed,
  accent         = colors.card.border_critical,
  danger_hover   = colors.button.danger,
  fg             = colors.button.fg,
  muted          = colors.text.muted,
}

Modal.KEY = {
  ESCAPE    = 0xff1b,
  RETURN    = 0xff0d,
  TAB       = 0xff09,
  BACKSPACE = 0xff08,
  LEFT      = 0xff51,
  UP        = 0xff52,
  RIGHT     = 0xff53,
  DOWN      = 0xff54,
  PAGE_UP   = 0xff55,
  PAGE_DOWN = 0xff56,
}

-- Reusable clickable button matching the modal dark style.
-- Returns (boxElement, textElement).
function Modal.button(ht, label, opts)
  opts = opts or {}
  local T = Modal.THEME
  local w = opts.width or 72
  local h = opts.height or 30
  local hovered, pressed = false, false
  local bgNorm = util.hex(ht, opts.bg or T.surface)
  local bgHov = util.hex(ht, opts.hover or T.surface_hover)
  local bgAct = util.hex(ht, opts.active or T.surface_active)
  local fgCol = util.hex(ht, opts.fg or T.fg)
  local borderCol = util.hex(ht, opts.border or T.border)
  local focusCol = opts.focus_color and util.hex(ht, opts.focus_color) or borderCol

  local box = ht.RectangleBuilder.begin()
    :color(function()
      if pressed then return bgAct end
      return hovered and bgHov or bgNorm
    end)
    :borderColor(function()
      return opts.focused and opts.focused() and focusCol or borderCol
    end)
    :borderThickness(opts.border_width ~= nil and opts.border_width or 1)
    :rounding(opts.rounding ~= nil and opts.rounding or 4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()
  pcall(function() box:animateColor(ht.Animation.Fast) end)

  local textBuilder = ht.TextBuilder.begin()
    :text(label)
    :color(function() return fgCol end)
    :fontSize(ht.fontSize(opts.font_size or ht.HT_FONT_SMALL))
  if opts.text_clamp then textBuilder:clampSize(ht.vec2(w - (opts.align_left and 24 or 12), h)) end
  local txt = textBuilder:commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  local align = opts.align_left and (ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER)
    or ht.HT_POSITION_FLAG_CENTER
  if opts.align_left then txt:setMargin(12) end
  txt:setPositionFlag(align, true)
  box:addChild(txt)

  box:setReceivesMouse(true)
  box:setMouseEnter(function()
    hovered = true
    box:rebuild():commence()
  end)
  box:setMouseLeave(function()
    hovered = false
    pressed = false
    box:rebuild():commence()
  end)
  box:setMouseButton(function(btn, down)
    if btn ~= 1 then return end
    pressed = down and true or false
    box:rebuild():commence()
    if down and opts.onClick then opts.onClick() end
  end)

  return box, txt
end

-- Vertically centered text helper for modal rows.
function Modal.text(ht, str, opts)
  opts = opts or {}
  local col = util.hex(ht, opts.color or Modal.THEME.fg)
  local b = ht.TextBuilder.begin()
    :text(str or "")
    :color(function() return col end)
    :fontSize(ht.fontSize(opts.font_size or ht.HT_FONT_SMALL))
  if opts.clamp then b:clampSize(opts.clamp) end
  local el = b:commence()
  if opts.vcenter ~= false then
    el:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  end
  return el
end

-- Full-width row with left-aligned and right-aligned groups (flush to edges).
-- Returns { el, left, right }.
function Modal.splitRow(ht, height, gap)
  local el = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, height or 34))
    :commence()
  local rowSize = ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1)

  local left = ht.RowLayoutBuilder.begin():gap(gap or 10):size(rowSize):commence()
  left:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  left:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  el:addChild(left)

  local right = ht.RowLayoutBuilder.begin():gap(gap or 10):size(rowSize):commence()
  right:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  right:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
  el:addChild(right)

  return { el = el, left = left, right = right }
end

-- Native vertical viewport. Keep headings, search and footer outside it.
-- The column lays out real rows; reserve a gutter for the scrollbar.
function Modal.scrollList(ht, parent, opts)
  local contentWidth = opts.content_width or (opts.width - 12)
  local scroll = ht.ScrollAreaBuilder.begin():scrollY(true):scrollX(false):showScrollbar(true)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width, opts.height)):commence()
  local column = ht.ColumnLayoutBuilder.begin():gap(opts.gap or 0)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, contentWidth, 0)):commence()
  scroll:addChild(column)
  parent:addChild(scroll)
  return {ht = ht, scroll = scroll, column = column, height = opts.height, width = contentWidth}
end

function Modal.scrollTo(view, y)
  view.scroll:setScroll(view.ht.vec2(0, math.max(0, y)))
end

function Modal.revealSpan(view, top, height)
  local y = view.scroll:getCurrentScroll().y
  if top < y then
    Modal.scrollTo(view, top)
  elseif top + height > y + view.height then
    Modal.scrollTo(view, math.min(top, top + height - view.height))
  end
end

function Modal.revealRow(view, index, rowHeight, gap)
  if index and index >= 1 then Modal.revealSpan(view, (index - 1) * (rowHeight + (gap or 0)), rowHeight) end
end

function Modal.scrollPage(view, direction)
  Modal.scrollTo(view, view.scroll:getCurrentScroll().y + direction * math.max(1, view.height - 44))
end

-- A small result set should not scroll through blank pooled items. For larger
-- sets, spacers before and after the pool stand in for unmounted rows.
function Modal.mountPooledRows(view, rows, top, bottom, total)
  local count, virtual = math.min(#rows, total), total > #rows
  if view.mountedRows == count and view.virtualRows == virtual then return end
  view.mountedRows, view.virtualRows = count, virtual
  view.column:clearChildren()
  if virtual then view.column:addChild(top) end
  for i = 1, count do view.column:addChild(rows[i].el) end
  if virtual then view.column:addChild(bottom) end
end

-- Opt in only for a virtualized list that needs to know when its visible range
-- changes. hyprtoolkit-lua exposes the current offset but no scroll signal.
function Modal.watchScroll(backend, view, callback)
  local active, timer, previous = true, nil, view.scroll:getCurrentScroll().y
  local function tick()
    if not active then return end
    local y = view.scroll:getCurrentScroll().y
    if y ~= previous then previous = y; callback(y) end
    if active then timer = backend:addTimer(25, tick) end
  end
  timer = backend:addTimer(25, tick)
  return function()
    active = false
    if timer then timer:cancel(); timer = nil end
  end
end

function Modal.new(ctx, opts)
  opts = opts or {}
  local ht = ctx.ht
  local T = Modal.THEME
  local layer = type(opts.layer) == "number" and opts.layer or (LAYERS[opts.layer or "overlay"] or LAYERS.overlay)

  local self = setmetatable({
    ctx = ctx,
    opts = opts,
    opened = false,
    closed = false,
    conns = {},
  }, Modal)

  self.win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :appTitle(opts.title or "ht-modal")
    :appClass(opts.namespace or "ht-modal")
    :preferredOutput(opts.output)
    :preferredSize(ht.vec2(0, 0))
    :layer(layer)
    :anchor(ANCHOR_ALL)
    :exclusiveZone(-1)
    :kbInteractive(opts.kb_interactive ~= nil and opts.kb_interactive or 1)
    :commence())

  -- Fullscreen dim backdrop (clicking outside the card dismisses).
  local transparent = util.hex(ht, colors.transparent)
  local backdropCol = (opts.backdrop == false) and transparent
    or util.hex(ht, opts.backdrop or T.backdrop)
    or transparent
  self.backdrop = ht.RectangleBuilder.begin()
    :color(function() return backdropCol end)
    :borderThickness(0)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  if opts.close_on_backdrop ~= false then
    self.backdrop:setReceivesMouse(true)
    self.backdrop:setMouseButton(function(btn, down)
      if down and btn == 1 then self:close() end
    end)
  end
  self.win:root():addChild(self.backdrop)

  -- Centered modal card (swallows clicks so clicking inside does not dismiss).
  local cardBg = util.hex(ht, opts.background or T.bg)
  local cardBorder = util.hex(ht, opts.border_color or T.border)
  self.card = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(opts.border_width ~= nil and opts.border_width or 1)
    :rounding(opts.rounding ~= nil and opts.rounding or 10)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width or 640, opts.height or 420))
    :commence()
  self.card:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.card:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  self.card:setReceivesMouse(true)
  self.card:setMouseButton(function() end)
  if opts.on_scroll then
    self.card:setMouseAxis(function(axis, delta)
      opts.on_scroll(axis, delta)
    end)
  end
  self.backdrop:addChild(self.card)

  -- Padded vertical body container for caller content.
  self.body = ht.ColumnLayoutBuilder.begin()
    :gap(opts.gap ~= nil and opts.gap or 12)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.body:setMargin(opts.padding ~= nil and opts.padding or 16)
  self.card:addChild(self.body)

  -- Keyboard & compositor lifecycle.
  self:track(self.win:onKeyboardKey(function(ev)
    if not ev.down then return end
    if opts.close_on_escape ~= false and ev.xkbKeysym == Modal.KEY.ESCAPE then
      self:close()
      return
    end
    if opts.on_key then opts.on_key(ev) end
  end))

  self:track(self.win:onLayerClosed(function() self:close() end))
  if opts.output then
    self:track(opts.output:onRemoved(function() self:close() end))
  end

  return self
end

-- Register a signal connection to be automatically disconnected on close.
function Modal:track(conn)
  if conn then self.conns[#self.conns + 1] = conn end
  return conn
end

function Modal:isOpen()
  return self.opened and not self.closed
end

function Modal:relayout()
  if self:isOpen() and self.card then self.card:forceReposition() end
end

function Modal:open()
  if self.opened or self.closed then return end
  self.opened = true
  self.win:open()
end

function Modal:close()
  if self.closed then return end
  self.closed = true
  self.opened = false
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.conns = {}
  local win = self.win
  self.win = nil
  if win then pcall(function() win:close() end) end
  if self.opts.on_close then self.opts.on_close() end
end

return Modal
