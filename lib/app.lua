-- Compose the shared services, panels and surfaces for one shell instance.
local colors = require("colors")
local util = require("lib.util")
local hypr = require("lib.hypr")
local tray = require("lib.tray")
local network = require("lib.network")
local battery = require("lib.battery")
local bluetooth = require("lib.bluetooth")
local idle = require("lib.idle")
local nightlight = require("lib.nightlight")
local weather = require("lib.weather")
local prayers = require("lib.prayers")
local clipboard = require("lib.clipboard")
local emoji = require("lib.emoji")
local launcher = require("lib.launcher")
local notifications = require("lib.notifications")
local audio = require("lib.audio")
local brightness = require("lib.brightness")
local media = require("lib.media")
local power = require("lib.power")
local Bar = require("lib.bar")
local Wallpaper = require("lib.wallpaper")
local WidgetSpec = require("lib.widget_spec")

-- { app field, constructor, toggle action, prefer focused output }
local panels = {
  { "picker", require("lib.picker"), "togglePicker" },
  { "trayMenu", require("lib.tray_menu") },
  { "networkPanel", require("lib.network_panel"), "toggleNetwork" },
  { "batteryPanel", require("lib.battery_panel"), "toggleBattery" },
  { "bluetoothPanel", require("lib.bluetooth_panel"), "toggleBluetooth" },
  { "idlePanel", require("lib.idle_panel"), "toggleIdle" },
  { "nightLightPanel", require("lib.nightlight_panel"), "toggleNightLight" },
  { "weatherPanel", require("lib.weather_panel"), "toggleWeather" },
  { "prayersPanel", require("lib.prayers_panel"), "togglePrayers" },
  { "clipboardPanel", require("lib.clipboard_panel"), "toggleClipboard" },
  { "emojiPanel", require("lib.emoji_panel"), "toggleEmoji", true },
  { "launcherPanel", require("lib.launcher_panel"), "toggleLauncher", true },
  { "notificationPanel", require("lib.notification_panel"), "toggleNotifications" },
  { "notificationToasts", require("lib.notification_toasts") },
  { "lockScreen", require("lib.lockscreen") },
  { "audioPanel", require("lib.audio_panel"), "toggleAudio", true },
  { "brightnessPanel", require("lib.brightness_panel"), "toggleBrightness", true },
  { "mediaPanel", require("lib.media_panel"), "toggleMedia" },
  { "settingsPanel", require("lib.settings_panel") },
  { "powerPanel", require("lib.power_panel") },
}

local function resolveOutput(backend, explicit, preferFocused)
  if explicit then return explicit end
  local outputs = backend:getOutputs()
  local focused = preferFocused and hypr.state and hypr.state.focused
  if focused and focused ~= "" then
    for _, output in ipairs(outputs) do
      if output:port() == focused then return output end
    end
  end
  return outputs[1]
end

local function startServices(backend, ctx, config)
  hypr.init(backend, config.hypr.poll_ms)
  tray.init(backend)
  network.init(backend)
  battery.init(backend)
  bluetooth.init(backend)
  idle.init(backend)
  weather.init(backend, config.weather)
  nightlight.init(backend, config.nightlight)
  prayers.init(backend, config.prayers)
  clipboard.init(backend, config.clipboard)
  emoji.init(backend, config.emoji)
  launcher.init(backend, config.launcher)
  notifications.init(backend, config.notifications)
  audio.init(ctx, config.audio)
  brightness.init(backend, config.brightness)
  media.init(backend)
  power.init(backend)
end

local function attachOutput(app, output)
  local config = app.config
  local function wanted(port)
    local list = config.bar.outputs
    if not list then return true end
    for _, p in ipairs(list) do if p == port then return true end end
    return false
  end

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

local function mountOutputs(app)
  local backend = app.ctx.backend
  for _, output in ipairs(backend:getOutputs()) do attachOutput(app, output) end
  app.outputConnection = backend:onOutputAdded(function(output)
    attachOutput(app, output)
    nightlight.reapply()
    brightness.rescan(true)
  end)
end

local M = {}

