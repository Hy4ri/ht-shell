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
--   m.body:add_child(...)
--   m:open()
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local icons = require("lib.bar_icons")

local Modal = {}
Modal.__index = Modal

local LAYERS = { background = 0, bottom = 1, top = 2, overlay = 3 }
local ANCHOR_ALL = 1 | 2 | 4 | 8

local themeRoles = {
  backdrop = "scrim", bg = "bg", border = "border", surface = "surface",
  surface_hover = "hover", surface_active = "pressed", accent = "accent",
  danger_hover = "danger", fg = "fg", on_accent = "on_accent", muted = "fg_muted",
}
Modal.THEME = setmetatable({ pad = 14, gap = 8, header = 44, control_h = 36 }, {
  __index = function(_, key) return colors[themeRoles[key]] end,
})

local BUTTONS = {
  row = {
    bg = "surface", hover = "hover", active = "pressed",
    fg = "fg", border = "border", align_left = true,
  },
  default = {
    bg = "surface", hover = "hover", active = "pressed",
    fg = "fg", border = "border", align_left = false,
  },
  secondary = {
    bg = "surface", hover = "hover", active = "pressed",
    fg = "fg", border = "border", align_left = false,
  },
  active = {
    bg = "surface", hover = "hover", active = "pressed",
    fg = "fg", border = "border", align_left = false,
  },
  primary = {
    bg = "accent", hover = "accent_bg", active = "pressed",
    fg = "on_accent", hover_fg = "fg", border = "accent", align_left = false,
  },
  danger = {
    bg = "danger", hover = "danger", active = "danger",
    fg = "on_accent", hover_fg = "on_accent", border = "danger",
    align_left = false,
  },
  ghost = {
    bg = "transparent", hover = "hover", active = "pressed",
    fg = "fg_muted", border = "transparent", border_width = 0, align_left = false,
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
  KP_ENTER  = 0xff8d,
  TAB       = 0xff09,
  SHIFT_TAB = 0xfe20,
  SPACE     = 0x0020,
  BACKSPACE = 0xff08,
  LEFT      = 0xff51,
  UP        = 0xff52,
  RIGHT     = 0xff53,
  DOWN      = 0xff54,
  PAGE_UP   = 0xff55,
  PAGE_DOWN = 0xff56,
}

-- Reusable clickable button matching the modal dark style.
-- Returns the box, optional label/preview, repaint, and an icon updater.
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
  local bgNorm = util.hex(ht, not enabled and colors.bg or (selected and colors.accent_bg or (opts.bg or colors[variant.bg])))
  local bgHov = util.hex(ht, opts.hover or colors[variant.hover])
  local bgAct = util.hex(ht, opts.active or colors[variant.active])
  local bgFocus = opts.focus_bg and util.hex(ht, opts.focus_bg) or bgHov
  local fgRest = util.hex(ht, not enabled and colors.fg_muted or (selected and colors.fg or (opts.fg or colors[variant.fg])))
  local fgHov = util.hex(ht, opts.hover_fg or colors[variant.hover_fg] or (selected and colors.fg or (opts.fg or colors[variant.fg])))
  local borderCol = util.hex(ht, not enabled and colors.border or (selected and colors.accent or (opts.border or colors[variant.border])))
  local focusCol = util.hex(ht, opts.focus_color or colors.accent)
  local borderW = opts.border_width
  if borderW == nil then borderW = selected and 1 or (variant.border_width ~= nil and variant.border_width or 1) end

  local function isFocused()
    return opts.focused and opts.focused() and true or false
  end

  local sizeW = fill and ht.HT_SIZE_PERCENT or ht.HT_SIZE_ABSOLUTE
  local sizeN = fill and 1 or w
  local box = ht.RectangleBuilder.begin()
    :color(function()
      if not enabled then return bgNorm end
      if pressed then return bgAct end
      if isFocused() then return bgFocus end
      return hovered and bgHov or bgNorm
    end)
    :border_color(function()
      if isFocused() then return focusCol end
      return borderCol
    end)
    :border_thickness(isFocused() and math.max(2, borderW) or borderW)
    :rounding(theme.resolve(opts.rounding))
    :size(ht.dynamic_size(sizeW, ht.HT_SIZE_ABSOLUTE, sizeN, h))
    :commence()
  pcall(function() box:animate_color(ht.Animation.fast) end)

  local previewPath = opts.preview
  local iconSpec = not previewPath and opts.icon and icons.resolve(opts.icon) or nil
  local iconPx = opts.icon_size or 16
  local iconEl
  -- App artwork retains its own colors; the regular icon is the fallback.
  local function buildArtwork(desc, path)
    if previewPath or not ht.ImageBuilder or not (desc or path) then return end
    local ok, el = pcall(function()
      local builder = ht.ImageBuilder.begin()
      if desc then builder:icon(desc) else builder:path(path) end
      return builder
        :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, iconPx, iconPx))
        :fit_mode(ht.IMAGE_FIT_MODE_CONTAIN)
        :commence()
    end)
    if ok then return el end
  end
  iconEl = buildArtwork(opts.icon_desc, opts.icon_path)
  if not iconEl and type(iconSpec) == "table" and ht.ImageBuilder then
    local iconColor = not enabled and colors.fg_muted or (selected and colors.fg or (opts.fg or colors[variant.fg]))
    local svg = iconSpec.path and (icons.svg(iconSpec, iconColor, iconPx) or icons.svg(iconSpec, colors.fg, iconPx))
      or (iconSpec.is_svg and (icons.svgFile(iconSpec.file, iconColor) or icons.svgFile(iconSpec.file, colors.fg)))
    if svg then
      local ok, el = pcall(function()
        return ht.ImageBuilder.begin()
          :data(svg)
          :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, iconPx, iconPx))
          :commence()
      end)
      if ok and el then iconEl = el end
    elseif iconSpec.file and not iconSpec.is_svg then
      local f = io.open(iconSpec.file, "rb")
      if f then
        f:close()
        local ok, el = pcall(function()
          return ht.ImageBuilder.begin()
            :path(iconSpec.file)
            :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, iconPx, iconPx))
            :commence()
        end)
        if ok and el then iconEl = el end
      end
    end
  end

  local hasText = label ~= nil and label ~= ""
  local function mountIcon(el)
    el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    if hasText then
      el:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
      if el.set_absolute_position then el:set_absolute_position(ht.vec2(10, 0)) end
    else
      el:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    end
    box:add_child(el)
  end
  if iconEl then mountIcon(iconEl) end

  local setPreview
  if previewPath and ht.ImageBuilder then
    local inset, caption = 4, 28
    setPreview = function(path)
      local preview = ht.ImageBuilder.begin():path(path)
        :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w - 2 * inset, h - caption - inset))
        :fit_mode(ht.IMAGE_FIT_MODE_COVER)
        :rounding(math.max(0, theme.resolve(opts.rounding) - inset))
        :commence()
      preview:set_position_mode(ht.HT_POSITION_ABSOLUTE)
      preview:set_position_flag(ht.HT_POSITION_FLAG_TOP | ht.HT_POSITION_FLAG_LEFT, true)
      preview:set_absolute_position(ht.vec2(inset, inset))
      box:add_child(preview)
      box:force_reposition()
    end
  end

  local txt
  if hasText or not iconEl then
    local iconPad = iconEl and (iconPx + 18) or 0
    local clampW = (fill and 480 or w) - (alignLeft and 24 or 12) - iconPad
    local function buttonLabel(ink)
      return ht.TextBuilder.begin():text(label):color(ink)
        :font_size(opts.font_pt and ht.font_size(ht.HT_FONT_ABSOLUTE, opts.font_pt)
          or ht.font_size(opts.font_size or (setPreview and ht.HT_FONT_SMALL) or ht.HT_FONT_TEXT))
        :clamp_size(ht.vec2(math.max(24, clampW), h)):commence()
    end
    if opts.text_shadow and not (setPreview or alignLeft or iconEl) then
      local ink = util.hex(ht, colors.bg_deep)
      for x = -1, 1, 2 do
        local edge = buttonLabel(function() return ink end)
        edge:set_position_mode(ht.HT_POSITION_ABSOLUTE)
        edge:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
        edge:set_absolute_position(ht.vec2(x, 1))
        box:add_child(edge)
      end
    end
    txt = buttonLabel(function()
      if not enabled then return fgRest end
      return (hovered or pressed or isFocused()) and fgHov or fgRest
    end)
    txt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    if setPreview then
      txt:set_position_flag(ht.HT_POSITION_FLAG_HCENTER | ht.HT_POSITION_FLAG_BOTTOM, true)
      txt:set_absolute_position(ht.vec2(0, -5))
    elseif iconEl then
      txt:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
      if txt.set_absolute_position then txt:set_absolute_position(ht.vec2(10 + iconPx + 8, 0)) end
    else
      local align = alignLeft and (ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER)
        or ht.HT_POSITION_FLAG_CENTER
      if alignLeft then txt:set_margin(12) end
      txt:set_position_flag(align, true)
    end
    box:add_child(txt)
  end

  local function repaint()
    local b = box:rebuild()
    if opts.focused and b and b.border_thickness then
      b:border_thickness(isFocused() and math.max(2, borderW) or borderW)
    end
    b:commence()
    if txt then pcall(function() txt:rebuild():commence() end) end
  end

  if enabled then
    box:set_receives_mouse(true)
    box:set_mouse_enter(function()
      hovered = true
      if opts.onHover then opts.onHover(true) end
      repaint()
    end)
    box:set_mouse_leave(function()
      hovered = false
      if opts.onHover then opts.onHover(false) end
      pressed = false
      repaint()
    end)
    box:set_mouse_button(function(btn, down)
      if btn ~= 1 then return end
      if down then
        pressed = true
        repaint()
      else
        local wasPressed = pressed
        pressed = false
        repaint()
        if wasPressed and opts.onClick then opts.onClick() end
      end
    end)
  end

  local function setArtwork(desc, path)
    local el = buildArtwork(desc, path)
    if not el or not iconEl then return end
    box:remove_child(iconEl)
    iconEl = el
    mountIcon(el)
  end
  return box, txt, setPreview, repaint, setArtwork
