-- Media (MPRIS2) state & control service for ht-shell.
-- Event-driven via org.mpris.MediaPlayer2.* on the session D-Bus, attached to backend:add_fd.
local dbus = require("lib.dbus")
local util = require("lib.util")

local M = {}

local MPRIS_PREFIX = "org.mpris.MediaPlayer2."
local MPRIS_PATH   = "/org/mpris/MediaPlayer2"
local MPRIS_IFACE  = "org.mpris.MediaPlayer2"
local PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"
local PROPS_IFACE  = "org.freedesktop.DBus.Properties"
local DBUS_BUS     = "org.freedesktop.DBus"
local DBUS_PATH    = "/org/freedesktop/DBus"
local DBUS_IFACE   = "org.freedesktop.DBus"

local STATUS_RANK = {
  Playing = 1,
  Paused  = 2,
  Stopped = 3,
}

local conn = nil
local backendRef = nil
local listeners = {}
local playersByBus = {}
local ownerToBus = {}
local selectedBus = nil

local state = {
  available = false,
  players = {},
  active = nil,
  selected_bus = nil,
  last_error = nil,
}

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "media listener: %s", tostring(err)) end
    end
  end
end

local function isMprisName(name)
  if type(name) ~= "string" then return false end
  if name:sub(1, #MPRIS_PREFIX) ~= MPRIS_PREFIX then return false end
  local suffix = name:sub(#MPRIS_PREFIX + 1)
  if suffix == "" or suffix == "playerctld" or suffix:sub(1, 11) == "playerctld." then
    return false
  end
  return true
end

local function shortNameFor(busName)
  local rest = busName:sub(#MPRIS_PREFIX + 1)
  local base = rest:match("^([^.]+)") or rest
  return base
end

local function titleCase(s)
  if type(s) ~= "string" or s == "" then return "" end
  return s:sub(1, 1):upper() .. s:sub(2)
end

function M.truncate(s, maxChars)
  if type(s) ~= "string" then return "" end
  s = s:gsub("[\r\n]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if not maxChars or maxChars <= 0 then return s end
  local ok, len = pcall(utf8.len, s)
  if ok and len then
    if len <= maxChars then return s end
    if maxChars <= 3 then
      local off = utf8.offset(s, maxChars + 1)
      return off and s:sub(1, off - 1) or s:sub(1, maxChars)
    end
    local off = utf8.offset(s, maxChars - 2)
    return (off and s:sub(1, off - 1) or s:sub(1, maxChars - 3)) .. "..."
  end
  if #s <= maxChars then return s end
  if maxChars <= 3 then return s:sub(1, maxChars) end
  return s:sub(1, maxChars - 3) .. "..."
end

function M.formatTime(us)
  if type(us) ~= "number" or us < 0 then return "0:00" end
  local totalSec = math.floor(us / 1000000)
  local h = math.floor(totalSec / 3600)
  local m = math.floor((totalSec % 3600) / 60)
  local s = totalSec % 60
  if h > 0 then
    return string.format("%d:%02d:%02d", h, m, s)
  end
  return string.format("%d:%02d", m, s)
end

function M.getPositionUs(p)
  if not p then return 0 end
  local pos = p.position_us or 0
  if p.status == "Playing" and p.position_ts then
    local elapsedMs = math.max(0, util.monoMs() - p.position_ts)
    local rate = (type(p.rate) == "number" and p.rate > 0) and p.rate or 1.0
    pos = pos + math.floor(elapsedMs * 1000 * rate)
  end
  if p.length_us and p.length_us > 0 and pos > p.length_us then
    pos = p.length_us
  end
  if pos < 0 then pos = 0 end
  return pos
end

local function formatDbusError(msg)
  if not msg then return "D-Bus timeout" end
  local detail = msg.body and msg.body[1]
  if type(detail) == "string" and detail ~= "" then return detail end
  if type(msg.error) == "string" and msg.error ~= "" then
    return msg.error:match("[^.]+$") or msg.error
  end
  return "Media command failed"
end

local function newPlayer(busName, owner)
  local short = shortNameFor(busName)
  return {
    bus = busName,
    short_name = short,
    owner = owner or "",
    identity = titleCase(short),
    desktop_entry = "",
    can_raise = false,
    status = "Stopped",
    title = "",
    artist = "",
    album = "",
    art_url = "",
    track_id = nil,
    length_us = 0,
    position_us = 0,
    position_ts = util.monoMs(),
    rate = 1.0,
    volume = nil,
    shuffle = nil,
    loop_status = nil,
    can_go_next = false,
    can_go_previous = false,
    can_play = false,
    can_pause = false,
    can_seek = false,
    can_control = false,
    updated_ms = util.monoMs(),
  }
end

local function applyMetadata(p, meta)
  if type(meta) ~= "table" then return end
  local title = meta["xesam:title"]
  p.title = type(title) == "string" and title or ""

  local artist = meta["xesam:artist"]
  if type(artist) == "table" then
    local parts = {}
    for _, a in ipairs(artist) do
      if type(a) == "string" and a ~= "" then parts[#parts + 1] = a end
    end
    p.artist = table.concat(parts, ", ")
  elseif type(artist) == "string" then
    p.artist = artist
  else
    p.artist = ""
  end

  local album = meta["xesam:album"]
  p.album = type(album) == "string" and album or ""

  local art = meta["mpris:artUrl"]
  p.art_url = type(art) == "string" and art or ""

  local tid = meta["mpris:trackid"]
  p.track_id = (type(tid) == "string" and tid ~= "") and tid or nil

  local len = meta["mpris:length"]
  p.length_us = (type(len) == "number" and len > 0) and len or 0
end

local function applyRootProps(p, props)
  if type(props) ~= "table" then return end
  if type(props.Identity) == "string" and props.Identity ~= "" then
    p.identity = props.Identity
  end
  if type(props.DesktopEntry) == "string" then
    p.desktop_entry = props.DesktopEntry
  end
  if type(props.CanRaise) == "boolean" then
    p.can_raise = props.CanRaise
  end
end

local function applyPlayerProps(p, props)
  if type(props) ~= "table" then return end
  local now = util.monoMs()
  if type(props.PlaybackStatus) == "string" and props.PlaybackStatus ~= "" then
    -- Snapshot interpolated position before switching away from Playing.
    if p.status == "Playing" and props.PlaybackStatus ~= "Playing" then
      p.position_us = M.getPositionUs(p)
      p.position_ts = now
    elseif p.status ~= "Playing" and props.PlaybackStatus == "Playing" then
      p.position_ts = now
    end
    p.status = props.PlaybackStatus
  end
  if props.Metadata ~= nil then
    applyMetadata(p, props.Metadata)
  end
  if type(props.Position) == "number" then
    p.position_us = math.max(0, props.Position)
    p.position_ts = now
  end
  if type(props.Rate) == "number" and props.Rate > 0 then
    p.rate = props.Rate
  end
  if type(props.Volume) == "number" then
    p.volume = math.max(0, math.min(1, props.Volume))
  end
  if type(props.Shuffle) == "boolean" then
    p.shuffle = props.Shuffle
  end
  if type(props.LoopStatus) == "string" then
    p.loop_status = props.LoopStatus
  end
  if type(props.CanGoNext) == "boolean" then p.can_go_next = props.CanGoNext end
  if type(props.CanGoPrevious) == "boolean" then p.can_go_previous = props.CanGoPrevious end
  if type(props.CanPlay) == "boolean" then p.can_play = props.CanPlay end
  if type(props.CanPause) == "boolean" then p.can_pause = props.CanPause end
  if type(props.CanSeek) == "boolean" then p.can_seek = props.CanSeek end
  if type(props.CanControl) == "boolean" then p.can_control = props.CanControl end
  p.updated_ms = now
end

local function sortPlayers(a, b)
  local ra = STATUS_RANK[a.status] or 9
  local rb = STATUS_RANK[b.status] or 9
  if ra ~= rb then return ra < rb end
  if a.updated_ms ~= b.updated_ms then return a.updated_ms > b.updated_ms end
  return a.bus < b.bus
end

local function rebuildState()
  local list = {}
  for _, p in pairs(playersByBus) do
    list[#list + 1] = p
  end
  table.sort(list, sortPlayers)

  if selectedBus and not playersByBus[selectedBus] then
    selectedBus = nil
  end

  local active = (selectedBus and playersByBus[selectedBus]) or list[1] or nil
  state.players = list
  state.active = active
  state.selected_bus = selectedBus
  notify()
end

function M.refreshPosition(busName)
  if not conn then return end
  local target = busName or (state.active and state.active.bus)
  if not target or not playersByBus[target] then return end
  conn:call(target, MPRIS_PATH, PROPS_IFACE, "Get", "ss", { PLAYER_IFACE, "Position" }, function(msg)
    local p = playersByBus[target]
    if not p then return end
    if msg and msg.type == dbus.MSG_METHOD_RETURN and type(msg.body[1]) == "number" then
      p.position_us = math.max(0, msg.body[1])
      p.position_ts = util.monoMs()
      notify()
    end
  end)
end

local function fetchPlayer(busName, knownOwner)
  if not conn or not isMprisName(busName) then return end
  local p = playersByBus[busName]
  if not p then
    p = newPlayer(busName, knownOwner)
    playersByBus[busName] = p
  elseif knownOwner and knownOwner ~= "" then
    if p.owner ~= "" and ownerToBus[p.owner] == busName then
      ownerToBus[p.owner] = nil
    end
    p.owner = knownOwner
  end
  if p.owner ~= "" then
    ownerToBus[p.owner] = busName
  else
    conn:call(DBUS_BUS, DBUS_PATH, DBUS_IFACE, "GetNameOwner", "s", { busName }, function(msg)
      local cur = playersByBus[busName]
      if not cur then return end
      if msg and msg.type == dbus.MSG_METHOD_RETURN and type(msg.body[1]) == "string" and msg.body[1] ~= "" then
        cur.owner = msg.body[1]
        ownerToBus[cur.owner] = busName
      end
    end)
  end

  conn:call(busName, MPRIS_PATH, PROPS_IFACE, "GetAll", "s", { MPRIS_IFACE }, function(msg)
    local cur = playersByBus[busName]
    if not cur then return end
    if msg and msg.type == dbus.MSG_METHOD_RETURN and type(msg.body[1]) == "table" then
      applyRootProps(cur, msg.body[1])
      rebuildState()
    end
  end)

  conn:call(busName, MPRIS_PATH, PROPS_IFACE, "GetAll", "s", { PLAYER_IFACE }, function(msg)
    local cur = playersByBus[busName]
    if not cur then return end
    if msg and msg.type == dbus.MSG_METHOD_RETURN and type(msg.body[1]) == "table" then
      applyPlayerProps(cur, msg.body[1])
      rebuildState()
    end
  end)
end

local function removePlayer(busName, oldOwner)
  local p = playersByBus[busName]
  if p then
    if p.owner ~= "" and ownerToBus[p.owner] == busName then
      ownerToBus[p.owner] = nil
    end
    playersByBus[busName] = nil
  end
  if oldOwner and oldOwner ~= "" and ownerToBus[oldOwner] == busName then
    ownerToBus[oldOwner] = nil
  end
  rebuildState()
end

local function findPlayerBySender(sender)
  if not sender or sender == "" then return nil end
  local bus = ownerToBus[sender]
  if bus and playersByBus[bus] then return playersByBus[bus] end
  if playersByBus[sender] then return playersByBus[sender] end
  for _, p in pairs(playersByBus) do
    if p.owner == sender then
      ownerToBus[sender] = p.bus
      return p
    end
  end
  return nil
end

local function onBusMessage(msg)
  if msg.type ~= dbus.MSG_SIGNAL then return end
  local iface, member = msg.interface, msg.member

  if iface == DBUS_IFACE and member == "NameOwnerChanged" then
    local name, oldOwner, newOwner = msg.body[1], msg.body[2], msg.body[3]
    if isMprisName(name) then
      if not newOwner or newOwner == "" then
        removePlayer(name, oldOwner)
      else
        fetchPlayer(name, newOwner)
      end
    end
  elseif iface == PROPS_IFACE and member == "PropertiesChanged" and msg.path == MPRIS_PATH then
    local p = findPlayerBySender(msg.sender)
    if not p then return end
    local changedIface = msg.body[1]
    local changed = msg.body[2]
    if changedIface == PLAYER_IFACE and type(changed) == "table" then
      applyPlayerProps(p, changed)
      rebuildState()
      if changed.Metadata ~= nil or changed.PlaybackStatus ~= nil then
        M.refreshPosition(p.bus)
      end
    elseif changedIface == MPRIS_IFACE and type(changed) == "table" then
      applyRootProps(p, changed)
      rebuildState()
    end
  elseif iface == PLAYER_IFACE and member == "Seeked" and msg.path == MPRIS_PATH then
    local p = findPlayerBySender(msg.sender)
    if p and type(msg.body[1]) == "number" then
      p.position_us = math.max(0, msg.body[1])
      p.position_ts = util.monoMs()
      notify()
    end
  end
end

local function resolveTarget(busName)
  if busName and playersByBus[busName] then return playersByBus[busName] end
  return state.active
end

local function callPlayer(method, sig, args, busName, cb)
  if not conn then
    if cb then cb(false, "Session D-Bus unavailable") end
    return false
  end
  local p = resolveTarget(busName)
  if not p then
    if cb then cb(false, "No active media player") end
    return false
  end
  conn:call(p.bus, MPRIS_PATH, PLAYER_IFACE, method, sig or "", args or {}, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    state.last_error = err
    if cb then cb(ok, err) end
  end)
  return true
end

function M.playPause(busName, cb) return callPlayer("PlayPause", "", {}, busName, cb) end
function M.play(busName, cb)      return callPlayer("Play", "", {}, busName, cb) end
function M.pause(busName, cb)     return callPlayer("Pause", "", {}, busName, cb) end
function M.stop(busName, cb)      return callPlayer("Stop", "", {}, busName, cb) end
function M.next(busName, cb)      return callPlayer("Next", "", {}, busName, cb) end
function M.previous(busName, cb)  return callPlayer("Previous", "", {}, busName, cb) end

function M.seek(offsetUs, busName, cb)
  local p = resolveTarget(busName)
  if not p then
    if cb then cb(false, "No active media player") end
    return false
  end
  return callPlayer("Seek", "x", { math.floor(offsetUs or 0) }, p.bus, function(ok, err)
    if ok then M.refreshPosition(p.bus) end
    if cb then cb(ok, err) end
  end)
end

function M.setPosition(posUs, busName, cb)
  local p = resolveTarget(busName)
  if not p then
    if cb then cb(false, "No active media player") end
    return false
  end
  local targetPos = math.max(0, math.floor(posUs or 0))
  if p.track_id then
    return callPlayer("SetPosition", "ox", { p.track_id, targetPos }, p.bus, function(ok, err)
      if ok then
        p.position_us = targetPos
        p.position_ts = util.monoMs()
        notify()
      end
      if cb then cb(ok, err) end
    end)
  end
  -- Fallback to relative Seek if player did not supply mpris:trackid
  local delta = targetPos - M.getPositionUs(p)
  return M.seek(delta, p.bus, cb)
end

function M.toggleShuffle(busName, cb)
  if not conn then
    if cb then cb(false, "Session D-Bus unavailable") end
    return false
  end
  local p = resolveTarget(busName)
  if not p then
    if cb then cb(false, "No active media player") end
    return false
  end
  local nextVal = not (p.shuffle == true)
  conn:call(p.bus, MPRIS_PATH, PROPS_IFACE, "Set", "ssv", {
    PLAYER_IFACE,
    "Shuffle",
    dbus.variant("b", nextVal),
  }, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    if ok then
      p.shuffle = nextVal
      notify()
    end
    if cb then cb(ok, err) end
  end)
  return true
end

local LOOP_NEXT = {
  None     = "Playlist",
  Playlist = "Track",
  Track    = "None",
}

function M.cycleLoop(busName, cb)
  if not conn then
    if cb then cb(false, "Session D-Bus unavailable") end
    return false
  end
  local p = resolveTarget(busName)
  if not p then
    if cb then cb(false, "No active media player") end
    return false
  end
  local nextMode = LOOP_NEXT[p.loop_status or "None"] or "None"
  conn:call(p.bus, MPRIS_PATH, PROPS_IFACE, "Set", "ssv", {
    PLAYER_IFACE,
    "LoopStatus",
    dbus.variant("s", nextMode),
  }, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    if ok then
      p.loop_status = nextMode
      notify()
    end
    if cb then cb(ok, err) end
  end)
  return true
end

function M.setVolume(vol, busName, cb)
  if not conn then
    if cb then cb(false, "Session D-Bus unavailable") end
    return false
  end
  local p = resolveTarget(busName)
  if not p then
    if cb then cb(false, "No active media player") end
    return false
  end
  local clamped = math.max(0, math.min(1, tonumber(vol) or 0))
  conn:call(p.bus, MPRIS_PATH, PROPS_IFACE, "Set", "ssv", {
    PLAYER_IFACE,
    "Volume",
    dbus.variant("d", clamped),
  }, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    if ok then
      p.volume = clamped
      notify()
    end
    if cb then cb(ok, err) end
  end)
  return true
end

function M.raise(busName, cb)
  if not conn then
    if cb then cb(false, "Session D-Bus unavailable") end
    return false
  end
  local p = resolveTarget(busName)
  if not p or not p.can_raise then
    if cb then cb(false, "Player cannot be raised") end
    return false
  end
  conn:call(p.bus, MPRIS_PATH, MPRIS_IFACE, "Raise", "", {}, function(msg)
    local ok = msg ~= nil and msg.type == dbus.MSG_METHOD_RETURN
    local err = not ok and formatDbusError(msg) or nil
    if cb then cb(ok, err) end
  end)
  return true
end

function M.selectPlayer(busName)
  if busName == nil then
    selectedBus = nil
    rebuildState()
    return true
  end
  if playersByBus[busName] then
    selectedBus = busName
    rebuildState()
    M.refreshPosition(busName)
    return true
  end
  return false
end

function M.cyclePlayer(step)
  local list = state.players
  if #list <= 1 then return nil end
  step = step or 1
  local curIdx = 1
  if state.active then
    for i, p in ipairs(list) do
      if p.bus == state.active.bus then
        curIdx = i
        break
      end
    end
  end
  local nextIdx = ((curIdx - 1 + step) % #list) + 1
  local target = list[nextIdx]
  if target then
    M.selectPlayer(target.bus)
    return target
  end
  return nil
end

function M.refresh()
  if not conn then
    state.available = false
    playersByBus = {}
    ownerToBus = {}
    rebuildState()
    return state
  end

  conn:call(DBUS_BUS, DBUS_PATH, DBUS_IFACE, "ListNames", "", {}, function(msg)
    if not msg or msg.type ~= dbus.MSG_METHOD_RETURN or type(msg.body[1]) ~= "table" then
      return
    end
    local seen = {}
    for _, name in ipairs(msg.body[1]) do
      if isMprisName(name) then
        seen[name] = true
        fetchPlayer(name)
      end
    end
    for busName, _ in pairs(playersByBus) do
      if not seen[busName] then
        removePlayer(busName)
      end
    end
    rebuildState()
  end)
  return state
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "media initial notify: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        break
      end
    end
  end
end

function M.init(backend)
  backendRef = backend
  local c, err = dbus.connect()
  if not c then
    util.log("warn", "media: session D-Bus unavailable (%s)", tostring(err))
    return
  end
  conn = c
  state.available = true

  local rules = {
    "type='signal',interface='org.freedesktop.DBus',member='NameOwnerChanged'",
    "type='signal',path='/org/mpris/MediaPlayer2',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'",
    "type='signal',path='/org/mpris/MediaPlayer2',interface='org.mpris.MediaPlayer2.Player',member='Seeked'",
  }
  for _, rule in ipairs(rules) do
    conn:callSync(DBUS_BUS, DBUS_PATH, DBUS_IFACE, "AddMatch", "s", { rule }, 1000)
  end

  conn:attach(backend, onBusMessage)
  M.refresh()
end

return M
