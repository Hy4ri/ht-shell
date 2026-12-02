local colors = require("colors")

local WIDTH, HEIGHT, PAD, GAP = 980, 660, 18, 8
local INNER_W = WIDTH - PAD * 2
local RAIL_W = 214
local BODY_H = 464
local PANE_W = INNER_W - RAIL_W - 1 - 28
local ROW_H = 46
local CTRL_W = 300

local function syncLayout(w, h)
  local winW = (type(w) == "number" and w >= 320) and math.floor(w) or WIDTH
  local winH = (type(h) == "number" and h >= 240) and math.floor(h) or HEIGHT
  INNER_W = winW - PAD * 2
  RAIL_W = math.max(150, math.min(214, math.floor(INNER_W * 0.23)))
  PANE_W = math.max(240, INNER_W - RAIL_W - 1 - 28)
  BODY_H = math.max(100, winH - 196)
  CTRL_W = math.max(180, math.min(300, math.floor(PANE_W * 0.43)))
end
local FONT_PICKER_H = 196
local FONT_ROW_H = 30
local FONT_LIMIT = 80
local ICON_PICKER_H = 236
local ICON_ROW_H = 38
local ICON_COLS = 3

local CATEGORIES = { "Bar", "Widgets", "Shell", "Plugins" }

-- Map legacy group.action names to plugin panel ids for "Open <panel>" buttons.
local ACTION_PANEL = {
  toggleBattery = "battery",
  toggleBluetooth = "bluetooth",
  toggleBrightness = "brightness",
  toggleClipboard = "clipboard",
  toggleControlCenter = "control_center",
  toggleEmoji = "emoji",
  toggleIdle = "idle",
  toggleMedia = "media",
  toggleNetwork = "network",
  toggleNightLight = "nightlight",
  toggleNotifications = "notifications",
  togglePower = "power",
  togglePrayers = "prayers",
  toggleAudio = "volume",
  togglePicker = "wallpaper",
  toggleWeather = "weather",
}

local function warnColor() return colors.warning end

local function mutedColor() return colors.muted end

local function placement(id)
  return type(id) == "string" and (id:match("%.section$") or id:match("%.order$"))
end

local function shown(field, problems)
  if not placement(field.id) then return true end
  for _, problem in ipairs(problems or {}) do
    if problem.id == field.id then return true end
  end
end

local function copyMap(tbl)
  local out = {}
  for k, v in pairs(tbl or {}) do out[k] = v end
  return out
end

local function hasChanges(draft, saved)
  saved = saved or {}
  for k, v in pairs(draft or {}) do
    if saved[k] ~= v then return true end
  end
  for k, v in pairs(saved) do
    if (draft or {})[k] ~= v then return true end
  end
  return false
end

