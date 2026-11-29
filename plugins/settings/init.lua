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
      view:text("Settings")
      local prefs = shell.preferences and shell.preferences()
      if prefs and prefs.fields then
        for _, field in ipairs(prefs.fields) do
          local label = (field.title or field.id or "Field") .. ": " .. tostring(field.base or "")
          if field.rule == "boolean" and field.apply then
            view:button(label, { onClick = function()
              field.apply(not (field.base == "true" or field.base == true))
              if shell.panel and shell.panel.close then shell.panel.close() end
            end })
          else
            view:text(label)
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
      view:button("Close", { onClick = function()
        if shell.panel and shell.panel.close then shell.panel.close() end
      end })
    end,
  },
}
