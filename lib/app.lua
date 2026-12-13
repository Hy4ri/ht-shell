-- Compose the shared services, panels and surfaces for one shell instance.
local colors = require("colors")
local util = require("lib.util")
local Font = require("lib.font")
local theme = require("lib.theme")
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
local powerProfiles = require("lib.power_profiles")
local timer = require("lib.timer")
local Bar = require("lib.bar")
local Desktop = require("lib.desktop")
local LevelOsd = require("lib.level_osd")
local SystemFeedback = require("lib.system_feedback")
local Wallpaper = require("lib.wallpaper")
local Palette = require("lib.palette")
local WallpaperPalette = require("lib.wallpaper_palette")
local Rotation = require("lib.wallpaper_rotation")
local WidgetSpec = require("lib.widget_spec")

-- Host surfaces. Feature panels are plugins; lib/panel.lua opens the existing
-- window module when one still exists for that id.
local surfaces = {
  { "trayMenu", require("lib.tray_menu") },
  { "notificationToasts", require("lib.notification_toasts") },
  { "lockScreen", require("lib.lockscreen") },
  { "screenshot", require("lib.screenshot") },
}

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
  brightness.init(backend, config.brightness, function() return hypr.state and hypr.state.focused end)
  media.init(backend)
  power.init(backend)
  powerProfiles.init(backend)
  timer.init(backend)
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
    local spec = Wallpaper.resolve(config.wallpaper, port, app.savedWallpapers, Rotation.interval(config.wallpaper) > 0)
    if spec then
      local ok, wp = pcall(Wallpaper.new, app, output, spec)
      if ok then
        app.wallpapers[port] = wp
      else
        util.log("error", "wallpaper on %s: %s", port, tostring(wp))
      end
    end
  end
  app.desktop:attach(output)
  if app.barsHidden or not wanted(port) or app.bars[port] then return end
  local ok, bar = pcall(Bar.new, app, output)
  if ok then
    app.bars[port] = bar
  else
    util.log("error", "bar on %s: %s", port, tostring(bar))
  end
end

local function mountOutputs(app)
  local backend = app.ctx.backend
  for _, output in ipairs(backend:get_outputs()) do attachOutput(app, output) end
  app.wallpaperRotation:sync()
  app.syncWallpaperPalette()
  app.outputConnection = backend:on_output_added(function(output)
    attachOutput(app, output)
    app.wallpaperRotation:sync()
    app.syncWallpaperPalette()
    app.notificationToasts:sync(notifications.get())
    nightlight.reapply()
    brightness.rescan(true)
  end)
end

local M = {}

-- Text builders copy the palette font family when they are created, so a font
-- change must re-apply the var before the bar is rebuilt.
local function paletteDefaultFont(palette)
  if not palette or not palette.var then return "Sans Serif" end
  local ok, family = pcall(function() return palette:var("font_family") end)
  if ok and type(family) == "string" and family ~= "" then return family end
  return "Sans Serif"
end

local function applyFont(palette, defaultFamily, font)
  if not palette or not palette.set_var then return end
  local description = Font.description(defaultFamily, font)
  pcall(function() palette:set_var("font_family", description) end)
end

local function applyPalette(palette, ht, radius)
  if not palette or not palette.set_color or not ht then return end
  local map = {
    background = colors.bg,
    base = colors.bg_deep,
    alternate_base = colors.surface,
    text = colors.fg,
    bright_text = colors.fg,
    link_text = colors.accent,
    accent = colors.accent,
    accent_secondary = colors.accent,
  }
  for name, hex in pairs(map) do
    local c = util.hex(ht, hex)
    if c then pcall(function() palette:set_color(name, c) end) end
  end
  if palette.set_var then
    pcall(function()
      palette:set_var("big_rounding", radius)
      palette:set_var("small_rounding", radius)
      palette:set_var("font_size", 14)
      palette:set_var("small_font_size", 12)
      palette:set_var("h3_size", 16)
    end)
  end
end

