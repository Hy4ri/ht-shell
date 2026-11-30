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
local theme = require("lib.theme")
local icons = require("lib.bar_icons")

local Modal = {}
Modal.__index = Modal

local LAYERS = { background = 0, bottom = 1, top = 2, overlay = 3 }
local ANCHOR_ALL = 1 | 2 | 4 | 8

Modal.THEME = {
  backdrop       = colors.scrim,
  bg             = colors.sec_bg,
  border         = colors.border,
  surface        = colors.surface,
  surface_hover  = colors.hover,
  surface_active = colors.pressed,
  accent         = colors.accent,
  danger_hover   = colors.danger,
  fg             = colors.fg,
  muted          = colors.muted,
  pad            = 14,
  gap            = 8,
  header         = 44,
  control_h      = 36,
}

local BUTTONS = {
  row = {
    bg = colors.surface, hover = colors.hover, active = colors.pressed,
    fg = colors.fg, border = colors.border, align_left = true,
  },
  default = {
    bg = colors.surface, hover = colors.hover, active = colors.pressed,
    fg = colors.fg, border = colors.border, align_left = false,
  },
  secondary = {
    bg = colors.surface, hover = colors.hover, active = colors.pressed,
    fg = colors.fg, border = colors.border, align_left = false,
  },
  active = {
    bg = colors.surface, hover = colors.hover, active = colors.pressed,
    fg = colors.fg, border = colors.border, align_left = false,
  },
  primary = {
    bg = colors.accent, hover = colors.danger, active = colors.danger,
    fg = colors.fg, border = colors.accent, align_left = false,
  },
  danger = {
    bg = colors.danger, hover = colors.danger, active = colors.danger,
    fg = colors.fg, hover_fg = colors.fg, border = colors.accent,
    align_left = false,
  },
  ghost = {
    bg = colors.transparent, hover = colors.hover, active = colors.pressed,
    fg = colors.muted, border = colors.transparent, border_width = 0, align_left = false,
  },
}

-- Snap a slider value onto its step and keep it inside the range.
function Modal.snap(value, minV, maxV, step)
  minV, maxV = tonumber(minV) or 0, tonumber(maxV) or 100
  if maxV < minV then minV, maxV = maxV, minV end
  if maxV == minV then return minV end
  local n = tonumber(value) or minV
  if n < minV then n = minV elseif n > maxV then n = maxV end
  step = tonumber(step) or 0
  if step > 0 then
    n = minV + math.floor((n - minV) / step + 0.5) * step
    if n < minV then n = minV elseif n > maxV then n = maxV end
  end
  return n