function M.start(ht, backend, config, trace, preferences)
  local ctx = {
    ht = ht,
    backend = backend,
    palette = backend:getPalette(),
    colors = colors,
    style = config.style,
    events = config.events,
    trace = trace,
    nativeTooltips = config.bar.native_tooltips == true,
    format24h = config.format_24h == true,
  }

  startServices(backend, ctx, config)
  math.randomseed(os.time())

  local app = {
    ctx = ctx,
    config = config,
    preferences = preferences,
    bars = {},
    wallpapers = {},
    savedWallpapers = config.wallpaper.persist ~= false and Wallpaper.loadState() or { outputs = {} },
    normalizeSpec = WidgetSpec.normalize,
    loadWidget = WidgetSpec.load,
  }
  for _, entry in ipairs(panels) do
    local field, class, toggle, preferFocused = table.unpack(entry, 1, 4)
    app[field] = class.new(app)
    if toggle then
      app[toggle] = function(output)
        output = resolveOutput(backend, output, preferFocused)
        if output then app[field]:toggle(output) end
      end
    end
  end

  function app.openTrayItemMenu(output, item)
    output = resolveOutput(backend, output)
    if output and item then app.trayMenu:toggleItemMenu(output, item) end
  end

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
      if ok and app.config.wallpaper.persist ~= false and opts.persist ~= false then
        app.savedWallpapers.outputs[opts.output] = { path = resolved, fit = opts.fit or (wp and wp.spec.fit) }
        Wallpaper.saveState(app.savedWallpapers)
      end
    else
      for _, wp in pairs(app.wallpapers) do
        if wp:set(resolved, opts.fit) then ok = true end
      end
      if ok and app.config.wallpaper.persist ~= false and opts.persist ~= false then
        app.savedWallpapers.default = { path = resolved, fit = opts.fit }
        app.savedWallpapers.outputs = {}
        Wallpaper.saveState(app.savedWallpapers)
      end
    end
    return ok
  end

  local function changed(a, b)
    if a == b then return false end
    if type(a) ~= "table" or type(b) ~= "table" then return true end
    for k, v in pairs(a) do if changed(v, b[k]) then return true end end
    for k in pairs(b) do if a[k] == nil then return true end end
    return false
  end

  function app.applySettings(nextConfig, model)
    local old = app.config
    local rebuildBar = old.format_24h ~= nextConfig.format_24h
      or changed(old.bar, nextConfig.bar) or changed(old.style, nextConfig.style)
      or changed(old.events, nextConfig.events) or changed(old.layout, nextConfig.layout)
    local rebuildWallpaper = changed(old.wallpaper, nextConfig.wallpaper)
    if rebuildBar then
      for _, bar in pairs(app.bars) do bar:destroy() end
    end
    if rebuildWallpaper then
      for _, wp in pairs(app.wallpapers) do wp:destroy() end
      if nextConfig.wallpaper.persist == false then app.savedWallpapers = {outputs = {}}
      elseif old.wallpaper.persist == false then app.savedWallpapers = Wallpaper.loadState() end
    end

    app.config, app.preferences = nextConfig, model
    ctx.style, ctx.events = nextConfig.style, nextConfig.events
    ctx.format24h = nextConfig.format_24h == true
    ctx.nativeTooltips = nextConfig.bar.native_tooltips == true

    -- Update existing services instead of reconnecting buses or duplicating watches.
    if changed(old.hypr, nextConfig.hypr) then hypr.configure(nextConfig.hypr.poll_ms) end
    for _, entry in ipairs({
      {"weather", weather}, {"prayers", prayers}, {"nightlight", nightlight},
      {"clipboard", clipboard}, {"emoji", emoji}, {"launcher", launcher},
      {"notifications", notifications}, {"audio", audio}, {"brightness", brightness},
    }) do
      local name, service = table.unpack(entry)
      if changed(old[name], nextConfig[name]) then service.configure(nextConfig[name], old[name]) end
    end
    if changed(old.notifications, nextConfig.notifications) or changed(old.bar, nextConfig.bar) then
      app.notificationToasts:configure()
    end

    if rebuildBar or rebuildWallpaper then
      for _, output in ipairs(backend:getOutputs()) do attachOutput(app, output) end
    end
  end

  function app.toggleSettings(output)
    if app.isLocked() then return end
    output = resolveOutput(backend, output, true)
    if output then app.settingsPanel:toggle(output) end
  end

  function app.togglePower(output)
    if app.isLocked() then return end
    output = resolveOutput(backend, output, true)
    if output then app.powerPanel:toggle(output) end
  end

  function app.lock()
    app.settingsPanel:close()
    app.powerPanel:close()
    return app.lockScreen:lock()
  end

  function app.isLocked()
    return app.lockScreen:isLocked()
  end

  mountOutputs(app)
  return app
end

return M
