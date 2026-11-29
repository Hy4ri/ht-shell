local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local prayers = w.shell.prayers
  local opts = w.opts or {}
  if not st.ready or not st.next_prayer then
    if st.error and not st.loading then
      return icons.prayer, opts.error_text or "!", colors.status_warning
    end
    return icons.prayer, opts.loading_text or "…", colors.fg_muted
  end
  local next_prayer = st.next_prayer
  local left = prayers.formatRemaining(next_prayer.remaining_sec)
  return icons.prayer, opts.show_name and (next_prayer.name .. " " .. left) or left
end

return {
  api = 1,
  id = "prayers",
  widget = {
    defaults = { show_name = false, tooltip = "Prayer times" },
    style = { selected = colors.bar_selected },
    setup = function(w)
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(w.shell.prayers, function(_, st)
        w.data.lbl:set(presentation(w, st))
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        w.shell.prayers.refresh(true)
        if w.shell.notify then w.shell.notify("Prayers: refreshing...") end
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("prayers", output) end,
  },
  panel = {
    title = "Prayers",
    width = 380,
    height = 420,
    placement = "center",
    open = function(view, shell)
      local prayers = shell.prayers or {}
      view:bind(prayers, function(v, st)
        v:text(st.city or "Prayers")
        local times = st.times or st.timings or {}
        if type(times) == "table" then
          for name, value in pairs(times) do
            if type(value) == "string" then v:text(name .. "  " .. value) end
          end
        end
        v:button("Refresh", { onClick = function() if prayers.refresh then prayers.refresh(true) end end })
      end)
    end,
  },
}
