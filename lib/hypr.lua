-- Shared Hyprland state service. One reader for all bars/widgets.
--
-- Installs native Hyprland Lua event listeners (lib/hypr_hook.lua) once via
-- hyprctl eval. Hyprland pushes state snapshots to a tmpfs file on every
-- hl.on(...) event. A file watch wakes the event loop when the snapshot is
-- replaced; builds without the native helper fall back to polling.
local util = require("lib.util")
local hasFilewatch, filewatch = pcall(require, "filewatch")
local RETRY_MS = 500

local M = { state = nil }
local subs = {}
local nextId = 0
local lastRaw = nil
local lastInstallMs = -1e9
local backend, interval, timer, timerDelay
local watch
local needsSnapshot = true
local hookInstalled = false

local libDir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./lib/"
local hookPath = libDir .. "hypr_hook.lua"

local runtimeDir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
local his = os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "default"
local stateName = "ht-bar-" .. his .. ".tsv"
local statePath = runtimeDir .. "/" .. stateName

local function readFile(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local data = f:read("a")
  f:close()
  return data
end

local function installHook(force)
  local now = util.monoMs()
  if not force and (now - lastInstallMs) < RETRY_MS then return false end
  lastInstallMs = now
  local expr = string.format("dofile(%q)(%q)", hookPath, statePath)
  local out = util.capture("hyprctl eval " .. util.shellQuote(expr) .. " 2>&1")
  if not out:match("^ok") then
    util.log("warn", "hypr hook install failed: %s", out:gsub("%s+$", ""))
    return false
  end
  return true
end

local function parse(raw)
  local st = {
    title = "",
    class = "",
    floating = false,
    fullscreen = 0,
    submap = "",
    active = {},
    output_sizes = {},
    focused = nil,
    workspaces = {},
    inhibitors = {},
  }
  for line in raw:gmatch("[^\n]+") do
    local f = {}
    for part in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = part end
    local kind = f[1]
    if kind == "TITLE" then
      st.title = f[2] or ""
    elseif kind == "CLASS" then
      st.class = f[2] or ""
    elseif kind == "WINFLAGS" then
      st.floating = f[2] == "true"
      st.fullscreen = tonumber(f[3]) or 0
    elseif kind == "SUBMAP" then
      st.submap = f[2] or ""
    elseif kind == "MON" then
      st.active[f[2]] = tonumber(f[3])
      local w, h = tonumber(f[5]), tonumber(f[6])
      if w and h and w > 0 and h > 0 then
        st.output_sizes[f[2]] = { w = w, h = h, reserved = {
          top = tonumber(f[7]) or 0, right = tonumber(f[8]) or 0,
          bottom = tonumber(f[9]) or 0, left = tonumber(f[10]) or 0,
        } }
      end
      if f[4] == "true" then st.focused = f[2] end
    elseif kind == "WS" then
      local id = tonumber(f[2])
      if id then
        st.workspaces[#st.workspaces + 1] = {
          id = id,
          name = f[3],
          monitor = f[4],
          windows = tonumber(f[5]) or 0,
          has_fullscreen = f[6] == "true",
          urgent = f[7] == "true",
        }
      end
    elseif kind == "INHIBIT" then
      st.inhibitors[#st.inhibitors + 1] = {
        class = f[2] or "",
        title = f[3] or "",
      }
    end
  end
  return st
end

local function missing(raw)
  return raw == nil or raw == "" or raw == "RELOAD\n"
end

local function updateTimer()
  if not backend then return end
  local delay
  if not watch then
    delay = interval
  elseif needsSnapshot then
    delay = RETRY_MS
  end
  if delay == timerDelay then return end
  if timer then timer:cancel() end
  timer, timerDelay = nil, delay
  if delay then
    timer = backend:add_timer(delay, function()
      timer, timerDelay = nil, nil
      M.refresh(false)
    end)
  end
end

function M.refresh(force)
  local raw = readFile(statePath)
  if missing(raw) or not hookInstalled then
    hookInstalled = installHook(force)
    if hookInstalled then raw = readFile(statePath) end
  end
  needsSnapshot = not hookInstalled or missing(raw)
  updateTimer()
  if needsSnapshot or (not force and raw == lastRaw) then return end
  lastRaw = raw
  local st = parse(raw)
  M.state = st
  for _, fn in pairs(subs) do fn(st) end
end

local function startWatch()
  if not hasFilewatch or not (backend.add_fd and backend.remove_fd and backend.add_idle) then return end
  -- Watch the directory, not the inode that atomic rename replaces.
  local handle, fd = filewatch.open(runtimeDir)
  if not handle then
    util.log("warn", "Hyprland file watch unavailable: %s", tostring(fd))
    return
  end
  local ok, err = pcall(backend.add_fd, backend, fd, function()
    if watch ~= handle then return end
    local changed = filewatch.drain(handle, stateName)
    if changed == nil then
      watch = nil
      -- The toolkit is iterating its FD list here. Remove it after dispatch.
      backend:add_idle(function()
        backend:remove_fd(fd)
        filewatch.close(handle)
      end)
      util.log("warn", "Hyprland file watch lost; falling back to polling")
    end
    if changed ~= false then M.refresh(false) end
  end)
  if ok then
    watch = handle
  else
    filewatch.close(handle)
    util.log("warn", "could not attach Hyprland file watch: %s", tostring(err))
  end
end

function M.configure(ms)
  interval = ms
  updateTimer()
end

function M.init(b, ms)
  backend, interval = b, ms
  startWatch()
  M.refresh(true)
end

-- fn(state) is called now (if state is known) and on every change.
function M.subscribe(fn)
  nextId = nextId + 1
  local id = nextId
  subs[id] = fn
  if not M.state then M.refresh(false) else fn(M.state) end
  return function() subs[id] = nil end
end

-- Ask for an immediate state file check after an action.
function M.poke()
  if backend and not watch then
    backend:add_timer(25, function() M.refresh(false) end)
  end
end

-- Run arbitrary Hyprland Lua via hyprctl eval.
function M.eval(code)
  util.spawn("hyprctl eval " .. util.shellQuote(code))
  M.poke()
end

-- Evaluate an hl.dsp.* expression inside Hyprland's Lua VM.
function M.dispatch(expr)
  M.eval("hl.dispatch(" .. expr .. ")")
end

-- target: workspace id, or a selector like "e+1" / "m-1"
function M.focusWorkspace(target)
  M.dispatch(string.format("hl.dsp.focus({ workspace = %q })", tostring(target)))
end

-- Native Hyprland notification via hl.notification.create.
function M.notify(text, opts)
  opts = opts or {}
  local timeout = tonumber(opts.timeout) or 3000
  local icon = opts.icon or "info"
  M.eval(string.format(
    "hl.notification.create({ text = %q, timeout = %d, icon = %q })",
    tostring(text), timeout, tostring(icon)
  ))
end

return M