end

-- Vertically centered text helper for modal rows.
local TEXT_ROLES = {
  title = { font = "HT_FONT_H3", color = colors.fg },
  heading = { font = "HT_FONT_H3", color = colors.fg },
  body = { font = "HT_FONT_TEXT", color = colors.fg },
  caption = { font = "HT_FONT_SMALL", color = colors.fg_muted },
}

function Modal.text(ht, str, opts)
  opts = opts or {}
  local role = TEXT_ROLES[opts.role or "body"] or TEXT_ROLES.body
  local col = util.hex(ht, opts.color or role.color)
  local font = opts.font_size or ht[role.font] or ht.HT_FONT_TEXT
  local function label(ink)
    local b = ht.TextBuilder.begin()
      :text(str or "")
      :color(function() return ink end)
      :align(opts.align or ht.HT_FONT_ALIGN_LEFT)
      :font_size(opts.font_pt and ht.font_size(ht.HT_FONT_ABSOLUTE, opts.font_pt) or ht.font_size(font))
    if not opts.width and opts.fill ~= false then
      b:size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0))
    end
    if opts.clamp then b:clamp_size(opts.clamp) end
    return b:commence()
  end
  local el = label(col)
  if opts.width then
    local cell = ht.NullBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width, opts.height))
      :commence()
    if opts.badge then
      local size = opts.badge.size
      local fill = util.hex(ht, opts.badge.bg)
      local edge = util.hex(ht, opts.badge.border or opts.badge.bg)
      local mark = ht.RectangleBuilder.begin()
        :color(function() return fill end)
        :border_color(function() return edge end)
        :border_thickness(opts.badge.border and 1 or 0)
        :rounding(math.min(theme.resolve(opts.rounding), math.floor(size / 2)))
        :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, size, size))
        :commence()
      mark:set_position_mode(ht.HT_POSITION_ABSOLUTE)
      mark:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
      cell:add_child(mark)
    end
    local flags = opts.center and ht.HT_POSITION_FLAG_CENTER
      or opts.right and (ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER)
      or (ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER)
    local shadows
    if opts.shadow then
      shadows = {}
      local ink = util.hex(ht, colors.bg_deep)
      for x = -1, 1 do
        local edge = label(ink)
        edge:set_position_mode(ht.HT_POSITION_ABSOLUTE)
        edge:set_position_flag(flags, true)
        edge:set_absolute_position(ht.vec2(x, x == 0 and -1 or 1))
        cell:add_child(edge)
        shadows[#shadows + 1] = edge
      end
    end
    el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    el:set_position_flag(flags, true)
    cell:add_child(el)
    return cell, el, shadows
  end
  -- VCENTER pulls the text out of the column and centers it. Only absolute rows want it.
  if opts.vcenter then
    el:set_position_flag(ht.HT_POSITION_FLAG_VCENTER, true)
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
    and ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width, h)
    or ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, h)
  local well = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.bg_deep) end)
    :border_color(function() return util.hex(ht, colors.border) end)
    :border_thickness(1)
    :rounding(theme.resolve(opts.rounding))
    :size(wellSize)
    :commence()
  local box
  if ht.TextboxBuilder then
    local builder = ht.TextboxBuilder.begin()
      :placeholder(opts.placeholder or "")
      :default_text(opts.value or "")
      :multiline(opts.multiline and true or false)
      :on_text_edited(function(_, txt)
        if opts.onChange then opts.onChange(txt) end
        if opts.onSubmit then opts.onSubmit(txt) end
      end)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, h))
    if opts.password then pcall(function() builder:password(true) end) end
    box = builder:commence()
    box:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    box:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    well:add_child(box)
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
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)):commence()

  local head = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 18)):commence()
  wrap:add_child(head)
  local cap = Modal.text(ht, opts.label or "", { role = "caption", vcenter = false, fill = false })
  cap:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  cap:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  head:add_child(cap)
  local valueTxt = Modal.text(ht, sliderFormat(value, step), { role = "body", vcenter = false, fill = false })
  valueTxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  valueTxt:set_position_flag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
  head:add_child(valueTxt)

  local host = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.transparent) end)
    :border_thickness(0)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, HIT))
    :commence()
  wrap:add_child(host)

  local function bar(color, w)
    local el = ht.RectangleBuilder.begin()
      :color(function() return util.hex(ht, color) end)
      :border_thickness(0)
      :rounding(radius)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, 6))
      :commence()
    el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    host:add_child(el)
    return el
  end
  local track = bar(colors.bg_deep, 8)
  local fill = bar(colors.accent, 8)
  local thumb = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.fg) end)
    :border_color(function() return util.hex(ht, colors.accent) end)
    :border_thickness(2)
    :rounding(radius)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, THUMB, THUMB))
    :commence()
  thumb:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  host:add_child(thumb)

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
      track:rebuild():size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, trackW, 6)):commence()
      track:set_absolute_position(ht.vec2(INSET, yTrack))
      local fillW = math.max(6, math.floor(frac * trackW + 0.5))
      fill:rebuild():size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, fillW, 6)):commence()
      fill:set_absolute_position(ht.vec2(INSET, yTrack))
      local thumbX = math.max(0, math.min(w - THUMB, INSET + frac * trackW - THUMB / 2))
      thumb:set_absolute_position(ht.vec2(thumbX, yThumb))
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
    pcall(function() valueTxt:set_text(sliderFormat(value, step)) end)
    layout()
    if fire and changed and opts.onChange then opts.onChange(value) end
  end

  host:set_receives_mouse(true)
  host:set_mouse_enter(function(p)
    pos.x = p.x
    layout()
  end)
  host:set_mouse_move(function(p)
    pos.x = p.x
    if dragging then setValue(fromX(p.x), true) end
  end)
  host:set_mouse_button(function(btn, down)
    if btn ~= 1 then return end
    dragging = down and true or false
    if down then setValue(fromX(pos.x), true) end
  end)
  layout()
  if backend and backend.add_timer then backend:add_timer(40, function() layout() end) end
  return wrap
