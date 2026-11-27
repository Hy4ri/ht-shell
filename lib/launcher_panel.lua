-- App Launcher Panel: keyboard-first modal with live search, icons,
-- most-used-on-top + A-Z sorting, native continuous scroll, and mouse/keyboard launch.
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local launcher = require("lib.launcher")

local LauncherPanel = {}
LauncherPanel.__index = LauncherPanel

local ROW_H = 54
local ROW_GAP = 6
local PAD = 22
local GAP = 12

local HEADER_H = 38
local FOOTER_H = 28

local MODAL_W = 860
local MODAL_H = 680
local INNER_W = MODAL_W - PAD * 2 -- 816
local LIST_H = MODAL_H - PAD * 2 - GAP * 2 - HEADER_H - FOOTER_H -- 546
local CONTENT_W = INNER_W - 12 -- 804 (matches Modal.scrollList default scrollbar gap)

local ICON_BOX = 36
local ICON_PX = 28
local BADGE_W = 68
local TEXT_W = CONTENT_W - ICON_BOX - BADGE_W - 44

local DEFAULT_HINT = "Enter / Click: launch  |  Right-click: keep open  |  Up/Down  |  PageUp/PageDown  |  Esc"

function LauncherPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    output = nil,
    query = "",
    filtered = {},
    selectedIdx = 1,
    rows = {},
    listView = nil,
    statusTimer = nil,
    statusGen = 0,
  }, LauncherPanel)
end

function LauncherPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function LauncherPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function LauncherPanel:setStatus(msg, ttlMs)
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

function LauncherPanel:setRowIcon(slot, app)
  local ht = self.ctx.ht
  local desc, path = launcher.resolveIcon(app)
  local sz = ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ICON_PX, ICON_PX)
  local img = nil

  if desc then
    local ok, el = pcall(function()
      return ht.ImageBuilder.begin()
        :icon(desc)
        :fitMode(ht.IMAGE_FIT_MODE_CONTAIN)
        :size(sz)
        :commence()
    end)
    if ok and el then img = el end
  elseif path then
    local ok, el = pcall(function()
      return ht.ImageBuilder.begin()
        :path(path)
        :fitMode(ht.IMAGE_FIT_MODE_CONTAIN)
        :size(sz)
        :commence()
    end)
    if ok and el then img = el end
  end

  if img then
    img:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    img:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    slot.iconWrap:addChild(img)
    slot.img = img
    slot.hasIcon = true
    slot.monogramTxt:rebuild():text(""):commence()
  else
    slot.hasIcon = false
    local letter = ((app.name or "?"):match("%w") or "?"):upper()
    slot.monogramTxt:rebuild():text(letter):commence()
  end
end

function LauncherPanel:refreshFiltered(preserveScroll)
  local prevScrollY = 0
  if preserveScroll and self.listView and self.listView.scroll then
    prevScrollY = self.listView.scroll:getCurrentScroll().y
  end
  self.filtered = launcher.search(self.query)
  if #self.filtered == 0 then
    self.selectedIdx = 0
  elseif not preserveScroll or self.selectedIdx < 1 or self.selectedIdx > #self.filtered then
    self.selectedIdx = 1
  end
  self:renderList()
  if self.listView then
    Modal.scrollTo(self.listView, preserveScroll and prevScrollY or 0)
  end
end

function LauncherPanel:applyFilter(q)
  local norm = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if norm == self.query then return end
  self.query = norm
  self:refreshFiltered(false)
end

function LauncherPanel:moveSelection(delta)
  local n = #self.filtered
  if n == 0 then return end
  local oldIdx = self.selectedIdx
  local cur = (oldIdx >= 1 and oldIdx <= n) and oldIdx or 1
  local nxt = ((cur - 1 + delta) % n) + 1
  self.selectedIdx = nxt

  if oldIdx ~= nxt then
    local oldSlot = self.rows[oldIdx]
    if oldSlot and oldSlot.selected then
      oldSlot.selected = false
      oldSlot.box:rebuild():commence()
      oldSlot.iconBox:rebuild():commence()
    end
    local newSlot = self.rows[nxt]
    if newSlot and newSlot.app then
      newSlot.selected = true
      newSlot.box:rebuild():commence()
      newSlot.iconBox:rebuild():commence()
    end
  end

  if self.listView then
    Modal.revealRow(self.listView, self.selectedIdx, ROW_H, ROW_GAP)
  end
end

function LauncherPanel:launchItem(app, keepOpen)
  if not app then return end
  launcher.launch(app)
  if keepOpen then
    self:setStatus("Launched " .. app.name)
    self:refreshFiltered(true)
  else
    self:close()
  end
end

