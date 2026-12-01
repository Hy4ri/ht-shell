-- Idle state & inhibitor service for ht-shell.
-- Combines:
--   1. Manual Keep Awake via lib/idle_inhibit.so (Wayland zwp_idle_inhibit_manager_v1
--      + systemd-inhibit idle:sleep lock, with optional countdown timer)
--   2. Hyprland window-level idle inhibitors from lib/hypr.lua (w.inhibiting_idle)
--   3. systemd-logind inhibitors via org.freedesktop.login1 on the system D-Bus
local dbus = require("lib.dbus")
local hypr = require("lib.hypr")
local util = require("lib.util")

local okNative, native = pcall(require, "idle_inhibit")
if not okNative then native = nil end

local M = {}

local LOGIN_BUS   = "org.freedesktop.login1"
local LOGIN_PATH  = "/org/freedesktop/login1"
local LOGIN_IFACE = "org.freedesktop.login1.Manager"
local PROPS_IF    = "org.freedesktop.DBus.Properties"
local SYSTEM_BUS  = "unix:path=/run/dbus/system_bus_socket"

local conn = nil
local backendRef = nil
local listeners = {}
local countdownTimer = nil
local refreshDebounce = nil
local hyprUnsub = nil

local state = {
  inhibited = false,
  manual = false,
  manual_duration_sec = nil,
  expires_at_ms = nil,
  remaining_sec = nil,
  wayland_active = false,
  logind_active = false,
  native_available = native ~= nil,
  hypr_inhibitors = {},
  logind_inhibitors = {},
  external_count = 0,
  reason = "Idle allowed",
}

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "idle listener: %s", tostring(err)) end
    end
  end
end

local function isIdleWhat(what)
  if type(what) ~= "string" then return false end
  for part in what:gmatch("[^:]+") do
    if part == "idle" or part == "sleep" then return true end
  end
  return false
end

function M.formatRemaining(sec)
  if type(sec) ~= "number" or sec <= 0 then return nil end
  sec = math.ceil(sec)
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  local s = sec % 60
  if h > 0 then
    return string.format("%dh%02dm", h, m)
  elseif m > 0 then
    return string.format("%dm", m)
  else
    return string.format("%ds", s)
  end
end

function M.formatRemainingLong(sec)
  if type(sec) ~= "number" or sec <= 0 then return nil end
  sec = math.ceil(sec)
  local h = math.floor(sec / 3600)
  local m = math.floor((sec % 3600) / 60)
  local s = sec % 60
  if h > 0 then
    return string.format("%dh %02dm %02ds", h, m, s)
  elseif m > 0 then
    return string.format("%dm %02ds", m, s)
  else
    return string.format("%ds", s)
  end
end

local function recompute()
  if native then
    local st = native.status()
    state.wayland_active = st.wayland == true
    state.logind_active = st.logind == true
  end

  local extCount = #(state.hypr_inhibitors or {})
  local firstApp = nil
  if state.hypr_inhibitors and state.hypr_inhibitors[1] then
    local h = state.hypr_inhibitors[1]
    firstApp = (h.class and h.class ~= "" and h.class) or h.title or "Window"
  end

  for _, inh in ipairs(state.logind_inhibitors or {}) do
    if inh.blocks_idle and not inh.is_self then
      extCount = extCount + 1
      if not firstApp then
        firstApp = inh.who ~= "" and inh.who or "System"
      end
    end
  end

  state.external_count = extCount
  state.inhibited = state.manual or (extCount > 0)

  if state.manual then
    if state.remaining_sec then
      state.reason = "Manual (" .. (M.formatRemaining(state.remaining_sec) or "0s") .. " left)"
    else
      state.reason = "Manual (indefinite)"
    end
  elseif extCount > 0 then
    if extCount == 1 and firstApp then
      state.reason = "App: " .. firstApp
    else
      state.reason = string.format("%d active blockers", extCount)
    end
  else
    state.reason = "Idle allowed"
  end
end

local function cancelCountdown()
  if countdownTimer then
    pcall(function() countdownTimer:cancel() end)
    countdownTimer = nil
  end
end

local function scheduleCountdown()
  cancelCountdown()
  if not backendRef or not state.manual or not state.expires_at_ms then return end
  countdownTimer = backendRef:add_timer(1000, function()
    countdownTimer = nil
    if not state.manual or not state.expires_at_ms then return end
    local left_ms = state.expires_at_ms - util.monoMs()
    if left_ms <= 0 then
      M.setManual(false)
      hypr.notify("Idle inhibit timer finished")
      return
    end
    state.remaining_sec = math.ceil(left_ms / 1000)
    recompute()
    notify()
    scheduleCountdown()
  end)
