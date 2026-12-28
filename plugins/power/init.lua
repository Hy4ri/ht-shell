-- Power menu bar widget: left-click opens the power menu, right-click locks.
local colors = require("colors")
local ACTIONS = { "lock", "suspend", "hibernate", "logout", "reboot", "shutdown" }
local BUTTON_W, BUTTON_H, ICON = 64, 56, 28
local GAP, PAD = 10, 14

local function panelWidth(count)
  return count * BUTTON_W + math.max(0, count - 1) * GAP + PAD * 2
end

return {
  api = 1,
  defaults = { tooltip = "Power menu" },
  setup = function(w)
    w:setContent(w:iconOrText(w.opts.label or w.shell.icons.power, "Power"))
  end,
  on = {
    right_click = function(w)
      w:action("lock")
    end,
  },
  actions = {
    lock = function(shell)
      shell.lock()
    end,
  },
  panel = {
    title = "Power",
    header = false,
    padding = PAD,
    width = panelWidth(#ACTIONS),
    max_height = 220,
    placement = "center",
    open = function(view, shell)
      local power = shell.power
      local row = view:row({ gap = GAP, nav = true })
      local count, pending, prompt = 0
      for _, id in ipairs(ACTIONS) do
        if power.isAvailable(id) then
          local act = power.getAction(id)
          count = count + 1
          row:button("", {
            icon = "svg:" .. act.icon,
            actionLabel = act.label,
            icon_size = ICON,
            width = BUTTON_W,
            height = BUTTON_H,
            variant = "default",
            focus_bg = colors.accent_bg,
            focus_color = colors.accent_bg,
            onClick = function()
              if power.needsConfirm(id) and pending ~= id then
                pending = id
                local message = act.label .. "? Select again to confirm"
                if prompt then
                  prompt:set(message)
                else
                  prompt = view:text(message, { role = "caption", color = colors.warning })
                  view:relayout()
                end
                return
              end
              shell.panel.close()
              if id == "lock" then shell.lock() else power.execute(id) end
            end,
          })
        end
      end
      view:relayout(panelWidth(count))
    end,
  },
}
