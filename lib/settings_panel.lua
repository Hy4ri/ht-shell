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
    text_clamp = true,
  })
  self.focusable[idx] = {activate = action, el = el, view = opts.view, y = opts.y, h = opts.height or 40}
  if opts.view and opts.view.onWheel then el:setMouseAxis(opts.view.onWheel) end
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
      if item.view.onWheel then item.view:reveal(item.y)
      else Modal.revealSpan(item.view, item.y, item.h) end
    end
    if item.text then item.el:focus(true) else item.el:rebuild():commence() end
  end
end

function Panel:status(message)
  self.message = message
  if self.statusRow then
    if not message then
      if not equal(self.draft, self.saved) then message = "Unsaved changes"
      else message = "Changes apply when saved." end
    end
    if self.statusText then self.statusRow:removeChild(self.statusText) end
    local ht = self.ht
    self.statusText = Modal.text(ht, message, {
      color = colors.fg_muted, clamp = ht.vec2(self.width - 2 * PAD - 248, 24),
    })
    self.statusRow:addChild(self.statusText)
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

-- The toolkit does not clip the native textbox's background inside a ScrollArea.
-- Mount only fully visible rows in the form, so there is nothing outside to paint
-- or receive input. The sidebar's button-only list can still scroll natively.
function Panel:formView(parent, width, height)
  local ht = self.ht
  local size = ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, height)
  local frame = ht.NullBuilder.begin():size(size):commence()
  frame:setReceivesMouse(true)
  parent:addChild(frame)

  local view = {ht = ht, width = width - SCROLL_GAP, height = height, rows = {}}
  local shown = math.max(1, math.floor(height / FIELD_ROW))
  local first, last, wheel = 1, 0, 0
  local thumb, thumbHeight
  local function scrollTo(_, pos)
    local limit = math.max(1, #view.rows - shown + 1)
    local start = math.max(1, math.min(limit, math.floor(pos.y / FIELD_ROW) + 1))
    local finish = math.min(#view.rows, start + shown - 1)
    if start == first and finish == last then return end
    local focus = self.focus and self.focusable[self.focus]
    if focus and focus.text and focus.view == view then
      local index = focus.y / FIELD_ROW + 1
      if index < start or index > finish then self:setFocus(nil) end
    end
    for i = first, last do
      if i < start or i > finish then
        local row = view.rows[i]
        if row.input then row.input:focus(false) end
        frame:removeChild(row.el)
      end
    end
    for i = start, finish do
      local el = view.rows[i].el
      el:setAbsolutePosition(ht.vec2(0, (i - start) * FIELD_ROW))
      if i < first or i > last then frame:addChild(el) end
    end
    first, last = start, finish
    if not thumb and limit > 1 then
      local col = util.hex(ht, colors.fg_muted)
      thumbHeight = math.floor(height * shown / #view.rows)
      thumb = ht.RectangleBuilder.begin():color(function() return col end):rounding(2):borderThickness(0)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 5, thumbHeight))
        :commence()
      thumb:setPositionMode(ht.HT_POSITION_ABSOLUTE)
      thumb:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_TOP, true)
      frame:addChild(thumb)
    end
    if thumb then
      thumb:setAbsolutePosition(ht.vec2(width - 6,
        math.floor((start - 1) * (height - thumbHeight) / (limit - 1))))
    end
    frame:forceReposition()
  end
  view.scroll = {
    getCurrentScroll = function() return ht.vec2(0, (first - 1) * FIELD_ROW) end,
    setScroll = scrollTo,
  }
  function view:reveal(y)
    local row = math.floor(y / FIELD_ROW) + 1
    if row < first then Modal.scrollTo(self, y)
    elseif row > last then Modal.scrollTo(self, (row - shown) * FIELD_ROW) end
  end
  function view.onWheel(axis, delta)
    if axis == ht.AXIS_AXIS_HORIZONTAL or delta == 0 then return end
    if wheel * delta < 0 then wheel = 0 end
    wheel = wheel + delta
    local steps = math.modf(wheel / 15)
    if steps == 0 then return end
    wheel = wheel - steps * 15
    scrollTo(nil, ht.vec2(0, (first - 1 + steps) * FIELD_ROW))
  end
  frame:setMouseAxis(view.onWheel)
  return view
