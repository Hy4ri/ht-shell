local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local idle = w.shell.idle
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if st.manual then
    local remaining = opts.show_remaining ~= false and idle.formatRemaining and idle.formatRemaining(st.remaining_sec) or nil
    return icons.pick(custom, "manual", "coffee"), remaining, colors.info
  end
  if st.inhibited then
    local count = st.external_count or 0
    return icons.pick(custom, "inhibited", "coffee"), opts.show_count and count > 1 and tostring(count) or nil, colors.info
  end
  return icons.pick(custom, "idle", "coffee"), nil, colors.fg_muted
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
    width = 360,
    max_height = 320,
    open = function(view, shell)
      local PANEL_WIDTH = 360
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local idle = shell.idle or {}
      view:bind(idle, function(v, st)
        local active = st.inhibited == true or st.enabled == true
        local header = v:row({ gap = 8, height = 28 })
        header:icon("coffee", {
          size = 18,
          color = active and colors.info or colors.fg_secondary,
          box_w = 20, box_h = 28,
        })
        header:text("Keep awake", {
          role = "title",
          height = 28,
          clamp = CONTENT_WIDTH - 28,
          clampHeight = 28,
        })

        local card = v:card({ width = CONTENT_WIDTH, padding = 14, gap = 8, bg = colors.bg_deep, border = colors.border })
        card:text(st.reason or (active and "Idle inhibitor active" or "Idle allowed"), {
          color = active and colors.fg or colors.fg_secondary,
          clamp = CONTENT_WIDTH - 28,
        })
        local rem = st.remaining_sec or st.remaining
        if idle.formatRemaining and rem then
          card:text(idle.formatRemaining(rem), { role = "caption", color = colors.fg_muted })
        end
        card:button(active and "Allow idle" or "Keep awake", {
          height = 36,
          enabled = idle.toggle ~= nil,
          onClick = function()
            if idle.toggle then idle.toggle() end
          end,
        })
      end)
    end,
  },
}
