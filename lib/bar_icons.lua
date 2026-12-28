-- Stock bar pictograms, Nerd Font presets, and icon resolution.
-- Stock pictograms use SVG data so neither an icon theme nor a patched font is
-- required. Icon specs passed as strings may be:
--   "svg:<name>"          built-in vector icon by name
--   "/path/to/icon.svg"   custom SVG or image file (also "~/..." or "file:...")
--   "<glyph or text>"     Nerd Font glyph, emoji, or literal text
local M = {}
local svgOrder = {}

local function labelOf(name)
  return (name:gsub("_", " "):gsub("^(%a)", string.upper))
end

local function add(name, path)
  M[name] = { path = path, name = name }
  svgOrder[#svgOrder + 1] = name
end

add("apps", "M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z")
add("sliders", "M4 6h16M4 12h16M4 18h16M9 4v4M15 10v4M10 16v4")
add("settings", "M12 8.5a3.5 3.5 0 1 1 0 7 3.5 3.5 0 0 1 0-7zM19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.01a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51h.01a1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.01a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z")
add("window", "M3 5h18v14H3zM3 9h18")
add("clock", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0zM12 7v5l3 2")
add("timer", "M9 2h6M12 2v4M15.5 3.5L18 1M20 14a8 8 0 1 1-16 0 8 8 0 0 1 16 0zM12 10v4l3 2")
add("hourglass", "M6 2h12M6 22h12M7 2v4l5 6 5-6V2M7 22v-4l5-6 5 6v4")
add("clipboard", "M9 5H5v16h14V5h-4M9 3h6v4H9zM8 12h8m-8 4h6")
add("smile", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0zM8 14a4 4 0 0 0 8 0M9 9h.1m5.9 0h.1")
add("picture", "M3 4h18v16H3zM3 17l5-5 4 4 3-3 6 6m-6-11h.1")
add("lock", "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4m-4 4v2")
add("power", "M12 2v10M18.4 6.6a9 9 0 1 1-12.77.04")
add("refresh", "M20 9a8 8 0 0 0-14-3L3 9m0-5v5h5m-4 6a8 8 0 0 0 14 3l3-3m-5 0h5v5")
add("reboot", "M21 12a9 9 0 1 1-3-6.7L21 8M21 3v5h-5")
add("logout", "M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9")
add("hibernate", "M12 3v18M4.5 7.5l15 9M19.5 7.5l-15 9")
add("bell", "M10 20a2 2 0 0 0 4 0M4 17h16l-2-4V9a6 6 0 0 0-12 0v4z")
add("github", "M9 19c-4.3 1.4-4.3-2.5-6-3m12 6v-4a3.5 3.5 0 0 0-1-2.7c3.3-.4 6.8-1.6 6.8-7.5A5.9 5.9 0 0 0 19.2 4a5.4 5.4 0 0 0-.1-4S17.8-.4 15 1.5a13.4 13.4 0 0 0-7 0C5.2-.4 3.9 0 3.9 0a5.4 5.4 0 0 0-.1 4 5.9 5.9 0 0 0-1.6 4.2c0 5.9 3.5 7.1 6.8 7.5A3.5 3.5 0 0 0 8 18.4V22")
add("git_pull_request", "M9 6a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM9 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM21 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM6 9v6m12 0v-4a5 5 0 0 0-5-5h-1m2-2-2 2 2 2")
add("git_issue", "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0zM12 8v4m0 4h.1")
add("tag", "M3 4h8l10 10-7 7L4 11zm4 4h.1")
add("check", "M4 12l5 5L20 6")
add("mark_read", "M2 12l5 5L18 6m-7 11L22 6")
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
add("droplet", "M12 3s6 6.8 6 11a6 6 0 1 1-12 0c0-4.2 6-11 6-11z")
add("wind", "M3 8h11a3 3 0 1 0-3-3M3 12h15a3 3 0 1 1-3 3M3 16h8a2.5 2.5 0 1 1-2.5 2.5")
add("sunrise", "M12 3v4m-7 9h14M6.3 10.3l1.4 1.4m10-1.4-1.4 1.4M8 16a4 4 0 0 1 8 0M9 6l3-3 3 3M3 20h18")
add("sunset", "M12 3v4m-7 9h14M6.3 10.3l1.4 1.4m10-1.4-1.4 1.4M8 16a4 4 0 0 1 8 0M9 5l3 3 3-3M3 20h18")
add("gauge", "M12 14l4-4M5.6 17a8 8 0 1 1 12.8 0")
add("prayer", "M3 21h18M5 21v-8h3v-2c0-3 4-4 4-7 0 3 4 4 4 7v2h3v8m-9 0v-3a2 2 0 0 1 4 0v3M3 10V6m18 4V6")
add("warning", "M12 3l10 17H2zM12 9v4m0 3h.1")
add("battery", "M3 7h16v10H3zM22 10v4")
add("battery_low", M.battery.path .. "M6 10v4")
add("battery_mid", M.battery.path .. "M6 10v4m3-4v4")
add("battery_high", M.battery.path .. "M6 10v4m3-4v4m3-4v4m3-4v4")
add("battery_charging", M.battery.path .. "M11 9l-2 3h4l-2 3")

-- Single-path lettering keeps the readout independent of SVG font support.
local batteryGlyphs = {
  ["0"] = "m2.5 0q2.5 0 2.5 3v5q0 3-2.5 3t-2.5-3v-5q0-3 2.5-3z",
  ["1"] = "m.75 2l1.75-2v11m-1.75 0h3.5",
  ["2"] = "m0 1.5q.5-1.5 2.5-1.5t2.5 2.5q0 1.5-1.5 3l-3.5 4v1.5h5",
  ["3"] = "m0 .5q1-.5 2.5-.5 2.5 0 2.5 2.75t-2.5 2.75h-1m1 0q2.5 0 2.5 2.75t-2.5 2.75q-1.5 0-2.5-.5",
  ["4"] = "m4 11v-11l-4 7h5",
  ["5"] = "m5 0h-5v5h2.5q2.5 0 2.5 3t-2.5 3q-1.5 0-2.5-.5",
  ["6"] = "m4.5 .5q-4.5-1.5-4.5 4.5v3q0 3 2.5 3t2.5-3-2.5-3q-2.5 0-2.5 2",
  ["7"] = "m0 0h5l-3.5 11",
  ["8"] = "m2.5 5.5q-2.5 0-2.5-2.75t2.5-2.75 2.5 2.75-2.5 2.75-2.5 2.75 2.5 2.75 2.5-2.75-2.5-2.75z",
  ["9"] = "m.5 10.5q4.5 1.5 4.5-4.5v-3q0-3-2.5-3t-2.5 3 2.5 3q2.5 0 2.5-2",
}
local batteryReadouts = { {}, {} }
function M.batteryReadout(pct, charging)
  local variants = batteryReadouts[charging and 2 or 1]
  if variants[pct] then return variants[pct] end
  -- Let the silhouette imply percent. Keep the same width even at 100 or
  -- while charging, when the digits share the body with a small bolt.
  local value = string.format("%d", pct)
  local path = {
    "M5 3.5h22a3.5 3.5 0 0 1 3.5 3.5v10a3.5 3.5 0 0 1-3.5 3.5H5a3.5 3.5 0 0 1-3.5-3.5V7A3.5 3.5 0 0 1 5 3.5z",
    "M30.5 9.5h1.25q1.25 0 1.25 1.25v2.5q0 1.25-1.25 1.25H30.5",
  }
  if charging then path[#path + 1] = "M27 8.5l-2.5 4h3.5l-2.5 3" end
  local advance = 7
  local x = (charging and 13 or 16) - ((#value - 1) * advance + 5) / 2
  for char in value:gmatch(".") do
    path[#path + 1] = ("M%.2f 6.5%s"):format(x, batteryGlyphs[char]):gsub(",", ".")
    x = x + advance
  end
  local icon = { path = table.concat(path), view_width = 34, stroke_width = 1.75 }
  variants[pct] = icon
  return icon
end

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

-- Extra general-purpose vector icons for the settings icon picker.
add("home", "M3 11l9-8 9 8M5 10v10h14V10M10 20v-6h4v6")
add("star", "M12 3l2.9 5.9 6.5.9-4.7 4.6 1.1 6.5L12 17.8 6.2 21l1.1-6.5L2.6 9.8l6.5-.9z")
add("heart", "M12 20.5S4 15.2 4 9.5A4.5 4.5 0 0 1 12 6.6a4.5 4.5 0 0 1 8 2.9c0 5.7-8 11-8 11z")
add("folder", "M3 6h6l2 2h10v11H3z")
add("globe", "M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18zM3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18")
add("cpu", "M7 7h10v10H7zM9 3v4m6-4v4M9 17v4m6-4v4M3 9h4m-4 6h4m10-6h4m-4 6h4")
add("memory", "M4 8h16v8H4zM7 8V5m5 3V5m5 3V5M7 16v3m5-3v3m5-3v3")
add("disk", "M4 6h16v12H4zM4 13h16M8 16h.1m3.9 0h.1")
add("flame", "M12 3c2 3 6 5.5 6 10a6 6 0 1 1-12 0c0-2.5 1.5-4.5 3-6 0 2 1 3 2 3 0-3 1-5 1-7z")
add("bolt", "M13 2L4 14h7l-1 8 9-12h-7z")
add("calendar", "M4 5h16v15H4zM8 3v4m8-4v4M4 10h16")
add("mail", "M3 6h18v12H3zM3 7l9 6 9-6")
add("chat", "M4 5h16v11H8l-4 4z")
add("search", "M11 5a6 6 0 1 1 0 12 6 6 0 0 1 0-12zM16 16l5 5")
add("code", "M8 7l-5 5 5 5M16 7l5 5-5 5M14 5l-4 14")
add("shield", "M12 3l8 3v6c0 4-3 7-8 9-5-2-8-5-8-9V6z")
add("rocket", "M12 3c4 2 6 6 6 10l-4 4-4-4c0-4 2-8 6-10zM6 15l-2 5 5-2M12 9h.1")
add("compass", "M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18zM16 8l-2.5 6.5L8 16l2.5-6.5z")
add("scales", "M12 3v17M8 20h8M4 7h16M4 7l-3 6h6L4 7zM20 7l-3 6h6l-3-6z")
add("palette", "M12 3a9 9 0 1 0 0 18h1.5a2.5 2.5 0 0 0 0-5H12a2 2 0 0 1 0-4h4a5 5 0 0 0 0-9h-4zM8 10h.1m3.9-3h.1M7.5 14h.1")
add("leaf", "M5 20C5 11 11 5 20 4c-1 9-7 15-15 16zM5 20l7-7")
add("coffee", "M4 8h12v7a4 4 0 0 1-4 4H8a4 4 0 0 1-4-4zM16 9h2a2 2 0 0 1 0 4h-2M7 4v2m5-2v2")
add("user", "M12 5a4 4 0 1 1 0 8 4 4 0 0 1 0-8zM5 20a7 7 0 0 1 14 0")
add("bookmark", "M6 4h12v17l-6-4-6 4z")
add("layers", "M12 3l9 5-9 5-9-5zM3 13l9 5 9-5M3 17l9 5 9-5")
add("mic", "M12 4a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V7a3 3 0 0 1 3-3zM6 12a6 6 0 0 0 12 0M12 18v3")
add("mic_off", "M12 4a3 3 0 0 1 3 3v5M9 9v3a3 3 0 0 0 5.1 2.1M6 12a6 6 0 0 0 10.5 4M12 18v3M3 3l18 18")
add("line", "M5 19L19 5")
add("square", "M4 4h16v16H4z")
add("circle", "M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16z")
add("undo", "M9 14L4 9l5-5M4 9h10.5a5.5 5.5 0 0 1 0 11H11")
add("trash", "M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14M10 11v5M14 11v5")
add("save", "M5 4h11l3 3v13H5zM8 4v5h7V4M8 20v-6h8v6")
add("copy", "M9 9h11v11H9zM5 15H4V4h11v1")
add("crop", "M6 2v14a2 2 0 0 0 2 2h14M18 22V8a2 2 0 0 0-2-2H2")
add("close", "M6 6l12 12M18 6L6 18")
add("plus", "M12 5v14M5 12h14")
add("arrow_up", "M12 20V4m-6 6 6-6 6 6")
add("arrow_down", "M12 4v16m-6-6 6 6 6-6")
add("chevron_left", "M15 5l-7 7 7 7")
add("chevron_right", "M9 5l7 7-7 7")

-- Curated Nerd Font v3 icon presets (Material Design, Font Awesome, Linux).
local NERD_SPECS = {
  { "nixos", "NixOS", 0xf313, "linux distro os launcher" },
  { "arch", "Arch Linux", 0xf08c7, "linux distro os launcher" },
  { "linux", "Linux", 0xf17c, "tux os launcher" },
  { "apps", "Apps grid", 0xf003b, "launcher menu" },
  { "rocket", "Rocket", 0xf14de, "launcher launch" },
  { "terminal", "Terminal", 0xf018d, "shell console events" },
  { "code", "Code", 0xf0a1e, "dev editor" },
  { "window", "Window", 0xf05af, "title app" },
  { "home", "Home", 0xf02dc, "house" },
  { "folder", "Folder", 0xf024b, "files directory" },
  { "search", "Search", 0xf0349, "find launcher" },
  { "sliders", "Control center", 0xf0493, "settings sliders tune" },
  { "settings", "Settings gear", 0xf08bb, "cog config" },
  { "lock", "Lock", 0xf033e, "security screen" },
  { "power", "Power", 0xf0425, "shutdown off" },
  { "reboot", "Reboot", 0xf0709, "restart refresh" },
  { "logout", "Log out", 0xf0343, "exit session" },
  { "sleep", "Sleep", 0xf04b2, "suspend zzz" },
  { "hibernate", "Hibernate", 0xf0904, "snowflake" },
  { "shield", "Shield", 0xf0498, "security vpn" },
  { "cpu", "CPU", 0xf0ee0, "chip processor" },
  { "memory", "Memory", 0xf035b, "ram" },
  { "disk", "Disk", 0xf02ca, "storage drive" },
  { "monitor", "Monitor", 0xf0379, "display screen idle" },
  { "awake", "Coffee / Awake", 0xf0176, "idle caffeine" },
  { "volume_high", "Volume high", 0xf057e, "audio speaker sound" },
  { "volume_mid", "Volume medium", 0xf0580, "audio speaker sound" },
  { "volume_low", "Volume low", 0xf057f, "audio speaker sound" },
  { "volume_off", "Volume muted", 0xf075f, "audio mute silent" },
  { "mic", "Microphone", 0xf036c, "audio input" },
  { "mic_off", "Mic muted", 0xf036d, "audio input mute" },
  { "headphones", "Headphones", 0xf02cb, "audio headset" },
  { "music", "Music", 0xf075a, "media note song" },
  { "play", "Play", 0xf040a, "media" },
  { "pause", "Pause", 0xf03e4, "media" },
  { "prev", "Previous", 0xf04ae, "media back" },
  { "next", "Next", 0xf04ad, "media forward" },
  { "wifi", "Wi-Fi", 0xf05a9, "network wireless" },
  { "wifi_off", "Wi-Fi off", 0xf05aa, "network offline" },
  { "ethernet", "Ethernet", 0xf0200, "network wired lan" },
  { "vpn", "VPN", 0xf099d, "network tunnel" },
  { "globe", "Globe", 0xf059f, "network web internet" },
  { "bluetooth", "Bluetooth", 0xf00af, "wireless bt" },
  { "bluetooth_connected", "Bluetooth connected", 0xf00b1, "wireless bt" },
  { "bluetooth_off", "Bluetooth off", 0xf00b2, "wireless bt" },
  { "battery_full", "Battery full", 0xf0079, "power charge" },
  { "battery_high", "Battery high", 0xf0081, "power charge" },
  { "battery_mid", "Battery mid", 0xf007e, "power charge" },
  { "battery_low", "Battery low", 0xf007b, "power charge" },
  { "battery_charging", "Battery charging", 0xf0084, "power bolt" },
  { "bolt", "Lightning", 0xf140b, "power fast flash" },
  { "sun", "Sun / Brightness high", 0xf0599, "weather light day" },
  { "brightness_mid", "Brightness mid", 0xf00df, "display light" },
  { "brightness_low", "Brightness low", 0xf00de, "display light" },
  { "moon", "Moon / Night light", 0xf0594, "night dark weather" },
  { "cloud", "Cloud", 0xf0590, "weather overcast" },
  { "partly_cloudy", "Partly cloudy", 0xf0595, "weather" },
  { "rain", "Rain", 0xf0597, "weather shower" },
  { "snow", "Snow", 0xf0598, "weather winter" },
  { "storm", "Storm", 0xf0593, "weather thunder" },
  { "fog", "Fog", 0xf0591, "weather mist" },
  { "clock", "Clock", 0xf0954, "time watch" },
  { "calendar", "Calendar", 0xf00ed, "date schedule" },
  { "prayer", "Mosque / Prayer", 0xf167a, "prayers islam" },
  { "bell", "Bell / Notifications", 0xf009a, "alert dnd" },
  { "bell_off", "Bell off / DND", 0xf009b, "alert silent" },
  { "clipboard", "Clipboard", 0xf014c, "copy paste history" },
  { "smile", "Emoji / Smile", 0xf0785, "face happy" },
  { "picture", "Wallpaper / Image", 0xf0e09, "photo gallery" },
  { "palette", "Palette / Theme", 0xf03d8, "color paint" },
  { "mail", "Mail", 0xf01ee, "inbox message" },
  { "chat", "Chat", 0xf0b79, "message comment" },
  { "star", "Star", 0xf04ce, "favorite" },
  { "heart", "Heart", 0xf02d1, "love" },
  { "flame", "Flame", 0xf0238, "fire hot" },
  { "leaf", "Leaf", 0xf032a, "nature eco" },
  { "keyboard", "Keyboard", 0xf030c, "input device" },
  { "mouse", "Mouse", 0xf037d, "input device" },
  { "gamepad", "Gamepad", 0xf0297, "controller gaming" },
  { "phone", "Phone", 0xf011c, "mobile device" },
  { "camera", "Camera", 0xf0100, "photo device" },
  { "warning", "Warning", 0xf0026, "alert error" },
}

local nerdListCache
function M.nerdList()
  if not nerdListCache then
    nerdListCache = {}
    for _, spec in ipairs(NERD_SPECS) do
      local glyph = utf8.char(spec[3])
      nerdListCache[#nerdListCache + 1] = {
        name = spec[1],
        label = spec[2],
        glyph = glyph,
        value = glyph,
        tags = spec[4] or "",
      }
    end
  end
  return nerdListCache
end

local svgListCache
function M.svgList()
  if not svgListCache then
    svgListCache = {}
    local names = {}
    for _, name in ipairs(svgOrder) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      svgListCache[#svgListCache + 1] = {
        name = name,
        label = labelOf(name),
        value = "svg:" .. name,
        icon = M[name],
      }
    end
  end
  return svgListCache
end

local function expandPath(path)
  if path:sub(1, 2) == "~/" then
    local home = os.getenv("HOME")
    if home and home ~= "" then return home .. path:sub(2) end
  end
  return path
end

local function isFileSpec(s)
  if s:sub(1, 5) == "file:" then return true end
  if s:sub(1, 1) == "/" or s:sub(1, 2) == "~/" then return true end
  return s:lower():match("%.svg$") ~= nil
end

-- Resolve a saved icon string or icon table into:
--   { path = "..." }               built-in vector icon
--   { file = "...", is_svg = bool } custom SVG/image file
--   { image = { desc or path } }    native app image (no recoloring)
--   string                         Nerd Font glyph, emoji, or literal text
function M.resolve(spec, fallback)
  if spec == nil or spec == "" then return fallback end
  if type(spec) == "table" then return spec end
  if type(spec) ~= "string" then return fallback end
  local svgName = spec:match("^svg:([%w_]+)$")
  if svgName then
    local icon = M[svgName]
    if type(icon) == "table" and icon.path then return icon end
    return fallback or spec
  end
  if isFileSpec(spec) then
    local raw = spec:sub(1, 5) == "file:" and spec:sub(6) or spec
    local path = expandPath(raw)
    if path ~= "" then
      return { file = path, is_svg = path:lower():sub(-4) == ".svg" }
    end
    return fallback
  end
  return spec
end

function M.pick(overrides, key, name)
  local fallback = assert(M[name], "unknown bar icon: " .. name)
  local custom = overrides and overrides[key]
  if custom ~= nil and custom ~= "" then
    return M.resolve(custom, fallback)
  end
  return fallback
end

-- Only accept hex palette values in generated markup. Cache bytes, not GUI
-- elements, which cannot be shared across parents or outputs.
local cache = setmetatable({}, { __mode = "k" })
function M.svgWidth(icon, height)
  return math.floor((icon.view_width or 24) * height / 24 + 0.5)
end

function M.svg(icon, color, size)
  if type(icon) ~= "table" or not icon.path then return nil end
  local hex = type(color) == "string" and color:match("^#?(%x+)$") or ""
  if #hex ~= 6 and #hex ~= 8 then return nil end
  local variants = cache[icon]
  if not variants then variants = {}; cache[icon] = variants end
  local key = hex .. ":" .. size
  if not variants[key] then
    local opacity = #hex == 8 and tonumber(hex:sub(7), 16) / 255 or 1
    variants[key] = ([=[<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d 24" preserveAspectRatio="none"><path d="%s" fill="none" stroke="#%s" stroke-opacity="%s" stroke-width="%s" stroke-linecap="round" stroke-linejoin="round"/></svg>]=])
      :format(M.svgWidth(icon, size), size, icon.view_width or 24, icon.path,
        hex:sub(1, 6), tostring(opacity):gsub(",", "."),
        (tostring(icon.stroke_width or 2):gsub(",", ".")))
  end
  return variants[key]
end

local SVG_FILE_LIMIT = 256 * 1024
local fileCache = {}

-- Encode the source as an isolated image so its XML, styles, and IDs stay intact.
local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function digit(n) return alphabet:sub(n + 1, n + 1) end
local function encodeTriple(s)
  local a, b, c = s:byte(1, 3)
  return digit(a >> 2)
    .. digit(((a & 3) << 4) | ((b or 0) >> 4))
    .. (b and digit(((b & 15) << 2) | ((c or 0) >> 6)) or "=")
    .. (c and digit(c & 63) or "=")
end

-- Use the rendered SVG's alpha as a mask, not its paint values. This keeps
-- holes, outlines, and opacity without editing the file.
function M.svgFile(path, color)
  if type(path) ~= "string" or path == "" then return nil end
  local hex = type(color) == "string" and color:match("^#?(%x+)$") or ""
  if #hex ~= 6 and #hex ~= 8 then return nil end
  local source = fileCache[path]
  if not source then
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read(SVG_FILE_LIMIT + 1)
    f:close()
    if not data or #data > SVG_FILE_LIMIT or not data:find("<svg", 1, true) then return nil end
    local tail = #data % 3
    local encoded = data:sub(1, #data - tail):gsub("...", encodeTriple)
    if tail > 0 then encoded = encoded .. encodeTriple(data:sub(-tail)) end
    source = { encoded = encoded, variants = {} }
    fileCache[path] = source
  end
  if not source.variants[hex] then
    local opacity = #hex == 8 and tonumber(hex:sub(7), 16) / 255 or 1
    source.variants[hex] = ([=[<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
<defs><filter id="tint" x="0" y="0" width="100%%" height="100%%" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB">
<feFlood flood-color="#%s" flood-opacity="%s"/><feComposite in2="SourceAlpha" operator="in"/>
</filter></defs><image width="24" height="24" filter="url(#tint)" href="data:image/svg+xml;base64,%s"/>
</svg>]=]):format(hex:sub(1, 6), tostring(opacity):gsub(",", "."), source.encoded)
  end
  return source.variants[hex]
end

return M
