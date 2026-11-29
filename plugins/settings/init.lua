local colors = require("colors")

local function placement(id)
  return type(id) == "string" and (id:match("%.section$") or id:match("%.order$"))
end

local function shown(field, problems)
  if not placement(field.id) then return true end
  for _, problem in ipairs(problems or {}) do
    if problem.id == field.id then return true end
  end
end

local function paint(view, shell, draft, problems, note)
  if view.clear then view:clear() end
  if note then view:text(note, { role = "caption", color = colors.text.warning }) end
  local prefs = shell.preferences and shell.preferences()
  local bad = {}
  for _, problem in ipairs(problems or {}) do bad[problem.id] = problem end
  for _, field in ipairs(prefs and prefs.fields or {}) do
    if shown(field, problems) then
      local raw = draft[field.id]
      if raw == nil then raw = field.base or "" end
      local problem = bad[field.id]
      local title = (problem and "● " or "") .. (field.title or field.id or "Field")
      local warn = problem and colors.text.warning or nil
      if field.rule == "boolean" then
        view:toggle(title, {
          value = tostring(raw) == "true",
          color = warn,
          onChange = function(on)
            local nextValue = on and "true" or "false"
            if nextValue == tostring(field.base) then draft[field.id] = nil
            else draft[field.id] = nextValue end
            paint(view, shell, draft, nil, nil)
          end,
        })
      else
        view:text(title, { role = "caption", color = warn })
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
  local plugins = shell.plugins and shell.plugins()
  if plugins then
    for _, id in ipairs(plugins.order or {}) do
      local mod = plugins.byId[id]
      for _, field in ipairs(mod.settings or {}) do
        local value = shell.config and shell.config(id, field.key) or field.default
        view:text(id .. " " .. field.key .. " = " .. tostring(value))
      end
    end
  end
  view:button("Save", { variant = "primary", onClick = function()
    local current = shell.preferences and shell.preferences()
    if not current or not current.validate then
      paint(view, shell, draft, nil, "Not saved. Settings are not loaded.")
      return
    end
    local ok, err, _, found = current.validate(draft)
    if not ok then
      local text = "Not saved. " .. (err or "Invalid value.")
      if found and #found > 1 then text = text .. ("  (+%d more)"):format(#found - 1) end
      paint(view, shell, draft, found, text)
      return
    end
    if not shell.saveSettings then
      paint(view, shell, draft, nil, "Not saved. Settings cannot be written.")
      return
    end
    local saved, saveErr, _, saveProblems = shell.saveSettings(draft)
    if not saved then
      paint(view, shell, draft, saveProblems, "Not saved. " .. tostring(saveErr))
      return
    end
    paint(view, shell, draft, nil, "Saved.")
  end })
  view:button("Close", { variant = "ghost", onClick = function()
    if shell.panel and shell.panel.close then shell.panel.close() end
  end })
end

return {
  api = 1,
  id = "settings",
  actions = {
    toggle = function(shell, output) shell.panel.toggle("settings", output) end,
  },
  panel = {
    title = "Settings",
    width = 480,
    height = 560,
    placement = "center",
    open = function(view, shell)
      local list = view:scroll({ width = 440, height = 500, gap = 8 })
      paint(list, shell, {}, nil, nil)
    end,
  },
}
