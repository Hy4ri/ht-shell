-- Brightness modal panel for ht-shell.
-- Features:
--   - Per-display cards (built-in backlight + external DDC/CI monitors)
--   - Draggable + scrollable slider, -/+ step buttons, and quick preset chips (25/50/75/100%)
--   - All-displays quick presets when multiple monitors are detected
--   - Optional keyboard backlight level switcher (when sysfs kbd_backlight exists)
--   - Keyboard controls: Left/Right or Up/Down adjust selected display, Tab cycles display, R rescans
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local brightness = require("lib.brightness")

local BrightnessPanel = {}
BrightnessPanel.__index = BrightnessPanel

local WIN_W = 620
local PAD = 20
local GAP = 12
local INNER_W = WIN_W - PAD * 2 -- 580
local CARD_PAD = 12
local SLIDER_W = INNER_W - CARD_PAD * 2 - 12 -- 544 (accounts for scroll gutter)

local HDR_H = 30
local SYNC_H = 36
local CARD_H = 112
local KBD_H = 44
local FOOTER_H = 26

local KEY_R_LOWER = 0x0072
local KEY_R_UPPER = 0x0052
local PRESETS = { 25, 50, 75, 100 }
local DEFAULT_HINT = "Left/Right: brightness  |  Tab: display  |  R: rescan  |  Esc: close"

local function setText(el, str)
  if el then el:rebuild():text(str or ""):commence() end
end

local function makeStateButton(ht, label, w, h, getActive, onClick)
  local norm = util.hex(ht, colors.surface)
  local hov = util.hex(ht, colors.surface_hover)
  local act = util.hex(ht, colors.accent)
  local actHov = util.hex(ht, colors.accent_bright)
  local borderNorm = util.hex(ht, colors.border)
  local borderAct = util.hex(ht, colors.accent_bright)
  local fg = util.hex(ht, colors.fg_strong)
  local hovered, pressed = false, false

  local box = ht.RectangleBuilder.begin()
    :color(function()
      if getActive() then return hovered and actHov or act end
      if pressed then return util.hex(ht, colors.surface_active) end
      return hovered and hov or norm
    end)
    :borderColor(function() return getActive() and borderAct or borderNorm end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()
  pcall(function() box:animateColor(ht.Animation.Fast) end)

  local txt = ht.TextBuilder.begin()
    :text(label)
    :color(function() return fg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  txt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  box:addChild(txt)

  box:setReceivesMouse(true)
  box:setMouseEnter(function() hovered = true; box:rebuild():commence() end)
  box:setMouseLeave(function() hovered = false; pressed = false; box:rebuild():commence() end)
  box:setMouseButton(function(btn, down)
    if btn ~= 1 then return end
    pressed = down and true or false
    box:rebuild():commence()
    if down and onClick then onClick() end
  end)

  return box, txt
end

local function makeSlider(ht, width, onSetRatio, onScrollStep)
  local trackBg = util.hex(ht, colors.bg_deep)
  local borderSub = util.hex(ht, colors.border_subtle)
  local fillAccent = util.hex(ht, colors.accent_bright)

  local wrap = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, 18))
    :commence()
  wrap:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

  local bg = ht.RectangleBuilder.begin()
    :color(function() return trackBg end)
    :borderColor(function() return borderSub end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, 8))
    :commence()
  bg:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  bg:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)

  local fill = ht.RectangleBuilder.begin()
    :color(function() return fillAccent end)
    :borderThickness(0)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 0, 8))
    :commence()
  fill:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  fill:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  bg:addChild(fill)
  wrap:addChild(bg)

  local lastX = 0
  local dragging = false
  local lastDragMs = 0

  local function applyX(x)
    local ratio = math.max(0, math.min(1, x / width))
    onSetRatio(ratio)
  end

  wrap:setReceivesMouse(true)
  wrap:setMouseMove(function(pos)
    if pos and pos.x then
      lastX = pos.x
      if dragging then
        local now = util.monoMs()
        if now - lastDragMs >= 35 then
          lastDragMs = now
          applyX(lastX)
        end
      end
    end
  end)
  wrap:setMouseLeave(function() dragging = false end)
  wrap:setMouseButton(function(btn, down)
    if btn ~= 1 then return end
    dragging = down and true or false
    if down then
      lastDragMs = util.monoMs()
      applyX(lastX)
    end
  end)
  if onScrollStep then
    wrap:setMouseAxis(function(axis, delta)
      if axis == 0 and delta ~= 0 then
        onScrollStep(delta < 0 and 1 or -1)
      end
    end)
  end

  return {
    el = wrap,
    setRatio = function(r)
      local clamped = math.max(0, math.min(1, r or 0))
      local fw = math.floor(width * clamped + 0.5)
      pcall(function()
        fill:rebuild()
          :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, fw, 8))
          :commence()
      end)
    end,
  }
