-- Idle panel: pinned live status and controls above a scrollable list.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local idle = require("lib.idle")

local IdlePanel = {}
IdlePanel.__index = IdlePanel

local ROW_H = 48
local ROW_GAP = 6
local PAD = 20
local GAP = 12

local HEADER_H = 32
local SUMMARY_H = 106
local SEC_HDR_H = 22
local LIST_H = 300
local FOOTER_H = 26

local MODAL_W = 640
local INNER_W = MODAL_W - PAD * 2 -- 600
local MODAL_H = PAD * 2 + GAP * 4 + HEADER_H + SUMMARY_H + SEC_HDR_H + LIST_H + FOOTER_H -- 574

local PRESETS = {
  { label = "15m", sec = 15 * 60 },
  { label = "30m", sec = 30 * 60 },
  { label = "1h",  sec = 60 * 60 },
  { label = "2h",  sec = 120 * 60 },
}

function IdlePanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    listView = nil,
    output = nil,
  }, IdlePanel)
end

function IdlePanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function IdlePanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

local function buildInhibitorItems(st)
  local items = {}
  for _, w in ipairs(st.hypr_inhibitors or {}) do
    local cls = (w.class and w.class ~= "") and w.class or "Window"
    local title = (w.title and w.title ~= "") and w.title or "Inhibiting idle"
    items[#items + 1] = {
      tag = "Window",
      name = cls,
      meta = title,
      badge = "BLOCK",
      highlight = true,
    }
  end
  for _, inh in ipairs(st.logind_inhibitors or {}) do
    local who = (inh.who and inh.who ~= "") and inh.who or "System"
    local why = (inh.why and inh.why ~= "") and inh.why or inh.what
    local badge = (inh.mode == "block") and "BLOCK" or "DELAY"
    items[#items + 1] = {
      tag = inh.what,
      name = who,
      meta = why,
      badge = badge,
      highlight = inh.blocks_idle == true,
    }
  end
  return items
end

function IdlePanel:buildInhibitorRow(item, contentW)
  local ht = self.ctx.ht
  local rowBg = util.hex(ht, colors.tile)
  local rowBorder = util.hex(ht, colors.border_subtle)
  local rowBorderHi = util.hex(ht, colors.accent_bright)
  local highlight = item and item.highlight == true

  local box = ht.RectangleBuilder.begin()
    :color(function() return rowBg end)
    :borderColor(function() return highlight and rowBorderHi or rowBorder end)
    :borderThickness(1)
    :rounding(5)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, contentW, ROW_H))
    :commence()

  local split = Modal.splitRow(ht, ROW_H, 8)
  split.el:setMargin(8)
  box:addChild(split.el)

  local txtCol = ht.ColumnLayoutBuilder.begin()
    :gap(2)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, contentW - 96, ROW_H - 12))
    :commence()
  split.left:addChild(txtCol)

  local nameStr = item and string.format("[%s]  %s", item.tag, item.name) or "No active inhibitors"
  local metaStr = item and (item.meta or "") or "Hyprland window rules and systemd-logind locks appear here"
  local badgeStr = item and (item.badge or "") or ""

  txtCol:addChild(Modal.text(ht, nameStr, {
    color = colors.fg_strong,
    clamp = ht.vec2(contentW - 96, 18),
    vcenter = false,
  }))
  txtCol:addChild(Modal.text(ht, metaStr, {
    color = colors.fg_muted,
    clamp = ht.vec2(contentW - 96, 16),
    vcenter = false,
  }))

  split.right:addChild(Modal.text(ht, badgeStr, {
    color = colors.fg_soft,
  }))

  return box
end