local function fieldOptions(f)
  if type(f.rule) ~= "table" or not f.rule.choices then return nil end
  local items = {}
  for _, item in ipairs(f.rule.choices) do
    if type(item) == "string" then
      items[#items + 1] = { item, item:gsub("^%l", string.upper) }
    else
      items[#items + 1] = item
    end
  end
  if f.rule.special == "text?" then
    table.insert(items, 1, { "", "Default" })
  end
  return items
end

local function shortSegmented(items)
  if #items < 2 or #items > 3 then return false end
  for _, item in ipairs(items) do
    if #(item[2] or "") > 13 then return false end
  end
  return true
end

local function pluginSummary(mod)
  local parts = {}
  if mod.widget then parts[#parts + 1] = "Widget" end
  if mod.panel then parts[#parts + 1] = "Panel" end
  if mod.provides and #mod.provides > 0 then
    parts[#parts + 1] = "Seat: " .. table.concat(mod.provides, ", ")
  end
  if #parts == 0 then parts[1] = "Background" end
  return table.concat(parts, " · ")
end

local function sortedKeys(tbl)
  local out = {}
  for k in pairs(tbl or {}) do out[#out + 1] = k end
  table.sort(out)
  return out
end

-- Minimal fallback for headless unit tests that stub only text/button/input.
local function paintMinimal(view, shell, draft, problems, note)
  if view.clear then view:clear() end
  view:text("Settings")
  if note then view:text(note, { color = warnColor() }) end
  local prefs = shell.preferences and shell.preferences()
  local bad = {}
  for _, problem in ipairs(problems or {}) do bad[problem.id] = problem end
  for _, field in ipairs(prefs and prefs.fields or {}) do
    if field.rule ~= "idle-triggers" and shown(field, problems) then
      local raw = draft[field.id]
      if raw == nil then raw = field.base or "" end
      local problem = bad[field.id]
      view:text((problem and "● " or "") .. (field.title or field.id or "Field"),
        problem and { color = warnColor() } or nil)
      if field.rule == "boolean" then
        view:button(tostring(raw) == "true" and "On" or "Off", { onClick = function()
          local nextValue = tostring(raw) == "true" and "false" or "true"
          if nextValue == tostring(field.base) then draft[field.id] = nil
          else draft[field.id] = nextValue end
          paintMinimal(view, shell, draft, nil, nil)
        end })
      else
        view:input({
          value = tostring(raw),
          placeholder = field.title or "",
          onChange = function(txt)
            if txt == (field.base or "") then draft[field.id] = nil
            else draft[field.id] = txt end
          end,
        })
      end
    end
  end
  view:button("Save", { variant = "primary", onClick = function()
    local current = shell.preferences and shell.preferences()
    if not current or not current.validate then
      paintMinimal(view, shell, draft, nil, "Not saved. Settings are not loaded.")
      return
    end
    local ok, err, _, found = current.validate(draft)
    if not ok then
      local text = "Not saved. " .. (err or "Invalid value.")
      if found and #found > 1 then text = text .. ("  (+%d more)"):format(#found - 1) end
      paintMinimal(view, shell, draft, found, text)
      return
    end
    if not shell.saveSettings then
      paintMinimal(view, shell, draft, nil, "Not saved. Settings cannot be written.")
      return
    end
    local saved, saveErr, _, saveProblems = shell.saveSettings(draft)
    if not saved then
      paintMinimal(view, shell, draft, saveProblems, "Not saved. " .. tostring(saveErr))
      return
    end
    paintMinimal(view, shell, draft, nil, "Saved.")
  end })
  view:button("Close", { variant = "ghost", onClick = function()
    if shell.panel and shell.panel.close then shell.panel.close("settings") end
  end })
end

local function openWindow(view, shell)
  local initPrefs = shell.preferences and shell.preferences()
  local initSaved = copyMap(initPrefs and initPrefs.saved)

  if not (view.split and view.row and view.column and view.form and view.scroll) then
    paintMinimal(view, shell, copyMap(initSaved), nil, nil)
    return
  end

  local state = {
    category = "Bar",
    selected = { Bar = 1, Widgets = 1, Shell = 1, Plugins = 1 },
    saved = initSaved,
    draft = copyMap(initSaved),
    problems = nil,
    note = nil,
    noteWarn = false,
    expanded = nil,
    customField = nil,
    confirmClose = false,
    confirmIdleShutdown = false,
    idleMenu = nil,
    revealTrigger = nil,
    selectedPlaceKey = nil,
    addingCol = nil,
    formOffset = 1,
    railOffset = {},
    fontPicker = false,
    fontUnsub = nil,
    iconPicker = nil,
    iconTab = "svg",
    iconUnsub = nil,
  }

  -- Local search service: typing filters the font list without rebuilding the
  -- search box, so it keeps focus. One subscriber at a time, replaced on repaint.
  local fontSubs, fontTerm, fontFamilies = {}, "", {}
  local fontSvc = {}
  function fontSvc.get() return { term = fontTerm, families = fontFamilies } end
  function fontSvc.subscribe(fn)
    fontSubs[#fontSubs + 1] = fn
    return function()
      for i, cb in ipairs(fontSubs) do
        if cb == fn then table.remove(fontSubs, i); break end
      end
    end
  end
  local function notifyFonts()
    for _, fn in ipairs(fontSubs) do pcall(fn, fontSvc.get()) end
  end
  function fontSvc.setTerm(term)
    fontTerm = tostring(term or "")
    notifyFonts()
  end
  function fontSvc.refresh()
    local list = shell.fonts and shell.fonts.list and shell.fonts.list() or {}
    fontFamilies = type(list) == "table" and list or {}
    table.sort(fontFamilies)
    notifyFonts()
  end
  function fontSvc.match(limit)
    local needle = fontTerm:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    local out, total = {}, 0
    for _, family in ipairs(fontFamilies) do
      if needle == "" or family:lower():find(needle, 1, true) then
        total = total + 1
        if not limit or #out < limit then out[#out + 1] = family end
      end
    end
    return out, total
  end

  -- Local search service for the icon picker so typing keeps input focus.
  local iconSubs, iconTerm = {}, ""
  local iconSvc = {}
  function iconSvc.get() return { term = iconTerm } end
  function iconSvc.subscribe(fn)
    iconSubs[#iconSubs + 1] = fn
    return function()
      for i, cb in ipairs(iconSubs) do
        if cb == fn then table.remove(iconSubs, i); break end
      end
    end
  end
  function iconSvc.setTerm(term)
    iconTerm = tostring(term or "")
    for _, fn in ipairs(iconSubs) do pcall(fn, iconSvc.get()) end
  end
  function iconSvc.match(list)
    local needle = iconTerm:gsub("^%s+", ""):gsub("%s+$", ""):lower()
    local out = {}
    for _, item in ipairs(list or {}) do
      if needle == ""
        or (item.name and item.name:lower():find(needle, 1, true))
        or (item.label and item.label:lower():find(needle, 1, true))
        or (item.tags and item.tags:lower():find(needle, 1, true))
        or (item.glyph and item.glyph == needle) then
        out[#out + 1] = item
      end
    end
    return out
  end

  local activeForm, activeRail, footerStatus

  local function defaultStatus(prefs)
    if hasChanges(state.draft, state.saved) then return "Unsaved changes" end
    if prefs and prefs.colorsPending then return "Restart ht-shell to apply saved colors." end
    return "Changes apply when saved."
  end

  local function setDraft(field, value)
    if value == (field.base or "") then
      state.draft[field.id] = nil
    else
      state.draft[field.id] = value
    end
    state.note = nil
    state.noteWarn = false
    if footerStatus and footerStatus.set then
      footerStatus:set(defaultStatus(shell.preferences and shell.preferences()))
    end
  end

  local function fieldValue(prefs, id, fallback)
    if state.draft[id] ~= nil then return state.draft[id] end
    local f = prefs and prefs.fieldById and prefs.fieldById[id]
    if f then return f.base end
    return fallback
  end

  local function arrangedColumns(prefs)
    if not (prefs and prefs.arrange and prefs.entries) then
      return { start = {}, center = {}, ["end"] = {} }
    end
    return prefs.arrange(
      prefs.entries,
      function(e) return fieldValue(prefs, e.sectionId, e.section) end,
      function(e) return fieldValue(prefs, e.orderId, tostring(e.order)) end
    )
  end

  local function findSelected(prefs, cols)
    if not state.selectedPlaceKey then return nil end
    for _, name in ipairs(prefs.columns or { "start", "center", "end" }) do
      for idx, entry in ipairs(cols[name] or {}) do
        if entry.sectionId == state.selectedPlaceKey then return name, idx, entry end
      end
    end
  end

  local function commitColumns(prefs, cols, hidden)
    if not (prefs and prefs.placementValues) then return end
    local values = prefs.placementValues(cols)
    for id, value in pairs(values) do
      local f = prefs.fieldById and prefs.fieldById[id]
      if f then setDraft(f, value) end
    end
    for _, e in ipairs(hidden or {}) do
      if e.added and prefs.drop then
        local prefix = e.prefix or ""
        for k in pairs(state.draft) do
          if prefix ~= "" and k:sub(1, #prefix) == prefix then state.draft[k] = nil end
        end
        prefs:drop(e)
      else
        local sec = prefs.fieldById and prefs.fieldById[e.sectionId]
        if sec then setDraft(sec, "hidden") end
        local ord = prefs.fieldById and prefs.fieldById[e.orderId]
        if ord then setDraft(ord, "999") end
      end
    end
  end

  local function placeLabel(entry)
    local label = entry.label or entry.name or "Widget"
    if entry.idx and entry.idx > 1 then
      label = ("%s (%d)"):format(label, entry.idx)
    end
    return label
  end

  local paint

  local function saveChanges(confirmedShutdown)
    local prefs = shell.preferences and shell.preferences()
    if not prefs or not prefs.validate then
      state.note = "Not saved. Settings are not loaded."
      state.noteWarn = true
      paint(state.formOffset)
      return
    end
    local ok, err, firstId, found = prefs.validate(state.draft)
    if not ok then
      local errorOffset = 1
      local text = "Not saved. " .. (err or "Invalid value.")
      if found and #found > 1 then text = text .. ("  (+%d more)"):format(#found - 1) end
      state.problems = found
      state.note = text
      state.noteWarn = true
      if firstId and prefs.locate then
        local where = prefs.locate(firstId)
        if where then
          state.category = where.category
          state.selected[where.category] = where.group
          if firstId:match("^colors%.") then errorOffset = where.row + 1 end
          if firstId == "idle.triggers" then state.revealTrigger = found and found[1].row end
        end
      end
      paint(errorOffset)
      return
    end
    if not shell.saveSettings then
      state.note = "Not saved. Settings cannot be written."
      state.noteWarn = true
      paint(state.formOffset)
      return
    end
    if confirmedShutdown ~= true and prefs.idleTriggers and prefs.idleTriggers.confirmShutdown(state.draft, state.saved) then
      state.confirmIdleShutdown = true
      paint(state.formOffset)
      return
    end
    local data = copyMap(state.draft)
    if data["idle.triggers"] and prefs.idleTriggers then
      data["idle.triggers"] = prefs.idleTriggers.sortDraft(data["idle.triggers"])
      if data["idle.triggers"] == prefs.fieldById["idle.triggers"].base then data["idle.triggers"] = nil end
    end
    local saved, saveErr, firstSaveId, saveProblems = shell.saveSettings(data)
    if not saved then
      state.problems = saveProblems
      state.note = "Not saved. " .. tostring(saveErr)
      state.noteWarn = true
      if firstSaveId and prefs.locate then
        local where = prefs.locate(firstSaveId)
        if where then
          state.category = where.category
          state.selected[where.category] = where.group
        end
      end
      paint(1)
      return
    end
    state.saved, state.draft = copyMap(data), data
    state.idleMenu = nil
    state.problems = nil
    state.expanded = nil
    local current = shell.preferences and shell.preferences()
    state.note = current and current.colorsPending and "Saved. Restart ht-shell to apply colors."
      or "Saved and applied."
    state.noteWarn = false
    paint(state.formOffset)
  end

  local function paintFontPicker(pane, field, offsetFn)
    local listH = FONT_PICKER_H - 32 - 34 - 10
    local head = pane:split(32, 8)
    head.left:text("System fonts", { role = "heading" })
    head.right:button("Done", {
      width = 76, height = 28,
      variant = "ghost",
      onClick = function()
        state.fontPicker = false
        paint(offsetFn())
      end,
    })
    local search = pane:split(34, 0)
    search.left:input({
      width = PANE_W - 8,
      height = 32,
      value = fontSvc.get().term,
      placeholder = "Search fonts",
      onChange = function(txt) fontSvc.setTerm(txt) end,
    })

    local list = pane:column({ gap = 6, width = PANE_W, height = listH })
    local function render()
      list:clear()
      local form = list:form({
        width = PANE_W, height = listH, rowHeight = FONT_ROW_H, scrollGap = 8,
      })
      local current = state.draft[field.id]
      if current == nil then current = field.base or "" end
      local function choose(family)
        setDraft(field, family)
        state.fontPicker = false
        paint(1)
      end
      local defaultRow = form:row()
      defaultRow.right:button("Default (Sans Serif)", {
        width = form.width, height = 28,
        variant = "ghost", alignLeft = true,
        selected = current == "",
        onClick = function() choose("") end,
      })
      local matches, total = fontSvc.match(FONT_LIMIT)
      for _, family in ipairs(matches) do
        local row = form:row()
        row.right:button(family, {
          width = form.width, height = 28,
          variant = family == current and "secondary" or "ghost",
          selected = family == current,
          alignLeft = true,
          onClick = function() choose(family) end,
        })
      end
      local hintRow = form:row()
      if total == 0 then
        hintRow.right:text("No fonts match that search.", { role = "caption" })
      elseif total > FONT_LIMIT then
        hintRow.right:text(("Showing %d of %d fonts. Keep typing to narrow."):format(FONT_LIMIT, total),
          { role = "caption" })
      else
        hintRow.right:text(("%d fonts"):format(total), { role = "caption" })
      end
      form:finish(1)
    end
    if state.fontUnsub then state.fontUnsub() end
    state.fontUnsub = fontSvc.subscribe(render)
    render()
  end

  local function paintIconPicker(pane, field, offsetFn)
    local icons = shell.icons or {}
    local current = state.draft[field.id]
    if current == nil then current = field.base or "" end
    local function choose(val)
      setDraft(field, val)
      state.iconPicker = nil
      paint(offsetFn())
    end

    local head = pane:split(32, 6)
    head.left:text("Icon · " .. (field.title or "Widget"), { role = "heading", clamp = PANE_W - 340 })
    for _, tab in ipairs({ { "svg", "SVG", 56 }, { "nerd", "Nerd", 60 }, { "file", "File", 52 } }) do
      head.right:button(tab[2], {
        width = tab[3], height = 28,
        variant = "secondary",
        selected = state.iconTab == tab[1],
        onClick = function()
          if state.iconTab == tab[1] then return end
          state.iconTab = tab[1]
          paint(offsetFn())
        end,
      })
    end
    head.right:button("Default", {
      width = 72, height = 28,
      variant = "ghost",
      onClick = function() choose("") end,
    })
    head.right:button("Done", {
      width = 60, height = 28,
      variant = "ghost",
      onClick = function()
        state.iconPicker = nil
        paint(offsetFn())
      end,
    })

    if state.iconTab == "file" then
      local fileVal = tostring(current or "")
      local hint = pane:split(24, 0)
      hint.left:text("Path to an .svg (or image) file. SVGs using currentColor match bar text.", {
        role = "caption", clamp = PANE_W - 8,
      })
      local entry = pane:split(38, 6)
      entry.left:input({
        width = PANE_W - 170, height = 34,
        value = fileVal,
        placeholder = "~/icons/custom.svg",
        onChange = function(txt) fileVal = tostring(txt or "") end,
      })
      entry.right:button("Apply", {
        width = 78, height = 34,
        variant = "primary",
        onClick = function() choose(fileVal) end,
      })
      entry.right:button("Clear", {
        width = 72, height = 34,
        variant = "secondary",
        onClick = function() choose("") end,
      })
      if fileVal ~= "" then
        local prev = pane:split(30, 8)
        prev.left:text("Current:", { role = "caption" })
        prev.left:icon(fileVal, { size = 18 })
        prev.left:text(fileVal, { role = "caption", clamp = PANE_W - 120 })
      end
      return
    end

    local listH = ICON_PICKER_H - 32 - 34 - 12
    local search = pane:split(34, 0)
    search.left:input({
      width = PANE_W - 8, height = 32,
      value = iconSvc.get().term,
      placeholder = state.iconTab == "nerd" and "Search Nerd Font icons..." or "Search SVG icons...",
      onChange = function(txt) iconSvc.setTerm(txt) end,
    })

    local list = pane:column({ gap = 6, width = PANE_W, height = listH })
    local function render()
      list:clear()
      local form = list:form({
        width = PANE_W, height = listH, rowHeight = ICON_ROW_H, scrollGap = 10,
      })
      local rawList = state.iconTab == "nerd"
        and (icons.nerdList and icons.nerdList() or {})
        or (icons.svgList and icons.svgList() or {})
      local matches = iconSvc.match(rawList)
      if #matches == 0 then
        local r = form:row()
        r.left:text("No icons match that search.", { role = "caption" })
      else
        local btnW = math.floor((form.width - (ICON_COLS - 1) * 6) / ICON_COLS)
        for i = 1, #matches, ICON_COLS do
          local r = form:row()
          for c = 0, ICON_COLS - 1 do
            local item = matches[i + c]
            if item then
              local active = tostring(current) == item.value
              if state.iconTab == "nerd" then
                r.left:button(item.glyph .. "  " .. item.label, {
                  width = btnW, height = 32,
                  variant = active and "secondary" or "ghost",
                  selected = active,
                  alignLeft = true,
                  onClick = function() choose(item.value) end,
                })
              else
                r.left:button(item.label, {
                  width = btnW, height = 32,
                  icon = item.icon,
                  icon_size = 16,
                  variant = active and "secondary" or "ghost",
                  selected = active,
                  alignLeft = true,
                  onClick = function() choose(item.value) end,
                })
              end
            end
          end
        end
      end
      form:finish(1)
    end
    if state.iconUnsub then state.iconUnsub() end
    state.iconUnsub = iconSvc.subscribe(render)
    render()
  end

  local function paintPositions(pane, prefs, contentH)
    local cols = arrangedColumns(prefs)
    local colNames = prefs.columns or { "start", "center", "end" }
    local colLabels = prefs.columnLabel or { start = "Start", center = "Middle", ["end"] = "End" }
    local selCol, selIdx, selEntry = findSelected(prefs, cols)

    local bar = pane:split(36, 8)
    if state.addingCol then
      bar.left:text("Pick a widget to add to " .. (colLabels[state.addingCol] or state.addingCol) .. ", or click Back.", {
        role = "caption", clamp = PANE_W - 12,
      })
    elseif not selCol then
      bar.left:text("Select a widget below to move, reorder, or remove it.", {
        role = "caption", clamp = PANE_W - 12,
      })
    else
      for _, name in ipairs(colNames) do
        bar.left:button(colLabels[name], {
          width = 80, height = 32,
          variant = "secondary",
          selected = name == selCol,
          onClick = function()
            local livePrefs = shell.preferences and shell.preferences() or prefs
            local liveCols = arrangedColumns(livePrefs)
            local c, idx, entry = findSelected(livePrefs, liveCols)
            if not c or name == c then return end
            table.remove(liveCols[c], idx)
            liveCols[name][#liveCols[name] + 1] = entry
            commitColumns(livePrefs, liveCols)
            paint()
          end,
        })
      end
      bar.left:button("Up", {
        width = 60, height = 32,
        variant = "secondary",
        enabled = selIdx > 1,
        onClick = function()
          local livePrefs = shell.preferences and shell.preferences() or prefs
          local liveCols = arrangedColumns(livePrefs)
          local c, idx = findSelected(livePrefs, liveCols)
          if not c or idx <= 1 then return end
          liveCols[c][idx], liveCols[c][idx - 1] = liveCols[c][idx - 1], liveCols[c][idx]
          commitColumns(livePrefs, liveCols)
          paint()
        end,
      })
      bar.left:button("Down", {
        width = 76, height = 32,
        variant = "secondary",
        enabled = selIdx < #cols[selCol],
        onClick = function()
          local livePrefs = shell.preferences and shell.preferences() or prefs
          local liveCols = arrangedColumns(livePrefs)
          local c, idx = findSelected(livePrefs, liveCols)
          if not c or idx >= #liveCols[c] then return end
          liveCols[c][idx], liveCols[c][idx + 1] = liveCols[c][idx + 1], liveCols[c][idx]
          commitColumns(livePrefs, liveCols)
          paint()
        end,
      })
      bar.right:button("Remove", {
        width = 96, height = 32,
        variant = "danger",
        onClick = function()
          local livePrefs = shell.preferences and shell.preferences() or prefs
          local liveCols = arrangedColumns(livePrefs)
          local c, idx, entry = findSelected(livePrefs, liveCols)
          if not c then return end
          table.remove(liveCols[c], idx)
          state.selectedPlaceKey = nil
          commitColumns(livePrefs, liveCols, { entry })
          paint()
        end,
      })
    end

    local gridH = math.max(120, contentH - 46)
    local colW = math.floor((PANE_W - 42) / 3)
    local grid = pane:row({ gap = 10, width = PANE_W, height = gridH })
    for ci, name in ipairs(colNames) do
      if ci > 1 then
        grid:separator({ vertical = true, height = gridH })
      end
      local col = grid:column({ gap = 8, width = colW, height = gridH })
      local picking = state.addingCol == name
      local head = col:split(30, 6)
      head.left:text(picking and ("Add to " .. colLabels[name]) or colLabels[name], {
        role = "body",
        color = colors.fg,
        clamp = colW - 88,
      })
      head.right:button(picking and "Back" or "+ Add", {
        width = 78, height = 28,
        variant = "secondary",
        onClick = function()
          state.addingCol = picking and nil or name
          paint()
        end,
      })
      local list = col:form({ width = colW, height = gridH - 42, rowHeight = 36, scrollGap = 10 })
      if picking then
        for _, item in ipairs(prefs.catalog or {}) do
          local widgetId, widgetTitle = item[1], item[2]
          local r = list:row()
          r.left:button("+ " .. widgetTitle, {
            width = list.width, height = 32,
            variant = "secondary",
            alignLeft = true,
            onClick = function()
              local livePrefs = shell.preferences and shell.preferences() or prefs
              local liveCols = arrangedColumns(livePrefs)
              local entry
              for _, e in ipairs(livePrefs.entries or {}) do
                if e.name == widgetId and fieldValue(livePrefs, e.sectionId, e.section) == "hidden" then
                  entry = e
                  break
                end
              end
              if not entry and livePrefs.admit then entry = livePrefs:admit(widgetId) end
              if entry then
                liveCols[name][#liveCols[name] + 1] = entry
                state.selectedPlaceKey = entry.sectionId
                state.addingCol = nil
                commitColumns(livePrefs, liveCols)
                paint()
              end
            end,
          })
        end
      else
        local items = cols[name] or {}
        if #items == 0 then
          local r = list:row()
          r.left:text("No widgets", { role = "caption", clamp = list.width - 8 })
        else
          for _, entry in ipairs(items) do
            local r = list:row()
            r.left:button(placeLabel(entry), {
              width = list.width, height = 32,
              variant = "secondary",
              alignLeft = true,
              selected = entry.sectionId == state.selectedPlaceKey,
              onClick = function()
                state.selectedPlaceKey = (state.selectedPlaceKey == entry.sectionId) and nil or entry.sectionId
                paint()
              end,
            })
          end
        end
      end
      list:finish(1)
    end
  end

  local function paintFieldRow(form, field, bad, formOffsetFn, prefs)
    local raw = state.draft[field.id]
    if raw == nil then raw = field.base or "" end
    local problem = bad[field.id]
    local row = form:row()
    local labelText = (problem and "● " or "") .. (field.title or field.id or "Field")
    row.left:text(labelText, {
      role = "body",
      color = problem and warnColor() or colors.fg,
      clamp = form.width - CTRL_W - 18,
    })

    if field.id:match("^colors%.") then
      local swatch = row.right:swatch(state.saved[field.id] or field.base,
        { width = 34, height = 34, hex_only = true })
      swatch:set(raw)
      row.right:input({
        width = CTRL_W - 42, height = 34, value = raw,
        placeholder = "#RRGGBB or #RRGGBBAA",
        onChange = function(txt)
          setDraft(field, txt)
          swatch:set(txt)
        end,
      })
      return
    end

    if field.rule == "color_var" or field.rule == "color_var?" then
      local vars = (prefs and prefs.colorVars) or {}
      local labelByKey = {}
      for _, item in ipairs(vars) do labelByKey[item.key] = item.label end
      local rawStr = tostring(raw or "")
      local isOptional = field.rule == "color_var?"
      local inheritedKey
      if field.inheritFrom then
        inheritedKey = state.draft[field.inheritFrom]
        if inheritedKey == nil and prefs and prefs.fieldById and prefs.fieldById[field.inheritFrom] then
          inheritedKey = prefs.fieldById[field.inheritFrom].base
        end
      end
      local activeKey = (rawStr ~= "" and rawStr) or inheritedKey or ""
      local activeHex = (activeKey ~= "" and colors[activeKey]) or colors.transparent
      local activeLabel = labelByKey[activeKey] or (activeKey ~= "" and activeKey or "None")
      local display = (isOptional and rawStr == "" and inheritedKey)
        and ("Default · " .. activeLabel) or activeLabel
      local expanded = state.expanded == field.id

      local hasSwatch = type(row.right.swatch) == "function"
      if hasSwatch then
        row.right:swatch(activeHex, { width = 34, height = 34, hex_only = true })
      end
      row.right:button(display .. (expanded and "  ▴" or "  ▾"), {
        width = hasSwatch and (CTRL_W - 42) or CTRL_W, height = 34,
        variant = "secondary",
        alignLeft = true,
        onClick = function()
          state.expanded = not expanded and field.id or nil
          paint(formOffsetFn())
        end,
      })

      if expanded then
        if isOptional and inheritedKey then
          local inhHex = colors[inheritedKey] or colors.transparent
          local inhLabel = labelByKey[inheritedKey] or inheritedKey
          local optRow = form:row()
          local isDefault = rawStr == ""
          local optHasSwatch = type(optRow.right.swatch) == "function"
          if optHasSwatch then
            optRow.right:swatch(inhHex, { width = 32, height = 32, hex_only = true })
          end
          optRow.right:button("Default (" .. inhLabel .. ")", {
            width = optHasSwatch and (CTRL_W - 40) or CTRL_W, height = 32,
            variant = isDefault and "secondary" or "ghost",
            selected = isDefault,
            alignLeft = true,
            onClick = function()
              setDraft(field, "")
              state.expanded = nil
              paint(formOffsetFn())
            end,
          })
        end
        for _, item in ipairs(vars) do
          local optRow = form:row()
          local selected = rawStr == item.key
          local optHasSwatch = type(optRow.right.swatch) == "function"
          if optHasSwatch then
            optRow.right:swatch(colors[item.key] or colors.transparent, {
              width = 32, height = 32, hex_only = true,
            })
          end
          optRow.right:button(item.label, {
            width = optHasSwatch and (CTRL_W - 40) or CTRL_W, height = 32,
            variant = selected and "secondary" or "ghost",
            selected = selected,
            alignLeft = true,
            onClick = function()
              setDraft(field, item.key)
              state.expanded = nil
              paint(formOffsetFn())
            end,
          })
        end
      end
      return
    end

    if field.rule == "boolean" then
      local isOn = tostring(raw) == "true"
      local half = math.floor((CTRL_W - 6) / 2)
      row.right:button("Off", {
        width = half, height = 34,
        variant = "secondary",
        selected = not isOn,
        onClick = function()
          setDraft(field, "false")
          paint(formOffsetFn())
        end,
      })
      row.right:button("On", {
        width = half, height = 34,
        variant = "secondary",
        selected = isOn,
        onClick = function()
          setDraft(field, "true")
          paint(formOffsetFn())
        end,
      })
      return
    end

    local items = fieldOptions(field)
    if items then
      local allowCustom = type(field.rule) == "table" and field.rule.allowCustom == true
      if not allowCustom and shortSegmented(items) then
        local segW = math.floor((CTRL_W - (#items - 1) * 6) / #items)
        for _, item in ipairs(items) do
          local active = item[1] == tostring(raw)
          row.right:button(item[2], {
            width = segW, height = 34,
            variant = "secondary",
            selected = active,
            onClick = function()
              setDraft(field, item[1])
              paint(formOffsetFn())
            end,
          })
        end
      else
        local expanded = state.expanded == field.id
        local rawStr = tostring(raw)
        local matched = false
        local display = rawStr ~= "" and rawStr or "Choose..."
        for _, item in ipairs(items) do
          if item[1] == rawStr then
            display = item[2]
            matched = true
            break
          end
        end
        local isCustom = allowCustom and ((not matched and rawStr ~= "") or state.customField == field.id)
        if isCustom then
          display = "Custom command"
        end
        row.right:button(display .. (expanded and "  ▴" or "  ▾"), {
          width = CTRL_W, height = 34,
          variant = "secondary",
          alignLeft = true,
          onClick = function()
            state.expanded = not expanded and field.id or nil
            paint(formOffsetFn())
          end,
        })
        if expanded then
          for _, item in ipairs(items) do
            local optRow = form:row()
            local selected = not (state.customField == field.id) and item[1] == rawStr
            optRow.right:button(item[2], {
              width = CTRL_W, height = 32,
              variant = selected and "secondary" or "ghost",
              selected = selected,
              alignLeft = true,
              onClick = function()
                if state.customField == field.id then state.customField = nil end
                setDraft(field, item[1])
                state.expanded = nil
                paint(formOffsetFn())
              end,
            })
          end
          if allowCustom then
            local customOptRow = form:row()
            customOptRow.right:button("Custom command...", {
              width = CTRL_W, height = 32,
              variant = isCustom and "secondary" or "ghost",
              selected = isCustom,
              alignLeft = true,
              onClick = function()
                state.customField = field.id
                state.expanded = nil
                paint(formOffsetFn())
              end,
            })
          end
        end
        if isCustom then
          local cmdRow = form:row()
          cmdRow.left:text("Command", {
            role = "caption",
            clamp = form.width - CTRL_W - 18,
          })
          local cmdVal = (not matched) and rawStr or ""
          cmdRow.right:input({
            width = CTRL_W,
            height = 34,
            value = cmdVal,
            placeholder = "Shell command (e.g. pavucontrol)",
            onChange = function(txt)
              setDraft(field, txt)
            end,
          })
        end
      end
      return
    end

    local hasFonts = field.id == "font.family" and type(shell.fonts) == "table"
      and type(shell.fonts.list) == "function"
    local isIcon = field.rule == "icon?"
    row.right:input({
      width = (hasFonts or isIcon) and (CTRL_W - 84) or CTRL_W,
      height = 34,
      value = tostring(raw),
      placeholder = field.rule == "list" and "All monitors"
        or (hasFonts and "Default (Sans Serif)"
        or (isIcon and "Default icon" or "Default")),
      onChange = function(txt)
        setDraft(field, txt)
      end,
    })
    if hasFonts then
      row.right:button(state.fontPicker and "Hide" or "Browse", {
        width = 78, height = 34,
        variant = "secondary",
        selected = state.fontPicker == true,
        onClick = function()
          state.fontPicker = not state.fontPicker
          if state.fontPicker then fontSvc.refresh() end
          paint(formOffsetFn())
        end,
      })
    elseif isIcon then
      local open = state.iconPicker == field.id
      row.right:button(open and "Hide" or "Pick", {
        width = 78, height = 34,
        variant = "secondary",
        selected = open,
        onClick = function()
          if open then
            state.iconPicker = nil
          else
            state.iconPicker = field.id
            local v = tostring(raw or "")
            if v:sub(1, 5) == "file:" or v:sub(1, 1) == "/" or v:sub(1, 2) == "~/" or v:lower():match("%.svg$") then
              state.iconTab = "file"
            elseif v ~= "" and not v:match("^svg:") then
              state.iconTab = "nerd"
            else
              state.iconTab = "svg"
            end
            iconSvc.setTerm("")
          end
          paint(formOffsetFn())
        end,
      })
    end
  end

  local function paintIdleTriggers(head, form, prefs, problem, offsetFn, preceding)
    local field, spec = prefs.fieldById["idle.triggers"], prefs.idleTriggers
    local rows, err = spec.decode(state.draft[field.id])
    if not rows then rows = {} end
    local compact = form.width < 500
    local delayWidth, toggleWidth = compact and 72 or 96, compact and 50 or 56
    local actionWidth = math.min(224, form.width - delayWidth - toggleWidth - 156)
    local menuWidth = math.min(224, math.floor((form.width - 8) / 2))
    local n, reveal = preceding, nil
    local function nextRow()
      n = n + 1
      return form:row()
    end
    local function change()
      setDraft(field, spec.encode(rows))
      local keep = {}
      for _, p in ipairs(state.problems or {}) do if p.id ~= field.id then keep[#keep + 1] = p end end
      state.problems = keep
    end
    head.left:text(("Triggers  %d / %d"):format(#rows, spec.limit), { role = "heading" })
    head.right:button("Add trigger", { width = 140, height = 34, enabled = #rows < spec.limit,
      variant = "secondary", onClick = function()
        rows[#rows + 1] = { after = "300", action = "lock", enabled = true }
        change()
        state.idleMenu, state.revealTrigger = nil, #rows
        paint(offsetFn())
      end,
    })
    if #rows == 0 then
      nextRow().left:text(err or "No triggers. Add one to run an action after inactivity.", { role = "caption" })
    end
    for index, trigger in ipairs(rows) do
      local row = nextRow()
      if state.revealTrigger == index then reveal = n end
      local invalid = problem and problem.row == index
      local tone = invalid and warnColor() or (trigger.enabled and colors.fg or colors.muted)
      row.left:text("At", { role = "body", color = tone })
      row.left:input({ width = delayWidth, height = 34, value = trigger.after, placeholder = "Seconds",
        onChange = function(value) trigger.after = value; change() end,
      })
      row.left:text("s", { role = "caption", color = tone })
      local label = "Choose action"
      for _, option in ipairs(spec.options) do if trigger.action == option[1] then label = option[2]; break end end
      if trigger.action == "command" then label = actionWidth < 190 and "Command" or "Shell command" end
      local expanded = state.idleMenu == index
      row.right:button(label .. (expanded and "  ▴" or "  ▾"), { width = actionWidth, height = 34,
        alignLeft = true, variant = "secondary", onClick = function()
          state.idleMenu = not expanded and index or nil
          paint(offsetFn())
        end,
      })
      row.right:button(trigger.enabled and "On" or "Off", { width = toggleWidth, height = 34,
        variant = "secondary", selected = trigger.enabled, onClick = function()
          trigger.enabled = not trigger.enabled
          change()
          paint(offsetFn())
        end,
      })
      row.right:button("Remove", { width = 88, height = 34, variant = "ghost", onClick = function()
        table.remove(rows, index)
        change()
        state.idleMenu = nil
        paint(offsetFn())
      end })
      if expanded then
        local menu
        for position, option in ipairs(spec.options) do
          if position % 2 == 1 then menu = nextRow().right end
          local action, title = option[1], option[2]
          if action == "command" and menuWidth < 213 then title = "Run command" end
          menu:button(title, { width = menuWidth, height = 32, alignLeft = true,
            variant = "secondary", selected = action == trigger.action, onClick = function()
              trigger.action = action
              change()
              state.idleMenu, state.revealTrigger = nil, index
              paint(offsetFn())
            end,
          })
        end
        reveal = n
      end
      if trigger.action == "command" then
        local command = nextRow()
        command.left:text("Shell command", { role = "caption", color = tone })
        command.right:input({ width = math.min(440, form.width - 152), height = 34, value = trigger.command or "",
          placeholder = "Command to run as your user", onChange = function(value) trigger.command = value; change() end,
        })
        if state.revealTrigger == index then reveal = n end
      end
      if invalid then
        nextRow().left:text(problem.message, { role = "caption", color = warnColor(), clamp = form.width - 16 })
        if state.revealTrigger == index then reveal = n end
      end
    end
    state.revealTrigger = nil
    return reveal
  end

  local function paintPluginsPane(pane, plugins, chosenIdx, contentH)
    local order = plugins and plugins.order or {}
    local byId = plugins and plugins.byId or {}

    if chosenIdx == 1 then
      local form = pane:form({ width = PANE_W, height = contentH, rowHeight = ROW_H })
      activeForm = form
      for i, id in ipairs(order) do
        local mod = byId[id]
        if mod then
          local row = form:row()
          row.left:text(id .. "  (" .. pluginSummary(mod) .. ")", {
            role = "body",
            clamp = form.width - 236,
          })
          if mod.panel and id ~= "settings" then
            row.right:button("Open panel", {
              width = 124, height = 32,
              variant = "secondary",
              onClick = function()
                if shell.panel and shell.panel.toggle then shell.panel.toggle(id) end
              end,
            })
          end
          row.right:button("Inspect", {
            width = 86, height = 32,
            variant = "secondary",
            onClick = function()
              state.selected.Plugins = i + 1
              paint(1)
            end,
          })
        end
      end
      form:finish(state.formOffset)
      return
    end

    local id = order[chosenIdx - 1]
    local mod = id and byId[id]
    if not mod then
      pane:text("Plugin not loaded.", { role = "caption" })
      return
    end

    local form = pane:form({ width = PANE_W, height = contentH, rowHeight = ROW_H })
    activeForm = form

    local capRow = form:row()
    capRow.left:text("Capabilities", { role = "caption", clamp = 220 })
    capRow.right:text(pluginSummary(mod), { role = "body", clamp = 420 })

    local actions = sortedKeys(mod.actions)
    if #actions > 0 then
      local actRow = form:row()
      actRow.left:text("Actions", { role = "caption", clamp = 220 })
      actRow.right:text(table.concat(actions, ", "), { role = "body", clamp = 420 })
    end

    local declared = mod.settings or {}
    if #declared == 0 then
      local emptyRow = form:row()
      emptyRow.left:text("No plugin-specific schema settings declared.", {
        role = "caption", clamp = form.width - 20,
      })
    else
      for _, field in ipairs(declared) do
        local sRow = form:row()
        local val = shell.config and shell.config(id, field.key)
        if val == nil then val = field.default end
        sRow.left:text(("%s  (%s · %s)"):format(field.key, field.scope or "plugin", field.type or "text"), {
          role = "body", clamp = form.width - 240,
        })
        sRow.right:text(tostring(val == nil and "default" or val), {
          role = "caption", clamp = 220,
        })
      end
    end
    form:finish(state.formOffset)
  end

  paint = function(keepOffset)
    if state.fontUnsub then
      state.fontUnsub()
      state.fontUnsub = nil
    end
    if state.iconUnsub then
      state.iconUnsub()
      state.iconUnsub = nil
    end
    local fontPickerOpen = false
    local iconPickerField = nil
    if activeRail and activeRail.getOffset then
      state.railOffset[state.category] = activeRail:getOffset()
    end
    state.formOffset = keepOffset or 1
    activeForm, activeRail, footerStatus = nil, nil, nil
    if view.size then syncLayout(view:size()) else syncLayout(WIDTH, HEIGHT) end
    view:clear()

    local prefs = shell.preferences and shell.preferences()
    local plugins = shell.plugins and shell.plugins()

    local bad, badCat, badGroup = {}, {}, {}
    for _, problem in ipairs(state.problems or {}) do
      bad[problem.id] = problem
      if problem.category then badCat[problem.category] = true end
      if problem.category and problem.group then
        badGroup[problem.category .. "::" .. problem.group] = true
      end
    end

    local dirty = hasChanges(state.draft, state.saved)

    -- 1. Header
    local header = view:split(38, 10)
    header.left:text("Settings", { role = "title" })
    header.right:button("", {
      icon = "svg:close",
      width = 32, height = 32,
      variant = "ghost",
      onClick = function()
        if hasChanges(state.draft, state.saved) and not state.confirmClose then
          state.confirmIdleShutdown = false
          state.confirmClose = true
          paint(state.formOffset)
          return
        end
        if shell.panel and shell.panel.close then shell.panel.close("settings") end
      end,
    })

    if state.confirmIdleShutdown then
      view:separator()
      view:spacer(24)
      view:text("Enable automatic shutdown?", { role = "heading" })
      view:text("This can power off your computer while you are away. Saving does not shut it down now.", { role = "caption" })
      view:spacer(8)
      local confirmation = view:split(40, 10)
      confirmation.left:button("Keep editing", { width = 136, height = 36, variant = "secondary",
        onClick = function() state.confirmIdleShutdown = false; paint(state.formOffset) end })
      confirmation.left:button("Save schedule", { width = 172, height = 36, variant = "danger",
        onClick = function() state.confirmIdleShutdown = false; saveChanges(true) end })
      if view.relayout then view:relayout() end
      return
    end

    if state.confirmClose then
      view:separator()
      view:spacer(24)
      view:text("Close without saving changes?", { role = "heading" })
      view:text("You have unsaved settings changes that will be lost.", { role = "caption" })
      view:spacer(8)
      local confirmRow = view:split(40, 10)
      confirmRow.left:button("Keep editing", {
        width = 136, height = 36,
        variant = "secondary",
        onClick = function()
          state.confirmClose = false
          paint(state.formOffset)
        end,
      })
      confirmRow.left:button("Discard & close", {
        width = 152, height = 36,
        variant = "danger",
        onClick = function()
          if shell.panel and shell.panel.close then shell.panel.close("settings") end
        end,
      })
      if view.relayout then view:relayout() end
      return
    end

    -- 2. Top Category Tabs
    local tabBar = view:split(38, 8)
    for _, cat in ipairs(CATEGORIES) do
      local label = (badCat[cat] and "● " or "") .. cat
      tabBar.left:button(label, {
        width = 116, height = 34,
        variant = "ghost",
        selected = state.category == cat,
        onClick = function()
          if state.category == cat then return end
          state.category = cat
          state.expanded = nil
          state.customField = nil
          state.fontPicker = false
          state.iconPicker = nil
          state.addingCol = nil
          paint(1)
        end,
      })
    end
    if dirty then
      tabBar.right:text("● Unsaved changes", { role = "caption", color = warnColor() })
    end

    -- 3. Top hairline
    view:separator()

    -- 4. Main two-column split (Left sidebar rail + vertical rule + Right pane)
    local mainRow = view:row({ gap = 14, width = INNER_W, height = BODY_H })
    local rail = mainRow:form({ width = RAIL_W, height = BODY_H, rowHeight = 38, scrollGap = 10 })
    activeRail = rail
    mainRow:separator({ vertical = true, height = BODY_H })
    local pane = mainRow:column({ gap = 6, width = PANE_W, height = BODY_H })

    local activeGroupObj = nil

    if state.category == "Plugins" then
      local order = plugins and plugins.order or {}
      local count = #order + 1
      local chosen = state.selected.Plugins or 1
      if chosen > count then chosen = 1; state.selected.Plugins = 1 end

      local ovRow = rail:row()
      ovRow.left:button(("Overview (%d)"):format(#order), {
        width = rail.width, height = 34,
        variant = chosen == 1 and "active" or "ghost",
        alignLeft = true,
        onClick = function()
          if chosen == 1 then return end
          state.selected.Plugins = 1
          paint(1)
        end,
      })
      for i, id in ipairs(order) do
        local pRow = rail:row()
        pRow.left:button(id, {
          width = rail.width, height = 34,
          variant = chosen == (i + 1) and "active" or "ghost",
          alignLeft = true,
          onClick = function()
            if chosen == (i + 1) then return end
            state.selected.Plugins = i + 1
            paint(1)
          end,
        })
      end
      rail:finish(state.railOffset[state.category] or 1)

      local paneHead = pane:split(38, 8)
      if chosen == 1 then
        paneHead.left:text(("Loaded plugins (%d)"):format(#order), { role = "heading" })
      else
        local pid = order[chosen - 1]
        local mod = pid and plugins and plugins.byId[pid]
        paneHead.left:text(pid or "Plugin", { role = "heading" })
        if mod and mod.panel and pid ~= "settings" then
          paneHead.right:button("Open panel", {
            width = 124, height = 32,
            variant = "secondary",
            onClick = function()
              if shell.panel and shell.panel.toggle then shell.panel.toggle(pid) end
            end,
          })
        end
      end

      local hintRow = pane:split(22, 0)
      hintRow.left:text(
        chosen == 1 and "Plugins enabled in config.lua. Inspect one or open its panel directly."
          or "Plugin capabilities, actions, and declared schema settings.",
        { role = "caption", clamp = PANE_W - 8 }
      )
      paintPluginsPane(pane, plugins, chosen, BODY_H - 38 - 22 - 12)
    else
      local groups = prefs and prefs.groups and prefs.groups[state.category] or {}
      local chosen = state.selected[state.category] or 1
      if chosen > #groups then chosen = 1; state.selected[state.category] = 1 end
      activeGroupObj = groups[chosen]

      for i, g in ipairs(groups) do
        local flagged = badGroup[state.category .. "::" .. (g.title or "")]
        local gRow = rail:row()
        gRow.left:button((flagged and "● " or "") .. (g.title or "Section"), {
          width = rail.width, height = 34,
          variant = i == chosen and "active" or "ghost",
          alignLeft = true,
          onClick = function()
            if chosen == i then return end
            state.selected[state.category] = i
            state.expanded = nil
            state.customField = nil
            state.idleMenu = nil
            state.fontPicker = false
            state.iconPicker = nil
            state.addingCol = nil
            paint(1)
          end,
        })
      end
      rail:finish(state.railOffset[state.category] or 1)

      if activeGroupObj then
        local actionLabel = activeGroupObj.actionLabel or "Open panel"
        local actionW = activeGroupObj.action and math.max(140, math.min(230, #actionLabel * 9 + 34)) or 0
        local paneHead = pane:split(38, 8)
        paneHead.left:text(activeGroupObj.title or state.category, {
          role = "heading",
          clamp = PANE_W - (actionW > 0 and (actionW + 14) or 12),
        })
        local targetPanel = activeGroupObj.action and ACTION_PANEL[activeGroupObj.action]
        if targetPanel then
          paneHead.right:button(actionLabel, {
            width = actionW, height = 32,
            variant = "secondary",
            onClick = function()
              if shell.panel and shell.panel.toggle then shell.panel.toggle(targetPanel) end
            end,
          })
        end

        local hasHint = activeGroupObj.hint and activeGroupObj.hint ~= ""
        if hasHint then
          local hintRow = pane:split(22, 0)
          hintRow.left:text(activeGroupObj.hint, { role = "caption", clamp = PANE_W - 8 })
        end
        if state.fontPicker then
          for _, f in ipairs(activeGroupObj.fields or {}) do
            if f.id == "font.family" and type(shell.fonts) == "table"
                and type(shell.fonts.list) == "function" then
              fontPickerOpen = true
              break
            end
          end
        end
        if state.iconPicker then
          for _, f in ipairs(activeGroupObj.fields or {}) do
            if f.id == state.iconPicker and f.rule == "icon?" then
              iconPickerField = f
              break
            end
          end
        end
        local pickerH = fontPickerOpen and FONT_PICKER_H or (iconPickerField and ICON_PICKER_H or 0)
        local contentH = BODY_H - 38 - 6 - (hasHint and 28 or 0)
          - pickerH - ((fontPickerOpen or iconPickerField) and 8 or 0)

        if activeGroupObj.layoutEditor then
          paintPositions(pane, prefs, contentH)
        elseif activeGroupObj.idleEditor then
          -- Keep Add visible; at minimum height, scroll the general controls
          -- with the triggers so more than one trigger row can fit.
          local fixedHeight = ROW_H * 2
          local pinControls = contentH - fixedHeight - 40 - GAP * 2 >= ROW_H * 4
          local function paintIdleControls(form, offsetFn)
            local count = 0
            for _, field in ipairs(activeGroupObj.fields) do
              if field.rule ~= "idle-triggers" then
                paintFieldRow(form, field, bad, offsetFn, prefs)
                count = count + 1
              end
            end
            return count
          end
          if pinControls then
            local fixed = pane:form({ width = PANE_W, height = fixedHeight, rowHeight = ROW_H })
            paintIdleControls(fixed, function() return state.formOffset end)
            fixed:finish(1)
          end
          local head = pane:split(40, 8)
          local listH = contentH - 40 - GAP - (pinControls and (fixedHeight + GAP) or 0)
          local form = pane:form({ width = PANE_W, height = math.max(ROW_H, listH), rowHeight = ROW_H })
          activeForm = form
          local function offsetFn() return form:getOffset() end
          local preceding = pinControls and 0 or paintIdleControls(form, offsetFn)
          local reveal = paintIdleTriggers(head, form, prefs, bad["idle.triggers"], offsetFn, preceding)
          form:finish(state.formOffset)
          if reveal and form.reveal then form:reveal(reveal) end
        else
          local form = pane:form({ width = PANE_W, height = contentH, rowHeight = ROW_H })
          activeForm = form
          local function offsetFn() return form:getOffset() end
          for _, field in ipairs(activeGroupObj.fields or {}) do
            if shown(field, state.problems) then
              paintFieldRow(form, field, bad, offsetFn, prefs)
            end
          end
          form:finish(state.formOffset)
          if fontPickerOpen then
            for _, field in ipairs(activeGroupObj.fields or {}) do
              if field.id == "font.family" then
                paintFontPicker(pane, field, offsetFn)
                break
              end
            end
          elseif iconPickerField then
            paintIconPicker(pane, iconPickerField, offsetFn)
          end
        end
      else
        pane:text("No settings in this section.", { role = "caption" })
      end
    end

    -- 5. Bottom hairline
    view:separator()

    -- 6. Footer
    local footer = view:split(40, 10)
    local statusText = state.note or defaultStatus(prefs)
    footerStatus = footer.left:text(statusText, {
      role = "caption",
      color = state.noteWarn and warnColor() or mutedColor(),
      clamp = INNER_W - 280,
    })

    if activeGroupObj then
      footer.right:button(activeGroupObj.layoutEditor and "Reset order" or "Reset section", {
        width = 144, height = 34,
        variant = "secondary",
        onClick = function()
          if activeGroupObj.layoutEditor and prefs and prefs.entries then
            for _, e in ipairs(prefs.entries) do
              if e.placeable then
                state.draft[e.sectionId] = nil
                state.draft[e.orderId] = nil
              end
            end
          else
            for _, f in ipairs(activeGroupObj.fields or {}) do
              state.draft[f.id] = nil
            end
          end
          state.expanded = nil
          state.customField = nil
          state.idleMenu = nil
          state.note = nil
          state.noteWarn = false
          paint(activeForm and activeForm:getOffset() or 1)
        end,
      })
    end

    footer.right:button("Save", {
      width = 104, height = 34,
      variant = dirty and "primary" or "secondary",
      onClick = function() saveChanges(false) end,
    })

    if view.relayout then view:relayout() end
  end

  paint(1)

  if view.onResize then
    local lastW, lastH = view.size and view:size()
    view:onResize(function(w, h)
      if not w or not h or w < 300 or h < 240 then return end
      if lastW and lastH and math.abs(w - lastW) < 2 and math.abs(h - lastH) < 2 then return end
      lastW, lastH = w, h
      paint(activeForm and activeForm:getOffset() or state.formOffset)
    end)
  end
end

return {
  api = 1,
  id = "settings",
  panel = {
    window = true,
    title = "Settings",
    header = false,
    fixed_height = true,
    resizable = true,
    width = WIDTH,
    height = HEIGHT,
    min_width = 640,
    min_height = 460,
    padding = PAD,
    gap = GAP,
    open = openWindow,
  },
}
