local colors = require("colors")
local Helpers = require("./helpers")
local Minimal = require("./minimal")
local Pickers = require("./pickers")
local Positions = require("./positions")

local SECTIONS, BAR_SECTION, ADVANCED = Helpers.SECTIONS, Helpers.BAR_SECTION, Helpers.ADVANCED
local SECTION_ICONS = Helpers.SECTION_ICONS
local WIDGET_LIST, PLUGINS, SEARCH = Helpers.WIDGET_LIST, Helpers.PLUGINS, Helpers.SEARCH
local ACTION_PANEL = Helpers.ACTION_PANEL
local groupKey, navigation = Helpers.groupKey, Helpers.navigation
local placement, shown = Helpers.placement, Helpers.shown
local copyMap, hasChanges = Helpers.copyMap, Helpers.hasChanges
local sectionHasOverrides = Helpers.sectionHasOverrides
local fieldOptions, shortSegmented = Helpers.fieldOptions, Helpers.shortSegmented
local pluginSummary, sortedKeys = Helpers.pluginSummary, Helpers.sortedKeys
local paintMinimal = Minimal.paintMinimal

local WIDTH, HEIGHT, PAD, GAP = 980, 660, 18, 8
local INNER_W = WIDTH - PAD * 2
local RAIL_W = 214
local BODY_H = 510
local PANE_W = INNER_W - RAIL_W - 1 - 28
local ROW_H = 46
local CTRL_W = 300

local function syncLayout(w, h)
  local winW = (type(w) == "number" and w >= 320) and math.floor(w) or WIDTH
  local winH = (type(h) == "number" and h >= 240) and math.floor(h) or HEIGHT
  INNER_W = winW - PAD * 2
  RAIL_W = math.max(216, math.min(268, math.floor(INNER_W * 0.26)))
  PANE_W = math.max(240, INNER_W - RAIL_W - 1 - 28)
  BODY_H = math.max(100, winH - 150)
  CTRL_W = math.max(180, math.min(300, math.floor(PANE_W * 0.43)))
end
local FONT_PICKER_H = 196
local FONT_ROW_H = 30
local FONT_LIMIT = 80
local ICON_PICKER_H = 236
local ICON_ROW_H = 38
local ICON_COLS = 3