function LauncherPanel:renderList()
  if not self:isOpen() or not self.listView then return end
  local ht = self.ctx.ht
  local col = self.listView.column

  local n = #self.filtered
  local total = #launcher.all()
  if self.countText then
    local txt = (n == total) and tostring(total) or string.format("%d / %d", n, total)
    self.countText:rebuild():text(txt):commence()
  end

  col:clearChildren()
  self.rows = {}

  local colSurfHov = util.hex(ht, colors.surface_hover)
  local colSurfAct = util.hex(ht, colors.surface_active)
  local colAccent = util.hex(ht, colors.accent)
  local colAccentBright = util.hex(ht, colors.accent_bright)
  local colBorderSubtle = util.hex(ht, colors.border_subtle)
  local colBorderHov = util.hex(ht, colors.border_hover)
  local colTrans = util.hex(ht, colors.transparent)
  local colFgStrong = util.hex(ht, colors.fg_strong)
  local colMuted = util.hex(ht, colors.fg_muted)
  local colTile = util.hex(ht, colors.tile)
  local colTileHov = util.hex(ht, colors.tile_hover)

  if n == 0 then
    local emptyBox = ht.RectangleBuilder.begin()
      :color(function() return colTrans end)
      :borderThickness(0)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROW_H))
      :commence()

    local textCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, CONTENT_W - 16, 0))
      :commence()
    textCol:setMargin(8)
    textCol:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    local titleStr = (self.query ~= "") and "No matching applications" or "No applications found"
    local subStr = (self.query ~= "")
      and ("No apps found for \"" .. self.query .. "\"")
      or "Click Reload to rescan XDG desktop entries"

    textCol:addChild(ht.TextBuilder.begin()
      :text(titleStr)
      :color(function() return colFgStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :commence())
    textCol:addChild(ht.TextBuilder.begin()
      :text(subStr)
      :color(function() return colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :commence())

    emptyBox:addChild(textCol)
    col:addChild(emptyBox)
    return
  end

  for i, app in ipairs(self.filtered) do
    local cnt = launcher.getUsage(app.id)
    local slot = {
      app = app,
      hovered = false,
      selected = (i == self.selectedIdx),
      hasIcon = false,
      hasCount = cnt > 0,
      img = nil,
    }

    slot.box = ht.RectangleBuilder.begin()
      :color(function()
        if slot.selected then return colSurfAct end
        return slot.hovered and colTileHov or colTile
      end)
      :borderColor(function()
        if slot.selected then return colAccentBright end
        return slot.hovered and colBorderHov or colBorderSubtle
      end)
      :borderThickness(1)
      :rounding(6)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, ROW_H))
      :commence()

    local inner = Modal.splitRow(ht, ROW_H, 10)
    inner.el:setMargin(8)
    slot.box:addChild(inner.el)

    -- Left: icon well (real icon or monogram letter)
    slot.iconBox = ht.RectangleBuilder.begin()
      :color(function()
        if slot.hasIcon then return colTrans end
        return slot.selected and colAccent or colSurfHov
      end)
      :borderThickness(0)
      :rounding(6)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ICON_BOX, ICON_BOX))
      :commence()
    slot.iconBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    slot.monogramTxt = ht.TextBuilder.begin()
      :text("")
      :color(function() return colFgStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :commence()
    slot.monogramTxt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.monogramTxt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    slot.iconBox:addChild(slot.monogramTxt)

    slot.iconWrap = ht.NullBuilder.begin()
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, ICON_BOX, ICON_BOX))
      :commence()
    slot.iconWrap:setPositionMode(ht.HT_POSITION_ABSOLUTE)
    slot.iconWrap:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
    slot.iconBox:addChild(slot.iconWrap)

    inner.left:addChild(slot.iconBox)

    self:setRowIcon(slot, app)

    -- Middle: app name + subtitle
    local textCol = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_AUTO, TEXT_W, 0))
      :commence()
    textCol:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)

    slot.nameTxt = ht.TextBuilder.begin()
      :text(app.name)
      :color(function() return colFgStrong end)
      :fontSize(ht.fontSize(ht.HT_FONT_TEXT))
      :clampSize(ht.vec2(TEXT_W, 19))
      :commence()
    textCol:addChild(slot.nameTxt)

    local sub = app.subtitle
    if not sub or sub == "" then
      sub = app.category ~= "" and app.category or app.id:gsub("%.desktop$", "")
    end
    slot.subTxt = ht.TextBuilder.begin()
      :text(sub)
      :color(function() return colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(TEXT_W, 16))
      :commence()
    textCol:addChild(slot.subTxt)

    inner.left:addChild(textCol)

    -- Right: usage count or terminal tag
    local badge = ""
    if cnt > 0 then
      badge = string.format("%dx", cnt)
    elseif app.terminal then
      badge = "term"
    end
    slot.badgeTxt = ht.TextBuilder.begin()
      :text(badge)
      :color(function() return slot.hasCount and colAccentBright or colMuted end)
      :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
      :clampSize(ht.vec2(BADGE_W, 18))
      :commence()
    slot.badgeTxt:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    inner.right:addChild(slot.badgeTxt)

    -- Mouse interaction
    slot.box:setReceivesMouse(true)
    slot.box:setMouseEnter(function()
      slot.hovered = true
      slot.box:rebuild():commence()
    end)
    slot.box:setMouseLeave(function()
      if not slot.hovered then return end
      slot.hovered = false
      slot.box:rebuild():commence()
    end)
    slot.box:setMouseButton(function(btn, down)
      if not down then return end
      if btn == 1 then
        self:launchItem(slot.app, false)
      elseif btn == 2 then
        self:launchItem(slot.app, true)
      end
    end)

    self.rows[i] = slot
    col:addChild(slot.box)
  end
