-- Tray Context Menu: compact floating popup anchored under the clicked tray icon.
-- No header, no close button, no footer, no dim backdrop -- just the app's dbusmenu options.
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local tray = require("lib.tray")

local TrayMenu = {}
TrayMenu.__index = TrayMenu

local ANCHOR_ALL = 1 | 2 | 4 | 8
local LAYER_OVERLAY = 3
local KEY_ESCAPE = 0xff1b
local KEY_BACKSPACE = 0xff08

local PAD = 8
local GAP = 4
local ROW_H = 32
local SEP_H = 9
local MIN_W = 190
local MAX_W = 300
local MAX_H = 420

function TrayMenu.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    win = nil,
    card = nil,
    conns = {},
    opened = false,
    itemKey = nil,
    menuStack = {},
    anchor = nil,
  }, TrayMenu)
end

function TrayMenu:isOpen()
  return self.opened and self.win ~= nil
end

function TrayMenu:close()
  if not self.opened and not self.win then return end
  self.opened = false
  self.itemKey = nil
  self.menuStack = {}
  self.anchor = nil
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.conns = {}
  local win = self.win
  self.win = nil
  self.card = nil
  if win then pcall(function() win:close() end) end
end

-- Query logical cursor & monitor geometry from Hyprland for icon-aligned placement.
local function queryAnchor()
  local out = util.capture(
    "hyprctl repl 'local c=hl.get_cursor_pos(); local m=hl.get_monitor_at_cursor(); "
    .. "return string.format(\"%d %d %d %d %d %d %.4f\", math.floor(c.x), math.floor(c.y), "
    .. "math.floor(m.x), math.floor(m.y), math.floor(m.width), math.floor(m.height), m.scale or 1)' 2>/dev/null"
  )
  local cx, cy, mx, my, mw, mh, scale = out:match("(-?%d+)%s+(-?%d+)%s+(-?%d+)%s+(-?%d+)%s+(%d+)%s+(%d+)%s+([%d%.]+)")
  if not cx then return nil end
  scale = tonumber(scale) or 1
  if scale <= 0 then scale = 1 end
  return {
    x = tonumber(cx) - tonumber(mx),
    y = tonumber(cy) - tonumber(my),
    w = math.floor(tonumber(mw) / scale),
    h = math.floor(tonumber(mh) / scale),
  }
end

local function formatLabel(entry)
  local prefix = ""
  if entry.toggle_type == "checkmark" then
    prefix = (entry.toggle_state == 1) and "[x] " or "[ ] "
  elseif entry.toggle_type == "radio" then
    prefix = (entry.toggle_state == 1) and "(*) " or "( ) "
  end
  return prefix .. (entry.label ~= "" and entry.label or "(item)")
end

local function measureMenu(entries, hasBack, maxH)
  local maxChars = hasBack and 8 or 12
  local contentH = 0
  local count = 0

  if hasBack then
    contentH = contentH + ROW_H
    count = count + 1
  end

  for _, e in ipairs(entries) do
    if count > 0 then contentH = contentH + GAP end
    if e.type == "separator" then
      contentH = contentH + SEP_H
    else
      local lbl = formatLabel(e)
      local len = #lbl + (e.has_submenu and 3 or 0)
      if len > maxChars then maxChars = len end
      contentH = contentH + ROW_H
    end
    count = count + 1
  end

  if count == 0 then contentH = ROW_H end

  local estW = math.max(MIN_W, math.min(MAX_W, maxChars * 7 + 36))
  local needScroll = (contentH + PAD * 2) > maxH
  local cardH = needScroll and maxH or (contentH + PAD * 2)
  return estW, cardH, needScroll
end

