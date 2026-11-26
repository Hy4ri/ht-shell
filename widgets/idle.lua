-- Idle state bar widget: live idle-inhibit indicator, one-click Keep Awake toggle, and modal panel.
--   left_click    toggle manual Keep Awake on/off
--   right_click   open Idle State modal panel (timer presets + active Hyprland & logind inhibitors)
--   middle_click  send quick summary notification
local colors = require("colors")
local hypr = require("lib.hypr")
local idle = require("lib.idle")

local function formatBarText(w, st)
  local icons = w.opts.icons or {}
  if st.manual then
    local base = icons.manual or "AWAKE"
    if w.opts.show_remaining and st.remaining_sec then
      local rem = idle.formatRemaining(st.remaining_sec)
      if rem then return base .. " " .. rem end
    end
    return base
  end

  if st.inhibited then
    local base = icons.inhibited or "AWAKE*"
    if w.opts.show_count and (st.external_count or 0) > 1 then
      return string.format("%s %d", base, st.external_count)
    end
    return base
  end

  return icons.idle or "IDLE"
end

return {
  defaults = {
    show_remaining = true,
    show_count = false,
    icons = {
      idle = "IDLE",
      manual = "AWAKE",
      inhibited = "AWAKE*",
    },
  },
  style = {
    selected = colors.accent,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:label("")
    w:subscribe(idle, function(_, st)
      w.data.lbl:set(formatBarText(w, st))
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