end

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
  local variant = BUTTONS[opts.variant or "default"] or BUTTONS.default
  local enabled = opts.enabled ~= false
  local w = opts.width or 72
  local h = opts.height or T.control_h
  local fill = opts.fill and true or false
  local alignLeft = opts.align_left
  if alignLeft == nil then alignLeft = variant.align_left end
  local hovered, pressed = false, false
  local selected = opts.selected and true or false
  local bgNorm = util.hex(ht, not enabled and colors.sec_bg or (selected and colors.accent_bg or (opts.bg or variant.bg)))
  local bgHov = util.hex(ht, opts.hover or variant.hover)
  local bgAct = util.hex(ht, opts.active or variant.active)
  local fgRest = util.hex(ht, not enabled and colors.muted or (selected and colors.fg or (opts.fg or variant.fg)))
  local fgHov = util.hex(ht, opts.hover_fg or variant.hover_fg or (selected and colors.fg or (opts.fg or variant.fg)))
  local borderCol = util.hex(ht, not enabled and colors.border or (selected and colors.accent or (opts.border or variant.border)))
  local focusCol = util.hex(ht, opts.focus_color or colors.accent)
  local borderW = opts.border_width
  if borderW == nil then borderW = selected and 1 or (variant.border_width ~= nil and variant.border_width or 1) end

  local sizeW = fill and ht.HT_SIZE_PERCENT or ht.HT_SIZE_ABSOLUTE
  local sizeN = fill and 1 or w
  local box = ht.RectangleBuilder.begin()
    :color(function()
      if not enabled then return bgNorm end
      if pressed then return bgAct end
      return hovered and bgHov or bgNorm
    end)
    :borderColor(function()
      if opts.focused and opts.focused() then return focusCol end
      return borderCol
    end)
    :borderThickness(borderW)
    :rounding(theme.resolve(opts.rounding))
    :size(ht.dynamicSize(sizeW, ht.HT_SIZE_ABSOLUTE, sizeN, h))
    :commence()
  pcall(function() box:animateColor(ht.Animation.Fast) end)

  local iconSpec = opts.icon and icons.resolve(opts.icon) or nil
  local iconPx = opts.icon_size or 16
  local iconEl = nil
  if type(iconSpec) == "table" and ht.ImageBuilder then
    local iconColor = not enabled and colors.muted or (selected and colors.fg or (opts.fg or variant.fg))
    local svg = iconSpec.path and (icons.svg(iconSpec, iconColor, iconPx) or icons.svg(iconSpec, colors.fg, iconPx))
      or (iconSpec.is_svg and (icons.svgFile(iconSpec.file, iconColor) or icons.svgFile(iconSpec.file, colors.fg)))
    if svg then
      local ok, el = pcall(function()
        return ht.ImageBuilder.begin()
          :data(svg)
          :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, iconPx, iconPx))
          :commence()
      end)
      if ok and el then iconEl = el end
    elseif iconSpec.file then
      local f = io.open(iconSpec.file, "rb")
      if f then
        f:close()
        local ok, el = pcall(function()
          return ht.ImageBuilder.begin()
            :path(iconSpec.file)
            :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, iconPx, iconPx))
            :commence()
        end)
        if ok and el then iconEl = el end
      end
    end
  end

  local iconPad = iconEl and (iconPx + 18) or 0
  local clampW = (fill and 480 or w) - (alignLeft and 24 or 12) - iconPad
  local textBuilder = ht.TextBuilder.begin()
    :text(label)
    :color(function()
      if not enabled then return fgRest end
      return (hovered or pressed) and fgHov or fgRest
    end)
    :fontSize(ht.fontSize(opts.font_size or ht.HT_FONT_TEXT))
    :clampSize(ht.vec2(math.max(24, clampW), h))
  local txt = textBuilder:commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  local hasText = label ~= nil and label ~= ""
  if iconEl then
    iconEl:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    if hasText then
      iconEl:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
      if iconEl.setAbsolutePosition then iconEl:setAbsolutePosition(ht.vec2(10, 0)) end
    else
      iconEl:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    end
    box:addChild(iconEl)
  end
  if iconEl and hasText then
    txt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    if txt.setAbsolutePosition then txt:setAbsolutePosition(ht.vec2(10 + iconPx + 8, 0)) end
  else
    local align = alignLeft and (ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER)
      or ht.HT_POSITION_FLAG_CENTER
    if alignLeft then txt:setMargin(12) end
    txt:setPositionFlag(align, true)
  end
  box:addChild(txt)

  if enabled then
    box:setReceivesMouse(true)
    box:setMouseEnter(function()
      hovered = true
      box:rebuild():commence()
      pcall(function() txt:rebuild():commence() end)
    end)
    box:setMouseLeave(function()
      hovered = false
      pressed = false
      box:rebuild():commence()
      pcall(function() txt:rebuild():commence() end)
    end)
    box:setMouseButton(function(btn, down)
      if btn ~= 1 then return end
      if down then
        pressed = true
        box:rebuild():commence()
        pcall(function() txt:rebuild():commence() end)
      else
        local wasPressed = pressed
        pressed = false
        box:rebuild():commence()
        pcall(function() txt:rebuild():commence() end)
        if wasPressed and opts.onClick then opts.onClick() end
      end
    end)
  end

  return box, txt
end

-- Vertically centered text helper for modal rows.
local TEXT_ROLES = {
  title = { font = "HT_FONT_H3", color = colors.fg },
  body = { font = "HT_FONT_TEXT", color = colors.fg },
  caption = { font = "HT_FONT_SMALL", color = colors.muted },
}

function Modal.text(ht, str, opts)
  opts = opts or {}
  local role = TEXT_ROLES[opts.role or "body"] or TEXT_ROLES.body
  local col = util.hex(ht, opts.color or role.color)
  local font = opts.font_size or ht[role.font] or ht.HT_FONT_TEXT
  local b = ht.TextBuilder.begin()
    :text(str or "")
    :color(function() return col end)
    :align(opts.align or ht.HT_FONT_ALIGN_LEFT)
    :fontSize(ht.fontSize(font))
  if opts.fill ~= false then
    b:size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0))
  end
  if opts.clamp then b:clampSize(opts.clamp) end
  local el = b:commence()
  -- VCENTER pulls the text out of the column and centers it. Only absolute rows want it.
  if opts.vcenter then
    el:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  end
  return el
end

