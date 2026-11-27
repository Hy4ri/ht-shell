-- Network panel: pinned live status and controls above a scrollable list.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local network = require("lib.network")

local NetworkPanel = {}
NetworkPanel.__index = NetworkPanel

local ROW_H = 44
local ROW_GAP = 6
local PAD = 20
local GAP = 12

local HEADER_H = 32
local SUMMARY_H = 84
local TAB_H = 30
local LIST_H = 340
local FOOTER_H = 28

local MODAL_W = 680
local INNER_W = MODAL_W - PAD * 2 -- 640
local MODAL_H = PAD * 2 + GAP * 4 + HEADER_H + SUMMARY_H + TAB_H + LIST_H + FOOTER_H -- 578

local DEFAULT_HINT = "Scroll / PgUp / PgDn: scroll  |  Esc: close"

function NetworkPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    pwModal = nil,
    unsub = nil,
    rateTimer = nil,
    tab = "wifi", -- "wifi" | "interfaces"
    statusMsg = nil,
    statusTimer = nil,
    statusGen = 0,
    listView = nil,
    output = nil,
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
    self:updateRateLine()
    self.rateTimer = self.ctx.backend:addTimer(1000, tick)
  end
  self.rateTimer = self.ctx.backend:addTimer(1000, tick)
end

function NetworkPanel:updateRateLine()
  if not self:isOpen() or not self.sumLine3 then return end
  local st = network.get()
  local txt = string.format(
    "Down %s (%s)   Up %s (%s)",
    network.formatRate(st.rx_rate),
    network.formatBytes(st.rx_bytes),
    network.formatRate(st.tx_rate),
    network.formatBytes(st.tx_bytes)
  )
  pcall(function() self.sumLine3:rebuild():text(txt):commence() end)
end

function NetworkPanel:setStatus(msg, ttlMs)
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

function NetworkPanel:closePwModal()
  if self.pwModal then
    local m = self.pwModal
    self.pwModal = nil
    m:close()
  end
end

function NetworkPanel:openPasswordModal(ssid)
  self:closePwModal()
  local ht = self.ctx.ht
  local pwText = ""

  local function submit()
    local key = pwText
    self:closePwModal()
    if key == "" then return end
    self:setStatus("Connecting to " .. ssid .. "...")
    network.connectWifi(ssid, key)
  end

  local m = Modal.new(self.ctx, {
    output = self.output,
    title = "ht-wifi-password",
    namespace = "ht-wifi-password",
    width = 400,
    height = 148,
    padding = 16,
    gap = 12,
    on_key = function(ev)
      if ev.xkbKeysym == Modal.KEY.RETURN then
        submit()
      end
    end,
    on_close = function()
      self.pwModal = nil
    end,
  })
  self.pwModal = m

  local header = Modal.splitRow(ht, 26, 8)
  m.body:addChild(header.el)
  header.left:addChild(Modal.text(ht, "Join " .. ssid, {
    color = colors.fg_strong,
    clamp = ht.vec2(310, 20),
  }))
  local xBtn = Modal.button(ht, "X", {
    width = 28,
    height = 24,
    hover = colors.danger_hover,
    onClick = function() self:closePwModal() end,
  })
  header.right:addChild(xBtn)

  local pwBuilder = ht.TextboxBuilder.begin()
    :placeholder("Wi-Fi password...")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt) pwText = txt or "" end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 368, 32))
  pcall(function() pwBuilder = pwBuilder:password(true) end)
  local pwBox = pwBuilder:commence()
  m.body:addChild(pwBox)

  local foot = Modal.splitRow(ht, 30, 8)
  m.body:addChild(foot.el)
  foot.left:addChild(Modal.text(ht, "Enter to connect", { color = colors.fg_muted }))

  local cancelBtn = Modal.button(ht, "Cancel", {
    width = 72,
    height = 28,
    onClick = function() self:closePwModal() end,
  })
  foot.right:addChild(cancelBtn)

  local joinBtn = Modal.button(ht, "Connect", {
    width = 80,
    height = 28,
    bg = colors.accent,
    hover = colors.accent_bright,
    onClick = submit,
  })
  foot.right:addChild(joinBtn)

  m:open()
  pcall(function() pwBox:focus(true) end)