end

function LauncherPanel:show(output)
  if self:isOpen() then self:close() end
  local ht = self.ctx.ht
  local T = Modal.THEME

  self.output = output
  self.query = ""
  self.filtered = launcher.search("")
  self.selectedIdx = #self.filtered > 0 and 1 or 0
  self.rows = {}

  self.modal = Modal.new(self.ctx, {
    output = output,
    title = "ht-launcher",
    namespace = "ht-launcher",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      local k = ev.xkbKeysym
      if k == Modal.KEY.DOWN or k == Modal.KEY.TAB then
        self:moveSelection(1)
      elseif k == Modal.KEY.UP then
        self:moveSelection(-1)
      elseif k == Modal.KEY.PAGE_DOWN then
        if self.listView then Modal.scrollPage(self.listView, 1) end
      elseif k == Modal.KEY.PAGE_UP then
        if self.listView then Modal.scrollPage(self.listView, -1) end
      elseif k == Modal.KEY.RETURN then
        local app = (self.selectedIdx >= 1 and self.filtered[self.selectedIdx]) or self.filtered[1]
        if app then self:launchItem(app, false) end
      end
    end,
    on_close = function()
      self.statusGen = (self.statusGen or 0) + 1
      if self.statusTimer then
        pcall(function() self.statusTimer:cancel() end)
        self.statusTimer = nil
      end
      self.rows = {}
      self.listView = nil
      self.modal = nil
    end,
  })

  local body = self.modal.body

  -- 1. Header row: title + count + search box on left; Settings + Reload + Close on right
  local header = Modal.splitRow(ht, HEADER_H, 10)
  body:addChild(header.el)

  header.left:addChild(Modal.text(ht, "Apps", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))

  self.countText = Modal.text(ht, tostring(#launcher.all()), { color = T.muted })
  header.left:addChild(self.countText)

  self.searchBox = ht.TextboxBuilder.begin()
    :placeholder("Search apps...")
    :defaultText("")
    :multiline(false)
    :onTextEdited(function(_, txt)
      self:applyFilter(txt)
    end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 420, 32))
    :commence()
  self.searchBox:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
  header.left:addChild(self.searchBox)

  local settingsBtn = Modal.button(ht, "Settings", {
    width = 78,
    height = 30,
    onClick = function()
      self:close()
      if self.app.settings then self.app.settings:show(self.output) end
    end,
  })
  header.right:addChild(settingsBtn)

  local reloadBtn = Modal.button(ht, "Reload", {
    width = 68,
    height = 30,
    onClick = function()
      launcher.reload()
      self:refreshFiltered(false)
      self:setStatus("Reloaded " .. #launcher.all() .. " apps")
    end,
  })
  header.right:addChild(reloadBtn)

  local closeBtn = Modal.button(ht, "X", {
    width = 30,
    height = 30,
    hover = T.danger_hover,
    onClick = function() self:close() end,
  })
  header.right:addChild(closeBtn)

  -- 2. Native scrollable list
  self.listView = Modal.scrollList(ht, body, {
    width = INNER_W,
    height = LIST_H,
    gap = ROW_GAP,
  })

  -- 3. Footer row: hints
  local footer = Modal.splitRow(ht, FOOTER_H, 8)
  self.statusText = Modal.text(ht, DEFAULT_HINT, { color = T.muted })
  footer.left:addChild(self.statusText)
  body:addChild(footer.el)

  self.modal:open()
  self:renderList()
  pcall(function() self.searchBox:focus(true) end)
end

function LauncherPanel:close()
  if self.modal then
    local m = self.modal
    self.modal = nil
    m:close()
  end
end

return LauncherPanel
