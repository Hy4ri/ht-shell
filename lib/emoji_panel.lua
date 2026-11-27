-- Emoji Picker Panel: continuous virtualized emoji grid with live search, category tabs,
-- recents, keyboard navigation, and hover/selection preview, built on lib/modal.lua.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local emoji = require("lib.emoji")

local EmojiPanel = {}
EmojiPanel.__index = EmojiPanel

local COLS = 12
local TILE_W = 58
local TILE_H = 54
local GRID_GAP = 6
local ROW_STRIDE = TILE_H + GRID_GAP
local SCROLL_GAP = 12
local PAD = 20
local GAP = 10

local HEADER_H = 36
local TABS_H = 30
local SCROLL_H = 420
local PREVIEW_H = 30
local FOOTER_H = 30

local POOL_ROWS = math.ceil(SCROLL_H / ROW_STRIDE) + 2 -- 9 pooled rows (108 tiles max)

local CONTENT_W = COLS * TILE_W + (COLS - 1) * GRID_GAP -- 762
local SCROLL_W = CONTENT_W + SCROLL_GAP -- 774
local MODAL_W = SCROLL_W + PAD * 2 -- 814
local MODAL_H = PAD * 2 + GAP * 4 + HEADER_H + TABS_H + SCROLL_H + PREVIEW_H + FOOTER_H -- 626

local DEFAULT_HINT = "Click: copy & close  |  Right: copy  |  Mid: type  |  Arrows/Enter  |  Tab: category"

local TAB_DEFS = {
  { id = "recent",     label = "Recent",   width = 62 },
  { id = "all",        label = "All",      width = 42 },
  { id = "smileys",    label = "Smileys",  width = 68 },
  { id = "people",     label = "People",   width = 64 },
  { id = "nature",     label = "Nature",   width = 64 },
  { id = "food",       label = "Food",     width = 56 },
  { id = "travel",     label = "Travel",   width = 62 },
  { id = "activities", label = "Activity", width = 68 },
  { id = "objects",    label = "Objects",  width = 68 },
  { id = "symbols",    label = "Symbols",  width = 72 },
  { id = "flags",      label = "Flags",    width = 64 },
}

function EmojiPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    output = nil,
    tab = "all",
    query = "",
    filtered = {},
    firstRow = 1,
    selectedIdx = 1,
    hoveredTile = nil,
    tabs = {},
    rows = {},
    scrollView = nil,
    scrollWatcher = nil,
    topSpacer = nil,
    bottomSpacer = nil,
    statusTimer = nil,
    statusGen = 0,
  }, EmojiPanel)
end

function EmojiPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function EmojiPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function EmojiPanel:setStatus(msg, ttlMs)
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
    self.statusTimer = self.ctx.backend:addTimer(ttlMs or 2200, function()
      self.statusTimer = nil
      if self.statusGen == gen and self:isOpen() and self.statusText then
        pcall(function()
          self.statusText:rebuild():text(DEFAULT_HINT):commence()
        end)
      end
    end)
  end
end

function EmojiPanel:totalRows()
  if #self.filtered == 0 then return 0 end
  return math.ceil(#self.filtered / COLS)
end

function EmojiPanel:updatePreview(item)
  if not self:isOpen() or not self.previewText then return end
  local txt
  if item then
    if item.k and item.k ~= "" then
      local kws = item.k:gsub(" ", ", ")
      if #kws > 68 then kws = kws:sub(1, 65) .. "..." end
      txt = string.format("%s  %s  |  %s", item.e, item.n, kws)
    else
      txt = string.format("%s  %s", item.e, item.n)
    end
  elseif self.query ~= "" then
    txt = "No matching emojis for \"" .. self.query .. "\""
  elseif self.tab == "recent" then
    txt = "No recent emojis yet. Pick any emoji to add it here"
  else
    txt = "Select an emoji"
  end
  self.previewText:rebuild():text(txt):commence()
end

function EmojiPanel:renderHeaderAndTabs()
  for _, tab in ipairs(self.tabs) do
    local active = (self.query == "") and (self.tab == tab.id)
    if tab.active ~= active then
      tab.active = active
      tab.box:rebuild():commence()
    end
  end

  local n = #self.filtered
  local total = #emoji.all()
  if self.countText then
    local txt = (n == total) and tostring(total) or string.format("%d / %d", n, total)
    self.countText:rebuild():text(txt):commence()
  end
end

function EmojiPanel:renderPool(force)
  if not self:isOpen() or not self.scrollView then return end
  local ht = self.ctx.ht
  local totalR = self:totalRows()
  local maxFirst = math.max(1, totalR - POOL_ROWS + 1)
  local firstRow = math.max(1, math.min(maxFirst, self.firstRow))

  if not force and firstRow == self.lastRenderedFirstRow then
    return
  end
  self.firstRow = firstRow
  self.lastRenderedFirstRow = firstRow

  local topPad = (totalR == 0) and 0 or math.max(0, (firstRow - 1) * ROW_STRIDE)
  local lastRow = math.min(totalR, firstRow + POOL_ROWS - 1)
  local bottomPad = (totalR == 0) and 0 or math.max(0, (totalR - lastRow) * ROW_STRIDE)

  self.topSpacer:rebuild()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, topPad))
    :commence()
  self.bottomSpacer:rebuild()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, bottomPad))
    :commence()

  Modal.mountPooledRows(self.scrollView, self.rows, self.topSpacer, self.bottomSpacer, totalR)
  for r = 1, POOL_ROWS do
    local rowObj = self.rows[r]
    local absRow = firstRow + r - 1
    local rowActive = (absRow >= 1 and absRow <= totalR)
    for c = 1, COLS do
      local tile = rowObj.tiles[c]
      local absIdx = (absRow - 1) * COLS + c
      local item = rowActive and self.filtered[absIdx] or nil
      local newSel = (item ~= nil) and (absIdx == self.selectedIdx)
      if force or tile.item ~= item or tile.selected ~= newSel or tile.hovered then
        tile.item = item
        tile.absIdx = absIdx
        tile.hovered = false
        tile.selected = newSel
        tile.glyph:rebuild():text(item and item.e or ""):commence()
        tile.box:rebuild():commence()
      end
    end
  end

  local previewItem = (self.selectedIdx >= 1 and self.filtered[self.selectedIdx]) or self.filtered[1]
  self:updatePreview(previewItem)