end

-- Build logical list items for the currently selected tab.
function NetworkPanel:collectItems(st)
  local items = {}
  if self.tab == "wifi" then
    if not st.has_wifi then
      items[1] = {
        primary = "No Wi-Fi adapter detected",
        meta = "",
        active = false,
      }
    elseif not st.wifi_enabled then
      items[1] = {
        primary = "Wi-Fi radio is off",
        meta = st.wifi_iface or "",
        active = false,
        btnLabel = "Turn On",
        btnAccent = true,
        onAction = function()
          self:setStatus("Enabling Wi-Fi...")
          network.setWifiEnabled(true)
        end,
      }
    elseif #st.wifi_aps == 0 then
      items[1] = {
        primary = "Scanning for Wi-Fi networks...",
        meta = "Click Scan to refresh",
        active = false,
        btnLabel = "Scan",
        onAction = function()
          self:setStatus("Scanning Wi-Fi networks...")
          network.requestScan()
        end,
      }
    else
      for _, ap in ipairs(st.wifi_aps) do
        local band = (ap.freq and ap.freq >= 5000) and "5G" or "2.4G"
        local sec = ap.secured and (ap.saved and "Saved" or "WPA") or "Open"
        local meta = string.format("%d%%  %s  %s", ap.signal or 0, band, sec)
        if ap.active then
          items[#items + 1] = {
            primary = "* " .. ap.ssid,
            meta = meta,
            active = true,
            btnLabel = "Disconnect",
            btnDanger = true,
            onAction = function()
              self:setStatus("Disconnecting Wi-Fi...")
              network.disconnectDevice(st.wifi_device_path, st.wifi_iface)
            end,
          }
        else
          local needsKey = ap.secured and not ap.saved
          items[#items + 1] = {
            primary = ap.ssid,
            meta = meta,
            active = false,
            btnLabel = needsKey and "Join..." or "Connect",
            onAction = function()
              if needsKey then
                self:openPasswordModal(ap.ssid)
              else
                self:setStatus("Connecting to " .. ap.ssid .. "...")
                network.connectWifi(ap.ssid, nil)
              end
            end,
          }
        end
      end
    end
  else
    if #st.devices == 0 then
      items[1] = {
        primary = "No network interfaces found",
        meta = "",
        active = false,
      }
    else
      for _, dev in ipairs(st.devices) do
        local meta = dev.ip4 and (dev.ip4 .. (dev.prefix and ("/" .. dev.prefix) or "")) or dev.state
        local item = {
          primary = string.format("%s (%s)", dev.iface, dev.type),
          meta = meta,
          active = dev.state_code == 100,
        }
        if dev.type == "ethernet" or dev.type == "wifi" then
          if dev.state_code == 100 then
            item.btnLabel = "Disconnect"
            item.btnDanger = true
            item.onAction = function()
              self:setStatus("Disconnecting " .. dev.iface .. "...")
              network.disconnectDevice(dev.dev_path, dev.iface)
            end
          elseif dev.state_code == 30 then
            item.btnLabel = "Connect"
            item.onAction = function()
              self:setStatus("Connecting " .. dev.iface .. "...")
              network.connectDevice(dev.iface)
            end
          end
        end
        items[#items + 1] = item
      end
    end
  end
  return items
end

function NetworkPanel:setTab(t)
  if self.tab == t then return end
  self.tab = t
  if self.listView then Modal.scrollTo(self.listView, 0) end
  self:syncUI()
end

function NetworkPanel:buildRow(item, contentW)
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
    clamp = ht.vec2(290, 18),
  })
  primaryTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  primaryTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  primaryTxt:setAbsolutePosition(ht.vec2(12, 0))
  box:addChild(primaryTxt)

  local metaTxt = Modal.text(ht, item.meta or "", {
    color = colors.fg_muted,
    vcenter = false,
    clamp = ht.vec2(190, 18),
  })
  metaTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  metaTxt:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  metaTxt:setAbsolutePosition(ht.vec2(316, 0))
  box:addChild(metaTxt)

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
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 96, 28))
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
    btnBox:setMouseEnter(function()
      btnHovered = true
      btnBox:rebuild():commence()
    end)
    btnBox:setMouseLeave(function()
      if not btnHovered and not btnPressed then return end
      btnHovered = false
      btnPressed = false
      btnBox:rebuild():commence()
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
function NetworkPanel:syncUI()
  if not self:isOpen() then return end
  local st = network.get()

  -- 1. Header badge & Wi-Fi / Scan buttons
  local badge = st.connected and "Connected" or (st.connecting and "Connecting..." or "Offline")
  self.badgeText:rebuild():text(badge):commence()

  if self.wifiToggle then
    self.wifiToggle.active = st.wifi_enabled
    self.wifiToggle.enabled = st.has_wifi
    self.wifiToggle.txt:rebuild():text(st.wifi_enabled and "Wi-Fi: ON" or "Wi-Fi: OFF"):commence()
    self.wifiToggle.box:rebuild():commence()
  end

  if self.scanToggle then
    self.scanToggle.enabled = st.has_wifi and st.wifi_enabled
    self.scanToggle.txt:rebuild():text(self.scanToggle.enabled and "Scan" or ""):commence()
    self.scanToggle.box:rebuild():commence()
  end

  -- 2. Summary card
  local p = st.primary
  if p then
    local typeLabel = p.type == "wifi" and "Wi-Fi" or (p.type == "ethernet" and "Ethernet" or p.type:upper())
    local sigStr = (p.type == "wifi" and p.signal) and string.format("  %d%%", p.signal) or ""
    local l1 = string.format("%s: %s (%s)%s", typeLabel, p.name or p.iface, p.iface, sigStr)
    local ipStr = p.ip4 and (p.ip4 .. (p.prefix and ("/" .. tostring(p.prefix)) or "")) or "No IPv4"
    local gwStr = p.gateway and ("   GW " .. p.gateway) or ""
    local vpnStr = (st.vpn and st.vpn.ip4) and ("   VPN " .. st.vpn.ip4) or ""
    self.sumLine1:rebuild():text(l1):commence()
    self.sumLine2:rebuild():text("IP " .. ipStr .. gwStr .. vpnStr):commence()
  else
    self.sumLine1:rebuild():text("No active network connection"):commence()
    self.sumLine2:rebuild():text("Connect Ethernet or enable Wi-Fi below"):commence()
  end
  self:updateRateLine()

  -- 3. Tab buttons
  local wifiCount = st.wifi_enabled and #st.wifi_aps or 0
  self.tabWifi.active = (self.tab == "wifi")
  self.tabWifi.txt:rebuild():text(st.wifi_enabled and ("Wi-Fi (" .. wifiCount .. ")") or "Wi-Fi (off)"):commence()
  self.tabWifi.box:rebuild():commence()

  self.tabIfaces.active = (self.tab == "interfaces")
  self.tabIfaces.txt:rebuild():text("Interfaces (" .. #st.devices .. ")"):commence()
  self.tabIfaces.box:rebuild():commence()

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

function NetworkPanel:show(output)
  if self:isOpen() then self:close() end
  local ht = self.ctx.ht
  self.output = output
  self.statusMsg = nil
  self.listView = nil

  network.setWatchAps(true)
  local st = network.refresh(true)
  self.tab = (st.has_wifi and st.wifi_enabled) and "wifi" or "interfaces"

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "ht-network-panel",
    namespace = "ht-network-panel",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      local k = ev.xkbKeysym
      if k == Modal.KEY.PAGE_UP and self.listView then
        Modal.scrollPage(self.listView, -1)
      elseif k == Modal.KEY.PAGE_DOWN and self.listView then
        Modal.scrollPage(self.listView, 1)
      end
    end,
    on_close = function()
      self:closePwModal()
      self:cancelRateTimer()
      if self.statusTimer then
        pcall(function() self.statusTimer:cancel() end)
        self.statusTimer = nil
      end
      if self.unsub then
        pcall(self.unsub)
        self.unsub = nil
      end
      network.setWatchAps(false)
      self.listView = nil
      self.modal = nil
    end,
  })

  local body = self.modal.body

  -- 1. Header row
  local header = Modal.splitRow(ht, HEADER_H, 8)
  body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Network", { color = colors.fg_strong, font_size = ht.HT_FONT_H3 }))
  self.badgeText = Modal.text(ht, "", { color = colors.fg_muted })
  header.left:addChild(self.badgeText)

  self.wifiToggle = makeDynButton(ht, 92, 28, {
    label = "Wi-Fi: OFF",
    onClick = function()
      local cur = network.get()
      local nextState = not cur.wifi_enabled
      self:setStatus(nextState and "Enabling Wi-Fi..." or "Disabling Wi-Fi...")
      if nextState then
        self.tab = "wifi"
        if self.listView then Modal.scrollTo(self.listView, 0) end
      end
      network.setWifiEnabled(nextState)
    end,
  })
  header.right:addChild(self.wifiToggle.box)

  self.scanToggle = makeDynButton(ht, 58, 28, {
    label = "Scan",
    onClick = function()
      self:setStatus("Scanning Wi-Fi networks...")
      self.tab = "wifi"
      if self.listView then Modal.scrollTo(self.listView, 0) end
      network.requestScan()
      self:syncUI()
    end,
  })
  header.right:addChild(self.scanToggle.box)

  local closeBtn = Modal.button(ht, "X", {
    width = 32,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Primary connection summary card (exact fixed height, clamped lines)
  local cardBg = util.hex(ht, colors.surface)
  local cardBd = util.hex(ht, colors.border_subtle)
  local summaryCard = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBd end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, SUMMARY_H))
    :commence()
  body:addChild(summaryCard)

  local sumCol = ht.ColumnLayoutBuilder.begin()
    :gap(4)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  sumCol:setMargin(10)
  summaryCard:addChild(sumCol)

  self.sumLine1 = Modal.text(ht, "", {
    color = colors.fg_strong,
    vcenter = false,
    clamp = ht.vec2(INNER_W - 24, 18),
  })
  self.sumLine2 = Modal.text(ht, "", {
    color = colors.fg_soft,
    vcenter = false,
    clamp = ht.vec2(INNER_W - 24, 18),
  })
  self.sumLine3 = Modal.text(ht, "", {
    color = colors.fg_muted,
    vcenter = false,
    clamp = ht.vec2(INNER_W - 24, 18),
  })
  sumCol:addChild(self.sumLine1)
  sumCol:addChild(self.sumLine2)
  sumCol:addChild(self.sumLine3)

  -- 3. Tab bar
  local tabRow = Modal.splitRow(ht, TAB_H, 8)
  body:addChild(tabRow.el)

  self.tabWifi = makeDynButton(ht, 118, 26, {
    label = "Wi-Fi",
    onClick = function() self:setTab("wifi") end,
  })
  tabRow.left:addChild(self.tabWifi.box)

  self.tabIfaces = makeDynButton(ht, 132, 26, {
    label = "Interfaces",
    onClick = function() self:setTab("interfaces") end,
  })
  tabRow.left:addChild(self.tabIfaces.box)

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
    clamp = ht.vec2(520, 18),
  })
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

  self.modal:open()
  self:syncUI()
  self:startRateTimer()

  self.unsub = network.subscribe(function()
    if not self:isOpen() then return end
    self:syncUI()
  end)
end

function NetworkPanel:close()
  self:closePwModal()
  if self.modal then self.modal:close() end
end

return NetworkPanel
