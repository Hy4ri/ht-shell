-- Shell defaults and user config loading; no backend is needed here.
local colors = require("colors")
local Palette = require("lib.palette")
local util = require("lib.util")
local Font = require("lib.font")
local theme = require("lib.theme")
local Settings = require("lib.settings")
local Plugin = require("lib.plugin")
local IdleSchedule = require("lib.idle_schedule")
local Rotation = require("lib.wallpaper_rotation")
local ScreenPosition = require("lib.screen_position")
local OverlayOutputs = require("lib.overlay_outputs")

local M = {}

-- Defaults. config.lua is deep-merged on top (arrays replace).
local function defaults()
  return {
    desktop = { widgets = {} },
    control_center = {},
    rounding = theme.DEFAULT,  -- the one corner radius used everywhere
    bar = {
      position = "top",        -- top | bottom | left | right
      layer = "top",           -- background | bottom | top | overlay
      size = 32,               -- thickness in px
      margin = { top = 0, right = 0, bottom = 0, left = 0 },
      padding = 4,             -- inset between bar edge and widgets
      spacing = 4,             -- gap between widgets in a section
      border_width = 0,
      background = colors.bg,  -- color from colors.lua, or nil = hyprtoolkit palette
      border_color = colors.accent,
      exclusive = true,        -- reserve space so windows don't overlap
      namespace = "ht-bar",
      outputs = nil,           -- nil = all outputs, or { "eDP-1", ... }
      native_tooltips = false, -- hyprtoolkit tooltips, opt-in; upstream #166/#167/#171 fixed, see lib/target.lua
    },
    style = {                  -- default look of every widget/item target (color var names from colors.lua)
      fg = "fg",
      bg = "transparent",
      hover = "hover",
      active = "pressed",      -- while a bar target is held
      selected = "accent_bg",
      padding = 8,
    },
    events = {
      double_click_ms = 300,
      double_click_slop = 6,   -- px the pointer may move between clicks
      scroll_step = 15,        -- axis units per scroll_* step (Hyprland wheel notch = 15)
      scroll_reset_ms = 250,   -- leftover scroll delta is dropped after this idle time
    },
    wallpaper = {
      enabled = true,
      dir = "~/Pictures/wallpapers", -- folder scanned by the wallpaper picker
      persist = true,                -- remember picked wallpapers across restarts
      rotation_seconds = 0,          -- 0 = off; otherwise seconds between random picks
      path = nil,                    -- default image path (supports ~/...), nil = none
      fit = "cover",                 -- cover | contain | stretch | tile
      background = colors.bg_deep, -- fallback / letterbox colour
      namespace = "ht-wallpaper",
      outputs = {},                  -- per-output overrides: ["eDP-1"] = "/path" or { path, fit, background }
    },
    format_24h = false,      -- false = 12-hour clock across bar and panels, true = 24-hour
    font = {
      family = nil,          -- nil = toolkit palette default (Sans Serif); any Pango font description
      weight = nil,          -- nil = use the description's weight; otherwise 100 to 900 in steps of 100
    },
    panels = {},              -- [plugin id] = "bar" | "center"
    hypr = { poll_ms = 100 },
    idle = {
      enabled = false,    -- opt in after disabling any overlapping idle daemon
      triggers = IdleSchedule.defaults(),
      dim_percent = 20,
    },
    audio = {
      poll_ms = 2000,
      panel_poll_ms = 1000,
      step = 5,
      max_volume = 1.5,
    },
    osd = { enabled = true, timeout_ms = 1400, position = "bottom-center", output = "active" },
    brightness = {
      poll_ms = 2000,
      panel_poll_ms = 500,
      step = 5,
      min_percent = 1,
      allow_zero = false,
      ddc = true,
      ddc_debounce_ms = 120,
      keyboard = true,
      target = "active",
    },
    nightlight = {
      enabled = false,
      temp = 3500,
      gamma = 100,
      step = 250,
      gamma_step = 5,
      auto = false,
      auto_source = "sun",
      day_temp = 6500,
      night_temp = 3500,
      transition_min = 60,
      schedule_start = "18:30",
      schedule_stop = "06:30",
      persist = true,
      format_24h = nil,
    },
    weather = {
      location = nil,        -- nil = auto via IP, or city name e.g. "As-Salt"
      lat = nil,
      lon = nil,
      units = "metric",      -- metric (°C, km/h) | imperial (°F, mph)
      interval_ms = 900000,  -- 15 minutes
      format_24h = nil,      -- nil = inherit top-level format_24h
    },
    prayers = {
      city = "Salt",
      country = "Jordan",
      method = nil,          -- nil = Aladhan auto-detects for country (Jordan -> method 23)
      school = nil,          -- nil = standard, 1 = Hanafi
      format_24h = nil,      -- nil = inherit top-level format_24h
    },
    clipboard = {
      max_items = 100,
      max_bytes = 20 * 1024 * 1024,
    },
    emoji = {
      max_recents = 50,
      notify_on_copy = false,
    },
    launcher = {
      terminal = nil,
      show_hidden = false,
      notify_on_launch = false,
    },
    notifications = {
      max_items = 100,
      default_timeout_ms = 5000,
      critical_timeout_ms = 0,
      max_toasts = 4,
      toast_width = 360,
      toast_position = "top-right",
      toast_output = "active",
      dnd_allow_critical = false,
      show_toasts = true,
      system_alerts = true,
    },
    power = {
      confirm = true,           -- ask confirmation for Log Out, Reboot, Shut Down
      lock_before_sleep = true, -- lock session before Sleep / Hibernate
    },
    screenshot = {
      dir = nil,                                  -- nil/blank = XDG Pictures dir (~/Pictures)
      brush_size = 4,                             -- default annotation stroke width (px)
      color = "red",                              -- red | yellow | green | blue | white | black
      filename_format = "screenshot-%Y-%m-%d_%H-%M-%S",
    },
    lock = {
      format_24h = nil,      -- nil = inherit top-level format_24h
      show_date = true,
      date_format = "%A, %d %B",
      clock_size = 96,
      date_size = 18,
      placeholder = "Password...",
      input_width = 320,
      input_height = 44,
    },
    layout = { start = {}, center = {}, ["end"] = {} },
    plugins = {
      "bar", "battery", "bluetooth", "brightness", "clipboard", "clock", "control_center", "emoji", "events", "github",
      "idle", "launcher", "lock", "media", "network", "nightlight", "notifications",
      "power", "power_profiles", "prayers", "screenshot", "settings", "timer", "title", "tray", "volume", "wallpaper", "weather",
      "workspaces",
    },
    slots = { wallpaper = "wallpaper", lock = "lock", toast = "notifications" },
  }
