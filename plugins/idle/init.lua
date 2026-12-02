local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local idle = w.shell.idle
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if st.manual then
    local remaining = opts.show_remaining ~= false and idle.formatRemaining and idle.formatRemaining(st.remaining_sec) or nil
    return icons.pick(custom, "manual", "coffee"), remaining, colors.active
  end
  if st.inhibited then
    local count = st.external_count or 0
    return icons.pick(custom, "inhibited", "coffee"), opts.show_count and count > 1 and tostring(count) or nil, colors.active
  end
  return icons.pick(custom, "idle", "coffee"), nil, colors.muted
end

return {
  api = 1,
  id = "idle",
  widget = {
    defaults = { show_icon = true, show_remaining = true, show_count = false, tooltip = "Keep awake" },
    setup = function(w)
      w:bindIconLabel(w.shell.idle, function(widget, st)
        local icon, val, col = presentation(widget, st)
        return icon, val, col, st.manual == true
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle_inhibit") end,
      right_click = function(w) w:action("toggle") end,
    },
  },
  actions = {
    toggle_inhibit = function(shell)
      if shell.idle and shell.idle.toggle then shell.idle.toggle() end
    end,
  },
  panel = {
    title = "Idle",
    width = 380,
    height = 280,
    open = function(view, shell)
      local idle = shell.idle or {}
      view:bind(idle, function(v, st)
        local active = st.inhibited == true or st.enabled == true
        v:text(st.reason or (active and "Inhibitor on" or "Idle allowed"))
        local rem = st.remaining_sec or st.remaining
        if idle.formatRemaining and rem then v:text(idle.formatRemaining(rem), { role = "caption" }) end
        v:button(active and "Allow idle" or "Inhibit", { onClick = function()
          if idle.toggle then idle.toggle() end
        end })
      end)
    end,
  },
}
