-- Wayland ext-session-lock-v1 surfaces and the unlocked lock layout editor.
local ClockFormat = require("lib.clock_format")
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local Wallpaper = require("lib.wallpaper")
local Store = require("lib.desktop_layout")
local Layout = require("lib.lock_layout")
local View = require("lib.lock_view")
local battery = require("lib.battery")
local weather = require("lib.weather")
local prayers = require("lib.prayers")

local okAuth, auth = pcall(require, "auth")
if not okAuth then auth = nil end

local LockScreen = {
  layoutTitle = "Lock screen layout", editTitle = "Edit lock screen", editorClass = "ht-lock-editor",
  areaLabel = "lock screen", resetLabel = "Reset to defaults",
}
LockScreen.__index = LockScreen

local KEY_ESCAPE   = 0xff1b
local KEY_RETURN   = 0xff0d
local KEY_KP_ENTER = 0xff8d

local function cancelTimer(t)
  if t then pcall(function() t:cancel() end) end
end

function LockScreen.new(app)
  local path = app.preferences and app.preferences.path
  path = path and path .. ".lock"
  local saved, err
  if path then
    saved, err = Store.read(path)
    if not saved then util.log("warn", "lock layouts: %s", tostring(err)) end
  end
  local self = setmetatable({
    app = app,
    ctx = app.ctx,
    path = path,
    saved = saved or {},
    definitions = Layout.definitions(app.config and app.config.lock or {}),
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
    widgetTimer = nil,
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

function LockScreen:rectangles(port, useConfig, area)
  local saved
  if not useConfig then saved = self.saved[port] end
  return Layout.rectangles(self:cfg(), self.definitions, area, saved)
end

function LockScreen:save(output, rects)
  if not self.path then return nil, "Lock settings path is unavailable." end
  local port = output:port()
  local written, err = Store.write(self.path, port, rects)
  if not written then return nil, err end
  self.saved[port] = rects
  return true
end

function LockScreen:cancelEdit()
  local editor = self.editor
  self.editor = nil
  if editor then editor:close() end
end

function LockScreen:observe(hypr)
  self.hypr = hypr
  self.unsubscribe = hypr.subscribe(function(st)
    local editor = self.editor
    if not editor then return end
    local area = Layout.area((st.output_sizes or {})[editor.port])
    if not area or area.w ~= editor.area.w or area.h ~= editor.area.h then self:cancelEdit() end
  end)
end

function LockScreen:configure()
  self:cancelEdit()
  self.definitions = Layout.definitions(self:cfg())
end

function LockScreen:toggleEdit(output)
  require("lib.layout_editor").toggle(self, self.app.desktop, output, self.hypr, Layout.area)
end

function LockScreen:widgetText(id)
  if id == "clock" then
    return ClockFormat.text(self:cfg().clock_format, self:use24h())
  elseif id == "date" then
    local format = self:cfg().date_format
    if format then
      local ok, text = pcall(os.date, format)
      if ok then return text end
    end
    return os.date("%A, %d %B")
  elseif id == "battery" then
    local st = battery.get()
    local device = (st.laptop and st.laptop[1]) or st.primary
    return device and type(device.percentage) == "number" and ("Battery · %d%%"):format(math.floor(device.percentage))
      or "No battery detected"
  elseif id == "weather" then
    local st = weather.get()
    local current = st.current
    if current and current.temp_c then
      local temp = weather.formatTemp(current.temp_c, st.units)
      return current.label and current.label ~= "" and (temp .. " · " .. current.label) or temp
    end
    return "Weather unavailable"
  elseif id == "prayers" then
    local nextPrayer = prayers.get().next_prayer
    if nextPrayer and nextPrayer.name and nextPrayer.remaining_sec then
      return nextPrayer.name .. " · " .. prayers.formatRemaining(nextPrayer.remaining_sec)
    end
    return "Prayer times unavailable"
  end
end

function LockScreen:drawBackdrop(parent, port)
  -- Finish the canvas subtree before the preview cards.
  parent:set_grouped(true)
  View.backdrop(self.ctx.ht, parent, self:resolveWallpaperSpec(port))
end

function LockScreen:drawPreview(parent, logical, rect, scale)
  local def = self.definitions[logical.id]
  local ht = self.ctx.ht
  if def.required then
    View.previewInput(ht, parent, def, logical, rect, self:cfg().placeholder or "Password...",
      scale, math.floor(theme.from(self.ctx) * scale))
  else
    View.widget(ht, parent, def, rect, self:widgetText(def.id), scale)
  end
end

function LockScreen:setStatus(msg, isError)
  local ht = self.ctx.ht
  local col = util.hex(ht, isError and colors.error or colors.fg_muted)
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

function LockScreen:updateWidgets()
  if not self.locked then return end
  local values = {}
  for _, surf in ipairs(self.surfaces) do
    for id, widget in pairs(surf.widgets) do
      local text = values[id]
      if not text then text = self:widgetText(id); values[id] = text end
      if widget.text ~= text then
        widget.label:set_text(text)
        widget.text = text
      end
    end
  end
end

function LockScreen:scheduleWidgetTick()
  cancelTimer(self.widgetTimer)
  self.widgetTimer = nil
  if not self.locked then return end
  self.widgetTimer = self.ctx.backend:add_timer(1000, function()
    if not self.locked then return end
    self:updateWidgets()
    self:scheduleWidgetTick()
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

function LockScreen:resizeSurface(surf, area)
  if surf.closed or not area or (surf.area and surf.area.w == area.w and surf.area.h == area.h) then return end
  surf.area = area
  local ht = self.ctx.ht
  for _, r in ipairs(self:rectangles(surf.port, false, area)) do
    local def = self.definitions[r.id]
    if def.required then
      local h = Layout.inputHeight(def, r)
      surf.input:set_absolute_position(ht.vec2(r.x, r.y))
      surf.input:rebuild():size(View.size(ht, r.w, r.h)):commence()
      surf.inputBox:rebuild():size(View.size(ht, r.w, h)):commence()
      surf.textbox:rebuild():size(View.size(ht, math.max(1, r.w - 16), math.max(1, h - 10))):commence()
      surf.statusArea:set_absolute_position(ht.vec2(0, h))
      surf.statusArea:rebuild():size(View.size(ht, r.w, math.max(1, r.h - h))):commence()
    else
      local widget = surf.widgets[r.id]
      if not widget then
        local frame = ht.NullBuilder.begin():size(View.size(ht, r.w, r.h)):commence()
        View.place(ht, surf.cards, frame, r.x, r.y)
        local text = self:widgetText(r.id)
        local label = View.widget(ht, frame, def, r, text, 1)
        surf.widgets[r.id] = { frame = frame, label = label, text = text }
      else
        widget.frame:set_absolute_position(ht.vec2(r.x, r.y))
        widget.frame:rebuild():size(View.size(ht, r.w, r.h)):commence()
        local font = ht.font_size(ht.HT_FONT_ABSOLUTE, View.font(def, r.w, r.h, 1))
        widget.label:rebuild():font_size(font):clamp_size(ht.vec2(r.w, r.h)):commence()
      end
    end
  end
end

function LockScreen:createSurface(output)
  if not self.locked or not output then return end
  local ht = self.ctx.ht
  local cfg = self:cfg()
  local port = output:port()
  local spec = self:resolveWallpaperSpec(port)
  local win = ht.WindowBuilder.begin():type(ht.HT_WINDOW_LOCK_SURFACE):preferred_output(output):commence()
  if not win then
    util.log("error", "lockscreen: failed to create lock surface on %s", tostring(port))
    return
  end

  local surf = { output = output, port = port, win = win, conns = {}, widgets = {} }
  local root = win:root()
  local scrim = View.backdrop(ht, root, spec)
  local full = ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1)
  surf.cards = ht.NullBuilder.begin():size(full):commence()
  surf.cards:set_grouped(true)
  root:add_child(surf.cards)

  local def = self.definitions.password
  local inputW = def.width
  local inputH = def.height - Layout.STATUS_HEIGHT
  local input = ht.NullBuilder.begin():size(View.size(ht, inputW, def.height)):commence()
  surf.input = View.place(ht, root, input, 0, 0)
  local inputBox = View.inputBox(ht, inputW, inputH, theme.from(self.ctx))
  surf.inputBox = View.place(ht, input, inputBox, 0, 0)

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
    :size(View.size(ht, math.max(1, inputW - 16), math.max(1, inputH - 10)))
  pcall(function() tbBuilder = tbBuilder:password(true) end)
  pcall(function() tbBuilder = tbBuilder:eye_icon(false) end)
  local textbox = tbBuilder:commence()
  surf.textbox = View.center(ht, inputBox, textbox)

  -- Clicking anywhere outside the field returns focus to it.
  scrim:set_receives_mouse(true)
  scrim:set_mouse_button(function(_, down)
    if down and surf.textbox then
      pcall(function() surf.textbox:focus(true) end)
    end
  end)

  local statusArea = ht.NullBuilder.begin():size(View.size(ht, inputW, Layout.STATUS_HEIGHT)):commence()
  surf.statusArea = View.place(ht, input, statusArea, 0, inputH)
  local status = View.label(ht, " ", colors.fg_muted, ht.font_size(ht.HT_FONT_SMALL))
  surf.statusTxt = View.center(ht, statusArea, status)

  local state = self.hypr and self.hypr.state
  local monitor = state and state.output_sizes and state.output_sizes[port]
  -- Seed before opening; the lock protocol's configure carries the true size.
  self:resizeSurface(surf, Layout.area(monitor) or { w = 800, h = 600 })
  surf.conns[#surf.conns + 1] = win:on_resized(function(size)
    self:resizeSurface(surf, Layout.area({ w = size.x, h = size.y }))
  end)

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

  local function remove() self:removeSurface(surf) end
  surf.conns[#surf.conns + 1] = win:on_close_request(remove)
  surf.conns[#surf.conns + 1] = output:on_removed(remove)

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

  cancelTimer(self.widgetTimer);      self.widgetTimer = nil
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
  self:cancelEdit()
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

  self:scheduleWidgetTick()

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