function IdlePanel:update(st)
  if not self:isOpen() then return end
  st = st or idle.get()

  -- Header badge
  local badge = "Idle Allowed"
  if st.manual then
    badge = "Keep Awake"
  elseif st.inhibited then
    badge = "App Inhibiting"
  end
  pcall(function() self.badgeText:rebuild():text(badge):commence() end)

  -- Summary card text
  local line1
  if st.manual then
    local rem = idle.formatRemainingLong(st.remaining_sec)
    if rem then
      line1 = string.format("Keep Awake Active  (%s remaining)", rem)
    else
      line1 = "Keep Awake Active  (indefinite)"
    end
  elseif st.inhibited then
    line1 = "Idle Inhibited  (" .. (st.reason or "active blocker") .. ")"
  else
    line1 = "Idle Allowed  (normal screen & suspend timeouts)"
  end

  local details = {}
  if st.manual then
    details[#details + 1] = "Wayland: " .. (st.wayland_active and "active" or "off")
    details[#details + 1] = "logind: " .. (st.logind_active and "active" or "off")
  else
    details[#details + 1] = string.format("Hyprland windows: %d", #(st.hypr_inhibitors or {}))
    details[#details + 1] = string.format("logind locks: %d", #(st.logind_inhibitors or {}))
  end
  local line2 = table.concat(details, "  |  ")

  pcall(function() self.sumLine1:rebuild():text(line1):commence() end)
  pcall(function() self.sumLine2:rebuild():text(line2):commence() end)

  -- Toggle button text & active state
  self.toggleActive = st.manual == true
  pcall(function()
    self.toggleTxt:rebuild():text(st.manual and "Allow Idle" or "Keep Awake"):commence()
    self.toggleBox:rebuild():commence()
  end)

  -- Inhibitors list
  local items = buildInhibitorItems(st)
  pcall(function()
    self.secHeader:rebuild():text(string.format("Active Inhibitors (%d)", #items)):commence()
  end)

  if self.listView then
    local savedY = self.listView.scroll:getCurrentScroll().y
    self.listView.column:clearChildren()
    local contentW = INNER_W - 12
    if #items == 0 then
      self.listView.column:addChild(self:buildInhibitorRow(nil, contentW))
    else
      for _, item in ipairs(items) do
        self.listView.column:addChild(self:buildInhibitorRow(item, contentW))
      end
    end
    Modal.scrollTo(self.listView, savedY)
  end
end

function IdlePanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  self.listView = nil
  self.toggleActive = false

  local ht = self.ctx.ht
  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-idle",
    namespace = "ht-idle",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if ev.xkbKeysym == Modal.KEY.PAGE_DOWN and self.listView then
        Modal.scrollPage(self.listView, 1)
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP and self.listView then
        Modal.scrollPage(self.listView, -1)
      end
    end,
    on_close = function()
      if self.unsub then
        self.unsub()
        self.unsub = nil
      end
      self.modal = nil
      self.listView = nil
    end,
  })
  self.modal = m

  -- 1. Header
  local hdr = Modal.splitRow(ht, HEADER_H, 8)
  m.body:addChild(hdr.el)
  hdr.left:addChild(Modal.text(ht, "Idle State", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3 or ht.HT_FONT_TEXT,
  }))
  self.badgeText = Modal.text(ht, "", { color = colors.fg_muted })
  hdr.left:addChild(self.badgeText)

  local refreshBtn = Modal.button(ht, "Refresh", {
    width = 72,
    height = 28,
    onClick = function() idle.refresh() end,
  })
  hdr.right:addChild(refreshBtn)

  local closeBtn = Modal.button(ht, "X", {
    width = 28,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)

  -- 2. Summary & Controls card
  local sumBg = util.hex(ht, colors.surface)
  local sumBorder = util.hex(ht, colors.border_subtle)
  local sumCard = ht.RectangleBuilder.begin()
    :color(function() return sumBg end)
    :borderColor(function() return sumBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, SUMMARY_H))
    :commence()
  local sumCol = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  sumCol:setMargin(12)
  sumCard:addChild(sumCol)

  self.sumLine1 = Modal.text(ht, "", {
    color = colors.fg_strong,
    clamp = ht.vec2(INNER_W - 24, 20),
    vcenter = false,
  })
  self.sumLine2 = Modal.text(ht, "", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 24, 18),
    vcenter = false,
  })
  sumCol:addChild(self.sumLine1)
  sumCol:addChild(self.sumLine2)

  -- Controls row: [Keep Awake / Allow Idle]  [15m] [30m] [1h] [2h]
  local ctrlRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 30))
    :commence()
  sumCol:addChild(ctrlRow)

  local togNorm = util.hex(ht, colors.tile)
  local togHov = util.hex(ht, colors.surface_hover)
  local togAct = util.hex(ht, colors.accent)
  local togActHov = util.hex(ht, colors.accent_bright)
  local togBorder = util.hex(ht, colors.border)
  local togFg = util.hex(ht, colors.fg_strong)
  local togHover = false

  local toggleBox = ht.RectangleBuilder.begin()
    :color(function()
      if self.toggleActive then
        return togHover and togActHov or togAct
      end
      return togHover and togHov or togNorm
    end)
    :borderColor(function() return togBorder end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 128, 30))
    :commence()
  pcall(function() toggleBox:animateColor(ht.Animation.Fast) end)
  local toggleTxt = ht.TextBuilder.begin()
    :text("Keep Awake")
    :color(function() return togFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  toggleTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  toggleTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  toggleBox:addChild(toggleTxt)
  toggleBox:setReceivesMouse(true)
  toggleBox:setMouseEnter(function() togHover = true; toggleBox:rebuild():commence() end)
  toggleBox:setMouseLeave(function() togHover = false; toggleBox:rebuild():commence() end)
  toggleBox:setMouseButton(function(btn, down)
    if btn == 1 and not down then idle.toggle() end
  end)
  self.toggleBox = toggleBox
  self.toggleTxt = toggleTxt
  ctrlRow:addChild(toggleBox)

  for _, preset in ipairs(PRESETS) do
    local btn = Modal.button(ht, preset.label, {
      width = 56,
      height = 30,
      onClick = function() idle.setManual(true, preset.sec) end,
    })
    ctrlRow:addChild(btn)
  end

  m.body:addChild(sumCard)

  -- 3. Section header
  self.secHeader = Modal.text(ht, "Active Inhibitors (0)", {
    color = colors.fg_soft,
    clamp = ht.vec2(INNER_W, SEC_HDR_H),
  })
  m.body:addChild(self.secHeader)

  -- 4. Native scrollable inhibitor list
  self.listView = Modal.scrollList(ht, m.body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

  -- 5. Footer
  local ftr = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(ftr.el)
  ftr.left:addChild(Modal.text(ht, "Scroll / PgUp / PgDn: scroll  |  Esc: close", { color = colors.fg_muted }))
  ftr.right:addChild(Modal.text(ht, "Esc: close", { color = colors.fg_muted }))

  m:open()
  idle.refresh()
  self.unsub = idle.subscribe(function(st) self:update(st) end)
end

function IdlePanel:close()
  if self.modal then self.modal:close() end
end

return IdlePanel