local function openWindow(view, shell)
  local initPrefs = shell.preferences and shell.preferences()
  local initSaved = copyMap(initPrefs and initPrefs.saved)

  if not (view.split and view.row and view.column and view.form and view.scroll) then
    paintMinimal(view, shell, copyMap(initSaved), nil, nil)
    return
  end

  local state = {
    section = BAR_SECTION,
    pages = {},
    pluginId = nil,
    revealNav = true,
    revealField = nil,
    searchTerm = "",
    saved = initSaved,
    draft = copyMap(initSaved),
    problems = nil,
    note = nil,
    noteWarn = false,
    customField = nil,
    confirmClose = false,
    confirmIdleShutdown = false,
    revealTrigger = nil,
    selectedPlaceKey = nil,
    addingCol = nil,
    formOffset = 1,
    railOffset = 1,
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
  local colorVars, colorLabels, colorItems
  local palettePrefs, paletteItems, missingActive

  local function defaultStatus()
    if hasChanges(state.draft, state.saved) then return "Unsaved changes" end
    return "Changes apply when saved."
  end

  local function setDraft(field, value)
    local keep = (field.id == "palette.id" or field.id == "palette.variant") and state.saved[field.id]
    if value == (field.base or "") and not keep then
      state.draft[field.id] = nil
    else
      state.draft[field.id] = value
    end
    state.note = nil
    state.noteWarn = false
    if footerStatus and footerStatus.set then
      footerStatus:set(defaultStatus())
    end
  end

  local function fieldValue(prefs, id, fallback)
    if state.draft[id] ~= nil then return state.draft[id] end
    local f = prefs and prefs.fieldById and prefs.fieldById[id]
    if f then return f.base end
    return fallback
  end

  local function colorChoices(prefs)
    local vars = prefs and prefs.colorVars
    if vars ~= colorVars or not colorItems then
      colorVars, colorLabels, colorItems = vars, {}, {}
      for _, item in ipairs(vars or {}) do
        colorLabels[item.key] = item.label
        colorItems[#colorItems + 1] = { value = item.key, label = item.label }
      end
    end
    return colorLabels, colorItems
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

  local function setRoute(section, key)
    state.section = section
    if key then state.pages[section] = key end
    state.customField, state.iconPicker, state.addingCol = nil, nil, nil
    state.fontPicker, state.revealNav = false, true
    state.revealField, state.revealTrigger = nil, nil
  end

  local function openGroup(prefs, group, fieldId)
    local _, routes = navigation(prefs)
    local section = routes[group]
    if not section then return end
    setRoute(section, groupKey(group))
    state.revealField = fieldId
  end

  local function gotoField(prefs, id)
    local where = id and prefs.locate and prefs.locate(id)
    local group = where and prefs.groups[where.category][where.group]
    if group then openGroup(prefs, group, id) end
  end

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
      local text = "Not saved. " .. (err or "Invalid value.")
      if found and #found > 1 then text = text .. ("  (+%d more)"):format(#found - 1) end
      state.problems = found
      state.note = text
      state.noteWarn = true
      gotoField(prefs, firstId)
      if firstId == "idle.triggers" then state.revealTrigger = found and found[1].row end
      paint(1)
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
    local saved, saveErr, firstSaveId, saveProblems = shell.saveSettings(data, { base = state.saved })
    if not saved then
      state.problems = saveProblems
      state.note = "Not saved. " .. tostring(saveErr)
      state.noteWarn = true
      gotoField(prefs, firstSaveId)
      if firstSaveId == "idle.triggers" then state.revealTrigger = saveProblems and saveProblems[1].row end
      paint(1)
      return
    end
    local current = shell.preferences and shell.preferences()
    -- A save can merge edits made by another settings surface since we opened.
    local applied = current ~= prefs and current and current.saved or data
    state.saved, state.draft = copyMap(applied), copyMap(applied)
    state.problems = nil
    state.note = "Saved and applied."
    state.noteWarn = false
    paint(state.formOffset)
  end


  local uiCtx = {
    paneW = function() return PANE_W end,
    state = state,
    shell = shell,
    fontSvc = fontSvc,
    iconSvc = iconSvc,
    setDraft = setDraft,
    paint = function(offset) paint(offset) end,
    arrangedColumns = arrangedColumns,
    findSelected = findSelected,
    commitColumns = commitColumns,
    fieldValue = fieldValue,
    placeLabel = placeLabel,
    openGroup = openGroup,
    setActiveForm = function(f) activeForm = f end,
  }

  local function paintFontPicker(pane, field, offsetFn)
    return Pickers.paintFontPicker(uiCtx, pane, field, offsetFn)
  end

  local function paintIconPicker(pane, field, offsetFn)
    return Pickers.paintIconPicker(uiCtx, pane, field, offsetFn)
  end

  local function paintPositions(pane, prefs, contentH)
    return Positions.paintPositions(uiCtx, pane, prefs, contentH)
  end

  local function paintFieldRow(form, field, bad, formOffsetFn, prefs)
    local raw = state.draft[field.id]
    if raw == nil then raw = field.base or "" end
    local problem = bad[field.id]
    local row = form:row()
    local labelText = (problem and "● " or "") .. (field.title or field.id or "Field")
    row.left:text(labelText, {
      role = "body",
      color = problem and colors.warning or colors.fg,
      clamp = form.width - CTRL_W - 18,
    })

    if prefs.palette and field.id == prefs.palette.key then
      local value = raw
      local available = false
      for _, option in ipairs(paletteItems) do
        if option.value == value and not option.disabled then available = true; break end
      end
      row.right:select(paletteItems, {
        width = CTRL_W, height = 34, value = available and value or prefs.palette.id,
        onChange = function(id)
          setDraft(field, id)
          paint(1)
        end,
      })
      return
    end

    if prefs.palette and field.id == prefs.palette.variantKey then
      local items = field.rule.choices
      local cols = CTRL_W >= 252 and 3 or 2
      local width = math.floor((CTRL_W - (cols - 1) * 6) / cols)
      for i, item in ipairs(items) do
        if i > 1 and (i - 1) % cols == 0 then row = form:row() end
        row.right:button(item[2], {
          width = width, height = 34,
          variant = "secondary", selected = item[1] == raw,
          onClick = function()
            if item[1] == raw then return end
            setDraft(field, item[1])
            paint(formOffsetFn())
          end,
        })
      end
      return
    end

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
      local labels, items = colorChoices(prefs)
      local value = tostring(raw or "")
      local inherited = field.inheritFrom and fieldValue(prefs, field.inheritFrom)
      local key = value ~= "" and value or inherited
      local options = {}
      if field.rule == "color_var?" then
        options[1] = { value = "", label = inherited and ("Default · " .. (labels[inherited] or inherited)) or "Default" }
      end
      if not labels[value] and (value ~= "" or not options[1]) then
        options[#options + 1] = { value = value, label = value ~= "" and value or "None" }
      end
      for _, item in ipairs(items) do options[#options + 1] = item end

      local running = colors[key] or colors.transparent
      local swatch = row.right:swatch(running, { width = 34, height = 34, hex_only = true })
      if key and key ~= "" and prefs.palette and fieldValue(prefs, prefs.palette.key) == "custom" then
        swatch:set(fieldValue(prefs, "colors." .. key, running))
      end
      row.right:select(options, {
        width = CTRL_W - 42, height = 34, value = value,
        onChange = function(key)
          setDraft(field, key)
          paint(formOffsetFn())
        end,
      })
      return
    end

    if field.rule == "boolean" then
      local isOn = tostring(raw) == "true"
      local totalW = math.min(CTRL_W, 136)
      local half = math.floor((totalW - 6) / 2)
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

    if field.rule == "monitor-target" then
      local options = {
        {value = "active", label = "Active monitor"},
        {value = "all", label = "All monitors"},
      }
      local matched = raw == "active" or raw == "all"
      for _, port in ipairs(shell.outputNames and shell.outputNames() or {}) do
        options[#options + 1] = {value = port, label = port}
        if raw == port then matched = true end
      end
      if not matched and raw and raw ~= "" then
        options[#options + 1] = {value = raw, label = raw .. " (disconnected)"}
      end
      row.right:select(options, {
        width = CTRL_W, height = 34, value = raw,
        onChange = function(value)
          setDraft(field, value)
          paint(formOffsetFn())
        end,
      })
      return
    end

    local items = fieldOptions(field)
    if items then
      local allowCustom = type(field.rule) == "table" and field.rule.allowCustom == true
      if not allowCustom and shortSegmented(items) then
        local totalW = math.min(CTRL_W, #items * 96)
        local segW = math.floor((totalW - (#items - 1) * 6) / #items)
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
        local rawStr = tostring(raw or "")
        local options, matched = {}, false
        for _, item in ipairs(items) do
          options[#options + 1] = { value = item[1], label = item[2] }
          if item[1] == rawStr then matched = true end
        end
        local isCustom = allowCustom and ((not matched and rawStr ~= "") or state.customField == field.id)
        local custom = {}
        if allowCustom then
          options[#options + 1] = { value = custom, label = "Custom command…" }
        end
        if not matched and not isCustom then
          table.insert(options, 1, { value = rawStr, label = rawStr ~= "" and rawStr or "Choose…" })
        end
        row.right:select(options, {
          width = CTRL_W, height = 34, value = isCustom and custom or rawStr,
          onChange = function(value)
            if value == custom then
              state.customField = field.id
            else
              if state.customField == field.id then state.customField = nil end
              setDraft(field, value)
            end
            paint(formOffsetFn())
          end,
        })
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

    local placeholder
    if field.clockDefault then
      local hourMode = field.clockHourField and fieldValue(prefs, field.clockHourField)
      if not hourMode or hourMode == "" then hourMode = fieldValue(prefs, "format_24h") end
      local use24h = field.clock24h
      if use24h == nil then use24h = hourMode == "true" end
      local default = field.clockDefault(use24h, field.clockPadded)
      if raw == "" and state.draft[field.id] == state.saved[field.id] then raw = default end
      placeholder = default
    end
    local hasFonts = field.id == "font.family" and type(shell.fonts) == "table"
      and type(shell.fonts.list) == "function"
    local isIcon = field.rule == "icon?"
    row.right:input({
      width = (hasFonts or isIcon) and (CTRL_W - 84) or CTRL_W,
      height = 34,
      value = tostring(raw),
      placeholder = placeholder or (field.rule == "list" and "All monitors")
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
    local actions = {}
    for _, option in ipairs(spec.options) do
      local label = option[1] == "command" and actionWidth < 190 and "Run command" or option[2]
      actions[#actions + 1] = { value = option[1], label = label }
    end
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
        state.revealTrigger = #rows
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
      local tone = invalid and colors.warning or (trigger.enabled and colors.fg or colors.fg_muted)
      row.left:text("At", { role = "body", color = tone })
      row.left:input({ width = delayWidth, height = 34, value = trigger.after, placeholder = "Seconds",
        onChange = function(value) trigger.after = value; change() end,
      })
      row.left:text("s", { role = "caption", color = tone })
      row.right:select(actions, { width = actionWidth, height = 34, value = trigger.action,
        onChange = function(action)
          if action == trigger.action then return end
          trigger.action = action
          change()
          state.revealTrigger = index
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
        paint(offsetFn())
      end })
      if trigger.action == "command" then
        local command = nextRow()
        command.left:text("Shell command", { role = "caption", color = tone })
        command.right:input({ width = math.min(440, form.width - 152), height = 34, value = trigger.command or "",
          placeholder = "Command to run as your user", onChange = function(value) trigger.command = value; change() end,
        })
        if state.revealTrigger == index then reveal = n end
      end
      if invalid then
        nextRow().left:text(problem.message, { role = "caption", color = colors.warning, clamp = form.width - 16 })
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
      for _, id in ipairs(order) do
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
              state.pluginId = id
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

  local function paintSearch(pane, prefs, pages, widgets)
    local entries = {}
    local custom = prefs and prefs.palette and fieldValue(prefs, prefs.palette.key) == "custom"
    local function indexGroup(group, breadcrumb)
      entries[#entries + 1] = { title = group.title, context = breadcrumb, group = group }
      for _, field in ipairs(group.fields) do
        if not placement(field.id) and (custom or not field.id:match("^colors%.")) then
          entries[#entries + 1] = { title = field.title, context = breadcrumb .. " / " .. group.title,
            group = group, field = field.id }
        end
      end
    end
    for _, section in ipairs(SECTIONS) do
      for _, page in ipairs(pages[section[1]]) do
        if page.group then indexGroup(page.group, section[1]) end
      end
    end
    for _, group in ipairs(widgets) do indexGroup(group, "Widget settings") end
    local function open(result)
      if not result then return end
      openGroup(prefs, result.group, result.field)
      paint(1)
    end
    pane:split(38, 8).left:text("Search settings", { role = "heading" })
    local search = pane:split(36, 8)
    local resultsView
    local function render()
      resultsView:clear()
      local words = {}
      for word in state.searchTerm:lower():gmatch("[^%s%p]+") do words[#words + 1] = word end
      local results = {}
      if #words > 0 then
        for i, entry in ipairs(entries) do
          local title = entry.title:lower()
          local haystack = title .. " " .. entry.context:lower()
          local rank = 0
          for _, word in ipairs(words) do
            if not haystack:find(word, 1, true) then rank = nil; break end
            rank = rank + (title:find(word, 1, true) and 2 or 1)
          end
          if rank then results[#results + 1] = { entry = entry, rank = rank, order = i } end
        end
        table.sort(results, function(a, b)
          return a.rank > b.rank or (a.rank == b.rank and a.order < b.order)
        end)
      end
      local form = resultsView:form({ width = PANE_W, height = math.max(ROW_H, BODY_H - 86), rowHeight = 32 })
      if #results == 0 then
        form:row().left:text(#words == 0 and "Try wallpaper, clock format, or dim."
          or "No matching settings.", { role = "caption", clamp = form.width - 12 })
      end
      local limit = 40
      for i = 1, math.min(limit, #results) do
        local entry = results[i].entry
        form:row().left:button(entry.title, {
          width = form.width, height = 30, alignLeft = true, variant = "secondary",
          onClick = function() open(entry) end,
        })
        form:row().left:text(entry.context, { role = "caption", clamp = form.width - 16 })
      end
      if #results > limit then
        form:row().left:text(("Showing %d of %d matches. Add another word to narrow the list."):format(limit, #results),
          { role = "caption", clamp = form.width - 12 })
      end
      form:finish(1)
    end
    search.left:input({
      width = PANE_W - 4, height = 34, placeholder = "Search by setting or page",
      value = state.searchTerm,
      onChange = function(term) state.searchTerm = term; if resultsView then render() end end,
    })
    resultsView = pane:column({ gap = 6, width = PANE_W, height = math.max(ROW_H, BODY_H - 86) })
    render()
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
      state.railOffset = activeRail:getOffset()
    end
    state.formOffset = keepOffset or 1
    activeForm, activeRail, footerStatus = nil, nil, nil
    if view.size then syncLayout(view:size()) else syncLayout(WIDTH, HEIGHT) end
    view:clear()

    local prefs = shell.preferences and shell.preferences()
    local plugins = shell.plugins and shell.plugins()

    local pages, routeByGroup = navigation(prefs)
    local sectionPages = pages[state.section] or {}
    local chosenKey = state.pages[state.section] or (sectionPages[1] and sectionPages[1].key)
    local activePage, widgets = nil, prefs and prefs.groups and prefs.groups.Widgets or {}
    for _, page in ipairs(sectionPages) do
      if page.key == chosenKey then activePage = page; break end
    end
    if not activePage and state.section == BAR_SECTION then
      for _, group in ipairs(widgets) do
        if groupKey(group) == chosenKey then
          activePage = { key = chosenKey, title = group.title, group = group }; break
        end
      end
    end
    activePage = activePage or sectionPages[1]
    local activeGroupObj = activePage and activePage.group
    if activeGroupObj and activeGroupObj.paletteEditor and palettePrefs ~= prefs then
      palettePrefs, paletteItems, missingActive = prefs, prefs.palette.options(), true
      for _, option in ipairs(paletteItems) do
        if option.value == prefs.palette.id then missingActive = false; break end
      end
      if missingActive then
        paletteItems[#paletteItems + 1] = {
          value = prefs.palette.id, label = "Missing preset (still active)", disabled = true,
        }
      end
    end
    local bad, badSection, badGroup = {}, {}, {}
    for _, problem in ipairs(state.problems or {}) do
      bad[problem.id] = problem
      local where = prefs and prefs.locate and prefs.locate(problem.id)
      local group = where and prefs.groups[where.category][where.group]
      local section = group and routeByGroup[group]
      if section then
        badGroup[group] = true
        badSection[section] = true
      end
    end

    local dirty = hasChanges(state.draft, state.saved)

    -- 1. Header
    local header = view:split(38, 10)
    if header.left.icon then
      header.left:icon("svg:settings", { size = 16, color = colors.fg_secondary })
    end
    header.left:text("Settings", { role = "title" })
    header.right:button("", {
      icon = "svg:close",
      actionLabel = "Close settings",
      width = 36, height = 36,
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

    view:separator()
    local mainRow = view:row({ gap = 14, width = INNER_W, height = BODY_H })
    local rail = mainRow:form({ width = RAIL_W, height = BODY_H, rowHeight = 34, scrollGap = 8 })
    activeRail = rail
    mainRow:separator({ vertical = true, height = BODY_H })
    local pane = mainRow:column({ gap = 6, width = PANE_W, height = BODY_H })
    local navCount, currentNav = 0, nil
    local function navButton(label, role, selected, onClick, icon)
      navCount = navCount + 1
      if selected then currentNav = navCount end
      local child = role == "page"
      local indent = child and 22 or 0
      local expanded = role == "section" and selected
      local row = rail:row({ inset = indent })
      row.left:button(label, {
        width = rail.width - indent, height = 32, font_pt = child and 10.5 or 11,
        icon = icon,
        icon_size = 14,
        variant = "ghost",
        selected = selected and not expanded,
        alignLeft = true,
        color = child and (selected and colors.fg or colors.fg_secondary) or colors.fg,
        onClick = onClick,
      })
    end
    navButton(SEARCH, "search", state.section == SEARCH, function()
      if state.section == SEARCH then return end
      setRoute(SEARCH)
      paint(1)
    end, "svg:search")
    for _, def in ipairs(SECTIONS) do
      local section = def[1]
      local current = section == state.section
      navButton(section .. (badSection[section] and " (!)" or ""), "section", current, function()
        if current then return end
        setRoute(section)
        paint(1)
      end, SECTION_ICONS and SECTION_ICONS[section] or nil)
      if current then
        for _, page in ipairs(sectionPages) do
          local selected = activePage == page
          local widgetOpen = page.key == WIDGET_LIST and activeGroupObj and activeGroupObj.entry
          navButton(page.title .. ((page.group and badGroup[page.group]) and " (!)" or ""),
            "page", selected or widgetOpen, function()
              if selected and (page.key ~= PLUGINS or not state.pluginId) then return end
              state.pluginId = nil
              setRoute(section, page.key)
              paint(1)
            end)
        end
      end
    end
    rail:finish(state.railOffset)
    if state.revealNav and rail.reveal then rail:reveal(currentNav) end
    state.revealNav = false

    if state.section == SEARCH then
      paintSearch(pane, prefs, pages, widgets)
    elseif activePage and activePage.key == PLUGINS then
      local order = plugins and plugins.order or {}
      local chosen = 1
      for i, id in ipairs(order) do if id == state.pluginId then chosen = i + 1; break end end
      if chosen == 1 then state.pluginId = nil end
      local paneHead = pane:split(38, 8)
      if chosen == 1 then
        paneHead.left:text(("Loaded plugins (%d)"):format(#order), { role = "heading" })
      else
        local pid = order[chosen - 1]
        local mod = plugins.byId[pid]
        paneHead.left:text(pid, { role = "heading", clamp = PANE_W - 256 })
        paneHead.right:button("All plugins", {
          width = 112, height = 36, variant = "secondary",
          onClick = function() state.pluginId = nil; paint(1) end,
        })
        if mod and mod.panel and pid ~= "settings" then
          paneHead.right:button("Open panel", {
            width = 116, height = 36, variant = "secondary",
            onClick = function()
              if shell.panel and shell.panel.toggle then shell.panel.toggle(pid) end
            end,
          })
        end
      end
      pane:text(chosen == 1 and "Plugins enabled in config.lua. Select one to inspect it."
        or "Plugin capabilities, actions, and declared settings.", { role = "caption", clamp = PANE_W - 8 })
      paintPluginsPane(pane, plugins, chosen, BODY_H - 72)
    elseif activePage and activePage.key == WIDGET_LIST then
      pane:split(38, 8).left:text("Widget settings", { role = "heading" })
      pane:text("Edit a widget instance, including ones not on the bar.", { role = "caption", clamp = PANE_W - 8 })
      local list = pane:form({ width = PANE_W, height = BODY_H - 72, rowHeight = ROW_H })
      activeForm = list
      for _, group in ipairs(widgets) do
        local entry = group.entry
        local section = entry and fieldValue(prefs, entry.sectionId, entry.section)
        local location = section and prefs.columnLabel[section] or "Not on bar"
        local row = list:row()
        row.left:button(group.title .. (badGroup[group] and " (!)" or ""), {
          width = list.width - 110, height = 36, alignLeft = true, variant = "secondary",
          onClick = function() openGroup(prefs, group); paint(1) end,
        })
        row.right:text(location, { role = "caption", clamp = 100 })
      end
      if #widgets == 0 then list:row().left:text("No widget settings available.", { role = "caption" }) end
      list:finish(state.formOffset)
    else
      if activeGroupObj then
        local actionLabel = activeGroupObj.actionLabel or "Open panel"
        local actionW = activeGroupObj.action and math.max(140, math.min(230, #actionLabel * 9 + 34)) or 0
        local paneHead = pane:split(38, 8)
        paneHead.left:text(activeGroupObj.title or state.section, {
          role = "heading",
          clamp = PANE_W - (actionW > 0 and (actionW + 14) or 12),
        })
        local targetPanel = activeGroupObj.action and ACTION_PANEL[activeGroupObj.action]
        if activeGroupObj.action == "editLockScreen" and shell.editLockScreen then
          paneHead.right:button(actionLabel, {
            width = actionW, height = 36, variant = "secondary",
            onClick = function()
              if hasChanges(state.draft, state.saved) then
                state.note, state.noteWarn = "Save your Settings changes before opening the editor.", true
                paint(activeForm and activeForm:getOffset() or 1)
                return
              end
              shell.editLockScreen()
            end,
          })
        elseif targetPanel then
          paneHead.right:button(actionLabel, {
            width = actionW, height = 32,
            variant = "secondary",
            onClick = function()
              if shell.panel and shell.panel.toggle then shell.panel.toggle(targetPanel) end
            end,
          })
        end

        local hint = activeGroupObj.entry and "Change bar order under Widget positions."
          or (activeGroupObj.layoutEditor and "Widgets appear on the bar in this order." or activeGroupObj.hint)
        if activeGroupObj.paletteEditor and missingActive then
          hint = "The active palette file is missing. Save to use Default, or choose another palette."
        end
        local hasHint = hint and hint ~= ""
        if hasHint then
          local hintRow = pane:split(22, 0)
          hintRow.left:text(hint, { role = "caption", clamp = PANE_W - 8 })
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

        local revealField = state.revealField
        state.revealField = nil
        if activeGroupObj.layoutEditor then
          paintPositions(pane, prefs, contentH)
        elseif activeGroupObj.idleEditor then
          -- Keep Add visible; at minimum height, scroll the general controls
          -- with the triggers so more than one trigger row can fit.
          local fixedHeight = ROW_H * 2
          local pinControls = contentH - fixedHeight - 40 - GAP * 2 >= ROW_H * 4
          local idleFieldRow
          local function paintIdleControls(form, offsetFn)
            local count = 0
            for _, field in ipairs(activeGroupObj.fields) do
              if field.rule ~= "idle-triggers" then
                paintFieldRow(form, field, bad, offsetFn, prefs)
                count = count + 1
                if field.id == revealField then idleFieldRow = count end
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
          if not reveal and not pinControls then
            reveal = idleFieldRow or (revealField == "idle.triggers" and preceding + 1 or nil)
          end
          if reveal and form.reveal then form:reveal(reveal) end
        else
          local form = pane:form({ width = PANE_W, height = contentH, rowHeight = ROW_H })
          activeForm = form
          local function offsetFn() return form:getOffset() end
          local rowCount, revealRow = 0, nil
          local counted = { width = form.width, row = function()
            rowCount = rowCount + 1
            return form:row()
          end }
          local paletteId = activeGroupObj.paletteEditor and fieldValue(prefs, prefs.palette.key)
          for _, field in ipairs(activeGroupObj.fields or {}) do
            local visible = not activeGroupObj.paletteEditor
              or field.id == prefs.palette.key
              or (paletteId == "custom" and field.id ~= prefs.palette.variantKey)
              or (paletteId == "wallpaper" and field.id == prefs.palette.variantKey)
            if visible and shown(field, state.problems) then
              if field.id == revealField then revealRow = rowCount + 1 end
              paintFieldRow(counted, field, bad, offsetFn, prefs)
            end
          end
          form:finish(state.formOffset)
          if revealRow and form.reveal then form:reveal(revealRow) end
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

    -- Footer
    view:separator()

    local footer = view:split(40, 10)
    local statusText = state.note or defaultStatus()
    footerStatus = footer.left:text(statusText, {
      role = "caption",
      color = (state.noteWarn or (not state.note and dirty)) and colors.warning or colors.fg_muted,
      clamp = math.max(120, INNER_W - 380),
    })

    if dirty then
      footer.right:button("Discard", {
        width = 88, height = 34,
        variant = "ghost",
        onClick = function()
          state.draft = copyMap(state.saved)
          state.problems = nil
          state.customField = nil
          state.note = nil
          state.noteWarn = false
          paint(activeForm and activeForm:getOffset() or 1)
        end,
      })
    end

    if activeGroupObj and not activeGroupObj.paletteEditor then
      local canReset = sectionHasOverrides(activeGroupObj, state.draft, prefs)
      footer.right:button(activeGroupObj.layoutEditor and "Reset order" or "Reset section", {
        width = 136, height = 34,
        variant = canReset and "secondary" or "ghost",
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
          state.customField = nil
          state.note = nil
          state.noteWarn = false
          paint(activeForm and activeForm:getOffset() or 1)
        end,
      })
    end

    footer.right:button("Save", {
      width = 96, height = 34,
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