function M.start(ht, backend, config, trace, preferences)
  local palette = backend:get_palette()
  local defaultFont = paletteDefaultFont(palette)
  applyPalette(palette, ht, theme.from(config))
  applyFont(palette, defaultFont, config.font)
  local ctx = {
    ht = ht,
    backend = backend,
    palette = palette,
    defaultFont = defaultFont,
    colors = colors,
    rounding = theme.from(config),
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
    barsHidden = false,
    wallpapers = {},
    savedWallpapers = config.wallpaper.persist ~= false and Wallpaper.loadState() or { outputs = {} },
    normalizeSpec = WidgetSpec.normalize,
    loadWidget = WidgetSpec.load,
  }
  for _, entry in ipairs(surfaces) do
    local field, class = entry[1], entry[2]
    app[field] = class.new(app)
  end

  app.levelOsd = LevelOsd.new(app)

  local function followsWallpaper()
    local prefs = app.preferences
    return prefs and prefs.palette and prefs.palette.id == "wallpaper"
  end

  local sampleWallpaper = WallpaperPalette.new(backend, function(path, variant, theme, warning)
    if not followsWallpaper() or WallpaperPalette.source(app.wallpapers) ~= path then return end
    local model = app.preferences
    if model.palette.variant ~= variant then return end
    local previous = model.palette.wallpaper
    local selection = Palette.selection(model.saved, model.path, {}, true, {
      colors = theme or (previous and previous.colors), warning = warning, variant = model.palette.variant,
    })
    local config, prefs, changed = model.buildLive(model.saved, selection)
    app.applySettings(config, prefs, changed)
  end)
  local syncQueued
  function app.syncWallpaperPalette()
    if not followsWallpaper() then sampleWallpaper(false); return end
    if syncQueued then return end
    syncQueued = true
    backend:add_timer(1, function()
      syncQueued = false
      if followsWallpaper() then sampleWallpaper(WallpaperPalette.source(app.wallpapers), app.preferences.palette.variant) end
    end)
  end

  function app.openTrayItemMenu(output, item)
    output = output or backend:get_outputs()[1]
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
    if ok then app.syncWallpaperPalette() end
    return ok
  end

  app.wallpaperRotation = Rotation.new(app, app.setWallpaper)

  -- Hide or show every bar without touching the wallpaper or panel surfaces.
  function app.setBarsHidden(hidden)
    hidden = hidden == true
    if app.barsHidden == hidden then return true end
    app.barsHidden = hidden
    if hidden then
      if app.panel then app.panel:close() end
      for _, bar in pairs(app.bars) do bar:destroy() end
    else
      for _, output in ipairs(backend:get_outputs()) do attachOutput(app, output) end
    end
    return true
  end

  function app.toggleBar()
    return app.setBarsHidden(not app.barsHidden)
  end

  local function changed(a, b)
    if a == b then return false end
    if type(a) ~= "table" or type(b) ~= "table" then return true end
    for k, v in pairs(a) do if changed(v, b[k]) then return true end end
    for k in pairs(b) do if a[k] == nil then return true end end
    return false
  end

  function app.applySettings(nextConfig, model, paletteChanged)
    local old = app.config
    local fontChanged = changed(old.font or {}, nextConfig.font or {})
    local rebuildBar = paletteChanged or old.rounding ~= nextConfig.rounding
      or old.format_24h ~= nextConfig.format_24h
      or changed(old.bar, nextConfig.bar) or changed(old.style, nextConfig.style)
      or changed(old.events, nextConfig.events) or changed(old.layout, nextConfig.layout)
      or fontChanged
    local rebuildDesktop = paletteChanged or fontChanged or old.rounding ~= nextConfig.rounding
      or old.format_24h ~= nextConfig.format_24h or changed(old.desktop, nextConfig.desktop)
    local rebuildWallpaper = false
    for _, key in ipairs({"enabled", "path", "fit", "namespace", "outputs", "persist"}) do
      if changed(old.wallpaper[key], nextConfig.wallpaper[key]) then rebuildWallpaper = true; break end
    end
    local startRotation = Rotation.interval(old.wallpaper) == 0 and Rotation.interval(nextConfig.wallpaper) > 0
    if paletteChanged then
      app.panel:refreshColors()
      app.trayMenu:close()
      app.levelOsd:close()
    end
    if rebuildBar then
      for _, bar in pairs(app.bars) do bar:destroy() end
    end
    if rebuildWallpaper then
      for _, wp in pairs(app.wallpapers) do wp:destroy() end
      if nextConfig.wallpaper.persist == false then app.savedWallpapers = {outputs = {}}
      elseif old.wallpaper.persist == false then app.savedWallpapers = Wallpaper.loadState() end
    elseif old.wallpaper.background ~= nextConfig.wallpaper.background then
      -- A palette change must not replace an in-memory rotated wallpaper.
      for port, wp in pairs(app.wallpapers) do
        local per = nextConfig.wallpaper.outputs and nextConfig.wallpaper.outputs[port]
        wp:setBackground(type(per) == "table" and per.background or nextConfig.wallpaper.background)
      end
    end

    app.config, app.preferences = nextConfig, model
    if nextConfig.osd.enabled == false or changed(old.osd, nextConfig.osd) then app.levelOsd:close() end
    ctx.style, ctx.events = nextConfig.style, nextConfig.events
    ctx.rounding = theme.from(nextConfig)
    applyPalette(ctx.palette, ht, ctx.rounding)
    ctx.format24h = nextConfig.format_24h == true
    ctx.nativeTooltips = nextConfig.bar.native_tooltips == true
    if fontChanged then
      applyFont(ctx.palette, ctx.defaultFont, nextConfig.font)
    end

    -- Update existing services instead of reconnecting buses or duplicating watches.
    if changed(old.hypr, nextConfig.hypr) then hypr.configure(nextConfig.hypr.poll_ms) end
    for _, entry in ipairs({
      {"weather", weather}, {"prayers", prayers}, {"nightlight", nightlight},
      {"clipboard", clipboard}, {"emoji", emoji}, {"launcher", launcher},
      {"notifications", notifications}, {"audio", audio}, {"brightness", brightness}, {"idle", idle},
    }) do
      local name, service = table.unpack(entry)
      if changed(old[name], nextConfig[name]) then service.configure(nextConfig[name], old[name]) end
    end
    if paletteChanged then app.notificationToasts:closeWindows() end
    if changed(old.notifications, nextConfig.notifications) or changed(old.bar, nextConfig.bar) then
      app.notificationToasts:configure()
    elseif paletteChanged then
      app.notificationToasts:sync(notifications.get())
    end

    if changed(old.lock, nextConfig.lock) then app.lockScreen:configure() end
    if rebuildDesktop then app.desktop:reconfigure() end
    if rebuildBar or rebuildWallpaper or rebuildDesktop or startRotation then
      for _, output in ipairs(backend:get_outputs()) do attachOutput(app, output) end
    end
    app.wallpaperRotation:sync()
    app.syncWallpaperPalette()
  end

  function app.isLocked()
    return app.lockScreen:isLocked()
  end

  require("lib.plugin_host").start(app)
  app.desktop = Desktop.new(app)
  app.desktop:observe(hypr)
  app.lockScreen:observe(hypr)
  SystemFeedback.start(app, { audio = audio, brightness = brightness, network = network, bluetooth = bluetooth },
    function() return hypr.state and hypr.state.focused end)
  mountOutputs(app)
  idle.startActions(backend, config.idle, {
    lock = function()
      if not app.lockScreen:canAuthenticate() then
        util.log("warn", "idle: skipping automatic lock: authentication helper unavailable")
      elseif not app.lock() then
        util.log("warn", "idle: automatic lock request failed")
      end
    end,
    dim = brightness.beginIdleDim,
    restore = brightness.endIdleDim,
  })
  return app
end

return M