end

function EmojiPanel:onScroll(y)
  local totalR = self:totalRows()
  if totalR == 0 then return end
  local firstRow = math.max(1, math.floor(math.max(0, y) / ROW_STRIDE) + 1)
  local maxFirst = math.max(1, totalR - POOL_ROWS + 1)
  firstRow = math.min(maxFirst, firstRow)
  if firstRow ~= self.firstRow then
    self.firstRow = firstRow
    self:renderPool(false)
  end
end

function EmojiPanel:refreshFiltered(preserveScroll)
  self.filtered = emoji.search(self.query, self.tab)
  self.hoveredTile = nil
  if preserveScroll and self.scrollView then
    local n = #self.filtered
    if n == 0 then
      self.selectedIdx = 0
    elseif self.selectedIdx < 1 or self.selectedIdx > n then
      self.selectedIdx = 1
    end
  else
    self.firstRow = 1
    self.selectedIdx = #self.filtered > 0 and 1 or 0
    if self.scrollView then
      Modal.scrollTo(self.scrollView, 0)
    end
  end
  self:renderHeaderAndTabs()
  self:renderPool(true)
end

function EmojiPanel:applyFilter(q)
  local norm = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if norm == self.query then return end
  self.query = norm
  self:refreshFiltered(false)
end

function EmojiPanel:setTab(tabId)
  if self.tab == tabId and self.query == "" then return end
  self.tab = tabId
  self:refreshFiltered(false)
end