end

local function fetchLogindInhibitors()
  if not conn then return end
  conn:call(LOGIN_BUS, LOGIN_PATH, LOGIN_IFACE, "ListInhibitors", "", {}, function(reply, err)
    if err or not reply or not reply.body then return end
    local raw = reply.body[1]
    if type(raw) ~= "table" then return end
    local list = {}
    for _, entry in ipairs(raw) do
      if type(entry) == "table" then
        local what = tostring(entry[1] or "")
        local who = tostring(entry[2] or "")
        local why = tostring(entry[3] or "")
        local mode = tostring(entry[4] or "")
        local uid = tonumber(entry[5]) or 0
        local pid = tonumber(entry[6]) or 0
        local isSelf = (who == "ht-shell")
        local blocksIdle = (mode == "block") and isIdleWhat(what)
        list[#list + 1] = {
          what = what,
          who = who,
          why = why,
          mode = mode,
          uid = uid,
          pid = pid,
          is_self = isSelf,
          blocks_idle = blocksIdle,
        }
      end
    end
    table.sort(list, function(a, b)
      if a.blocks_idle ~= b.blocks_idle then return a.blocks_idle end
      if a.mode ~= b.mode then return a.mode == "block" end
      return a.who < b.who
    end)
    state.logind_inhibitors = list
    recompute()
    notify()
  end)
end

local function scheduleLogindRefresh()
  if not backendRef then
    fetchLogindInhibitors()
    return
  end
  if refreshDebounce then return end
  refreshDebounce = backendRef:add_timer(120, function()
    refreshDebounce = nil
    fetchLogindInhibitors()
  end)
end

local function connectSystemBus(backend)
  local c, err = dbus.connect(SYSTEM_BUS)
  if not c then
    util.log("warn", "idle: system D-Bus unavailable: %s", tostring(err))
    return
  end
  conn = c
  conn:attach(backend, function(msg)
    if msg.type == dbus.MSG_SIGNAL and msg.iface == PROPS_IF and msg.member == "PropertiesChanged" then
      local iface = msg.body and msg.body[1]
      if iface == LOGIN_IFACE then
        scheduleLogindRefresh()
      end
    end
  end)

  local rule = string.format(
    "type='signal',sender='%s',path='%s',interface='%s',member='PropertiesChanged'",
    LOGIN_BUS, LOGIN_PATH, PROPS_IF
  )
  conn:call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s", { rule })
  fetchLogindInhibitors()
end

function M.setManual(enabled, durationSec)
  enabled = enabled == true
  if enabled then
    if native then
      local ok, info = native.acquire({
        what = "idle:sleep",
        who = "ht-shell",
        why = "Manual idle inhibit",
        wayland = true,
        logind = true,
      })
      if not ok then
        util.log("warn", "idle: acquire failed (wl=%s, logind=%s)",
          tostring(info and info.wayland_err), tostring(info and info.logind_err))
      end
      state.wayland_active = info and info.wayland == true or false
      state.logind_active = info and info.logind == true or false
    else
      util.log("warn", "idle: native idle_inhibit module unavailable")
      state.wayland_active = false
      state.logind_active = false
    end

    state.manual = true
    if type(durationSec) == "number" and durationSec > 0 then
      state.manual_duration_sec = durationSec
      state.expires_at_ms = util.monoMs() + durationSec * 1000
      state.remaining_sec = math.ceil(durationSec)
      scheduleCountdown()
    else
      state.manual_duration_sec = nil
      state.expires_at_ms = nil
      state.remaining_sec = nil
      cancelCountdown()
    end
  else
    cancelCountdown()
    if native then native.release() end
    state.manual = false
    state.manual_duration_sec = nil
    state.expires_at_ms = nil
    state.remaining_sec = nil
    state.wayland_active = false
    state.logind_active = false
  end

  recompute()
  notify()
  scheduleLogindRefresh()
  return state.manual
end

function M.toggle(durationSec)
  if state.manual and not durationSec then
    return M.setManual(false)
  end
  return M.setManual(true, durationSec)
end

function M.refresh()
  hypr.refresh(true)
  fetchLogindInhibitors()
  recompute()
  notify()
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "idle subscriber init: %s", tostring(err)) end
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
  if not hyprUnsub then
    hyprUnsub = hypr.subscribe(function(hst)
      state.hypr_inhibitors = (hst and hst.inhibitors) or {}
      recompute()
      notify()
    end)
  end
  connectSystemBus(backend)
  recompute()
end

function M.shutdown()
  cancelCountdown()
  if native then pcall(native.release) end
end

return M
