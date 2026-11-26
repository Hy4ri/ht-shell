-- Wallpaper Picker: paginated thumbnail grid + live search, hosted inside lib/modal.lua.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local Wallpaper = require("lib.wallpaper")

local Picker = {}
Picker.__index = Picker

local COLS = 4
local ROWS = 3
local PER_PAGE = COLS * ROWS

local TILE_W = 220
local TILE_H = 148
local IMG_W = 208
local IMG_H = 117
local GRID_GAP = 10
local PAD = 16
local MODAL_W = COLS * TILE_W + (COLS - 1) * GRID_GAP + PAD * 2 -- 942 (exact grid alignment)
local MODAL_H = 34 + 12 + (ROWS * TILE_H + (ROWS - 1) * GRID_GAP) + 12 + 32 + PAD * 2 -- 586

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
    page = 1,
    targetAll = true,
    output = nil,
    port = nil,
    tiles = {},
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

function Picker:applyFilter(q)
  self.query = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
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
  self.page = 1
  self:renderPage()
end

function Picker:totalPages()
  return math.max(1, math.ceil(#self.filtered / PER_PAGE))
end

function Picker:goPage(p)
  local total = self:totalPages()
  local np = math.max(1, math.min(total, p))
  if np == self.page then return end
  self.page = np
  self:renderPage()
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
    for idx, info in pairs(self.pendingThumbs) do
      if Wallpaper.fileReadable(info.thumb) then
        local tile = self.tiles[idx]
        if tile and tile.item and tile.item.path == info.src then
          self:setTileImage(tile, info.thumb)
        end
        self.pendingThumbs[idx] = nil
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
  local ht = self.ctx.ht
  local imgSize = ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, IMG_W, IMG_H)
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
  if tile.img then
    pcall(function() tile.imgWrap:clearChildren() end)
    tile.img = nil
  end
end

function Picker:refreshActiveBorders()
  local active = self:activePath()
  for _, tile in ipairs(self.tiles) do
    tile.active = tile.item ~= nil and tile.item.path == active
    tile.box:rebuild():commence()
  end
end

function Picker:renderPage()
  if not self:isOpen() then return end
  self.gen = self.gen + 1
  local gen = self.gen
  self:cancelThumbTimer()
  self.pendingThumbs = {}

  local active = self:activePath()
  local total = #self.filtered
  local pages = self:totalPages()
  if self.page > pages then self.page = pages end
  local startIdx = (self.page - 1) * PER_PAGE

  self.countText:rebuild():text(string.format("%d / %d", total, #self.all)):commence()
  self.pageText:rebuild():text(string.format("Page %d / %d", self.page, pages)):commence()

  local toGenerate = {}
  for i = 1, PER_PAGE do
    local tile = self.tiles[i]
    local item = self.filtered[startIdx + i]
    tile.item = item
    tile.active = item ~= nil and item.path == active
    tile.hovered = false

    if item then
      tile.lbl:rebuild():text(item.label):commence()
      local thumb = thumbPathFor(item.path)
      if Wallpaper.fileReadable(thumb) then
        self:setTileImage(tile, thumb)
      else
        self:clearTileImage(tile)
        self.pendingThumbs[i] = { src = item.path, thumb = thumb }
        toGenerate[#toGenerate + 1] = { src = item.path, thumb = thumb }
      end
    else
      tile.lbl:rebuild():text(""):commence()
      self:clearTileImage(tile)
    end
    tile.box:rebuild():commence()
    tile.imgWrap:rebuild():commence()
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
  self.page = 1
  self.tiles = {}

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "ht-wallpaper-picker",
    namespace = "ht-wallpaper-picker",
    width = MODAL_W,
    height = MODAL_H,
    padding = 16,
    gap = 12,
    on_scroll = function(axis, delta)
      if axis == ht.AXIS_AXIS_VERTICAL then
        if delta > 0 then self:goPage(self.page + 1)
        elseif delta < 0 then self:goPage(self.page - 1) end
      end
    end,
    on_key = function(ev)
      local k = ev.xkbKeysym
      if k == Modal.KEY.PAGE_UP then
        self:goPage(self.page - 1)
      elseif k == Modal.KEY.PAGE_DOWN then
        self:goPage(self.page + 1)
      elseif k == Modal.KEY.RETURN then
        local first = self.tiles[1] and self.tiles[1].item
        if first then self:applyItem(first, true) end
      end
    end,
    on_close = function()
      self.gen = self.gen + 1
      self:cancelThumbTimer()
      self.tiles = {}
      self.modal = nil
    end,
  })

  local body = self.modal.body

  -- Header row (left: title + count + search, right: target + random + close flush right)
  local T = Modal.THEME
  local header = Modal.splitRow(ht, 34, 10)
  body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Wallpapers", { color = colors.fg_strong, font_size = ht.HT_FONT_H3 }))

  self.countText = Modal.text(ht, string.format("%d / %d", #self.all, #self.all), { color = T.muted })
  header.left:addChild(self.countText)

  self.searchBox = ht.TextboxBuilder.begin()
    :placeholder("Filter wallpapers...")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt) self:applyFilter(txt) end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 360, 30))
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
    width = 32,
    hover = T.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- Grid (ROWS x COLS)
  local tileBg = util.hex(ht, colors.tile)
  local tileHov = util.hex(ht, colors.tile_hover)
  local tileEmpty = util.hex(ht, colors.transparent)
  local borderNorm = util.hex(ht, colors.border_subtle)
  local borderHov = util.hex(ht, colors.border_hover)
  local borderAct = util.hex(ht, colors.accent_bright)
  local imgBgCol = util.hex(ht, colors.bg_deep)
  local lblCol = util.hex(ht, colors.fg_soft)

  local grid = ht.ColumnLayoutBuilder.begin()
    :gap(10)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROWS * TILE_H + (ROWS - 1) * 10))
    :commence()
  body:addChild(grid)

  for r = 1, ROWS do
    local row = ht.RowLayoutBuilder.begin()
      :gap(10)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, TILE_H))
      :commence()
    grid:addChild(row)

    for c = 1, COLS do
      local idx = (r - 1) * COLS + c
      local tile = { idx = idx, item = nil, hovered = false, active = false }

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
      tile.box:setMouseAxis(function(axis, delta)
        if axis == ht.AXIS_AXIS_VERTICAL then
          if delta > 0 then self:goPage(self.page + 1)
          elseif delta < 0 then self:goPage(self.page - 1) end
        end
      end)

      row:addChild(tile.box)
      self.tiles[idx] = tile
    end
  end

  -- Footer row (left: pagination, right: hint)
  local footer = Modal.splitRow(ht, 32, 12)
  body:addChild(footer.el)

  local prevBtn = Modal.button(ht, "< Prev", {
    width = 76,
    onClick = function() self:goPage(self.page - 1) end,
  })
  footer.left:addChild(prevBtn)

  self.pageText = Modal.text(ht, "Page 1 / 1", { color = colors.fg_strong })
  footer.left:addChild(self.pageText)

  local nextBtn = Modal.button(ht, "Next >", {
    width = 76,
    onClick = function() self:goPage(self.page + 1) end,
  })
  footer.left:addChild(nextBtn)

  footer.right:addChild(Modal.text(ht, "Click: apply  |  Right-click: apply & close  |  Scroll / PgUp / PgDn: page  |  Esc: close", {
    color = T.muted,
  }))

  self.modal:open()
  pcall(function() self.searchBox:focus(true) end)
  self:renderPage()
end

function Picker:close()
  if self.modal then self.modal:close() end
end

return Picker