function EmojiPanel:cycleTab(delta)
  local cur = 1
  for i, def in ipairs(TAB_DEFS) do
    if def.id == self.tab then cur = i; break end
  end
  local nxt = ((cur - 1 + delta) % #TAB_DEFS) + 1
  self:setTab(TAB_DEFS[nxt].id)
end

function EmojiPanel:restyleSelection(oldIdx, newIdx)
  for r = 1, POOL_ROWS do
    local rowObj = self.rows[r]
    for c = 1, COLS do
      local tile = rowObj.tiles[c]
      if tile.absIdx == oldIdx or tile.absIdx == newIdx then
        local shouldSel = (tile.item ~= nil) and (tile.absIdx == newIdx)
        if tile.selected ~= shouldSel then
          tile.selected = shouldSel
          tile.box:rebuild():commence()
        end
      end
    end
  end
end

function EmojiPanel:moveSelection(delta)
  local n = #self.filtered
  if n == 0 then return end
  local cur = self.selectedIdx
  if cur < 1 or cur > n then cur = 1 end
  local nxt = math.max(1, math.min(n, cur + delta))
  if nxt == cur then return end
  self.selectedIdx = nxt

  local targetRow = math.floor((nxt - 1) / COLS) + 1
  if self.scrollView then
    Modal.revealRow(self.scrollView, targetRow, TILE_H, GRID_GAP)
    local y = self.scrollView.scroll:getCurrentScroll().y
    local firstRow = math.max(1, math.floor(math.max(0, y) / ROW_STRIDE) + 1)
    local maxFirst = math.max(1, self:totalRows() - POOL_ROWS + 1)
    firstRow = math.min(maxFirst, firstRow)
    if firstRow ~= self.firstRow then
      self.firstRow = firstRow
      self:renderPool(false)
      return
    end
  end

  self:restyleSelection(cur, nxt)
  self:updatePreview(self.filtered[self.selectedIdx])
end

function EmojiPanel:pickItem(item, mode)
  if not item then return end
  if mode == "type" then
    emoji.typeEmoji(item)
    self:close()
  elseif mode == "keep" then
    emoji.copy(item)
    self:setStatus(string.format("Copied %s  (%s)", item.e, item.n))
    if self.tab == "recent" and self.query == "" then
      self:refreshFiltered(true)
    end
  else
    emoji.copy(item)
    self:close()
  end
end

function EmojiPanel:show(output)
  if self:isOpen() then self:close() end
  local ht = self.ctx.ht
  local T = Modal.THEME
  self.output = output
  self.query = ""
  self.tab = (#emoji.recents() > 0) and "recent" or "all"
  self.filtered = emoji.search("", self.tab)
  self.firstRow = 1
  self.lastRenderedFirstRow = nil
  self.selectedIdx = #self.filtered > 0 and 1 or 0
  self.hoveredTile = nil
  self.tabs = {}
  self.rows = {}

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "ht-emoji-picker",
    namespace = "ht-emoji-picker",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      local k = ev.xkbKeysym
      if k == Modal.KEY.PAGE_UP then
        if self.scrollView then Modal.scrollPage(self.scrollView, -1) end
      elseif k == Modal.KEY.PAGE_DOWN then
        if self.scrollView then Modal.scrollPage(self.scrollView, 1) end
      elseif k == Modal.KEY.LEFT then
        self:moveSelection(-1)
      elseif k == Modal.KEY.RIGHT then
        self:moveSelection(1)
      elseif k == Modal.KEY.UP then
        self:moveSelection(-COLS)
      elseif k == Modal.KEY.DOWN then
        self:moveSelection(COLS)
      elseif k == Modal.KEY.TAB then
        self:cycleTab(1)
      elseif k == Modal.KEY.RETURN then
        local item = (self.selectedIdx >= 1 and self.filtered[self.selectedIdx]) or self.filtered[1]
        if item then self:pickItem(item, "close") end
      end
    end,
    on_close = function()
      self.statusGen = (self.statusGen or 0) + 1
      if self.statusTimer then
        pcall(function() self.statusTimer:cancel() end)
        self.statusTimer = nil
      end
      if self.scrollWatcher then
        pcall(self.scrollWatcher)
        self.scrollWatcher = nil
      end
      self.rows = {}
      self.tabs = {}
      self.scrollView = nil
      self.topSpacer = nil
      self.bottomSpacer = nil
      self.modal = nil
    end,
  })

  local body = self.modal.body

  -- 1. Pinned Header row (title + count + search box + close button)
  local header = Modal.splitRow(ht, HEADER_H, 10)
  body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Emoji", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))

  self.countText = Modal.text(ht, tostring(#emoji.all()), { color = T.muted })
  header.left:addChild(self.countText)

  self.searchBox = ht.TextboxBuilder.begin()
    :placeholder("Search emojis (fire, heart, laugh...)")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt) self:applyFilter(txt) end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 440, 32))
    :commence()
  self.searchBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  header.left:addChild(self.searchBox)

  local closeBtn = Modal.button(ht, "X", {
    width = 34,
    hover = T.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Pinned Category tab bar
  local tabBg = util.hex(ht, colors.surface)
  local tabHov = util.hex(ht, colors.surface_hover)
  local tabAct = util.hex(ht, colors.surface_active)
  local borderNorm = util.hex(ht, colors.border_subtle)
  local borderHov = util.hex(ht, colors.border_hover)
  local borderAct = util.hex(ht, colors.accent_bright)
  local fgCol = util.hex(ht, colors.fg)

  local tabRow = ht.RowLayoutBuilder.begin()
    :gap(4)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, TABS_H))
    :commence()
  body:addChild(tabRow)

  for _, def in ipairs(TAB_DEFS) do
    local tab = { id = def.id, active = (self.tab == def.id), hovered = false }
    tab.box = ht.RectangleBuilder.begin()
      :color(function()
        if tab.active then return tabAct end
        return tab.hovered and tabHov or tabBg
      end)
      :borderColor(function()
        if tab.active then return borderAct end
        return tab.hovered and borderHov or borderNorm
      end)
      :borderThickness(1)
      :rounding(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, def.width, TABS_H))
      :commence()
    pcall(function() tab.box:animateColor(ht.Animation.Fast) end)

    tab.txt = ht.TextBuilder.begin()
      :text(def.label)
      :color(function() return fgCol end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence()
    tab.txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    tab.txt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    tab.box:addChild(tab.txt)

    tab.box:setReceivesMouse(true)
    tab.box:setMouseEnter(function()
      tab.hovered = true
      tab.box:rebuild():commence()
    end)
    tab.box:setMouseLeave(function()
      tab.hovered = false
      tab.box:rebuild():commence()
    end)
    tab.box:setMouseButton(function(btn, down)
      if btn == 1 and down then
        self:setTab(def.id)
      end
    end)

    tabRow:addChild(tab.box)
    self.tabs[#self.tabs + 1] = tab
  end

  -- 3. Continuous Native ScrollArea with Virtualized Row Pool
  self.scrollView = Modal.scrollList(ht, body, {
    width = SCROLL_W,
    height = SCROLL_H,
    gap = GRID_GAP,
    content_width = CONTENT_W,
  })

  local tileBg = util.hex(ht, colors.tile)
  local tileHov = util.hex(ht, colors.tile_hover)
  local tileEmpty = util.hex(ht, colors.transparent)

  self.topSpacer = ht.RectangleBuilder.begin()
    :color(function() return tileEmpty end)
    :borderThickness(0)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, 0))
    :commence()

  for r = 1, POOL_ROWS do
    local rowEl = ht.RowLayoutBuilder.begin()
      :gap(GRID_GAP)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, TILE_H))
      :commence()

    local rowObj = { el = rowEl, tiles = {} }
    for c = 1, COLS do
      local tile = { absIdx = 0, item = nil, hovered = false, selected = false }

      tile.box = ht.RectangleBuilder.begin()
        :color(function()
          if not tile.item then return tileEmpty end
          return tile.hovered and tileHov or tileBg
        end)
        :borderColor(function()
          if not tile.item then return tileEmpty end
          if tile.selected then return borderAct end
          return tile.hovered and borderHov or borderNorm
        end)
        :borderThickness(2)
        :rounding(6)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, TILE_W, TILE_H))
        :commence()
      pcall(function() tile.box:animateColor(ht.Animation.Fast) end)

      tile.glyph = ht.TextBuilder.begin()
        :text("")
        :color(function() return fgCol end)
        :fontSize(ht.fontSize(ht.HT_FONT_ABSOLUTE, 26))
        :commence()
      tile.glyph:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      tile.glyph:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
      tile.box:addChild(tile.glyph)

      tile.box:setReceivesMouse(true)
      tile.box:setMouseEnter(function()
        if not tile.item then return end
        tile.hovered = true
        self.hoveredTile = tile
        tile.box:rebuild():commence()
        self:updatePreview(tile.item)
      end)
      tile.box:setMouseLeave(function()
        tile.hovered = false
        if self.hoveredTile == tile then self.hoveredTile = nil end
        tile.box:rebuild():commence()
        local fallback = (self.selectedIdx >= 1 and self.filtered[self.selectedIdx]) or self.filtered[1]
        self:updatePreview(fallback)
      end)
      tile.box:setMouseButton(function(btn, down)
        if not down or not tile.item then return end
        if btn == 1 then
          self:pickItem(tile.item, "close")
        elseif btn == 2 then
          self:pickItem(tile.item, "keep")
        elseif btn == 3 then
          self:pickItem(tile.item, "type")
        end
      end)

      rowEl:addChild(tile.box)
      rowObj.tiles[c] = tile
    end
    self.rows[r] = rowObj
  end

  self.bottomSpacer = ht.RectangleBuilder.begin()
    :color(function() return tileEmpty end)
    :borderThickness(0)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, 0))
    :commence()

  self.scrollWatcher = Modal.watchScroll(self.ctx.backend, self.scrollView, function(y)
    self:onScroll(y)
  end)

  -- 4. Pinned Preview bar (name + keywords of hovered or selected emoji)
  local previewBg = util.hex(ht, colors.bg_deep)
  local previewBox = ht.RectangleBuilder.begin()
    :color(function() return previewBg end)
    :borderColor(function() return borderNorm end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, PREVIEW_H))
    :commence()
  body:addChild(previewBox)

  local previewCol = util.hex(ht, colors.fg_soft)
  self.previewText = ht.TextBuilder.begin()
    :text("")
    :color(function() return previewCol end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :clampSize(ht.vec2(SCROLL_W - 20, PREVIEW_H - 4))
    :commence()
  self.previewText:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  self.previewText:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_VCENTER, true)
  self.previewText:setMargin(10)
  previewBox:addChild(self.previewText)

  -- 5. Pinned Footer (status/hint)
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  body:addChild(footer.el)

  self.statusText = Modal.text(ht, DEFAULT_HINT, {
    color = T.muted,
    clamp = ht.vec2(SCROLL_W, FOOTER_H),
  })
  footer.left:addChild(self.statusText)

  self.modal:open()
  pcall(function() self.searchBox:focus(true) end)
  self:renderHeaderAndTabs()
  self:renderPool(true)
end

function EmojiPanel:close()
  if self.modal then self.modal:close() end
end

return EmojiPanel
