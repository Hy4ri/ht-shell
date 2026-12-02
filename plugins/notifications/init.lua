local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local opts = w.opts or {}
  local normal = opts.label or icons.bell
  if not st.available then return normal, nil, colors.muted end
  local symbol = st.dnd and (opts.dnd_label or icons.bell_off) or normal
  local count = (opts.show_total and st.count or st.unread) or 0
  return symbol, count > 0 and tostring(count) or nil
end

return {
  api = 1,
  id = "notifications",
  provides = { "toast" },
  widget = {
    defaults = { show_icon = true, tooltip = "Notifications", show_total = false },
    setup = function(w)
      w:bindIconLabel(w.shell.notifications, function(widget, st)
        local icon, val, col = presentation(widget, st)
        return icon, val, col, st.dnd == true or (st.unread or 0) > 0
      end)
    end,
    on = {
      right_click = function(w) w:action("toggle_dnd") end,
      middle_click = function(w) w:action("dismiss_all") end,
    },
  },
  actions = {
    toggle_dnd = function(shell)
      if shell.notifications and shell.notifications.toggleDnd then shell.notifications.toggleDnd() end
    end,
    dismiss_all = function(shell)
      local n = shell.notifications
      if not n then return end
      if not (n.dismissAllToasts and n.dismissAllToasts()) and n.markAllRead then n.markAllRead() end
    end,
  },
  panel = {
    title = "Notifications",
    width = 360,
    height = 480,
    open = function(view, shell)
      local notes = shell.notifications or {}
      view:bind(notes, function(v, st)
        st = st or {}
        local items = st.items or {}
        local activeToasts = st.active_toasts or {}
        local hasItems = #items > 0 or #activeToasts > 0 or (st.count or 0) > 0
        local hasUnread = (st.unread or 0) > 0
        if not hasUnread then
          for _, item in ipairs(items) do
            if item.unread then
              hasUnread = true
              break
            end
          end
        end

        local status = st.dnd and "Alerts paused" or "Showing alerts"
        local caption = v:text(status, { role = "caption" })
        local actions = v:row({ gap = 8 })
        local function hint(label)
          return function(hovered) caption:set(hovered and label or status) end
        end
        actions:button("", {
          icon = st.dnd and "svg:bell_off" or "svg:bell",
          width = 44, selected = st.dnd,
          onHover = hint(st.dnd and "Turn off Do Not Disturb" or "Turn on Do Not Disturb"),
          onClick = function() if notes.toggleDnd then notes.toggleDnd() end end,
        })
        actions:button("", {
          icon = "svg:mark_read", width = 44, enabled = hasUnread,
          onHover = hint("Mark all as read"),
          onClick = function() if notes.markAllRead then notes.markAllRead() end end,
        })
        actions:button("Clear", {
          width = 76,
          variant = hasItems and "danger" or nil,
          enabled = hasItems,
          onClick = function() if notes.clearAll then notes.clearAll() end end,
        })
        if #items > 0 then
          local list = v:scroll({ width = 336, height = 280, gap = 6, nav = true })
          for _, item in ipairs(items) do
            local label = item.summary or item.title or "Note"
            list:button(label, { alignLeft = true, onClick = function()
              if notes.dismiss and item.id then notes.dismiss(item.id) end
            end })
          end
        else
          v:text("No notifications", { role = "caption", color = colors.muted })
        end
      end)
    end,
  },
}
