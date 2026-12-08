-- Widget: a Target plus lifecycle (timers, subscriptions, items) bound to one bar.
--
-- A plugin widget table returns:
--   {
--     defaults = { ... },            -- default options, overridable from config
--     setup    = function(w) end,    -- build content, start timers/subscriptions
--     on       = { left_click = function(w, ev) end, ... },  -- default handlers
--     destroy  = function(w) end,    -- optional extra cleanup
--   }
--
-- Config handlers (spec.on) win over module handlers for the same event.
-- Inside a handler, `w:default(ev)` runs the module's handler for that event.
local icons = require("lib.bar_icons")
local colors = require("colors")
local Palette = require("lib.palette")
local Target = require("lib.target")
local WidgetSpec = require("lib.widget_spec")
local util = require("lib.util")

local function resolveColor(val)
  if type(val) ~= "string" then return nil end
  return Palette.resolveVar(val) or val
end

local Widget = setmetatable({}, { __index = Target })
Widget.__index = Widget

-- bar: the owning bar; spec: normalized config entry; mod: widget module
function Widget.new(bar, spec, mod)
  local opts = util.merge(WidgetSpec.defaults(mod), spec)
  local handlers = {}
  if spec.on then handlers[#handlers + 1] = spec.on end
  if mod.on then handlers[#handlers + 1] = mod.on end

  local self = Target.new(bar.ctx, {
    name = spec.name,
    handlers = handlers,
    style = util.merge(
      (bar.ctx.style and bar.ctx.style.selected) and {} or { selected = "accent_bg" },
      Palette.sanitizeStyle(mod.style, spec.name or "widget"),
      Palette.sanitizeStyle(spec.style, spec.name or "widget")
    ),
    vertical = bar.vertical,
    padding = opts.padding,
    length = opts.width,
    align = opts.align,
    tooltip = opts.tooltip,
    animate = opts.animate,
  })
  setmetatable(self, Widget)
  self.bar = bar
  self.output = bar.port
  self.opts = opts
  self.mod = mod
  self.plugin = mod.plugin
  self.shell = bar.app and bar.app.shell
  self.timers = {}
  self.unsubs = {}
  self.items = {}
  -- setContent during setup runs before the widget is attached; the bar lays
  -- out once after all widgets exist, later changes relayout immediately.
  self.onContentChanged = function() if self.attached then bar:relayout(self) end end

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
  if h == nil or h == "" then return end
  return self:runHandler(h, ev, ev.name)
end

-- Named plugin action. A config on handler can chain here with w:default() or w:action().
function Widget:tip(text)
  self:setTooltip(text)
end

function Widget:trayIcon(it)
  local function textFallback()
    return self:text(((it.title or it.id or "?"):match("%w") or "?"):upper(), { color = colors.fg })
  end
  if self.opts.show_icon == false then return textFallback() end
  local ht = self.ctx.ht
  local px = self.opts.icon_size or 16
  local sz = ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px, px)
  local function image(apply)
    local ok, el = pcall(function()
      local b = ht.ImageBuilder.begin()
      apply(b)
      b:size(sz)
      if ht.IMAGE_FIT_MODE_CONTAIN and b.fit_mode then b:fit_mode(ht.IMAGE_FIT_MODE_CONTAIN) end
      return b:commence()
    end)
    if ok then return el end
  end
  local img
  if it.iconDesc then img = image(function(b) b:icon(it.iconDesc) end)
  elseif it.iconPath then img = image(function(b) b:path(it.iconPath) end)
  elseif it.iconData then img = image(function(b) b:data(it.iconData) end) end
  if img and img.set_position_flag then
    img:set_position_flag(self.vertical and ht.HT_POSITION_FLAG_HCENTER or ht.HT_POSITION_FLAG_VCENTER, true)
    return img
  end
  return textFallback()
end

function Widget:action(name, ...)
  local plugin, actName = self.plugin, name
  if type(name) == "string" then
    local pid, sub = name:match("^([^.]+)%.(.+)$")
    if pid and sub then
      local plugins = self.bar and self.bar.app and self.bar.app.plugins
      plugin = plugins and plugins.byId and plugins.byId[pid]
      actName = sub
    end
  end
  local fn = plugin and plugin.actions and plugin.actions[actName]
  if type(fn) ~= "function" and actName == "toggle" and plugin and type(plugin.panel) == "table" then
    local panelId = plugin.id or self.name
    fn = function(shell, output)
      if shell and shell.panel and shell.panel.toggle then
        shell.panel.toggle(panelId, output)
      end
    end
  end
  if type(fn) ~= "function" then
    util.log("warn", "%s: unknown action %q", self.name, tostring(name))
    return false
  end
  local extra = table.pack(...)
  local output = self.bar and self.bar.output
  local ok, err = pcall(function()
    fn(self.shell, output, table.unpack(extra, 1, extra.n))
  end)
  if not ok then
    util.log("error", "%s.%s: %s", self.name, tostring(name), tostring(err))
    return false
  end
  return true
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
    if self.alive and not slot.cancelled then slot.timer = backend:add_timer(ms, tick) end
  end
  if immediate then tick() else slot.timer = backend:add_timer(ms, tick) end
  self.timers[#self.timers + 1] = slot
  return slot
end

function Widget:after(ms, fn)
  local slot = {}
  slot.timer = self.ctx.backend:add_timer(ms, function()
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
  local color = util.hex(ht, resolveColor(o.color) or Palette.resolveVar(self.style.fg))
  local b = ht.TextBuilder.begin()
    :text(str or "")
    :color(function() return color or palette:text() end)
    :font_size(ht.font_size(o.size or ht.HT_FONT_SMALL))
  if o.async ~= nil and b.async then b:async(o.async) end
  if o.clamp_width and b.clamp_size then b:clamp_size(ht.vec2(o.clamp_width, 0)) end
  if o.callback and b.callback then b:callback(o.callback) end
  return b:commence()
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
        el:set_text(s)
        self.onContentChanged()
      end
    end,
  }
end

-- Passive pictogram (stock SVG, custom SVG/image file), or Nerd glyph / text.
function Widget:icon(icon, o)
  o = o or {}
  icon = icons.resolve(icon)
  if type(icon) == "string" then return self:text(icon, o) end
  if type(icon) ~= "table" then return self:text("", o) end
  local ht = self.ctx.ht
  local px = o.icon_size or 16
  local size = ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px, px)
  if icon.image then
    local b = ht.ImageBuilder.begin():size(size)
    if icon.image.desc then b:icon(icon.image.desc) else b:path(icon.image.path) end
    if ht.IMAGE_FIT_MODE_CONTAIN and b.fit_mode then b:fit_mode(ht.IMAGE_FIT_MODE_CONTAIN) end
    return b:commence()
  end
  if icon.file then
    if icon.is_svg then
      -- Let a widget's chosen text color override the plugin's default tint.
      local style = self.opts and self.opts.style
      local tint = Palette.resolveVar(type(style) == "table" and style.fg)
        or resolveColor(o.color) or Palette.resolveVar(self.style.fg)
      local svg = icons.svgFile(icon.file, tint) or icons.svgFile(icon.file, colors.fg)
      if svg then
        return ht.ImageBuilder.begin():data(svg):size(size):commence()
      end
      return self:text("?", o)
    end
    local f = io.open(icon.file, "rb")
    if not f then return self:text("?", o) end
    f:close()
    local b = ht.ImageBuilder.begin():path(icon.file):size(size)
    if ht.IMAGE_FIT_MODE_CONTAIN and b.fit_mode then b:fit_mode(ht.IMAGE_FIT_MODE_CONTAIN) end
    return b:commence()
  end
  local svg = icons.svg(icon, resolveColor(o.color) or Palette.resolveVar(self.style.fg), px) or icons.svg(icon, colors.fg, px)
  if not svg then return self:text("", o) end
  return ht.ImageBuilder.begin()
    :data(svg)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, icons.svgWidth(icon, px), px))
    :commence()