end

-- Full-width row with left-aligned and right-aligned groups (flush to edges).
-- Returns { el, left, right }.
function Modal.splitRow(ht, height, gap)
  local el = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, height or 34))
    :commence()
  local rowSize = ht.dynamic_size(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1)

  local left = ht.RowLayoutBuilder.begin():gap(gap or 10):size(rowSize):commence()
  left:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  left:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  el:add_child(left)

  local right = ht.RowLayoutBuilder.begin():gap(gap or 10):size(rowSize):commence()
  right:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  right:set_position_flag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
  el:add_child(right)

  return { el = el, left = left, right = right }
end

-- Native vertical viewport. Keep headings, search and footer outside it.
-- The column lays out real rows; hyprtoolkit e9442c8d keeps content out of the scrollbar gutter.
function Modal.scrollList(ht, parent, opts)
  local contentWidth = opts.content_width or opts.width
  local scroll = ht.ScrollAreaBuilder.begin():scroll_y(true):scroll_x(false):show_scrollbar(true)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width, opts.height)):commence()
  local column
  if opts.content_height then
    -- The logical extent is independent of the rows currently materialized.
    column = ht.NullBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, contentWidth, opts.content_height)):commence()
  else
    column = ht.ColumnLayoutBuilder.begin():gap(opts.gap or 0)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, contentWidth, 0)):commence()
  end
  scroll:add_child(column)
  parent:add_child(scroll)
  return {ht = ht, scroll = scroll, column = column, height = opts.height, width = contentWidth}
