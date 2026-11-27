-- Idle state bar widget: live idle-inhibit indicator, one-click Keep Awake toggle, and modal panel.
--   left_click    toggle manual Keep Awake on/off
--   right_click   open Idle State modal panel (timer presets + active Hyprland & logind inhibitors)
--   middle_click  send quick summary notification
local colors = require("colors")
local hypr = require("lib.hypr")
local idle = require("lib.idle")

local icons = require("lib.bar_icons")

local function presentation(w, st)
  local custom = w.opts.icons
  if st.manual then
    local remaining = w.opts.show_remaining and idle.formatRemaining(st.remaining_sec) or nil
    return icons.pick(custom, "manual", "awake"), remaining
  end
  if st.inhibited then
    local count = st.external_count or 0
    return icons.pick(custom, "inhibited", "awake"), w.opts.show_count and count > 1 and tostring(count) or nil, colors.status_active
  end
  return icons.pick(custom, "idle", "monitor"), nil, colors.fg_muted
end

return {
  defaults = {
    show_remaining = true,
    show_count = false,
    tooltip = "Keep awake",
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(idle, function(_, st)
      w.data.lbl:set(presentation(w, st))
      w:setSelected(st.manual == true)
    end)
  end,
  on = {
    left_click = function()
      idle.toggle()
    end,
    right_click = function(w)
      w.bar.app.toggleIdle(w.bar.output)
    end,
    middle_click = function()
      local st = idle.get()
      if st.manual then
        local rem = idle.formatRemainingLong(st.remaining_sec)
        local extra = rem and (" (" .. rem .. " left)") or " (indefinite)"
        hypr.notify("Idle: Keep Awake ON" .. extra)
        return
      end
      if st.inhibited then
        local parts = {}
        for _, win in ipairs(st.hypr_inhibitors or {}) do
          parts[#parts + 1] = (win.class ~= "" and win.class or win.title)
        end
        for _, inh in ipairs(st.logind_inhibitors or {}) do
          if inh.blocks_idle and not inh.is_self then
            parts[#parts + 1] = inh.who
          end
        end
        hypr.notify("Idle: inhibited by " .. (#parts > 0 and table.concat(parts, ", ") or "active blocker"))
        return
      end
      hypr.notify("Idle: allowed (no active inhibitors)")
    end,
  },
}
