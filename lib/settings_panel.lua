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
    self.message = applied and "Saved and applied." or "Saved, but applying failed. See ht-shell logs."
    local groups = self.model and self.model.groups[self.category]
    local g = groups and groups[self.selected[self.category] or 1]
    if applied and g and g.layoutEditor then self:render()
    else self:status(self.message) end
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
  if self.columnViews then
    self.columnOffset = self.columnOffset or {}
    for name, view in pairs(self.columnViews) do
      local ok, y = pcall(function() return view.scroll:getCurrentScroll().y end)
      if ok then self.columnOffset[name] = y end
    end
    self.columnViews = nil
  end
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
      if name == self.category and not self.expanded and not self.adding then return end
      self.category, self.expanded, self.adding, self.message = name, nil, nil, self.readError
      self:render()
    end, {active = name == self.category, quiet = true})
  end

  local navHeight = self.height - 2 * PAD - 49 - 46 - 48 - 3 * 8
  local columns = ht.RowLayoutBuilder.begin():gap(20)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, navHeight)):commence()
  body:addChild(columns)

  local groups = self.model.groups[self.category]
  local chosen = self.selected[self.category] or 1
  if chosen > #groups then chosen = 1; self.selected[self.category] = 1 end
  local group = groups[chosen]
  local nav = Modal.scrollList(ht, columns, {width = railWidth, height = navHeight})
  self.nav, nav.category = nav, self.category
  for i, g in ipairs(groups) do
    local row = Modal.splitRow(ht, NAV_ROW, 0)
    nav.column:addChild(row.el)
    self:button(row.left, g.title, railWidth - SCROLL_GAP, function()
      if chosen == i and not self.expanded and not self.adding then return end
      self.selected[self.category], self.expanded, self.adding, self.message = i, nil, nil, self.readError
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

  if group.layoutEditor then
    self.form = nil
    self:renderPositions(inside, paneWidth, navHeight - 52 - hintHeight)
  else
    local form = self:formView(inside, paneWidth, navHeight - 52 - hintHeight)
    self.form = form
    local controlWidth = math.min(300, math.floor(form.width * 0.45))
    for _, f in ipairs(group.fields) do
      if not f.id:match("%.section$") and not f.id:match("%.order$") then
        self:field(form, f, controlWidth)
      end
    end
    Modal.scrollTo(form, formOffset or 0)
  end

  local footer = Modal.splitRow(ht, 48)
  body:addChild(footer.el)
  self.statusRow = footer.left
  self:status(self.message)
  self:button(footer.right, group.layoutEditor and "Reset order" or "Reset section", group.layoutEditor and 112 or 122, function()
    if group.layoutEditor then
      self:resetPlacements()
    else
      for _, f in ipairs(group.fields) do self.draft[f.id] = nil end
    end
    self.expanded = nil
    self:status()
    self:render(self.form and self.form.scroll:getCurrentScroll().y)
  end, {quiet = true})
  self:button(footer.right, "Save & apply", 100, function() self:save() end, {primary = true})

  self.modal:relayout()
  Modal.scrollTo(nav, self.navOffset[self.category] or 0)
end

function Panel:fieldValue(id, fallback)
  if not id then return fallback end
  if self.draft[id] ~= nil then return self.draft[id] end
  local f = self.model.fieldById[id]
  if f then return f.base end
  return fallback
end

function Panel:resolvedSection(e)
  return self:fieldValue(e.sectionId, e.section)
end

function Panel:resolvedOrder(e)
  return tonumber(self:fieldValue(e.orderId, e.order)) or e.order or 999
end

function Panel:columns()
  return Settings.arrange(self.model.entries,
    function(e) return self:resolvedSection(e) end,
    function(e) return self:resolvedOrder(e) end)
end

function Panel:findSelected(cols)
  for _, name in ipairs(Settings.columns) do
    for i, e in ipairs(cols[name]) do
      if e.sectionId == self.selectedPlace then return name, i, e end
    end
  end
end

function Panel:placeLabel(e)
  local title = e.label or e.name or "Custom"
  if not e.name then return title end
  local n = 0
  for _, other in ipairs(self.model.entries) do
    if other.name == e.name then n = n + 1 end
  end
  if n > 1 then return ("%s %d"):format(title, e.idx) end
  return title
end

function Panel:forgetAdded(e)
  local prefix = e.prefix or ""
  if prefix ~= "" then
    for id in pairs(self.draft) do
      if id:sub(1, #prefix) == prefix then self.draft[id] = nil end
    end
  end
  if self.selectedPlace == e.sectionId then self.selectedPlace = nil end
  self.model:drop(e)
end

function Panel:resetPlacements()
  local drop = {}
  for _, e in ipairs(self.model.entries) do
    if e.added then drop[#drop + 1] = e end
  end
  for _, e in ipairs(drop) do self:forgetAdded(e) end
  for id in pairs(self.draft) do
    if id:match("^widget%.%a%w*%.%d+%.section$") or id:match("^widget%.%a%w*%.%d+%.order$")
        or id:match("^layout%.custom%.%d+%.section$") or id:match("^layout%.custom%.%d+%.order$") then
      self.draft[id] = nil
    end
  end
  self.adding, self.selectedPlace = nil, nil
end

function Panel:commit(cols, hidden)
  local values = Settings.placementValues(cols)
  for _, e in ipairs(hidden or {}) do
    if e.added then
      self:forgetAdded(e)
    elseif e.sectionId then
      values[e.sectionId] = "hidden"
      values[e.orderId] = "999"
    end
  end
  for id, value in pairs(values) do
    local f = self.model.fieldById[id]
    if f then self:change(f, value) end
  end
  self:status()
  self:render()
end

function Panel:bindWheel(view, el)
  if not view.onWheel then
    local wheel = 0
    local ht = self.ht
    function view.onWheel(axis, delta)
      if axis == ht.AXIS_AXIS_HORIZONTAL or delta == 0 then return end
      if wheel * delta < 0 then wheel = 0 end
      wheel = wheel + delta
      local steps = math.modf(wheel / 15)
      if steps == 0 then return end
      wheel = wheel - steps * 15
      Modal.scrollTo(view, view.scroll:getCurrentScroll().y + steps * 40)
    end
  end
  pcall(function() el:setMouseAxis(view.onWheel) end)
end

function Panel:columnButton(list, title, active, action)
  local el = self:button(list.column, title, list.width, action, {
    active = active, quiet = not active, left = true, height = 36, view = list,
  })
  self:bindWheel(list, el)
  return el
end

function Panel:renderColumnItems(list, items)
  if #items == 0 then
    local row = Modal.splitRow(self.ht, 32)
    list.column:addChild(row.el)
    row.left:addChild(Modal.text(self.ht, "None yet", {color = colors.fg_muted}))
    return
  end
  for _, e in ipairs(items) do
    self:columnButton(list, self:placeLabel(e), e.sectionId == self.selectedPlace, function()
      self.selectedPlace = e.sectionId
      self.adding = nil
      self:render()
    end)
  end
end

function Panel:renderPicker(list, section)
  for _, e in ipairs(self.model.entries) do
    if e.custom and self:resolvedSection(e) == "hidden" then
      self:columnButton(list, self:placeLabel(e), false, function()
        local cols = self:columns()
        cols[section][#cols[section] + 1] = e
        self.selectedPlace = e.sectionId
        self.adding = nil
        self:commit(cols)
      end)
    end
  end
  local catalog = {}
  for _, item in ipairs(self.model.catalog) do catalog[#catalog + 1] = item end
  table.sort(catalog, function(a, b) return a[2] < b[2] end)
  for _, item in ipairs(catalog) do
    local name, title = item[1], item[2]
    self:columnButton(list, title, false, function()
      local reuse
      for _, e in ipairs(self.model.entries) do
        if e.name == name and self:resolvedSection(e) == "hidden" then reuse = e; break end
      end
      local e = reuse or self.model:admit(name)
      if not e then self:status("That widget cannot be added."); return end
      local cols = self:columns()
      cols[section][#cols[section] + 1] = e
      self.selectedPlace = e.sectionId
      self.adding = nil
      self:commit(cols)
    end)
  end
end

function Panel:moveSelected(target)
  local cols = self:columns()
  local from, index, entry = self:findSelected(cols)
  if not from then return end
  if target == from then
    self:status("Already in " .. Settings.columnLabel[target] .. ".")
    return
  end
  table.remove(cols[from], index)
  cols[target][#cols[target] + 1] = entry
  self:commit(cols)
end

function Panel:shiftSelected(delta)
  local cols = self:columns()
  local from, index = self:findSelected(cols)
  local dest = index + delta
  if not from or dest < 1 or dest > #cols[from] then return end
  cols[from][index], cols[from][dest] = cols[from][dest], cols[from][index]
  self:commit(cols)
end

function Panel:removeSelected()
  local cols = self:columns()
  local from, index, entry = self:findSelected(cols)
  if not from then return end
  table.remove(cols[from], index)
  self.selectedPlace = nil
  self:commit(cols, {entry})
end

function Panel:renderPositions(parent, width, height)
  local ht = self.ht
  local cols = self:columns()
  local selectedName, selectedIndex = self:findSelected(cols)
  local action = Modal.splitRow(ht, 40)
  parent:addChild(action.el)
  if not selectedName then
    action.left:addChild(Modal.text(ht, "Select a widget to move or remove it.", {
      color = colors.fg_muted, clamp = ht.vec2(width - 8, 24),
    }))
  else
    for _, name in ipairs(Settings.columns) do
      local title = Settings.columnLabel[name]
      self:button(action.left, title, 84, function() self:moveSelected(name) end, {
        active = name == selectedName, quiet = name ~= selectedName,
      })
    end
    if selectedIndex > 1 then
      self:button(action.left, "Up", 56, function() self:shiftSelected(-1) end)
    end
    if selectedIndex < #cols[selectedName] then
      self:button(action.left, "Down", 68, function() self:shiftSelected(1) end)
    end
    self:button(action.left, "Remove", 84, function() self:removeSelected() end)
  end

  local rowH = math.max(80, height - 48)
  local row = ht.RowLayoutBuilder.begin():gap(8)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, width, rowH)):commence()
  parent:addChild(row)
  local colW = math.floor((width - 16) / 3)
  self.columnViews = {}
  for _, name in ipairs(Settings.columns) do
    local column = ht.ColumnLayoutBuilder.begin():gap(4)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, colW, rowH)):commence()
    row:addChild(column)
    local head = Modal.splitRow(ht, 36)
    column:addChild(head.el)
    local picking = self.adding == name
    head.left:addChild(Modal.text(ht, picking and ("Add to " .. Settings.columnLabel[name]) or Settings.columnLabel[name], {
      color = colors.fg_strong, clamp = ht.vec2(math.max(40, colW - 78), 24),
    }))
    self:button(head.right, picking and "Back" or "Add", 64, function()
      self.adding = picking and nil or name
      self:render()
    end, {quiet = true})
    local list = Modal.scrollList(ht, column, {width = colW, height = rowH - 44, gap = 4})
    self.columnViews[name] = list
    if picking then self:renderPicker(list, name)
    else self:renderColumnItems(list, cols[name]) end
    Modal.scrollTo(list, (self.columnOffset and self.columnOffset[name]) or 0)
  end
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
  self.expanded, self.adding, self.confirm, self.message = nil, nil, nil, self.readError
  self.columnOffset, self.selectedPlace = {}, nil
  self.modal = Modal.new(self.app.ctx, {
    output = output, title = "Settings", namespace = "ht-settings",
    width = WIDTH, height = HEIGHT, padding = PAD, gap = 8,
    close_on_escape = false, close_on_backdrop = false,
    on_key = function(ev) self:key(ev) end,
    on_close = function()
      self.modal, self.output, self.focusable, self.statusText = nil, nil, {}, nil
      self.nav, self.form, self.statusRow, self.columnViews = nil, nil, nil, nil
    end,
  })
  self.modal:track(self.modal.win:onResized(function(size) self:resize(size) end))
  self:render()
  self.modal:open()
end

return Panel
