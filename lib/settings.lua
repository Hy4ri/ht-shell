-- The settings window edits typed overrides, never the user's executable Lua.
local util = require("lib.util")
local ClockFormat = require("lib.clock_format")
local Font = require("lib.font")
local barIcons = require("lib.bar_icons")
local Rotation = require("lib.wallpaper_rotation")
local IdleSchedule = require("lib.idle_schedule")
local Shortcuts = require("plugins.control_center.shortcuts")
local Palette = require("lib.palette")
local ScreenPosition = require("lib.screen_position")
local OverlayOutputs = require("lib.overlay_outputs")
local WidgetSpec = require("lib.widget_spec")
local M = {}
local sections = { "start", "center", "end" }
local widgets = {
  {"battery", "Battery"}, {"bluetooth", "Bluetooth"}, {"brightness", "Brightness"}, {"clipboard", "Clipboard"},
  {"clock", "Clock"}, {"control_center", "Control center"}, {"emoji", "Emoji"}, {"events", "Events"},
  {"github", "GitHub notifications"}, {"idle", "Idle"},
  {"launcher", "App launcher"}, {"lock", "Lock screen"}, {"media", "Media"},
  {"network", "Network"}, {"nightlight", "Night light"}, {"notifications", "Notifications"},
  {"power", "Power menu"}, {"power_profiles", "Power profiles"}, {"prayers", "Prayer times"}, {"screenshot", "Screenshot"}, {"timer", "Timer"}, {"title", "Window title"}, {"tray", "System tray"},
  {"volume", "Volume"}, {"wallpaper", "Wallpaper"}, {"weather", "Weather"},
  {"workspaces", "Workspaces"},
}

local widgetPanels = {
  battery = {"toggleBattery", "Battery status"}, bluetooth = {"toggleBluetooth", "Bluetooth controls"},
  brightness = {"toggleBrightness", "Brightness controls"},
  clipboard = {"toggleClipboard", "Clipboard history"}, control_center = {"toggleControlCenter", "Control center"}, emoji = {"toggleEmoji", "Emoji picker"},
  idle = {"toggleIdle", "Idle controls"}, media = {"toggleMedia", "Media controls"},
  network = {"toggleNetwork", "Network controls"}, nightlight = {"toggleNightLight", "Live night light"},
  notifications = {"toggleNotifications", "Notification center"}, power = {"togglePower", "Power menu"}, prayers = {"togglePrayers", "Prayer schedule"}, timer = {"toggleTimer", "Timer"},
  volume = {"toggleAudio", "Audio mixer"}, wallpaper = {"togglePicker", "Wallpaper picker"},
  weather = {"toggleWeather", "Weather forecast"},
}

local function label(key)
  local name = key:gsub("_", " "):gsub("(%a)", string.upper, 1)
  return name:gsub(" ms$", " (ms)")
end

-- Controls: boolean, list, text, color, date format, time, numeric range, or an
-- explicit set of choices. A '?' field may be cleared to use the service default.
local function field(key, rule, title)
  return {key, rule, title or label(key:match("[^.]+$"))}
end
local function number(min, max, kind)
  return {min = min, max = max, decimal = kind == "decimal" or kind == "decimal?",
    optional = kind and kind:sub(-1) == "?"}
end
local function typedChoices(kind, ...) return {choices = {...}, special = kind} end
local function choices(...) return typedChoices("text", ...) end
local inherit = typedChoices("boolean?", {"", "Inherit shell clock"}, {"false", "12-hour"}, {"true", "24-hour"})
local align = typedChoices("text?", "left", "center", "right")
local screenPosition = choices(table.unpack(ScreenPosition.CHOICES))
local inheritHidden = typedChoices("boolean?", {"", "Inherit hide when full"}, {"false", "Off"}, {"true", "On"})

