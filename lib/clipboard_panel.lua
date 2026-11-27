-- Clipboard Panel: scrollable clipboard history modal built on lib/modal.lua.
-- Shows text and image copies with inline previews, one-click copy, search/filter,
-- and per-item delete (plus two-click Clear All confirmation).
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local clipboard = require("lib.clipboard")

local ClipboardPanel = {}
ClipboardPanel.__index = ClipboardPanel

local ROW_H = 66
local ROW_GAP = 6
local PAD = 22
local GAP = 12

local HEADER_H = 38
local FILTER_H = 32
local FOOTER_H = 28

local MODAL_W = 860
local MODAL_H = 680
local INNER_W = MODAL_W - PAD * 2 -- 816
local CONTENT_W = INNER_W - 12 -- 804
local LIST_H = MODAL_H - PAD * 2 - GAP * 3 - HEADER_H - FILTER_H - FOOTER_H -- 502

local PREVIEW_W = 88
local PREVIEW_H = 54
local DEL_W = 54
local TEXT_W = CONTENT_W - PREVIEW_W - DEL_W - 44

local DEFAULT_HINT = "Click: copy & close  |  Right-click: copy  |  PageUp/PageDown  |  Esc: close"

function ClipboardPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    output = nil,
    tab = "all", -- "all" | "text" | "image"
    query = "",
    listView = nil,
    clearArmed = false,
    clearTimer = nil,
    statusTimer = nil,
    statusGen = 0,
  }, ClipboardPanel)
end

function ClipboardPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function ClipboardPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function ClipboardPanel:setStatus(msg, ttlMs)
  self.statusGen = (self.statusGen or 0) + 1
  local gen = self.statusGen
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  if self:isOpen() and self.statusText then
    pcall(function()
      self.statusText:rebuild():text(msg or DEFAULT_HINT):commence()
    end)
  end
  if msg and self:isOpen() then
    self.statusTimer = self.ctx.backend:addTimer(ttlMs or 2500, function()
      self.statusTimer = nil
      if self.statusGen == gen and self:isOpen() and self.statusText then
        pcall(function()
          self.statusText:rebuild():text(DEFAULT_HINT):commence()
        end)
      end
    end)
  end
end

function ClipboardPanel:resetClearArm()
  self.clearArmed = false
  if self.clearTimer then
    pcall(function() self.clearTimer:cancel() end)
    self.clearTimer = nil
  end
  if self:isOpen() and self.clearBtnTxt then
    pcall(function()
      self.clearBtnTxt:rebuild():text("Clear"):commence()
      self.clearBtnBox:rebuild():commence()
    end)
  end
end

