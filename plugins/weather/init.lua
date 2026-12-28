local colors = require("colors")

local PANEL_WIDTH = 396
local CONTENT_WIDTH = PANEL_WIDTH - 24
local HEADER_GAP = 8
local CONDITION_ICON_SIZE = 20
local HERO_ICON_SIZE = 48
local REFRESH_SIZE = 36

local CONDITIONS = {
  clear_day = "sun", clear_night = "moon", partly_cloudy = "partly_cloudy",
  overcast = "cloud", fog = "fog", drizzle = "drizzle", rain = "rain",
  freezing_rain = "snow", snow = "snow", showers = "rain", thunderstorm = "storm",
}

local function conditionColor(key)
  if key == "clear_day" then return colors.warning end
  if key == "rain" or key == "drizzle" or key == "showers" or key == "snow" or key == "freezing_rain" then
    return colors.info
  end
  if key == "thunderstorm" then return colors.error end
  return colors.fg_secondary
end

local function fmtUpdated(ts, stale)
  if type(ts) ~= "number" then return stale and "Cached" or nil, nil end
  local stamp = os.date("%H:%M", ts)
  return stale and "Cached" or "Updated", stamp
end

local function fmtHour(hhmm, use24h)
  if use24h ~= false then return tostring(hhmm or "--:--") end
  local h = tonumber(tostring(hhmm or ""):match("^(%d%d):"))
  if not h then return tostring(hhmm or "--:--") end
  local suffix = h >= 12 and "PM" or "AM"
  local h12 = h % 12
  if h12 == 0 then h12 = 12 end
  return string.format("%d %s", h12, suffix)
