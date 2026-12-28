-- Minimal Settings fallback for headless unit tests that stub only text/button/input.
local colors = require("colors")
local Helpers = require("./helpers")

local shown = Helpers.shown

-- Minimal fallback for headless unit tests that stub only text/button/input.
local function paintMinimal(view, shell, draft, problems, note)
  if view.clear then view:clear() end
  view:text("Settings")
  if note then view:text(note, { color = colors.warning }) end
  local prefs = shell.preferences and shell.preferences()
  local bad = {}
  for _, problem in ipairs(problems or {}) do bad[problem.id] = problem end
  for _, field in ipairs(prefs and prefs.fields or {}) do
    if field.rule ~= "idle-triggers" and shown(field, problems) then
      local raw = draft[field.id]
      if raw == nil then raw = field.base or "" end
      local problem = bad[field.id]
      view:text((field.title or field.id or "Field") .. (problem and " (invalid)" or ""),
        problem and { color = colors.warning } or nil)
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


return {
  paintMinimal = paintMinimal,
}
