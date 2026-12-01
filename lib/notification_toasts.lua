-- Notification Toasts: floating top-right layer-shell popup stack for incoming notifications.
-- Automatically opens when active toasts exist and closes when empty so it never intercepts clicks.
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local notifications = require("lib.notifications")

local NotificationToasts = {}
NotificationToasts.__index = NotificationToasts

local LAYER_OVERLAY = 3
local A_TOP, A_RIGHT = 1, 8
local TOAST_GAP = 8
local TOAST_PAD = 12
local MARGIN_RIGHT = 12
local MARGIN_TOP_FALLBACK = 12

function NotificationToasts.new(app)
  local self = setmetatable({
    app = app,
    ctx = app.ctx,
    win = nil,
    conns = {},
    unsub = nil,
    lastSig = "",
  }, NotificationToasts)

  self:configure()
  return self
end

function NotificationToasts:configure()
  if self.unsub then self.unsub(); self.unsub = nil end
  self:closeWindow()
  self.lastSig = ""
  local cfg = self.app.config.notifications
  self.enabled, self.width = cfg.show_toasts ~= false, cfg.toast_width or 360
  if self.enabled then
    self.unsub = notifications.subscribe(function(st)
      self:sync(st)
    end)
  end
end

function NotificationToasts:closeWindow()
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.conns = {}
  local win = self.win
  self.win = nil
  if win then pcall(function() win:close() end) end
end

local function toastHeight(item)
  local h = 64 -- header + summary + padding
  if item.body_preview and item.body_preview ~= "" then
    h = h + 18
  end
  if item.named_actions and #item.named_actions > 0 then
    h = h + 36
  end
  return h
end

local function computeSig(toasts)
  if #toasts == 0 then return "" end
  local parts = {}
  for i = 1, #toasts do
    local t = toasts[i]
    parts[i] = string.format("%d:%d:%s:%s", t.id, t.urgency or 1, t.summary or "", t.body_preview or "")
  end
  return table.concat(parts, "|")
end

function NotificationToasts:pickOutput()
  local outputs = self.ctx.backend:get_outputs()
  return outputs and outputs[1] or nil
end

function NotificationToasts:buildCard(item, cardH)
  local ht = self.ctx.ht
  local w = self.width
  local isCrit = item.urgency == 2
  local isLow = item.urgency == 0

  local colBg = util.hex(ht, colors.sec_bg)
  local colBgHov = util.hex(ht, colors.hover)
  local colBorder = util.hex(ht, isCrit and colors.accent or (isLow and colors.border or colors.border))
  local colBorderHov = util.hex(ht, isCrit and colors.accent or colors.border)
  local colStrong = util.hex(ht, colors.fg)
  local colSoft = util.hex(ht, colors.sec_fg)
  local colMuted = util.hex(ht, colors.muted)
  local colAccent = util.hex(ht, colors.error)
  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.hover)
  local colDanger = util.hex(ht, colors.danger)
  local colBtnBorder = util.hex(ht, colors.border)
  local colBtnFg = util.hex(ht, colors.fg)

  local hovered = false
  local card = ht.RectangleBuilder.begin()
    :color(function() return hovered and colBgHov or colBg end)
    :border_color(function() return hovered and colBorderHov or colBorder end)
    :border_thickness(isCrit and 2 or 1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, cardH))
    :commence()

  local col = ht.ColumnLayoutBuilder.begin()
    :gap(4)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  col:set_margin(TOAST_PAD)
  card:add_child(col)

  local textW = w - TOAST_PAD * 2 - 28

  -- Top row: app name (+ CRIT tag) on left, close X on right
  local topRow = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 24))
    :commence()
  col:add_child(topRow)

  local appLabel = isCrit and ("! " .. item.app_name) or item.app_name
  local appTxt = ht.TextBuilder.begin()
    :text(notifications.truncate(appLabel, 34))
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

  -- Summary
  local sumTxt = ht.TextBuilder.begin()
    :text(notifications.truncate(item.summary, 44))
    :color(function() return colStrong end)
    :font_size(ht.font_size(ht.HT_FONT_SMALL))
    :clamp_size(ht.vec2(w - TOAST_PAD * 2, 18))
    :commence()
  col:add_child(sumTxt)

  -- Optional body preview
  if item.body_preview and item.body_preview ~= "" then
    local bodyTxt = ht.TextBuilder.begin()
      :text(notifications.truncate(item.body_preview, 54))
      :color(function() return colSoft end)
      :font_size(ht.font_size(ht.HT_FONT_SMALL))
      :clamp_size(ht.vec2(w - TOAST_PAD * 2, 18))
      :commence()
    col:add_child(bodyTxt)
  end

  -- Optional action buttons (up to 3)
  if item.named_actions and #item.named_actions > 0 then
    local actRow = ht.RowLayoutBuilder.begin()
      :gap(6)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 32))
      :commence()
    col:add_child(actRow)

    local count = math.min(#item.named_actions, 3)
    for j = 1, count do
      local act = item.named_actions[j]
      local ahov = false
      local lbl = notifications.truncate(act.label, 14)
      local bw = math.max(54, math.min(104, #lbl * 7 + 16))
      local abox = ht.RectangleBuilder.begin()
        :color(function() return ahov and colSurfHov or colSurf end)
        :border_color(function() return colBtnBorder end)
        :border_thickness(1)
        :rounding(theme.from(self.ctx))
        :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, bw, 28))
        :commence()
      local atxt = ht.TextBuilder.begin()
        :text(lbl)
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
  local sig = computeSig(toasts)
  if sig == self.lastSig then return end
  self.lastSig = sig

  self:closeWindow()
  if #toasts == 0 then return end

  local output = self:pickOutput()
  if not output then return end

  local totalH = 0
  local heights = {}
  for i = 1, #toasts do
    local h = toastHeight(toasts[i])
    heights[i] = h
    totalH = totalH + h
    if i > 1 then totalH = totalH + TOAST_GAP end
  end

  local topMargin = MARGIN_TOP_FALLBACK

  local ht = self.ctx.ht
  local win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :app_title("ht-notifications-toast")
    :app_class("ht-notifications-toast")
    :preferred_output(output)
    :preferred_size(ht.vec2(self.width, totalH))
    :layer(LAYER_OVERLAY)
    :anchor(A_TOP | A_RIGHT)
    :exclusive_zone(0)
    :margin_top_left(ht.vec2(0, topMargin))
    :margin_bottom_right(ht.vec2(MARGIN_RIGHT, 0))
    :kb_interactive(0)
    :commence())

  local stack = ht.ColumnLayoutBuilder.begin()
    :gap(TOAST_GAP)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  win:root():add_child(stack)

  for i = 1, #toasts do
    stack:add_child(self:buildCard(toasts[i], heights[i]))
  end

  self.win = win
  local c1 = win:on_layer_closed(function()
    self.lastSig = ""
    self:closeWindow()
  end)
  if c1 then self.conns[#self.conns + 1] = c1 end
  win:open()
end

return NotificationToasts
