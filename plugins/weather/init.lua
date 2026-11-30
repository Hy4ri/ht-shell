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
      return icons.pick(custom, "error", "cloud"), "!", colors.warning
    end
    return icons.pick(custom, "loading", "cloud"), "…", colors.muted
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
    style = { selected = colors.accent_bg },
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
    refresh = function(shell)
      if shell.weather and shell.weather.refresh then shell.weather.refresh(true) end
      if shell.notify then shell.notify("Weather: refreshing...") end
    end,
    toggle_units = function(shell)
      if shell.weather and shell.weather.toggleUnits then shell.weather.toggleUnits() end
    end,
  },
  panel = {
    title = "Weather",
    width = 420,
    height = 520,
    placement = "center",
    open = function(view, shell)
      local weather = shell.weather or {}
      local function fmtTemp(c, units)
        if weather.formatTemp then return weather.formatTemp(c, units) end
        return c ~= nil and (tostring(c) .. "°") or "--°"
      end
      local function fmtShort(c, units)
        if weather.formatTempShort then return weather.formatTempShort(c, units) end
        return fmtTemp(c, units)
      end
      view:bind(weather, function(v, st)
        local loc = st.location or "Weather"
        if st.location and st.country and st.country ~= "" then
          loc = st.location .. ", " .. st.country
        end
        v:heading(loc)
        local cur = st.current
        if cur then
          local headline = fmtTemp(cur.temp_c, st.units)
          if cur.label and cur.label ~= "" then
            headline = headline .. "  ·  " .. cur.label
          end
          v:text(headline, { color = colors.fg })
          local meta = {}
          if cur.feels_c ~= nil then
            meta[#meta + 1] = "Feels " .. fmtTemp(cur.feels_c, st.units)
          end
          if cur.humidity ~= nil then
            meta[#meta + 1] = string.format("Humidity %d%%", math.floor(cur.humidity + 0.5))
          end
          if cur.wind_kmh ~= nil then
            local wind = weather.formatWind and weather.formatWind(cur.wind_kmh, st.units)
              or (tostring(cur.wind_kmh) .. " km/h")
            local dir = weather.windCompass and weather.windCompass(cur.wind_dir) or ""
            meta[#meta + 1] = "Wind " .. wind .. (dir ~= "" and (" " .. dir) or "")
          end
          if #meta > 0 then
            v:text(table.concat(meta, "  ·  "), { role = "caption", color = colors.muted })
          end
          local hourly = st.hourly or {}
          local daily = st.daily or {}
          if #hourly > 0 or #daily > 0 then
            v:separator()
            local list = v:scroll({ width = 388, height = 270, gap = 4 })
            if #hourly > 0 then
              list:text("Hourly", { role = "caption", color = colors.muted })
              for i = 1, math.min(#hourly, 6) do
                local h = hourly[i]
                local line = string.format("%-6s %s", tostring(h.time or "--:--"), fmtTemp(h.temp_c, st.units))
                if h.label and h.label ~= "" then line = line .. "  ·  " .. h.label end
                if type(h.precip_prob) == "number" and h.precip_prob > 0 then
                  line = line .. string.format("  (%d%%)", math.floor(h.precip_prob + 0.5))
                end
                list:text(line)
              end
            end
            if #daily > 0 then
              if #hourly > 0 then list:spacer(6) end
              list:text("5-Day Forecast", { role = "caption", color = colors.muted })
              for _, d in ipairs(daily) do
                local hi = fmtShort(d.temp_max_c, st.units)
                local lo = fmtShort(d.temp_min_c, st.units)
                local line = string.format("%-6s %s / %s", tostring(d.day or d.date or "--"), hi, lo)
                if d.label and d.label ~= "" then line = line .. "  ·  " .. d.label end
                if type(d.precip_prob) == "number" and d.precip_prob > 0 then
                  line = line .. string.format("  (%d%%)", math.floor(d.precip_prob + 0.5))
                end
                list:text(line)
              end
            end
          end
        elseif st.loading then
          v:text("Loading weather...", { role = "caption", color = colors.muted })
        elseif st.error then
          v:text(tostring(st.error), { role = "caption", color = colors.warning })
        else
          v:text("Weather unavailable", { role = "caption", color = colors.muted })
        end
        v:spacer(4)
        local actions = v:row(8)
        actions:button("Refresh", {
          width = 186,
          onClick = function() if weather.refresh then weather.refresh(true) end end,
        })
        actions:button(st.units == "imperial" and "Use °C" or "Use °F", {
          width = 186,
          onClick = function() if weather.toggleUnits then weather.toggleUnits() end end,
        })
      end)
    end,
  },
}
