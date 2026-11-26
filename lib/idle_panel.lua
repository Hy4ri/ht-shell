-- Idle State Panel: fixed-slot modal overlay built on lib/modal.lua.
-- Mutates pre-built elements in place (never calls clearChildren on a live window),
-- exposes manual Keep Awake toggle + timer presets, and lists active Hyprland & logind inhibitors.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local idle = require("lib.idle")

local IdlePanel = {}
IdlePanel.__index = IdlePanel

local ROWS = 4
local ROW_H = 44
local ROW_GAP = 6
local PAD = 16
local GAP = 10

local HEADER_H = 32
local SUMMARY_H = 106
local SEC_HDR_H = 22
local LIST_H = ROWS * ROW_H + (ROWS - 1) * ROW_GAP -- 194
local FOOTER_H = 26

local MODAL_W = 540
local INNER_W = MODAL_W - PAD * 2 -- 508
local MODAL_H = PAD * 2 + GAP * 4 + HEADER_H + SUMMARY_H + SEC_HDR_H + LIST_H + FOOTER_H -- 452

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
    page = 1,
    rows = {},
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

function IdlePanel:setPage(newPage)
  local st = idle.get()
  local items = buildInhibitorItems(st)
  local total = math.max(1, math.ceil(#items / ROWS))
  local p = math.max(1, math.min(total, newPage))
  if p ~= self.page then
    self.page = p
    self:update(st)
  end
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

  local totalPages = math.max(1, math.ceil(#items / ROWS))
  if self.page > totalPages then self.page = totalPages end
  if self.page < 1 then self.page = 1 end
  local startIdx = (self.page - 1) * ROWS

  for i = 1, ROWS do
    local row = self.rows[i]
    local item = items[startIdx + i]
    if item then
      row.active = true
      row.highlight = item.highlight == true
      local nameStr = string.format("[%s]  %s", item.tag, item.name)
      pcall(function() row.nameTxt:rebuild():text(nameStr):commence() end)
      pcall(function() row.metaTxt:rebuild():text(item.meta or ""):commence() end)
      pcall(function() row.badgeTxt:rebuild():text(item.badge or ""):commence() end)
      pcall(function() row.box:rebuild():commence() end)
    elseif i == 1 and #items == 0 then
      row.active = false
      row.highlight = false
      pcall(function() row.nameTxt:rebuild():text("No active inhibitors"):commence() end)
      pcall(function() row.metaTxt:rebuild():text("Hyprland window rules and systemd-logind locks appear here"):commence() end)
      pcall(function() row.badgeTxt:rebuild():text(""):commence() end)
      pcall(function() row.box:rebuild():commence() end)
    else
      row.active = false
      row.highlight = false
      pcall(function() row.nameTxt:rebuild():text(""):commence() end)
      pcall(function() row.metaTxt:rebuild():text(""):commence() end)
      pcall(function() row.badgeTxt:rebuild():text(""):commence() end)
      pcall(function() row.box:rebuild():commence() end)
    end
  end

  local pageStr = totalPages > 1 and string.format("Page %d / %d", self.page, totalPages) or "Esc: close"
  pcall(function() self.pageText:rebuild():text(pageStr):commence() end)
end

function IdlePanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  self.page = 1
  self.rows = {}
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
      if ev.xkbKeysym == Modal.KEY.PAGE_DOWN or ev.xkbKeysym == Modal.KEY.RIGHT then
        self:setPage(self.page + 1)
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP or ev.xkbKeysym == Modal.KEY.LEFT then
        self:setPage(self.page - 1)
      end
    end,
    on_scroll = function(_, delta)
      if delta > 0 then self:setPage(self.page + 1)
      elseif delta < 0 then self:setPage(self.page - 1) end
    end,
    on_close = function()
      if self.unsub then
        self.unsub()
        self.unsub = nil
      end
      self.modal = nil
      self.rows = {}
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

  -- 4. Fixed-slot paginated inhibitor list
  local listCol = ht.ColumnLayoutBuilder.begin()
    :gap(ROW_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, LIST_H))
    :commence()
  m.body:addChild(listCol)

  local rowBg = util.hex(ht, colors.tile)
  local rowBgEmpty = util.hex(ht, colors.transparent)
  local rowBorder = util.hex(ht, colors.border_subtle)
  local rowBorderHi = util.hex(ht, colors.accent_bright)
  local rowBorderEmpty = util.hex(ht, colors.transparent)

  for i = 1, ROWS do
    local row = { active = false, highlight = false }
    local box = ht.RectangleBuilder.begin()
      :color(function() return row.active and rowBg or rowBgEmpty end)
      :borderColor(function()
        if not row.active then return rowBorderEmpty end
        return row.highlight and rowBorderHi or rowBorder
      end)
      :borderThickness(1)
      :rounding(5)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, ROW_H))
      :commence()

    local split = Modal.splitRow(ht, ROW_H, 8)
    split.el:setMargin(8)
    box:addChild(split.el)

    local txtCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W - 96, ROW_H - 12))
      :commence()
    split.left:addChild(txtCol)

    row.nameTxt = Modal.text(ht, "", {
      color = colors.fg_strong,
      clamp = ht.vec2(INNER_W - 96, 18),
      vcenter = false,
    })
    row.metaTxt = Modal.text(ht, "", {
      color = colors.fg_muted,
      clamp = ht.vec2(INNER_W - 96, 16),
      vcenter = false,
    })
    txtCol:addChild(row.nameTxt)
    txtCol:addChild(row.metaTxt)

    row.badgeTxt = Modal.text(ht, "", {
      color = colors.fg_soft,
    })
    split.right:addChild(row.badgeTxt)

    row.box = box
    self.rows[i] = row
    listCol:addChild(box)
  end

  -- 5. Footer
  local ftr = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(ftr.el)
  ftr.left:addChild(Modal.button(ht, "< Prev", {
    width = 68,
    height = 24,
    onClick = function() self:setPage(self.page - 1) end,
  }))
  ftr.left:addChild(Modal.button(ht, "Next >", {
    width = 68,
    height = 24,
    onClick = function() self:setPage(self.page + 1) end,
  }))
  self.pageText = Modal.text(ht, "Esc: close", { color = colors.fg_muted })
  ftr.right:addChild(self.pageText)

  m:open()
  idle.refresh()
  self.unsub = idle.subscribe(function(st) self:update(st) end)
end

function IdlePanel:close()
  if self.modal then self.modal:close() end
end

return IdlePanel