end

function Modal.scrollTo(view, y)
  view.scroll:set_scroll(view.ht.vec2(0, math.max(0, y)))
end

function Modal.revealSpan(view, top, height)
  local y = view.scroll:get_current_scroll().y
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
  Modal.scrollTo(view, view.scroll:get_current_scroll().y + direction * math.max(1, view.height - 44))
end

-- A small result set should not scroll through blank pooled items. For larger
-- sets, spacers before and after the pool stand in for unmounted rows.
function Modal.mountPooledRows(view, rows, top, bottom, total)
  local count, virtual = math.min(#rows, total), total > #rows
  if view.mountedRows == count and view.virtualRows == virtual then return end
  view.mountedRows, view.virtualRows = count, virtual
  view.column:clear_children()
  if virtual then view.column:add_child(top) end
  for i = 1, count do view.column:add_child(rows[i].el) end
  if virtual then view.column:add_child(bottom) end
end

-- Opt in only for a virtualized list that needs to know when its visible range
-- changes. hyprtoolkit-lua exposes the current offset but no scroll signal.
function Modal.watchScroll(backend, view, callback)
  local active, timer, previous = true, nil, view.scroll:get_current_scroll().y
  local function tick()
    if not active then return end
    local y = view.scroll:get_current_scroll().y
    if y ~= previous then previous = y; callback(y) end
    if active then timer = backend:add_timer(25, tick) end
  end
  timer = backend:add_timer(25, tick)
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
  local isWindow = opts.window == true
  local layer = type(opts.layer) == "number" and opts.layer or (LAYERS[opts.layer or "overlay"] or LAYERS.overlay)

  local self = setmetatable({
    ctx = ctx,
    opts = opts,
    isWindow = isWindow,
    opened = false,
    closed = false,
    conns = {},
    resizeListeners = {},
    _keyHandlers = {},
  }, Modal)

  local cardW, cardH, showHeader = Modal.cardSize(opts)
  self.cardW = cardW
  self.cardH = cardH
  self.showHeader = showHeader
  self.chrome = showHeader and (T.header + 1) or 0
  self.padding = opts.padding ~= nil and opts.padding or T.pad
  self.gap = opts.gap ~= nil and opts.gap or T.gap
  self.maxHeight = opts.max_height or opts.height or 420
  self.minHeight = opts.min_height or 64
  self.fixedHeight = isWindow or opts.fixed_height == true
  self.positioner = opts.positioner

  if isWindow then
    local wb = ht.WindowBuilder.begin()
      :type(ht.HT_WINDOW_TOPLEVEL)
      :app_title(opts.title or "ht-window")
      :app_class(opts.namespace or "ht-window")
      :preferred_size(ht.vec2(cardW, cardH))
    if wb.min_size and (opts.min_width or opts.min_height) then
      wb:min_size(ht.vec2(opts.min_width or 320, opts.min_height or 240))
    end
    if wb.max_size and opts.max_width and opts.max_height then
      wb:max_size(ht.vec2(opts.max_width, opts.max_height))
    end
    if wb.resizable and opts.resizable ~= nil then
      wb:resizable(opts.resizable)
    elseif wb.resizable then
      wb:resizable(true)
    end
    self.win = assert(wb:commence())
  else
    self.win = assert(ht.WindowBuilder.begin()
      :type(ht.HT_WINDOW_LAYER)
      :app_title(opts.title or "ht-modal")
      :app_class(opts.namespace or "ht-modal")
      :preferred_output(opts.output)
      :preferred_size(ht.vec2(0, 0))
      :layer(layer)
      :anchor(ANCHOR_ALL)
      :exclusive_zone(-1)
      :kb_interactive(opts.kb_interactive ~= nil and opts.kb_interactive or 1)
      :commence())
  end

  local cardBg = util.hex(ht, opts.background or T.bg)
  local cardBorder = util.hex(ht, opts.border_color or T.border)
  if isWindow then
    self.refreshColors = function(modal)
      cardBg = util.hex(ht, opts.background or T.bg)
      modal.card:rebuild():commence()
    end
  end

  if isWindow then
    -- Toplevel window: fill the entire window surface (compositor draws borders/rounding).
    self.card = ht.RectangleBuilder.begin()
      :color(function() return cardBg end)
      :border_thickness(0)
      :rounding(0)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    if opts.on_scroll then
      self.card:set_receives_mouse(true)
      self.card:set_mouse_axis(function(axis, delta)
        opts.on_scroll(axis, delta)
      end)
    end
    self.win:root():add_child(self.card)
  else
    -- Fullscreen dim backdrop (clicking outside the card dismisses).
    local transparent = util.hex(ht, colors.transparent)
    local backdropCol = (opts.backdrop == false) and transparent
      or util.hex(ht, opts.backdrop or T.backdrop)
      or transparent
    self.backdrop = ht.RectangleBuilder.begin()
      :color(function() return backdropCol end)
      :border_thickness(0)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    if opts.close_on_backdrop ~= false then
      self.backdrop:set_receives_mouse(true)
      self.backdrop:set_mouse_button(function(btn, down)
        if down and btn == 1 then self:close() end
      end)
    end
    self.win:root():add_child(self.backdrop)

    -- Modal card (swallows clicks so clicking inside does not dismiss).
    -- The header sits outside the content height plugins asked for.
    self.card = ht.RectangleBuilder.begin()
      :color(function() return cardBg end)
      :border_color(function() return cardBorder end)
      :border_thickness(opts.border_width ~= nil and opts.border_width or 1)
      :rounding(radius)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, cardW, cardH))
      :commence()
    self.card:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    if opts.position and opts.position.x ~= nil and opts.position.y ~= nil then
      self.card:set_absolute_position(ht.vec2(opts.position.x, opts.position.y))
    else
      self.card:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    end
    self.card:set_receives_mouse(true)
    self.card:set_mouse_button(function() end)
    if opts.on_scroll then
      self.card:set_mouse_axis(function(axis, delta)
        opts.on_scroll(axis, delta)
      end)
    end
    self.backdrop:add_child(self.card)
  end

  -- Chrome column: optional title row, hairline, then the padded body plugins fill.
  local shell = ht.ColumnLayoutBuilder.begin()
    :gap(0)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.card:add_child(shell)

  if showHeader then
    local header = ht.NullBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, T.header))
      :commence()
    shell:add_child(header)

    -- Use horizontal offsets: a uniform margin shrinks the vertical hit area too.
    local title = Modal.text(ht, opts.title, { role = "body", color = colors.fg, vcenter = false, fill = false })
    title:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    title:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    title:set_absolute_position(ht.vec2(T.pad, 0))
    header:add_child(title)

    local close = Modal.button(ht, "", {
      variant = "ghost",
      icon = "svg:close",
      rounding = radius,
      width = 32,
      height = 32,
      onClick = function() self:close() end,
    })
    close:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    close:set_position_flag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    close:set_absolute_position(ht.vec2(-T.pad, 0))
    header:add_child(close)

    local rule = ht.RectangleBuilder.begin()
      :color(function() return util.hex(ht, colors.border) end)
      :border_thickness(0)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 1))
      :commence()
    shell:add_child(rule)
  end

  -- Padded vertical body container for caller content.
  self.body = ht.ColumnLayoutBuilder.begin()
    :gap(opts.gap ~= nil and opts.gap or T.gap)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.body:set_margin(opts.padding ~= nil and opts.padding or T.pad)
  shell:add_child(self.body)

  -- Keyboard & compositor lifecycle.
  local closeOnEscape = opts.close_on_escape
  if closeOnEscape == nil then closeOnEscape = not isWindow end
  self:track(self.win:on_keyboard_key(function(ev)
    if not ev.down then return end
    if closeOnEscape and ev.xkb_keysym == Modal.KEY.ESCAPE then
      self:close()
      return
    end
    if opts.on_key and opts.on_key(ev) then return end
    if self._keyHandlers and #self._keyHandlers > 0 then
      local handlers = {}
      for i = 1, #self._keyHandlers do handlers[i] = self._keyHandlers[i] end
      for i = 1, #handlers do
        if self.closed then return end
        if handlers[i](ev) then return end
      end
    end
  end))

  if isWindow then
    if self.win.on_close_request then
      self:track(self.win:on_close_request(function() self:close() end))
    end
    if self.win.on_resized then
      self:track(self.win:on_resized(function(sz)
        if self.closed or type(sz) ~= "table" then return end
        local w, h = math.floor(tonumber(sz.x) or 0), math.floor(tonumber(sz.y) or 0)
        if w <= 0 or h <= 0 then return end
        if w == self.cardW and h == self.cardH then return end
        self.cardW, self.cardH = w, h
        if opts.on_resize then pcall(opts.on_resize, w, h) end
        for i = 1, #self.resizeListeners do
          local fn = self.resizeListeners[i]
          if fn then pcall(fn, w, h) end
        end
      end))
    end
  else
    self:track(self.win:on_layer_closed(function() self:close() end))
    if opts.output then
      self:track(opts.output:on_removed(function() self:close() end))
    end
  end

  return self
