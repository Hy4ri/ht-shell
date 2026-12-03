-- System power profiles, shared by all bar outputs.
local dbus = require("lib.dbus")
local util = require("lib.util")

local M = {}
local modes = {
  ["power-saver"] = { "Power Saver", "leaf" },
  balanced = { "Balanced", "scales" },
  performance = { "Performance", "bolt" },
}

function M.describe(id)
  local mode = modes[id]
  if mode then return table.unpack(mode) end
  return id or "Power profiles", "compass"
end
local endpoints = {
  { "org.freedesktop.UPower.PowerProfiles", "/org/freedesktop/UPower/PowerProfiles" },
  { "net.hadess.PowerProfiles", "/net/hadess/PowerProfiles" },
}
local bus = "org.freedesktop.DBus"
local props = bus .. ".Properties"
local backend, conn, endpoint
local reading, writing, queued
local state = { profiles = {}, loading = true }
local listeners = {}

local function publish(nextState)
  state = nextState
  for _, fn in pairs(listeners) do
    local ok, err = pcall(fn, state)
    if not ok then util.log("error", "power profiles listener: %s", tostring(err)) end
  end
end

local function request(ep, method, sig, args, done)
  local timer
  local serial = conn:call(ep[1], ep[2], props, method, sig, args, function(msg)
    timer:cancel()
    done(msg.type == dbus.MSG_METHOD_RETURN and msg or nil)
  end)
  timer = backend:add_timer(4000, function()
    conn.pending[serial] = nil
    done(nil)
  end)
end

local function snapshot(data)
  if type(data) ~= "table" or type(data.ActiveProfile) ~= "string"
    or type(data.Profiles) ~= "table" then return end
  local profiles, seen = {}, {}
  for _, entry in ipairs(data.Profiles) do
    local id = type(entry) == "table" and entry.Profile
    if type(id) == "string" and id ~= "" and not seen[id] then
      profiles[#profiles + 1], seen[id] = id, true
    end
  end
  if not seen[data.ActiveProfile] then return end
  return { profiles = profiles, active = data.ActiveProfile }
end

local function refresh(target, failure)
  if reading or writing then queued = true; return end
  if not conn then
    publish({ profiles = {}, error = "Power profiles are unavailable." })
    return
  end
  reading = true
  local function read(index)
    local ep = endpoints[index]
    request(ep, "GetAll", "s", { ep[1] }, function(msg)
      local nextState = msg and snapshot(msg.body[1])
      if not nextState and endpoints[index + 1] then read(index + 1); return end
      if queued then queued = false; read(1); return end
      reading = false
      endpoint = nextState and ep or nil
      if not nextState then
        nextState = { profiles = {}, error = "Power profiles are unavailable." }
      elseif failure or (target and target ~= nextState.active) then
        nextState.error = failure or "The requested profile did not become active."
      end
      publish(nextState)
    end)
  end
  read(1)
end

function M.get() return state end

function M.subscribe(fn)
  local key = {}
  listeners[key] = fn
  fn(state)
  return function() listeners[key] = nil end
end

function M.setProfile(id)
  if not endpoint or reading or writing or state.active == id then return false end
  local supported = false
  for _, profile in ipairs(state.profiles) do
    if profile == id then supported = true; break end
  end
  if not supported then return false end

  writing = true
  publish({ active = state.active, profiles = state.profiles, pending = id })
  request(endpoint, "Set", "ssv", { endpoint[1], "ActiveProfile", dbus.variant("s", id) }, function(reply)
    writing, queued = false, false -- the read below also covers earlier signals
    refresh(id, not reply and "Could not change the power profile." or nil)
  end)
  return true
end

function M.init(host)
  backend = host
  conn = dbus.connect(os.getenv("DBUS_SYSTEM_BUS_ADDRESS") or "unix:path=/run/dbus/system_bus_socket")
  if conn then
    local function match(rule)
      conn:call(bus, "/org/freedesktop/DBus", bus, "AddMatch", "s", { rule })
    end
    for _, ep in ipairs(endpoints) do
      match(("type='signal',sender='%s',path='%s',interface='%s',member='PropertiesChanged',arg0='%s'")
        :format(ep[1], ep[2], props, ep[1]))
      match(("type='signal',sender='%s',interface='%s',member='NameOwnerChanged',arg0='%s'")
        :format(bus, bus, ep[1]))
    end
    conn:attach(backend, function(msg)
      if msg.type ~= dbus.MSG_SIGNAL then return end
      if msg.interface == bus and msg.member == "NameOwnerChanged" then
        refresh()
      elseif msg.interface == props and msg.member == "PropertiesChanged"
        and (not endpoint or msg.body[1] == endpoint[1]) then
        local changed, invalidated = msg.body[2] or {}, msg.body[3] or {}
        if changed.ActiveProfile or changed.Profiles then refresh(); return end
        for _, name in ipairs(invalidated) do
          if name == "ActiveProfile" or name == "Profiles" then refresh(); return end
        end
      end
    end)
  end
  refresh()
end

return M
