-- Bluetooth panel: pinned live status and controls above a scrollable list.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local bluetooth = require("lib.bluetooth")

local BluetoothPanel = {}
BluetoothPanel.__index = BluetoothPanel

local ROW_H = 44
local ROW_GAP = 6
local PAD = 20
local GAP = 12

local HEADER_H = 32
local SUMMARY_H = 74
local TAB_H = 30
local LIST_H = 350
local FOOTER_H = 28

local MODAL_W = 680
local INNER_W = MODAL_W - PAD * 2 -- 640
local MODAL_H = PAD * 2 + GAP * 4 + HEADER_H + SUMMARY_H + TAB_H + LIST_H + FOOTER_H -- 578

local DEFAULT_HINT = "Scroll / PgUp / PgDn: scroll  |  Esc: close"

function BluetoothPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    tab = "devices", -- "devices" | "nearby"
    startedDiscovery = false,
    statusMsg = nil,
    statusTimer = nil,
    statusGen = 0,
    listView = nil,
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
          if self.listView then Modal.scrollTo(self.listView, 0) end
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

function BluetoothPanel:setTab(t)
  if self.tab == t then return end
  self.tab = t
  if self.listView then Modal.scrollTo(self.listView, 0) end
  self:syncUI()
end

function BluetoothPanel:buildRow(item, contentW)
  local ht = self.ctx.ht
  local tileBg   = util.hex(ht, colors.tile)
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

  local active = item.active == true
  local box = ht.RectangleBuilder.begin()
    :color(function() return tileBg end)
    :borderColor(function() return active and bdActive or bdSubtle end)
    :borderThickness(1)
    :rounding(5)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, contentW, ROW_H))
    :commence()

  local primaryTxt = Modal.text(ht, item.primary or "", {
    color = colors.fg,
    vcenter = false,
    clamp = ht.vec2(250, 18),
  })
  primaryTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  primaryTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  primaryTxt:setAbsolutePosition(ht.vec2(12, 0))
  box:addChild(primaryTxt)

  local metaTxt = Modal.text(ht, item.meta or "", {
    color = colors.fg_muted,
    vcenter = false,
    clamp = ht.vec2(165, 18),
  })
  metaTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  metaTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  metaTxt:setAbsolutePosition(ht.vec2(274, 0))
  box:addChild(metaTxt)

  if item.secLabel and item.onSecAction then
    local secHovered = false
    local secPressed = false
    local secDanger = item.secDanger == true
    local secBox = ht.RectangleBuilder.begin()
      :color(function()
        if secPressed then return btnAct end
        if secDanger and secHovered then return btnDang end
        return secHovered and btnHov or btnNorm
      end)
      :borderColor(function() return btnBd end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 60, 28))
      :commence()
    pcall(function() secBox:animateColor(ht.Animation.Fast) end)
    secBox:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    secBox:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    secBox:setAbsolutePosition(ht.vec2(-112, 0))

    local secTxt = ht.TextBuilder.begin()
      :text(item.secLabel)
      :color(function() return fgCol end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    secTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    secTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    secBox:addChild(secTxt)

    secBox:setReceivesMouse(true)
    secBox:setMouseEnter(function() secHovered = true; secBox:rebuild():commence() end)
    secBox:setMouseLeave(function()
      if not secHovered and not secPressed then return end
      secHovered = false; secPressed = false; secBox:rebuild():commence()
    end)
    secBox:setMouseButton(function(btn, down)
      if btn ~= 1 then return end
      secPressed = down and true or false
      secBox:rebuild():commence()
      if down then item.onSecAction() end
    end)
    box:addChild(secBox)
  end

  if item.btnLabel and item.onAction then
    local btnHovered = false
    local btnPressed = false
    local btnAccent = item.btnAccent == true
    local btnDanger = item.btnDanger == true
    local btnBox = ht.RectangleBuilder.begin()
      :color(function()
        if btnPressed then return btnAct end
        if btnAccent then return btnHovered and btnAccH or btnAcc end
        if btnDanger and btnHovered then return btnDang end
        return btnHovered and btnHov or btnNorm
      end)
      :borderColor(function() return btnAccent and btnAccH or btnBd end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 94, 28))
      :commence()
    pcall(function() btnBox:animateColor(ht.Animation.Fast) end)
    btnBox:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    btnBox:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    btnBox:setAbsolutePosition(ht.vec2(-10, 0))

    local btnTxt = ht.TextBuilder.begin()
      :text(item.btnLabel)
      :color(function() return fgCol end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    btnTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    btnTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    btnBox:addChild(btnTxt)

    btnBox:setReceivesMouse(true)
    btnBox:setMouseEnter(function() btnHovered = true; btnBox:rebuild():commence() end)
    btnBox:setMouseLeave(function()
      if not btnHovered and not btnPressed then return end
      btnHovered = false; btnPressed = false; btnBox:rebuild():commence()
    end)
    btnBox:setMouseButton(function(btn, down)
      if btn ~= 1 then return end
      btnPressed = down and true or false
      btnBox:rebuild():commence()
      if down then item.onAction() end
    end)
    box:addChild(btnBox)
  end

  return box
end

-- Refresh the pinned status and visible controls.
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

  -- 4. Scrollable list
  if self.listView then
    local savedY = self.listView.scroll:getCurrentScroll().y
    self.listView.column:clearChildren()
    local items = self:collectItems(st)
    local contentW = INNER_W - 12
    for _, item in ipairs(items) do
      self.listView.column:addChild(self:buildRow(item, contentW))
    end
    Modal.scrollTo(self.listView, savedY)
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
  self.listView = nil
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
      if ev.xkbKeysym == Modal.KEY.PAGE_DOWN and self.listView then
        Modal.scrollPage(self.listView, 1)
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP and self.listView then
        Modal.scrollPage(self.listView, -1)
      end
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
      self.listView = nil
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
        if self.listView then Modal.scrollTo(self.listView, 0) end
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

  -- 3. Tab bar
  local tabRow = Modal.splitRow(ht, TAB_H, 8)
  body:addChild(tabRow.el)

  self.tabDevices = makeDynButton(ht, 124, 28, {
    label = "Devices (0)",
    onClick = function() self:setTab("devices") end,
  })
  tabRow.left:addChild(self.tabDevices.box)

  self.tabNearby = makeDynButton(ht, 124, 28, {
    label = "Nearby (0)",
    onClick = function() self:setTab("nearby") end,
  })
  tabRow.left:addChild(self.tabNearby.box)

  -- 4. Native scrollable list
  self.listView = Modal.scrollList(ht, body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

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
