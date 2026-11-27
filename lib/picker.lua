-- Wallpaper Picker: continuous virtualized thumbnail grid + live search, hosted inside lib/modal.lua.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local Wallpaper = require("lib.wallpaper")

local Picker = {}
Picker.__index = Picker

local COLS = 4
local TILE_W = 240
local TILE_H = 160
local IMG_W = 228
local IMG_H = 128
local GRID_GAP = 10
local ROW_STRIDE = TILE_H + GRID_GAP
local SCROLL_GAP = 12
local PAD = 20
local GAP = 12

local HEADER_H = 36
local SCROLL_H = 520
local FOOTER_H = 30

local POOL_ROWS = math.ceil(SCROLL_H / ROW_STRIDE) + 2 -- 6 pooled rows (24 tiles max)

local CONTENT_W = COLS * TILE_W + (COLS - 1) * GRID_GAP -- 990
local SCROLL_W = CONTENT_W + SCROLL_GAP -- 1002
local MODAL_W = SCROLL_W + PAD * 2 -- 1042
local MODAL_H = PAD * 2 + GAP * 2 + HEADER_H + SCROLL_H + FOOTER_H -- 650

local function thumbDir()
  local base = os.getenv("XDG_CACHE_HOME")
  if not base or base == "" then
    base = (os.getenv("HOME") or "/tmp") .. "/.cache"
  end
  return base .. "/ht-shell/thumbs"
end

-- Simple deterministic filename hash for cache keys (no external tool needed).
local function hashPath(s)
  local h1, h2 = 5381, 2166136261
  for i = 1, #s do
    local b = s:byte(i)
    h1 = ((h1 * 33) + b) % 4294967296
    h2 = ((h2 ~ b) * 16777619) % 4294967296
  end
  return string.format("%08x%08x", h1, h2)
end

local function thumbPathFor(src)
  return thumbDir() .. "/" .. hashPath(src) .. ".png"
end

function Picker.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    all = {},
    filtered = {},
    query = "",
    firstRow = 1,
    lastRenderedFirstRow = nil,
    targetAll = true,
    output = nil,
    port = nil,
    rows = {},
    scrollView = nil,
    scrollWatcher = nil,
    topSpacer = nil,
    bottomSpacer = nil,
    thumbTimer = nil,
    pendingThumbs = {},
    gen = 0,
  }, Picker)
end

function Picker:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function Picker:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function Picker:activePath()
  if self.targetAll then
    local wp = self.port and self.app.wallpapers[self.port]
    if wp and wp.spec then return wp.spec.path end
    for _, w in pairs(self.app.wallpapers) do
      if w.spec and w.spec.path then return w.spec.path end
    end
  else
    local wp = self.port and self.app.wallpapers[self.port]
    if wp and wp.spec then return wp.spec.path end
  end
  return nil
end

