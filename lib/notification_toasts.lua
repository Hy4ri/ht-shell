-- Notification Toasts: floating layer-shell popup stack for incoming notifications.
-- Automatically opens when active toasts exist and closes when empty so it never intercepts clicks.
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local notifications = require("lib.notifications")
local hypr = require("lib.hypr")
local OverlayOutputs = require("lib.overlay_outputs")
local ScreenPosition = require("lib.screen_position")
local hasTextLayout, fitText = pcall(require, "text_layout")

local NotificationToasts = {}
NotificationToasts.__index = NotificationToasts

local LAYER_OVERLAY = 3
local TOAST_GAP = 8
local TOAST_PAD = 12
local ROW_GAP = 4
local HEADER_H, ACTIONS_H = 24, 32
local FONT_PT = 12
local SUMMARY_LINES, BODY_LINES = 2, 8
local MAX_PREVIEW_BYTES = 8192
local STACK_H_LIMIT = 560
local MARGIN_X = 12
local MARGIN_Y = 12

function NotificationToasts.new(app)
  local self = setmetatable({
    app = app,
    ctx = app.ctx,
    windows = {},
    unsub = nil,
    displayed = {},
  }, NotificationToasts)

  self:configure()
  return self
end

function NotificationToasts:configure()
  if self.unsub then self.unsub(); self.unsub = nil end
  self:closeWindows()
  self.displayed = {}
  local cfg = self.app.config.notifications
  self.enabled, self.width = cfg.show_toasts ~= false, cfg.toast_width or 360
  self.position = ScreenPosition.normalize(cfg.toast_position, "top-right")
  if self.enabled then
    self.unsub = notifications.subscribe(function(st)
      self:sync(st)
    end)
  end
end

function NotificationToasts:closeWindow(port)
  local surface = self.windows[port]
  if not surface then return end
  self.windows[port] = nil
  if surface.closed then pcall(function() surface.closed:disconnect() end) end
  pcall(function() surface.win:close() end)
end

function NotificationToasts:closeWindows()
  for port in pairs(self.windows) do self:closeWindow(port) end
end

local function escapeText(text)
  return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function fit(text, family, width, maxLines)
  if not text or text == "" or maxLines == 0 then return nil end
  if #text > MAX_PREVIEW_BYTES then
    local cut = utf8.offset(text, 0, MAX_PREVIEW_BYTES + 1)
    text = text:sub(1, cut - 1) .. "…"
  end
  if not hasTextLayout then return { rows = { { text:gsub("%c", " "), 20 } }, h = 20 } end
  -- Leave a little horizontal room for fractional scale/font rounding.
  local rows, height = fitText(text, family, FONT_PT, width - 6, maxLines)
  return { rows = rows, h = height }
end

local function layoutCard(item, width, family, budget)
  local actions = item.named_actions and #item.named_actions > 0
  local chrome = TOAST_PAD * 2 + HEADER_H + (actions and ACTIONS_H + ROW_GAP or 0)
  local textW = width - TOAST_PAD * 2
  local summary = not item.body_only and fit(item.summary, family, textW, SUMMARY_LINES)
  local baseH = chrome + (summary and summary.h + ROW_GAP or 0)
  for lines = BODY_LINES, 0, -1 do
    local body = fit(item.body, family, textW, lines)
    local h = baseH + (body and body.h + ROW_GAP or 0)
    if h <= budget then return { summary = summary, body = body, h = h } end
  end
end

local function sameItems(shown, toasts)
  if #shown ~= #toasts then return false end
  for i, item in ipairs(toasts) do
    if shown[i] ~= item then return false end
  end
  return true
end

