-- Prayers bar widget: time left until the next prayer, with a daily schedule menu.
--   left_click    toggle daily prayer times modal panel
--   right_click   force refresh prayer times
--   middle_click  send quick notification with next prayer and time left
local colors = require("colors")
local hypr = require("lib.hypr")
local prayers = require("lib.prayers")

local function formatBarText(w, st)
  if not st.ready or not st.next_prayer then
    if st.error and not st.loading then
      return w.opts.error_text or "--"
    end
    return w.opts.loading_text or "..."
  end

  local np = st.next_prayer
  local left = prayers.formatRemaining(np.remaining_sec)
  if w.opts.show_name then
    return string.format("%s %s", np.name, left)
  end
  return left
end

return {
  defaults = {
    show_name = false,
    loading_text = "...",
    error_text = "--",
  },
  style = {
    selected = colors.accent,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:label("")
    w:subscribe(prayers, function(_, st)
      w.data.lbl:set(formatBarText(w, st))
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
