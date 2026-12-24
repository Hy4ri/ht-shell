-- Bar widget position editor pane for the Settings plugin.
local colors = require("colors")
local groupKey = require("./helpers").groupKey
local M = {}

function M.paintPositions(ctx, pane, prefs, contentH)
  local cols = ctx.arrangedColumns(prefs)
  local colNames = prefs.columns or { "start", "center", "end" }
  local colLabels = prefs.columnLabel or { start = "Start", center = "Middle", ["end"] = "End" }
  local selCol, selIdx, selEntry = ctx.findSelected(prefs, cols)

  local bar = pane:split(36, 8)
  if ctx.state.addingCol then
    bar.left:text("Pick a widget to add to " .. (colLabels[ctx.state.addingCol] or ctx.state.addingCol) .. ", or click Back.", {
      role = "caption", clamp = ctx.paneW() - 12,
    })
  elseif not selCol then
    bar.left:text("Select a widget to edit, move, reorder, or remove it.", {
      role = "caption", clamp = ctx.paneW() - 12,
    })
  else
    local widgetGroup
    for _, group in ipairs(prefs.groups.Widgets or {}) do
      if groupKey(group) == selEntry.sectionId then widgetGroup = group; break end
    end
    local actionRow = pane:split(36, 8)
    if widgetGroup then
      actionRow.left:button("Edit widget", {
        width = 112, height = 32, variant = "primary",
        onClick = function() ctx.openGroup(prefs, widgetGroup); ctx.paint(1) end,
      })
    else
      actionRow.left:text("Edit in config.lua", { role = "caption", clamp = 112 })
    end
    for _, name in ipairs(colNames) do
      bar.left:button(colLabels[name], {
        width = 80, height = 32,
        variant = "secondary",
        selected = name == selCol,
        onClick = function()
          local livePrefs = ctx.shell.preferences and ctx.shell.preferences() or prefs
          local liveCols = ctx.arrangedColumns(livePrefs)
          local c, idx, entry = ctx.findSelected(livePrefs, liveCols)
          if not c or name == c then return end
          table.remove(liveCols[c], idx)
          liveCols[name][#liveCols[name] + 1] = entry
          ctx.commitColumns(livePrefs, liveCols)
          ctx.paint()
        end,
      })
    end
    local reorderHint = bar.right:text("", { role = "caption", clamp = 190 })
    actionRow.right:button("", {
      icon = "svg:arrow_up", actionLabel = "Move widget up", hint = reorderHint,
      width = 44, height = 32,
      variant = "secondary",
      enabled = selIdx > 1,
      onClick = function()
        local livePrefs = ctx.shell.preferences and ctx.shell.preferences() or prefs
        local liveCols = ctx.arrangedColumns(livePrefs)
        local c, idx = ctx.findSelected(livePrefs, liveCols)
        if not c or idx <= 1 then return end
        liveCols[c][idx], liveCols[c][idx - 1] = liveCols[c][idx - 1], liveCols[c][idx]
        ctx.commitColumns(livePrefs, liveCols)
        ctx.paint()
      end,
    })
    actionRow.right:button("", {
      icon = "svg:arrow_down", actionLabel = "Move widget down", hint = reorderHint,
      width = 44, height = 32,
      variant = "secondary",
      enabled = selIdx < #cols[selCol],
      onClick = function()
        local livePrefs = ctx.shell.preferences and ctx.shell.preferences() or prefs
        local liveCols = ctx.arrangedColumns(livePrefs)
        local c, idx = ctx.findSelected(livePrefs, liveCols)
        if not c or idx >= #liveCols[c] then return end
        liveCols[c][idx], liveCols[c][idx + 1] = liveCols[c][idx + 1], liveCols[c][idx]
        ctx.commitColumns(livePrefs, liveCols)
        ctx.paint()
      end,
    })
    actionRow.right:button("Remove", {
      width = 96, height = 32,
      variant = "danger",
      onClick = function()
        local livePrefs = ctx.shell.preferences and ctx.shell.preferences() or prefs
        local liveCols = ctx.arrangedColumns(livePrefs)
        local c, idx, entry = ctx.findSelected(livePrefs, liveCols)
        if not c then return end
        table.remove(liveCols[c], idx)
        ctx.state.selectedPlaceKey = nil
        ctx.commitColumns(livePrefs, liveCols, { entry })
        ctx.paint()
      end,
    })
  end

  local gridH = math.max(94, contentH - (selCol and not ctx.state.addingCol and 82 or 40))
  local function addButton(row, name, picking)
    row.right:button(picking and "Back" or "+ Add", {
      width = 78, height = 28, variant = "secondary",
      onClick = function()
        ctx.state.addingCol = not picking and name or nil
        ctx.paint()
      end,
    })
  end
  local function paintRows(list, name, picking)
    if picking then
      for _, item in ipairs(prefs.catalog or {}) do
        local widgetId, widgetTitle = item[1], item[2]
        local r = list:row()
        r.left:button("+ " .. widgetTitle, {
          width = list.width, height = 32,
          variant = "secondary",
          alignLeft = true,
          onClick = function()
            local livePrefs = ctx.shell.preferences and ctx.shell.preferences() or prefs
            local liveCols = ctx.arrangedColumns(livePrefs)
            local entry
            for _, e in ipairs(livePrefs.entries or {}) do
              if e.name == widgetId and ctx.fieldValue(livePrefs, e.sectionId, e.section) == "hidden" then
                entry = e
                break
              end
            end
            if not entry and livePrefs.admit then entry = livePrefs:admit(widgetId) end
            if entry then
              liveCols[name][#liveCols[name] + 1] = entry
              ctx.state.selectedPlaceKey = entry.sectionId
              ctx.state.addingCol = nil
              ctx.commitColumns(livePrefs, liveCols)
              ctx.paint()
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
          r.left:button(ctx.placeLabel(entry), {
            width = list.width, height = 32,
            variant = "secondary",
            alignLeft = true,
            selected = entry.sectionId == ctx.state.selectedPlaceKey,
            onClick = function()
              ctx.state.selectedPlaceKey = (ctx.state.selectedPlaceKey == entry.sectionId) and nil or entry.sectionId
              ctx.paint()
            end,
          })
        end
      end
    end
  end
  if ctx.paneW() < 600 then
    local list = pane:form({ width = ctx.paneW(), height = gridH, rowHeight = 36, scrollGap = 8 })
    ctx.setActiveForm(list)
    local names = ctx.state.addingCol and { ctx.state.addingCol } or colNames
    local visible = 0
    local selectedRow
    for _, name in ipairs(names) do
      local row = list:row()
      visible = visible + 1
      local picking = ctx.state.addingCol == name
      row.left:text(picking and ("Add to " .. colLabels[name]) or colLabels[name], { role = "heading" })
      addButton(row, name, picking)
      if not picking then
        for i, entry in ipairs(cols[name]) do
          if entry.sectionId == ctx.state.selectedPlaceKey then selectedRow = visible + i end
        end
        visible = visible + math.max(1, #cols[name])
      end
      paintRows(list, name, picking)
    end
    list:finish(ctx.state.formOffset)
    if selectedRow and list.reveal then list:reveal(selectedRow) end
  else
    local colW = math.floor((ctx.paneW() - 42) / 3)
    local grid = pane:row({ gap = 10, width = ctx.paneW(), height = gridH })
    for ci, name in ipairs(colNames) do
      if ci > 1 then grid:separator({ vertical = true, height = gridH }) end
      local col = grid:column({ gap = 8, width = colW, height = gridH })
      local picking = ctx.state.addingCol == name
      local head = col:split(30, 6)
      head.left:text(picking and ("Add to " .. colLabels[name]) or colLabels[name], {
        role = "body", clamp = colW - 88,
      })
      addButton(head, name, picking)
      local list = col:form({ width = colW, height = gridH - 40, rowHeight = 36, scrollGap = 8 })
      paintRows(list, name, picking)
      list:finish(1)
      if selCol == name and list.reveal then list:reveal(selIdx) end
    end
  end
end


return M
