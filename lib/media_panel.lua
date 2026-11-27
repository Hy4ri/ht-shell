-- Media Panel: pinned playback controls with a scrollable MPRIS player list.
-- Updates existing rows in place on playback changes,
-- stays live-synced with lib/media.lua MPRIS2 D-Bus updates, and interpolates
-- playback position smoothly once per second while open.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local media = require("lib.media")

local MediaPanel = {}
MediaPanel.__index = MediaPanel

local WIN_W = 600
local PAD = 16
local GAP = 10
local INNER_W = WIN_W - PAD * 2 -- 428
local CARD_PAD = 12
local BAR_W = INNER_W - CARD_PAD * 2 -- 404

local HDR_H = 30
local CARD_H = 114
local CTRL_H = 34
local EXTRA_H = 28
local PLAYERS_HDR_H = 18
local PLAYER_ROW_H = 32
local PLAYER_ROW_GAP = 4
local PLAYERS_H = 176
local FOOTER_H = 20

local WIN_H = PAD * 2 + GAP * 6 + HDR_H + CARD_H + CTRL_H + EXTRA_H + PLAYERS_HDR_H + PLAYERS_H + FOOTER_H

local KEY_SPACE = 0x0020
local DEFAULT_HINT = "Space: play/pause  |  Left/Right: prev/next"

local function setText(el, str)
  if el then el:rebuild():text(str or ""):commence() end
end

function MediaPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    tickTimer = nil,
    statusMsg = nil,
    statusTimer = nil,
    statusGen = 0,
    playerRows = {},
    output = nil,
  }, MediaPanel)
end

function MediaPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function MediaPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function MediaPanel:setStatus(msg, ttlMs)
  self.statusGen = (self.statusGen or 0) + 1
  local gen = self.statusGen
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  self.statusMsg = msg
  if self:isOpen() then
    pcall(setText, self.statusText, msg or DEFAULT_HINT)
  end
  if msg and self:isOpen() then
    self.statusTimer = self.ctx.backend:addTimer(ttlMs or 3000, function()
      self.statusTimer = nil
      if self.statusGen == gen and self:isOpen() then
        self.statusMsg = nil
        pcall(setText, self.statusText, DEFAULT_HINT)
      end
    end)
  end
end

function MediaPanel:updateProgress(p)
  if not self:isOpen() then return end
  local ht = self.ctx.ht
  local posUs = p and media.getPositionUs(p) or 0
  local lenUs = (p and p.length_us) or 0
  local ratio = (lenUs > 0) and math.max(0, math.min(1, posUs / lenUs)) or 0
  local fillW = math.floor(BAR_W * ratio + 0.5)

  pcall(function()
    setText(self.posText, p and media.formatTime(posUs) or "0:00")
    setText(self.lenText, lenUs > 0 and media.formatTime(lenUs) or "--:--")
    self.progFill:rebuild()
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, math.max(0, fillW), 6))
      :commence()
  end)
end

function MediaPanel:startTicker()
  if self.tickTimer then
    pcall(function() self.tickTimer:cancel() end)
    self.tickTimer = nil
  end
  local function tick()
    self.tickTimer = nil
    if not self:isOpen() then return end
    local st = media.get()
    if st.active and st.active.status == "Playing" then
      self:updateProgress(st.active)
    end
    self.tickTimer = self.ctx.backend:addTimer(1000, tick)
  end
  self.tickTimer = self.ctx.backend:addTimer(1000, tick)
end

