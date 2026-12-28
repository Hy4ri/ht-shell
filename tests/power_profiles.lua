local dbus = require("lib.dbus")
local service = require("lib.power_profiles")
local plugin = require("plugins.power_profiles.init")

local modern = "org.freedesktop.UPower.PowerProfiles"
local legacy = "net.hadess.PowerProfiles"
local props = "org.freedesktop.DBus.Properties"

local calls, timers = {}, {}
local conn = { pending = {} }
function conn:call(dest, path, iface, method, sig, args, reply)
  if method == "AddMatch" then return end
  local serial = #calls + 1
  calls[serial] = { dest = dest, path = path, iface = iface, method = method, sig = sig, args = args }
  self.pending[serial] = reply
  return serial
end
function conn:attach(_, fn) self.emit = fn end
dbus.connect = function() return conn end

local backend = {}
function backend:add_timer(_, fn)
  local timer = { fire = fn, cancel = function(self) self.cancelled = true end }
  timers[#timers + 1] = timer
  return timer
end

local function reply(kind, data)
  local serial = #calls
  local fn = assert(conn.pending[serial])
  conn.pending[serial] = nil
  fn({ type = kind, body = { data } })
end
local function profiles(active, ...)
  local list = {}
  for i, id in ipairs({ ... }) do list[i] = { Profile = id } end
  reply(dbus.MSG_METHOD_RETURN, { ActiveProfile = active, Profiles = list })
end
local function changed(iface, delta, invalidated)
  conn.emit({ type = dbus.MSG_SIGNAL, interface = props, member = "PropertiesChanged",
    body = { iface, delta, invalidated } })
end

local rows, messages = {}, {}
local view = {
  heading = function() end,
  column = function(v) return v end,
  row = function(v) return v end,
  card = function(v) return v end,
  icon = function() end,
  button = function(_, label, opts) rows[#rows + 1] = { label = label, opts = opts } end,
  text = function(_, label) messages[#messages + 1] = label end,
}
function view:bind(svc, render)
  svc.subscribe(function(st) rows, messages = {}, {}; render(self, st) end)
end
plugin.panel.open(view, { power_profiles = service })
assert(messages[2] == "Reading power profiles…")
service.init(backend)
assert(calls[1].dest == modern and calls[1].method == "GetAll")
profiles("balanced", "power-saver", "balanced")
assert(#rows == 2 and rows[2].label == "Balanced (active)" and not rows[2].opts.enabled)
assert(not service.setProfile("performance") and not service.setProfile("balanced") and #calls == 1)

rows[1].opts.onClick()
local setter = calls[2]
assert(setter.dest == modern and setter.method == "Set" and setter.sig == "ssv")
assert(setter.args[2] == "ActiveProfile" and setter.args[3].val == "power-saver")
assert(service.get().active == "balanced" and service.get().pending == "power-saver")
assert(not rows[1].opts.enabled and not service.setProfile("power-saver"))
changed(modern, { ActiveProfile = "power-saver" })
assert(#calls == 2)
reply(dbus.MSG_METHOD_RETURN)
profiles("power-saver", "power-saver", "balanced")
assert(rows[1].label == "Power Saver (active)" and not service.get().pending)

changed(modern, { Actions = {} })
changed(legacy, { ActiveProfile = "balanced" })
assert(#calls == 3)
changed(modern, {}, { "ActiveProfile" })
profiles("balanced", "power-saver", "balanced", "performance")
assert(rows[2].label == "Balanced (active)" and rows[3].opts.enabled)

assert(service.setProfile("performance"))
reply(dbus.MSG_ERROR)
profiles("balanced", "power-saver", "balanced", "performance")
assert(service.get().active == "balanced" and messages[2]:match("Could not change"))

assert(service.setProfile("performance"))
local timedOut = #calls
timers[#timers].fire()
assert(not conn.pending[timedOut])
profiles("balanced", "power-saver", "balanced", "performance")
assert(service.get().active == "balanced" and not service.get().pending)

local function ownerChanged()
  conn.emit({ type = dbus.MSG_SIGNAL, interface = "org.freedesktop.DBus", member = "NameOwnerChanged" })
end
ownerChanged()
reply(dbus.MSG_ERROR)
assert(calls[#calls].dest == legacy and calls[#calls].path == "/net/hadess/PowerProfiles")
profiles("balanced", "balanced", "performance")
assert(service.setProfile("performance") and calls[#calls].dest == legacy)
reply(dbus.MSG_METHOD_RETURN)
reply(dbus.MSG_ERROR)
profiles("balanced", "balanced", "performance")
assert(messages[2]:match("did not become active"))
ownerChanged()
reply(dbus.MSG_ERROR)
reply(dbus.MSG_ERROR)
assert(#rows == 0 and messages[2]:match("unavailable") and not service.setProfile("balanced"))
ownerChanged()
profiles("performance", "balanced", "performance")
assert(rows[2].label == "Performance (active)")
print("power_profiles.lua: OK")