function TrayMenu:computePos(cardW, cardH)
  local bar = self.app.config.bar or {}
  local pos = bar.position or "top"
  local barSize = bar.size or 32
  local m = bar.margin or {}
  local a = self.anchor or { x = 200, y = barSize, w = 1920, h = 1080 }
  local edge = 6
  local x, y

  if pos == "top" then
    x = math.floor(a.x - cardW / 2)
    y = barSize + (m.top or 0) + 4
  elseif pos == "bottom" then
    x = math.floor(a.x - cardW / 2)
    y = a.h - barSize - (m.bottom or 0) - cardH - 4
  elseif pos == "left" then
    x = barSize + (m.left or 0) + 4
    y = math.floor(a.y - cardH / 2)
  else
    x = a.w - barSize - (m.right or 0) - cardW - 4
    y = math.floor(a.y - cardH / 2)
  end

  x = math.max(edge, math.min(a.w - cardW - edge, x))
  y = math.max(edge, math.min(a.h - cardH - edge, y))
  return x, y
end

function TrayMenu:pushSubmenu(item, entry)
  local children = (entry.children and #entry.children > 0) and entry.children or tray.getMenu(item, entry.id)
  if not children then return end
  self.menuStack[#self.menuStack + 1] = { item = item, entries = children }
  self:render()
end

function TrayMenu:popMenu()
  if #self.menuStack > 1 then
    self.menuStack[#self.menuStack] = nil
    self:render()
  else
    self:close()
  end
end

function TrayMenu:render()
  if not self:isOpen() then return end
  local ht = self.ctx.ht
  local frame = self.menuStack[#self.menuStack]
  if not frame then self:close(); return end

  local entries = frame.entries or {}
  local hasBack = #self.menuStack > 1
  local maxH = self.anchor and math.min(MAX_H, self.anchor.h - 60) or MAX_H
  local cardW, cardH, needScroll = measureMenu(entries, hasBack, maxH)
  local x, y = self:computePos(cardW, cardH)
  local rowW = cardW - PAD * 2 - (needScroll and 10 or 0)

  -- Rebuild card geometry & position
  local cardBg = util.hex(ht, colors.sec_bg)
  local cardBorder = util.hex(ht, colors.border)
  pcall(function() self.backdrop:clearChildren() end)

  self.card = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, cardW, cardH))
    :commence()
  self.card:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.card:setAbsolutePosition(ht.vec2(x, y))
  self.card:setReceivesMouse(true)
  self.card:setMouseButton(function() end)
  self.backdrop:addChild(self.card)

  local container
  if needScroll then
    local scroll = ht.ScrollAreaBuilder.begin()
      :scrollY(true)
      :showScrollbar(true)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    scroll:setMargin(PAD)
    self.card:addChild(scroll)

    container = ht.ColumnLayoutBuilder.begin()
      :gap(GAP)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0))
      :commence()
    scroll:addChild(container)
  else
    container = ht.ColumnLayoutBuilder.begin()
      :gap(GAP)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    container:setMargin(PAD)
    self.card:addChild(container)
  end

  local rowBg = util.hex(ht, colors.transparent)
  local rowHov = util.hex(ht, colors.hover)
  local rowAct = util.hex(ht, colors.pressed)
  local sepCol = util.hex(ht, colors.border)
  local fgNorm = util.hex(ht, colors.fg)
  local fgMuted = util.hex(ht, colors.muted)

  local function addOption(labelText, opts)
    opts = opts or {}
    local enabled = opts.enabled ~= false
    local hovered, pressed = false, false

    local row = ht.RectangleBuilder.begin()
      :color(function()
        if not enabled then return rowBg end
        if pressed then return rowAct end
        return hovered and rowHov or rowBg
      end)
      :borderThickness(0)
      :rounding(theme.from(self.ctx))
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, rowW, ROW_H))
      :commence()
    pcall(function() row:animateColor(ht.Animation.Fast) end)

    local inner = ht.NullBuilder.begin()
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    inner:setMargin(8)
    row:addChild(inner)

    local lblCol = opts.muted and fgMuted or (enabled and fgNorm or fgMuted)
    local lbl = ht.TextBuilder.begin()
      :text(labelText)
      :color(function() return lblCol end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(rowW - (opts.arrow and 28 or 16), 18))
      :commence()
    lbl:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    lbl:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
    inner:addChild(lbl)

    if opts.arrow then
      local arr = ht.TextBuilder.begin()
        :text(">")
        :color(function() return fgMuted end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :commence()
      arr:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      arr:setPositionFlag(ht.HT_POSITION_FLAG_RIGHT | ht.HT_POSITION_FLAG_VCENTER, true)
      inner:addChild(arr)
    end

    if enabled and opts.onClick then
      row:setReceivesMouse(true)
      row:setMouseEnter(function()
        hovered = true
        row:rebuild():commence()
      end)
      row:setMouseLeave(function()
        hovered = false
        pressed = false
        row:rebuild():commence()
      end)
      row:setMouseButton(function(btn, down)
        if btn ~= 1 then return end
        pressed = down and true or false
        row:rebuild():commence()
        if down then opts.onClick() end
      end)
    end

    container:addChild(row)
  end

  if hasBack then
    addOption("< Back", {
      muted = true,
      onClick = function() self:popMenu() end,
    })
  end

  if #entries == 0 then
    addOption("(Empty)", { enabled = false })
  else
    for _, entry in ipairs(entries) do
      if entry.type == "separator" then
        local wrap = ht.NullBuilder.begin()
          :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, rowW, SEP_H))
          :commence()
        local line = ht.RectangleBuilder.begin()
          :color(function() return sepCol end)
          :borderThickness(0)
          :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, rowW - 8, 1))
          :commence()
        line:setPositionMode(ht.HT_POSITION_ABSOLUTE)
        line:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
        wrap:addChild(line)
        container:addChild(wrap)
      else
        addOption(formatLabel(entry), {
          enabled = entry.enabled ~= false,
          arrow = entry.has_submenu,
          onClick = function()
            if entry.has_submenu then
              self:pushSubmenu(frame.item, entry)
            else
              tray.clickMenuItem(frame.item, entry.id)
              self:close()
            end
          end,
        })
      end
    end
  end

  self.backdrop:forceReposition()
