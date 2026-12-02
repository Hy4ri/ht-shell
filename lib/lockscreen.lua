-- Lock screen: Wayland ext-session-lock-v1 lock surfaces using the active wallpaper,
-- a centered clock, and a password input bar underneath.
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local Wallpaper = require("lib.wallpaper")

local okAuth, auth = pcall(require, "auth")
if not okAuth then auth = nil end

local LockScreen = {}
LockScreen.__index = LockScreen

local KEY_ESCAPE   = 0xff1b
local KEY_RETURN   = 0xff0d
local KEY_KP_ENTER = 0xff8d

local function fitModes(ht)
  return {
    stretch = ht.IMAGE_FIT_MODE_STRETCH or 0,
    cover   = ht.IMAGE_FIT_MODE_COVER   or 1,
    contain = ht.IMAGE_FIT_MODE_CONTAIN or 2,
    tile    = ht.IMAGE_FIT_MODE_TILE    or 3,
  }
end

local function cancelTimer(t)
  if t then pcall(function() t:cancel() end) end
end

local function formatClockNow(use24h)
  return util.formatClock(os.date("%H:%M"), use24h == true)
end

function LockScreen.new(app)
  local self = setmetatable({
    app = app,
    ctx = app.ctx,
    locked = false,
    lockState = nil,
    lockConn = nil,
    outputConn = nil,
    surfaces = {},
    password = "",
    verifying = false,
    authFailed = false,
    authPid = nil,
    authGen = 0,
    clockTimer = nil,
    authTimer = nil,
    statusTimer = nil,
    autoUnlockTimer = nil,
  }, LockScreen)
  return self
end

function LockScreen:canAuthenticate()
  return auth ~= nil and auth.available() == true
end

function LockScreen:isLocked()
  return self.locked == true
end

function LockScreen:cfg()
  return (self.app.config and self.app.config.lock) or {}
end

function LockScreen:use24h()
  local cfg = self:cfg()
  if cfg.format_24h ~= nil then return cfg.format_24h == true end
  return self.app.config and self.app.config.format_24h == true
end

function LockScreen:resolveWallpaperSpec(port)
  local wp = self.app.wallpapers and self.app.wallpapers[port]
  if wp and wp.spec then return wp.spec end
  return Wallpaper.resolve(self.app.config.wallpaper, port, self.app.savedWallpapers)
end

function LockScreen:setStatus(msg, isError)
  local ht = self.ctx.ht
  local col = util.hex(ht, isError and colors.error or colors.muted)
  local text = (msg and msg ~= "") and msg or " "
  for _, surf in ipairs(self.surfaces) do
    if surf.statusTxt then
      pcall(function()
        surf.statusTxt:rebuild():text(text):color(function() return col end):commence()
      end)
    end
  end
end

function LockScreen:updateInputBorders()
  local ht = self.ctx.ht
  local col = util.hex(ht, self.authFailed and colors.accent or colors.border)
  for _, surf in ipairs(self.surfaces) do
    if surf.inputBox then
      pcall(function()
        surf.inputBox:rebuild():border_color(function() return col end):commence()
      end)
    end
  end
end

function LockScreen:clearInput()
  self.password = ""
  for _, surf in ipairs(self.surfaces) do
    if surf.textbox then
      pcall(function() surf.textbox:set_text("") end)
    end
  end
end

function LockScreen:focusPrimary()
  local first = self.surfaces[1]
  if first and first.textbox then
    pcall(function() first.textbox:focus(true) end)
  end
end

function LockScreen:updateClock()
  if not self.locked then return end
  local cfg = self:cfg()
  local timeStr = formatClockNow(self:use24h())
  local dateStr = os.date(cfg.date_format or "%A, %d %B")
  for _, surf in ipairs(self.surfaces) do
    if surf.clockTxt then
      pcall(function() surf.clockTxt:rebuild():text(timeStr):commence() end)
    end
    if surf.dateTxt then
      pcall(function() surf.dateTxt:rebuild():text(dateStr):commence() end)
    end
  end
end

function LockScreen:scheduleClockTick()
  cancelTimer(self.clockTimer)
  self.clockTimer = nil
  if not self.locked then return end
  self.clockTimer = self.ctx.backend:add_timer(1000, function()
    if not self.locked then return end
    self:updateClock()
    self:scheduleClockTick()
  end)
end

