local Modal = require("lib.modal")
local Settings = require("lib.settings")
local util = require("lib.util")
local colors = require("colors")

local Panel = {}
Panel.__index = Panel

local CATEGORIES = {"Bar", "Widgets", "Shell"}
local WIDTH, HEIGHT, PAD = 1020, 700, 22
local NAV_ROW, FIELD_ROW = 48, 54
local SCROLL_GAP = 12

local function equal(a, b)
  for k, v in pairs(a) do if b[k] ~= v then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

function Panel.new(app)
  return setmetatable({app = app, ht = app.ctx.ht, category = "Bar", selected = {}}, Panel)
end

function Panel:button(container, title, width, action, opts)
  opts = opts or {}
  local idx = #self.focusable + 1
  local el = Modal.button(self.ht, title, {
    width = width, height = opts.height or 40,
    bg = opts.primary and colors.accent or (opts.active and colors.surface_active
      or (opts.quiet and colors.transparent or colors.surface)),
    border = opts.active and colors.accent_bright or (opts.quiet and colors.transparent or colors.border),
    focus_color = colors.fg_soft,
    focused = function() return self.focus == idx end,
    onClick = action,
    align_left = opts.left,
  })
  self.focusable[idx] = {activate = action, el = el, view = opts.view, y = opts.y, h = opts.height or 40}
  container:addChild(el)
  return el
end

function Panel:setFocus(index)
  local old = self.focus and self.focusable[self.focus]
  self.focus = index
  if old then
    if old.text then old.el:focus(false) else old.el:rebuild():commence() end
  end
  local item = index and self.focusable[index]
  if item then
    if item.view then
      Modal.revealSpan(item.view, item.y, item.h)
    end
    if item.text then item.el:focus(true) else item.el:rebuild():commence() end
  end
end

function Panel:status(message)
  self.message = message
  if self.statusText then
    if not message then
      if not equal(self.draft, self.saved) then message = "Unsaved changes"
      elseif not equal(self.saved, self.model.running) then message = "Saved. Restart ht-shell to apply."
      else message = "Changes take effect after restarting ht-shell." end
    end
    self.statusText:setText(message)
  end
end

function Panel:change(f, value)
  if value == f.base then
    self.draft[f.id] = nil
  else
    self.draft[f.id] = value
  end
  self:status()
end

function Panel:pick(title, items, select, current)
  self.picker = {title = title, items = items, choose = select, current = current,
    returnTo = self.form.scroll:getCurrentScroll().y}
  self:render()
end

function Panel:finishPick(item)
  local p = self.picker
  self.picker = nil
  if item then p.choose(item[1]) end
  self:render(p.returnTo)
end

local function options(f)
  if f.rule == "boolean" then return {{"false", "Off"}, {"true", "On"}} end
  if type(f.rule) ~= "table" or not f.rule.choices then return nil end
  local items = {}
  for _, item in ipairs(f.rule.choices) do
    items[#items + 1] = type(item) == "string" and {item, item:gsub("^%l", string.upper)} or item
  end
  if f.rule.special == "text?" then table.insert(items, 1, {"", "Default"}) end
  return items
end

function Panel:field(view, f, n, controlWidth, contentWidth)
  local ht = self.ht
  local row = Modal.splitRow(ht, FIELD_ROW)
  view.column:addChild(row.el)
  local y = (n - 1) * FIELD_ROW
  local raw = self.draft[f.id] or f.base
  row.left:addChild(Modal.text(ht, f.title, {clamp = ht.vec2(contentWidth - controlWidth - 14, 24)}))
  local items = options(f)
  if items then
    local display = raw ~= "" and raw or "Choose value"
    for _, item in ipairs(items) do if item[1] == raw then display = item[2]; break end end
    self:button(row.right, display .. "  ▾", controlWidth, function()
      self:pick(f.title, items, function(value) self:change(f, value) end, raw)
    end, {view = view, y = y})
  else
    local idx = #self.focusable + 1
    local box = ht.TextboxBuilder.begin()
      :defaultText(raw)
      :placeholder(f.rule == "list" and "All monitors" or "Default")
      :multiline(false)
      :onTextEdited(function(_, value) self:change(f, value) end)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, controlWidth, 40))
      :commence()
    box:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    self.focusable[idx] = {text = true, el = box, view = view, y = y, h = FIELD_ROW}
    row.right:addChild(box)
  end
end