end

function BrightnessPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    output = nil,
    selectedIdx = 1,
    cards = {},
    cardIds = nil,
    kbdButtons = {},
    kbdMax = nil,
    statusTimer = nil,
    statusGen = 0,
  }, BrightnessPanel)
end

function BrightnessPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function BrightnessPanel:toggle(output)
  if self:isOpen() then self:close() else self:show(output) end
end

function BrightnessPanel:setStatus(msg, ttlMs)
  self.statusGen = (self.statusGen or 0) + 1
  local gen = self.statusGen
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  if self:isOpen() then
    pcall(setText, self.statusText, msg or DEFAULT_HINT)
  end
  if msg and self:isOpen() then
    self.statusTimer = self.ctx.backend:addTimer(ttlMs or 2500, function()
      self.statusTimer = nil
      if self.statusGen == gen and self:isOpen() then
        pcall(setText, self.statusText, DEFAULT_HINT)
      end
    end)
  end
end

local function displayIdsMatch(prev, displays)
  if not prev or #prev ~= #displays then return false end
  for i = 1, #displays do
    if prev[i] ~= displays[i].id then return false end
  end
  return true
end

function BrightnessPanel:buildCard(idx, disp)
  local ht = self.ctx.ht
  local cardBg = util.hex(ht, colors.tile)
  local borderNorm = util.hex(ht, colors.border)
  local borderSel = util.hex(ht, colors.accent_bright)
  local cardW = INNER_W - 12

  local card = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return self.selectedIdx == idx and borderSel or borderNorm end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, cardW, CARD_H))
    :commence()

  local inner = ht.ColumnLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, cardW - CARD_PAD * 2, CARD_H - CARD_PAD * 2))
    :commence()
  inner:setMargin(CARD_PAD)

  -- Top row: display name + badge on left, percentage on right
  local topRow = Modal.splitRow(ht, 22, 8)
  local nameTxt = Modal.text(ht, disp.name, { color = colors.fg_strong })
  local badgeTxt = Modal.text(ht, disp.kind == "ddc" and "DDC/CI" or "Backlight", { color = colors.fg_muted })
  local pctTxt = Modal.text(ht, string.format("%d%%", disp.percent or 0), { color = colors.accent_bright })
  topRow.left:addChild(nameTxt)
  topRow.left:addChild(badgeTxt)
  topRow.right:addChild(pctTxt)
  inner:addChild(topRow.el)

  -- Middle row: slider
  local slot = {
    idx = idx,
    id = disp.id,
    card = card,
    nameTxt = nameTxt,
    pctTxt = pctTxt,
    presetBtns = {},
  }

  slot.slider = makeSlider(ht, SLIDER_W, function(ratio)
    self.selectedIdx = idx
    brightness.setPercent(slot.id, math.floor(ratio * 100 + 0.5))
  end, function(dir)
    self.selectedIdx = idx
    brightness.adjust(slot.id, dir * brightness.step())
  end)
  inner:addChild(slot.slider.el)

  -- Bottom row: quick presets on left, - / + step buttons on right
  local ctrlRow = Modal.splitRow(ht, 26, 6)
  for _, pct in ipairs(PRESETS) do
    local pBtn = makeStateButton(ht, string.format("%d%%", pct), 48, 24, function()
      local d = brightness.find(slot.id)
      return d ~= nil and math.abs((d.percent or 0) - pct) <= 1
    end, function()
      self.selectedIdx = idx
      brightness.setPercent(slot.id, pct)
    end)
    ctrlRow.left:addChild(pBtn)
    slot.presetBtns[#slot.presetBtns + 1] = pBtn
  end

  local minusBtn = Modal.button(ht, "-", {
    width = 30, height = 24,
    onClick = function()
      self.selectedIdx = idx
      brightness.adjust(slot.id, -brightness.step())
    end,
  })
  local plusBtn = Modal.button(ht, "+", {
    width = 30, height = 24,
    onClick = function()
      self.selectedIdx = idx
      brightness.adjust(slot.id, brightness.step())
    end,
  })
  ctrlRow.right:addChild(minusBtn)
  ctrlRow.right:addChild(plusBtn)
  inner:addChild(ctrlRow.el)

  card:addChild(inner)
  return slot
end

function BrightnessPanel:rebuildDisplays(st)
  if not self.listView then return end
  local ht = self.ctx.ht
  self.listView.column:clearChildren()
  self.cards = {}
  self.cardIds = {}

  local displays = st.displays or {}
  if #displays == 0 then
    local msg = st.scanning and "Scanning displays..." or "No controllable displays detected"
    local empty = Modal.text(ht, msg, { color = colors.fg_muted })
    self.listView.column:addChild(empty)
    return
  end

  if self.selectedIdx > #displays then self.selectedIdx = 1 end
  for i, d in ipairs(displays) do
    local slot = self:buildCard(i, d)
    self.cards[i] = slot
    self.cardIds[i] = d.id
    self.listView.column:addChild(slot.card)
  end
end

function BrightnessPanel:syncUI(st)
  if not self:isOpen() then return end
  st = st or brightness.get()

  local displays = st.displays or {}
  if not displayIdsMatch(self.cardIds, displays) then
    self:rebuildDisplays(st)
  end

  for i, d in ipairs(displays) do
    local slot = self.cards[i]
    if slot then
      setText(slot.nameTxt, d.name)
      setText(slot.pctTxt, string.format("%d%%", d.percent or 0))
      slot.slider.setRatio((d.percent or 0) / 100)
      pcall(function() slot.card:rebuild():commence() end)
      for _, b in ipairs(slot.presetBtns) do
        pcall(function() b:rebuild():commence() end)
      end
    end
  end

  if self.kbdButtons then
    for _, b in ipairs(self.kbdButtons) do
      pcall(function() b:rebuild():commence() end)
    end
  end
end

function BrightnessPanel:show(output)
  if self:isOpen() then return end
  self.output = output
  local ht = self.ctx.ht
  local st = brightness.get()
  local displays = st.displays or {}
  local hasMulti = #displays > 1
  local hasKbd = st.keyboard ~= nil

  -- Pre-select the output this modal opened on, if it matches a display.
  self.selectedIdx = 1
  local port = output and output:port()
  if port then
    for i, d in ipairs(displays) do
      if d.connector == port then
        self.selectedIdx = i
        break
      end
    end
  end

  local visibleCards = math.max(1, math.min(3, #displays))
  local listH = visibleCards * CARD_H + math.max(0, visibleCards - 1) * GAP
  local winH = PAD * 2 + HDR_H + listH + FOOTER_H + GAP * 2
    + (hasMulti and (SYNC_H + GAP) or 0)
    + (hasKbd and (KBD_H + GAP) or 0)

  local modal = Modal.new(self.ctx, {
    output = output,
    title = "Brightness",
    namespace = "ht-brightness",
    width = WIN_W,
    height = winH,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if not ev or not ev.down then return end
      local k = ev.keysym
      local curSt = brightness.get()
      local list = curSt.displays or {}
      local sel = list[self.selectedIdx] or curSt.primary

      if k == Modal.KEY.TAB and #list > 1 then
        self.selectedIdx = (self.selectedIdx % #list) + 1
        self:syncUI(curSt)
      elseif (k == Modal.KEY.RIGHT or k == Modal.KEY.UP) and sel then
        brightness.adjust(sel, brightness.step())
      elseif (k == Modal.KEY.LEFT or k == Modal.KEY.DOWN) and sel then
        brightness.adjust(sel, -brightness.step())
      elseif k == KEY_R_LOWER or k == KEY_R_UPPER then
        self:setStatus("Rescanning displays...", 2000)
        brightness.rescan(true)
      end
    end,
    on_close = function()
      self:cleanup()
    end,
  })
  self.modal = modal

  -- Header
  local hdr = Modal.splitRow(ht, HDR_H, 8)
  hdr.left:addChild(Modal.text(ht, "Brightness", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))
  local rescanBtn = Modal.button(ht, "Rescan", {
    width = 68, height = 26,
    onClick = function()
      self:setStatus("Rescanning displays...", 2000)
      brightness.rescan(true)
    end,
  })
  local closeBtn = Modal.button(ht, "Close", {
    width = 58, height = 26,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(rescanBtn)
  hdr.right:addChild(closeBtn)
  modal.body:addChild(hdr.el)

  -- All-displays quick sync bar when >1 display is present
  if hasMulti then
    local syncRow = Modal.splitRow(ht, SYNC_H, 6)
    syncRow.left:addChild(Modal.text(ht, "All displays", { color = colors.fg_soft }))
    for _, pct in ipairs(PRESETS) do
      local syncBtn = Modal.button(ht, string.format("%d%%", pct), {
        width = 48, height = 26,
        onClick = function()
          brightness.setAllPercent(pct)
          self:setStatus(string.format("All displays set to %d%%", pct), 1500)
        end,
      })
      syncRow.right:addChild(syncBtn)
    end
    modal.body:addChild(syncRow.el)
  end

  -- Display cards list
  self.cardIds = nil
  self.listView = Modal.scrollList(ht, modal.body, {
    width = INNER_W,
    height = listH,
    gap = GAP,
  })

  -- Keyboard backlight row (if present)
  self.kbdButtons = {}
  if hasKbd then
    local kbdBg = util.hex(ht, colors.tile)
    local kbdBorder = util.hex(ht, colors.border)
    local kbdCard = ht.RectangleBuilder.begin()
      :color(function() return kbdBg end)
      :borderColor(function() return kbdBorder end)
      :borderThickness(1)
      :rounding(6)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, KBD_H))
      :commence()
    local kbdRow = Modal.splitRow(ht, KBD_H - 12, 6)
    kbdRow.el:setMargin(6)
    kbdRow.left:addChild(Modal.text(ht, "Keyboard backlight", { color = colors.fg_soft }))

    local maxLvl = st.keyboard.max or 2
    local labels = maxLvl == 2 and { [0] = "Off", [1] = "Low", [2] = "High" } or nil
    for lvl = 0, maxLvl do
      local lbl = (labels and labels[lvl]) or (lvl == 0 and "Off" or tostring(lvl))
      local btn = makeStateButton(ht, lbl, 52, 26, function()
        local k = brightness.get().keyboard
        return k ~= nil and k.current == lvl
      end, function()
        brightness.setKeyboard(lvl)
      end)
      kbdRow.right:addChild(btn)
      self.kbdButtons[#self.kbdButtons + 1] = btn
    end
    kbdCard:addChild(kbdRow.el)
    modal.body:addChild(kbdCard)
  end

  -- Footer
  self.statusText = Modal.text(ht, DEFAULT_HINT, { color = colors.fg_muted })
  modal.body:addChild(self.statusText)

  modal:open()
  brightness.setPanelOpen(true)
  self.unsub = brightness.subscribe(function(nextSt)
    self:syncUI(nextSt)
  end)
end

function BrightnessPanel:cleanup()
  if self.unsub then
    pcall(self.unsub)
    self.unsub = nil
  end
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  brightness.setPanelOpen(false)
  self.modal = nil
  self.listView = nil
  self.cards = {}
  self.cardIds = nil
  self.kbdButtons = {}
  self.statusText = nil
end

function BrightnessPanel:close()
  if self.modal then self.modal:close() end
end

return BrightnessPanel