end

function Modal:size()
  return self.cardW, self.cardH
end

function Modal:onResize(fn)
  if type(fn) ~= "function" then return function() end end
  self.resizeListeners[#self.resizeListeners + 1] = fn
  return function()
    for i = 1, #self.resizeListeners do
      if self.resizeListeners[i] == fn then
        table.remove(self.resizeListeners, i)
        break
      end
    end
  end
end

-- Register a key handler on the modal. Returns an unsubscribe function.
function Modal:onKey(fn)
  if self.closed or type(fn) ~= "function" then return nil end
  self._keyHandlers = self._keyHandlers or {}
  self._keyHandlers[#self._keyHandlers + 1] = fn
  return function()
    local list = self._keyHandlers
    if not list then return end
    for i = #list, 1, -1 do
      if list[i] == fn then
        table.remove(list, i)
        return
      end
    end
  end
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
  return self:setContentSize(nil, contentH)
end

function Modal:setContentSize(width, contentH)
  if self.fixedHeight or self.closed or type(contentH) ~= "number" then return false end
  local nextW = type(width) == "number" and math.max(1, math.ceil(width)) or self.cardW
  local bodyH = math.max(self.minHeight, math.min(self.maxHeight, math.ceil(contentH)))
  local nextH = bodyH + self.chrome
  if nextW == self.cardW and nextH == self.cardH then return false end
  self.cardW, self.cardH = nextW, nextH
  if self.card and self.ctx and self.ctx.ht then
    local ht = self.ctx.ht
    self.card:rebuild()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, self.cardW, nextH))
      :commence()
    if self.positioner then
      local pos = self.positioner(self.cardW, nextH)
      if pos and pos.x ~= nil and pos.y ~= nil then
        self.card:set_absolute_position(ht.vec2(pos.x, pos.y))
      end
    end
    if self:isOpen() then self.card:force_reposition() end
  end
  return true
end

function Modal:relayout()
  if self:isOpen() and self.card then self.card:force_reposition() end
end

-- Register one initial input while building the window. The caller can
-- cancel the registration if its view is removed before the window opens.
function Modal:focusOnOpen(box)
  if self.opened or self.closed or self.initialInput then return end
  local token = {}
  self.initialInput = { box = box, token = token }
  return function()
    if self.initialInput and self.initialInput.token == token then self.initialInput = nil end
  end
end

function Modal:open()
  if self.opened or self.closed then return end
  self.opened = true
  self.win:open()
  local input = self.initialInput
  self.initialInput = nil
  -- The toolkit attaches the element tree to the window during open.
  if input and self:isOpen() then input.box:focus(true) end
end

function Modal:close()
  if self.closed then return end
  self.closed = true
  self.opened = false
  self.initialInput = nil
  self._keyHandlers = {}
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.conns = {}
  local win = self.win
  self.win = nil
  if win then pcall(function() win:close() end) end
  if self.opts.on_close then self.opts.on_close() end
end

return Modal
