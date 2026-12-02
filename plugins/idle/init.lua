local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local idle = w.shell.idle
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if st.manual then
    local remaining = opts.show_remaining ~= false and idle.formatRemaining and idle.formatRemaining(st.remaining_sec) or nil
    return icons.pick(custom, "manual", "awake"), remaining
  end
  if st.inhibited then
    local count = st.external_count or 0
    return icons.pick(custom, "inhibited", "awake"), opts.show_count and count > 1 and tostring(count) or nil, colors.active
  end
  return icons.pick(custom, "idle", "monitor"), nil, colors.muted
end

return {
  api = 1,
  id = "idle",
  widget = {
    defaults = { show_icon = true, show_remaining = true, show_count = false, tooltip = "Keep awake" },
    style = { selected = colors.accent_bg },
    setup = function(w)
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(w.shell.idle, function(_, st)
        w.data.lbl:set(presentation(w, st))
        if w.setSelected then w:setSelected(st.manual == true) end
      end)
    end,
    on = {
      left_click = function(w) w.shell.idle.toggle() end,
      right_click = function(w) w:action("toggle") end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("idle", output) end,
    toggle_inhibit = function(shell)
      if shell.idle and shell.idle.toggle then shell.idle.toggle() end
    end,
  },
  panel = {
    title = "Idle",
    width = 380,
    height = 280,
    placement = "center",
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
