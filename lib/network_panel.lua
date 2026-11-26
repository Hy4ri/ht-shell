-- Network Panel: modal overlay showing connection details, live throughput,
-- interface status, and Wi-Fi radio / scan / connect controls.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local network = require("lib.network")

local NetworkPanel = {}
NetworkPanel.__index = NetworkPanel

local MODAL_W = 540
local MODAL_H = 480
local PAD = 16
local INNER_W = MODAL_W - PAD * 2
local ROW_W = INNER_W - 16 -- leave room for scrollbar

function NetworkPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    rateTimer = nil,
    statusMsg = nil,
    pwTarget = nil,
    pwText = "",
  }, NetworkPanel)
end

function NetworkPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function NetworkPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function NetworkPanel:cancelRateTimer()
  if self.rateTimer then
    pcall(function() self.rateTimer:cancel() end)
    self.rateTimer = nil
  end
end

function NetworkPanel:startRateTimer()
  self:cancelRateTimer()
  local function tick()
    self.rateTimer = nil
    if not self:isOpen() then return end
    network.sampleRates(false)
    self:updateLiveRates()
    self.rateTimer = self.ctx.backend:addTimer(1000, tick)
  end
  self.rateTimer = self.ctx.backend:addTimer(1000, tick)
end

function NetworkPanel:updateLiveRates()
  if not self:isOpen() or not self.rateText then return end
  local st = network.get()
  local txt = string.format(
    "Down: %s (%s)   Up: %s (%s)",
    network.formatRate(st.rx_rate),
    network.formatBytes(st.rx_bytes),
    network.formatRate(st.tx_rate),
    network.formatBytes(st.tx_bytes)
  )
  pcall(function() self.rateText:rebuild():text(txt):commence() end)
end

function NetworkPanel:setStatus(msg)
  self.statusMsg = msg
  if self.statusText and self:isOpen() then
    pcall(function()
      self.statusText:rebuild():text(msg or "Esc to close"):commence()
    end)
  end
end

function NetworkPanel:submitPassword()
  if not self.pwTarget then return end
  local ssid = self.pwTarget.ssid
  local pw = self.pwText or ""
  self.pwTarget = nil
  self.pwText = ""
  self:setStatus("Connecting to " .. ssid .. "...")
  network.connectWifi(ssid, pw)
  self:render()
end

function NetworkPanel:buildCard(ht, h, bgToken, borderToken)
  local bgCol = util.hex(ht, bgToken or colors.surface)
  local bdCol = util.hex(ht, borderToken or colors.border_subtle)
  return ht.RectangleBuilder.begin()
    :color(function() return bgCol end)
    :borderColor(function() return bdCol end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, h))
    :commence()
end

