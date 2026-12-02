local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local prayers = w.shell.prayers
  local opts = w.opts or {}
  local symbol = (icons.resolve and icons.resolve(opts.icon, icons.prayer)) or (opts.icon or icons.prayer)
  if not st.ready or not st.next_prayer then
    if st.error and not st.loading then
      return symbol, opts.error_text or "!", colors.warning
    end
    return symbol, opts.loading_text or "…", colors.muted
  end
  local next_prayer = st.next_prayer
  local left = prayers.formatRemaining(next_prayer.remaining_sec)
  return symbol, opts.show_name and (next_prayer.name .. " " .. left) or left
end

return {
  api = 1,
  id = "prayers",
  widget = {
    defaults = { show_icon = true, show_name = false, tooltip = "Prayer times" },
    style = { selected = colors.accent_bg },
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
    refresh = function(shell)
      if shell.prayers and shell.prayers.refresh then shell.prayers.refresh(true) end
      if shell.notify then shell.notify("Prayers: refreshing...") end
    end,
  },
  panel = {
    title = "Prayers",
    width = 380,
    height = 420,
    placement = "center",
    open = function(view, shell)
      local prayers = shell.prayers or {}
      view:bind(prayers, function(v, st)
        local loc = st.city or "Prayers"
        if st.city and st.country and st.country ~= "" then
          loc = st.city .. ", " .. st.country
        end
        v:heading(loc)
        local dateLine = st.date_readable
        if st.hijri and st.hijri ~= "" then
          dateLine = dateLine and (dateLine .. "  ·  " .. st.hijri) or st.hijri
        end
        if dateLine and dateLine ~= "" then
          v:text(dateLine, { role = "caption", color = colors.muted })
        end
        if st.next_prayer then
          local left = prayers.formatRemaining and prayers.formatRemaining(st.next_prayer.remaining_sec) or ""
          local summary = "Next: " .. tostring(st.next_prayer.name or "")
          if left ~= "" then summary = summary .. " in " .. left end
          v:text(summary, { color = colors.active })
        end
        local list = st.prayers or {}
        if #list > 0 then
          v:separator()
          for _, entry in ipairs(list) do
            local formatted = (prayers.formatClock and entry.time)
              and prayers.formatClock(entry.time, st.format_24h)
              or tostring(entry.time or "--:--")
            local suffix = entry.is_next and "  ·  Next" or ""
            local color = entry.is_next and colors.active
              or (entry.passed and colors.muted or colors.fg)
            v:text(string.format("%-10s %s%s", tostring(entry.name or entry.key or ""), formatted, suffix), {
              color = color,
            })
          end
        elseif st.loading then
          v:text("Loading prayer times...", { role = "caption", color = colors.muted })
        elseif st.error then
          v:text(tostring(st.error), { role = "caption", color = colors.warning })
        else
          v:text("No prayer times available", { role = "caption", color = colors.muted })
        end
        v:spacer(4)
        v:button("Refresh", { onClick = function() if prayers.refresh then prayers.refresh(true) end end })
      end)
    end,
  },
}
