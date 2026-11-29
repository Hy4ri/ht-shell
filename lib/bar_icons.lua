-- Stock bar pictograms. Use SVG data so neither an icon theme nor a patched
-- font is required. A string passed to Widget:icon() remains literal text.
local M = {}
local function add(name, path)
  M[name] = { path = path }
end

add("apps", "M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z")
add("sliders", "M4 6h16M4 12h16M4 18h16M9 4v4M15 10v4M10 16v4")
add("settings", "M12 8.5a3.5 3.5 0 1 1 0 7 3.5 3.5 0 0 1 0-7zM19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.01a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51h.01a1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.01a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z")
add("window", "M3 5h18v14H3zM3 9h18")
add("clock", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0zM12 7v5l3 2")
add("clipboard", "M9 5H5v16h14V5h-4M9 3h6v4H9zM8 12h8m-8 4h6")
add("smile", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0zM8 14a4 4 0 0 0 8 0M9 9h.1m5.9 0h.1")
add("picture", "M3 4h18v16H3zM3 17l5-5 4 4 3-3 6 6m-6-11h.1")
add("lock", "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4m-4 4v2")
add("power", "M12 2v10M18.4 6.6a9 9 0 1 1-12.77.04")
add("reboot", "M21 12a9 9 0 1 1-3-6.7L21 8M21 3v5h-5")
add("logout", "M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9")
add("hibernate", "M12 3v18M4.5 7.5l15 9M19.5 7.5l-15 9")
add("bell", "M10 20a2 2 0 0 0 4 0M4 17h16l-2-4V9a6 6 0 0 0-12 0v4z")
add("bell_off", "M10 20a2 2 0 0 0 4 0m-9-4-1 1h13m3 0-2-4V9a6 6 0 0 0-9-5M3 3l18 18")
add("bluetooth", "M7 7l10 10-5 4V3l5 4L7 17")
add("bluetooth_off", "M12 8V3l5 4-3 3m-2 4v7l4-3m-7-3-2 2M3 3l18 18")
add("bluetooth_connected", M.bluetooth.path .. "M3 12h1m16 0h1")
add("wifi", "M3 8a15 15 0 0 1 18 0M6 12a10 10 0 0 1 12 0m-9 4a5 5 0 0 1 6 0m-3 4h.1")
add("wifi_off", "M9 5a15 15 0 0 1 12 3m-5 3 2 1M3 8l2-1m1 5 2-1m1 5a5 5 0 0 1 5 0m-2 4h.1M3 3l18 18")
add("ethernet", "M4 5h16v13h-5v3H9v-3H4zM8 8v3m4-3v3m4-3v3")
add("vpn", "M12 3l8 3v6c0 4-3 7-8 9-5-2-8-5-8-9V6zM9 12l2 2 4-4")
add("monitor", "M3 4h18v13H3zM12 17v4m-4 0h8")
add("awake", M.monitor.path .. "M10 13l2-6 2 6")
add("moon", "M20 15A8.5 8.5 0 0 1 9 4a8.5 8.5 0 1 0 11 11z")
add("moon_off", "M9 4a8.5 8.5 0 0 0 11 11m-3 5A8.5 8.5 0 0 1 4 8M3 3l18 18")
add("sun", "M12 8a4 4 0 1 1 0 8 4 4 0 0 1 0-8zM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1")
add("brightness_low", "M12 9a3 3 0 1 1 0 6 3 3 0 0 1 0-6zM12 4v1m0 14v1M4 12h1m14 0h1")
add("brightness_mid", "M12 8.5a3.5 3.5 0 1 1 0 7 3.5 3.5 0 0 1 0-7zM12 3v2m0 14v2M3 12h2m14 0h2M5.6 5.6l1.1 1.1m10.6 10.6 1.1 1.1M5.6 18.4l1.1-1.1m10.6-10.6 1.1-1.1")
add("brightness_high", M.sun.path)
add("cloud", "M6 17a4 4 0 1 1 1-8 5 5 0 0 1 10 1 3.5 3.5 0 1 1 1 7z")
add("partly_cloudy", M.cloud.path .. "M5 3v2M2 5l1 1m7-3-1 2")
add("fog", "M4 8h16M2 12h16m-12 4h16")
local rainCloud = "M6 14a3.5 3.5 0 1 1 1-7 5 5 0 0 1 10 1 3 3 0 1 1 1 6z"
add("rain", rainCloud .. "M7 17l-1 3m6-3-1 3m6-3-1 3")
add("drizzle", rainCloud .. "M8 18h.1m4 2h.1m4-2h.1")
add("snow", rainCloud .. "M12 16v6m-3-1 6-4m-6 0 6 4")
add("storm", "M8 15H6a4 4 0 1 1 1-8 5 5 0 0 1 10 1 3.5 3.5 0 1 1 1 7h-2m-3-3-3 5h4l-3 5")
add("prayer", "M3 21h18M5 21v-8h3v-2c0-3 4-4 4-7 0 3 4 4 4 7v2h3v8m-9 0v-3a2 2 0 0 1 4 0v3M3 10V6m18 4V6")
add("warning", "M12 3l10 17H2zM12 9v4m0 3h.1")
add("battery", "M3 7h16v10H3zM22 10v4")
add("battery_low", M.battery.path .. "M6 10v4")
add("battery_mid", M.battery.path .. "M6 10v4m3-4v4")
add("battery_high", M.battery.path .. "M6 10v4m3-4v4m3-4v4m3-4v4")
add("battery_charging", M.battery.path .. "M11 9l-2 3h4l-2 3")
add("mouse", "M6 9a6 6 0 0 1 12 0v6a6 6 0 0 1-12 0zM12 6v4")
add("keyboard", "M3 6h18v12H3zM6 10h.1m3.9 0h.1m3.9 0h.1m3.9 0h.1M7 14h10")
add("gamepad", "M7 8h10c2 0 3 2 4 5s1 6-2 5l-4-3H9l-4 3c-3 1-3-2-2-5s2-5 4-5zm0 4h4m-2-2v4m7-2h.1m2 1h.1")
add("headphones", "M3 14v-2a9 9 0 0 1 18 0v2M3 13h4v6H5a2 2 0 0 1-2-2zm18 0h-4v6h2a2 2 0 0 0 2-2z")
add("phone", "M7 3h10v18H7zM11 17h2")
add("tablet", "M5 3h14v18H5zM11 17h2")
add("pen", "M5 15 16 4l4 4L9 19l-5 1zM14 6l4 4")
add("watch", "M8 6l1-3h6l1 3m-8 12 1 3h6l1-3M6 6h12v12H6zm6 3v3l2 1")
add("camera", "M3 7h5l2-3h4l2 3h5v13H3zm13 6a4 4 0 1 1-8 0 4 4 0 0 1 8 0z")
add("volume_zero", "M3 9h4l5-4v14l-5-4H3z")
add("volume_low", M.volume_zero.path .. "M15 9a4 4 0 0 1 0 6")
add("volume_high", M.volume_low.path .. "M18 6a8 8 0 0 1 0 12")
add("volume_off", M.volume_zero.path .. "M16 9l5 6m0-6-5 6")
add("music", "M10 17a3 2 0 1 1-6 0 3 2 0 0 1 6 0zm10-3a3 2 0 1 1-6 0 3 2 0 0 1 6 0zM10 17V6l10-3v11M10 10l10-3")
add("prev", "M6 5v14m12-14-9 7 9 7z")
add("next", "M18 5v14M6 5l9 7-9 7z")
add("play", "M8 5l12 7-12 7z")
add("pause", "M9 5v14m6-14v14")
add("terminal", "M3 5h18v14H3zM7 9l3 3-3 3m6 0h4")

function M.pick(overrides, key, name)
  return (overrides and overrides[key]) or assert(M[name], "unknown bar icon: " .. name)
end

-- Only accept hex palette values in generated markup. Cache bytes, not GUI
-- elements, which cannot be shared across parents or outputs.
local cache = setmetatable({}, { __mode = "k" })
function M.svg(icon, color, size)
  local hex = type(color) == "string" and color:match("^#?(%x+)$") or ""
  if #hex ~= 6 and #hex ~= 8 then return nil end
  local variants = cache[icon]
  if not variants then variants = {}; cache[icon] = variants end
  local key = hex .. ":" .. size
  if not variants[key] then
    local opacity = #hex == 8 and tonumber(hex:sub(7), 16) / 255 or 1
    variants[key] = ([=[<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24"><path d="%s" fill="none" stroke="#%s" stroke-opacity="%s" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>]=])
      :format(size, size, icon.path, hex:sub(1, 6), tostring(opacity):gsub(",", "."))
  end
  return variants[key]
end

return M