end

-- Horizontal icon+text measured in one pass. An AUTO RowLayout clamps Pango
-- to the previous slot and crawls +iconSpace px/frame (hyprtoolkit#182, fixed in hyprtoolkit a543b335). Media
-- with controls off is this pair, and that crawl reflows the start section, so
-- the workspace chip and window title stay stale until it finishes.
local function stageBadge(self, glyph, value, o)
  local ht = self.ctx.ht
  local iconPx = o.icon_size or 16
  local gap = 4
  local iconSpace = iconPx + gap
  local maxW = o.max_width and o.max_width > 0 and o.max_width or nil
  local stageW = maxW or 1024
  local slotW = 0
  local slot = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, 0, 1))
    :commence()
  local stage = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, stageW, 1))
    :commence()
  if stage.set_position_mode then stage:set_position_mode(ht.HT_POSITION_ABSOLUTE) end
  slot:add_child(stage)

  local function place(el, x)
    if not el then return end
    if el.set_position_mode then el:set_position_mode(ht.HT_POSITION_ABSOLUTE) end
    if el.set_position_flag and ht.HT_POSITION_FLAG_VCENTER then
      el:set_position_flag(ht.HT_POSITION_FLAG_VCENTER, true)
    end
    if el.set_absolute_position then el:set_absolute_position(ht.vec2(x, 0)) end
  end
  place(glyph, 0)
  stage:add_child(glyph)

  local txt
  local function applyWidth()
    local textW = 0
    if txt and txt.size then textW = math.ceil(txt:size().x or 0) end
    local glyphW = iconPx
    if glyph and glyph.size and glyph:size().x > 0 then glyphW = math.ceil(glyph:size().x) end
    local contentW = textW > 0 and (glyphW + gap + textW) or glyphW
    if maxW then contentW = math.min(maxW, contentW) end
    if contentW == slotW then return end
    slotW = contentW
    if slot.rebuild then
      slot:rebuild()
        :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, slotW, 1))
        :commence()
    end
    if self.relayout then self:relayout() end
  end

  txt = self:text(value, {
    color = o.text_color or o.color,
    size = o.size,
    async = o.async,
    clamp_width = maxW and math.max(1, maxW - iconSpace) or nil,
    callback = applyWidth,
  })
  place(txt, iconSpace)
  stage:add_child(txt)
  applyWidth()
  return slot, txt
