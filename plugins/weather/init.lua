local colors = require("colors")

local CONDITIONS = {
  clear_day = "sun", clear_night = "moon", partly_cloudy = "partly_cloudy",
  overcast = "cloud", fog = "fog", drizzle = "drizzle", rain = "rain",
  freezing_rain = "snow", snow = "snow", showers = "rain", thunderstorm = "storm",
}

local function presentation(w, st)
  local icons = w.shell.icons
  local weather = w.shell.weather
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if not st.ready or not st.current then
    if st.error and not st.loading then
      return icons.pick(custom, "error", "cloud"), "!", colors.text.warning
    end
    return icons.pick(custom, "loading", "cloud"), "…", colors.text.muted
  end
  local cur, parts = st.current, {}
  if opts.show_location and st.location and st.location ~= "" then parts[#parts + 1] = st.location end
  if opts.show_temp ~= false then parts[#parts + 1] = weather.formatTemp(cur.temp_c, st.units) end
  if opts.show_condition and cur.label then parts[#parts + 1] = cur.label end
  local symbol = opts.show_icon ~= false and icons.pick(custom, cur.key, CONDITIONS[cur.key] or "cloud") or nil
  if not symbol and #parts == 0 then parts[1] = weather.formatTemp(cur.temp_c, st.units) end
  return symbol, table.concat(parts, " ")
end

return {
  api = 1,
  id = "weather",
  widget = {
    defaults = {
      show_icon = true,
      tooltip = "Weather forecast",
      show_temp = true,
      show_condition = false,
      show_location = false,
    },
    style = { selected = colors.bar.selected },
    setup = function(w)
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(w.shell.weather, function(_, st)
        w.data.lbl:set(presentation(w, st))
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        w.shell.weather.refresh(true)
        if w.shell.notify then w.shell.notify("Weather: refreshing...") end
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("weather", output) end,
  },
  panel = {
    title = "Weather",
    width = 420,
    height = 420,
    placement = "center",
    open = function(view, shell)
      local weather = shell.weather or {}
      view:bind(weather, function(v, st)
        local cur = st.current or {}
        v:text(st.location or "Weather")
        if weather.formatTemp then v:text(weather.formatTemp(cur.temp_c, st.units) or "")
        else v:text(tostring(cur.temp_c or "")) end
        if cur.label then v:text(cur.label) end
        v:button("Refresh", { onClick = function() if weather.refresh then weather.refresh(true) end end })
        v:button("Toggle units", { onClick = function() if weather.toggleUnits then weather.toggleUnits() end end })
      end)
    end,
  },
}
