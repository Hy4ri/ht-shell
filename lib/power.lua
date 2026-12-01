-- Power menu service: action catalog, systemd-logind capability probing, and execution.
local util = require("lib.util")
local hypr = require("lib.hypr")

local okDbus, dbus = pcall(require, "lib.dbus")
if not okDbus then dbus = nil end

local M = {}

local LOGIN_BUS   = "org.freedesktop.login1"
local LOGIN_PATH  = "/org/freedesktop/login1"
local LOGIN_IFACE = "org.freedesktop.login1.Manager"
local SYSTEM_BUS  = "unix:path=/run/dbus/system_bus_socket"

M.ACTIONS = {
  {
    id = "lock",
    label = "Lock",
    key = "l",
    hint = "L",
    icon = "lock",
    confirm = false,
    danger = false,
    prompt = "Lock the session?",
  },
  {
    id = "suspend",
    label = "Sleep",
    key = "s",
    hint = "S",
    icon = "moon",
    confirm = false,
    danger = false,
    prompt = "Put the system to sleep?",
    dbus_can = "CanSuspend",
    dbus_call = "Suspend",
    fallback_cmd = "systemctl suspend",
  },
  {
    id = "hibernate",
    label = "Hibernate",
    key = "h",
    hint = "H",
    icon = "hibernate",
    confirm = false,
    danger = false,
    prompt = "Hibernate the system?",
    dbus_can = "CanHibernate",
    dbus_call = "Hibernate",
    fallback_cmd = "systemctl hibernate",
  },
  {
    id = "logout",
    label = "Log Out",
    key = "e",
    hint = "E",
    icon = "logout",
    confirm = true,
    danger = true,
    prompt = "Exit Hyprland and end this session?",
  },
  {
    id = "reboot",
    label = "Reboot",
    key = "r",
    hint = "R",
    icon = "reboot",
    confirm = true,
    danger = true,
    prompt = "Restart the system now?",
    dbus_can = "CanReboot",
    dbus_call = "Reboot",
    fallback_cmd = "systemctl reboot",
  },
  {
    id = "shutdown",
    label = "Shut Down",
    key = "p",
    hint = "P",
    icon = "power",
    confirm = true,
    danger = true,
    prompt = "Shut down the system now?",
    dbus_can = "CanPowerOff",
    dbus_call = "PowerOff",
    fallback_cmd = "systemctl poweroff",
  },
}

local actionById = {}
for _, act in ipairs(M.ACTIONS) do actionById[act.id] = act end

local conn = nil
local backendRef = nil
local listeners = {}
local capabilities = {
  lock = true,
  suspend = true,
  hibernate = true,
  logout = true,
  reboot = true,
  shutdown = true,
}

local function notify()
  local snap = M.get()
  for _, fn in pairs(listeners) do
    local ok, err = pcall(fn, snap)
    if not ok then util.log("error", "power listener: %s", tostring(err)) end
  end
end

function M.getAction(id)
  return actionById[id]
end

function M.get()
  local caps = {}
  for k, v in pairs(capabilities) do caps[k] = v end
  return { capabilities = caps }
end

function M.isAvailable(id)
  return capabilities[id] ~= false
end

function M.needsConfirm(action, cfg)
  if type(action) == "string" then action = actionById[action] end
  if not action then return false end
  if cfg and cfg.confirm == false then return false end
  return action.confirm == true
end

function M.subscribe(fn)
  local id = tostring(fn)
  listeners[id] = fn
  fn(M.get())
  return function() listeners[id] = nil end
end

local function parseCanReply(val)
  if type(val) ~= "string" then return true end
  return val == "yes" or val == "challenge"
end

function M.refresh()
  if not conn then return end
  for _, act in ipairs(M.ACTIONS) do
    if act.dbus_can then
      conn:call(LOGIN_BUS, LOGIN_PATH, LOGIN_IFACE, act.dbus_can, "", {}, function(reply, err)
        if err or not reply or not reply.body then return end
        local avail = parseCanReply(reply.body[1])
        if capabilities[act.id] ~= avail then
          capabilities[act.id] = avail
          notify()
        end
      end)
    end
  end
end

function M.init(backend)
  backendRef = backend
  if not dbus then return end
  local c, err = dbus.connect(SYSTEM_BUS)
  if not c then
    util.log("warn", "power: system D-Bus unavailable: %s", tostring(err))
    return
  end
  conn = c
  conn:attach(backend, function() end)
  M.refresh()
end

local function runLogindOrFallback(act)
  if conn and act.dbus_call then
    conn:call(LOGIN_BUS, LOGIN_PATH, LOGIN_IFACE, act.dbus_call, "b", { true }, function(_, err)
      if err then
        util.log("warn", "power: logind %s failed (%s); falling back to %s", act.dbus_call, tostring(err), act.fallback_cmd)
        if act.fallback_cmd then util.spawn(act.fallback_cmd) end
      end
    end)
    return true
  end
  if act.fallback_cmd then
    util.spawn(act.fallback_cmd)
    return true
  end
  return false
end

function M.execute(id, app, opts)
  local act = actionById[id]
  if not act then return false, "unknown action" end
  if not M.isAvailable(id) then return false, "unavailable" end

  local cfg = (opts and opts.config) or (app and app.config and app.config.power) or {}
  local custom = cfg.commands and cfg.commands[id]
  if type(custom) == "string" and custom ~= "" then
    util.spawn(custom)
    return true
  end

  if id == "lock" then
    if app and app.lock then return app.lock() end
    return false, "lock unavailable"
  elseif id == "logout" then
    hypr.dispatch("hl.dsp.exit()")
    return true
  elseif id == "suspend" or id == "hibernate" then
    local lockFirst = cfg.lock_before_sleep ~= false
    local lockedNow = false
    if lockFirst and app and app.lock and (not app.isLocked or not app.isLocked()) then
      app.lock()
      lockedNow = true
    end
    local backend = (opts and opts.backend) or (app and app.ctx and app.ctx.backend) or backendRef
    if lockedNow and backend and backend.add_timer then
      backend:add_timer(250, function() runLogindOrFallback(act) end)
      return true
    end
    return runLogindOrFallback(act)
  else
    return runLogindOrFallback(act)
  end
end

-- Pure /proc/uptime formatter (no subprocess fork).
function M.formatUptime(seconds)
  local secs = seconds
  if secs == nil then
    local f = io.open("/proc/uptime", "r")
    if not f then return nil end
    secs = f:read("n")
    f:close()
  end
  if type(secs) ~= "number" or secs < 0 then return nil end
  local totalMin = math.floor(secs / 60)
  local days = math.floor(totalMin / 1440)
  local hours = math.floor((totalMin % 1440) / 60)
  local mins = totalMin % 60
  if days > 0 then
    return string.format("Up %dd %dh", days, hours)
  elseif hours > 0 then
    return string.format("Up %dh %dm", hours, mins)
  else
    return string.format("Up %dm", mins)
  end
end

return M
