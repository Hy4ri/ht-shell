-- Weather bar widget: current icon/tag and temperature from Open-Meteo.
--   left_click    toggle weather forecast modal panel
--   right_click   force refresh weather
--   middle_click  send quick weather summary notification
local colors = require("colors")
local hypr = require("lib.hypr")
local weather = require("lib.weather")

local DEFAULT_ICONS = {
  clear_day     = "SUN",
  clear_night   = "CLR",
  partly_cloudy = "PCLD",
  overcast      = "CLD",
  fog           = "FOG",
  drizzle       = "DRZ",
  rain          = "RAIN",
  freezing_rain = "FRZ",
  snow          = "SNOW",
  showers       = "SHWR",
  thunderstorm  = "STRM",
  loading       = "WTH...",
  error         = "WTH --",
}

local icons = require("lib.bar_icons")

local CONDITIONS = {
  clear_day = "sun", clear_night = "moon", partly_cloudy = "partly_cloudy",
  overcast = "cloud", fog = "fog", drizzle = "drizzle", rain = "rain",
  freezing_rain = "snow", snow = "snow", showers = "rain", thunderstorm = "storm",
}

local function presentation(w, st)
  local custom = w.opts.icons
  if not st.ready or not st.current then
    if st.error and not st.loading then
      return icons.pick(custom, "error", "cloud"), "!", colors.status_warning
    end
    return icons.pick(custom, "loading", "cloud"), "…", colors.fg_muted
  end
  local cur, parts = st.current, {}
  if w.opts.show_location and st.location and st.location ~= "" then parts[#parts + 1] = st.location end
  if w.opts.show_temp ~= false then parts[#parts + 1] = weather.formatTemp(cur.temp_c, st.units) end
  if w.opts.show_condition and cur.label then parts[#parts + 1] = cur.label end
  if w.opts.show_feels_like and cur.feels_c then
    parts[#parts + 1] = string.format("(%s)", weather.formatTempShort(cur.feels_c, st.units))
  end
  if w.opts.show_humidity and cur.humidity then
    parts[#parts + 1] = string.format("%d%%", math.floor(cur.humidity + 0.5))
  end
  local symbol = w.opts.show_icon ~= false and icons.pick(custom, cur.key, CONDITIONS[cur.key] or "cloud") or nil
  if not symbol and #parts == 0 then parts[1] = weather.formatTemp(cur.temp_c, st.units) end
  return symbol, table.concat(parts, " ")
end

return {
  defaults = {
    show_icon = true,
    tooltip = "Weather forecast",
    show_temp = true,
    show_condition = false,
    show_feels_like = false,
    show_humidity = false,
    show_location = false,
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(weather, function(_, st)
      w.data.lbl:set(presentation(w, st))
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleWeather(w.bar.output)
    end,
    right_click = function()
      weather.refresh(true)
      hypr.notify("Weather: refreshing...")
    end,
    middle_click = function()
      local st = weather.get()
      if not st.ready or not st.current then
        hypr.notify(st.error and ("Weather error: " .. st.error) or "Weather: loading...")
        return
      end
      local c = st.current
      local loc = st.location or "Weather"
      local dir = weather.windCompass(c.wind_dir)
      local wind = weather.formatWind(c.wind_kmh, st.units) .. (dir ~= "" and (" " .. dir) or "")
      hypr.notify(string.format(
        "%s: %s (feels %s) | %s | Hum %d%% | Wind %s",
        loc,
        weather.formatTemp(c.temp_c, st.units),
        weather.formatTemp(c.feels_c, st.units),
        c.label or "",
        math.floor((c.humidity or 0) + 0.5),
        wind
      ))
    end,
  },
}
