-- Power menu bar widget: left-click opens the power menu, right-click locks.
local colors = require("colors")
local ACTIONS = {
  { id = "lock", label = "Lock" },
  { id = "suspend", label = "Sleep" },
  { id = "hibernate", label = "Hibernate" },
  { id = "logout", label = "Log Out" },
  { id = "reboot", label = "Reboot" },
  { id = "shutdown", label = "Shut Down" },
}

return {
  api = 1,
  defaults = { tooltip = "Power menu" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or w.shell.icons.power))
  end,
  on = {
    left_click = function(w)
      w:action("toggle")
    end,
    right_click = function(w)
      w:action("lock")
    end,
  },
  actions = {
    toggle = function(shell, output)
      shell.panel.toggle("power", output)
    end,
    lock = function(shell)
      shell.lock()
    end,
  },
  panel = {
    title = "Power",
    width = 420,
    height = 420,
    placement = "center",
    open = function(view, shell)
      local power = shell.power or {}
      if power.formatUptime then
        local up = power.formatUptime()
        if up then view:text(up, { role = "caption" }) end
      end
      local actions = {
        { id = "lock", label = "Lock" },
        { id = "suspend", label = "Sleep" },
        { id = "hibernate", label = "Hibernate" },
        { id = "logout", label = "Log Out" },
        { id = "reboot", label = "Reboot" },
        { id = "shutdown", label = "Shut Down" },
      }
      local list = view:column({ nav = true })
      local pending
      for _, act in ipairs(actions) do
        if not power.isAvailable or power.isAvailable(act.id) ~= false then
          local destructive = act.id == "logout" or act.id == "reboot"
            or act.id == "shutdown" or act.id == "hibernate"
          list:button(act.label, { variant = destructive and "danger" or "row", onClick = function()
            if act.id == "lock" then
              if shell.panel and shell.panel.close then shell.panel.close() end
              shell.lock()
              return
            end
            if power.needsConfirm and power.needsConfirm(act.id) and pending ~= act.id then
              pending = act.id
              view:text(act.label .. "? Click again", { role = "caption", color = colors.warning })
              view:relayout()
              return
            end
            if shell.panel and shell.panel.close then shell.panel.close() end
            if power.execute then power.execute(act.id) end
          end })
        end
      end
    end,
  },
}