function NotificationToasts:buildCard(item, layout, w, font)
  local ht = self.ctx.ht
  local isCrit = item.urgency == 2

  local colBg = util.hex(ht, colors.bg)
  local colBgHov = util.hex(ht, colors.hover)
  local colBorder = util.hex(ht, isCrit and colors.accent or colors.border)
  local colStrong = util.hex(ht, colors.fg)
  local colSoft = util.hex(ht, colors.fg_secondary)
  local colMuted = util.hex(ht, colors.fg_muted)
  local colAccent = util.hex(ht, colors.error)
  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.hover)
  local colDanger = util.hex(ht, colors.danger)
  local colBtnBorder = util.hex(ht, colors.border)
  local colBtnFg = util.hex(ht, colors.fg)

  local hovered = false
  local card = ht.RectangleBuilder.begin()
    :color(function() return hovered and colBgHov or colBg end)
    :border_color(function() return colBorder end)
    :border_thickness(isCrit and 2 or 1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, layout.h))
    :commence()

  local col = ht.ColumnLayoutBuilder.begin()
    :gap(ROW_GAP)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  col:set_margin(TOAST_PAD)
  card:add_child(col)

  local textW = w - TOAST_PAD * 2 - 28

  -- Top row: app name (+ CRIT tag) on left, close X on right
  local topRow = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, HEADER_H))
    :commence()
  col:add_child(topRow)

  local appLabel = isCrit and ("! " .. item.app_name) or item.app_name
  local appTxt = ht.TextBuilder.begin()
    :text(escapeText(appLabel))
    :color(function() return isCrit and colAccent or colMuted end)
    :font_size(ht.font_size(ht.HT_FONT_SMALL))
    :clamp_size(ht.vec2(textW, 18))
    :commence()
  appTxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  appTxt:set_position_flag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  topRow:add_child(appTxt)

  local closeHov = false
  local closeBox = ht.RectangleBuilder.begin()
    :color(function() return closeHov and colDanger or colSurf end)
    :border_color(function() return colBtnBorder end)
    :border_thickness(1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 24, 24))
    :commence()
  closeBox:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  closeBox:set_position_flag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)

  local closeTxt = ht.TextBuilder.begin()
    :text("x")
    :color(function() return colBtnFg end)
    :font_size(ht.font_size(ht.HT_FONT_SMALL))
    :commence()
  closeTxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  closeTxt:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  closeBox:add_child(closeTxt)

  closeBox:set_receives_mouse(true)
  closeBox:set_mouse_enter(function()
    closeHov = true
    closeBox:rebuild():commence()
  end)
  closeBox:set_mouse_leave(function()
    closeHov = false
    closeBox:rebuild():commence()
  end)
  closeBox:set_mouse_button(function(btn, down)
    if down and btn == 1 then
      notifications.dismissToast(item.id)
    end
  end)
  topRow:add_child(closeBox)

  local function addText(block, color)
    if not block then return end
    local lines = ht.ColumnLayoutBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w - TOAST_PAD * 2, block.h))
      :commence()
    -- Keep measured rows separate: native wrapped Text can drop later paragraphs.
    -- Re-tested 2026-12-11 on hyprtoolkit 9733214 (hyprgraphics 8bd938d):
    -- repro/r193-wrapped-text.lua still drops the paragraph after the blank
    -- line, so this workaround stays. https://github.com/hyprwm/hyprtoolkit/issues/193
    for _, row in ipairs(block.rows) do
      local text, height = row[1], row[2]
      local size = ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, height)
      if text == "" then
        lines:add_child(ht.NullBuilder.begin():size(size):commence())
      else
        lines:add_child(ht.TextBuilder.begin()
          :text(escapeText(text))
          :color(function() return color end)
          :font_family(font)
          :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, FONT_PT))
          :size(size)
          :commence())
      end
    end
    col:add_child(lines)
  end
  addText(layout.summary, colStrong)
  addText(layout.body, colSoft)

  -- Optional action buttons (up to 3)
  if item.named_actions and #item.named_actions > 0 then
    local actRow = ht.RowLayoutBuilder.begin()
      :gap(6)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ACTIONS_H))
      :commence()
    col:add_child(actRow)

    local count = math.min(#item.named_actions, 3)
    local maxBtnW = math.floor((w - TOAST_PAD * 2 - (count - 1) * 6) / count)
    for j = 1, count do
      local act = item.named_actions[j]
      local ahov = false
      local lbl = act.label
      local bw = math.min(maxBtnW, math.max(54, math.min(104, #lbl * 7 + 16)))
      local abox = ht.RectangleBuilder.begin()
        :color(function() return ahov and colSurfHov or colSurf end)
        :border_color(function() return colBtnBorder end)
        :border_thickness(1)
        :rounding(theme.from(self.ctx))
        :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, bw, 28))
        :commence()
      local atxt = ht.TextBuilder.begin()
        :text(escapeText(lbl))
        :clamp_size(ht.vec2(bw - 8, 24))
        :color(function() return colBtnFg end)
        :font_size(ht.font_size(ht.HT_FONT_SMALL))
        :commence()
      atxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
      atxt:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
      abox:add_child(atxt)

      abox:set_receives_mouse(true)
      abox:set_mouse_enter(function()
        ahov = true
        abox:rebuild():commence()
      end)
      abox:set_mouse_leave(function()
        ahov = false
        abox:rebuild():commence()
      end)
      abox:set_mouse_button(function(btn, down)
        if down and btn == 1 then
          notifications.invokeAction(item.id, act.key)
        end
      end)
      actRow:add_child(abox)
    end
  end

  card:set_receives_mouse(true)
  card:set_mouse_enter(function()
    hovered = true
    card:rebuild():commence()
  end)
  card:set_mouse_leave(function()
    hovered = false
    card:rebuild():commence()
  end)
  card:set_mouse_button(function(btn, down)
    if not down then return end
    if btn == 1 then
      if item.default_action then
        notifications.invokeAction(item.id, item.default_action.key)
      else
        notifications.dismissToast(item.id)
      end
    elseif btn == 2 then
      notifications.dismissToast(item.id)
    end
  end)

  return card
end

function NotificationToasts:sync(st)
  if not self.enabled then return end
  local toasts = st.active_toasts or {}
  if not sameItems(self.displayed, toasts) then
    self:closeWindows()
    self.displayed = {}
    for i, item in ipairs(toasts) do self.displayed[i] = item end
  end
  if #toasts == 0 then return end

  local targets = OverlayOutputs.resolve(self.ctx.backend:get_outputs(),
    self.app.config.notifications.toast_output, hypr.state and hypr.state.focused)
  for port in pairs(self.windows) do
    if not targets[port] then self:closeWindow(port) end
  end
  for port, output in pairs(targets) do
    if not self.windows[port] then self:openStack(port, output, toasts) end
  end
end

function NotificationToasts:openStack(port, output, toasts)
  local monitor = hypr.state and hypr.state.output_sizes and hypr.state.output_sizes[output:port()]
  local bar = self.app.config.bar or {}
  local barMargin = bar.margin or {}
  local verticalReserve = (bar.size or 32) + (barMargin.top or 0) + (barMargin.bottom or 0)
  local stackLimit = monitor and math.min(STACK_H_LIMIT, monitor.h - verticalReserve - 24) or 420
  local width = monitor and math.min(self.width, monitor.w - 2 * MARGIN_X) or self.width
  if width < 100 then return end
  local font = self.ctx.palette:var("font_family") or self.ctx.defaultFont or "Sans Serif"

  local totalH, layouts = 0, {}
  for i, item in ipairs(toasts) do
    local gap = i > 1 and TOAST_GAP or 0
    local budget = stackLimit - totalH - gap
    -- Do not squeeze older cards just to fill the last sliver of the stack.
    local layout = layoutCard(item, width, font, i == 1 and budget or math.huge)
    if not layout or layout.h > budget then break end
    layouts[i] = layout
    totalH = totalH + layout.h + gap
  end
  if #layouts == 0 then return end

  local pos = ScreenPosition.layout(self.position, MARGIN_X, MARGIN_Y, "top-right")
  local ht = self.ctx.ht
  local win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :app_title("ht-notifications-toast")
    :app_class("ht-notifications-toast")
    :preferred_output(output)
    :preferred_size(ht.vec2(width, totalH))
    :layer(LAYER_OVERLAY)
    :anchor(pos.anchor)
    :exclusive_zone(0)
    :margin_top_left(ht.vec2(pos.left, pos.top))
    :margin_bottom_right(ht.vec2(pos.right, pos.bottom))
    :kb_interactive(0)
    :commence())

  local stack = ht.ColumnLayoutBuilder.begin()
    :gap(TOAST_GAP)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  win:root():add_child(stack)

  if pos.bottom_up then
    for i = #layouts, 1, -1 do
      stack:add_child(self:buildCard(toasts[i], layouts[i], width, font))
    end
  else
    for i, layout in ipairs(layouts) do
      stack:add_child(self:buildCard(toasts[i], layout, width, font))
    end
  end
  local surface = {win = win}
  self.windows[port] = surface
  surface.closed = win:on_layer_closed(function()
    if self.windows[port] == surface then self:closeWindow(port) end
  end)
  win:open()
end

return NotificationToasts
