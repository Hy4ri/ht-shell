-- Host service calls. Plugins use these. init and configure stay on the host.
local ClockFormat = require("lib.clock_format")
local M = {}

local SERVICES = {
  "hypr", "tray", "network", "battery", "bluetooth", "idle", "weather",
  "nightlight", "prayers", "clipboard", "emoji", "launcher", "notifications",
  "audio", "brightness", "media", "power", "power_profiles", "timer",
}
local HIDDEN = { init = true, configure = true, onFeedback = true }

local function facade(mod)
  local out = {}
  if type(mod) ~= "table" then return out end
  for key, value in pairs(mod) do
    if type(value) == "function" and not HIDDEN[key] then out[key] = value end
  end
  return out
end

function M.open()
  local shell = { services = {} }
  for _, name in ipairs(SERVICES) do
    local ok, mod = pcall(require, "lib." .. name)
    shell[name] = facade(ok and mod or {})
    shell.services[name] = true
  end
  local iconsOk, icons = pcall(require, "lib.bar_icons")
  shell.icons = iconsOk and icons or {}
  local colorsOk, colors = pcall(require, "colors")
  shell.colors = colorsOk and colors or {}
  local utilOk, util = pcall(require, "lib.util")
  shell.text = utilOk and {
    truncate = util.truncate,
    formatClock = util.formatClock,
    clock = ClockFormat.text,
  } or {}
  return shell
end

function M.bind(shell, app)
  shell.system = require("lib.system_metrics").new(app.ctx and app.ctx.backend)
  shell.github = require("lib.github_notifications").new(app.ctx and app.ctx.backend)
  shell.panel = {
    toggle = function(id, output) return app.panel:toggle(id, output) end,
    close = function(id) return app.panel:close(id) end,
    openId = function() return app.panel.openId end,
    isOpen = function(id) return app.panel:isOpen(id) end,
  }
  shell.controlCenterTime = function()
    local cfg = app.config
    return ClockFormat.text(cfg.control_center and cfg.control_center.clock_format, cfg.format_24h)
  end
  shell.lock = function() return app:requestLock() end
  shell.editLockScreen = function(output) if app.lockScreen then app.lockScreen:toggleEdit(output) end end
  local function screenshotOpts(opts, mode)
    local cfg = (app.config and app.config.screenshot) or {}
    local merged = {}
    for k, v in pairs(opts or {}) do merged[k] = v end
    merged.mode = merged.mode or mode
    if merged.dir == nil then merged.dir = cfg.dir end
    if merged.filename_format == nil then merged.filename_format = cfg.filename_format end
    return merged
  end
  shell.screenshot = {
    capture = function() return app.screenshot:start() end,
    capture_focused = function(opts) return require("lib.screenshot").captureHeadless(screenshotOpts(opts, "focused")) end,
    capture_window = function(opts) return require("lib.screenshot").captureHeadless(screenshotOpts(opts, "window")) end,
    cancel = function() return app.screenshot:cancel() end,
    active = function() return app.screenshot:isActive() end,
  }
  shell.desktop = {
    edit = function(output) if app.desktop then app.desktop:toggleEdit(output) end end,
  }
  shell.bar = {
    toggle = function() return app.toggleBar() end,
    hide = function() return app.setBarsHidden(true) end,
    show = function() return app.setBarsHidden(false) end,
    hidden = function() return app.barsHidden == true end,
  }
  shell.openTrayMenu = function(output, item)
    if app.openTrayItemMenu then return app.openTrayItemMenu(output, item) end
  end
  shell.notify = function(summary, body) return app:notify(summary, body) end
  shell.wallpaper = {
    set = function(path, opts) return app:setWallpaper(path, opts) end,
    list = function()
      local Wallpaper = require("lib.wallpaper")
      local dir = app.config and app.config.wallpaper and app.config.wallpaper.dir
      return Wallpaper.listDir(dir or "~/Pictures/wallpapers")
    end,
    current = function(output)
      local port = type(output) == "table" and output.port and output:port() or output
      local wp = port and app.wallpapers and app.wallpapers[port]
      return wp and wp.spec and wp.spec.path
    end,
  }
  shell.config = function(id, key)
    local plugin = app.plugins and app.plugins.byId[id]
    if not plugin then return nil end
    return require("lib.plugin").pluginValue(plugin, key, app.pluginConfig)
  end
  shell.fonts = {
    list = function()
      local ok, fonts = pcall(require, "lib.fonts")
      return ok and fonts.families() or {}
    end,
  }
  shell.log = function(fmt, ...) require("lib.util").log("plugin", fmt, ...) end
  shell.plugins = function() return app.plugins end
  shell.outputNames = function()
    local names = {}
    for _, output in ipairs(app.ctx.backend:get_outputs()) do names[#names + 1] = output:port() end
    table.sort(names)
    return names
  end
  shell.preferences = function() return app.preferences end
  shell.saveSettings = function(values, opts)
    local Settings = require("lib.settings")
    local model = app.preferences
    if not model then return nil, "Settings are not loaded." end
    local existing, revision = Settings.read(model.path)
    if not existing then return nil, revision or "Settings file unreadable. Fix it on disk before saving." end
    local base = opts and opts.base
    if base then
      -- Apply only this editor's changes, preserving other settings in the file.
      local merged = require("lib.util").merge(existing)
      local function changed(key, value)
        if existing[key] ~= base[key] and existing[key] ~= value then
          return nil, "Settings changed since editing began. Reopen the editor and retry."
        end
        merged[key] = value
        return true
      end
      for key, value in pairs(values) do
        if value ~= base[key] then
          local ok, err = changed(key, value)
          if not ok then return nil, err end
        end
      end
      for key in pairs(base) do
        if values[key] == nil then
          local ok, err = changed(key, nil)
          if not ok then return nil, err end
        end
      end
      values = merged
    end
    local written, err, id, problems, receipt = Settings.commit(model, values, revision)
    if not written then return nil, err, id, problems end
    local applied, applyErr = xpcall(function()
      local nextConfig, nextModel, paletteChanged
      if model.buildLive then
        nextConfig, nextModel, paletteChanged = model.buildLive(receipt.values, receipt.palette)
      else
        nextConfig, nextModel = model.build(receipt.values)
      end
      app.applySettings(nextConfig, nextModel, paletteChanged)
    end, debug.traceback)
    if not applied then
      require("lib.util").log("error", "applying settings: %s", applyErr)
      return nil, "Saved, but applying failed."
    end
    return true
  end
  if shell.power and shell.power.execute then
    local execute = shell.power.execute
    shell.power.execute = function(id, opts) return execute(id, app, opts) end
  end
  return shell
end

return M
