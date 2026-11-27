-- Audio & Volume modal panel for ht-shell (built on lib/modal.lua).
-- Fixed-slot layout: mutates pre-built elements in place (never calls clearChildren).
-- Controls:
--   - Output (master) volume slider (click/drag/scroll), mute toggle, quick step buttons
--   - Input (microphone) volume slider, mute toggle, step buttons
--   - Tabs for Output devices (click row to set default), Input devices, and active App streams
--   - Per-device / per-app volume (-/+) and mute controls
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local audio = require("lib.audio")

local AudioPanel = {}
AudioPanel.__index = AudioPanel

local WIN_W = 720
local PAD = 20
local GAP = 12
local INNER_W = WIN_W - PAD * 2 -- 680
local CARD_PAD = 12
local OUT_BAR_W = INNER_W - CARD_PAD * 2 -- 656
local IN_BAR_W = 460

local HDR_H = 30
local OUT_CARD_H = 108
local IN_CARD_H = 76
local TAB_H = 30
local ROW_H = 44
local ROW_GAP = 6
local ROW_W = INNER_W - 12 -- 668 (leaves 12px scrollbar gap)
local LIST_H = 270
local FOOTER_H = 28

local WIN_H = PAD * 2 + GAP * 5 + HDR_H + OUT_CARD_H + IN_CARD_H + TAB_H + LIST_H + FOOTER_H -- 642

local KEY_M_LOWER = 0x006d
local KEY_M_UPPER = 0x004d
local DEFAULT_HINT = "Up/Down: vol  |  M: mute  |  Tab: switch  |  Click device: default"

local TABS = { "output", "input", "apps" }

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
      if getActive() then
        return hovered and actHov or act
      end
      if pressed then return util.hex(ht, colors.surface_active) end
      return hovered and hov or norm
    end)
    :borderColor(function()
      return getActive() and borderAct or borderNorm
    end)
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

local function makeSlider(ht, width, getMuted, onSetRatio, onScrollStep)
  local trackBg = util.hex(ht, colors.bg_deep)
  local borderSub = util.hex(ht, colors.border_subtle)
  local fillAccent = util.hex(ht, colors.accent_bright)
  local fillMuted = util.hex(ht, colors.fg_muted)
  local tickCol = util.hex(ht, colors.border_hover)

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
    :color(function() return getMuted() and fillMuted or fillAccent end)
    :borderThickness(0)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 0, 8))
    :commence()
  fill:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  fill:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  bg:addChild(fill)

  -- 100% reference tick when max_volume > 1.0
  local maxVol = audio.maxVolume()
  if maxVol > 1.01 then
    local tickX = math.floor(width * (1.0 / maxVol) + 0.5)
    local tick = ht.RectangleBuilder.begin()
      :color(function() return tickCol end)
      :borderThickness(0)
      :rounding(0)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 1, 10))
      :commence()
    tick:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    tick:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    tick:setAbsolutePosition(ht.vec2(tickX, 0))
    bg:addChild(tick)
  end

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
        if now - lastDragMs >= 45 then
          lastDragMs = now
          applyX(lastX)
        end
      end
    end
  end)
  wrap:setMouseLeave(function()
    dragging = false
  end)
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
    fill = fill,
    width = width,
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

function AudioPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    tab = "output",
    outMuted = false,
    inMuted = false,
    rows = {},
    rowKeys = nil,
    listView = nil,
    statusTimer = nil,
    statusGen = 0,
    output = nil,
  }, AudioPanel)
end

function AudioPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function AudioPanel:toggle(output)
  if self:isOpen() then self:close() else self:show(output) end
end

function AudioPanel:setStatus(msg, ttlMs)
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

function AudioPanel:currentItems(st)
  if self.tab == "input" then
    return st.sources or {}
  elseif self.tab == "apps" then
    return st.streams or {}
  end
  return st.sinks or {}
end