end

-- Raw w:icon() is a rendering primitive. Bar presentation helpers opt in.
local function showIcon(self)
  return not self.opts or self.opts.show_icon ~= false
end

-- Icon-only buttons keep a readable, clickable label in text-only mode.
function Widget:iconOrText(icon, value, o)
  if not showIcon(self) then return self:text(value, o) end
  return self:icon(icon, o)
end

local function labelIcon(self, icon)
  if not showIcon(self) then return nil end
  return icon ~= "" and icon or nil
end

-- A compact, non-interactive icon/value pair. The Target remains the only
-- mouse receiver. Vertical bars stack the pair instead of widening the bar.
function Widget:badge(icon, value, o)
  o = o or {}
  icon = labelIcon(self, icon)
  if not icon and (not value or value == "") then return nil end
  local glyph = icon and self:icon(icon, o)
  if not value or value == "" then return glyph end
  local ht = self.ctx.ht
  if glyph and not self.vertical and ht.NullBuilder then
    return stageBadge(self, glyph, value, o)
  end
  local txt = self:text(value, {
    color = o.text_color or o.color,
    size = o.size,
    async = o.async,
    clamp_width = not glyph and o.max_width and o.max_width > 0 and o.max_width or nil,
  })
  if not glyph then return txt, txt end
  local layout = self.vertical and ht.ColumnLayoutBuilder or ht.RowLayoutBuilder
  local row = layout.begin():gap(self.vertical and 2 or 4)
    :size(ht.dynamic_size(ht.HT_SIZE_AUTO, ht.HT_SIZE_AUTO, 0, 0))
    :commence()
  local center = self.vertical and ht.HT_POSITION_FLAG_HCENTER or ht.HT_POSITION_FLAG_VCENTER
  glyph:set_position_flag(center, true)
  txt:set_position_flag(center, true)
  row:add_child(glyph)
  row:add_child(txt)
  return row, txt
end

