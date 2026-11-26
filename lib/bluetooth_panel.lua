-- Bluetooth Panel: fixed-slot modal overlay built on lib/modal.lua.
-- Mutates pre-built elements in place (never calls clearChildren on a live window),
-- uses pagination instead of ScrollArea so items never overflow the card,
-- and stays live-synced with lib/bluetooth.lua BlueZ D-Bus updates.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local bluetooth = require("lib.bluetooth")

local BluetoothPanel = {}
BluetoothPanel.__index = BluetoothPanel

local ROWS = 6
local ROW_H = 40
local ROW_GAP = 6
local PAD = 16
local GAP = 10

local HEADER_H = 32
local SUMMARY_H = 74
local TAB_H = 30
local LIST_H = ROWS * ROW_H + (ROWS - 1) * ROW_GAP -- 270
local FOOTER_H = 28

local MODAL_W = 580
local INNER_W = MODAL_W - PAD * 2 -- 548
local MODAL_H = PAD * 2 + GAP * 4 + HEADER_H + SUMMARY_H + TAB_H + LIST_H + FOOTER_H -- 506

local DEFAULT_HINT = "Scroll / PgUp / PgDn: page  |  Esc: close"

function BluetoothPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    tab = "devices", -- "devices" | "nearby"
    page = 1,
    startedDiscovery = false,
    statusMsg = nil,
    statusTimer = nil,
    statusGen = 0,
    rows = {},
    output = nil,
  }, BluetoothPanel)
end

function BluetoothPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function BluetoothPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function BluetoothPanel:setStatus(msg, ttlMs)
  self.statusGen = (self.statusGen or 0) + 1
  local gen = self.statusGen
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  self.statusMsg = msg
  if self:isOpen() and self.statusText then
    pcall(function()
      self.statusText:rebuild():text(msg or DEFAULT_HINT):commence()
    end)
  end
  if msg and self:isOpen() then
    self.statusTimer = self.ctx.backend:addTimer(ttlMs or 4000, function()
      self.statusTimer = nil
      if self.statusGen == gen and self:isOpen() then
        self.statusMsg = nil
        if self.statusText then
          pcall(function()
            self.statusText:rebuild():text(DEFAULT_HINT):commence()
          end)
        end
      end
    end)
  end
end