function NetworkPanel:buildRow(ht, leftText, subText, rightBtn)
  local rowBg = util.hex(ht, colors.tile)
  local rowHov = util.hex(ht, colors.tile_hover)
  local bdCol = util.hex(ht, colors.border_subtle)
  local hovered = false

  local row = ht.RectangleBuilder.begin()
    :color(function() return hovered and rowHov or rowBg end)
    :borderColor(function() return bdCol end)
    :borderThickness(1)
    :rounding(5)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ROW_W, 38))
    :commence()
  pcall(function() row:animateColor(ht.Animation.Fast) end)
  row:setReceivesMouse(true)
  row:setMouseEnter(function() hovered = true; row:rebuild():commence() end)
  row:setMouseLeave(function() hovered = false; row:rebuild():commence() end)

  local inner = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  inner:setMargin(10)
  row:addChild(inner)

  local leftBox = ht.RowLayoutBuilder.begin()
    :gap(10)
    :size(ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
    :commence()
  leftBox:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  leftBox:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  inner:addChild(leftBox)

  leftBox:addChild(Modal.text(ht, leftText, {
    color = colors.fg,
    clamp = ht.vec2(210, 18),
  }))

  if subText and subText ~= "" then
    leftBox:addChild(Modal.text(ht, subText, {
      color = colors.fg_muted,
      clamp = ht.vec2(170, 18),
    }))
  end

  if rightBtn then
    local rightWrap = ht.RowLayoutBuilder.begin()
      :gap(6)
      :size(ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
      :commence()
    rightWrap:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    rightWrap:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
    inner:addChild(rightWrap)

    local btn = Modal.button(ht, rightBtn.label, {
      width = rightBtn.width or 88,
      height = 24,
      bg = rightBtn.bg or colors.surface,
      hover = rightBtn.hover or colors.surface_hover,
      border = rightBtn.border or colors.border,
      onClick = rightBtn.onClick,
    })
    rightWrap:addChild(btn)
  end

  return row
end

function NetworkPanel:render()
  if not self:isOpen() then return end
  local ht = self.ctx.ht
  local st = network.get()
  local body = self.modal.body
  pcall(function() body:clearChildren() end)
  self.rateText = nil
  self.statusText = nil

  -- 1. Header row
  local header = Modal.splitRow(ht, 32, 8)
  body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Network", { color = colors.fg_strong, font_size = ht.HT_FONT_H3 }))
  local badge = st.connected and "Connected" or (st.connecting and "Connecting..." or "Offline")
  header.left:addChild(Modal.text(ht, badge, {
    color = st.connected and colors.fg_soft or colors.fg_muted,
  }))

  if st.has_wifi then
    local wifiBtn = Modal.button(ht, st.wifi_enabled and "Wi-Fi: ON" or "Wi-Fi: OFF", {
      width = 92,
      height = 28,
      bg = st.wifi_enabled and colors.accent or colors.surface,
      hover = st.wifi_enabled and colors.accent_bright or colors.surface_hover,
      onClick = function()
        local nextState = not st.wifi_enabled
        self:setStatus(nextState and "Enabling Wi-Fi..." or "Disabling Wi-Fi...")
        network.setWifiEnabled(nextState)
      end,
    })
    header.right:addChild(wifiBtn)

    if st.wifi_enabled then
      local scanBtn = Modal.button(ht, "Scan", {
        width = 60,
        height = 28,
        onClick = function()
          self:setStatus("Scanning Wi-Fi networks...")
          network.requestScan()
        end,
      })
      header.right:addChild(scanBtn)
    end
  end

  local closeBtn = Modal.button(ht, "Close", {
    width = 64,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Primary connection summary card
  local p = st.primary
  local summaryH = (st.vpn ~= nil) and 92 or 74
  local summaryCard = self:buildCard(ht, summaryH, colors.surface, colors.border_subtle)
  body:addChild(summaryCard)

  local sumCol = ht.ColumnLayoutBuilder.begin()
    :gap(4)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  sumCol:setMargin(10)
  summaryCard:addChild(sumCol)

  if p then
    local typeLabel = p.type == "wifi" and "Wi-Fi" or (p.type == "ethernet" and "Ethernet" or p.type:upper())
    local sigStr = (p.type == "wifi" and p.signal) and string.format("  %d%%", p.signal) or ""
    local titleStr = string.format("%s: %s (%s)%s", typeLabel, p.name or p.iface, p.iface, sigStr)
    sumCol:addChild(Modal.text(ht, titleStr, { color = colors.fg_strong, vcenter = false }))

    local ipStr = p.ip4 and (p.ip4 .. (p.prefix and ("/" .. tostring(p.prefix)) or "")) or "No IPv4"
    local gwStr = p.gateway and ("   GW: " .. p.gateway) or ""
    sumCol:addChild(Modal.text(ht, "IP: " .. ipStr .. gwStr, { color = colors.fg_soft, vcenter = false }))

    if st.vpn then
      local vpnIp = st.vpn.ip4 and (" (" .. st.vpn.ip4 .. ")") or ""
      sumCol:addChild(Modal.text(ht, "VPN: " .. st.vpn.iface .. vpnIp, { color = colors.fg_muted, vcenter = false }))
    end
  else
    sumCol:addChild(Modal.text(ht, "No active network connection", { color = colors.fg_strong, vcenter = false }))
    sumCol:addChild(Modal.text(ht, "Connect Ethernet or enable Wi-Fi below.", { color = colors.fg_muted, vcenter = false }))
  end

  self.rateText = Modal.text(ht, string.format(
    "Down: %s (%s)   Up: %s (%s)",
    network.formatRate(st.rx_rate),
    network.formatBytes(st.rx_bytes),
    network.formatRate(st.tx_rate),
    network.formatBytes(st.tx_bytes)
  ), { color = colors.fg_muted, vcenter = false })
  sumCol:addChild(self.rateText)

  -- 3. Optional inline Wi-Fi password prompt
  local pwH = 0
  if self.pwTarget then
    pwH = 44
    local pwCard = self:buildCard(ht, pwH, colors.bg_deep, colors.accent)
    body:addChild(pwCard)

    local pwRow = ht.RowLayoutBuilder.begin()
      :gap(8)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    pwRow:setMargin(7)
    pwCard:addChild(pwRow)

    pwRow:addChild(Modal.text(ht, "Key:", { color = colors.fg_soft }))

    local pwBuilder = ht.TextboxBuilder.begin()
      :placeholder("Password for " .. self.pwTarget.ssid)
      :defaultText(self.pwText or "")
      :multiline(false)
      :onTextEdited(function(_, txt) self.pwText = txt or "" end)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 270, 28))
    pcall(function() pwBuilder = pwBuilder:password(true) end)
    local pwBox = pwBuilder:commence()
    pwBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    pwRow:addChild(pwBox)

    local joinBtn = Modal.button(ht, "Join", {
      width = 64,
      height = 28,
      bg = colors.accent,
      hover = colors.accent_bright,
      onClick = function() self:submitPassword() end,
    })
    pwRow:addChild(joinBtn)

    local cancelBtn = Modal.button(ht, "Cancel", {
      width = 68,
      height = 28,
      onClick = function()
        self.pwTarget = nil
        self.pwText = ""
        self:render()
      end,
    })
    pwRow:addChild(cancelBtn)
  end

  -- 4. Scrollable content area (Interfaces + Wi-Fi Networks)
  local footerH = 28
  local gaps = pwH > 0 and (10 * 4) or (10 * 3)
  local scrollH = math.max(120, MODAL_H - PAD * 2 - 32 - summaryH - pwH - footerH - gaps)

  local scroll = ht.ScrollAreaBuilder.begin()
    :scrollY(true)
    :showScrollbar(true)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, scrollH))
    :commence()
  body:addChild(scroll)

  local list = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0))
    :commence()
  scroll:addChild(list)

  -- Interfaces section
  list:addChild(Modal.text(ht, "Interfaces", { color = colors.fg_muted, vcenter = false }))
  if #st.devices == 0 then
    list:addChild(Modal.text(ht, "No interfaces detected", { color = colors.fg_muted, vcenter = false }))
  else
    for _, dev in ipairs(st.devices) do
      local left = string.format("%s (%s)", dev.iface, dev.type)
      local sub = dev.ip4 or dev.state
      local action = nil
      if dev.type == "ethernet" or dev.type == "wifi" then
        if dev.state_code == 100 then
          action = {
            label = "Disconnect",
            width = 92,
            hover = colors.danger_hover,
            onClick = function()
              self:setStatus("Disconnecting " .. dev.iface .. "...")
              network.disconnectDevice(dev.dev_path, dev.iface)
            end,
          }
        elseif dev.state_code == 30 then
          action = {
            label = "Connect",
            width = 80,
            onClick = function()
              self:setStatus("Connecting " .. dev.iface .. "...")
              network.connectDevice(dev.iface)
            end,
          }
        end
      end
      list:addChild(self:buildRow(ht, left, sub, action))
    end
  end

  -- Wi-Fi Networks section
  if st.has_wifi then
    list:addChild(Modal.text(ht, "Wi-Fi Networks", { color = colors.fg_muted, vcenter = false }))
    if not st.wifi_enabled then
      list:addChild(self:buildRow(ht, "Wi-Fi radio is off", "", {
        label = "Turn On",
        width = 80,
        bg = colors.accent,
        hover = colors.accent_bright,
        onClick = function()
          self:setStatus("Enabling Wi-Fi...")
          network.setWifiEnabled(true)
        end,
      }))
    elseif #st.wifi_aps == 0 then
      list:addChild(Modal.text(ht, "No Wi-Fi networks found. Click Scan to search.", {
        color = colors.fg_muted,
        vcenter = false,
      }))
    else
      for _, ap in ipairs(st.wifi_aps) do
        local band = (ap.freq and ap.freq >= 5000) and "5G" or "2.4G"
        local sec = ap.secured and "WPA" or "Open"
        local sub = string.format("%d%%  %s  %s", ap.signal or 0, band, sec)
        local left = (ap.active and "* " or "") .. ap.ssid
        local action
        if ap.active then
          action = {
            label = "Disconnect",
            width = 92,
            hover = colors.danger_hover,
            onClick = function()
              self:setStatus("Disconnecting Wi-Fi...")
              network.disconnectDevice(st.wifi_device_path, st.wifi_iface)
            end,
          }
        else
          action = {
            label = ap.secured and "Join..." or "Connect",
            width = 80,
            onClick = function()
              if ap.secured then
                self.pwTarget = { ssid = ap.ssid }
                self.pwText = ""
                self:render()
              else
                self:setStatus("Connecting to " .. ap.ssid .. "...")
                network.connectWifi(ap.ssid, nil)
              end
            end,
          }
        end
        list:addChild(self:buildRow(ht, left, sub, action))
      end
    end
  end

  -- 5. Footer row
  local footer = Modal.splitRow(ht, footerH, 8)
  body:addChild(footer.el)

  self.statusText = Modal.text(ht, self.statusMsg or "Esc to close", { color = colors.fg_muted })
  footer.left:addChild(self.statusText)

  local refreshBtn = Modal.button(ht, "Refresh", {
    width = 76,
    height = 26,
    onClick = function()
      self:setStatus("Refreshing...")
      network.refresh(true)
      self:setStatus("Updated")
    end,
  })
  footer.right:addChild(refreshBtn)

  self.modal:relayout()
end

function NetworkPanel:show(output)
  if self:isOpen() then self:close() end
  self.statusMsg = nil
  self.pwTarget = nil
  self.pwText = ""

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "ht-network-panel",
    namespace = "ht-network-panel",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = 10,
    on_key = function(ev)
      if ev.xkbKeysym == Modal.KEY.RETURN and self.pwTarget then
        self:submitPassword()
      end
    end,
    on_close = function()
      self:cancelRateTimer()
      if self.unsub then
        pcall(self.unsub)
        self.unsub = nil
      end
      self.rateText = nil
      self.statusText = nil
      self.pwTarget = nil
      self.modal = nil
    end,
  })

  self.modal:open()
  network.refresh(true)
  self:render()
  self:startRateTimer()

  self.unsub = network.subscribe(function()
    if not self:isOpen() or self.pwTarget then return end
    self:render()
  end)
end

function NetworkPanel:close()
  if self.modal then self.modal:close() end
end

return NetworkPanel
