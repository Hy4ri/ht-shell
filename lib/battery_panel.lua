-- Battery panel: pinned live status and controls above a scrollable list.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local battery = require("lib.battery")

local BatteryPanel = {}
BatteryPanel.__index = BatteryPanel

local ROW_H = 48
local ROW_GAP = 6
local PAD = 20
local GAP = 12

local HEADER_H = 32
local SUMMARY_H = 88
local SEC_HDR_H = 22
local LIST_H = 290
local TOGGLE_H = 30
local FOOTER_H = 26

local MODAL_W = 640
local INNER_W = MODAL_W - PAD * 2 -- 600
local MODAL_H = PAD * 2 + GAP * 5 + HEADER_H + SUMMARY_H + SEC_HDR_H + LIST_H + TOGGLE_H + FOOTER_H -- 588

function BatteryPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    listView = nil,
    output = nil,
  }, BatteryPanel)
end

function BatteryPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function BatteryPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function BatteryPanel:buildDeviceRow(dev, contentW)
  local ht = self.ctx.ht
  local tileBg = util.hex(ht, colors.tile)
  local bSubtle = util.hex(ht, colors.border_subtle)
  local bLow = util.hex(ht, colors.accent_bright)
  local low = dev ~= nil and (dev.state ~= "charging" and dev.state ~= "fully_charged" and (dev.percentage or 0) <= 20)

  local box = ht.RectangleBuilder.begin()
    :color(function() return tileBg end)
    :borderColor(function() return low and bLow or bSubtle end)
    :borderThickness(1)
    :rounding(5)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, contentW, ROW_H))
    :commence()

  local leftCol = ht.ColumnLayoutBuilder.begin()
    :gap(2)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, contentW - 84, 0))
    :commence()
  leftCol:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  leftCol:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  leftCol:setMargin(10)

  local nameStr, metaStr, pctStr
  if dev then
    nameStr = string.format("[%s]  %s", battery.formatKind(dev.kind), dev.name or "Device")
    local metaParts = { battery.formatState(dev.state) }
    if battery.isFull(dev) then metaParts[#metaParts + 1] = "Full" end
    if dev.serial and dev.serial ~= "" then metaParts[#metaParts + 1] = dev.serial end
    metaStr = table.concat(metaParts, "  |  ")
    pctStr = string.format("%d%%", dev.percentage or 0)
  else
    nameStr = "No battery devices connected"
    metaStr = "Bluetooth & HID devices with battery reporting appear here automatically"
    pctStr = ""
  end

  leftCol:addChild(Modal.text(ht, nameStr, {
    color = colors.fg,
    clamp = ht.vec2(contentW - 104, 18),
    vcenter = false,
  }))
  leftCol:addChild(Modal.text(ht, metaStr, {
    color = colors.fg_muted,
    clamp = ht.vec2(contentW - 104, 16),
    vcenter = false,
  }))
  box:addChild(leftCol)

  if pctStr ~= "" then
    local pctTxt = Modal.text(ht, pctStr, {
      color = colors.fg_strong,
      vcenter = false,
    })
    pctTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    pctTxt:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    pctTxt:setMargin(12)
    box:addChild(pctTxt)
  end

  return box
end

function BatteryPanel:update(st)
  if not self:isOpen() then return end
  st = st or battery.get()

  -- Header AC/Battery badge
  local powerTxt = st.ac_online and "AC Connected" or (st.on_battery and "On Battery" or "Power")
  pcall(function() self.powerText:rebuild():text(powerTxt):commence() end)

  -- Laptop summary card
  local p = st.primary
  if p then
    local title = string.format("Laptop  %d%%  (%s)", p.percentage or 0, battery.formatState(p.state))
    if battery.isFull(p) then
      title = title .. "  [Full]"
    end
    local details = {}
    if p.model and p.model ~= "" then details[#details + 1] = p.model end
    if p.energy_rate and p.energy_rate > 0.05 then
      details[#details + 1] = string.format("%.1f W", p.energy_rate)
    end
    local dur = (p.state == "charging") and battery.formatDuration(p.time_to_full)
             or (p.state == "discharging") and battery.formatDuration(p.time_to_empty)
             or nil
    if dur then
      details[#details + 1] = (p.state == "charging" and "Full in " or "Left ") .. dur
    end
    local line2 = #details > 0 and table.concat(details, "  |  ") or "System battery"

    local meta = {}
    if p.health and p.health > 0 then
      meta[#meta + 1] = string.format("Health %.0f%%", p.health)
    end
    if p.voltage and p.voltage > 0 then
      meta[#meta + 1] = string.format("%.2f V", p.voltage)
    end
    if p.temperature and p.temperature > 0 then
      meta[#meta + 1] = string.format("%.1f C", p.temperature)
    end
    if p.charge_threshold_enabled and p.charge_end_threshold then
      local s = p.charge_start_threshold or 0
      meta[#meta + 1] = string.format("Limit %d-%d%%", s, p.charge_end_threshold)
    end
    local line3 = #meta > 0 and table.concat(meta, "  |  ") or ""

    pcall(function() self.sumLine1:rebuild():text(title):commence() end)
    pcall(function() self.sumLine2:rebuild():text(line2):commence() end)
    pcall(function() self.sumLine3:rebuild():text(line3):commence() end)
  else
    pcall(function() self.sumLine1:rebuild():text("No laptop battery detected"):commence() end)
    pcall(function() self.sumLine2:rebuild():text("Showing connected peripheral devices below"):commence() end)
    pcall(function() self.sumLine3:rebuild():text(""):commence() end)
  end

  local devs = st.devices or {}
  local devCountText = string.format("Devices (%d)", #devs)
  pcall(function() self.devHeader:rebuild():text(devCountText):commence() end)

  if self.listView then
    local savedY = self.listView.scroll:getCurrentScroll().y
    self.listView.column:clearChildren()
    local contentW = INNER_W - 12
    if #devs == 0 then
      self.listView.column:addChild(self:buildDeviceRow(nil, contentW))
    else
      for _, dev in ipairs(devs) do
        self.listView.column:addChild(self:buildDeviceRow(dev, contentW))
      end
    end
    Modal.scrollTo(self.listView, savedY)
  end

  -- Hide-when-full toggle buttons
  local hideLap = battery.effectiveHideLaptop()
  local hideDev = battery.effectiveHideDevices()
  pcall(function()
    self.hideLapTxt:rebuild():text("Hide full laptop: " .. (hideLap and "ON" or "OFF")):commence()
  end)
  pcall(function()
    self.hideDevTxt:rebuild():text("Hide full devices: " .. (hideDev and "ON" or "OFF")):commence()
  end)
end

function BatteryPanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  self.listView = nil

  local ht = self.ctx.ht
  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-battery",
    namespace = "ht-battery",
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
  hdr.left:addChild(Modal.text(ht, "Battery", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3 or ht.HT_FONT_TEXT,
  }))
  self.powerText = Modal.text(ht, "", { color = colors.fg_muted })
  hdr.left:addChild(self.powerText)

  local refreshBtn = Modal.button(ht, "Refresh", {
    width = 72,
    height = 28,
    onClick = function() battery.refresh() end,
  })
  hdr.right:addChild(refreshBtn)

  local closeBtn = Modal.button(ht, "X", {
    width = 28,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)

  -- 2. Laptop summary card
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
    :gap(4)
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
    color = colors.fg_soft,
    clamp = ht.vec2(INNER_W - 24, 18),
    vcenter = false,
  })
  self.sumLine3 = Modal.text(ht, "", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 24, 18),
    vcenter = false,
  })
  sumCol:addChild(self.sumLine1)
  sumCol:addChild(self.sumLine2)
  sumCol:addChild(self.sumLine3)
  m.body:addChild(sumCard)

  -- 3. Devices header
  local devHdrRow = Modal.splitRow(ht, SEC_HDR_H, 8)
  m.body:addChild(devHdrRow.el)
  self.devHeader = Modal.text(ht, "Devices (0)", { color = colors.fg_soft })
  devHdrRow.left:addChild(self.devHeader)

  -- 4. Native scrollable device list
  self.listView = Modal.scrollList(ht, m.body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

  -- 5. Hide-when-full options bar
  local optRow = Modal.splitRow(ht, TOGGLE_H, 8)
  m.body:addChild(optRow.el)

  local hideLapBtn, hideLapTxt = Modal.button(ht, "Hide full laptop: OFF", {
    width = 294,
    height = TOGGLE_H,
    onClick = function()
      battery.setPrefs({ hide_laptop_when_full = not battery.effectiveHideLaptop() })
    end,
  })
  self.hideLapTxt = hideLapTxt
  optRow.left:addChild(hideLapBtn)

  local hideDevBtn, hideDevTxt = Modal.button(ht, "Hide full devices: OFF", {
    width = 294,
    height = TOGGLE_H,
    onClick = function()
      battery.setPrefs({ hide_devices_when_full = not battery.effectiveHideDevices() })
    end,
  })
  self.hideDevTxt = hideDevTxt
  optRow.right:addChild(hideDevBtn)

  -- 6. Footer
  local foot = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(foot.el)
  foot.left:addChild(Modal.text(ht, "Right-click bar widget to quick-toggle hide-when-full", {
    color = colors.fg_muted,
    clamp = ht.vec2(440, 18),
  }))
  foot.right:addChild(Modal.text(ht, "Esc: close", { color = colors.fg_muted }))

  m:open()
  self.unsub = battery.subscribe(function(st)
    self:update(st)
  end)
end

function BatteryPanel:close()
  if self.modal then
    local m = self.modal
    self.modal = nil
    m:close()
  end
end

return BatteryPanel
