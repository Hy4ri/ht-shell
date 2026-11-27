-- Night Light modal panel for ht-shell:
--   - Instant On/Off toggle with CTM status & RGB multiplier readout
--   - Manual temperature controls (-500K / -100K / +100K / +500K) and quick presets
--   - Brightness / gamma controls (-10% / -5% / +5% / +10%)
--   - Auto mode: smooth dusk/dawn ramp between configurable Day and Night Kelvin levels
--     using live sunrise/sunset (Sun) or custom Dusk/Dawn times
local colors = require("colors")
local Modal = require("lib.modal")
local nightlight = require("lib.nightlight")
local util = require("lib.util")

local NightLightPanel = {}
NightLightPanel.__index = NightLightPanel

local MODAL_W = 492
local MODAL_H = 512
local PAD     = 14
local INNER_W = MODAL_W - PAD * 2

local PRESETS = {
  { label = "Candle", temp = 2000 },
  { label = "Night",  temp = 3000 },
  { label = "Warm",   temp = 3800 },
  { label = "Mild",   temp = 4800 },
}

local KEY_SPACE = 0x0020

function NightLightPanel.new(app)
  return setmetatable({
    app = app,
    modal = nil,
    unsub = nil,
    toggleActive = false,
    autoActive = false,
    sunActive = false,
  }, NightLightPanel)
end

function NightLightPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function NightLightPanel:toggle(output)
  if self:isOpen() then self:close() else self:open(output) end
end

local function makeToggleButton(ht, label, w, h, getActive, onClick)
  local norm = util.hex(ht, colors.tile)
  local hov = util.hex(ht, colors.surface_hover)
  local act = util.hex(ht, colors.accent)
  local actHov = util.hex(ht, colors.accent_bright)
  local border = util.hex(ht, colors.border)
  local fg = util.hex(ht, colors.fg_strong)
  local hovered = false

  local box = ht.RectangleBuilder.begin()
    :color(function()
      if getActive() then
        return hovered and actHov or act
      end
      return hovered and hov or norm
    end)
    :borderColor(function() return border end)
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
  box:setMouseLeave(function() hovered = false; box:rebuild():commence() end)
  box:setMouseButton(function(btn, down)
    if btn == 1 and not down then onClick() end
  end)

  return box, txt
end

function NightLightPanel:update(st)
  if not self:isOpen() then return end
  st = st or nightlight.get()

  -- Header status
  local hdr = "Off"
  if not st.available then
    hdr = "CTM unavailable"
  elseif st.blocked then
    hdr = "Blocked by another client"
  elseif st.enabled then
    hdr = string.format("%s · %dK · %d%%", nightlight.phaseLabel(), st.temp, st.gamma)
  end
  self.statusText:rebuild():text(hdr):commence()

  -- Summary lines
  local l1, l2
  if not st.available then
    l1 = "Hyprland CTM control not available"
    l2 = st.err or "Requires hyprland_ctm_control_manager_v1"
  elseif st.blocked then
    l1 = "CTM blocked by another client"
    l2 = "Stop hyprsunset or other CTM clients to control here"
  elseif st.enabled then
    l1 = string.format("%dK · %s · %d%% brightness", st.temp, nightlight.tempLabel(st.temp), st.gamma)
    l2 = string.format("CTM %.2f / %.2f / %.2f · %d output%s · %s",
      st.r, st.g, st.b, st.outputs or 0, (st.outputs == 1) and "" or "s", nightlight.phaseLabel())
  else
    l1 = string.format("Night Light Off (saved: %dK · %d%%)", st.temp, st.gamma)
    l2 = st.auto
      and string.format("Auto paused · Day %dK -> Night %dK (%s)", st.day_temp, st.night_temp, nightlight.formatWindow())
      or "Identity color matrix (6500K · 100%)"
  end
  self.sumLine1:rebuild():text(l1):commence()
  self.sumLine2:rebuild():text(l2):commence()

  -- Main toggle button
  self.toggleActive = st.enabled == true
  self.toggleTxt:rebuild():text(st.enabled and "Turn Off" or "Turn On"):commence()
  self.toggleBox:rebuild():commence()

  -- Temperature & gamma readouts
  self.tempValText:rebuild():text(string.format("%dK", st.temp)):commence()
  self.gammaValText:rebuild():text(string.format("%d%%", st.gamma)):commence()

  -- Auto mode state
  self.autoActive = st.auto == true
  self.autoTxt:rebuild():text(st.auto and "Auto: ON" or "Auto: OFF"):commence()
  self.autoBox:rebuild():commence()

  local usingSun = st.auto_source == "sun" and st.sun_dusk ~= nil and st.sun_dawn ~= nil
  self.sunActive = st.auto_source == "sun"
  local srcLabel = st.auto_source == "sun"
    and (usingSun and "Source: Sun" or "Sun (fallback)")
    or "Source: Custom"
  self.srcTxt:rebuild():text(srcLabel):commence()
  self.srcBox:rebuild():commence()

  self.dayValText:rebuild():text(string.format("%dK", st.day_temp)):commence()
  self.nightValText:rebuild():text(string.format("%dK", st.night_temp)):commence()
  self.rampValText:rebuild():text(string.format("%dm", st.transition_min)):commence()

  self.schedStartText:rebuild():text("Dusk " .. util.formatClock(st.effective_start, st.format_24h)):commence()
  self.schedStopText:rebuild():text("Dawn " .. util.formatClock(st.effective_stop, st.format_24h)):commence()