function Panel:save()
  if self.readError then self:status(self.readError); return end
  if equal(self.saved, self.draft) then self:status(); return end
  local ok, err, id = self.model.validate(self.draft)
  if not ok then
    local reveal
    for _, category in ipairs(CATEGORIES) do
      for gi, g in ipairs(self.model.groups[category]) do
        for fi, f in ipairs(g.fields) do
          if f.id == id then
            self.category, self.selected[category], reveal = category, gi, (fi - 1) * FIELD_ROW
          end
        end
      end
    end
    self:render(reveal)
    self:status(err)
    return
  end
  local revision, writeErr = Settings.save(self.model.path, self.draft, self.revision)
  if not revision then self:status("Not saved: " .. tostring(writeErr)); return end
  self.revision, self.saved = revision, util.merge(self.draft)
  self:status()
end

function Panel:close()
  if self.modal then self.modal:close() end
end

function Panel:requestClose()
  if self.picker then self:finishPick()
  elseif self.confirm then self.confirm = nil; self:render()
  elseif equal(self.draft, self.saved) then self:close()
  else self.confirm = true; self:render() end
end

function Panel:key(event)
  local key = event.xkbKeysym
  if key == Modal.KEY.ESCAPE then self:requestClose()
  elseif (key == Modal.KEY.TAB or key == 0xfe20) and #self.focusable > 0 then
    local step = key == 0xfe20 and -1 or 1
    local current = self.focus or (step < 0 and 1 or 0)
    self:setFocus((current - 1 + step) % #self.focusable + 1)
  elseif key == Modal.KEY.PAGE_UP or key == Modal.KEY.PAGE_DOWN then
    local item = self.focus and self.focusable[self.focus]
    local view = item and item.view or self.form
    if view then
      Modal.scrollPage(view, key == Modal.KEY.PAGE_DOWN and 1 or -1)
    end
  elseif key == Modal.KEY.RETURN or key == 0xff8d then
    local item = self.focus and self.focusable[self.focus]
    if item and item.activate then item.activate() end
  end
end

function Panel:render(formOffset)
  local body, ht = self.modal.body, self.ht
  if self.nav then
    self.navOffset[self.nav.category] = self.nav.scroll:getCurrentScroll().y
  end
  self.nav, self.form = nil, nil
  body:clearChildren()
  self.focus, self.focusable, self.statusText = nil, {}, nil

  local width = self.width - 2 * PAD
  local railWidth = width < 800 and 170 or 214
  local header = Modal.splitRow(ht, 49)
  body:addChild(header.el)
  header.left:addChild(Modal.text(ht, "Settings", {font_size = ht.HT_FONT_H2, color = colors.fg_strong}))
  self:button(header.right, "Close", 76, function() self:requestClose() end, {quiet = true})

  if self.confirm then
    body:addChild(Modal.text(ht, "Close without saving changes?", {font_size = ht.HT_FONT_H3}))
    local row = Modal.splitRow(ht, 48)
    body:addChild(row.el)
    self:button(row.left, "Keep editing", 128, function() self.confirm = nil; self:render() end)
    self:button(row.left, "Discard changes", 152, function() self:close() end)
    self.modal:relayout()
    return
  end

  local tabs = Modal.splitRow(ht, 46)
  body:addChild(tabs.el)
  for _, name in ipairs(CATEGORIES) do
    self:button(tabs.left, name, 112, function()
      if name == self.category and not self.picker then return end
      self.category, self.picker, self.message = name, nil, self.readError
      self:render()
    end, {active = name == self.category, quiet = true})
  end

  local navHeight = self.height - 2 * PAD - 49 - 46 - 48 - 3 * 8
  local columns = ht.RowLayoutBuilder.begin():gap(20)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, navHeight)):commence()
  body:addChild(columns)

  local groups = self.model.groups[self.category]
  local chosen = self.selected[self.category] or 1
  local group = groups[chosen]
  local nav = Modal.scrollList(ht, columns, {width = railWidth, height = navHeight})
  self.nav, nav.category = nav, self.category
  for i, g in ipairs(groups) do
    local row = Modal.splitRow(ht, NAV_ROW, 0)
    nav.column:addChild(row.el)
    self:button(row.left, g.title, railWidth - SCROLL_GAP, function()
      if chosen == i and not self.picker then return end
      self.selected[self.category], self.picker, self.message = i, nil, self.readError
      self:render()
    end, {active = i == chosen, quiet = true, left = true, view = nav, y = (i - 1) * NAV_ROW})
  end

  local paneWidth = width - railWidth - 20
  local inside = ht.ColumnLayoutBuilder.begin():gap(0)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, paneWidth, navHeight)):commence()
  columns:addChild(inside)
  local p = self.picker
  local paneHeader = Modal.splitRow(ht, 52)
  inside:addChild(paneHeader.el)
  paneHeader.left:addChild(Modal.text(ht, p and p.title or group.title, {font_size = ht.HT_FONT_H3, color = colors.fg_strong,
    clamp = ht.vec2(paneWidth - (group.action and 166 or 0), 40)}))
  if p then
    self:button(paneHeader.right, "Back", 76, function() self:finishPick() end)
  elseif group.action then
    self:button(paneHeader.right, group.actionLabel, 154, function()
      if not equal(self.draft, self.saved) then self:status("Save or discard changes before opening a panel."); return end
      local output = self.output
      self:close()
      self.app[group.action](output)
    end)
  end
  local hintHeight = not p and group.hint and 24 or 0
  if hintHeight > 0 then
    local hint = Modal.splitRow(ht, hintHeight)
    inside:addChild(hint.el)
    hint.left:addChild(Modal.text(ht, group.hint, {color = colors.fg_muted, clamp = ht.vec2(paneWidth, 22)}))
  end

  local contentWidth = paneWidth - SCROLL_GAP
  local form = Modal.scrollList(ht, inside, {width = paneWidth, height = navHeight - 52 - hintHeight})
  self.form = form
  if p then
    for i, item in ipairs(p.items) do
      local row = Modal.splitRow(ht, NAV_ROW, 0)
      form.column:addChild(row.el)
      self:button(row.left, item[2], math.min(310, contentWidth), function() self:finishPick(item) end,
        {active = item[1] == p.current, left = true, view = form, y = (i - 1) * NAV_ROW})
    end
  else
    local controlWidth = math.min(300, math.floor(contentWidth * 0.45))
    for i, f in ipairs(group.fields) do self:field(form, f, i, controlWidth, contentWidth) end
  end

  local footer = Modal.splitRow(ht, 48)
  body:addChild(footer.el)
  self.statusText = Modal.text(ht, "", {color = colors.fg_muted, clamp = ht.vec2(width - 228, 24)})
  footer.left:addChild(self.statusText)
  self:status(self.message)
  if not p then
    self:button(footer.right, "Reset section", 122, function()
      for _, f in ipairs(group.fields) do self.draft[f.id] = nil end
      self:status()
      self:render(form.scroll:getCurrentScroll().y)
    end, {quiet = true})
    self:button(footer.right, "Save", 84, function() self:save() end, {primary = true})
  end

  self.modal:relayout()
  Modal.scrollTo(nav, self.navOffset[self.category] or 0)
  if formOffset then Modal.scrollTo(form, formOffset) end