-- Horizontal icon+text slot backed by a Null container instead of an AUTO
-- RowLayout. Avoids the +iconSpace px/frame multi-frame crawl in pinned
-- hyprtoolkit 9b4e630 (TODO: revisit once hyprtoolkit-lua#1 unblocks newer
-- hyprtoolkit and hyprwm/hyprtoolkit#182 is fixed in hyprtoolkit a543b335) and skips SVG/Pango
-- rebuilds on empty <-> non-empty transitions. With fixed_width the slot stays
-- fixed; otherwise it shrinks to fit the measured content (capped at max_width
-- when set, 0 when empty).
local DEFAULT_STAGE_W = 1024

local function fixedIconLabel(self, o)
  local ht = self.ctx.ht
  local fixed = o.fixed_width and o.fixed_width > 0
  local maxW = fixed and o.fixed_width or (o.max_width and o.max_width > 0 and o.max_width or nil)
  local stageW = maxW or DEFAULT_STAGE_W
  local shrink = not fixed
  local basePadding = self.padding
  local slotW = shrink and 0 or maxW
  local iconPx = o.icon_size or 16
  local gap = 4
  local iconSpace = showIcon(self) and (iconPx + gap) or 0
  local halfIcon = math.floor(iconSpace / 2)
  local glyphShift = iconSpace - halfIcon - math.floor(iconPx / 2)
  local align = o.align or (self.opts and self.opts.align) or "center"
  local posFlag = ht.HT_POSITION_FLAG_CENTER
  if align == "left" and ht.HT_POSITION_FLAG_LEFT and ht.HT_POSITION_FLAG_VCENTER then
    posFlag = ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER
  elseif align == "right" and ht.HT_POSITION_FLAG_RIGHT and ht.HT_POSITION_FLAG_VCENTER then
    posFlag = ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER
  end

  local slot = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, slotW, 1))
    :commence()

  -- In shrink-to-fit mode, keep text/icon inside a wide inner stage so
  -- hyprtoolkit measures the full new text width in one pass instead of
  -- clamping txt to the previous slotW and crawling +iconSpace px per frame.
  local host = slot
  if shrink then
    local stage = ht.NullBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, stageW, 1))
      :commence()
    if stage.set_position_mode then stage:set_position_mode(ht.HT_POSITION_ABSOLUTE) end
    if stage.set_position_flag then stage:set_position_flag(posFlag, true) end
    slot:add_child(stage)
    host = stage
  end

  local glyph, txt, hasIcon
  local currentIcon, currentValue, currentColor
  local lastGlyphIcon, lastGlyphColor

  local function alignPair()
    if not txt or not txt.set_absolute_position then return end
    local hasText = currentValue ~= nil and currentValue ~= ""
    local w = hasText and (txt.size and txt:size().x or 0) or 0
    if hasIcon and glyph then
      if not hasText then
        if glyph.set_absolute_position then glyph:set_absolute_position(ht.vec2(0, 0)) end
        txt:set_absolute_position(ht.vec2(0, 0))
      elseif align == "left" then
        if glyph.set_absolute_position then glyph:set_absolute_position(ht.vec2(0, 0)) end
        txt:set_absolute_position(ht.vec2(iconSpace, 0))
      elseif align == "right" then
        txt:set_absolute_position(ht.vec2(0, 0))
        if glyph.set_absolute_position then glyph:set_absolute_position(ht.vec2(-(w + gap), 0)) end
      else
        txt:set_absolute_position(ht.vec2(halfIcon, 0))
        if glyph.set_absolute_position then
          glyph:set_absolute_position(ht.vec2(-(math.floor(w / 2) + glyphShift), 0))
        end
      end
    else
      txt:set_absolute_position(ht.vec2(0, 0))
    end
    if shrink then
      local empty = not hasIcon and not hasText
      local contentW = 0
      if not empty then
        local gW = (glyph and glyph.size and glyph:size().x > 0) and math.ceil(glyph:size().x) or iconPx
        if hasIcon and type(lastGlyphIcon) == "table" and lastGlyphIcon.view_width then
          gW = icons.svgWidth(lastGlyphIcon, iconPx)
        end
        if hasIcon and hasText then
          contentW = gW + gap + math.ceil(w)
        elseif hasIcon then
          contentW = gW
        else
          contentW = math.ceil(w)
        end
      end
      local neededW = maxW and math.min(maxW, contentW) or contentW
      local pad = neededW > 0 and basePadding or 0
      local resized = false
      if neededW ~= slotW then
        slotW = neededW
        if slot.rebuild then
          slot:rebuild()
            :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, slotW, 1))
            :commence()
        end
        resized = true
      end
      if pad ~= self.padding then
        self.padding = pad
        self:setContent(slot)
      elseif resized and self.relayout then
        self:relayout()
      end
    end
  end

  local function makeText(color)
    local t = self:text("", {
      color = color or o.text_color or o.color,
      size = o.size,
      async = o.async,
      clamp_width = maxW and math.max(1, maxW - iconSpace) or nil,
      callback = alignPair,
    })
    if t.set_position_mode then t:set_position_mode(ht.HT_POSITION_ABSOLUTE) end
    if t.set_position_flag then t:set_position_flag(posFlag, true) end
    return t
  end

  txt = makeText(nil)
  host:add_child(txt)
  if shrink then self.padding = 0 end
  self:setContent(slot)

  return {
    set = function(_, icon, value, color)
      icon = labelIcon(self, icon)
      value = value or ""
      if icon == currentIcon and value == currentValue and color == currentColor then return end
      if color ~= currentColor then
        if host.remove_child then host:remove_child(txt) end
        txt = makeText(color)
        host:add_child(txt)
      end
      if icon ~= nil then
        if not glyph or icon ~= lastGlyphIcon or color ~= lastGlyphColor then
          if glyph and host.remove_child then host:remove_child(glyph) end
          local opts = util.merge(o, color and { color = color })
          glyph = self:icon(icon, opts)
          if glyph.set_position_mode then glyph:set_position_mode(ht.HT_POSITION_ABSOLUTE) end
          if glyph.set_position_flag then glyph:set_position_flag(posFlag, true) end
          host:add_child(glyph)
          lastGlyphIcon, lastGlyphColor = icon, color
        end
        if glyph.set_opacity then glyph:set_opacity(1) end
        hasIcon = true
      else
        if glyph and glyph.set_opacity then glyph:set_opacity(0) end
        hasIcon = false
      end
      currentIcon, currentValue, currentColor = icon, value, color
      txt:set_text(value)
      alignPair()
    end,
  }