end

local VALID_POS = { top = true, bottom = true, left = true, right = true }
local VALID_PANEL_POS = { center = true, bar = true }
local VALID_BRIGHTNESS_TARGET = { active = true, synced = true }

local function load(configPath, settingsPath, activatePalette, reusePlugins, prepared)
  local path = settingsPath or Settings.path(configPath)
  local values, selection
  if prepared then
    values, selection = prepared.values, prepared.selection
  else
    local revision
    values, revision = Settings.read(path)
    if not values then
      util.log("warn", "settings %s not loaded: %s", path, tostring(revision))
      values, revision = {}, false
    end
    selection = Palette.selection(values, path, Palette.catalog(), revision)
  end
  if activatePalette then
    if selection.warning then util.log("warn", "%s", selection.warning) end
    Palette.activate(selection.colors)
  end

  local base = defaults()
  local userConfig
  local chunk, err = loadfile(configPath)
  if not chunk then
    util.log("warn", "config %s not loaded: %s (using defaults)", configPath, tostring(err))
  else
    local ok, res = pcall(chunk)
    if ok and type(res) == "table" then
      userConfig = util.merge(res)
    else
      util.log("error", "config %s failed: %s (using defaults)", configPath, tostring(res))
    end
  end

  -- Named sections are maps. An empty section means no overrides; nested
  -- lists such as bar.outputs may still deliberately be empty.
  if userConfig then
    for name, value in pairs(base) do
      local override = userConfig[name]
      if name ~= "plugins" and type(value) == "table" and override ~= nil then
        if type(override) ~= "table" or #override > 0 then
          util.log("warn", "config.%s must be a table of options, using defaults", name)
          userConfig[name] = nil
        elseif next(override) == nil then
          userConfig[name] = nil
        end
      end
    end
  end
  local config = userConfig and next(userConfig) and util.deepMerge(base, userConfig) or base

  -- Validate the bits that would otherwise fail deep inside the toolkit.
  if not VALID_POS[config.bar.position] then
    util.log("warn", "bar.position %q invalid, using top", tostring(config.bar.position))
    config.bar.position = "top"
  end
  for _, k in ipairs({ "size", "padding", "spacing", "border_width" }) do
    if type(config.bar[k]) ~= "number" or config.bar[k] < 0 then
      util.log("warn", "bar.%s invalid, using default", k)
      config.bar[k] = base.bar[k]
    end
  end
  if type(config.rounding) ~= "number" or config.rounding < 0 then
    util.log("warn", "rounding invalid, using default")
    config.rounding = base.rounding
  end
  if type(config.bar.margin) ~= "table" then
    util.log("warn", "bar.margin invalid, using defaults")
    config.bar.margin = base.bar.margin
  end
  config.style = Palette.sanitizeStyle(config.style, "config")
  for _, k in ipairs(Palette.STYLE_COLOR_KEYS) do
    if config.style[k] == nil then config.style[k] = base.style[k] end
  end
  config.bar.margin = util.merge(base.bar.margin, config.bar.margin)
  for id, mode in pairs(config.panels) do
    if not VALID_PANEL_POS[mode] then
      util.log("warn", "panels.%s invalid, using plugin default", tostring(id))
      config.panels[id] = nil
    end
  end
  if config.font.family ~= nil and
      (type(config.font.family) ~= "string" or not config.font.family:find("%S")) then
    util.log("warn", "config.font.family invalid, using the palette default")
    config.font.family = nil
  end
  if config.font.weight ~= nil and not Font.validWeight(config.font.weight) then
    util.log("warn", "config.font.weight invalid, using the font description's weight")
    config.font.weight = nil
  end

  if not Rotation.validInterval(config.wallpaper.rotation_seconds) then
    util.log("warn", "wallpaper.rotation_seconds invalid, disabling rotation")
    config.wallpaper.rotation_seconds = 0
  end
  if not VALID_BRIGHTNESS_TARGET[config.brightness.target] then
    util.log("warn", "brightness.target %q invalid, using active", tostring(config.brightness.target))
    config.brightness.target = "active"
  end
  local osdPos, osdPosOk = ScreenPosition.normalize(config.osd.position, base.osd.position)
  if not osdPosOk then
    util.log("warn", "osd.position %q invalid, using %s", tostring(config.osd.position), base.osd.position)
  end
  config.osd.position = osdPos
  local toastPos, toastPosOk = ScreenPosition.normalize(config.notifications.toast_position, base.notifications.toast_position)
  if not toastPosOk then
    util.log("warn", "notifications.toast_position %q invalid, using %s", tostring(config.notifications.toast_position), base.notifications.toast_position)
  end
  config.notifications.toast_position = toastPos
  for _, field in ipairs({{"notifications", "toast_output"}, {"osd", "output"}}) do
    local group, key = table.unpack(field)
    if not OverlayOutputs.valid(config[group][key]) then
      util.log("warn", "%s.%s invalid, using %s", group, key, base[group][key])
      config[group][key] = base[group][key]
    end
  end

  local triggers, triggerErr = IdleSchedule.normalize(config.idle.triggers)
  if not triggers then util.log("warn", "idle triggers disabled: %s", triggerErr) end
  config.idle = util.merge(config.idle, {triggers = IdleSchedule.ordered(triggers or {}, true)})

  local plugins = reusePlugins or Plugin.load(config, { configPath = configPath })

  -- Each apply starts from the Lua baseline, including widget instance IDs.
  -- Use copy-on-write bindings so the original tables and callbacks stay intact.
  local function build(values, liveSelection)
    local effective = util.merge(config)
    local preferences = Settings.model(effective, values, plugins, liveSelection or selection)
    preferences.plugins = plugins
    preferences.path, preferences.build = path, build
    preferences.buildLive = function(nextValues, nextSelection)
      local paletteChanged = Palette.pending(nextSelection.colors)
      if not paletteChanged then return build(nextValues, nextSelection) end
      -- Config Lua and defaults may copy colors into scalar fields. Re-evaluate
      -- the baseline without loading plugins again or restarting any services.
      local nextConfig, nextPrefs = load(configPath, path, true, plugins, {
        values = nextValues, selection = nextSelection,
      })
      return nextConfig, nextPrefs, true
    end
    preferences.saved = util.merge(values)
    for _, f in ipairs(preferences.fields) do
      if f.rule == "color_var" or f.rule == "color_var?" then
        local raw = preferences.saved[f.id]
        if raw ~= nil and not (raw == "" and f.rule == "color_var?") and not Palette.isVar(raw) then
          preferences.saved[f.id] = nil
        end
      elseif f.id:match("^colors%.") and not util.colorHex(preferences.saved[f.id]) then
        preferences.saved[f.id] = nil
      end
    end
    preferences.apply(values)
    for _, name in ipairs({"weather", "prayers", "nightlight"}) do
      if effective[name].format_24h == nil then
        effective[name] = util.merge(effective[name], {format_24h = effective.format_24h})
      end
    end
    return effective, preferences
  end
  return build(values)
end

function M.load(configPath, settingsPath)
  return load(configPath, settingsPath, false)
end

function M.startup(configPath, settingsPath)
  return load(configPath, settingsPath, true)
end

return M
