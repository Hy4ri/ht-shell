-- ht-bar entry point. Run with the hyprtoolkit-lua runner:
--   hyprtoolkit-lua ~/.config/hypr/ht-bar/main.lua
-- Env:
--   HT_BAR_CONFIG=/path/config.lua   use another config file
--   HT_BAR_TRACE=1                   log every dispatched event to stderr
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "?.lua;" .. here .. "?/init.lua;" .. package.path

-- The runner only sets the global (UPSTREAM.md #3); plain `lua` needs require.
local ht = rawget(_G, "hyprtoolkit") or require("hyprtoolkit")
package.loaded["hyprtoolkit"] = ht

local colors = require("colors")
local util = require("lib.util")
local hypr = require("lib.hypr")
local tray = require("lib.tray")
local network = require("lib.network")
local battery = require("lib.battery")
local bluetooth = require("lib.bluetooth")
local idle = require("lib.idle")
local weather = require("lib.weather")
local prayers = require("lib.prayers")
local Bar = require("lib.bar")
local Wallpaper = require("lib.wallpaper")
local Picker = require("lib.picker")
local TrayMenu = require("lib.tray_menu")
local NetworkPanel = require("lib.network_panel")
local BatteryPanel = require("lib.battery_panel")
local BluetoothPanel = require("lib.bluetooth_panel")
local IdlePanel = require("lib.idle_panel")
local WeatherPanel = require("lib.weather_panel")
local PrayersPanel = require("lib.prayers_panel")

-- Defaults. config.lua is deep-merged on top (arrays replace).
local DEFAULTS = {
  bar = {
    position = "top",        -- top | bottom | left | right
    layer = "top",           -- background | bottom | top | overlay
    size = 32,               -- thickness in px
    margin = { top = 0, right = 0, bottom = 0, left = 0 },
    padding = 4,             -- inset between bar edge and widgets
    spacing = 4,             -- gap between widgets in a section
    rounding = 2,
    border_width = 0,
    background = colors.bg,  -- color from colors.lua, or nil = hyprtoolkit palette
    border_color = colors.accent,
    exclusive = true,        -- reserve space so windows don't overlap
    namespace = "ht-bar",
    outputs = nil,           -- nil = all outputs, or { "eDP-1", ... }
    native_tooltips = false, -- hyprtoolkit tooltips; crash-prone, see UPSTREAM.md #12
  },
  style = {                  -- default look of every widget/item target
    fg = colors.fg,          -- text colour, nil = palette text
    bg = colors.transparent,
    hover = colors.hover,
    active = colors.active,  -- while a button is held
    selected = nil,          -- items marked selected (e.g. active workspace)
    rounding = 2,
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
    path = nil,                    -- default image path (supports ~/...), nil = none
    fit = "cover",                 -- cover | contain | stretch | tile
    background = colors.black,     -- fallback / letterbox colour
    namespace = "ht-wallpaper",
    outputs = {},                  -- per-output overrides: ["eDP-1"] = "/path" or { path, fit, background }
  },
  hypr = { poll_ms = 100 },
  weather = {
    location = nil,        -- nil = auto via IP, or city name e.g. "As-Salt"
    lat = nil,
    lon = nil,
    units = "metric",      -- metric (°C, km/h) | imperial (°F, mph)
    interval_ms = 900000,  -- 15 minutes
  },
  prayers = {
    city = "Salt",
    country = "Jordan",
    method = nil,          -- nil = Aladhan auto-detects for country (Jordan -> method 23)
    school = nil,          -- nil = standard, 1 = Hanafi
    format_24h = true,
  },
  layout = { start = {}, center = {}, ["end"] = {} },
}

local configPath = os.getenv("HT_BAR_CONFIG") or (here .. "config.lua")
local userConfig = {}
do
  local chunk, err = loadfile(configPath)
  if not chunk then
    util.log("warn", "config %s not loaded: %s (using defaults)", configPath, tostring(err))
  else
    local ok, res = pcall(chunk)
    if ok and type(res) == "table" then
      userConfig = res
    else
      util.log("error", "config %s failed: %s (using defaults)", configPath, tostring(res))
    end
  end
end
local config = util.deepMerge(DEFAULTS, userConfig)

-- Validate the bits that would otherwise fail deep inside the toolkit.
local VALID_POS = { top = true, bottom = true, left = true, right = true }
if not VALID_POS[config.bar.position] then
  util.log("warn", "bar.position %q invalid, using top", tostring(config.bar.position))
  config.bar.position = "top"
end
for _, k in ipairs({ "size", "padding", "spacing", "rounding", "border_width" }) do
  if type(config.bar[k]) ~= "number" or config.bar[k] < 0 then
    util.log("warn", "bar.%s invalid, using default", k)
    config.bar[k] = DEFAULTS.bar[k]
  end
end
config.bar.margin = util.merge(DEFAULTS.bar.margin, config.bar.margin)

local backend = assert(ht.Backend.create())
backend:setLogFn(function(level, msg)
  if level >= (ht.HT_LOG_ERROR or 3) then util.log("toolkit", "%s", msg) end
end)

local ctx = {
  ht = ht,
  backend = backend,
  palette = backend:getPalette(),
  colors = colors,
  style = config.style,
  events = config.events,
  trace = os.getenv("HT_BAR_TRACE") == "1",
  nativeTooltips = config.bar.native_tooltips == true,
}

hypr.init(backend, config.hypr.poll_ms)
tray.init(backend)
network.init(backend)
battery.init(backend)
bluetooth.init(backend)
idle.init(backend)
weather.init(backend, config.weather)
prayers.init(backend, config.prayers)

math.randomseed(os.time())

local savedWallpapers = config.wallpaper.persist ~= false and Wallpaper.loadState() or { outputs = {} }
local app = { ctx = ctx, config = config, bars = {}, wallpapers = {}, savedWallpapers = savedWallpapers }
app.picker = Picker.new(app)
app.trayMenu = TrayMenu.new(app)
app.networkPanel = NetworkPanel.new(app)
app.batteryPanel = BatteryPanel.new(app)
app.bluetoothPanel = BluetoothPanel.new(app)
app.idlePanel = IdlePanel.new(app)
app.weatherPanel = WeatherPanel.new(app)
app.prayersPanel = PrayersPanel.new(app)

-- Hot-swap wallpaper at runtime from any widget/config handler.
-- opts: { output = "eDP-1", fit = "cover", persist = true } (omit output to update all mounted wallpapers)
function app.setWallpaper(path, opts)
  opts = opts or {}
  local resolved = Wallpaper.expandPath(path)
  if not resolved then return false end
  local ok = false
  if opts.output then
    local wp = app.wallpapers[opts.output]
    ok = wp and wp:set(resolved, opts.fit) or false
    if ok and config.wallpaper.persist ~= false and opts.persist ~= false then
      app.savedWallpapers.outputs[opts.output] = { path = resolved, fit = opts.fit or (wp and wp.spec.fit) }
      Wallpaper.saveState(app.savedWallpapers)
    end
  else
    for _, wp in pairs(app.wallpapers) do
      if wp:set(resolved, opts.fit) then ok = true end
    end
    if ok and config.wallpaper.persist ~= false and opts.persist ~= false then
      app.savedWallpapers.default = { path = resolved, fit = opts.fit }
      app.savedWallpapers.outputs = {}
      Wallpaper.saveState(app.savedWallpapers)
    end
  end
  return ok
end

function app.togglePicker(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.picker:toggle(output) end
end

function app.openTrayItemMenu(output, item)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output and item then app.trayMenu:toggleItemMenu(output, item) end
end

function app.toggleNetwork(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.networkPanel:toggle(output) end
end

function app.toggleBattery(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.batteryPanel:toggle(output) end
end

function app.toggleBluetooth(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.bluetoothPanel:toggle(output) end
end

function app.toggleIdle(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.idlePanel:toggle(output) end
end

function app.toggleWeather(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.weatherPanel:toggle(output) end
end

function app.togglePrayers(output)
  if not output then
    local outputs = backend:getOutputs()
    output = outputs[1]
  end
  if output then app.prayersPanel:toggle(output) end
end

-- Config entries: "name" | { "name", opt = ... } | { setup = fn, ... } (inline)
function app.normalizeSpec(raw)
  local spec
  if type(raw) == "string" then
    spec = { widget = raw }
  elseif type(raw) == "table" then
    spec = util.merge(raw)
    spec.widget = spec.widget or raw[1]
    spec[1] = nil
  else
    util.log("warn", "ignoring widget entry of type %s", type(raw))
    return nil
  end
  spec.name = spec.name or spec.widget or "inline"
  if spec.outputs then
    local set = {}
    for _, o in ipairs(spec.outputs) do set[o] = true end
    spec.outputs = set
  end
  return spec
end

local cache = {}
function app.loadWidget(spec)
  if spec.setup or spec.on and not spec.widget then
    return { setup = spec.setup, on = nil, defaults = {} } -- inline widget; spec.on applies via config handlers
  end
  local name = spec.widget
  if cache[name] ~= nil then return cache[name] or nil end
  local ok, mod = pcall(require, "widgets." .. name)
  if not ok or type(mod) ~= "table" then
    util.log("error", "widget %q failed to load: %s", tostring(name), tostring(mod))
    cache[name] = false
    return nil
  end
  cache[name] = mod
  return mod
end

local function wanted(port)
  local list = config.bar.outputs
  if not list then return true end
  for _, p in ipairs(list) do if p == port then return true end end
  return false
end

local function attach(output)
  local port = output:port()
  if not app.wallpapers[port] then
    local spec = Wallpaper.resolve(config.wallpaper, port, app.savedWallpapers)
    if spec then
      local ok, wp = pcall(Wallpaper.new, app, output, spec)
      if ok then
        app.wallpapers[port] = wp
      else
        util.log("error", "wallpaper on %s: %s", port, tostring(wp))
      end
    end
  end
  if not wanted(port) or app.bars[port] then return end
  local ok, bar = pcall(Bar.new, app, output)
  if ok then
    app.bars[port] = bar
  else
    util.log("error", "bar on %s: %s", port, tostring(bar))
  end
end

for _, output in ipairs(backend:getOutputs()) do attach(output) end
local outputConn = backend:onOutputAdded(attach)

backend:enterLoop()

-- Skip lua_close: collecting window handles after the backend is gone
-- segfaults inside libwayland (UPSTREAM.md #1).
local _ = outputConn
io.stdout:flush(); io.stderr:flush()
os.exit(0, false)