function Picker:totalRows()
  if #self.filtered == 0 then return 0 end
  return math.ceil(#self.filtered / COLS)
end

function Picker:applyFilter(q)
  local norm = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if norm == self.query then return end
  self.query = norm
  if self.query == "" then
    self.filtered = self.all
  else
    local out = {}
    for _, item in ipairs(self.all) do
      if item.search:find(self.query, 1, true) then
        out[#out + 1] = item
      end
    end
    self.filtered = out
  end
  self.firstRow = 1
  if self.scrollView then
    Modal.scrollTo(self.scrollView, 0)
  end
  self:renderPool(true)
end

function Picker:cancelThumbTimer()
  if self.thumbTimer then
    pcall(function() self.thumbTimer:cancel() end)
    self.thumbTimer = nil
  end
end

function Picker:scheduleThumbPoll(gen)
  self:cancelThumbTimer()
  if not self:isOpen() or gen ~= self.gen or next(self.pendingThumbs) == nil then return end
  self.thumbTimer = self.ctx.backend:addTimer(180, function()
    self.thumbTimer = nil
    if not self:isOpen() or gen ~= self.gen then return end
    local remaining = 0
    for key, info in pairs(self.pendingThumbs) do
      if Wallpaper.fileReadable(info.thumb) then
        local tile = info.tile
        if tile and tile.item and tile.item.path == info.src then
          self:setTileImage(tile, info.thumb)
        end
        self.pendingThumbs[key] = nil
      else
        remaining = remaining + 1
      end
    end
    if remaining > 0 then
      self:scheduleThumbPoll(gen)
    end
  end)
end

function Picker:setTileImage(tile, imgPath)
  if tile.imgPath == imgPath and tile.img then return end
  local ht = self.ctx.ht
  local imgSize = ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, IMG_W, IMG_H)
  tile.imgPath = imgPath
  if tile.img then
    tile.img:rebuild()
      :path(imgPath)
      :fitMode(ht.IMAGE_FIT_MODE_COVER)
      :rounding(4)
      :size(imgSize)
      :commence()
  else
    tile.img = ht.ImageBuilder.begin()
      :path(imgPath)
      :fitMode(ht.IMAGE_FIT_MODE_COVER)
      :rounding(4)
      :size(imgSize)
      :commence()
    tile.imgWrap:addChild(tile.img)
  end
end

function Picker:clearTileImage(tile)
  tile.imgPath = nil
  if tile.img then
    pcall(function() tile.imgWrap:clearChildren() end)
    tile.img = nil
  end
end

function Picker:refreshActiveBorders()
  local active = self:activePath()
  for r = 1, POOL_ROWS do
    local rowObj = self.rows[r]
    if rowObj then
      for c = 1, COLS do
        local tile = rowObj.tiles[c]
        local isAct = tile.item ~= nil and tile.item.path == active
        if tile.active ~= isAct then
          tile.active = isAct
          tile.box:rebuild():commence()
        end
      end
    end
  end
end

function Picker:renderPool(force)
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

  self.gen = self.gen + 1
  local gen = self.gen
  self:cancelThumbTimer()
  self.pendingThumbs = {}

  local active = self:activePath()
  local total = #self.filtered
  self.countText:rebuild():text(string.format("%d / %d", total, #self.all)):commence()

  local topPad = (totalR == 0) and 0 or math.max(0, (firstRow - 1) * ROW_STRIDE)
  local lastRow = math.min(totalR, firstRow + POOL_ROWS - 1)
  local bottomPad = (totalR == 0) and 0 or math.max(0, (totalR - lastRow) * ROW_STRIDE)

  self.topSpacer:rebuild()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, topPad))
    :commence()
  self.bottomSpacer:rebuild()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, CONTENT_W, bottomPad))
    :commence()

  local toGenerate = {}
  local seenSrc = {}
  Modal.mountPooledRows(self.scrollView, self.rows, self.topSpacer, self.bottomSpacer, totalR)
  for r = 1, POOL_ROWS do
    local rowObj = self.rows[r]
    local absRow = firstRow + r - 1
    local rowActive = (absRow >= 1 and absRow <= totalR)
    for c = 1, COLS do
      local tile = rowObj.tiles[c]
      local absIdx = (absRow - 1) * COLS + c
      local item = rowActive and self.filtered[absIdx] or nil
      local isAct = item ~= nil and item.path == active
      local itemChanged = (tile.item ~= item)

      tile.item = item
      tile.active = isAct
      tile.hovered = false

      if item then
        if itemChanged then
          tile.lbl:rebuild():text(item.label):commence()
        end
        local thumb = thumbPathFor(item.path)
        if Wallpaper.fileReadable(thumb) then
          self:setTileImage(tile, thumb)
        else
          self:clearTileImage(tile)
          local key = r .. ":" .. c
          self.pendingThumbs[key] = { tile = tile, src = item.path, thumb = thumb }
          if not seenSrc[item.path] then
            seenSrc[item.path] = true
            toGenerate[#toGenerate + 1] = { src = item.path, thumb = thumb }
          end
        end
      else
        if itemChanged then
          tile.lbl:rebuild():text(""):commence()
        end
        self:clearTileImage(tile)
      end
      tile.box:rebuild():commence()
      tile.imgWrap:rebuild():commence()
    end
  end

  if #toGenerate > 0 then
    local tdir = thumbDir()
    local jobs = {}
    for _, g in ipairs(toGenerate) do
      local tmp = g.thumb .. ".part." .. tostring(gen)
      jobs[#jobs + 1] = string.format(
        "(gdk-pixbuf-thumbnailer -s 320 %s %s 2>/dev/null && mv -f %s %s || cp %s %s) &",
        util.shellQuote(g.src), util.shellQuote(tmp),
        util.shellQuote(tmp), util.shellQuote(g.thumb),
        util.shellQuote(g.src), util.shellQuote(g.thumb)
      )
    end
    util.spawn("mkdir -p " .. util.shellQuote(tdir) .. "; " .. table.concat(jobs, " ") .. " wait")
    self:scheduleThumbPoll(gen)
  end
end

function Picker:onScroll(y)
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

function Picker:applyItem(item, closeAfter)
  if not item then return end
  local opts = self.targetAll and {} or { output = self.port }
  self.app.setWallpaper(item.path, opts)
  if closeAfter then
    self:close()
    return
  end
  self:refreshActiveBorders()
end

function Picker:pickRandom(closeAfter)
  local list = #self.filtered > 0 and self.filtered or self.all
  if #list == 0 then return end
  local active = self:activePath()
  local idx = math.random(#list)
  if #list > 1 and list[idx].path == active then
    idx = (idx % #list) + 1
  end
  self:applyItem(list[idx], closeAfter)
end

function Picker:show(output)
  if self:isOpen() then self:close() end
  local ht = self.ctx.ht
  local cfg = self.app.config.wallpaper or {}
  self.output = output
  self.port = output and output:port() or nil
  self.all = Wallpaper.listDir(cfg.dir or "~/Pictures/wallpapers")
  self.filtered = self.all
  self.query = ""
  self.firstRow = 1
  self.lastRenderedFirstRow = nil
  self.rows = {}

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "ht-wallpaper-picker",
    namespace = "ht-wallpaper-picker",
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
      elseif k == Modal.KEY.RETURN then
        local first = self.filtered[1]
        if first then self:applyItem(first, true) end
      end
    end,
    on_close = function()
      self.gen = self.gen + 1
      self:cancelThumbTimer()
      if self.scrollWatcher then
        pcall(self.scrollWatcher)
        self.scrollWatcher = nil
      end
      self.rows = {}
      self.scrollView = nil
      self.topSpacer = nil
      self.bottomSpacer = nil
      self.modal = nil
    end,
  })

  local body = self.modal.body

  -- 1. Pinned Header row (left: title + count + search, right: target + random + close)
  local T = Modal.THEME
  local header = Modal.splitRow(ht, HEADER_H, 10)
  body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Wallpapers", { color = colors.fg_strong, font_size = ht.HT_FONT_H3 }))

  self.countText = Modal.text(ht, string.format("%d / %d", #self.all, #self.all), { color = T.muted })
  header.left:addChild(self.countText)

  self.searchBox = ht.TextboxBuilder.begin()
    :placeholder("Filter wallpapers...")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt) self:applyFilter(txt) end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 420, 32))
    :commence()
  self.searchBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  header.left:addChild(self.searchBox)

  local targetBtn, targetTxt
  local function targetLabel()
    return self.targetAll and "Target: All" or ("Target: " .. (self.port or "this"))
  end
  targetBtn, targetTxt = Modal.button(ht, targetLabel(), {
    width = 128,
    onClick = function()
      self.targetAll = not self.targetAll
      targetTxt:rebuild():text(targetLabel()):commence()
      self:refreshActiveBorders()
    end,
  })
  header.right:addChild(targetBtn)

  local randBtn = Modal.button(ht, "Random", {
    width = 76,
    onClick = function() self:pickRandom(false) end,
  })
  header.right:addChild(randBtn)

  local closeBtn = Modal.button(ht, "X", {
    width = 34,
    hover = T.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Continuous Native ScrollArea with Virtualized Row Pool
  self.scrollView = Modal.scrollList(ht, body, {
    width = SCROLL_W,
    height = SCROLL_H,
    gap = GRID_GAP,
    content_width = CONTENT_W,
  })

  local tileBg = util.hex(ht, colors.tile)
  local tileHov = util.hex(ht, colors.tile_hover)
  local tileEmpty = util.hex(ht, colors.transparent)
  local borderNorm = util.hex(ht, colors.border_subtle)
  local borderHov = util.hex(ht, colors.border_hover)
  local borderAct = util.hex(ht, colors.accent_bright)
  local imgBgCol = util.hex(ht, colors.bg_deep)
  local lblCol = util.hex(ht, colors.fg_soft)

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
      local tile = { item = nil, hovered = false, active = false, img = nil, imgPath = nil }

      tile.box = ht.RectangleBuilder.begin()
        :color(function()
          if not tile.item then return tileEmpty end
          return tile.hovered and tileHov or tileBg
        end)
        :borderColor(function()
          if not tile.item then return tileEmpty end
          if tile.active then return borderAct end
          return tile.hovered and borderHov or borderNorm
        end)
        :borderThickness(2)
        :rounding(6)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, TILE_W, TILE_H))
        :commence()

      local col = ht.ColumnLayoutBuilder.begin()
        :gap(4)
        :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
        :commence()
      col:setMargin(6)
      tile.box:addChild(col)

      tile.imgWrap = ht.RectangleBuilder.begin()
        :color(function() return tile.item and imgBgCol or tileEmpty end)
        :borderThickness(0)
        :rounding(4)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, IMG_W, IMG_H))
        :commence()
      col:addChild(tile.imgWrap)

      tile.lbl = ht.TextBuilder.begin()
        :text("")
        :color(function() return lblCol end)
        :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
        :clampSize(ht.vec2(IMG_W, 18))
        :commence()
      col:addChild(tile.lbl)

      tile.box:setReceivesMouse(true)
      tile.box:setMouseEnter(function()
        if not tile.item then return end
        tile.hovered = true
        tile.box:rebuild():commence()
      end)
      tile.box:setMouseLeave(function()
        if not tile.hovered then return end
        tile.hovered = false
        tile.box:rebuild():commence()
      end)
      tile.box:setMouseButton(function(btn, down)
        if not down or not tile.item then return end
        if btn == 1 then
          self:applyItem(tile.item, false)
        elseif btn == 2 then
          self:applyItem(tile.item, true)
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

  -- 3. Pinned Footer row (hint)
  local footer = Modal.splitRow(ht, FOOTER_H, 12)
  body:addChild(footer.el)

  footer.left:addChild(Modal.text(ht, "Click: apply  |  Right-click: apply & close  |  PgUp / PgDn: scroll  |  Esc: close", {
    color = T.muted,
  }))

  self.modal:open()
  pcall(function() self.searchBox:focus(true) end)
  self:renderPool(true)
end

function Picker:close()
  if self.modal then self.modal:close() end
end

return Picker
