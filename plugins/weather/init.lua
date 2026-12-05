local colors = require("colors")

local PANEL_WIDTH = 360
local CONTENT_WIDTH = PANEL_WIDTH - 24
local HEADER_GAP = 8
local CONDITION_ICON_SIZE = 20
local REFRESH_SIZE = 36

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
    return icons.pick(custom, "loading", "cloud"), "…", colors.fg_muted
  end
  local cur, parts = st.current, {}
  if opts.show_location and st.location and st.location ~= "" then parts[#parts + 1] = st.location end
  if opts.show_temp ~= false then parts[#parts + 1] = weather.formatTemp(cur.temp_c, st.units) end
  if opts.show_condition and cur.label then parts[#parts + 1] = cur.label end
  local symbol = icons.pick(custom, cur.key, CONDITIONS[cur.key] or "cloud")
  if opts.show_icon == false and #parts == 0 then parts[1] = weather.formatTemp(cur.temp_c, st.units) end
  return symbol, table.concat(parts, " ")
end

return {
  api = 1,
  id = "weather",
  desktop = {
    title = "Weather",
    icon = "partly_cloudy",
    unframed = true,
    width = 280,
    height = 205,
    min_width = 200,
    min_height = 190,
    setup = function(view, shell, _, bounds)
      local weather = shell.weather or {}
      local width = bounds.content_width
      local function fmtTemp(c, units)
        if weather.formatTemp then return weather.formatTemp(c, units) end
        return c ~= nil and (tostring(c) .. "°") or "--°"
      end
      local function fmtShort(c, units)
        if weather.formatTempShort then return weather.formatTempShort(c, units) end
        return fmtTemp(c, units)
      end
      view:bind(weather, function(v, st)
        local stack = v:column({ gap = 3 })
        local loc = (st.location and st.location ~= "") and st.location or "WEATHER"
        stack:text(loc, { role = "caption", color = colors.accent, clamp = width })
        local cur = st.current
        if cur then
          local compact = bounds.height < 202
          stack:text(fmtTemp(cur.temp_c, st.units), { font_pt = compact and 28 or 34,
            clamp = width, clampHeight = compact and 32 or 40 })
          if cur.label and cur.label ~= "" then stack:text(cur.label, { role = "caption", clamp = width }) end
          local forecast = stack:column({ gap = 2 })
          local daily = st.daily or {}
          for i = 1, math.min(#daily, 4) do
            local d = daily[i]
            local hi = fmtShort(d.temp_max_c, st.units)
            local lo = fmtShort(d.temp_min_c, st.units)
            local day = i == 1 and "Today" or tostring(d.day or d.date or "--")
            local row = forecast:row(6)
            local icon = d.label ~= "Unknown" and CONDITIONS[d.key] or nil
            if icon then row:icon(icon, { size = 16, color = colors.fg_secondary }) end
            local line = string.format("%-5s %s / %s", day, hi, lo)
            if d.label and d.label ~= "" and (not icon or d.key == "freezing_rain" or d.label:find("hail", 1, true)) then
              line = line .. "  ·  " .. d.label
            end
            local labelWidth = width - (icon and 22 or 0)
            row:text(line, { role = "caption", color = i == 1 and colors.fg_muted or nil,
              width = labelWidth, clamp = labelWidth })
          end
        elseif st.loading then
          stack:text("Loading weather...", { role = "caption", color = colors.fg_muted, clamp = width })
        elseif st.error then
          stack:text(tostring(st.error), { role = "caption", color = colors.warning, clamp = width })
        else
          stack:text("Weather unavailable", { role = "caption", color = colors.fg_muted, clamp = width })
        end
      end)
    end,
  },
  widget = {
    defaults = {
      show_icon = true,
      tooltip = "Weather forecast",
      show_temp = true,
      show_condition = false,
      show_location = false,
    },
    setup = function(w)
      w:bindIconLabel(w.shell.weather, presentation)
    end,
    on = {
      right_click = function(w) w:action("refresh") end,
    },
  },
  actions = {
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
    width = PANEL_WIDTH,
    height = 480,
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
        local cur = st.current
        local loc = st.location or "Weather"
        if st.location and st.country and st.country ~= "" then
          loc = st.location .. ", " .. st.country
        end
        local header = v:split(REFRESH_SIZE, HEADER_GAP)
        local condition = cur and (CONDITIONS[cur.key] or "cloud") or "cloud"
        header.left:icon(condition, { size = CONDITION_ICON_SIZE, color = colors.fg_secondary })
        local hint = header.left:text(loc, {
          role = "title",
          clamp = CONTENT_WIDTH - CONDITION_ICON_SIZE - REFRESH_SIZE - 2 * HEADER_GAP,
        })
        header.right:button("", {
          icon = "svg:refresh", actionLabel = "Refresh weather", hint = hint,
          width = REFRESH_SIZE,
          height = REFRESH_SIZE,
          enabled = weather.refresh ~= nil and not st.loading,
          onClick = function() weather.refresh(true) end,
        })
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
            v:text(table.concat(meta, "  ·  "), { role = "caption", color = colors.fg_muted })
          end
          local hourly = st.hourly or {}
          local daily = st.daily or {}
          if #hourly > 0 or #daily > 0 then
            v:separator()
            local list = v:scroll({ width = CONTENT_WIDTH, height = 240, gap = 4 })
            if #hourly > 0 then
              list:text("Hourly", { role = "caption", color = colors.fg_muted })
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
              list:text("5-Day Forecast", { role = "caption", color = colors.fg_muted })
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
          v:text("Loading weather...", { role = "caption", color = colors.fg_muted })
        elseif st.error then
          v:text(tostring(st.error), { role = "caption", color = colors.warning })
        else
          v:text("Weather unavailable", { role = "caption", color = colors.fg_muted })
        end
      end)
    end,
  },
}