function LockScreen:submit()
  if not self.locked or self.verifying then return end
  local pw = self.password or ""
  if pw == "" then return end

  if not self:canAuthenticate() then
    self.authFailed = true
    self:updateInputBorders()
    self:setStatus("Auth helper unavailable", true)
    util.log("error", "lockscreen: auth.so or unix_chkpwd unavailable")
    return
  end

  local pid, err = auth.start(pw)
  if not pid then
    self.authFailed = true
    self:updateInputBorders()
    self:setStatus("Auth error: " .. tostring(err), true)
    return
  end

  self.verifying = true
  self.authFailed = false
  self.authPid = pid
  self.authGen = self.authGen + 1
  local gen = self.authGen

  cancelTimer(self.statusTimer)
  self.statusTimer = nil
  self:updateInputBorders()
  self:setStatus("Checking...", false)

  local function pollAuth()
    if not self.locked or gen ~= self.authGen or not self.authPid then return end
    local res = auth.poll(self.authPid)
    if res == "pending" then
      self.authTimer = self.ctx.backend:add_timer(50, pollAuth)
      return
    end

    self.authTimer = nil
    self.authPid = nil
    self.verifying = false

    if res == "ok" then
      self:unlock()
      return
    end

    -- Auth failed: show feedback, clear input, re-focus for immediate retry.
    self.authFailed = true
    self:updateInputBorders()
    self:clearInput()
    self:setStatus("Wrong password", true)
    self:focusPrimary()

    cancelTimer(self.statusTimer)
    self.statusTimer = self.ctx.backend:add_timer(3000, function()
      if not self.locked or self.verifying then return end
      self.statusTimer = nil
      self.authFailed = false
      self:updateInputBorders()
      self:setStatus("", false)
    end)
  end

  self.authTimer = self.ctx.backend:add_timer(50, pollAuth)
end

function LockScreen:removeSurface(surf)
  for i = #self.surfaces, 1, -1 do
    if self.surfaces[i] == surf then
      table.remove(self.surfaces, i)
      break
    end
  end
  if surf.conns then
    for _, c in ipairs(surf.conns) do pcall(function() c:disconnect() end) end
    surf.conns = {}
  end
  if surf.win and not surf.closed then
    surf.closed = true
    pcall(function() surf.win:close() end)
  end
end