-- Recessed field. The native textbox sits inside the well so it shares the window levels.
-- Use an absolute height: hyprtoolkit's TextboxElement registers an async text
-- texture callback, and a percent-sized textbox crashes in postTexLoad when the
-- callback fires (SIGSEGV in CTextboxElement::init lambda). Full absolute height
-- also keeps the value vertically centered in the 34px well without a capsule.
function Modal.input(ht, opts)
  opts = opts or {}
  local T = Modal.THEME
  local h = opts.height or T.control_h
  local wellSize = opts.width
    and ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width, h)
    or ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, h)
  local well = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.bg_deep) end)
    :borderColor(function() return util.hex(ht, colors.border) end)
    :borderThickness(1)
    :rounding(theme.resolve(opts.rounding))
    :size(wellSize)
    :commence()
  local box
  if ht.TextboxBuilder then
    local builder = ht.TextboxBuilder.begin()
      :placeholder(opts.placeholder or "")
      :defaultText(opts.value or "")
      :multiline(opts.multiline and true or false)
      :onTextEdited(function(_, txt)
        if opts.onChange then opts.onChange(txt) end
        if opts.onSubmit then opts.onSubmit(txt) end
      end)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, h))
    if opts.password then pcall(function() builder:password(true) end) end
    box = builder:commence()
    box:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    box:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    well:addChild(box)
  end
  return well, box
end

local function sliderFormat(n, step)
  if step and step >= 1 then return tostring(math.floor(n + 0.5)) end
  return string.format("%.1f", n)
end

-- Track, fill, and thumb. Dragging snaps to step and reports the new value.
function Modal.slider(ht, opts, backend)
  opts = opts or {}
  local minV = tonumber(opts.min) or 0
  local maxV = tonumber(opts.max) or 100
  local step = tonumber(opts.step) or 0
  local value = Modal.snap(opts.value, minV, maxV, step)
  local HIT, INSET, THUMB = Modal.THEME.control_h, 8, 16
  local radius = theme.resolve(opts.rounding)

  local wrap = ht.ColumnLayoutBuilder.begin():gap(4)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)):commence()

  local head = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 18)):commence()
  wrap:addChild(head)
  local cap = Modal.text(ht, opts.label or "", { role = "caption", vcenter = false, fill = false })
  cap:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  cap:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  head:addChild(cap)
  local valueTxt = Modal.text(ht, sliderFormat(value, step), { role = "body", vcenter = false, fill = false })
  valueTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  valueTxt:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
  head:addChild(valueTxt)

  local host = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.transparent) end)
    :borderThickness(0)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, HIT))
    :commence()
  wrap:addChild(host)

  local function bar(color, w)
    local el = ht.RectangleBuilder.begin()
      :color(function() return util.hex(ht, color) end)
      :borderThickness(0)
      :rounding(radius)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, 6))
      :commence()
    el:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    host:addChild(el)
    return el
  end
  local track = bar(colors.bg_deep, 8)
  local fill = bar(colors.accent, 8)
  local thumb = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.fg) end)
    :borderColor(function() return util.hex(ht, colors.accent) end)
    :borderThickness(2)
    :rounding(radius)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, THUMB, THUMB))
    :commence()
  thumb:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  host:addChild(thumb)

  local dragging, pos = false, { x = 0 }

  local function width()
    local w = 0
    pcall(function() w = host:size().x end)
    if not w or w < 24 then w = opts.width or 320 end
    return w
  end

  local function layout()
    local w = width()
    local trackW = math.max(8, w - INSET * 2)
    local frac = (value - minV) / (maxV - minV)
    if maxV == minV then frac = 0 end
    local yTrack = math.floor((HIT - 6) / 2)
    local yThumb = math.floor((HIT - THUMB) / 2)
    pcall(function()
      track:rebuild():size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, trackW, 6)):commence()
      track:setAbsolutePosition(ht.vec2(INSET, yTrack))
      local fillW = math.max(6, math.floor(frac * trackW + 0.5))
      fill:rebuild():size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, fillW, 6)):commence()
      fill:setAbsolutePosition(ht.vec2(INSET, yTrack))
      local thumbX = math.max(0, math.min(w - THUMB, INSET + frac * trackW - THUMB / 2))
      thumb:setAbsolutePosition(ht.vec2(thumbX, yThumb))
    end)
  end

  local function fromX(x)
    local trackW = math.max(8, width() - INSET * 2)
    local frac = (x - INSET) / trackW
    if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
    return minV + frac * (maxV - minV)
  end

  local function setValue(n, fire)
    local nextV = Modal.snap(n, minV, maxV, step)
    local changed = nextV ~= value
    value = nextV
    pcall(function() valueTxt:setText(sliderFormat(value, step)) end)
    layout()
    if fire and changed and opts.onChange then opts.onChange(value) end
  end

  host:setReceivesMouse(true)
  host:setMouseEnter(function(p)
    pos.x = p.x
    layout()
  end)
  host:setMouseMove(function(p)
    pos.x = p.x
    if dragging then setValue(fromX(p.x), true) end
  end)
  host:setMouseButton(function(btn, down)
    if btn ~= 1 then return end
    dragging = down and true or false
    if down then setValue(fromX(pos.x), true) end
  end)
  layout()
  if backend and backend.addTimer then backend:addTimer(40, function() layout() end) end
  return wrap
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