local function itemKeysMatch(prevKeys, items, tab)
  if not prevKeys or prevKeys.tab ~= tab or #prevKeys ~= #items then
    return false
  end
  for i = 1, #items do
    if prevKeys[i] ~= items[i].id then return false end
  end
  return true
end

function AudioPanel:updateRow(slot, item)
  slot.item = item
  slot.tab = self.tab
  slot.isDefault = item.is_default == true
  slot.muted = item.muted == true

  local title = audio.truncate(item.name, 56)
  local metaParts = {}
  if self.tab ~= "apps" and item.is_default then
    metaParts[#metaParts + 1] = "Default"
  elseif self.tab == "apps" and item.active then
    metaParts[#metaParts + 1] = "Active"
  end
  metaParts[#metaParts + 1] = string.format("%d%%", item.percent or 0)
  if item.muted then
    metaParts[#metaParts + 1] = "MUTED"
  end

  setText(slot.titleTxt, title)
  setText(slot.metaTxt, table.concat(metaParts, " · "))
  setText(slot.muteTxt, item.muted and "Muted" or "Mute")

  pcall(function()
    slot.box:rebuild():commence()
    slot.minusBox:rebuild():commence()
    slot.plusBox:rebuild():commence()
    slot.muteBox:rebuild():commence()
    slot.titleTxt:rebuild():commence()
    slot.metaTxt:rebuild():commence()
  end)
end

function AudioPanel:syncUI(st, resetScroll)
  if not self:isOpen() then return end
  st = st or audio.get()
  local maxVol = audio.maxVolume()
  local maxPct = maxVol * 100

  -- 1. Output card
  local sink = st.sink
  self.outMuted = sink and sink.muted == true or false
  if not st.available then
    setText(self.outNameTxt, "PipeWire / wpctl unavailable")
    setText(self.outPctTxt, "--")
    self.outSlider.setRatio(0)
  elseif not sink then
    setText(self.outNameTxt, "No output device")
    setText(self.outPctTxt, "--")
    self.outSlider.setRatio(0)
  else
    setText(self.outNameTxt, "Output: " .. audio.truncate(sink.name, 60))
    setText(self.outPctTxt, sink.muted and string.format("MUTED (%d%%)", sink.percent) or string.format("%d%%", sink.percent))
    self.outSlider.setRatio((sink.percent or 0) / maxPct)
  end
  setText(self.outMuteTxt, self.outMuted and "Unmute" or "Mute")
  pcall(function()
    self.outMuteBox:rebuild():commence()
    self.outPctTxt:rebuild():commence()
  end)

  -- 2. Input card
  local src = st.source
  self.inMuted = src and src.muted == true or false
  if not st.available or not src then
    setText(self.inNameTxt, "Mic: No input device")
    setText(self.inPctTxt, "--")
    self.inSlider.setRatio(0)
  else
    setText(self.inNameTxt, "Mic: " .. audio.truncate(src.name, 62))
    setText(self.inPctTxt, src.muted and string.format("MUTED (%d%%)", src.percent) or string.format("%d%%", src.percent))
    self.inSlider.setRatio((src.percent or 0) / maxPct)
  end
  setText(self.inMuteTxt, self.inMuted and "Unmute" or "Mute")
  pcall(function()
    self.inMuteBox:rebuild():commence()
    self.inPctTxt:rebuild():commence()
  end)

  -- 3. Tab labels & highlights
  setText(self.tabBtns.output.txt, string.format("Output (%d)", #(st.sinks or {})))
  setText(self.tabBtns.input.txt, string.format("Input (%d)", #(st.sources or {})))
  setText(self.tabBtns.apps.txt, string.format("Apps (%d)", #(st.streams or {})))
  for _, name in ipairs(TABS) do
    pcall(function() self.tabBtns[name].box:rebuild():commence() end)
  end

  -- 4. Keyed scrollable list
  local items = self:currentItems(st)
  if itemKeysMatch(self.rowKeys, items, self.tab) then
    for i = 1, #items do
      self:updateRow(self.rows[i], items[i])
    end
    if resetScroll and self.listView then
      Modal.scrollTo(self.listView, 0)
    end
    return
  end

  local savedY = 0
  if not resetScroll and self.listView and self.listView.scroll then
    local cur = self.listView.scroll:getCurrentScroll()
    savedY = cur and cur.y or 0
  end

  self:rebuildList(items)
  if self.listView then
    Modal.scrollTo(self.listView, resetScroll and 0 or savedY)
  end
end

function AudioPanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  local ht = self.ctx.ht
  local step = audio.step()

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "Audio & Volume",
    namespace = "ht-audio-panel",
    width = WIN_W,
    height = WIN_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      local ks = ev and ev.xkbKeysym
      if ks == Modal.KEY.ESCAPE then
        self:close()
      elseif ks == Modal.KEY.UP or ks == Modal.KEY.RIGHT then
        audio.adjustVolume("@DEFAULT_AUDIO_SINK@", step)
      elseif ks == Modal.KEY.DOWN or ks == Modal.KEY.LEFT then
        audio.adjustVolume("@DEFAULT_AUDIO_SINK@", -step)
      elseif ks == KEY_M_LOWER or ks == KEY_M_UPPER then
        audio.toggleMute("@DEFAULT_AUDIO_SINK@")
      elseif ks == Modal.KEY.TAB then
        local idx = 1
        for i, name in ipairs(TABS) do
          if name == self.tab then idx = i; break end
        end
        self.tab = TABS[(idx % #TABS) + 1]
        self:syncUI(nil, true)
      elseif Modal.KEY.PAGE_UP and ks == Modal.KEY.PAGE_UP then
        if self.listView then Modal.scrollPage(self.listView, -1) end
      elseif Modal.KEY.PAGE_DOWN and ks == Modal.KEY.PAGE_DOWN then
        if self.listView then Modal.scrollPage(self.listView, 1) end
      end
    end,
    on_close = function()
      audio.setPanelOpen(false)
      if self.unsub then self.unsub(); self.unsub = nil end
      if self.statusTimer then
        pcall(function() self.statusTimer:cancel() end)
        self.statusTimer = nil
      end
      self.rows = {}
      self.rowKeys = nil
      self.listView = nil
      self.modal = nil
    end,
  })

  local body = self.modal.body
  local tileBg = util.hex(ht, colors.tile)
  local tileHover = util.hex(ht, colors.tile_hover)
  local tileNone = util.hex(ht, colors.transparent)
  local borderSubtle = util.hex(ht, colors.border_subtle)
  local borderNorm = util.hex(ht, colors.border)
  local borderAccent = util.hex(ht, colors.accent_bright)
  local colStrong = util.hex(ht, colors.fg_strong)
  local colSoft = util.hex(ht, colors.fg_soft)
  local colMuted = util.hex(ht, colors.fg_muted)
  local colAccent = util.hex(ht, colors.accent_bright)
  local btnNorm = util.hex(ht, colors.surface)
  local btnHov = util.hex(ht, colors.surface_hover)
  local btnAct = util.hex(ht, colors.surface_active)
  local btnAcc = util.hex(ht, colors.accent)
  local btnAccH = util.hex(ht, colors.accent_bright)

  -- 1. Header
  local hdr = Modal.splitRow(ht, HDR_H, 8)
  hdr.left:addChild(Modal.text(ht, "Audio & Volume", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3 or ht.HT_FONT_TEXT,
  }))
  local closeBtn = Modal.button(ht, "x", {
    width = 28,
    height = 26,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)
  body:addChild(hdr.el)

  -- 2. Output (Master) Card
  local outCard = ht.RectangleBuilder.begin()
    :color(function() return tileBg end)
    :borderColor(function() return borderSubtle end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, OUT_CARD_H))
    :commence()

  local outCol = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  outCol:setMargin(CARD_PAD)
  outCard:addChild(outCol)

  local outTop = Modal.splitRow(ht, 20, 8)
  self.outNameTxt = Modal.text(ht, "Output", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_SMALL,
    clamp = ht.vec2(530, 18),
  })
  outTop.left:addChild(self.outNameTxt)

  self.outPctTxt = ht.TextBuilder.begin()
    :text("0%")
    :color(function() return self.outMuted and colAccent or colStrong end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  self.outPctTxt:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  outTop.right:addChild(self.outPctTxt)
  outCol:addChild(outTop.el)

  self.outSlider = makeSlider(
    ht,
    OUT_BAR_W,
    function() return self.outMuted end,
    function(ratio)
      audio.setVolume("@DEFAULT_AUDIO_SINK@", ratio * audio.maxVolume() * 100)
    end,
    function(dir)
      audio.adjustVolume("@DEFAULT_AUDIO_SINK@", dir * step)
    end
  )
  outCol:addChild(self.outSlider.el)

  local outCtrl = Modal.splitRow(ht, 28, 6)
  self.outMuteBox, self.outMuteTxt = makeStateButton(
    ht, "Mute", 72, 26,
    function() return self.outMuted end,
    function() audio.toggleMute("@DEFAULT_AUDIO_SINK@") end
  )
  outCtrl.left:addChild(self.outMuteBox)

  local resetBtn = Modal.button(ht, "100%", {
    width = 48,
    height = 26,
    onClick = function() audio.setVolume("@DEFAULT_AUDIO_SINK@", 100) end,
  })
  outCtrl.left:addChild(resetBtn)

  local steps = {
    { label = "-10%", delta = -10 },
    { label = "-5%",  delta = -5 },
    { label = "+5%",  delta = 5 },
    { label = "+10%", delta = 10 },
  }
  for _, s in ipairs(steps) do
    local sBtn = Modal.button(ht, s.label, {
      width = 48,
      height = 26,
      onClick = function() audio.adjustVolume("@DEFAULT_AUDIO_SINK@", s.delta) end,
    })
    outCtrl.right:addChild(sBtn)
  end
  outCol:addChild(outCtrl.el)
  body:addChild(outCard)

  -- 3. Input (Microphone) Card
  local inCard = ht.RectangleBuilder.begin()
    :color(function() return tileBg end)
    :borderColor(function() return borderSubtle end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, IN_CARD_H))
    :commence()

  local inCol = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  inCol:setMargin(10)
  inCard:addChild(inCol)

  local inTop = Modal.splitRow(ht, 18, 8)
  self.inNameTxt = Modal.text(ht, "Mic", {
    color = colors.fg_soft,
    font_size = ht.HT_FONT_SMALL,
    clamp = ht.vec2(530, 18),
  })
  inTop.left:addChild(self.inNameTxt)

  self.inPctTxt = ht.TextBuilder.begin()
    :text("0%")
    :color(function() return self.inMuted and colAccent or colSoft end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  self.inPctTxt:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  inTop.right:addChild(self.inPctTxt)
  inCol:addChild(inTop.el)

  local inRow = Modal.splitRow(ht, 28, 6)
  self.inMuteBox, self.inMuteTxt = makeStateButton(
    ht, "Mute", 64, 24,
    function() return self.inMuted end,
    function() audio.toggleMute("@DEFAULT_AUDIO_SOURCE@") end
  )
  inRow.left:addChild(self.inMuteBox)

  self.inSlider = makeSlider(
    ht,
    IN_BAR_W,
    function() return self.inMuted end,
    function(ratio)
      audio.setVolume("@DEFAULT_AUDIO_SOURCE@", ratio * audio.maxVolume() * 100)
    end,
    function(dir)
      audio.adjustVolume("@DEFAULT_AUDIO_SOURCE@", dir * step)
    end
  )
  inRow.left:addChild(self.inSlider.el)

  local inMinusBtn = Modal.button(ht, "-5%", {
    width = 44,
    height = 24,
    onClick = function() audio.adjustVolume("@DEFAULT_AUDIO_SOURCE@", -5) end,
  })
  inRow.right:addChild(inMinusBtn)
  local inPlusBtn = Modal.button(ht, "+5%", {
    width = 44,
    height = 24,
    onClick = function() audio.adjustVolume("@DEFAULT_AUDIO_SOURCE@", 5) end,
  })
  inRow.right:addChild(inPlusBtn)
  inCol:addChild(inRow.el)
  body:addChild(inCard)

  -- 4. Tabs
  local tabRow = Modal.splitRow(ht, TAB_H, 8)
  self.tabBtns = {}
  local tabSpecs = {
    { key = "output", label = "Output (0)", w = 112 },
    { key = "input",  label = "Input (0)",  w = 104 },
    { key = "apps",   label = "Apps (0)",   w = 96 },
  }
  for _, ts in ipairs(tabSpecs) do
    local key = ts.key
    local box, txt = makeStateButton(
      ht, ts.label, ts.w, 28,
      function() return self.tab == key end,
      function()
        if self.tab ~= key then
          self.tab = key
          self:syncUI(nil, true)
        end
      end
    )
    self.tabBtns[key] = { box = box, txt = txt }
    tabRow.left:addChild(box)
  end
  body:addChild(tabRow.el)

  -- 5. Scrollable Device / App List
  self.listView = Modal.scrollList(ht, body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

  function self:rebuildList(items)
    local col = self.listView.column
    col:clearChildren()
    self.rows = {}

    if #items == 0 then
      self.rowKeys = { tab = self.tab }
      local emptyMsg = "No output devices found"
      if self.tab == "apps" then
        emptyMsg = "No active audio streams"
      elseif self.tab == "input" then
        emptyMsg = "No input devices found"
      end
      local emptyBox = ht.RectangleBuilder.begin()
        :color(function() return tileNone end)
        :borderThickness(0)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ROW_W, ROW_H))
        :commence()
      local emptyTxt = Modal.text(ht, emptyMsg, {
        color = colors.fg_muted,
        font_size = ht.HT_FONT_SMALL,
      })
      emptyTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      emptyTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
      emptyTxt:setAbsolutePosition(ht.vec2(10, 0))
      emptyBox:addChild(emptyTxt)
      col:addChild(emptyBox)
      return
    end

    local keys = { tab = self.tab }
    for i, item in ipairs(items) do
      keys[i] = item.id
      local slot = {
        isDefault = item.is_default == true,
        muted = item.muted == true,
        hovered = false,
        item = item,
        tab = self.tab,
      }

      slot.box = ht.RectangleBuilder.begin()
        :color(function()
          return slot.hovered and tileHover or tileBg
        end)
        :borderColor(function()
          if slot.isDefault then return borderAccent end
          return slot.hovered and borderNorm or borderSubtle
        end)
        :borderThickness(1)
        :rounding(5)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ROW_W, ROW_H))
        :commence()
      pcall(function() slot.box:animateColor(ht.Animation.Fast) end)

      slot.box:setReceivesMouse(true)
      slot.box:setMouseEnter(function()
        slot.hovered = true
        slot.box:rebuild():commence()
      end)
      slot.box:setMouseLeave(function()
        if not slot.hovered then return end
        slot.hovered = false
        slot.box:rebuild():commence()
      end)
      slot.box:setMouseButton(function(btn, down)
        if not down or btn ~= 1 or not slot.item then return end
        if slot.tab == "output" or slot.tab == "input" then
          if not slot.item.is_default then
            audio.setDefault(slot.item.id)
            self:setStatus("Default set: " .. audio.truncate(slot.item.name, 40))
          end
        end
      end)

      slot.titleTxt = ht.TextBuilder.begin()
        :text("")
        :color(function()
          return slot.isDefault and colStrong or colSoft
        end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :clampSize(ht.vec2(ROW_W - 140, 18))
        :commence()
      slot.titleTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      slot.titleTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_TOP, true)
      slot.titleTxt:setAbsolutePosition(ht.vec2(10, 5))
      slot.box:addChild(slot.titleTxt)

      slot.metaTxt = ht.TextBuilder.begin()
        :text("")
        :color(function()
          if slot.muted then return colAccent end
          return colMuted
        end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :clampSize(ht.vec2(ROW_W - 140, 16))
        :commence()
      slot.metaTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      slot.metaTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_BOTTOM, true)
      slot.metaTxt:setAbsolutePosition(ht.vec2(10, -5))
      slot.box:addChild(slot.metaTxt)

      local function makeRowBtn(w, rightOffset, label, getAccent, onPress)
        local hovered, pressed = false, false
        local b = ht.RectangleBuilder.begin()
          :color(function()
            if getAccent and getAccent() then
              return hovered and btnAccH or btnAcc
            end
            if pressed then return btnAct end
            return hovered and btnHov or btnNorm
          end)
          :borderColor(function()
            if getAccent and getAccent() then return btnAccH end
            return borderNorm
          end)
          :borderThickness(1)
          :rounding(4)
          :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, 26))
          :commence()
        pcall(function() b:animateColor(ht.Animation.Fast) end)
        b:setPositionMode(ht.HT_POSITION_ABSOLUTE)
        b:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
        b:setAbsolutePosition(ht.vec2(rightOffset, 0))

        local t = ht.TextBuilder.begin()
          :text(label)
          :color(function() return colStrong end)
          :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
          :commence()
        t:setPositionMode(ht.HT_POSITION_ABSOLUTE)
        t:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
        b:addChild(t)

        b:setReceivesMouse(true)
        b:setMouseEnter(function()
          hovered = true
          b:rebuild():commence()
        end)
        b:setMouseLeave(function()
          if not hovered and not pressed then return end
          hovered = false
          pressed = false
          b:rebuild():commence()
        end)
        b:setMouseButton(function(btn, down)
          if btn ~= 1 then return end
          pressed = down and true or false
          b:rebuild():commence()
          if down and slot.item then onPress(slot.item) end
        end)
        slot.box:addChild(b)
        return b, t
      end

      slot.minusBox, slot.minusTxt = makeRowBtn(28, -108, "-", nil, function(it)
        audio.adjustVolume(it.id, -step)
      end)
      slot.plusBox, slot.plusTxt = makeRowBtn(28, -76, "+", nil, function(it)
        audio.adjustVolume(it.id, step)
      end)
      slot.muteBox, slot.muteTxt = makeRowBtn(60, -10, "Mute", function() return slot.muted end, function(it)
        audio.toggleMute(it.id)
      end)

      col:addChild(slot.box)
      self.rows[i] = slot
      self:updateRow(slot, item)
    end
    self.rowKeys = keys
  end

  -- 6. Footer
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  self.statusText = Modal.text(ht, DEFAULT_HINT, {
    color = colors.fg_muted,
    clamp = ht.vec2(590, 18),
  })
  footer.left:addChild(self.statusText)

  local refreshBtn = Modal.button(ht, "Refresh", {
    width = 72,
    height = 24,
    onClick = function()
      audio.refresh(true)
      self:setStatus("Updated")
    end,
  })
  footer.right:addChild(refreshBtn)
  body:addChild(footer.el)

  audio.setPanelOpen(true)
  self.modal:open()
  self:syncUI()

  self.unsub = audio.subscribe(function(st)
    if not self:isOpen() then return end
    self:syncUI(st)
  end)
end

function AudioPanel:close()
  if self.modal then self.modal:close() end
end

return AudioPanel