function ClipboardPanel:filteredItems(st)
  local list = st.items or {}
  local q = self.query
  local tab = self.tab
  if tab == "all" and q == "" then return list end
  local out = {}
  for _, item in ipairs(list) do
    local kindOk = (tab == "all") or (item.kind == tab)
    local qOk = (q == "") or (item.search and item.search:find(q, 1, true) ~= nil)
    if kindOk and qOk then
      out[#out + 1] = item
    end
  end
  return out
end

function ClipboardPanel:countByKind(st)
  local total, texts, images = 0, 0, 0
  for _, item in ipairs(st.items or {}) do
    total = total + 1
    if item.kind == "image" then
      images = images + 1
    else
      texts = texts + 1
    end
  end
  return total, texts, images
end

function ClipboardPanel:setTab(t)
  if self.tab == t then return end
  self.tab = t
  self:syncUI(true)
end

function ClipboardPanel:copyItem(item, closeAfter)
  if not item then return end
  clipboard.copy(item.id, function(ok, err)
    if not ok then
      self:setStatus("Copy failed: " .. tostring(err))
      return
    end
    if closeAfter then
      self:close()
    else
      self:setStatus("Copied to clipboard")
    end
  end)
end

function ClipboardPanel:deleteItem(item)
  if not item then return end
  if clipboard.delete(item.id) then
    self:setStatus("Deleted entry")
  end
end

function ClipboardPanel:syncUI(resetScroll)
  if not self:isOpen() or not self.listView then return end
  local ht = self.ctx.ht
  local st = clipboard.get()
  local total, texts, images = self:countByKind(st)

  -- 1. Tabs
  self.tabAll.active = (self.tab == "all")
  self.tabAll.txt:rebuild():text("All (" .. total .. ")"):commence()
  self.tabAll.box:rebuild():commence()

  self.tabText.active = (self.tab == "text")
  self.tabText.txt:rebuild():text("Text (" .. texts .. ")"):commence()
  self.tabText.box:rebuild():commence()

  self.tabImages.active = (self.tab == "image")
  self.tabImages.txt:rebuild():text("Images (" .. images .. ")"):commence()
  self.tabImages.box:rebuild():commence()

  -- 2. Scrollable list
  local prevScrollY = 0
  if not resetScroll and self.listView.scroll then
    prevScrollY = self.listView.scroll:getCurrentScroll().y
  end

  local items = self:filteredItems(st)
  local col = self.listView.column
  col:clearChildren()

  local colSurf = util.hex(ht, colors.surface)
  local colSurfAct = util.hex(ht, colors.surface_active)
  local colAccentBright = util.hex(ht, colors.accent_bright)
  local colDanger = util.hex(ht, colors.danger_hover)
  local colBorderSubtle = util.hex(ht, colors.border_subtle)
  local colBorderHov = util.hex(ht, colors.border_hover)
  local colTransparent = util.hex(ht, colors.transparent)
  local colFg = util.hex(ht, colors.fg)
  local colStrong = util.hex(ht, colors.fg_strong)
  local colSoft = util.hex(ht, colors.fg_soft)
  local colMuted = util.hex(ht, colors.fg_muted)
  local colTile = util.hex(ht, colors.tile)
  local colTileHov = util.hex(ht, colors.tile_hover)
  local colDeep = util.hex(ht, colors.bg_deep)

  if #items == 0 then
    local emptyBox = ht.RectangleBuilder.begin()
      :color(function() return colTransparent end)
      :borderThickness(0)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROW_H))
      :commence()

    local textCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, CONTENT_W - 16, 0))
      :commence()
    textCol:setMargin(8)
    textCol:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local l1, l2
    if not st.available then
      l1 = "Clipboard unavailable"
      l2 = st.last_error or "Install wl-clipboard (wl-paste / wl-copy)"
    elseif self.query ~= "" then
      l1 = "No matching clipboard entries"
      l2 = "Try a different search term or switch filter tabs"
    else
      l1 = "Clipboard history is empty"
      l2 = "Copy any text or image to see it appear here"
    end

    textCol:addChild(ht.TextBuilder.begin()
      :text(l1)
      :color(function() return colStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(l2)
      :color(function() return colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence())

    emptyBox:addChild(textCol)
    col:addChild(emptyBox)
    Modal.scrollTo(self.listView, 0)
    return
  end

  local imgSize = ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, PREVIEW_W, PREVIEW_H)

  for _, item in ipairs(items) do
    local isActive = st.current_hash ~= nil and item.hash == st.current_hash
    local hovered, delHovered, delPressed = false, false, false

    local box = ht.RectangleBuilder.begin()
      :color(function()
        if isActive then return colSurfAct end
        return hovered and colTileHov or colTile
      end)
      :borderColor(function()
        if isActive then return colAccentBright end
        return hovered and colBorderHov or colBorderSubtle
      end)
      :borderThickness(1)
      :rounding(6)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROW_H))
      :commence()

    local inner = Modal.splitRow(ht, ROW_H, 10)
    inner.el:setMargin(6)
    box:addChild(inner.el)

    -- Preview box (image thumbnail or TXT/IMG badge)
    local previewBox = ht.RectangleBuilder.begin()
      :color(function() return colDeep end)
      :borderColor(function() return colBorderSubtle end)
      :borderThickness(1)
      :rounding(4)
      :size(imgSize)
      :commence()
    previewBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local thumb = (item.kind == "image") and clipboard.thumbPath(item) or nil
    if thumb then
      local img = ht.ImageBuilder.begin()
        :path(thumb)
        :fitMode(ht.IMAGE_FIT_MODE_CONTAIN)
        :rounding(4)
        :size(imgSize)
        :commence()
      previewBox:addChild(img)
    else
      local badgeStr = (item.kind == "image") and "IMG" or "TXT"
      local badgeTxt = ht.TextBuilder.begin()
        :text(badgeStr)
        :color(function() return colMuted end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :commence()
      badgeTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      badgeTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
      previewBox:addChild(badgeTxt)
    end
    inner.left:addChild(previewBox)

    -- Text summary column
    local l1, l2, metaStr
    if item.kind == "image" then
      local fmt = (item.mime:match("image/(.+)") or "img"):upper()
      l1 = (item.width and item.width > 0 and item.height and item.height > 0)
        and string.format("%s  %dx%d", fmt, item.width, item.height)
        or (fmt .. " image")
      l2 = item.mime
      local metaParts = {}
      if isActive then metaParts[#metaParts + 1] = "Active" end
      metaParts[#metaParts + 1] = clipboard.formatBytes(item.bytes)
      metaParts[#metaParts + 1] = clipboard.formatAge(item.timestamp)
      metaStr = table.concat(metaParts, "  |  ")
    else
      local lineCount
      l1, l2, lineCount = clipboard.textPreviewLines(item, 72)
      local metaParts = {}
      if isActive then metaParts[#metaParts + 1] = "Active" end
      metaParts[#metaParts + 1] = clipboard.formatBytes(item.bytes)
      if lineCount > 1 then
        metaParts[#metaParts + 1] = string.format("%d lines", lineCount)
      end
      metaParts[#metaParts + 1] = clipboard.formatAge(item.timestamp)
      metaStr = table.concat(metaParts, "  |  ")
    end

    local textCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, TEXT_W, 0))
      :commence()
    textCol:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    textCol:addChild(ht.TextBuilder.begin()
      :text(l1)
      :color(function() return colStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :clampSize(ht.vec2(TEXT_W, 18))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(l2)
      :color(function() return colSoft end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(TEXT_W, 16))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(metaStr)
      :color(function() return colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(TEXT_W, 15))
      :commence())

    inner.left:addChild(textCol)

    -- Delete button
    local delBox = ht.RectangleBuilder.begin()
      :color(function()
        if delPressed then return colDanger end
        return delHovered and colDanger or colSurf
      end)
      :borderColor(function() return colBorderSubtle end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, DEL_W, 28))
      :commence()
    delBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local delTxt = ht.TextBuilder.begin()
      :text("Del")
      :color(function() return colFg end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    delTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    delTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    delBox:addChild(delTxt)
    inner.right:addChild(delBox)

    delBox:setReceivesMouse(true)
    delBox:setMouseEnter(function()
      delHovered = true
      delBox:rebuild():commence()
    end)
    delBox:setMouseLeave(function()
      delHovered = false
      delPressed = false
      delBox:rebuild():commence()
    end)
    delBox:setMouseButton(function(btn, down)
      if btn ~= 1 then return end
      delPressed = down and true or false
      delBox:rebuild():commence()
      if down then self:deleteItem(item) end
    end)

    box:setReceivesMouse(true)
    box:setMouseEnter(function()
      hovered = true
      box:rebuild():commence()
    end)
    box:setMouseLeave(function()
      hovered = false
      box:rebuild():commence()
    end)
    box:setMouseButton(function(btn, down)
      if not down then return end
      if btn == 1 then
        self:copyItem(item, true)
      elseif btn == 2 then
        self:copyItem(item, false)
      end
    end)

    col:addChild(box)
  end

  Modal.scrollTo(self.listView, resetScroll and 0 or prevScrollY)
end

function ClipboardPanel:makeTabButton(label, width, onClick)
  local ht = self.ctx.ht
  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.surface_hover)
  local colAccent = util.hex(ht, colors.accent)
  local colAccentBright = util.hex(ht, colors.accent_bright)
  local colBorder = util.hex(ht, colors.border_subtle)
  local colFg = util.hex(ht, colors.fg)
  local colStrong = util.hex(ht, colors.fg_strong)

  local tab = { active = false, hovered = false }
  local box = ht.RectangleBuilder.begin()
    :color(function()
      if tab.active then return colAccent end
      return tab.hovered and colSurfHov or colSurf
    end)
    :borderColor(function()
      return tab.active and colAccentBright or colBorder
    end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, 28))
    :commence()

  local txt = ht.TextBuilder.begin()
    :text(label)
    :color(function() return tab.active and colStrong or colFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  txt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  box:addChild(txt)

  box:setReceivesMouse(true)
  box:setMouseEnter(function()
    tab.hovered = true
    box:rebuild():commence()
  end)
  box:setMouseLeave(function()
    tab.hovered = false
    box:rebuild():commence()
  end)
  box:setMouseButton(function(btn, down)
    if btn == 1 and down and onClick then onClick() end
  end)

  tab.box = box
  tab.txt = txt
  return tab
end

function ClipboardPanel:show(output)
  if self:isOpen() then return end
  self.output = output
  self.query = ""
  self.clearArmed = false

  local ht = self.ctx.ht
  local T = Modal.THEME

  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-clipboard",
    namespace = "ht-clipboard",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      if ev.xkbKeysym == Modal.KEY.PAGE_DOWN then
        if self.listView then Modal.scrollPage(self.listView, 1) end
      elseif ev.xkbKeysym == Modal.KEY.PAGE_UP then
        if self.listView then Modal.scrollPage(self.listView, -1) end
      end
    end,
    on_close = function()
      self:cleanup()
    end,
  })
  self.modal = m

  -- 1. Header: title + search box on left; Clear + X on right
  local header = Modal.splitRow(ht, HEADER_H, 10)
  m.body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Clipboard", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))

  self.searchBox = ht.TextboxBuilder.begin()
    :placeholder("Search copies...")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt)
      self.query = (txt or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
      self:syncUI(true)
    end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 460, 32))
    :commence()
  self.searchBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  header.left:addChild(self.searchBox)

  local colSurf = util.hex(ht, colors.surface)
  local colSurfHov = util.hex(ht, colors.surface_hover)
  local colDanger = util.hex(ht, colors.danger_hover)
  local colBorder = util.hex(ht, colors.border)
  local colFg = util.hex(ht, colors.fg)
  local colStrong = util.hex(ht, colors.fg_strong)

  local clearHovered = false
  self.clearBtnBox = ht.RectangleBuilder.begin()
    :color(function()
      if self.clearArmed then return colDanger end
      return clearHovered and colSurfHov or colSurf
    end)
    :borderColor(function() return colBorder end)
    :borderThickness(1)
    :rounding(4)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 82, 30))
    :commence()
  self.clearBtnTxt = ht.TextBuilder.begin()
    :text("Clear")
    :color(function() return self.clearArmed and colStrong or colFg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  self.clearBtnTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.clearBtnTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  self.clearBtnBox:addChild(self.clearBtnTxt)
  self.clearBtnBox:setReceivesMouse(true)
  self.clearBtnBox:setMouseEnter(function()
    clearHovered = true
    self.clearBtnBox:rebuild():commence()
  end)
  self.clearBtnBox:setMouseLeave(function()
    clearHovered = false
    self.clearBtnBox:rebuild():commence()
  end)
  self.clearBtnBox:setMouseButton(function(btn, down)
    if btn ~= 1 or not down then return end
    if not self.clearArmed then
      self.clearArmed = true
      self.clearBtnTxt:rebuild():text("Confirm?"):commence()
      self.clearBtnBox:rebuild():commence()
      self:setStatus("Click Confirm? again within 3s to clear all history", 3000)
      if self.clearTimer then pcall(function() self.clearTimer:cancel() end) end
      self.clearTimer = self.ctx.backend:addTimer(3000, function()
        self.clearTimer = nil
        self:resetClearArm()
      end)
    else
      self:resetClearArm()
      clipboard.clear()
      self:setStatus("Clipboard history cleared")
    end
  end)
  header.right:addChild(self.clearBtnBox)

  local closeBtn = Modal.button(ht, "X", {
    width = 30,
    height = 30,
    hover = T.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Filter bar
  local filterRow = ht.RowLayoutBuilder.begin()
    :gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, FILTER_H))
    :commence()
  m.body:addChild(filterRow)

  self.tabAll = self:makeTabButton("All (0)", 94, function() self:setTab("all") end)
  self.tabText = self:makeTabButton("Text (0)", 94, function() self:setTab("text") end)
  self.tabImages = self:makeTabButton("Images (0)", 106, function() self:setTab("image") end)
  filterRow:addChild(self.tabAll.box)
  filterRow:addChild(self.tabText.box)
  filterRow:addChild(self.tabImages.box)

  -- 3. Native scrollable list
  self.listView = Modal.scrollList(ht, m.body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

  -- 4. Footer: status hint
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(footer.el)

  self.statusText = Modal.text(ht, DEFAULT_HINT, { color = T.muted })
  footer.left:addChild(self.statusText)

  m:open()
  self:syncUI(true)
  self.unsub = clipboard.subscribe(function()
    if self:isOpen() then self:syncUI(false) end
  end)
  pcall(function() self.searchBox:focus(true) end)
end

function ClipboardPanel:cleanup()
  if self.unsub then
    self.unsub()
    self.unsub = nil
  end
  self.statusGen = (self.statusGen or 0) + 1
  if self.statusTimer then
    pcall(function() self.statusTimer:cancel() end)
    self.statusTimer = nil
  end
  if self.clearTimer then
    pcall(function() self.clearTimer:cancel() end)
    self.clearTimer = nil
  end
  self.clearArmed = false
  self.listView = nil
  self.modal = nil
end

function ClipboardPanel:close()
  if self.modal then
    local m = self.modal
    self:cleanup()
    m:close()
  end
end

return ClipboardPanel
