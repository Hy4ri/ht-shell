-- Notification Panel: scrollable notification center modal built on lib/modal.lua.
-- Shows notification history with search, urgency/action filters, Do Not Disturb toggle,
-- action invocation, per-item dismiss, and two-click Clear All confirmation.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local notifications = require("lib.notifications")

local NotificationPanel = {}
NotificationPanel.__index = NotificationPanel

local ROW_H = 66
local ROW_GAP = 6
local PAD = 22
local GAP = 12

local HEADER_H = 38
local FILTER_H = 32
local FOOTER_H = 28

local MODAL_W = 860
local MODAL_H = 680
local INNER_W = MODAL_W - PAD * 2 -- 816
local CONTENT_W = INNER_W - 12 -- 804
local LIST_H = MODAL_H - PAD * 2 - GAP * 3 - HEADER_H - FILTER_H - FOOTER_H -- 502

local BADGE_W = 46
local ACT_W = 74
local DEL_W = 36
local TEXT_W = CONTENT_W - BADGE_W - ACT_W - DEL_W - 52

local DEFAULT_HINT = "Click: action  |  Right-click: dismiss  |  PageUp/PageDown  |  Esc: close"

function NotificationPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    output = nil,
    tab = "all", -- "all" | "urgent" | "actions"
    query = "",
    listView = nil,
    clearArmed = false,
    clearTimer = nil,
    statusTimer = nil,
    statusGen = 0,
  }, NotificationPanel)
end

function NotificationPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function NotificationPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function NotificationPanel:setStatus(msg, ttlMs)
  self.statusGen = (self.statusGen or 0) + 1
  local gen = self.statusGen
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  if self:isOpen() and self.statusText then
    pcall(function()
      self.statusText:rebuild():text(msg or DEFAULT_HINT):commence()
    end)
  end
  if msg and self:isOpen() then
    self.statusTimer = self.ctx.backend:addTimer(ttlMs or 2500, function()
      self.statusTimer = nil
      if self.statusGen == gen and self:isOpen() and self.statusText then
        pcall(function()
          self.statusText:rebuild():text(DEFAULT_HINT):commence()
        end)
      end
    end)
  end
end

function NotificationPanel:resetClearArm()
  self.clearArmed = false
  if self.clearTimer then
    pcall(function() self.clearTimer:cancel() end)
    self.clearTimer = nil
  end
  if self:isOpen() and self.clearBtnTxt then
    pcall(function()
      self.clearBtnTxt:rebuild():text("Clear"):commence()
      self.clearBtnBox:rebuild():commence()
    end)
  end
end