end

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
    height = 720,
    max_height = 760,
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
      local function metricCard(parent, iconName, iconColor, label, value, width)
        local pad = 10
        local inner = width - 2 * pad
        local labelW = inner - 20
        local card = parent:card({ width = width, padding = pad, gap = 3, bg = colors.surface })
        local head = card:row({ gap = 5 })
        head:icon(iconName, { size = 13, color = iconColor })
        head:text(label, {
          role = "caption", color = colors.fg_muted,
          width = labelW, height = 18, clamp = labelW, clampHeight = 18,
        })
        card:text(value, {
          font_pt = 11, color = colors.fg,
          width = inner, height = 20, clamp = inner, clampHeight = 20,
        })
      end
      view:bind(weather, function(v, st)
        local cur = st.current
        local daily = st.daily or {}
        local hourly = st.hourly or {}
        local today = daily[1]
        local loc = st.location or "Weather"
        if st.location and st.country and st.country ~= "" then
          loc = st.location .. ", " .. st.country
        end

        local header = v:split(REFRESH_SIZE, HEADER_GAP)
        local condition = cur and (CONDITIONS[cur.key] or "cloud") or "cloud"
        header.left:icon(condition, { size = CONDITION_ICON_SIZE, color = cur and conditionColor(cur.key) or colors.fg_secondary })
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
          -- Hero current conditions card
          local hero = v:card({ dir = "row", width = CONTENT_WIDTH, height = 130, padding = 14, gap = 12, bg = colors.bg_deep, border = colors.border })
          local heroLeft = hero:column({ width = 220, gap = 3 })
          heroLeft:text(fmtTemp(cur.temp_c, st.units), {
            font_pt = 34, color = colors.fg, clamp = 220, clampHeight = 40,
          })
          if cur.label and cur.label ~= "" then
            heroLeft:text(cur.label, { color = colors.fg_secondary, clamp = 220, clampHeight = 20 })
          end
          local subParts = {}
          if cur.feels_c ~= nil then subParts[#subParts + 1] = "Feels " .. fmtTemp(cur.feels_c, st.units) end
          if today and (today.temp_max_c ~= nil or today.temp_min_c ~= nil) then
            subParts[#subParts + 1] = "H " .. fmtShort(today.temp_max_c, st.units)
              .. "  L " .. fmtShort(today.temp_min_c, st.units)
          end
          if #subParts > 0 then
            heroLeft:text(table.concat(subParts, "  ·  "), {
              role = "caption", color = colors.fg_muted, clamp = 220, clampHeight = 18,
            })
          end
          local heroRight = hero:column({ width = 112, gap = 3 })
          heroRight:icon(condition, {
            size = HERO_ICON_SIZE, box_w = 112, box_h = HERO_ICON_SIZE + 4, color = conditionColor(cur.key),
          })
          local updatedLabel, updatedStamp = fmtUpdated(st.updated_at, st.stale)
          if updatedLabel then
            heroRight:text(updatedLabel, {
              role = "caption", color = st.stale and colors.warning or colors.fg_muted,
              width = 112, height = 16, clamp = 112, clampHeight = 16, align = "center",
            })
          end
          if updatedStamp then
            heroRight:text(updatedStamp, {
              role = "caption", color = st.stale and colors.warning or colors.fg_muted,
              width = 112, height = 16, clamp = 112, clampHeight = 16, align = "center",
            })
          end

          -- Key metrics row (3 compact tiles)
          local metrics = {}
          if cur.humidity ~= nil then
            metrics[#metrics + 1] = {
              icon = "droplet", color = colors.info, label = "Humidity",
              value = string.format("%d%%", math.floor(cur.humidity + 0.5)),
            }
          end
          if cur.wind_kmh ~= nil then
            local wind = weather.formatWind and weather.formatWind(cur.wind_kmh, st.units)
              or (tostring(cur.wind_kmh) .. " km/h")
            local dir = weather.windCompass and weather.windCompass(cur.wind_dir) or ""
            metrics[#metrics + 1] = {
              icon = "wind", color = colors.fg_secondary, label = "Wind",
              value = wind .. (dir ~= "" and (" " .. dir) or ""),
            }
          end
          if cur.pressure_hpa ~= nil then
            metrics[#metrics + 1] = {
              icon = "gauge", color = colors.fg_secondary, label = "Pressure",
              value = string.format("%d hPa", math.floor(cur.pressure_hpa + 0.5)),
            }
          elseif today and today.uv_max ~= nil then
            metrics[#metrics + 1] = {
              icon = "sun", color = colors.warning, label = "UV max",
              value = string.format("%.0f", today.uv_max),
            }
          elseif cur.cloud_cover ~= nil then
            metrics[#metrics + 1] = {
              icon = "cloud", color = colors.fg_secondary, label = "Cloud",
              value = string.format("%d%%", math.floor(cur.cloud_cover + 0.5)),
            }
          end
          if #metrics > 0 then
            local gap = 8
            local tileW = math.floor((CONTENT_WIDTH - (#metrics - 1) * gap) / #metrics)
            local metricRow = v:row({ gap = gap })
            for _, m in ipairs(metrics) do
              metricCard(metricRow, m.icon, m.color, m.label, m.value, tileW)
            end
          end

          -- Daylight & UV strip
          local hasSun = today and (today.sunrise and today.sunrise ~= "--:--"
            or today.sunset and today.sunset ~= "--:--")
          local hasUv = today and today.uv_max ~= nil and cur.pressure_hpa ~= nil
          if hasSun or hasUv then
            local strip = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 8, gap = 14, bg = colors.surface })
            if today.sunrise and today.sunrise ~= "--:--" then
              local item = strip:row({ gap = 5, width = 92 })
              item:icon("sunrise", { size = 14, color = colors.warning })
              item:text(today.sunrise, { role = "caption", color = colors.fg_secondary, width = 64 })
            end
            if today.sunset and today.sunset ~= "--:--" then
              local item = strip:row({ gap = 5, width = 92 })
              item:icon("sunset", { size = 14, color = colors.warning })
              item:text(today.sunset, { role = "caption", color = colors.fg_secondary, width = 64 })
            end
            if hasUv then
              local item = strip:row({ gap = 5, width = 88 })
              item:icon("sun", { size = 14, color = colors.warning })
              item:text(string.format("UV %.0f", today.uv_max), {
                role = "caption", color = colors.fg_secondary, width = 60,
              })
            end
          end

          -- Hourly forecast: one row of fixed-width columns, no inner card.
          -- Widths fit the monospace shell font (caption ~10 px/char, body ~11 px/char).
          if #hourly > 0 then
            v:separator()
            v:text("Hourly", { role = "caption", color = colors.fg_muted })
            local count = math.min(#hourly, 6)
            local anyRain = false
            for i = 1, count do
              local p = hourly[i].precip_prob
              if type(p) == "number" and p > 0 then anyRain = true; break end
            end
            local hGap = 4
            local slotW = math.floor((CONTENT_WIDTH - (count - 1) * hGap) / count)
            local strip = v:row({ gap = hGap })
            for i = 1, count do
              local h = hourly[i]
              local col = strip:column({ width = slotW, gap = 2 })
              col:text(i == 1 and "Now" or fmtHour(h.time, st.format_24h), {
                role = "caption", color = i == 1 and colors.fg or colors.fg_muted,
                width = slotW, height = 18, clamp = slotW, clampHeight = 18, align = "center",
              })
              col:icon(CONDITIONS[h.key] or "cloud", {
                size = 20, box_w = slotW, box_h = 26, color = conditionColor(h.key),
              })
              col:text(fmtShort(h.temp_c, st.units), {
                color = colors.fg,
                width = slotW, height = 20, clamp = slotW, clampHeight = 20, align = "center",
              })
              if anyRain then
                local p = h.precip_prob
                col:text((type(p) == "number" and p > 0) and string.format("%d%%", math.floor(p + 0.5)) or "", {
                  role = "caption", color = colors.info,
                  width = slotW, height = 16, clamp = slotW, clampHeight = 16, align = "center",
                })
              end
            end
          end

          -- 5-day forecast: fixed columns, range bar takes the remaining width.
          if #daily > 0 then
            v:separator()
            v:text("5-Day Forecast", { role = "caption", color = colors.fg_muted })
            local weekMin, weekMax
            local anyRain = false
            for _, d in ipairs(daily) do
              if type(d.temp_min_c) == "number" and (not weekMin or d.temp_min_c < weekMin) then weekMin = d.temp_min_c end
              if type(d.temp_max_c) == "number" and (not weekMax or d.temp_max_c > weekMax) then weekMax = d.temp_max_c end
              if type(d.precip_prob) == "number" and d.precip_prob > 0 then anyRain = true end
            end
            weekMin = weekMin or 0
            weekMax = weekMax or 1
            local dGap, rowH = 8, 24
            local dayW, iconW, rainW, loW, hiW = 60, 20, 44, 44, 48
            local cols = anyRain and 6 or 5
            local fixedW = dayW + iconW + loW + hiW + (anyRain and rainW or 0) + (cols - 1) * dGap
            local barW = math.max(60, CONTENT_WIDTH - fixedW - 4)
            local list = v:column({ gap = 4 })
            for i, d in ipairs(daily) do
              local row = list:row({ gap = dGap, height = rowH })
              row:text(i == 1 and "Today" or tostring(d.day or d.date or "--"), {
                color = i == 1 and colors.fg or colors.fg_secondary,
                width = dayW, height = rowH, clamp = dayW, clampHeight = rowH,
              })
              row:icon(CONDITIONS[d.key] or "cloud", {
                size = 18, box_w = iconW, box_h = rowH, color = conditionColor(d.key),
              })
              if anyRain then
                local p = d.precip_prob
                row:text((type(p) == "number" and p > 0) and string.format("%d%%", math.floor(p + 0.5)) or "", {
                  role = "caption", color = colors.info,
                  width = rainW, height = rowH, clamp = rainW, clampHeight = rowH, align = "right",
                })
              end
              row:text(fmtShort(d.temp_min_c, st.units), {
                role = "caption", color = colors.fg_muted,
                width = loW, height = rowH, clamp = loW, clampHeight = rowH, align = "right",
              })
              row:rangeBar({
                width = barW, height = 6, row_height = rowH,
                min = weekMin, max = weekMax,
                low = d.temp_min_c or weekMin, high = d.temp_max_c or weekMax,
                track = colors.surface, color = colors.accent,
              })
              row:text(fmtShort(d.temp_max_c, st.units), {
                color = colors.fg,
                width = hiW, height = rowH, clamp = hiW, clampHeight = rowH, align = "right",
              })
            end
          end
          if st.error and st.stale then
            v:text(tostring(st.error), { role = "caption", color = colors.warning, clamp = CONTENT_WIDTH })
          end
        elseif st.loading then
          local box = v:card({ dir = "row", padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("cloud", { size = 20, color = colors.fg_muted })
          box:text("Loading weather...", { role = "caption", color = colors.fg_muted })
        elseif st.error then
          local box = v:card({ dir = "column", padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          local msg = box:row({ gap = 8 })
          msg:icon("warning", { size = 18, color = colors.warning })
          msg:text(tostring(st.error), { role = "caption", color = colors.warning, clamp = CONTENT_WIDTH - 56 })
          if weather.refresh then
            box:button("Retry", {
              height = 32,
              onClick = function() weather.refresh(true) end,
            })
          end
        else
          local box = v:card({ dir = "row", padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("cloud", { size = 20, color = colors.fg_muted })
          box:text("Weather unavailable", { role = "caption", color = colors.fg_muted })
        end
      end)
    end,
  },
}