end

function NightLightPanel:open(output)
  self:close()
  local ctx = self.app.ctx
  local ht = ctx.ht

  local m = Modal.new(ctx, {
    output = output,
    title = "Night Light",
    namespace = "ht-nightlight",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = 10,
    on_key = function(ev)
      local k = ev.xkbKeysym
      if k == KEY_SPACE or k == Modal.KEY.RETURN then
        nightlight.toggle()
      elseif k == Modal.KEY.LEFT then
        nightlight.adjustTemp(-250, true)
      elseif k == Modal.KEY.RIGHT then
        nightlight.adjustTemp(250, true)
      elseif k == Modal.KEY.DOWN then
        nightlight.adjustGamma(-5, true)
      elseif k == Modal.KEY.UP then
        nightlight.adjustGamma(5, true)
      end
    end,
    on_close = function()
      if self.unsub then self.unsub(); self.unsub = nil end
      self.modal = nil
    end,
  })
  self.modal = m

  -- 1. Header (28px)
  local hdr = Modal.splitRow(ht, 28, 10)
  m.body:addChild(hdr.el)
  hdr.left:addChild(Modal.text(ht, "Night Light", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))
  self.statusText = Modal.text(ht, "", { color = colors.fg_muted })
  hdr.right:addChild(self.statusText)
  hdr.right:addChild(Modal.button(ht, "x", {
    width = 28,
    height = 24,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  }))

  -- 2. Summary & main controls card (98px)
  local cardBg = util.hex(ht, colors.surface)
  local cardBorder = util.hex(ht, colors.border_subtle)
  local sumCard = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, 98))
    :commence()

  local sumCol = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  sumCol:setMargin(10)
  sumCard:addChild(sumCol)

  self.sumLine1 = Modal.text(ht, "", {
    color = colors.fg_strong,
    clamp = ht.vec2(INNER_W - 20, 18),
    vcenter = false,
  })
  self.sumLine2 = Modal.text(ht, "", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 20, 16),
    vcenter = false,
  })
  sumCol:addChild(self.sumLine1)
  sumCol:addChild(self.sumLine2)

  local ctrlRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 28))
    :commence()
  sumCol:addChild(ctrlRow)

  self.toggleBox, self.toggleTxt = makeToggleButton(
    ht, "Turn On", 120, 28,
    function() return self.toggleActive end,
    function() nightlight.toggle() end
  )
  ctrlRow:addChild(self.toggleBox)

  ctrlRow:addChild(Modal.button(ht, "Reset", {
    width = 72,
    height = 28,
    onClick = function() nightlight.resetDefaults() end,
  }))

  m.body:addChild(sumCard)

  -- 3. Manual Temperature controls + presets (84px)
  local tempCard = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, 84))
    :commence()

  local tempCol = ht.ColumnLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  tempCol:setMargin(10)
  tempCard:addChild(tempCol)

  local tempRow = Modal.splitRow(ht, 28, 6)
  tempCol:addChild(tempRow.el)
  tempRow.left:addChild(Modal.text(ht, "Temperature", { color = colors.fg_soft }))

  tempRow.right:addChild(Modal.button(ht, "-500", {
    width = 48, height = 26,
    onClick = function() nightlight.adjustTemp(-500, true) end,
  }))
  tempRow.right:addChild(Modal.button(ht, "-100", {
    width = 48, height = 26,
    onClick = function() nightlight.adjustTemp(-100, true) end,
  }))
  self.tempValText = Modal.text(ht, "3500K", {
    color = colors.fg_strong,
    clamp = ht.vec2(56, 20),
  })
  tempRow.right:addChild(self.tempValText)
  tempRow.right:addChild(Modal.button(ht, "+100", {
    width = 48, height = 26,
    onClick = function() nightlight.adjustTemp(100, true) end,
  }))
  tempRow.right:addChild(Modal.button(ht, "+500", {
    width = 48, height = 26,
    onClick = function() nightlight.adjustTemp(500, true) end,
  }))

  local presetRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, 28))
    :commence()
  tempCol:addChild(presetRow)

  for _, p in ipairs(PRESETS) do
    presetRow:addChild(Modal.button(ht, string.format("%s (%dK)", p.label, p.temp), {
      width = 105,
      height = 26,
      onClick = function() nightlight.setTemp(p.temp, true) end,
    }))
  end

  m.body:addChild(tempCard)

  -- 4. Brightness / Gamma controls (48px)
  local gammaCard = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, 48))
    :commence()

  local gammaRow = Modal.splitRow(ht, 28, 6)
  gammaRow.el:setMargin(10)
  gammaCard:addChild(gammaRow.el)
  gammaRow.left:addChild(Modal.text(ht, "Brightness", { color = colors.fg_soft }))

  gammaRow.right:addChild(Modal.button(ht, "-10%", {
    width = 48, height = 26,
    onClick = function() nightlight.adjustGamma(-10, true) end,
  }))
  gammaRow.right:addChild(Modal.button(ht, "-5%", {
    width = 44, height = 26,
    onClick = function() nightlight.adjustGamma(-5, true) end,
  }))
  self.gammaValText = Modal.text(ht, "100%", {
    color = colors.fg_strong,
    clamp = ht.vec2(48, 20),
  })
  gammaRow.right:addChild(self.gammaValText)
  gammaRow.right:addChild(Modal.button(ht, "+5%", {
    width = 44, height = 26,
    onClick = function() nightlight.adjustGamma(5, true) end,
  }))
  gammaRow.right:addChild(Modal.button(ht, "+10%", {
    width = 48, height = 26,
    onClick = function() nightlight.adjustGamma(10, true) end,
  }))

  m.body:addChild(gammaCard)

  -- 5. Auto Mode card (150px: 20 margin + 4*26 rows + 3*8 gaps = 148px)
  local autoCard = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, 152))
    :commence()

  local autoCol = ht.ColumnLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  autoCol:setMargin(10)
  autoCard:addChild(autoCol)

  -- Row 5a: Auto toggle + Sun/Custom source toggle + Ramp duration
  local autoTop = Modal.splitRow(ht, 26, 6)
  autoCol:addChild(autoTop.el)

  self.autoBox, self.autoTxt = makeToggleButton(
    ht, "Auto: OFF", 96, 26,
    function() return self.autoActive end,
    function() nightlight.toggleAuto() end
  )
  autoTop.left:addChild(self.autoBox)

  self.srcBox, self.srcTxt = makeToggleButton(
    ht, "Source: Sun", 112, 26,
    function() return self.sunActive end,
    function() nightlight.toggleAutoSource() end
  )
  autoTop.left:addChild(self.srcBox)

  autoTop.right:addChild(Modal.text(ht, "Ramp", { color = colors.fg_muted }))
  autoTop.right:addChild(Modal.button(ht, "-", {
    width = 24, height = 24,
    onClick = function() nightlight.adjustTransitionMin(-15) end,
  }))
  self.rampValText = Modal.text(ht, "60m", {
    color = colors.fg_strong,
    clamp = ht.vec2(38, 18),
  })
  autoTop.right:addChild(self.rampValText)
  autoTop.right:addChild(Modal.button(ht, "+", {
    width = 24, height = 24,
    onClick = function() nightlight.adjustTransitionMin(15) end,
  }))

  -- Row 5b: Day level
  local dayRow = Modal.splitRow(ht, 26, 6)
  autoCol:addChild(dayRow.el)
  dayRow.left:addChild(Modal.text(ht, "Day Level", { color = colors.fg_soft }))
  dayRow.right:addChild(Modal.button(ht, "-500", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustDayTemp(-500) end,
  }))
  dayRow.right:addChild(Modal.button(ht, "-100", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustDayTemp(-100) end,
  }))
  self.dayValText = Modal.text(ht, "6500K", {
    color = colors.fg_strong,
    clamp = ht.vec2(54, 18),
  })
  dayRow.right:addChild(self.dayValText)
  dayRow.right:addChild(Modal.button(ht, "+100", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustDayTemp(100) end,
  }))
  dayRow.right:addChild(Modal.button(ht, "+500", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustDayTemp(500) end,
  }))

  -- Row 5c: Night level
  local nightRow = Modal.splitRow(ht, 26, 6)
  autoCol:addChild(nightRow.el)
  nightRow.left:addChild(Modal.text(ht, "Night Level", { color = colors.fg_soft }))
  nightRow.right:addChild(Modal.button(ht, "-500", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustNightTemp(-500) end,
  }))
  nightRow.right:addChild(Modal.button(ht, "-100", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustNightTemp(-100) end,
  }))
  self.nightValText = Modal.text(ht, "3500K", {
    color = colors.fg_strong,
    clamp = ht.vec2(54, 18),
  })
  nightRow.right:addChild(self.nightValText)
  nightRow.right:addChild(Modal.button(ht, "+100", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustNightTemp(100) end,
  }))
  nightRow.right:addChild(Modal.button(ht, "+500", {
    width = 48, height = 24,
    onClick = function() nightlight.adjustNightTemp(500) end,
  }))

  -- Row 5d: Dusk / Dawn times
  local schedBot = Modal.splitRow(ht, 26, 6)
  autoCol:addChild(schedBot.el)

  schedBot.left:addChild(Modal.button(ht, "-", {
    width = 24, height = 24,
    onClick = function() nightlight.shiftSchedule("start", -30) end,
  }))
  self.schedStartText = Modal.text(ht, "Dusk 6:30 PM", { color = colors.fg_soft })
  schedBot.left:addChild(self.schedStartText)
  schedBot.left:addChild(Modal.button(ht, "+", {
    width = 24, height = 24,
    onClick = function() nightlight.shiftSchedule("start", 30) end,
  }))

  schedBot.right:addChild(Modal.button(ht, "-", {
    width = 24, height = 24,
    onClick = function() nightlight.shiftSchedule("stop", -30) end,
  }))
  self.schedStopText = Modal.text(ht, "Dawn 6:30 AM", { color = colors.fg_soft })
  schedBot.right:addChild(self.schedStopText)
  schedBot.right:addChild(Modal.button(ht, "+", {
    width = 24, height = 24,
    onClick = function() nightlight.shiftSchedule("stop", 30) end,
  }))

  m.body:addChild(autoCard)

  -- 6. Footer (20px)
  local ftr = Modal.splitRow(ht, 20, 8)
  m.body:addChild(ftr.el)
  ftr.left:addChild(Modal.text(ht, "Space: toggle · ←/→: temp · ↑/↓: brightness", {
    color = colors.fg_muted,
  }))
  ftr.right:addChild(Modal.text(ht, "Esc: close", {
    color = colors.fg_muted,
  }))

  m:open()
  self.unsub = nightlight.subscribe(function(st) self:update(st) end)
end

function NightLightPanel:close()
  if self.modal then self.modal:close() end
end

return NightLightPanel
