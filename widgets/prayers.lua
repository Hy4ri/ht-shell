-- Prayers bar widget: time left until the next prayer, with a daily schedule menu.
--   left_click    toggle daily prayer times modal panel
--   right_click   force refresh prayer times
--   middle_click  send quick notification with next prayer and time left
local colors = require("colors")
local hypr = require("lib.hypr")
local prayers = require("lib.prayers")

local icons = require("lib.bar_icons")

local function presentation(w, st)
  if not st.ready or not st.next_prayer then
    if st.error and not st.loading then
      return icons.prayer, w.opts.error_text or "!", colors.status_warning
    end
    return icons.prayer, w.opts.loading_text or "…", colors.fg_muted
  end
  local next_prayer = st.next_prayer
  local left = prayers.formatRemaining(next_prayer.remaining_sec)
  return icons.prayer, w.opts.show_name and (next_prayer.name .. " " .. left) or left
end

return {
  defaults = {
    show_name = false,
    tooltip = "Prayer times",
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(prayers, function(_, st)
      w.data.lbl:set(presentation(w, st))
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.togglePrayers(w.bar.output)
    end,
    right_click = function()
      prayers.refresh(true)
      hypr.notify("Prayers: refreshing...")
    end,
    middle_click = function()
      local st = prayers.get()
      if not st.ready or not st.next_prayer then
        hypr.notify(st.error and ("Prayers error: " .. st.error) or "Prayers: loading...")
        return
      end
      local np = st.next_prayer
      hypr.notify(string.format(
        "Next prayer: %s at %s (in %s)",
        np.name,
        prayers.formatClock(np.time, st.format_24h),
        prayers.formatRemaining(np.remaining_sec)
      ))
    end,
  },
}
