-- Start enabled plugins and the one-panel host. Feature windows are not constructed here.
local Plugin = require("lib.plugin")
local Shell = require("lib.shell")
local Panel = require("lib.panel")
local WidgetSpec = require("lib.widget_spec")
local util = require("lib.util")

local M = {}

local function outputPort(output)
  if type(output) == "table" and output.port then return output:port() end
  return output
end

function M.start(app, configPath)
  app.pluginConfig = app.pluginConfig or {}
  app.shell = Shell.open()
  Shell.bind(app.shell, app)
  app.panel = Panel.new(app)
  local clipboard = app.shell.clipboard
  if clipboard and clipboard.setPanelOpen then
    app.panel.onOpen = function(id) if id == "clipboard" then clipboard.setPanelOpen(true) end end
    app.panel.onClose = function(id) if id == "clipboard" then clipboard.setPanelOpen(false) end end
  end
  app.plugins = (app.preferences and app.preferences.plugins)
    or Plugin.load(app.config or {}, { configPath = configPath })
  WidgetSpec.bind(app.plugins)
  app.seats = Plugin.seats(app.plugins, app.config and app.config.slots)
  for _, id in ipairs(app.plugins.order) do
    local mod = app.plugins.byId[id]
    if type(mod.start) == "function" then
      local ok, err = pcall(mod.start, app.shell)
      if not ok then util.log("error", "%s.start: %s", id, tostring(err)) end
    end
  end

  local hostWallpaper = app.setWallpaper
  function app:requestLock()
    if self.desktop then self.desktop:cancelEdit() end
    if self.levelOsd then self.levelOsd:close() end
    if self.panel then self.panel:close() end
    if self.settingsPanel and self.settingsPanel.close then self.settingsPanel:close() end
    if self.powerPanel and self.powerPanel.close then self.powerPanel:close() end
    if self.lockScreen and self.lockScreen.lock then return self.lockScreen:lock() end
    util.log("error", "no lock owner")
  end

  function app:notify(summary, body)
    local notes = self.shell and self.shell.notifications
    if notes and notes.push then notes.push({ summary = summary, body = body }) end
    local owner = self.seats and self.seats.toast
    if owner and type(owner.toast) == "function" then owner.toast(self.shell, summary, body) end
    return true
  end

  function app:setWallpaper(path, opts)
    local ok = hostWallpaper and hostWallpaper(path, opts) or false
    local owner = self.seats and self.seats.wallpaper
    if owner and type(owner.wallpaper) == "function" then
      owner.wallpaper(self.shell, path, opts)
    elseif owner and owner.wallpaper and type(owner.wallpaper.set) == "function" then
      owner.wallpaper.set(self.shell, path, opts)
    end
    return ok
  end

  local BLOCK_WHEN_LOCKED = { settings = true, power = true }
  local function toggle(id, blockWhenLocked)
    return function(output)
      if blockWhenLocked and app.isLocked and app.isLocked() then return end
      app.panel:toggle(id, output)
    end
  end
  local function pascal(id)
    return (id:gsub("^%l", string.upper):gsub("_(%l)", string.upper))
  end
  for _, id in ipairs(app.plugins.order or {}) do
    local mod = app.plugins.byId[id]
    if mod and type(mod.panel) == "table" then
      app["toggle" .. pascal(id)] = toggle(id, BLOCK_WHEN_LOCKED[id])
    end
  end
  -- Legacy alias names kept for existing keybinds and settings links.
  app.toggleAudio = app.toggleAudio or toggle("volume")
  app.toggleNightLight = app.toggleNightLight or toggle("nightlight")
  app.togglePicker = app.togglePicker or toggle("wallpaper")
  app.toggleSettings = app.toggleSettings or toggle("settings", true)
  app.togglePower = app.togglePower or toggle("power", true)
  app.toggleEmoji = app.toggleEmoji or toggle("emoji")
  app.toggleLauncher = app.toggleLauncher or toggle("launcher")
  app.toggleBrightness = app.toggleBrightness or toggle("brightness")
  app.lock = function() return app:requestLock() end
  return app
end

M.outputPort = outputPort

return M