function NotificationPanel:filteredItems(st)
  local list = st.items or {}
  local q = self.query
  local tab = self.tab
  if tab == "all" and q == "" then return list end
  local out = {}
  for _, item in ipairs(list) do
    local tabOk = (tab == "all")
      or (tab == "urgent" and item.urgency == 2)
      or (tab == "actions" and item.actions and #item.actions > 0)
    local qOk = (q == "") or (item.search and item.search:find(q, 1, true) ~= nil)
    if tabOk and qOk then
      out[#out + 1] = item
    end
  end
  return out
end

function NotificationPanel:countByTab(st)
  local total, urgent, withActions = 0, 0, 0
  for _, item in ipairs(st.items or {}) do
    total = total + 1
    if item.urgency == 2 then urgent = urgent + 1 end
    if item.actions and #item.actions > 0 then withActions = withActions + 1 end
  end
  return total, urgent, withActions
end

function NotificationPanel:setTab(t)
  if self.tab == t then return end
  self.tab = t
  self:syncUI(true)
end

function NotificationPanel:syncUI(resetScroll)
  if not self:isOpen() or not self.listView then return end
  local ht = self.ctx.ht
  local st = notifications.get()
  local total, urgent, withActions = self:countByTab(st)

  -- 1. DND button
  self.dndActive = st.dnd == true
  self.dndBtnTxt:rebuild():text(self.dndActive and "DND: On" or "DND: Off"):commence()
  self.dndBtnBox:rebuild():commence()

  -- 2. Tabs
  self.tabAll.active = (self.tab == "all")
  self.tabAll.txt:rebuild():text("All (" .. total .. ")"):commence()
  self.tabAll.box:rebuild():commence()

  self.tabUrgent.active = (self.tab == "urgent")
  self.tabUrgent.txt:rebuild():text("Urgent (" .. urgent .. ")"):commence()
  self.tabUrgent.box:rebuild():commence()

  self.tabActions.active = (self.tab == "actions")
  self.tabActions.txt:rebuild():text("Actions (" .. withActions .. ")"):commence()
  self.tabActions.box:rebuild():commence()

  -- 3. Scrollable list
  local prevScrollY = 0
  if not resetScroll and self.listView.scroll then
    prevScrollY = self.listView.scroll:getCurrentScroll().y
  end

  local items = self:filteredItems(st)
  local col = self.listView.column
  col:clearChildren()

  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.surface_hover)
  local colSurfAct = util.hex(ht, colors.surface_active)
  local colDanger = util.hex(ht, colors.danger_hover)
  local colBorderSubtle = util.hex(ht, colors.border_subtle)
  local colBorderHov = util.hex(ht, colors.border_hover)
  local colTransparent = util.hex(ht, colors.transparent)
  local colFg = util.hex(ht, colors.fg)
  local colStrong = util.hex(ht, colors.fg_strong)
  local colSoft = util.hex(ht, colors.fg_soft)
  local colMuted = util.hex(ht, colors.fg_muted)
  local colTile = util.hex(ht, colors.tile)
  local colTileHov = util.hex(ht, colors.tile_hover)
  local colDeep = util.hex(ht, colors.bg_deep)

  if #items == 0 then
    local emptyBox = ht.RectangleBuilder.begin()
      :color(function() return colTransparent end)
      :borderThickness(0)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROW_H))
      :commence()

    local textCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, CONTENT_W - 16, 0))
      :commence()
    textCol:setMargin(8)
    textCol:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local l1, l2
    if not st.available then
      l1 = "Notification daemon inactive"
      l2 = st.last_error or "org.freedesktop.Notifications is owned by another daemon"
    elseif self.query ~= "" or self.tab ~= "all" then
      l1 = "No matching notifications"
      l2 = "Try clearing the search query or switching filter tabs"
    else
      l1 = "No notifications"
      l2 = st.dnd and "Do Not Disturb is active; popups are silenced" or "You are all caught up"
    end

    textCol:addChild(ht.TextBuilder.begin()
      :text(l1)
      :color(function() return colStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(l2)
      :color(function() return colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence())

    emptyBox:addChild(textCol)
    col:addChild(emptyBox)
    Modal.scrollTo(self.listView, 0)
    return
  end

  for _, item in ipairs(items) do
    local isCrit = (item.urgency == 2)
    local hovered = false
    local actHovered, actPressed = false, false
    local delHovered, delPressed = false, false

    local primaryAct = nil
    if item.named_actions and #item.named_actions > 0 then
      primaryAct = item.named_actions[1]
    elseif item.default_action then
      primaryAct = { key = item.default_action.key, label = "Open" }
    end

    local box = ht.RectangleBuilder.begin()
      :color(function() return hovered and colTileHov or colTile end)
      :borderColor(function()
        if isCrit then return colDanger end
        return hovered and colBorderHov or colBorderSubtle
      end)
      :borderThickness(1)
      :rounding(6)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROW_H))
      :commence()

    local inner = Modal.splitRow(ht, ROW_H, 10)
    inner.el:setMargin(6)
    box:addChild(inner.el)

    -- Left: urgency badge
    local badge = (item.urgency == 2 and "CRIT") or (item.urgency == 0 and "LOW") or "INFO"
    local badgeBox = ht.RectangleBuilder.begin()
      :color(function() return isCrit and colDanger or colDeep end)
      :borderColor(function() return isCrit and colDanger or colBorderSubtle end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, BADGE_W, 24))
      :commence()
    badgeBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local badgeTxt = ht.TextBuilder.begin()
      :text(badge)
      :color(function() return isCrit and colStrong or colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    badgeTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    badgeTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    badgeBox:addChild(badgeTxt)
    inner.left:addChild(badgeBox)

    -- Middle: summary + body + metadata
    local metaParts = { item.app_name }
    if item.category and item.category ~= "" then
      metaParts[#metaParts + 1] = item.category
    end
    metaParts[#metaParts + 1] = notifications.formatAge(item.timestamp)

    local textCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, TEXT_W, 0))
      :commence()
    textCol:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    textCol:addChild(ht.TextBuilder.begin()
      :text(notifications.truncate(item.summary, 74))
      :color(function() return colStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :clampSize(ht.vec2(TEXT_W, 18))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(notifications.truncate(item.body_preview or "", 84))
      :color(function() return colSoft end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(TEXT_W, 16))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(table.concat(metaParts, "  |  "))
      :color(function() return colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(TEXT_W, 15))
      :commence())

    inner.left:addChild(textCol)

    -- Right: optional primary action button + dismiss button
    if primaryAct then
      local actBox = ht.RectangleBuilder.begin()
        :color(function()
          if actPressed then return colSurfAct end
          return actHovered and colSurfHov or colSurf
        end)
        :borderColor(function() return colBorderSubtle end)
        :borderThickness(1)
        :rounding(4)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ACT_W, 28))
        :commence()
      actBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

      local actTxt = ht.TextBuilder.begin()
        :text(notifications.truncate(primaryAct.label, 9))
        :color(function() return colFg end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :commence()
      actTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      actTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
      actBox:addChild(actTxt)
      inner.right:addChild(actBox)

      actBox:setReceivesMouse(true)
      actBox:setMouseEnter(function()
        actHovered = true
        actBox:rebuild():commence()
      end)
      actBox:setMouseLeave(function()
        actHovered = false
        actPressed = false
        actBox:rebuild():commence()
      end)
      actBox:setMouseButton(function(btn, down)
        if btn ~= 1 then return end
        actPressed = down and true or false
        actBox:rebuild():commence()
        if down then
          notifications.invokeAction(item.id, primaryAct.key)
          self:setStatus("Invoked: " .. primaryAct.label)
        end
      end)
    end

    local delBox = ht.RectangleBuilder.begin()
      :color(function()
        if delPressed then return colDanger end
        return delHovered and colDanger or colSurf
      end)
      :borderColor(function() return colBorderSubtle end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, DEL_W, 28))
      :commence()
    delBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local delTxt = ht.TextBuilder.begin()
      :text("x")
      :color(function() return colFg end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    delTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    delTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    delBox:addChild(delTxt)
    inner.right:addChild(delBox)

    delBox:setReceivesMouse(true)
    delBox:setMouseEnter(function()
      delHovered = true
      delBox:rebuild():commence()
    end)
    delBox:setMouseLeave(function()
      delHovered = false
      delPressed = false
      delBox:rebuild():commence()
    end)
    delBox:setMouseButton(function(btn, down)
      if btn ~= 1 then return end
      delPressed = down and true or false
      delBox:rebuild():commence()
      if down then
        notifications.dismiss(item.id, "dismissed")
        self:setStatus("Dismissed notification")
      end
    end)

    box:setReceivesMouse(true)
    box:setMouseEnter(function()
      hovered = true
      box:rebuild():commence()
    end)
    box:setMouseLeave(function()
      hovered = false
      box:rebuild():commence()
    end)
    box:setMouseButton(function(btn, down)
      if not down then return end
      if btn == 1 then
        if primaryAct then
          notifications.invokeAction(item.id, primaryAct.key)
          self:setStatus("Invoked: " .. primaryAct.label)
        end
      elseif btn == 2 then
        notifications.dismiss(item.id, "dismissed")
        self:setStatus("Dismissed notification")
      end
    end)

    col:addChild(box)
  end

  Modal.scrollTo(self.listView, resetScroll and 0 or prevScrollY)
end

function NotificationPanel:makeTabButton(label, width, onClick)
  local ht = self.ctx.ht
  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.surface_hover)
  local colAccent = util.hex(ht, colors.accent)
  local colAccentBright = util.hex(ht, colors.accent_bright)
  local colBorder = util.hex(ht, colors.border_subtle)
  local colFg = util.hex(ht, colors.fg)
  local colStrong = util.hex(ht, colors.fg_strong)

  local tab = { active = false, hovered = false }
  local box = ht.RectangleBuilder.begin()
    :color(function()
      if tab.active then return colAccent end
      return tab.hovered and colSurfHov or colSurf
    end)
    :borderColor(function()
      return tab.active and colAccentBright or colBorder
    end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, 28))
    :commence()

  local txt = ht.TextBuilder.begin()
    :text(label)
    :color(function() return tab.active and colStrong or colFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  txt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  box:addChild(txt)

  box:setReceivesMouse(true)
  box:setMouseEnter(function()
    tab.hovered = true
    box:rebuild():commence()
  end)
  box:setMouseLeave(function()
    tab.hovered = false
    box:rebuild():commence()
  end)
  box:setMouseButton(function(btn, down)
    if btn == 1 and down and onClick then onClick() end
  end)

  tab.box = box
  tab.txt = txt
  return tab
end

function NotificationPanel:show(output)
  if self:isOpen() then return end
  self.output = output
  self.query = ""
  self.clearArmed = false

  local ht = self.ctx.ht
  local T = Modal.THEME

  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-notifications",
    namespace = "ht-notifications",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if ev.xkbKeysym == Modal.KEY.PAGE_DOWN then
        if self.listView then Modal.scrollPage(self.listView, 1) end
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP then
        if self.listView then Modal.scrollPage(self.listView, -1) end
      end
    end,
    on_close = function()
      self:cleanup()
    end,
  })
  self.modal = m

  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.surface_hover)
  local colAccent = util.hex(ht, colors.accent)
  local colAccentBright = util.hex(ht, colors.accent_bright)
  local colDanger = util.hex(ht, colors.danger_hover)
  local colBorder = util.hex(ht, colors.border)
  local colFg = util.hex(ht, colors.fg)
  local colStrong = util.hex(ht, colors.fg_strong)

  -- 1. Header: title + search box on left; DND + Clear + X on right
  local header = Modal.splitRow(ht, HEADER_H, 8)
  m.body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Notifications", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))

  self.searchBox = ht.TextboxBuilder.begin()
    :placeholder("Search notifications...")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt)
      self.query = (txt or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
      self:syncUI(true)
    end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 360, 32))
    :commence()
  self.searchBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  header.left:addChild(self.searchBox)

  -- DND toggle button
  self.dndActive = notifications.get().dnd == true
  local dndHovered = false
  self.dndBtnBox = ht.RectangleBuilder.begin()
    :color(function()
      if self.dndActive then return colAccent end
      return dndHovered and colSurfHov or colSurf
    end)
    :borderColor(function()
      return self.dndActive and colAccentBright or colBorder
    end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 78, 30))
    :commence()
  self.dndBtnTxt = ht.TextBuilder.begin()
    :text(self.dndActive and "DND: On" or "DND: Off")
    :color(function() return self.dndActive and colStrong or colFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  self.dndBtnTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.dndBtnTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  self.dndBtnBox:addChild(self.dndBtnTxt)
  self.dndBtnBox:setReceivesMouse(true)
  self.dndBtnBox:setMouseEnter(function()
    dndHovered = true
    self.dndBtnBox:rebuild():commence()
  end)
  self.dndBtnBox:setMouseLeave(function()
    dndHovered = false
    self.dndBtnBox:rebuild():commence()
  end)
  self.dndBtnBox:setMouseButton(function(btn, down)
    if btn == 1 and down then
      local on = notifications.toggleDnd()
      self:setStatus(on and "Do Not Disturb enabled" or "Do Not Disturb disabled")
    end
  end)
  header.right:addChild(self.dndBtnBox)

  -- Clear all (two-click confirm)
  local clearHovered = false
  self.clearBtnBox = ht.RectangleBuilder.begin()
    :color(function()
      if self.clearArmed then return colDanger end
      return clearHovered and colSurfHov or colSurf
    end)
    :borderColor(function() return colBorder end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 82, 30))
    :commence()
  self.clearBtnTxt = ht.TextBuilder.begin()
    :text("Clear")
    :color(function() return self.clearArmed and colStrong or colFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  self.clearBtnTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.clearBtnTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  self.clearBtnBox:addChild(self.clearBtnTxt)
  self.clearBtnBox:setReceivesMouse(true)
  self.clearBtnBox:setMouseEnter(function()
    clearHovered = true
    self.clearBtnBox:rebuild():commence()
  end)
  self.clearBtnBox:setMouseLeave(function()
    clearHovered = false
    self.clearBtnBox:rebuild():commence()
  end)
  self.clearBtnBox:setMouseButton(function(btn, down)
    if btn ~= 1 or not down then return end
    if not self.clearArmed then
      self.clearArmed = true
      self.clearBtnTxt:rebuild():text("Confirm?"):commence()
      self.clearBtnBox:rebuild():commence()
      self:setStatus("Click Confirm? again within 3s to clear all notifications", 3000)
      if self.clearTimer then pcall(function() self.clearTimer:cancel() end) end
      self.clearTimer = self.ctx.backend:addTimer(3000, function()
        self.clearTimer = nil
        self:resetClearArm()
      end)
    else
      self:resetClearArm()
      notifications.clearAll()
      self:setStatus("Cleared all notifications")
    end
  end)
  header.right:addChild(self.clearBtnBox)

  local closeBtn = Modal.button(ht, "X", {
    width = 30,
    height = 30,
    hover = T.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Filter bar
  local filterRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, FILTER_H))
    :commence()
  m.body:addChild(filterRow)

  self.tabAll = self:makeTabButton("All (0)", 94, function() self:setTab("all") end)
  self.tabUrgent = self:makeTabButton("Urgent (0)", 106, function() self:setTab("urgent") end)
  self.tabActions = self:makeTabButton("Actions (0)", 114, function() self:setTab("actions") end)
  filterRow:addChild(self.tabAll.box)
  filterRow:addChild(self.tabUrgent.box)
  filterRow:addChild(self.tabActions.box)

  -- 3. Native scrollable list
  self.listView = Modal.scrollList(ht, m.body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

  -- 4. Footer: status hint
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(footer.el)

  self.statusText = Modal.text(ht, DEFAULT_HINT, { color = T.muted })
  footer.left:addChild(self.statusText)

  m:open()
  self:syncUI(true)
  self.unsub = notifications.subscribe(function()
    if self:isOpen() then self:syncUI(false) end
  end)
  pcall(function() self.searchBox:focus(true) end)
end

function NotificationPanel:cleanup()
  if self.unsub then
    self.unsub()
    self.unsub = nil
  end
  self.statusGen = (self.statusGen or 0) + 1
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  if self.clearTimer then
    pcall(function() self.clearTimer:cancel() end)
    self.clearTimer = nil
  end
  self.clearArmed = false
  self.listView = nil
  self.modal = nil
end

function NotificationPanel:close()
  if self.modal then
    local m = self.modal
    self:cleanup()
    m:close()
  end
end

return NotificationPanel
