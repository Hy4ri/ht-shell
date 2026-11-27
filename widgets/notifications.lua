-- Notifications bar widget: shows unread/DND status and opens the notification panel.
--   left_click    toggle notification center modal
--   right_click   toggle Do Not Disturb mode
--   middle_click  dismiss active floating toasts (or mark all read)
local colors = require("colors")
local notifications = require("lib.notifications")

local icons = require("lib.bar_icons")

local function presentation(w, st)
  local normal = w.opts.label or icons.bell
  if not st.available then return normal, nil, colors.fg_muted end
  local symbol = st.dnd and (w.opts.dnd_label or icons.bell_off) or normal
  local count = (w.opts.show_total and st.count or st.unread) or 0
  return symbol, count > 0 and tostring(count) or nil
end

return {
  defaults = {
    tooltip = "Notifications",
    show_total = false,
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(notifications, function(_, st)
      w.data.lbl:set(presentation(w, st))
      w:setSelected(st.dnd == true or (st.unread or 0) > 0)
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleNotifications(w.bar.output)
    end,
    right_click = function()
      notifications.toggleDnd()
    end,
    middle_click = function()
      if not notifications.dismissAllToasts() then
        notifications.markAllRead()
      end
    end,
  },
}