end

function TrayMenu:toggleItemMenu(output, item)
  if not item or not item.menu or item.menu == "" then return end
  if self:isOpen() and self.itemKey == item.key then
    self:close()
    return
  end
  self:showItemMenu(output, item)
end

function TrayMenu:showItemMenu(output, item)
  if not item or not item.menu or item.menu == "" then return end
  local entries = tray.getMenu(item, 0)
  if not entries then return end
  if self:isOpen() then self:close() end

  local ht = self.ctx.ht
  self.anchor = queryAnchor()
  self.itemKey = item.key
  self.menuStack = { { item = item, entries = entries } }

  self.win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :appTitle("ht-tray-menu")
    :appClass("ht-tray-menu")
    :preferredOutput(output)
    :preferredSize(ht.vec2(0, 0))
    :layer(LAYER_OVERLAY)
    :anchor(ANCHOR_ALL)
    :exclusiveZone(-1)
    :kbInteractive(1)
    :commence())

  local transparent = util.hex(ht, colors.transparent)
  self.backdrop = ht.RectangleBuilder.begin()
    :color(function() return transparent end)
    :borderThickness(0)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  self.backdrop:setReceivesMouse(true)
  self.backdrop:setMouseButton(function(_, down)
    if down then self:close() end
  end)
  self.win:root():addChild(self.backdrop)

  self.conns[#self.conns + 1] = self.win:onKeyboardKey(function(ev)
    if not ev.down then return end
    if ev.xkbKeysym == KEY_ESCAPE then
      self:close()
    elseif ev.xkbKeysym == KEY_BACKSPACE then
      self:popMenu()
    end
  end)
  self.conns[#self.conns + 1] = self.win:onLayerClosed(function() self:close() end)
  if output then
    self.conns[#self.conns + 1] = output:onRemoved(function() self:close() end)
  end

  self.opened = true
  self.win:open()
  self:render()
end

return TrayMenu
