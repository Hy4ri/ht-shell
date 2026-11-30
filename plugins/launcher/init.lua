-- App launcher bar widget.
--   left_click    toggle launcher panel
--   right_click   rescan XDG desktop entries and notify count
--   middle_click  notify top most-used apps
return {
  api = 1,
  defaults = { tooltip = "App launcher" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or w.shell.icons.apps))
  end,
  on = {
    left_click = function(w)
      w:action("toggle")
    end,
    right_click = function(w)
      local list = w.shell.launcher.scan()
      w.shell.hypr.notify(string.format("Launcher rescanned: %d apps", #list))
    end,
    middle_click = function(w)
      local top = w.shell.launcher.topUsed(5)
      if #top == 0 then
        w.shell.hypr.notify("No app usage history yet")
        return
      end
      local parts = {}
      for _, it in ipairs(top) do
        parts[#parts + 1] = string.format("%s (%dx)", it.app.name, it.count)
      end
      w.shell.hypr.notify("Most used: " .. table.concat(parts, ", "))
    end,
  },
  actions = {
    toggle = function(shell, output)
      shell.panel.toggle("launcher", output)
    end,
    rescan = function(shell)
      if not (shell.launcher and shell.launcher.scan) then return end
      local list = shell.launcher.scan()
      if shell.hypr and shell.hypr.notify then
        shell.hypr.notify(string.format("Launcher rescanned: %d apps", #list))
      end
    end,
  },
  panel = {
    title = "Launcher",
    width = 480,
    height = 520,
    placement = "center",
    open = function(view, shell)
      local launcher = shell.launcher or {}
      local painting = false
      local function paint(query)
        if painting then return end
        painting = true
        view:clear()
        view:input({ placeholder = "Search apps", value = query or "", onChange = function(txt) paint(txt) end })
        local rows = {}
        if launcher.search then rows = launcher.search(query or "") or {}
        elseif launcher.all then rows = launcher.all() or {} end
        for i, app in ipairs(rows) do
          if i > 30 then break end
          view:button(app.name or app.id or "App", { onClick = function()
            if launcher.launch then launcher.launch(app) end
            if shell.panel and shell.panel.close then shell.panel.close() end
          end })
        end
        view:relayout()
        painting = false
      end
      paint("")
    end,
  },
}