end

function Panel:formRow(view)
  local ht = self.ht
  local row = Modal.splitRow(ht, FIELD_ROW)
  row.el:rebuild():size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, view.width, FIELD_ROW)):commence()
  row.el:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  row.el:setPositionFlag(ht.HT_POSITION_FLAG_LEFT | ht.HT_POSITION_FLAG_TOP, true)
  view.rows[#view.rows + 1] = row
  return row, (#view.rows - 1) * FIELD_ROW
end

function Panel:field(view, f, controlWidth)
  local ht = self.ht
  local row, y = self:formRow(view)
  local raw = self.draft[f.id] or f.base
  row.left:addChild(Modal.text(ht, f.title, {clamp = ht.vec2(view.width - controlWidth - 14, 24)}))
  local items = options(f)
  if items then
    local expanded = self.expanded == f.id
    local display = raw ~= "" and raw or "Choose value"
    for _, item in ipairs(items) do if item[1] == raw then display = item[2]; break end end
    local focus = #self.focusable + 1
    self:button(row.right, display .. (expanded and "  ▴" or "  ▾"), controlWidth, function()
      self.expanded = not expanded and f.id or nil
      self:render(view.scroll:getCurrentScroll().y)
      self:setFieldFocus(f.id)
      if self.expanded then
        local nextView = self.form
        local visible = math.floor(nextView.height / FIELD_ROW)
        nextView:reveal(y + math.min(#items, visible - 1) * FIELD_ROW)
      end
    end, {view = view, y = y, height = FIELD_ROW - 14, left = true})
    self.fieldFocus[f.id] = focus
    if expanded then
      for _, item in ipairs(items) do
        local optionRow, optionY = self:formRow(view)
        self:button(optionRow.right, item[2], controlWidth, function()
          self:change(f, item[1])
          self.expanded = nil
          self:render(view.scroll:getCurrentScroll().y)
          self:setFieldFocus(f.id)
        end, {active = item[1] == raw, left = true, view = view, y = optionY, height = FIELD_ROW - 14})
      end
    end
  else
    local box = ht.TextboxBuilder.begin()
      :defaultText(raw)
      :placeholder(f.rule == "list" and "All monitors" or "Default")
      :multiline(false)
      :onTextEdited(function(_, value) self:change(f, value) end)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, controlWidth, 40))
      :commence()
    box:setPositionFlag(ht.HT_POSITION_FLAG_VCENTER, true)
    box:setMouseAxis(view.onWheel)
    row.input = box
    local idx = #self.focusable + 1
    self.focusable[idx] = {text = true, el = box, view = view, y = y, h = FIELD_ROW}
    self.fieldFocus[f.id] = idx
    row.right:addChild(box)
  end
end

function Panel:setFieldFocus(id)
  local index = self.fieldFocus[id]
  if index then self:setFocus(index) end
end

function Panel:save()
  if self.applying then return end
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
    self.expanded = nil
    self:render(reveal)
    self:status(err)
    return
  end
  local candidate, model = self.model.build(self.draft)
  local revision, writeErr = Settings.save(self.model.path, self.draft, self.revision)
  if not revision then self:status("Not saved: " .. tostring(writeErr)); return end
  self.revision, self.saved = revision, util.merge(self.draft)
  -- Run outside the button dispatch, which can still reference the old bar.
  local modal = self.modal
  self.applying = true
  self:status("Applying…")
  self.app.ctx.backend:addIdle(function()
    self.applying = false
    local applied, applyErr = xpcall(self.app.applySettings, debug.traceback, candidate, model)
    if not applied then util.log("error", "applying settings: %s", applyErr) end
    if self.modal ~= modal or not modal then return end
    if applied then self.model = model end
    self:status(applied and "Saved and applied." or "Saved, but applying failed. See ht-shell logs.")
  end)
end

function Panel:close()
  if self.modal then self.modal:close() end
end

function Panel:requestClose()
  if self.expanded then
    local id = self.expanded
    self.expanded = nil
    self:render(self.form.scroll:getCurrentScroll().y)
    self:setFieldFocus(id)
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
      local direction = key == Modal.KEY.PAGE_DOWN and 1 or -1
      if view.onWheel then
        Modal.scrollTo(view, view.scroll:getCurrentScroll().y + direction * FIELD_ROW * math.floor(view.height / FIELD_ROW))
      else
        Modal.scrollPage(view, direction)
      end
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
  self.focus, self.focusable, self.fieldFocus, self.statusRow, self.statusText = nil, {}, {}, nil, nil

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
      if name == self.category and not self.expanded then return end
      self.category, self.expanded, self.message = name, nil, self.readError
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
      if chosen == i and not self.expanded then return end
      self.selected[self.category], self.expanded, self.message = i, nil, self.readError
      self:render()
    end, {active = i == chosen, quiet = true, left = true, view = nav, y = (i - 1) * NAV_ROW})
  end

  local paneWidth = width - railWidth - 20
  local inside = ht.ColumnLayoutBuilder.begin():gap(0)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, paneWidth, navHeight)):commence()
  columns:addChild(inside)
  local paneHeader = Modal.splitRow(ht, 52)
  inside:addChild(paneHeader.el)
  paneHeader.left:addChild(Modal.text(ht, group.title, {font_size = ht.HT_FONT_H3, color = colors.fg_strong,
    clamp = ht.vec2(paneWidth - (group.action and 166 or 0), 40)}))
  if group.action then
    self:button(paneHeader.right, group.actionLabel, 154, function()
      if not equal(self.draft, self.saved) then self:status("Save or discard changes before opening a panel."); return end
      local output = self.output
      self:close()
      self.app[group.action](output)
    end)
  end
  local hintHeight = group.hint and 24 or 0
  if hintHeight > 0 then
    local hint = Modal.splitRow(ht, hintHeight)
    inside:addChild(hint.el)
    hint.left:addChild(Modal.text(ht, group.hint, {color = colors.fg_muted, clamp = ht.vec2(paneWidth, 22)}))
  end

  local form = self:formView(inside, paneWidth, navHeight - 52 - hintHeight)
  self.form = form
  local controlWidth = math.min(300, math.floor(form.width * 0.45))
  for _, f in ipairs(group.fields) do self:field(form, f, controlWidth) end

  local footer = Modal.splitRow(ht, 48)
  body:addChild(footer.el)
  self.statusRow = footer.left
  self:status(self.message)
  self:button(footer.right, "Reset section", 122, function()
    for _, f in ipairs(group.fields) do self.draft[f.id] = nil end
    self.expanded = nil
    self:status()
    self:render(form.scroll:getCurrentScroll().y)
  end, {quiet = true})
  self:button(footer.right, "Save & apply", 100, function() self:save() end, {primary = true})

  Modal.scrollTo(form, formOffset or 0)
  self.modal:relayout()
  Modal.scrollTo(nav, self.navOffset[self.category] or 0)
end

function Panel:resize(size)
  local w, h = math.min(WIDTH, math.floor(size.x) - 32), math.min(HEIGHT, math.floor(size.y) - 32)
  if w < 500 or h < 345 or (w == self.width and h == self.height) then return end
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
  self.expanded, self.confirm, self.message = nil, nil, self.readError
  self.modal = Modal.new(self.app.ctx, {
    output = output, title = "Settings", namespace = "ht-settings",
    width = WIDTH, height = HEIGHT, padding = PAD, gap = 8,
    close_on_escape = false, close_on_backdrop = false,
    on_key = function(ev) self:key(ev) end,
    on_close = function()
      self.modal, self.output, self.focusable, self.statusText = nil, nil, {}, nil
      self.nav, self.form, self.statusRow = nil, nil, nil
    end,
  })
  self.modal:track(self.modal.win:onResized(function(size) self:resize(size) end))
  self:render()
  self.modal:open()
end

return Panel