end

function Panel:resize(size)
  local w, h = math.min(WIDTH, math.floor(size.x) - 32), math.min(HEIGHT, math.floor(size.y) - 32)
  if w < 500 or h < 340 or (w == self.width and h == self.height) then return end
  self.width, self.height = w, h
  local ht, card = self.ht, self.modal.card
  card:rebuild():size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h)):commence()
  self:render(self.form and self.form.scroll:getCurrentScroll().y)
end

function Panel:toggle(output)
  if self.modal then self:requestClose(); return end
  self.model = self.app.preferences
  if not self.model then return end
  local saved, revision = Settings.read(self.model.path)
  self.readError = not saved and "Settings file unreadable. Fix it on disk before saving." or nil
  self.saved, self.revision = saved or {}, revision
  self.draft, self.output = util.merge(self.saved), output
  self.width, self.height, self.navOffset = WIDTH, HEIGHT, {}
  self.picker, self.confirm, self.message = nil, nil, self.readError
  self.modal = Modal.new(self.app.ctx, {
    output = output, title = "Settings", namespace = "ht-settings",
    width = WIDTH, height = HEIGHT, padding = PAD, gap = 8,
    close_on_escape = false, close_on_backdrop = false,
    on_key = function(ev) self:key(ev) end,
    on_close = function()
      self.modal, self.output, self.focusable, self.statusText = nil, nil, {}, nil
      self.nav, self.form = nil, nil
    end,
  })
  self.modal:track(self.modal.win:onResized(function(size) self:resize(size) end))
  self:render()
  self.modal:open()
end

return Panel
