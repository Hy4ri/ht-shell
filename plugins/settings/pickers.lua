-- Font and icon picker drawers for the Settings plugin.
local M = {}

local FONT_PICKER_H = 196
local FONT_ROW_H = 30
local FONT_LIMIT = 80
local ICON_PICKER_H = 236
local ICON_ROW_H = 38
local ICON_COLS = 3

M.FONT_PICKER_H = FONT_PICKER_H
M.ICON_PICKER_H = ICON_PICKER_H

function M.paintFontPicker(ctx, pane, field, offsetFn)
  local listH = FONT_PICKER_H - 32 - 34 - 10
  local head = pane:split(32, 8)
  head.left:text("System fonts", { role = "heading" })
  head.right:button("Done", {
    width = 76, height = 28,
    variant = "ghost",
    onClick = function()
      ctx.state.fontPicker = false
      ctx.paint(offsetFn())
    end,
  })
  local search = pane:split(34, 0)
  search.left:input({
    width = ctx.paneW() - 8,
    height = 32,
    value = ctx.fontSvc.get().term,
    placeholder = "Search fonts",
    onChange = function(txt) ctx.fontSvc.setTerm(txt) end,
  })

  local list = pane:column({ gap = 6, width = ctx.paneW(), height = listH })
  local function render()
    list:clear()
    local form = list:form({
      width = ctx.paneW(), height = listH, rowHeight = FONT_ROW_H, scrollGap = 8,
    })
    local current = ctx.state.draft[field.id]
    if current == nil then current = field.base or "" end
    local function choose(family)
      ctx.setDraft(field, family)
      ctx.state.fontPicker = false
      ctx.paint(1)
    end
    local defaultRow = form:row()
    defaultRow.right:button("Default (Sans Serif)", {
      width = form.width, height = 28,
      variant = "ghost", alignLeft = true,
      selected = current == "",
      onClick = function() choose("") end,
    })
    local matches, total = ctx.fontSvc.match(FONT_LIMIT)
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
  if ctx.state.fontUnsub then ctx.state.fontUnsub() end
  ctx.state.fontUnsub = ctx.fontSvc.subscribe(render)
  render()
end

function M.paintIconPicker(ctx, pane, field, offsetFn)
  local icons = ctx.shell.icons or {}
  local current = ctx.state.draft[field.id]
  if current == nil then current = field.base or "" end
  local function choose(val)
    ctx.setDraft(field, val)
    ctx.state.iconPicker = nil
    ctx.paint(offsetFn())
  end

  local head = pane:split(32, 6)
  head.left:text("Icon · " .. (field.title or "Widget"), { role = "heading", clamp = ctx.paneW() - 340 })
  for _, tab in ipairs({ { "svg", "SVG", 56 }, { "nerd", "Nerd", 60 }, { "file", "File", 52 } }) do
    head.right:button(tab[2], {
      width = tab[3], height = 28,
      variant = "secondary",
      selected = ctx.state.iconTab == tab[1],
      onClick = function()
        if ctx.state.iconTab == tab[1] then return end
        ctx.state.iconTab = tab[1]
        ctx.paint(offsetFn())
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
      ctx.state.iconPicker = nil
      ctx.paint(offsetFn())
    end,
  })

  if ctx.state.iconTab == "file" then
    local fileVal = tostring(current or "")
    local hint = pane:split(24, 0)
    hint.left:text("SVG icons use the widget text color. Other image files keep their colors.", {
      role = "caption", clamp = ctx.paneW() - 8,
    })
    local entry = pane:split(38, 6)
    entry.left:input({
      width = ctx.paneW() - 170, height = 34,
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
      prev.left:text(fileVal, { role = "caption", clamp = ctx.paneW() - 120 })
    end
    return
  end

  local listH = ICON_PICKER_H - 32 - 34 - 12
  local search = pane:split(34, 0)
  search.left:input({
    width = ctx.paneW() - 8, height = 32,
    value = ctx.iconSvc.get().term,
    placeholder = ctx.state.iconTab == "nerd" and "Search Nerd Font icons..." or "Search SVG icons...",
    onChange = function(txt) ctx.iconSvc.setTerm(txt) end,
  })

  local list = pane:column({ gap = 6, width = ctx.paneW(), height = listH })
  local function render()
    list:clear()
    local form = list:form({
      width = ctx.paneW(), height = listH, rowHeight = ICON_ROW_H, scrollGap = 10,
    })
    local rawList = ctx.state.iconTab == "nerd"
      and (icons.nerdList and icons.nerdList() or {})
      or (icons.svgList and icons.svgList() or {})
    local matches = ctx.iconSvc.match(rawList)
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
            if ctx.state.iconTab == "nerd" then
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
  if ctx.state.iconUnsub then ctx.state.iconUnsub() end
  ctx.state.iconUnsub = ctx.iconSvc.subscribe(render)
  render()
end


return M
