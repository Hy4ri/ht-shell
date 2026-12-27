-- Bar widget position editor pane for the Settings plugin.
local colors = require("colors")
local groupKey = require("./helpers").groupKey
local M = {}

function M.paintPositions(ctx, pane, prefs, contentH)
  local cols = ctx.arrangedColumns(prefs)
  local colNames = prefs.columns or { "start", "center", "end" }
  local colLabels = prefs.columnLabel or { start = "Start", center = "Middle", ["end"] = "End" }
  local selCol, selIdx, selEntry = ctx.findSelected(prefs, cols)
  local compact = ctx.paneW() < 600

  -- Always render a single fixed-height toolbar so selecting a widget never jumps the grid.
  local bar = pane:split(36, 8)
  if ctx.state.addingCol then
    local addLabel = colLabels[ctx.state.addingCol] or ctx.state.addingCol
    bar.left:text("Pick a widget to add to " .. addLabel .. ".", {
      role = "caption", clamp = math.max(120, ctx.paneW() - 100),
    })
    bar.right:button("Back", {
      width = 76, height = 32, variant = "secondary",
      onClick = function()
        ctx.state.addingCol = nil
        ctx.paint()
      end,
    })
  else
    local widgetGroup
    if selEntry then
      for _, group in ipairs(prefs.groups.Widgets or {}) do
        if groupKey(group) == selEntry.sectionId then widgetGroup = group; break end
      end
    end
    local canEdit = selCol ~= nil and widgetGroup ~= nil
    bar.left:button("Edit widget", {
      width = compact and 112 or 128, height = 32,
      variant = canEdit and "primary" or "secondary",
      enabled = canEdit,
      onClick = function()
        if widgetGroup then ctx.openGroup(prefs, widgetGroup); ctx.paint(1) end
      end,
    })
    local moveW = compact and 62 or 74
    for _, name in ipairs(colNames) do
      bar.left:button(colLabels[name], {
        width = moveW, height = 32,
        variant = "secondary",
        enabled = selCol ~= nil,
        selected = selCol ~= nil and name == selCol,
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
    local canUp = selCol ~= nil and selIdx > 1
    local canDown = selCol ~= nil and selIdx < #(cols[selCol] or {})
    bar.right:button("", {
      icon = "svg:arrow_up", actionLabel = "Move widget up",
      width = compact and 34 or 38, height = 32,
      variant = "secondary",
      enabled = canUp,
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
    bar.right:button("", {
      icon = "svg:arrow_down", actionLabel = "Move widget down",
      width = compact and 34 or 38, height = 32,
      variant = "secondary",
      enabled = canDown,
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
    bar.right:button("Remove", {
      width = compact and 74 or 86, height = 32,
      variant = selCol ~= nil and "danger" or "secondary",
      enabled = selCol ~= nil,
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

  local gridH = math.max(94, contentH - 44)
  local function addButton(row, name, picking)
    row.right:button(picking and "Back" or "Add", {
      icon = not picking and "svg:plus" or nil,
      icon_size = 13,
      width = picking and 68 or 86, height = 28,
      variant = "ghost",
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
      local count = #(cols[name] or {})
      row.left:text(picking and ("Add to " .. colLabels[name]) or ("%s (%d)"):format(colLabels[name], count), { role = "heading" })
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
      local count = #(cols[name] or {})
      local head = col:split(30, 6)
      head.left:text(picking and ("Add to " .. colLabels[name]) or ("%s (%d)"):format(colLabels[name], count), {
        role = "body", clamp = colW - 96,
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
