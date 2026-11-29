-- Notification Toasts: floating top-right layer-shell popup stack for incoming notifications.
-- Automatically opens when active toasts exist and closes when empty so it never intercepts clicks.
local colors = require("colors")
local util = require("lib.util")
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
  local h = 58 -- header + summary + padding
  if item.body_preview and item.body_preview ~= "" then
    h = h + 18
  end
  if item.named_actions and #item.named_actions > 0 then
    h = h + 30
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
  local outputs = self.ctx.backend:getOutputs()
  return outputs and outputs[1] or nil
end

function NotificationToasts:buildCard(item, cardH)
  local ht = self.ctx.ht
  local w = self.width
  local isCrit = item.urgency == 2
  local isLow = item.urgency == 0

  local colBg = util.hex(ht, colors.card.bg)
  local colBgHov = util.hex(ht, colors.card.hover)
  local colBorder = util.hex(ht, isCrit and colors.card.border_critical or (isLow and colors.card.border_subtle or colors.card.border))
  local colBorderHov = util.hex(ht, isCrit and colors.card.border_critical or colors.card.border_hover)
  local colStrong = util.hex(ht, colors.card.title)
  local colSoft = util.hex(ht, colors.card.body)
  local colMuted = util.hex(ht, colors.card.muted)
  local colAccent = util.hex(ht, colors.card.critical)
  local colSurf = util.hex(ht, colors.button.bg)
  local colSurfHov = util.hex(ht, colors.button.hover)
  local colDanger = util.hex(ht, colors.button.danger)
  local colBtnBorder = util.hex(ht, colors.button.border)
  local colBtnFg = util.hex(ht, colors.button.fg)

  local hovered = false
  local card = ht.RectangleBuilder.begin()
    :color(function() return hovered and colBgHov or colBg end)
    :borderColor(function() return hovered and colBorderHov or colBorder end)
    :borderThickness(isCrit and 2 or 1)
    :rounding(8)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, cardH))
    :commence()

  local col = ht.ColumnLayoutBuilder.begin()
    :gap(4)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  col:setMargin(TOAST_PAD)
  card:addChild(col)

  local textW = w - TOAST_PAD * 2 - 28

  -- Top row: app name (+ CRIT tag) on left, close X on right
  local topRow = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 18))
    :commence()
  col:addChild(topRow)

  local appLabel = isCrit and ("! " .. item.app_name) or item.app_name
  local appTxt = ht.TextBuilder.begin()
    :text(notifications.truncate(appLabel, 34))
    :color(function() return isCrit and colAccent or colMuted end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :clampSize(ht.vec2(textW, 18))
    :commence()
  appTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  appTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  topRow:addChild(appTxt)

  local closeHov = false
  local closeBox = ht.RectangleBuilder.begin()
    :color(function() return closeHov and colDanger or colSurf end)
    :borderColor(function() return colBtnBorder end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 22, 18))
    :commence()
  closeBox:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  closeBox:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)

  local closeTxt = ht.TextBuilder.begin()
    :text("x")
    :color(function() return colBtnFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  closeTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  closeTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  closeBox:addChild(closeTxt)

  closeBox:setReceivesMouse(true)
  closeBox:setMouseEnter(function()
    closeHov = true
    closeBox:rebuild():commence()
  end)
  closeBox:setMouseLeave(function()
    closeHov = false
    closeBox:rebuild():commence()
  end)
  closeBox:setMouseButton(function(btn, down)
    if down and btn == 1 then
      notifications.dismissToast(item.id)
    end
  end)
  topRow:addChild(closeBox)

  -- Summary
  local sumTxt = ht.TextBuilder.begin()
    :text(notifications.truncate(item.summary, 44))
    :color(function() return colStrong end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :clampSize(ht.vec2(w - TOAST_PAD * 2, 18))
    :commence()
  col:addChild(sumTxt)

  -- Optional body preview
  if item.body_preview and item.body_preview ~= "" then
    local bodyTxt = ht.TextBuilder.begin()
      :text(notifications.truncate(item.body_preview, 54))
      :color(function() return colSoft end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(w - TOAST_PAD * 2, 18))
      :commence()
    col:addChild(bodyTxt)
  end

  -- Optional action buttons (up to 3)
  if item.named_actions and #item.named_actions > 0 then
    local actRow = ht.RowLayoutBuilder.begin()
      :gap(6)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 24))
      :commence()
    col:addChild(actRow)

    local count = math.min(#item.named_actions, 3)
    for j = 1, count do
      local act = item.named_actions[j]
      local ahov = false
      local lbl = notifications.truncate(act.label, 14)
      local bw = math.max(54, math.min(104, #lbl * 7 + 16))
      local abox = ht.RectangleBuilder.begin()
        :color(function() return ahov and colSurfHov or colSurf end)
        :borderColor(function() return colBtnBorder end)
        :borderThickness(1)
        :rounding(4)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, bw, 22))
        :commence()
      local atxt = ht.TextBuilder.begin()
        :text(lbl)
        :color(function() return colBtnFg end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :commence()
      atxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      atxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
      abox:addChild(atxt)

      abox:setReceivesMouse(true)
      abox:setMouseEnter(function()
        ahov = true
        abox:rebuild():commence()
      end)
      abox:setMouseLeave(function()
        ahov = false
        abox:rebuild():commence()
      end)
      abox:setMouseButton(function(btn, down)
        if down and btn == 1 then
          notifications.invokeAction(item.id, act.key)
        end
      end)
      actRow:addChild(abox)
    end
  end

  card:setReceivesMouse(true)
  card:setMouseEnter(function()
    hovered = true
    card:rebuild():commence()
  end)
  card:setMouseLeave(function()
    hovered = false
    card:rebuild():commence()
  end)
  card:setMouseButton(function(btn, down)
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
    :appTitle("ht-notifications-toast")
    :appClass("ht-notifications-toast")
    :preferredOutput(output)
    :preferredSize(ht.vec2(self.width, totalH))
    :layer(LAYER_OVERLAY)
    :anchor(A_TOP | A_RIGHT)
    :exclusiveZone(0)
    :marginTopLeft(ht.vec2(0, topMargin))
    :marginBottomRight(ht.vec2(MARGIN_RIGHT, 0))
    :kbInteractive(0)
    :commence())

  local stack = ht.ColumnLayoutBuilder.begin()
    :gap(TOAST_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  win:root():addChild(stack)

  for i = 1, #toasts do
    stack:addChild(self:buildCard(toasts[i], heights[i]))
  end

  self.win = win
  local c1 = win:onLayerClosed(function()
    self.lastSig = ""
    self:closeWindow()
  end)
  if c1 then self.conns[#self.conns + 1] = c1 end
  win:open()
end

return NotificationToasts