function LockScreen:createSurface(output)
  if not self.locked or not output then return end
  local ht = self.ctx.ht
  local cfg = self:cfg()
  local port = output:port()
  local spec = self:resolveWallpaperSpec(port)

  local win = ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LOCK_SURFACE)
    :preferred_output(output)
    :commence()
  if not win then
    util.log("error", "lockscreen: failed to create lock surface on %s", tostring(port))
    return
  end

  local surf = {
    output = output,
    port = port,
    win = win,
    conns = {},
    closed = false,
  }

  local root = win:root()

  -- 1. Same wallpaper as desktop (fallback background + image).
  -- Full-bleed layers stay square; the shell's one radius is config.rounding.
  local bgCol = util.hex(ht, (spec and spec.background) or colors.bg) or util.hex(ht, colors.bg_deep)
  local bg = ht.RectangleBuilder.begin()
    :color(function() return bgCol end)
    :border_thickness(0)
    :rounding(0)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  root:add_child(bg)

  if spec and spec.path and Wallpaper.fileReadable(spec.path) then
    local modes = fitModes(ht)
    local fit_mode = modes[spec.fit or "cover"] or modes.cover
    local img = ht.ImageBuilder.begin()
      :path(spec.path)
      :fit_mode(fit_mode)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    bg:add_child(img)
  end

  -- 2. Subtle dark scrim for crisp clock/input legibility over any wallpaper.
  local scrimCol = util.hex(ht, colors.scrim)
  local scrim = ht.RectangleBuilder.begin()
    :color(function() return scrimCol end)
    :border_thickness(0)
    :rounding(0)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  root:add_child(scrim)

  -- 3. Centered column: clock in the middle, date underneath, input bar under it.
  local col = ht.ColumnLayoutBuilder.begin()
    :gap(12)
    :size(ht.dynamic_size(ht.HT_SIZE_AUTO, ht.HT_SIZE_AUTO, 0, 0))
    :commence()
  col:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  col:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  root:add_child(col)

  local clockCol = util.hex(ht, colors.fg)
  local clockTxt = ht.TextBuilder.begin()
    :text(formatClockNow(self:use24h()))
    :color(function() return clockCol end)
    :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, cfg.clock_size or 96))
    :align(ht.HT_FONT_ALIGN_CENTER)
    :commence()
  clockTxt:set_position_flag(ht.HT_POSITION_FLAG_HCENTER, true)
  col:add_child(clockTxt)
  surf.clockTxt = clockTxt

  if cfg.show_date ~= false then
    local dateCol = util.hex(ht, colors.sec_fg)
    local dateTxt = ht.TextBuilder.begin()
      :text(os.date(cfg.date_format or "%A, %d %B"))
      :color(function() return dateCol end)
      :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, cfg.date_size or 18))
      :align(ht.HT_FONT_ALIGN_CENTER)
      :commence()
    dateTxt:set_position_flag(ht.HT_POSITION_FLAG_HCENTER, true)
    col:add_child(dateTxt)
    surf.dateTxt = dateTxt
  end

  local spacer = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 1, 14))
    :commence()
  col:add_child(spacer)

  local inputW = cfg.input_width or 320
  local inputH = cfg.input_height or 44
  local inputBg = util.hex(ht, colors.bg_deep)
  local inputBorder = util.hex(ht, colors.border)

  local inputBox = ht.RectangleBuilder.begin()
    :color(function() return inputBg end)
    :border_color(function() return inputBorder end)
    :border_thickness(1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, inputW, inputH))
    :commence()
  inputBox:set_position_flag(ht.HT_POSITION_FLAG_HCENTER, true)
  col:add_child(inputBox)
  surf.inputBox = inputBox

  local tbBuilder = ht.TextboxBuilder.begin()
    :placeholder(cfg.placeholder or "Password...")
    :default_text("")
    :multiline(false)
    :on_text_edited(function(_, txt)
      self.password = txt or ""
      if self.authFailed and self.password ~= "" then
        self.authFailed = false
        self:updateInputBorders()
        self:setStatus("", false)
      end
    end)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, inputW - 16, inputH - 10))
  pcall(function() tbBuilder = tbBuilder:password(true) end)
  pcall(function() tbBuilder = tbBuilder:eye_icon(false) end)
  local textbox = tbBuilder:commence()
  textbox:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  textbox:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  inputBox:add_child(textbox)
  surf.textbox = textbox

  -- Clicking anywhere on the lock surface returns focus to its password input.
  scrim:set_receives_mouse(true)
  scrim:set_mouse_button(function(_, down)
    if down and surf.textbox then
      pcall(function() surf.textbox:focus(true) end)
    end
  end)

  local mutedCol = util.hex(ht, colors.muted)
  local statusTxt = ht.TextBuilder.begin()
    :text(" ")
    :color(function() return mutedCol end)
    :font_size(ht.font_size(ht.HT_FONT_SMALL))
    :align(ht.HT_FONT_ALIGN_CENTER)
    :commence()
  statusTxt:set_position_flag(ht.HT_POSITION_FLAG_HCENTER, true)
  col:add_child(statusTxt)
  surf.statusTxt = statusTxt

  surf.conns[#surf.conns + 1] = win:on_keyboard_key(function(ev)
    if not ev or not ev.down then return end
    if ev.xkb_keysym == KEY_RETURN or ev.xkb_keysym == KEY_KP_ENTER then
      self:submit()
    elseif ev.xkb_keysym == KEY_ESCAPE then
      if not self.verifying then
        self.authFailed = false
        self:updateInputBorders()
        self:clearInput()
        self:setStatus("", false)
      end
    end
  end)

  surf.conns[#surf.conns + 1] = win:on_close_request(function()
    self:removeSurface(surf)
  end)

  self.surfaces[#self.surfaces + 1] = surf
  win:open()
  pcall(function() textbox:focus(true) end)
end

function LockScreen:cleanup()
  self.locked = false
  self.verifying = false
  self.authFailed = false
  self.password = ""
  self.authGen = self.authGen + 1

  cancelTimer(self.clockTimer);      self.clockTimer = nil
  cancelTimer(self.authTimer);       self.authTimer = nil
  cancelTimer(self.statusTimer);     self.statusTimer = nil
  cancelTimer(self.autoUnlockTimer); self.autoUnlockTimer = nil

  if self.authPid and auth then
    pcall(auth.cancel, self.authPid)
    self.authPid = nil
  end

  if self.outputConn then
    pcall(function() self.outputConn:disconnect() end)
    self.outputConn = nil
  end
  if self.lockConn then
    pcall(function() self.lockConn:disconnect() end)
    self.lockConn = nil
  end

  for i = #self.surfaces, 1, -1 do
    self:removeSurface(self.surfaces[i])
  end
  self.surfaces = {}

  -- Drop SessionLockState and collect so hyprtoolkit's weak pointer expires for future locks.
  self.lockState = nil
  collectgarbage("collect")
end

function LockScreen:unlock()
  if self.lockState then
    local ls = self.lockState
    self.lockState = nil
    pcall(function() ls:unlock() end)
    ls = nil
  end
  self:cleanup()
end

function LockScreen:lock()
  if self.locked then return true end
  -- Ensure any previous SessionLockState userdata is collected before re-acquiring.
  collectgarbage("collect")
  local backend = self.ctx.backend
  local acquire = backend.acquire_session_lock
  if not acquire then
    util.log("error", "lockscreen: backend has no acquire_session_lock method")
    return false
  end

  local lockState, err = acquire(backend)
  if not lockState then
    util.log("error", "lockscreen: acquire_session_lock failed (%s)", tostring(err))
    return false
  end

  self.locked = true
  self.lockState = lockState
  self.password = ""
  self.verifying = false
  self.authFailed = false

  self.lockConn = lockState:on_finished(function()
    self:cleanup()
  end)

  self.outputConn = backend:on_output_added(function(output)
    if self.locked then self:createSurface(output) end
  end)

  for _, output in ipairs(backend:get_outputs()) do
    self:createSurface(output)
  end

  self:scheduleClockTick()

  -- Optional safety failsafe for automated testing (only when explicitly set in env).
  local autoSec = tonumber(os.getenv("HT_LOCK_AUTO_UNLOCK_SEC") or "")
  if autoSec and autoSec > 0 then
    self.autoUnlockTimer = backend:add_timer(math.floor(autoSec * 1000), function()
      if self.locked then self:unlock() end
    end)
  end

  return true
end

return LockScreen