local shell = {
  {"General", "", {
    field("font.family", "text?", "Font family (blank = default)"),
    field("font.weight", typedChoices("number?", table.unpack(Font.weightChoices)), "Font weight"),
    field("format_24h", typedChoices("boolean", {"false", "12-hour"}, {"true", "24-hour"}), "Clock format"),
    field("rounding", number(0, 128), "Corner radius (px)"),
  }, "Pick a system font from the list or type any Pango font description. Blank uses the toolkit default."},
  {"Wallpaper", "wallpaper", {
    field("enabled", "boolean"), field("dir", "text", "Image folder"), field("path", "text?", "Default image path"),
    field("rotation_seconds", number(0, Rotation.MAX_SECONDS), "Random rotation (seconds, 0 = off)"),
    field("fit", choices("cover", "contain", "stretch", "tile")), field("background", "color", "Fallback color"),
    field("persist", "boolean", "Remember picked images"), field("namespace", "name"),
  }, "Rotation picks from the image folder without changing your saved picks.", "togglePicker", "Wallpaper picker"},
  {"Weather", "weather", {
    field("location", "text?", "City (blank = auto)"), field("lat", number(-90, 90, "decimal?"), "Latitude"),
    field("lon", number(-180, 180, "decimal?"), "Longitude"),
    field("units", choices({"metric", "Celsius (°C)"}, {"imperial", "Fahrenheit (°F)"}), "Temperature units"),
    field("interval_ms", number(1000, 86400000), "Refresh interval (ms)"), field("format_24h", inherit, "Clock format"),
  }, "Set both coordinates to use them. Otherwise, location is resolved by city or IP."},
  {"Prayer times", "prayers", {
    field("city", "text"), field("country", "text"), field("method", number(0, 99, "integer?"), "Aladhan method"),
    field("school", typedChoices("number?", {"", "Service default"}, {"0", "Standard"}, {"1", "Hanafi"}), "Asr school"),
    field("format_24h", inherit, "Clock format"),
  }},
  {"Night light", "nightlight", {
    field("enabled", "boolean", "Enabled at startup"), field("auto", "boolean", "Automatic at startup"),
    field("auto_source", choices({"sun", "Sunrise and sunset"}, {"custom", "Custom schedule"}), "Schedule source"),
    field("temp", number(1500, 6500), "Temperature (K)"), field("gamma", number(50, 100), "Brightness (%)"),
    field("day_temp", number(1500, 6500), "Day temperature (K)"), field("night_temp", number(1500, 6500), "Night temperature (K)"),
    field("transition_min", number(15, 180), "Transition (minutes)"), field("schedule_start", "time", "Start time (HH:MM)"),
    field("schedule_stop", "time", "Stop time (HH:MM)"), field("step", number(1, 5000), "Temperature step"),
    field("gamma_step", number(1, 50), "Brightness step"), field("persist", "boolean", "Remember live changes"),
    field("format_24h", inherit, "Clock format"),
  }, "Remembered live settings override startup defaults while enabled.", "toggleNightLight", "Live night light"},
  {"Audio", "audio", {
    field("step", number(1, 100), "Volume step (%)"), field("max_volume", number(1, 2, "decimal"), "Volume limit (1 = 100%)"),
    field("poll_ms", number(100, 60000), "Background refresh (ms)"),
    field("panel_poll_ms", number(100, 60000), "Mixer refresh (ms)"),
  }, nil, "toggleAudio", "Audio mixer"},
  {"Brightness", "brightness", {
    field("target", choices({"active", "Active monitor"}, {"synced", "Synced"}), "Apply to"),
    field("step", number(1, 100), "Brightness step (%)"),
    field("allow_zero", "boolean", "Allow zero brightness"),
    field("min_percent", number(0, 50), "Minimum backlight (%)"),
    field("ddc", "boolean", "External DDC/CI monitors"), field("keyboard", "boolean", "Keyboard backlight"),
    field("poll_ms", number(100, 60000), "Background refresh (ms)"),
    field("panel_poll_ms", number(100, 60000), "Panel refresh (ms)"),
  }, "Synced adjusts all controllable displays together.", "toggleBrightness", "Brightness panel"},
  {"Idle actions", "idle", {
    field("enabled", "boolean", "Automatic idle actions"),
    field("dim_percent", number(1, 90), "Dim to (%)"),
  }, "Seconds since last input. Avoid duplicate idle rules.", "toggleIdle", "Keep Awake controls"},
  {"Notifications", "notifications", {
    field("show_toasts", "boolean", "Show pop-ups"), field("toast_position", screenPosition, "Pop-up position"),
    field("toast_output", "monitor-target", "Monitor"),
    field("dnd_allow_critical", "boolean", "Allow critical in DND"),
    field("max_items", number(1, 1000), "History limit"), field("max_toasts", number(1, 20), "Visible pop-up limit"),
    field("toast_width", number(160, 960), "Pop-up width (px)"), field("default_timeout_ms", number(0, 600000)),
    field("critical_timeout_ms", number(0, 600000)),
  }, nil, "toggleNotifications", "Notification center"},
  {"Level OSD", "osd", {
    field("enabled", "boolean", "Show level OSD"),
    field("position", screenPosition, "Position"),
    field("output", "monitor-target", "Monitor"),
    field("timeout_ms", number(100, 10000), "Duration (ms)"),
  }, "Volume, mute, and brightness indicator."},
  {"Screenshot", "screenshot", {
    field("dir", "text?", "Save folder (blank = XDG Pictures)"),
    field("brush_size", number(1, 32), "Default brush size (px)"),
    field("color", choices("red", "yellow", "green", "blue", "white", "black"), "Default ink color"),
    field("filename_format", "date", "Filename template"),
  }, "Saved screenshots default to your XDG Pictures folder (~/Pictures)."},
  {"Clipboard", "clipboard", {field("max_items", number(1, 2000), "History limit"),
    field("max_bytes", number(1, 104857600), "Item limit (bytes)")}},
  {"Emoji", "emoji", {field("max_recents", number(1, 500), "Recent emoji limit"), field("notify_on_copy", "boolean")}},
  {"App launcher", "launcher", {field("terminal", "text?", "Terminal command"), field("show_hidden", "boolean"),
    field("notify_on_launch", "boolean")}},
  {"Power menu", "power", {
    field("confirm", "boolean", "Confirm destructive actions"),
    field("lock_before_sleep", "boolean", "Lock before sleep"),
  }, nil, "togglePower", "Power menu"},
  {"Lock screen", "lock", {
    field("format_24h", inherit, "Clock format"),
    field("clock_format", "clock-format?", "Time format"),
    field("show_date", "boolean", "Show date in default layout"),
    field("date_format", "date"),
    field("clock_size", number(10, 200)), field("date_size", number(8, 96)), field("placeholder", "text"),
    field("input_width", number(120, 900)), field("input_height", number(24, 100)),
  }, nil, "editLockScreen", "Edit lock screen"},
  {"Input & timing", "", {
    field("events.double_click_ms", number(50, 2000), "Double-click interval (ms)"),
    field("events.double_click_slop", number(0, 100), "Double-click drift (px)"),
    field("events.scroll_step", number(0.1, 150, "decimal"), "Scroll step"),
    field("events.scroll_reset_ms", number(1, 5000), "Scroll reset (ms)"),
    field("hypr.poll_ms", number(20, 5000), "Hyprland state interval (ms)"),
  }},
}
local bar = {
  field("bar.position", choices("top", "bottom", "left", "right"), "Position"),
  field("bar.size", number(1, 256), "Thickness (px)"), field("bar.exclusive", "boolean", "Reserve screen space"),
  field("bar.outputs", "list", "Monitors (blank = all; none = off)"),
  field("bar.layer", choices("background", "bottom", "top", "overlay")),
  field("bar.padding", number(0, 128), "Edge padding (px)"), field("bar.spacing", number(0, 128), "Widget spacing (px)"),
  field("bar.margin.top", number(0, 512), "Top margin (px)"),
  field("bar.margin.right", number(0, 512), "Right margin (px)"),
  field("bar.margin.bottom", number(0, 512), "Bottom margin (px)"),
  field("bar.margin.left", number(0, 512), "Left margin (px)"),
  field("bar.border_width", number(0, 32), "Border width (px)"),
  field("bar.background", "color?", "Bar background"), field("bar.border_color", "color?", "Bar border color"),
  field("bar.namespace", "name", "Layer namespace"),
}
local styleDefaults = {
  field("fg", "color_var", "Text color"), field("bg", "color_var", "Background"),
  field("hover", "color_var", "Hover color"), field("active", "color_var", "Pressed color"),
  field("selected", "color_var", "Selected color"),
}
local styleWidget = {
  field("fg", "color_var?", "Text color"), field("bg", "color_var?", "Background"),
  field("hover", "color_var?", "Hover color"), field("active", "color_var?", "Pressed color"),
  field("selected", "color_var?", "Selected color"),
}
local genericWidget = {
  field("padding", number(0, 128, "integer?"), "Padding (px)"), field("width", number(1, 4096, "integer?"), "Fixed length (px)"),
  field("align", align, "Alignment"), field("tooltip", "text?", "Tooltip"),
  field("outputs", "list", "Monitors (blank = all; none = off)"),
}
local clickEvents = {
  { "left_click", "Left click" },
  { "right_click", "Right click" },
  { "middle_click", "Middle click" },
}
local actionLabels = {
  toggle = "Toggle panel",
  play_pause = "Play / pause",
  next = "Next track",
  previous = "Previous track",
  prev = "Previous",
  stop = "Stop",
  cycle_player = "Cycle player",
  toggle_mute = "Toggle mute",
  toggle_mic_mute = "Toggle mic mute",
  volume_up = "Volume up",
  volume_down = "Volume down",
  toggle_dim = "Toggle dim",
  cycle_keyboard = "Cycle keyboard backlight",
  brightness_up = "Brightness up",
  brightness_down = "Brightness down",
  toggle_power = "Toggle power",
  toggle_dnd = "Toggle DND",
  dismiss_all = "Dismiss all",
  toggle_enabled = "Toggle on / off",
  toggle_inhibit = "Toggle inhibit",
  cycle = "Next wallpaper",
  random = "Random wallpaper",
  refresh = "Refresh",
  toggle_units = "Toggle °C / °F",
  copy_latest = "Copy latest",
  copy_last = "Copy last",
  rescan = "Rescan apps",
  lock = "Lock screen",
  capture = "Take screenshot",
  main = "Main view",
  wifi = "Wi-Fi view",
  bluetooth = "Bluetooth view",
  volume = "Audio view",
  brightness = "Brightness view",
  notifications = "Notifications view",
}
local parameterizedActions = {
  set = true,
}
local function clickActionRule(mod, widgetName)
  local list = { { "none", "None (disabled)" } }
  local plugin = mod and mod.plugin
  local actions = plugin and plugin.actions
  if type(actions) == "table" then
    local names = {}
    for k, v in pairs(actions) do
      if type(v) == "function" and not parameterizedActions[k] then names[#names + 1] = k end
    end
    table.sort(names, function(a, b)
      if a == "toggle" then return true end
      if b == "toggle" then return false end
      return a < b
    end)
    for _, name in ipairs(names) do
      local title = actionLabels[name] or label(name)
      if widgetName == "workspaces" then
        if name == "prev" then title = "Previous workspace"
        elseif name == "next" then title = "Next workspace" end
      end
      list[#list + 1] = { "action:" .. name, title }
    end
  end
  return { choices = list, special = "text?", allowCustom = true }
end
-- Blank text overrides use the built-in vector icon. Keep these preference
-- keys stable so settings saved before the bar refresh still apply.
local widgetIconKeys = {
  battery = "laptop charging mouse keyboard gaming_input headphones headset speakers phone tablet pen touchpad ups wearable remote_control camera bluetooth_generic device",
  bluetooth = "on off connected scanning unavailable",
  idle = "idle manual inhibited",
  media = "music prev play pause next playing paused stopped",
  network = "ethernet wifi vpn connecting offline",
  nightlight = "off on auto_day blocked unavailable",
  brightness = "low mid high unavailable",
  volume = "zero low mid high muted mic_muted unavailable",
  weather = "clear_day clear_night partly_cloudy overcast fog drizzle rain freezing_rain snow showers thunderstorm loading error",
}
local widgetRules = {
  launcher = {label = "icon?"},
  emoji = {label = "icon?"},
  clipboard = {label = "icon?"},
  lock = {label = "icon?"},
  screenshot = {label = "icon?"},
  power = {label = "icon?"},
  wallpaper = {label = "icon?"},
  control_center = {label = "icon?"},
  notifications = {label = "icon?", dnd_label = "icon?"},
  clock = {icon = "icon?", format = "clock-format?", interval = number(100, 86400000)},
  title = {icon = "icon?"},
  workspaces = {active_extra_padding = number(0, 64)},
  prayers = {icon = "icon?", loading_text = "text?", error_text = "text?"},
  events = {icon = "icon?"},
  battery = {
    full_threshold = number(1, 100), low_threshold = number(0, 100), critical_threshold = number(0, 100),
    hide_laptop_when_full = inheritHidden,
    hide_devices_when_full = inheritHidden,
  },
  media = {scroll_action = choices("none", "track", "volume"), volume_step = number(0.01, 1, "decimal")},
  brightness = {step = number(1, 100), dim_percent = number(1, 90)},
}
local widgetOptionTitles = {
  show_signal = "Show Wi-Fi signal strength",
  show_speed = "Show download and upload speeds",
}
local placement = choices({"hidden", "Hidden"}, {"start", "Start"}, {"center", "Center"}, {"end", "End"})

local function get(root, path)
  for part in path:gmatch("[^.]+") do
    if type(root) ~= "table" then return nil end
    root = root[part]
  end
  return root
end

local function set(root, path, value)
  local head, tail = path:match("^([^.]+)%.(.+)$")
  if tail then
    local sub = type(root[head]) == "table" and util.merge(root[head]) or {}
    root[head] = sub
    set(sub, tail, value)
  else
    root[path] = value
  end
end

local function validText(raw)
  return #raw <= 1024 and utf8.len(raw) and not raw:find("%c")
end

local function parse(rule, raw)
  if rule == "idle-triggers" then
    local draft, err = IdleSchedule.decode(raw)
    if not draft then return false, nil, err end
    local rows, rowErr, index = IdleSchedule.normalize(draft)
    return rows ~= nil, rows, rowErr, index
  end
  if not validText(raw) then return false, nil, "Enter plain text (up to 1024 bytes)." end
  if type(rule) == "table" then
    if rule.choices then
      for _, item in ipairs(rule.choices) do
        if raw == (type(item) == "table" and item[1] or item) then
          return parse(rule.special or "text", raw)
        end
      end
      if raw == "" and rule.special == "text?" then return true, nil end
      if rule.allowCustom then return parse(rule.special or "text", raw) end
      return false, nil, "Choose one of the listed values."
    end
    if raw == "" and rule.optional then return true, nil end
    local n = tonumber(raw)
    if n and n >= rule.min and n <= rule.max and (rule.decimal or n % 1 == 0) then
      return true, rule.decimal and n or math.tointeger(n)
    end
    return false, nil, ("Enter %s from %s to %s%s."):format(rule.decimal and "a number" or "a whole number",
      rule.min, rule.max, rule.optional and ", or leave blank" or "")
  end
  if rule:sub(-1) == "?" then
    if raw == "" then return true, nil end
    rule = rule:sub(1, -2)
  end
  if rule == "boolean" then
    if raw == "true" or raw == "false" then return true, raw == "true" end
  elseif rule == "number" then
    return true, tonumber(raw) -- only reached through the fixed numeric choice list
  elseif rule == "color" then
    local hex = util.colorHex(raw)
    if hex then return true, hex end
    return false, nil, "Use #RRGGBB or #RRGGBBAA."
  elseif rule == "color_var" then
    if Palette.isVar(raw) then return true, raw end
    return false, nil, "Choose one of the palette color variables."
  elseif rule == "time" then
    local h, m = raw:match("^(%d%d):(%d%d)$")
    if h and tonumber(h) < 24 and tonumber(m) < 60 then return true, raw end
    return false, nil, "Enter a time between 00:00 and 23:59."
  elseif rule == "clock-format" then
    if ClockFormat.valid(raw) then return true, raw end
    return false, nil, "Invalid clock format. Use strftime codes such as %H:%M."
  elseif rule == "date" then
    if pcall(os.date, raw) then return true, raw end
    return false, nil, "Invalid strftime format."
  elseif rule == "monitor-target" then
    if OverlayOutputs.valid(raw) then return true, raw end
    return false, nil, "Choose Active monitor, All monitors, or a named monitor."
  elseif rule == "name" then
    if raw:match("^[%w_.-]+$") then return true, raw end
    return false, nil, "Use letters, digits, dots, underscores or hyphens."
  elseif rule == "icon" then
    local svgName = raw:match("^svg:(.+)$")
    if svgName then
      if type(barIcons[svgName]) == "table" and barIcons[svgName].path then
        return true, raw
      end
      return false, nil, "Unknown built-in SVG icon."
    end
    return true, raw
  elseif rule == "list" then
    if raw:match("^%s*$") then return true, nil end
    if raw:match("^%s*none%s*$") then return true, {} end
    local result = {}
    for part in (raw .. ","):gmatch("(.-),") do
      local name = part:match("^%s*([%w_.-]+)%s*$")
      if not name then return false, nil, "Enter comma-separated monitor names, or leave blank." end
      result[#result + 1] = name
    end
    return true, result
  else
    return true, raw
  end
  return false, nil, "Invalid value."
end

local function encode(value)
  if type(value) == "table" then
    if #value == 0 then return "none" end
    return table.concat(value, ", ")
  end
  return value == nil and "" or tostring(value)
end

local function group(model, category, title, hint, action, actionLabel, position)
  local g = {category = category, title = title, fields = {}, hint = hint, action = action, actionLabel = actionLabel}
  local list = model.groups[category]
  table.insert(list, position or #list + 1, g)
  return g
end

local function add(model, g, id, definition, value, apply)
  local title = definition[3]
  local rule = definition[2]
  local base = rule == "idle-triggers" and IdleSchedule.encode(value or {}) or encode(value)
  local f = {
    id = id, title = title, rule = rule, base = base, apply = apply,
    clockDefault = rule == "clock-format?" and ClockFormat.default or nil,
    category = g.category, group = g.title,
    where = g.category .. " / " .. g.title .. " / " .. title,
  }
  g.fields[#g.fields + 1] = f
  model.fields[#model.fields + 1] = f
  model.fieldById[id] = f
  return f
end

local function bindings(model, g, root, definitions, prefix, pathPrefix, fallback)
  for _, d in ipairs(definitions) do
    local path = pathPrefix .. d[1]
    local value = get(root, path)
    if value == nil and fallback then value = get(fallback, path) end
    add(model, g, prefix .. path, d, value, function(v) set(root, path, v) end)
  end
end

local function discover(bind, defaults, basePath, rules)
  local sorted = {}
  for k in pairs(defaults) do
    if basePath ~= "" or (k ~= "padding" and k ~= "tooltip") then sorted[#sorted + 1] = k end
  end
  for k in pairs(rules) do if defaults[k] == nil then sorted[#sorted + 1] = k end end
  table.sort(sorted)
  for _, k in ipairs(sorted) do
    local value = defaults[k]
    if type(value) == "table" then
      discover(bind, value, basePath .. k .. ".", {})
    else
      local kind = rules[k] or (type(value) == "number" and number(0, 4096))
        or (type(value) == "boolean" and "boolean") or "text"
      local heading = (basePath == "icons." and "Icon: " or "") .. (widgetOptionTitles[k] or label(k))
      if kind == "clock-format?" then
        heading = "Time format"
      elseif k == "active_extra_padding" and basePath == "" then
        heading = "Active extra padding per side (px; 0 = off)"
      end
      if basePath == "" and kind == "icon?" then
        if k == "label" then heading = "Icon"
        elseif k == "dnd_label" then heading = "DND icon" end
      end
      bind(field(k, kind, heading), basePath)
    end
  end
end

-- Column ids stay start/center/end so saved settings and config.lua match the bar.
-- The settings window labels center as Middle.
M.columns = {"start", "center", "end"}
M.columnLabel = {start = "Start", center = "Middle", ["end"] = "End"}

local function byOrder(a, b)
  if a.order == b.order then return a.sequence < b.sequence end
  return a.order < b.order
end

-- Visible column order. sectionOf/orderOf let the editor preview unsaved overrides.
function M.arrange(entries, sectionOf, orderOf)
  local wrapped = {start = {}, center = {}, ["end"] = {}}
  for _, e in ipairs(entries) do
    if e.placeable then
      local list = wrapped[sectionOf(e)]
      if list then
        list[#list + 1] = {e = e, order = tonumber(orderOf(e)) or 999, sequence = e.sequence or 0}
      end
    end
  end
  local cols = {start = {}, center = {}, ["end"] = {}}
  for _, name in ipairs(M.columns) do
    table.sort(wrapped[name], function(a, b)
      if a.order == b.order then return a.sequence < b.sequence end
      return a.order < b.order
    end)
    for i, item in ipairs(wrapped[name]) do cols[name][i] = item.e end
  end
  return cols
end

-- Renumber a column snapshot so bar order is the column order, top to bottom.
function M.placementValues(cols)
  local values = {}
  for _, name in ipairs(M.columns) do
    for i, e in ipairs(cols[name] or {}) do
      values[e.sectionId] = name
      values[e.orderId] = tostring(i)
    end
  end
  return values
end

-- Build bindings from the underlying Lua layout, not the rearranged layout. This
-- lets a hidden/moved instance retain its original Lua options and callbacks.
function M.model(config, values, plugins, selection)
  local catalog, widgetNames = {}, {}
  for _, item in ipairs(widgets) do
    catalog[#catalog + 1], widgetNames[item[1]] = item, item[2]
  end
  local loadedWidgets = plugins and plugins.byId or {}
  for _, id in ipairs(plugins and plugins.order or {}) do
    if loadedWidgets[id] and loadedWidgets[id].widget and not widgetNames[id] then
      local title = label(id)
      catalog[#catalog + 1], widgetNames[id] = {id, title}, title
    end
  end
  local model = {
    groups = {Bar = {}, Widgets = {}, Shell = {}},
    fields = {},
    fieldById = {},
    catalog = catalog,
    colorVars = Palette.vars,
  }
  local positions = group(model, "Bar", "Widget positions",
    "Bar order matches these columns. The same widget can be added more than once.")
  positions.layoutEditor = true
  bindings(model, group(model, "Bar", "Layout & style"), config, bar, "", "")
  local styling = group(model, "Bar", "Widget defaults", "A widget's own colors and spacing override these defaults.")
  bindings(model, styling, config, styleDefaults, "", "style.")
  bindings(model, styling, config, {field("padding", number(0, 128), "Padding (px)")}, "", "style.")
  for _, g in ipairs(shell) do
    local section = group(model, "Shell", g[1], g[4], g[5], g[6])
    bindings(model, section, config, g[3], "", g[2] == "" and "" or g[2] .. ".")
    if g[2] == "lock" then
      model.fieldById["lock.clock_format"].clockHourField = "lock.format_24h"
    end
    if g[2] == "idle" then
      section.idleEditor = true
      bindings(model, section, config, {field("triggers", "idle-triggers", "Triggers")}, "", "idle.")
    end
  end

  local clocks = group(model, "Bar", "Other clocks",
    "Use strftime codes. Clear to use the default.")
  local desktopOpts = {}
  local desktopWidgets = config.desktop and config.desktop.widgets
  for _, entry in ipairs(type(desktopWidgets) == "table" and desktopWidgets or {}) do
    if entry == "clock" or (type(entry) == "table" and entry[1] == "clock") then
      if type(entry) == "table" and type(entry.options) == "table" then desktopOpts = entry.options end
      break
    end
  end
  local desktopClock = add(model, clocks, "desktop.clock_format",
    field("clock_format", "clock-format?", "Desktop time format"), get(config, "desktop.clock_format") or desktopOpts.format,
    function(v) set(config, "desktop.clock_format", v or "") end)
  if desktopOpts.format_24h ~= nil then desktopClock.clock24h = desktopOpts.format_24h == true end
  bindings(model, clocks, config, {field("clock_format", "clock-format?", "Control Center time")},
    "", "control_center.")

  selection = selection or Palette.selection(values or {}, nil, {})
  local palette = group(model, "Shell", "Colors",
    selection.warning or "Choose a palette. Only Custom can be edited.", nil, nil, 2)
  palette.paletteEditor = true
  model.palette = {
    key = Palette.key, id = selection.id, warning = selection.warning,
    variantKey = Palette.variantKey, variant = selection.variant,
    custom = selection.custom, active = selection.colors, wallpaper = selection.wallpaper,
    options = function() return Palette.options(Palette.catalog()) end,
  }
  add(model, palette, Palette.key, field("id", "text", "Palette"), selection.id)
  for _, role in ipairs(Palette.fields) do
    local custom = selection.custom or selection.colors
    add(model, palette, role.id, field(role.key, "color", role.label), custom[role.key])
  end
  add(model, palette, Palette.variantKey, field("variant", { choices = Palette.variants }, "Variant"), selection.variant)
  local panels
  local panelRule = choices({"bar", "Next to bar widget"}, {"center", "Screen center"})
  for _, id in ipairs(plugins and plugins.order or {}) do
    local panel = plugins.byId[id].panel
    if panel and not panel.window and id:match("^[%w_.-]+$") then
      panels = panels or group(model, "Shell", "Panel placement",
        "Bar clicks use these settings. Other opens are centered.", nil, nil, 3)
      add(model, panels, "panels." .. id, field(id, panelRule, panel.title or id),
        config.panels[id] or (panel.placement == "bar" and "bar" or "center"), function(v)
          config.panels = util.merge(config.panels, { [id] = v })
        end)
    end
  end

  local seen, entries, layoutEdited = {}, {}, false
  local customN = 0
  local function push(raw, spec, name, idx, section, order, added, placeId)
    local e = {
      raw = raw, spec = spec, name = name, idx = idx, section = section, order = order,
      added = added and true or false, placeId = placeId, custom = placeId ~= nil,
    }
    entries[#entries + 1] = e
    return e
  end
  local function entry(raw, section, order)
    local spec = type(raw) == "table" and util.merge(raw) or {raw}
    local name = spec.widget or spec[1]
    if spec.setup or not widgetNames[name] then name = nil end
    local idx, placeId
    if name then
      seen[name] = (seen[name] or 0) + 1
      idx = seen[name]
    else
      customN = customN + 1
      placeId = customN
    end
    return push(raw, spec, name, idx, section, order, false, placeId)
  end
  for _, section in ipairs(sections) do
    local list = config.layout[section]
    if type(list) == "table" then
      for i, raw in ipairs(list) do entry(raw, section, i) end
    end
  end
  for _, item in ipairs(catalog) do
    if not seen[item[1]] then entry(item[1], "hidden", 999) end
  end
  -- Copies added in settings are not in config.lua. A placed section key is the
  -- membership signal; hidden or unknown keys must not resurrect a removed copy.
  if type(values) == "table" then
    local pending = {}
    for key, raw in pairs(values) do
      local name, idx = key:match("^widget%.([%w_-]+)%.(%d+)%.section$")
      idx = tonumber(idx)
      if name and widgetNames[name] and idx and idx > (seen[name] or 0)
          and (raw == "start" or raw == "center" or raw == "end") then
        pending[#pending + 1] = {name, idx}
      end
    end
    table.sort(pending, function(a, b)
      if a[1] == b[1] then return a[2] < b[2] end
      return a[1] < b[1]
    end)
    for _, item in ipairs(pending) do
      local name, idx = item[1], item[2]
      seen[name] = idx
      push(name, {name}, name, idx, "hidden", 999, true, nil)
    end
  end
  local sorted = {}
  for i, e in ipairs(entries) do
    e.sequence = i
    if e.name then sorted[#sorted + 1] = e end
  end
  table.sort(sorted, function(a, b)
    if a.name == b.name then return a.idx < b.idx end
    if widgetNames[a.name] == widgetNames[b.name] then return a.name < b.name end
    return widgetNames[a.name] < widgetNames[b.name]
  end)

  local function bindPlacement(e, g, prefix)
    e.prefix, e.placeable = prefix, true
    e.sectionId, e.orderId = prefix .. "section", prefix .. "order"
    add(model, g, e.sectionId, field("section", placement, "Bar section"), e.section, function(v)
      e.section = v; layoutEdited = true
    end)
    add(model, g, e.orderId, field("order", number(1, 9999), "Order within section"), e.order, function(v)
      e.order = v; layoutEdited = true
    end)
  end

  local function bindNamed(e)
    local title = widgetNames[e.name]
    e.label = title
    if seen[e.name] > 1 then title = ("%s (%d)"):format(title, e.idx) end
    local opener = widgetPanels[e.name]
    local g = group(model, "Widgets", title, "Position is set in Bar, Widget positions.",
      opener and opener[1], opener and opener[2])
    g.entry = e
    local prefix = ("widget.%s.%d."):format(e.name, e.idx)
    bindPlacement(e, g, prefix)
    local Plugin = require("lib.plugin")
    local dir = "plugins/" .. e.name
    local loaded = loadedWidgets[e.name]
    local mod = loaded and loaded.widget or Plugin.widgetOf(Plugin.loadFile(dir .. "/init.lua", dir))
    e.defaults = WidgetSpec.defaults(mod)
    local function bindOption(d, path, fallback, mergeNested)
      local p = path .. d[1]
      local value = get(e.spec, p)
      if value == nil then value = get(fallback, p) end
      return add(model, g, prefix .. "options." .. p, d, value, function(v)
        -- Widget options merge shallowly at runtime. Keep sibling icon defaults.
        local top = mergeNested and p:match("^([^.]+)%.")
        if top and type(e.defaults[top]) == "table" then
          local current = type(e.spec[top]) == "table" and e.spec[top] or {}
          e.spec[top] = util.merge(e.defaults[top], current)
        end
        set(e.spec, p, v)
        e.raw = e.spec; layoutEdited = true
      end)
    end
    discover(function(d, path)
      local f = bindOption(d, path, e.defaults, true)
      if d[2] == "clock-format?" then f.clockPadded = true end
    end,
      e.defaults, "", widgetRules[e.name] or {})
    local clickRule = clickActionRule(mod, e.name)
    for _, ev in ipairs(clickEvents) do
      local evKey, evTitle = ev[1], ev[2]
      local p = "on." .. evKey
      local value = get(e.spec, p)
      if type(value) == "function" then
        value = nil
      elseif value == false then
        value = "none"
      end
      add(model, g, prefix .. "options." .. p, field(evKey, clickRule, evTitle), value, function(v)
        set(e.spec, p, v)
        e.raw = e.spec; layoutEdited = true
      end)
    end
    for key in (widgetIconKeys[e.name] or ""):gmatch("%S+") do
      bindOption(field(key, "icon?", "Icon: " .. label(key)), "icons.", e.defaults)
    end
    for _, d in ipairs(genericWidget) do bindOption(d, "", e.defaults) end
    if type(e.spec.style) == "table" then
      e.spec.style = Palette.sanitizeStyle(e.spec.style, e.name)
    end
    local modStyle = mod and type(mod.style) == "table" and Palette.sanitizeStyle(mod.style, e.name) or nil
    for i, d in ipairs(styleWidget) do
      local key = d[1]
      local hasModDefault = modStyle and modStyle[key] ~= nil
      local def = hasModDefault and styleDefaults[i] or d
      local f = bindOption(def, "style.", modStyle and {style = modStyle} or nil)
      if not hasModDefault then f.inheritFrom = "style." .. key end
    end
  end

  for _, e in ipairs(sorted) do bindNamed(e) end
  for _, e in ipairs(entries) do
    if e.custom then
      e.label = (e.spec.name and e.spec.name ~= "inline") and e.spec.name or "Custom"
      bindPlacement(e, positions, ("layout.custom.%d."):format(e.placeId))
    end
  end
  model.entries = entries

  function model:admit(name)
    if not widgetNames[name] then return nil end
    local idx = (seen[name] or 0) + 1
    seen[name] = idx
    local e = push(name, {name}, name, idx, "hidden", 999, true, nil)
    e.sequence = #entries
    bindNamed(e)
    return e
  end

  function model:drop(e)
    if not e or not e.added then return end
    for i = #entries, 1, -1 do
      if entries[i] == e then table.remove(entries, i) end
    end
    local prefix = e.prefix or ""
    for i = #model.fields, 1, -1 do
      local id = model.fields[i].id
      if prefix ~= "" and id:sub(1, #prefix) == prefix then
        model.fieldById[id] = nil
        table.remove(model.fields, i)
      end
    end
    local groups = model.groups.Widgets
    for i = #groups, 1, -1 do
      local g = groups[i]
      if g.entry == e then
        for _, f in ipairs(g.fields) do model.fieldById[f.id] = nil end
        table.remove(groups, i)
      end
    end
    local maxIdx = 0
    for _, item in ipairs(entries) do
      if item.name == e.name and item.idx and item.idx > maxIdx then maxIdx = item.idx end
    end
    seen[e.name] = maxIdx
  end

  function model.apply(values)
    for _, f in ipairs(model.fields) do
      local raw = values[f.id]
      if raw ~= nil and f.apply then
        local ok, value, err = parse(f.rule, raw)
        if ok then f.apply(value)
        else util.log("warn", "ignoring saved setting %s: %s", f.id, err) end
      end
    end
    if not layoutEdited then return end
    table.sort(entries, byOrder)
    local lists = { start = {}, center = {}, ["end"] = {} }
    for _, e in ipairs(entries) do
      local list = lists[e.section]
      if list then list[#list + 1] = e.raw end
    end
    config.layout = lists
  end

  function model.validate(values)
    local problems = {}
    local function problem(f, message, row)
      problems[#problems + 1] = {
        id = f.id, title = f.title, message = message, where = f.where,
        category = f.category, group = f.group, row = row,
      }
    end
    local custom = (values[Palette.key] or model.palette.id) == "custom"
    for _, f in ipairs(model.fields) do
      local raw = values[f.id]
      if raw ~= nil and (custom or not f.id:match("^colors%.")) then
        local ok, _, err, row = parse(f.rule, raw)
        if not ok then problem(f, row and ("Trigger %d: %s"):format(row, err) or err, row) end
      end
    end
    local raw = values[Shortcuts.key]
    if raw ~= nil and not Shortcuts.decode(raw) then
      problem({
        id = Shortcuts.key, title = "Shortcuts", where = "Control Center / Shortcuts",
        category = "Shell", group = "Control Center",
      }, "Choose up to six different shortcuts.")
    end
    if #problems == 0 then return true end
    local first = problems[1]
    return nil, first.where .. ": " .. first.message, first.id, problems
  end
  local triggerField = model.fieldById["idle.triggers"]
  local enableField = model.fieldById["idle.enabled"]
  model.idleTriggers = {
    limit = IdleSchedule.limit,
    options = IdleSchedule.options,
    decode = function(raw) return IdleSchedule.decode(raw or triggerField.base) end,
    encode = IdleSchedule.encode,
    sortDraft = function(raw)
      local ok, rows = parse(triggerField.rule, raw)
      return ok and IdleSchedule.encode(IdleSchedule.ordered(rows, true)) or raw
    end,
    confirmShutdown = function(draft, saved)
      local nowEnabled = (draft[enableField.id] or enableField.base) == "true"
      local wasEnabled = (saved[enableField.id] or enableField.base) == "true"
      local raw = draft[triggerField.id] or triggerField.base
      if not nowEnabled or (wasEnabled and raw == (saved[triggerField.id] or triggerField.base)) then return false end
      for _, row in ipairs(IdleSchedule.decode(raw) or {}) do
        if row.enabled and row.action == "shutdown" then return true end
      end
      return false
    end,
  }
  model.columns = M.columns
  model.columnLabel = M.columnLabel
  model.arrange = M.arrange
  model.placementValues = M.placementValues
  model.locate = function(id) return M.locate(model, id) end
  return model
end

-- Where a field is drawn. Section and order are hidden until they fail.
function M.locate(model, id)
  for _, category in ipairs({"Bar", "Widgets", "Shell"}) do
    for gi, g in ipairs(model.groups[category] or {}) do
      local shown = 0
      for _, f in ipairs(g.fields) do
        local hidden = f.id:match("%.section$") or f.id:match("%.order$")
        if f.id == id then
          return {
            category = category, group = gi, title = g.title, row = shown,
            placement = hidden and true or false, entry = g.entry,
          }
        end
        if not hidden then shown = shown + 1 end
      end
    end
  end
end

-- Validate first. A bad value is not written.
function M.commit(model, values, revision)
  if not model or not model.validate or not model.path then return nil, "Settings are not loaded." end
  local previous, currentRevision = M.read(model.path)
  if not previous then return nil, currentRevision end
  if revision ~= currentRevision then return nil, "Settings changed on disk. Reopen this window and retry." end
  local draft = util.merge(values)
  for _, role in ipairs(Palette.fields) do
    if draft[role.id] == previous[role.id] and not util.colorHex(draft[role.id]) then draft[role.id] = nil end
  end
  local ok, err, id, problems = model.validate(draft)
  if not ok then return nil, err, id, problems end
  local catalog = Palette.catalog()
  local selection = Palette.selection(previous, model.path, catalog, revision)
  local stored, err, rollback = Palette.save(model.path, catalog, draft, previous, selection)
  if not stored then return nil, err, Palette.key end
  local written, writeErr = M.save(model.path, stored, revision)
  if not written then
    if rollback then
      local restored, restoreErr = rollback()
      if not restored then return nil, writeErr .. " Custom palette rollback failed: " .. tostring(restoreErr) end
    end
    return nil, writeErr
  end
  return written, nil, nil, nil, {
    values = stored, palette = Palette.selection(stored, model.path, catalog, true, model.palette.wallpaper),
  }
end

local HEADER = "ht-shell-settings-v1\n"
local LIMIT = 512 * 1024

function M.path(configPath)
  local override = os.getenv("HT_SHELL_SETTINGS")
  if override and override ~= "" then return override end
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then state = (os.getenv("HOME") or "/tmp") .. "/.local/state" end
  -- Scope preferences by config path so test/alternate bar configs are isolated.
  local path = util.capture("realpath -m -- " .. util.shellQuote(configPath)):gsub("\n$", "")
  if path == "" then path = configPath end
  local hash = 0xcbf29ce484222325
  for i = 1, #path do hash = (hash ~ path:byte(i)) * 0x100000001b3 end
  return ("%s/ht-shell/settings-%016x.tsv"):format(state, hash)
end

function M.read(path)
  local f, err, code = io.open(path, "rb")
  if not f then
    if code == 2 then return {}, false end
    return nil, err
  end
  local data, readErr = f:read(LIMIT + 1)
  f:close()
  data = data or ""
  if readErr then return nil, readErr end
  if #data > LIMIT or data:sub(1, #HEADER) ~= HEADER then return nil, "Invalid settings file header or size." end
  local values = {}
  local rest = data:sub(#HEADER + 1)
  if rest ~= "" and rest:sub(-1) ~= "\n" then return nil, "Incomplete settings file." end
  for line in rest:gmatch("([^\n]*)\n") do
    local k, v = line:match("^([%w_.-]+)\t(%x*)$")
    if not k or #v % 2 ~= 0 or values[k] then return nil, "Invalid settings record." end
    values[k] = (v:gsub("..", function(s) return string.char(tonumber(s, 16)) end))
  end
  return values, data
end

function M.save(path, values, revision)
  local existing, current = M.read(path)
  if not existing then return nil, current end
  if current ~= revision then return nil, "Settings changed on disk. Reopen this window and retry." end
  local keys = {}
  for k in pairs(values) do keys[#keys + 1] = k end
  table.sort(keys)
  local lines = {HEADER}
  for _, k in ipairs(keys) do
    local value = values[k]:gsub(".", function(ch) return ("%02x"):format(ch:byte()) end)
    lines[#lines + 1] = k .. "\t" .. value .. "\n"
  end
  local data = table.concat(lines)
  if #data > LIMIT then return nil, "Settings file is too large." end
  local dir = path:match("^(.+)/[^/]+$")
  if dir and not os.execute("umask 077; mkdir -p -- " .. util.shellQuote(dir)) then
    return nil, "Could not create the settings directory."
  end
  local tmp = util.capture("mktemp -- " .. util.shellQuote(path .. ".tmp.XXXXXXXX")):gsub("\n$", "")
  if tmp == "" then return nil, "Could not create a temporary settings file." end
  local f, err = io.open(tmp, "wb")
  if not f then os.remove(tmp); return nil, err end
  local written, writeErr = f:write(data)
  local closed, closeErr = f:close()
  if not written or not closed then os.remove(tmp); return nil, writeErr or closeErr end
  local ok, renameErr = os.rename(tmp, path)
  if not ok then os.remove(tmp); return nil, renameErr end
  return data
end

return M
