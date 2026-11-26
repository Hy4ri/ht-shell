-- Prayer times modal panel: next prayer countdown and full daily list.
-- Built on lib/modal.lua with fixed-slot layout (no dynamic child churn).
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local prayers = require("lib.prayers")

local PrayersPanel = {}
PrayersPanel.__index = PrayersPanel

local WIN_W     = 420
local WIN_H     = 396
local PAD       = 16
local GAP       = 10
local INNER_W   = WIN_W - PAD * 2

local HDR_H     = 34
local NEXT_H    = 64
local ROW_COUNT = 6
local ROW_H     = 32
local ROW_GAP   = 4
local LIST_H    = ROW_COUNT * ROW_H + (ROW_COUNT - 1) * ROW_GAP
local FOOTER_H  = 20

local KEY_R_LO  = 0x0072
local KEY_R_HI  = 0x0052

function PrayersPanel.new(app)
  return setmetatable({
    app = app,
    modal = nil,
    unsub = nil,
    rows = {},
  }, PrayersPanel)
end

function PrayersPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function PrayersPanel:toggle(output)
  if self:isOpen() then self:close() else self:open(output) end
end

local function setText(el, str)
  if el then el:rebuild():text(str or ""):commence() end
end

function PrayersPanel:update(st)
  if not self:isOpen() then return end

  local title = (st.city and st.country and st.city ~= "" and st.country ~= "")
    and string.format("%s, %s", st.city, st.country)
    or (st.city or "Prayers")
  setText(self.titleText, title)
  setText(self.refreshBtnTxt, st.loading and "..." or "Refresh")

  -- Next prayer summary card
  if st.ready and st.next_prayer then
    local np = st.next_prayer
    local label = np.tomorrow and ("Next: " .. np.name .. " (tomorrow)") or ("Next: " .. np.name)
    setText(self.nextTitleTxt, label)
    setText(self.nextLeftTxt, prayers.formatRemaining(np.remaining_sec))

    local dateParts = {}
    if st.date_readable and st.date_readable ~= "" then dateParts[#dateParts + 1] = st.date_readable end
    if st.hijri and st.hijri ~= "" then dateParts[#dateParts + 1] = st.hijri end
    setText(self.dateSubTxt, table.concat(dateParts, "  |  "))
  elseif st.loading then
    setText(self.nextTitleTxt, "Fetching prayer times...")
    setText(self.nextLeftTxt, "")
    setText(self.dateSubTxt, "Contacting Aladhan API")
  else
    setText(self.nextTitleTxt, "Prayer times unavailable")
    setText(self.nextLeftTxt, "")
    setText(self.dateSubTxt, st.error or "No data")
  end

  -- Daily prayer list (fixed 6 rows)
  local list = st.prayers or {}
  for i = 1, ROW_COUNT do
    local row = self.rows[i]
    local p = list[i]
    if p then
      row.active = true
      row.isNext = p.is_next == true
      row.passed = p.passed == true
      setText(row.nameTxt, p.name or "")
      setText(row.tagTxt, p.is_next and "Next" or "")
      setText(row.timeTxt, prayers.formatClock(p.time, st.format_24h))
    else
      row.active = false
      row.isNext = false
      row.passed = false
      setText(row.nameTxt, "")
      setText(row.tagTxt, "")
      setText(row.timeTxt, "")
    end
    row.box:rebuild():commence()
    row.nameTxt:rebuild():commence()
    row.timeTxt:rebuild():commence()
  end

  -- Footer status
  if st.loading then
    setText(self.statusText, "Updating...")
  elseif st.error and st.stale then
    setText(self.statusText, "Stale: " .. st.error)
  elseif st.error then
    setText(self.statusText, st.error)
  elseif st.updated_at then
    setText(self.statusText, "Updated " .. prayers.formatUpdatedAgo(st.updated_at))
  else
    setText(self.statusText, "Aladhan")
  end
end

function PrayersPanel:open(output)
  if self:isOpen() then return end
  local ht = self.app.ctx.ht

  self.rows = {}

  local m = Modal.new(self.app.ctx, {
    output = output,
    title = "ht-prayers",
    namespace = "ht-prayers",
    width = WIN_W,
    height = WIN_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if ev.xkbKeysym == KEY_R_LO or ev.xkbKeysym == KEY_R_HI then
        prayers.refresh(true)
      end
    end,
    on_close = function()
      if self.unsub then self.unsub(); self.unsub = nil end
      self.modal = nil
      self.rows = {}
    end,
  })
  self.modal = m

  -- 1. Header
  local hdr = Modal.splitRow(ht, HDR_H, 8)
  m.body:addChild(hdr.el)

  self.titleText = Modal.text(ht, "Prayers", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
    clamp = ht.vec2(INNER_W - 118, HDR_H),
  })
  hdr.left:addChild(self.titleText)

  local refreshBtn, refreshTxt = Modal.button(ht, "Refresh", {
    width = 68,
    height = 28,
    onClick = function() prayers.refresh(true) end,
  })
  self.refreshBtnTxt = refreshTxt
  hdr.right:addChild(refreshBtn)

  local closeBtn = Modal.button(ht, "X", {
    width = 28,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)

  -- 2. Next prayer summary card
  local tileBg = util.hex(ht, colors.tile)
  local tileBgEmpty = util.hex(ht, colors.transparent)
  local tileBorder = util.hex(ht, colors.border_subtle)
  local tileBorderEmpty = util.hex(ht, colors.transparent)
  local accentBorder = util.hex(ht, colors.accent_bright)

  local nextCard = ht.RectangleBuilder.begin()
    :color(function() return tileBg end)
    :borderColor(function() return tileBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, NEXT_H))
    :commence()

  local nextCol = ht.ColumnLayoutBuilder.begin()
    :gap(4)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  nextCol:setMargin(10)
  nextCard:addChild(nextCol)

  local nextTop = Modal.splitRow(ht, 24, 8)
  nextCol:addChild(nextTop.el)

  self.nextTitleTxt = Modal.text(ht, "Fetching prayer times...", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
    clamp = ht.vec2(INNER_W - 104, 24),
  })
  nextTop.left:addChild(self.nextTitleTxt)

  self.nextLeftTxt = Modal.text(ht, "", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  })
  nextTop.right:addChild(self.nextLeftTxt)

  self.dateSubTxt = Modal.text(ht, "", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 20, 18),
    vcenter = false,
  })
  nextCol:addChild(self.dateSubTxt)

  m.body:addChild(nextCard)

  -- 3. Full daily list
  local listCol = ht.ColumnLayoutBuilder.begin()
    :gap(ROW_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, LIST_H))
    :commence()
  m.body:addChild(listCol)

  local colStrong = util.hex(ht, colors.fg_strong)
  local colSoft   = util.hex(ht, colors.fg_soft)
  local colMuted  = util.hex(ht, colors.fg_muted)

  for i = 1, ROW_COUNT do
    local row = { active = false, isNext = false, passed = false }
    local box = ht.RectangleBuilder.begin()
      :color(function() return row.active and tileBg or tileBgEmpty end)
      :borderColor(function()
        if not row.active then return tileBorderEmpty end
        return row.isNext and accentBorder or tileBorder
      end)
      :borderThickness(1)
      :rounding(5)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, ROW_H))
      :commence()

    local split = Modal.splitRow(ht, ROW_H, 10)
    split.el:setMargin(10)
    box:addChild(split.el)

    row.nameTxt = ht.TextBuilder.begin()
      :text("")
      :color(function()
        if row.isNext then return colStrong end
        return row.passed and colMuted or colSoft
      end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    row.nameTxt:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    split.left:addChild(row.nameTxt)

    row.tagTxt = Modal.text(ht, "", { color = colors.accent_bright })
    split.right:addChild(row.tagTxt)

    row.timeTxt = ht.TextBuilder.begin()
      :text("")
      :color(function()
        if row.isNext then return colStrong end
        return row.passed and colMuted or colSoft
      end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    row.timeTxt:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    split.right:addChild(row.timeTxt)

    row.box = box
    self.rows[i] = row
    listCol:addChild(box)
  end

  -- 4. Footer
  local ftr = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(ftr.el)

  self.statusText = Modal.text(ht, "Aladhan", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 170, FOOTER_H),
  })
  ftr.left:addChild(self.statusText)

  ftr.right:addChild(Modal.text(ht, "R: refresh  Esc: close", {
    color = colors.fg_muted,
  }))

  m:open()
  self.unsub = prayers.subscribe(function(st) self:update(st) end)
end

function PrayersPanel:close()
  if self.modal then self.modal:close() end
end

return PrayersPanel