function BluetoothPanel:collectItems(st)
  local items = {}

  if not st.available then
    items[1] = {
      primary = "No Bluetooth adapter detected",
      meta = "BlueZ unavailable",
      active = false,
    }
    return items
  end

  if not st.powered then
    items[1] = {
      primary = "Bluetooth is turned off",
      meta = st.adapter and st.adapter.alias or "",
      active = false,
      btnLabel = "Turn On",
      btnAccent = true,
      onAction = function()
        self:setStatus("Turning Bluetooth on...")
        bluetooth.setPowered(true, function(ok, err)
          if not ok then self:setStatus("Error: " .. tostring(err))
          else self:setStatus("Bluetooth enabled") end
        end)
      end,
    }
    return items
  end

  if self.tab == "devices" then
    if #st.paired == 0 then
      items[1] = {
        primary = "No paired devices",
        meta = "Switch to Nearby or click Scan",
        active = false,
        btnLabel = st.discovering and "Scanning" or "Scan",
        btnAccent = not st.discovering,
        onAction = (not st.discovering) and function()
          self.tab = "nearby"
          self.page = 1
          self.startedDiscovery = true
          self:setStatus("Scanning for nearby devices...")
          bluetooth.setDiscovering(true, function(ok, err)
            if not ok then self:setStatus("Scan error: " .. tostring(err)) end
          end)
          self:syncUI()
        end or nil,
      }
    else
      for _, dev in ipairs(st.paired) do
        local busy = st.busy[dev.path]
        local metaParts = { dev.kind }
        if dev.battery then
          metaParts[#metaParts + 1] = string.format("%d%%", dev.battery)
        end
        if busy then
          metaParts[#metaParts + 1] = busy .. "..."
        elseif dev.connected then
          metaParts[#metaParts + 1] = "Connected"
        else
          metaParts[#metaParts + 1] = "Paired"
        end

        local item = {
          primary = (dev.connected and "* " or "") .. dev.name,
          meta = table.concat(metaParts, "  "),
          active = dev.connected,
        }

        if busy then
          item.btnLabel = "..."
        elseif dev.connected then
          item.btnLabel = "Disconnect"
          item.btnDanger = true
          item.onAction = function()
            self:setStatus("Disconnecting " .. dev.name .. "...")
            bluetooth.disconnect(dev.path, function(ok, err)
              if not ok then self:setStatus("Error: " .. tostring(err))
              else self:setStatus("Disconnected " .. dev.name) end
            end)
          end
        else
          item.btnLabel = "Connect"
          item.onAction = function()
            self:setStatus("Connecting to " .. dev.name .. "...")
            bluetooth.connect(dev.path, function(ok, err)
              if not ok then self:setStatus("Error: " .. tostring(err))
              else self:setStatus("Connected to " .. dev.name) end
            end)
          end
        end

        if not busy then
          item.secLabel = "Forget"
          item.secDanger = true
          item.onSecAction = function()
            self:setStatus("Removing " .. dev.name .. "...")
            bluetooth.remove(dev.path, function(ok, err)
              if not ok then self:setStatus("Error: " .. tostring(err))
              else self:setStatus("Removed " .. dev.name) end
            end)
          end
        end

        items[#items + 1] = item
      end
    end
  else
    -- Nearby (unpaired) devices
    if #st.discovered == 0 then
      items[1] = {
        primary = st.discovering and "Scanning for nearby devices..." or "No nearby devices found",
        meta = st.discovering and "Make device discoverable" or "Click Scan to search",
        active = false,
        btnLabel = st.discovering and "Stop" or "Scan",
        btnAccent = not st.discovering,
        onAction = function()
          if st.discovering then
            self.startedDiscovery = false
            self:setStatus("Stopping scan...")
            bluetooth.setDiscovering(false)
          else
            self.startedDiscovery = true
            self:setStatus("Scanning for nearby devices...")
            bluetooth.setDiscovering(true, function(ok, err)
              if not ok then self:setStatus("Scan error: " .. tostring(err)) end
            end)
          end
        end,
      }
    else
      for _, dev in ipairs(st.discovered) do
        local busy = st.busy[dev.path]
        local metaParts = { dev.kind }
        if dev.rssi then
          metaParts[#metaParts + 1] = string.format("%d dBm", dev.rssi)
        end
        if busy then
          metaParts[#metaParts + 1] = busy .. "..."
        end

        local item = {
          primary = dev.name,
          meta = table.concat(metaParts, "  "),
          active = false,
        }

        if busy then
          item.btnLabel = "..."
        else
          item.btnLabel = "Pair"
          item.btnAccent = true
          item.onAction = function()
            self:setStatus("Pairing " .. dev.name .. "...")
            bluetooth.pair(dev.path, function(ok, err)
              if not ok then
                self:setStatus("Pair failed: " .. tostring(err))
              elseif err then
                self:setStatus("Paired (connect: " .. tostring(err) .. ")")
              else
                self:setStatus("Paired & connected " .. dev.name)
              end
            end)
          end
        end

        items[#items + 1] = item
      end
    end
  end

  return items
end

function BluetoothPanel:goPage(p)
  local st = bluetooth.get()
  local items = self:collectItems(st)
  local pages = math.max(1, math.ceil(#items / ROWS))
  local np = math.max(1, math.min(pages, p))
  if np == self.page then return end
  self.page = np
  self:syncUI()
end

function BluetoothPanel:setTab(t)
  if self.tab == t then return end
  self.tab = t
  self.page = 1
  self:syncUI()
end

-- Update all pre-built UI elements in place (zero clearChildren).
function BluetoothPanel:syncUI()
  if not self:isOpen() then return end
  local st = bluetooth.get()

  -- 1. Header buttons
  if self.powerToggle then
    self.powerToggle.enabled = st.available
    self.powerToggle.active = st.available and st.powered
    self.powerToggle.txt:rebuild():text(st.powered and "BT: ON" or "BT: OFF"):commence()
    self.powerToggle.box:rebuild():commence()
  end

  if self.scanToggle then
    self.scanToggle.enabled = st.available and st.powered
    self.scanToggle.active = st.discovering
    self.scanToggle.txt:rebuild():text(
      self.scanToggle.enabled and (st.discovering and "Stop" or "Scan") or ""
    ):commence()
    self.scanToggle.box:rebuild():commence()
  end

  -- 2. Summary card
  if not st.available then
    self.sumLine1:rebuild():text("No Bluetooth adapter detected"):commence()
    self.sumLine2:rebuild():text("Make sure bluetoothd (BlueZ) is running"):commence()
    self.sumLine3:rebuild():text(""):commence()
  elseif not st.powered then
    local adapterLabel = st.adapter and string.format("%s (%s)", st.adapter.alias, st.adapter.address) or ""
    self.sumLine1:rebuild():text("Bluetooth Off  " .. adapterLabel):commence()
    self.sumLine2:rebuild():text(string.format("%d paired device%s saved", #st.paired, #st.paired == 1 and "" or "s")):commence()
    self.sumLine3:rebuild():text("Turn on Bluetooth to connect or scan"):commence()
  else
    local adapterLabel = st.adapter and string.format("%s (%s)", st.adapter.alias, st.adapter.address) or ""
    self.sumLine1:rebuild():text("Bluetooth On  " .. adapterLabel):commence()

    local l2
    if #st.connected == 1 then
      local d = st.connected[1]
      local batt = d.battery and string.format(" (%d%%)", d.battery) or ""
      l2 = string.format("Connected: %s%s", d.name, batt)
    elseif #st.connected > 1 then
      local names = {}
      for i = 1, math.min(2, #st.connected) do
        names[#names + 1] = st.connected[i].name
      end
      local extra = #st.connected > 2 and string.format(" +%d", #st.connected - 2) or ""
      l2 = string.format("Connected (%d): %s%s", #st.connected, table.concat(names, ", "), extra)
    else
      l2 = string.format("No devices connected  |  %d paired", #st.paired)
    end
    self.sumLine2:rebuild():text(l2):commence()

    local l3 = st.discovering
      and string.format("Scanning for nearby devices... (%d found)", #st.discovered)
      or "Click Scan to discover nearby devices"
    self.sumLine3:rebuild():text(l3):commence()
  end

  -- 3. Tab buttons
  self.tabDevices.active = (self.tab == "devices")
  self.tabDevices.txt:rebuild():text("Devices (" .. #st.paired .. ")"):commence()
  self.tabDevices.box:rebuild():commence()

  self.tabNearby.active = (self.tab == "nearby")
  self.tabNearby.txt:rebuild():text("Nearby (" .. #st.discovered .. ")"):commence()
  self.tabNearby.box:rebuild():commence()

  -- 4. Paginated rows
  local items = self:collectItems(st)
  local pages = math.max(1, math.ceil(#items / ROWS))
  if self.page > pages then self.page = pages end
  self.pageText:rebuild():text(string.format("%d / %d", self.page, pages)):commence()

  local startIdx = (self.page - 1) * ROWS
  for i = 1, ROWS do
    local slot = self.rows[i]
    local item = items[startIdx + i]
    slot.item = item
    slot.active = item ~= nil and item.active == true
    slot.btnEnabled = item ~= nil and item.btnLabel ~= nil and item.onAction ~= nil
    slot.btnAccent = item ~= nil and item.btnAccent == true
    slot.btnDanger = item ~= nil and item.btnDanger == true
    slot.btnHovered = false
    slot.btnPressed = false

    slot.secEnabled = item ~= nil and item.secLabel ~= nil and item.onSecAction ~= nil
    slot.secDanger = item ~= nil and item.secDanger == true
    slot.secHovered = false
    slot.secPressed = false

    if item then
      slot.primaryTxt:rebuild():text(item.primary or ""):commence()
      slot.metaTxt:rebuild():text(item.meta or ""):commence()
      slot.btnTxt:rebuild():text(item.btnLabel or ""):commence()
      slot.secTxt:rebuild():text(item.secLabel or ""):commence()
    else
      slot.primaryTxt:rebuild():text(""):commence()
      slot.metaTxt:rebuild():text(""):commence()
      slot.btnTxt:rebuild():text(""):commence()
      slot.secTxt:rebuild():text(""):commence()
    end
    slot.box:rebuild():commence()
    slot.btnBox:rebuild():commence()
    slot.secBox:rebuild():commence()
  end
end

-- Stateful interactive button helper whose appearance updates dynamically on rebuild().
local function makeDynButton(ht, w, h, opts)
  opts = opts or {}
  local colNorm = util.hex(ht, colors.surface)
  local colHov  = util.hex(ht, colors.surface_hover)
  local colAct  = util.hex(ht, colors.surface_active)
  local colAcc  = util.hex(ht, colors.accent)
  local colAccH = util.hex(ht, colors.accent_bright)
  local colDang = util.hex(ht, colors.danger_hover)
  local colBd   = util.hex(ht, colors.border)
  local colNone = util.hex(ht, colors.transparent)
  local colFg   = util.hex(ht, colors.fg)

  local state = {
    enabled = true,
    active = false,
    danger = false,
    hovered = false,
    pressed = false,
  }

  local box = ht.RectangleBuilder.begin()
    :color(function()
      if not state.enabled then return colNone end
      if state.pressed then return colAct end
      if state.active then return state.hovered and colAccH or colAcc end
      if state.danger and state.hovered then return colDang end
      return state.hovered and colHov or colNorm
    end)
    :borderColor(function()
      if not state.enabled then return colNone end
      return state.active and colAccH or colBd
    end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()
  pcall(function() box:animateColor(ht.Animation.Fast) end)

  local txt = ht.TextBuilder.begin()
    :text(opts.label or "")
    :color(function() return colFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  txt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  box:addChild(txt)

  box:setReceivesMouse(true)
  box:setMouseEnter(function()
    if not state.enabled then return end
    state.hovered = true
    box:rebuild():commence()
  end)
  box:setMouseLeave(function()
    if not state.hovered and not state.pressed then return end
    state.hovered = false
    state.pressed = false
    box:rebuild():commence()
  end)
  box:setMouseButton(function(btn, down)
    if btn ~= 1 or not state.enabled then return end
    state.pressed = down and true or false
    box:rebuild():commence()
    if down and opts.onClick then opts.onClick() end
  end)

  state.box = box
  state.txt = txt
  return state
end

function BluetoothPanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  self.page = 1
  self.rows = {}
  self.startedDiscovery = false

  bluetooth.refresh()

  local ht = self.ctx.ht
  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-bluetooth",
    namespace = "ht-bluetooth",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if ev.xkbKeysym == Modal.KEY.PAGE_DOWN or ev.xkbKeysym == Modal.KEY.RIGHT then
        self:goPage(self.page + 1)
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP or ev.xkbKeysym == Modal.KEY.LEFT then
        self:goPage(self.page - 1)
      end
    end,
    on_scroll = function(_, delta)
      if delta > 0 then self:goPage(self.page + 1)
      elseif delta < 0 then self:goPage(self.page - 1) end
    end,
    on_close = function()
      if self.startedDiscovery then
        self.startedDiscovery = false
        bluetooth.setDiscovering(false)
      end
      if self.statusTimer then
        pcall(function() self.statusTimer:cancel() end)
        self.statusTimer = nil
      end
      if self.unsub then
        self.unsub()
        self.unsub = nil
      end
      self.modal = nil
      self.rows = {}
    end,
  })
  self.modal = m
  local body = m.body

  -- 1. Header row
  local hdr = Modal.splitRow(ht, HEADER_H, 8)
  body:addChild(hdr.el)
  hdr.left:addChild(Modal.text(ht, "Bluetooth", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3 or ht.HT_FONT_TEXT,
  }))

  self.powerToggle = makeDynButton(ht, 76, 28, {
    label = "BT: OFF",
    onClick = function()
      local st = bluetooth.get()
      local nextOn = not st.powered
      self:setStatus(nextOn and "Turning Bluetooth on..." or "Turning Bluetooth off...")
      bluetooth.setPowered(nextOn, function(ok, err)
        if not ok then self:setStatus("Error: " .. tostring(err))
        else self:setStatus(nextOn and "Bluetooth enabled" or "Bluetooth disabled") end
      end)
    end,
  })
  hdr.right:addChild(self.powerToggle.box)

  self.scanToggle = makeDynButton(ht, 62, 28, {
    label = "Scan",
    onClick = function()
      local st = bluetooth.get()
      if st.discovering then
        self.startedDiscovery = false
        self:setStatus("Stopping scan...")
        bluetooth.setDiscovering(false)
      else
        self.tab = "nearby"
        self.page = 1
        self.startedDiscovery = true
        self:setStatus("Scanning for nearby devices...")
        bluetooth.setDiscovering(true, function(ok, err)
          if not ok then self:setStatus("Scan error: " .. tostring(err)) end
        end)
        self:syncUI()
      end
    end,
  })
  hdr.right:addChild(self.scanToggle.box)

  local closeBtn = Modal.button(ht, "X", {
    width = 28,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)

  -- 2. Summary card
  local sumBg = util.hex(ht, colors.surface)
  local sumBd = util.hex(ht, colors.border_subtle)
  local sumCard = ht.RectangleBuilder.begin()
    :color(function() return sumBg end)
    :borderColor(function() return sumBd end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, SUMMARY_H))
    :commence()

  local sumCol = ht.ColumnLayoutBuilder.begin()
    :gap(3)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  sumCol:setMargin(10)
  sumCard:addChild(sumCol)

  self.sumLine1 = Modal.text(ht, "", { color = colors.fg_strong, vcenter = false, clamp = ht.vec2(INNER_W - 24, 18) })
  self.sumLine2 = Modal.text(ht, "", { color = colors.fg_soft,   vcenter = false, clamp = ht.vec2(INNER_W - 24, 18) })
  self.sumLine3 = Modal.text(ht, "", { color = colors.fg_muted,  vcenter = false, clamp = ht.vec2(INNER_W - 24, 18) })
  sumCol:addChild(self.sumLine1)
  sumCol:addChild(self.sumLine2)
  sumCol:addChild(self.sumLine3)
  body:addChild(sumCard)

  -- 3. Tab & pagination bar
  local tabRow = Modal.splitRow(ht, TAB_H, 8)
  body:addChild(tabRow.el)

  self.tabDevices = makeDynButton(ht, 118, 28, {
    label = "Devices (0)",
    onClick = function() self:setTab("devices") end,
  })
  tabRow.left:addChild(self.tabDevices.box)

  self.tabNearby = makeDynButton(ht, 118, 28, {
    label = "Nearby (0)",
    onClick = function() self:setTab("nearby") end,
  })
  tabRow.left:addChild(self.tabNearby.box)

  local prevBtn = Modal.button(ht, "<", {
    width = 28,
    height = 26,
    onClick = function() self:goPage(self.page - 1) end,
  })
  self.pageText = Modal.text(ht, "1 / 1", { color = colors.fg_muted })
  local nextBtn = Modal.button(ht, ">", {
    width = 28,
    height = 26,
    onClick = function() self:goPage(self.page + 1) end,
  })
  tabRow.right:addChild(prevBtn)
  tabRow.right:addChild(self.pageText)
  tabRow.right:addChild(nextBtn)

  -- 4. Fixed-slot list rows
  local tileBg   = util.hex(ht, colors.tile)
  local tileNone = util.hex(ht, colors.transparent)
  local bdSubtle = util.hex(ht, colors.border_subtle)
  local bdActive = util.hex(ht, colors.accent_bright)
  local btnNorm  = util.hex(ht, colors.surface)
  local btnHov   = util.hex(ht, colors.surface_hover)
  local btnAct   = util.hex(ht, colors.surface_active)
  local btnAcc   = util.hex(ht, colors.accent)
  local btnAccH  = util.hex(ht, colors.accent_bright)
  local btnDang  = util.hex(ht, colors.danger_hover)
  local btnBd    = util.hex(ht, colors.border)
  local fgCol    = util.hex(ht, colors.fg)

  local listCol = ht.ColumnLayoutBuilder.begin()
    :gap(ROW_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, LIST_H))
    :commence()
  body:addChild(listCol)

  for i = 1, ROWS do
    local slot = {
      item = nil,
      active = false,
      btnEnabled = false,
      btnAccent = false,
      btnDanger = false,
      btnHovered = false,
      btnPressed = false,
      secEnabled = false,
      secDanger = false,
      secHovered = false,
      secPressed = false,
    }

    slot.box = ht.RectangleBuilder.begin()
      :color(function() return slot.item and tileBg or tileNone end)
      :borderColor(function()
        if not slot.item then return tileNone end
        return slot.active and bdActive or bdSubtle
      end)
      :borderThickness(1)
      :rounding(5)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, ROW_H))
      :commence()

    slot.primaryTxt = Modal.text(ht, "", {
      color = colors.fg,
      vcenter = false,
      clamp = ht.vec2(208, 18),
    })
    slot.primaryTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.primaryTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    slot.primaryTxt:setAbsolutePosition(ht.vec2(12, 0))
    slot.box:addChild(slot.primaryTxt)

    slot.metaTxt = Modal.text(ht, "", {
      color = colors.fg_muted,
      vcenter = false,
      clamp = ht.vec2(142, 18),
    })
    slot.metaTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.metaTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    slot.metaTxt:setAbsolutePosition(ht.vec2(228, 0))
    slot.box:addChild(slot.metaTxt)

    -- Secondary action button (Forget)
    slot.secBox = ht.RectangleBuilder.begin()
      :color(function()
        if not slot.secEnabled then return tileNone end
        if slot.secPressed then return btnAct end
        if slot.secDanger and slot.secHovered then return btnDang end
        return slot.secHovered and btnHov or btnNorm
      end)
      :borderColor(function()
        if not slot.secEnabled then return tileNone end
        return btnBd
      end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 58, 26))
      :commence()
    pcall(function() slot.secBox:animateColor(ht.Animation.Fast) end)
    slot.secBox:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.secBox:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    slot.secBox:setAbsolutePosition(ht.vec2(-108, 0))

    slot.secTxt = ht.TextBuilder.begin()
      :text("")
      :color(function() return fgCol end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    slot.secTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.secTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    slot.secBox:addChild(slot.secTxt)

    slot.secBox:setReceivesMouse(true)
    slot.secBox:setMouseEnter(function()
      if not slot.secEnabled then return end
      slot.secHovered = true
      slot.secBox:rebuild():commence()
    end)
    slot.secBox:setMouseLeave(function()
      if not slot.secHovered and not slot.secPressed then return end
      slot.secHovered = false
      slot.secPressed = false
      slot.secBox:rebuild():commence()
    end)
    slot.secBox:setMouseButton(function(btn, down)
      if btn ~= 1 or not slot.secEnabled then return end
      slot.secPressed = down and true or false
      slot.secBox:rebuild():commence()
      if down and slot.item and slot.item.onSecAction then
        slot.item.onSecAction()
      end
    end)
    slot.box:addChild(slot.secBox)

    -- Primary action button (Connect / Disconnect / Pair / Turn On)
    slot.btnBox = ht.RectangleBuilder.begin()
      :color(function()
        if not slot.btnEnabled then return tileNone end
        if slot.btnPressed then return btnAct end
        if slot.btnAccent then return slot.btnHovered and btnAccH or btnAcc end
        if slot.btnDanger and slot.btnHovered then return btnDang end
        return slot.btnHovered and btnHov or btnNorm
      end)
      :borderColor(function()
        if not slot.btnEnabled then return tileNone end
        return slot.btnAccent and btnAccH or btnBd
      end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 90, 26))
      :commence()
    pcall(function() slot.btnBox:animateColor(ht.Animation.Fast) end)
    slot.btnBox:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.btnBox:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    slot.btnBox:setAbsolutePosition(ht.vec2(-10, 0))

    slot.btnTxt = ht.TextBuilder.begin()
      :text("")
      :color(function() return fgCol end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    slot.btnTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.btnTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    slot.btnBox:addChild(slot.btnTxt)

    slot.btnBox:setReceivesMouse(true)
    slot.btnBox:setMouseEnter(function()
      if not slot.btnEnabled then return end
      slot.btnHovered = true
      slot.btnBox:rebuild():commence()
    end)
    slot.btnBox:setMouseLeave(function()
      if not slot.btnHovered and not slot.btnPressed then return end
      slot.btnHovered = false
      slot.btnPressed = false
      slot.btnBox:rebuild():commence()
    end)
    slot.btnBox:setMouseButton(function(btn, down)
      if btn ~= 1 or not slot.btnEnabled then return end
      slot.btnPressed = down and true or false
      slot.btnBox:rebuild():commence()
      if down and slot.item and slot.item.onAction then
        slot.item.onAction()
      end
    end)
    slot.box:addChild(slot.btnBox)

    listCol:addChild(slot.box)
    self.rows[i] = slot
  end

  -- 5. Footer row
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  body:addChild(footer.el)

  self.statusText = Modal.text(ht, DEFAULT_HINT, {
    color = colors.fg_muted,
    clamp = ht.vec2(440, 18),
  })
  footer.left:addChild(self.statusText)

  local refreshBtn = Modal.button(ht, "Refresh", {
    width = 76,
    height = 26,
    onClick = function()
      self:setStatus("Refreshing...")
      bluetooth.refresh()
      self:setStatus("Updated")
    end,
  })
  footer.right:addChild(refreshBtn)

  self.modal:open()
  self:syncUI()

  self.unsub = bluetooth.subscribe(function()
    if not self:isOpen() then return end
    self:syncUI()
  end)
end

function BluetoothPanel:close()
  if self.modal then self.modal:close() end
end

return BluetoothPanel