end

function Widget:iconLabel(o)
  o = o or {}
  local ht = self.ctx and self.ctx.ht
  local fixed = o.fixed_width and o.fixed_width > 0
  -- Text-only labels can size naturally. A measured stage is only needed
  -- for the icon/text pair or when the caller requests a fixed-width slot.
  if not self.vertical and ht and ht.NullBuilder and (showIcon(self) or fixed) then
    return fixedIconLabel(self, o)
  end
  local currentIcon, currentValue, currentColor, text
  local padding = self.padding
  return {
    set = function(_, icon, value, color)
      icon = labelIcon(self, icon)
      value = value or ""
      if icon == currentIcon and color == currentColor and text and value ~= "" then
        if value ~= currentValue then
          currentValue = value
          text:set_text(value)
          self:relayout()
        end
      elseif icon ~= currentIcon or value ~= currentValue or color ~= currentColor then
        currentIcon, currentValue, currentColor = icon, value, color
        local opts = util.merge(o, color and { color = color })
        local content
        content, text = self:badge(icon, value, opts)
        self.padding = content and padding or 0
        self:setContent(content)
      end
    end,
  }
end

-- Create an iconLabel and subscribe it to a service.
-- render(w, st) returns icon, value, color, selected, tip (all optional after icon).
function Widget:bindIconLabel(service, render, o)
  self.data = self.data or {}
  local lbl = self:iconLabel(o)
  self.data.lbl = lbl
  self:subscribe(service, function(w, st)
    local icon, value, color, selected, tip = render(w, st)
    if not showIcon(w) and icon and icon ~= "" and (not value or value == "") then
      value = (w.opts and w.opts.tooltip) or w.name
      if value == "" then value = w.name end
    end
    lbl:set(icon, value, color)
    if selected ~= nil and w.setSelected then w:setSelected(selected == true) end
    if tip ~= nil and w.tip then w:tip(tip) end
  end)
  return lbl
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
    selected = o.selected,
    animate = o.animate ~= nil and o.animate or self.opts.animate,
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
    :size(self.vertical and ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)
                         or ht.dynamic_size(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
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