function MediaPanel:syncUI()
  if not self:isOpen() then return end
  local st = media.get()
  local p = st.active

  if not p then
    pcall(function()
      setText(self.badgeText, "Idle")
      setText(self.titleText, "Nothing Playing")
      setText(self.subText, "Start audio or video in any MPRIS player")
      setText(self.ppBtnText, "Play")
      setText(self.shuffleBtnText, "Shuffle: --")
      setText(self.loopBtnText, "Loop: --")
    end)
    self:updateProgress(nil)
  else
    local badge = string.format("%s  |  %s", p.identity or "Player", p.status or "Stopped")
    local title = p.title ~= "" and media.truncate(p.title, 44) or (p.identity or "Unknown Title")

    local subParts = {}
    if p.artist ~= "" then subParts[#subParts + 1] = p.artist end
    if p.album ~= "" and p.album ~= p.title then subParts[#subParts + 1] = p.album end
    local sub = #subParts > 0 and media.truncate(table.concat(subParts, "  |  "), 54) or (p.identity or "")

    local shufLabel = "Shuffle: --"
    if p.shuffle ~= nil then
      shufLabel = p.shuffle and "Shuffle: On" or "Shuffle: Off"
    end
    local loopLabel = "Loop: " .. (p.loop_status or "--")

    pcall(function()
      setText(self.badgeText, badge)
      setText(self.titleText, title)
      setText(self.subText, sub)
      setText(self.ppBtnText, p.status == "Playing" and "Pause" or "Play")
      setText(self.shuffleBtnText, shufLabel)
      setText(self.loopBtnText, loopLabel)
    end)
    self:updateProgress(p)
  end

  local players = st.players or {}
  pcall(setText, self.playersHdrText, string.format("Players (%d)", #players))

  local count = math.max(1, #players)
  for i = #self.playerRows + 1, count do self.playerRows[i] = self.makePlayerRow() end
  for i = #self.playerRows, count + 1, -1 do
    self.playerList.column:removeChild(self.playerRows[i].box)
    self.playerRows[i] = nil
  end
  for i = 1, count do
    local row = self.playerRows[i]
    local pl = players[i]
    row.bus = pl and pl.bus or nil
    if pl then
      local isActive = (p and p.bus == pl.bus) or false
      local track = pl.title ~= "" and media.truncate(pl.title, 30) or "(no track)"
      local label = string.format("%s  -  %s", pl.identity or pl.short_name, track)
      row.active = isActive
      pcall(function()
        setText(row.primary, label)
        setText(row.meta, isActive and ("Active | " .. pl.status) or pl.status)
        row.primary:rebuild():commence()
        row.meta:rebuild():commence()
        row.box:rebuild():commence()
      end)
    else
      row.active = false
      row.hovered = false
      local emptyLabel = (i == 1 and #players == 0) and "No MPRIS players detected" or ""
      pcall(function()
        setText(row.primary, emptyLabel)
        setText(row.meta, "")
        row.primary:rebuild():commence()
        row.meta:rebuild():commence()
        row.box:rebuild():commence()
      end)
    end
  end
end

function MediaPanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  local ht = self.ctx.ht

  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-media",
    namespace = "ht-media",
    width = WIN_W,
    height = WIN_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if ev.xkbKeysym == KEY_SPACE then
        media.playPause()
      elseif ev.xkbKeysym == Modal.KEY.LEFT then
        media.previous()
      elseif ev.xkbKeysym == Modal.KEY.RIGHT then
        media.next()
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP or ev.xkbKeysym == Modal.KEY.PAGE_DOWN then
        Modal.scrollPage(self.playerList, ev.xkbKeysym == Modal.KEY.PAGE_DOWN and 1 or -1)
      end
    end,
    on_close = function()
      self:cleanup()
    end,
  })
  self.modal = m

  -- 1. Header
  local hdr = Modal.splitRow(ht, HDR_H, 8)
  m.body:addChild(hdr.el)

  local titleEl = Modal.text(ht, "Media", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  })
  hdr.left:addChild(titleEl)

  self.badgeText = Modal.text(ht, "", {
    color = colors.fg_muted,
    clamp = ht.vec2(220, HDR_H),
  })
  hdr.right:addChild(self.badgeText)

  local closeBtn = Modal.button(ht, "X", {
    width = 28,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)

  -- 2. Now Playing Card
  local tileBg = util.hex(ht, colors.tile)
  local tileHover = util.hex(ht, colors.tile_hover)
  local tileEmpty = util.hex(ht, colors.transparent)
  local borderSubtle = util.hex(ht, colors.border_subtle)
  local borderAccent = util.hex(ht, colors.accent_bright)
  local colStrong = util.hex(ht, colors.fg_strong)
  local colSoft = util.hex(ht, colors.fg_soft)
  local colMuted = util.hex(ht, colors.fg_muted)
  local colAccent = util.hex(ht, colors.accent_bright)

  local card = ht.RectangleBuilder.begin()
    :color(function() return tileBg end)
    :borderColor(function() return borderSubtle end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, CARD_H))
    :commence()

  local cardCol = ht.ColumnLayoutBuilder.begin()
    :gap(5)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  cardCol:setMargin(CARD_PAD)
  card:addChild(cardCol)

  self.titleText = Modal.text(ht, "", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_TEXT,
    clamp = ht.vec2(BAR_W, 22),
    vcenter = false,
  })
  cardCol:addChild(self.titleText)

  self.subText = Modal.text(ht, "", {
    color = colors.fg_muted,
    font_size = ht.HT_FONT_SMALL,
    clamp = ht.vec2(BAR_W, 18),
    vcenter = false,
  })
  cardCol:addChild(self.subText)

  -- Progress bar (clickable to seek)
  local progWrap = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, BAR_W, 14))
    :commence()
  local progBg = ht.RectangleBuilder.begin()
    :color(function() return util.hex(ht, colors.bg_deep) end)
    :borderColor(function() return borderSubtle end)
    :borderThickness(1)
    :rounding(3)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, BAR_W, 6))
    :commence()
  progBg:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  progBg:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)

  self.progFill = ht.RectangleBuilder.begin()
    :color(function() return colAccent end)
    :borderThickness(0)
    :rounding(3)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 0, 6))
    :commence()
  self.progFill:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.progFill:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  progBg:addChild(self.progFill)
  progWrap:addChild(progBg)

  local lastHoverX = 0
  progWrap:setReceivesMouse(true)
  progWrap:setMouseMove(function(pos)
    if pos and pos.x then lastHoverX = pos.x end
  end)
  progWrap:setMouseButton(function(btn, down)
    if btn ~= 1 or not down then return end
    local p = media.get().active
    if not p or not p.can_seek or (p.length_us or 0) <= 0 then return end
    local ratio = math.max(0, math.min(1, lastHoverX / BAR_W))
    local targetUs = math.floor(p.length_us * ratio)
    media.setPosition(targetUs, p.bus, function(ok, err)
      if not ok then self:setStatus("Seek error: " .. tostring(err)) end
    end)
  end)
  cardCol:addChild(progWrap)

  local timeRow = Modal.splitRow(ht, 16, 8)
  self.posText = Modal.text(ht, "0:00", { color = colors.fg_muted })
  timeRow.left:addChild(self.posText)
  self.lenText = Modal.text(ht, "--:--", { color = colors.fg_muted })
  timeRow.right:addChild(self.lenText)
  cardCol:addChild(timeRow.el)

  m.body:addChild(card)

  -- 3. Transport Controls Row
  local ctrlWrap = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, CTRL_H))
    :commence()
  local ctrlRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
    :commence()
  ctrlRow:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  ctrlRow:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)

  local prevBtn = Modal.button(ht, "<<", {
    width = 56,
    height = CTRL_H,
    onClick = function() media.previous() end,
  })
  local back10Btn = Modal.button(ht, "-10s", {
    width = 58,
    height = CTRL_H,
    onClick = function() media.seek(-10000000) end,
  })
  local ppBtn, ppTxt = Modal.button(ht, "Play", {
    width = 112,
    height = CTRL_H,
    bg = colors.accent,
    hover = colors.accent_bright,
    active = colors.accent_alpha,
    fg = colors.fg_strong,
    onClick = function() media.playPause() end,
  })
  self.ppBtnText = ppTxt
  local fwd10Btn = Modal.button(ht, "+10s", {
    width = 58,
    height = CTRL_H,
    onClick = function() media.seek(10000000) end,
  })
  local nextBtn = Modal.button(ht, ">>", {
    width = 56,
    height = CTRL_H,
    onClick = function() media.next() end,
  })

  ctrlRow:addChild(prevBtn)
  ctrlRow:addChild(back10Btn)
  ctrlRow:addChild(ppBtn)
  ctrlRow:addChild(fwd10Btn)
  ctrlRow:addChild(nextBtn)
  ctrlWrap:addChild(ctrlRow)
  m.body:addChild(ctrlWrap)

  -- 4. Secondary Controls Row
  local extraWrap = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, EXTRA_H))
    :commence()
  local extraRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1))
    :commence()
  extraRow:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  extraRow:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)

  local shufBtn, shufTxt = Modal.button(ht, "Shuffle: --", {
    width = 104,
    height = EXTRA_H,
    onClick = function()
      media.toggleShuffle(nil, function(ok, err)
        if not ok then self:setStatus("Shuffle unsupported: " .. tostring(err)) end
      end)
    end,
  })
  self.shuffleBtnText = shufTxt

  local loopBtn, loopTxt = Modal.button(ht, "Loop: --", {
    width = 108,
    height = EXTRA_H,
    onClick = function()
      media.cycleLoop(nil, function(ok, err)
        if not ok then self:setStatus("Loop unsupported: " .. tostring(err)) end
      end)
    end,
  })
  self.loopBtnText = loopTxt

  local stopBtn = Modal.button(ht, "Stop", {
    width = 64,
    height = EXTRA_H,
    onClick = function() media.stop() end,
  })

  local raiseBtn = Modal.button(ht, "Focus", {
    width = 72,
    height = EXTRA_H,
    onClick = function()
      media.raise(nil, function(ok, err)
        if ok then self:close()
        else self:setStatus(tostring(err)) end
      end)
    end,
  })

  extraRow:addChild(shufBtn)
  extraRow:addChild(loopBtn)
  extraRow:addChild(stopBtn)
  extraRow:addChild(raiseBtn)
  extraWrap:addChild(extraRow)
  m.body:addChild(extraWrap)

  -- 5. Players Section
  self.playersHdrText = Modal.text(ht, "Players (0)", {
    color = colors.fg_muted,
    vcenter = false,
  })
  m.body:addChild(self.playersHdrText)

  self.playerList = Modal.scrollList(ht, m.body, {width = INNER_W, height = PLAYERS_H, gap = PLAYER_ROW_GAP})
  self.playerRows = {}
  self.makePlayerRow = function()
    local row = { bus = nil, active = false, hovered = false }
    local box = ht.RectangleBuilder.begin()
      :color(function()
        if not row.bus then return tileEmpty end
        return row.hovered and tileHover or tileBg
      end)
      :borderColor(function()
        if not row.bus then return tileEmpty end
        return row.active and borderAccent or borderSubtle
      end)
      :borderThickness(1)
      :rounding(5)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, self.playerList.width, PLAYER_ROW_H))
      :commence()

    local split = Modal.splitRow(ht, PLAYER_ROW_H, 8)
    split.el:setMargin(10)
    box:addChild(split.el)

    row.primary = ht.TextBuilder.begin()
      :text("")
      :color(function()
        if not row.bus then return colMuted end
        return row.active and colStrong or colSoft
      end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(self.playerList.width - 140, PLAYER_ROW_H))
      :commence()
    row.primary:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    split.left:addChild(row.primary)

    row.meta = ht.TextBuilder.begin()
      :text("")
      :color(function() return row.active and colAccent or colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    row.meta:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    split.right:addChild(row.meta)

    box:setReceivesMouse(true)
    box:setMouseEnter(function()
      if row.bus then
        row.hovered = true
        box:rebuild():commence()
      end
    end)
    box:setMouseLeave(function()
      if row.hovered then
        row.hovered = false
        box:rebuild():commence()
      end
    end)
    box:setMouseButton(function(btn, down)
      if btn == 1 and down and row.bus then
        media.selectPlayer(row.bus)
      end
    end)

    row.box = box
    self.playerList.column:addChild(box)
    return row
  end

  -- 6. Footer
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  self.statusText = Modal.text(ht, DEFAULT_HINT, { color = colors.fg_muted })
  footer.left:addChild(self.statusText)
  footer.right:addChild(Modal.text(ht, "Esc: close", { color = colors.fg_muted }))
  m.body:addChild(footer.el)

  m:open()
  self.unsub = media.subscribe(function()
    self:syncUI()
  end)
  media.refreshPosition()
  self:startTicker()
end

function MediaPanel:cleanup()
  if self.unsub then
    pcall(self.unsub)
    self.unsub = nil
  end
  if self.tickTimer then
    pcall(function() self.tickTimer:cancel() end)
    self.tickTimer = nil
  end
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  self.modal = nil
  self.playerRows, self.playerList, self.makePlayerRow = {}, nil, nil
end

function MediaPanel:close()
  if self.modal then
    local m = self.modal
    self.modal = nil
    m:close()
  end
  self:cleanup()
end

return MediaPanel