function Modal.cardSize(opts)
  opts = opts or {}
  local showHeader = opts.header ~= false and opts.title and opts.title ~= ""
  local chrome = showHeader and (Modal.THEME.header + 1) or 0
  return opts.width or 640, (opts.height or 420) + chrome, showHeader
end

function Modal.new(ctx, opts)
  opts = opts or {}
  local ht = ctx.ht
  local T = Modal.THEME
  local radius = theme.from(ctx)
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

  -- Modal card (swallows clicks so clicking inside does not dismiss).
  -- The header sits outside the content height plugins asked for.
  local cardW, cardH, showHeader = Modal.cardSize(opts)
  self.cardW = cardW
  self.cardH = cardH
  self.showHeader = showHeader
  self.chrome = showHeader and (T.header + 1) or 0
  self.padding = opts.padding ~= nil and opts.padding or T.pad
  self.gap = opts.gap ~= nil and opts.gap or T.gap
  self.maxHeight = opts.max_height or opts.height or 420
  self.minHeight = opts.min_height or 64
  self.fixedHeight = opts.fixed_height == true
  self.positioner = opts.positioner
  local cardBg = util.hex(ht, opts.background or T.bg)
  local cardBorder = util.hex(ht, opts.border_color or T.border)
  self.card = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(opts.border_width ~= nil and opts.border_width or 1)
    :rounding(radius)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, cardW, cardH))
    :commence()
  self.card:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  if opts.position and opts.position.x ~= nil and opts.position.y ~= nil then
    self.card:setAbsolutePosition(ht.vec2(opts.position.x, opts.position.y))
  else
    self.card:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  end
  self.card:setReceivesMouse(true)
  self.card:setMouseButton(function() end)
  if opts.on_scroll then
    self.card:setMouseAxis(function(axis, delta)
      opts.on_scroll(axis, delta)
    end)
  end
  self.backdrop:addChild(self.card)

  -- Chrome column: optional title row, hairline, then the padded body plugins fill.
  local shell = ht.ColumnLayoutBuilder.begin()
    :gap(0)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.card:addChild(shell)

  if showHeader then
    local header = ht.NullBuilder.begin()
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, T.header))
      :commence()
    shell:addChild(header)

    local title = Modal.text(ht, opts.title, { role = "body", color = colors.fg, vcenter = false, fill = false })
    title:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    title:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    title:setMargin(T.pad)
    header:addChild(title)

    local close = Modal.button(ht, "Close", {
      variant = "ghost",
      rounding = radius,
      width = 72,
      height = 28,
      onClick = function() self:close() end,
    })
    close:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    close:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    close:setMargin(T.pad)
    header:addChild(close)

    local rule = ht.RectangleBuilder.begin()
      :color(function() return util.hex(ht, colors.border) end)
      :borderThickness(0)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 1))
      :commence()
    shell:addChild(rule)
  end

  -- Padded vertical body container for caller content.
  self.body = ht.ColumnLayoutBuilder.begin()
    :gap(opts.gap ~= nil and opts.gap or T.gap)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.body:setMargin(opts.padding ~= nil and opts.padding or T.pad)
  shell:addChild(self.body)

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

function Modal:setContentHeight(contentH)
  if self.fixedHeight or self.closed or type(contentH) ~= "number" then return false end
  local bodyH = math.max(self.minHeight, math.min(self.maxHeight, math.ceil(contentH)))
  local nextH = bodyH + self.chrome
  if nextH == self.cardH then return false end
  self.cardH = nextH
  if self.card and self.ctx and self.ctx.ht then
    local ht = self.ctx.ht
    self.card:rebuild()
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, self.cardW, nextH))
      :commence()
    if self.positioner then
      local pos = self.positioner(self.cardW, nextH)
      if pos and pos.x ~= nil and pos.y ~= nil then
        self.card:setAbsolutePosition(ht.vec2(pos.x, pos.y))
      end
    end
    if self:isOpen() then self.card:forceReposition() end
  end
  return true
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
