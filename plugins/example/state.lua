-- Local helper module loaded by plugins/example/init.lua via require("./state").
--
-- Plugins run in a sandboxed environment:
--   require("colors")      -> allowed (semantic color tokens from colors.lua)
--   require("./helper")    -> allowed (files inside this plugin folder)
--   require("lib.*")       -> forbidden (use shell.* facades instead)
--   require("hyprtoolkit") -> forbidden (use w:* and view:* builders instead)
--
-- This tiny pub/sub store matches the same get() + subscribe(fn) contract used
-- by host services (shell.audio, shell.hypr, shell.idle, etc.), so both bar
-- widgets (w:subscribe) and panels (view:bind) can react to it automatically.

local M = {}

local data = {
  count = 0,
  note = "Hello from an ht-shell plugin",
  pinned = false,
  ticks = 0,
}

local listeners = {}

local function snapshot()
  return {
    count = data.count,
    note = data.note,
    pinned = data.pinned,
    ticks = data.ticks,
  }
end

local function emit()
  local snap = snapshot()
  -- Copy the listener list so unsubscribing inside a callback is safe.
  local copy = {}
  for fn in pairs(listeners) do copy[#copy + 1] = fn end
  for _, fn in ipairs(copy) do pcall(fn, snap) end
end

function M.get()
  return snapshot()
end

-- Subscribe to state changes. Calls fn(state) immediately with the current
-- snapshot and returns an unsubscribe function.
function M.subscribe(fn)
  listeners[fn] = true
  pcall(fn, snapshot())
  return function()
    listeners[fn] = nil
  end
end

function M.setCount(value)
  local n = math.floor(tonumber(value) or 0)
  if n == data.count then return data.count end
  data.count = n
  emit()
  return data.count
end

function M.bump(delta)
  return M.setCount(data.count + (tonumber(delta) or 1))
end

function M.setNote(text)
  local nextNote = tostring(text or "")
  if nextNote == data.note then return end
  data.note = nextNote
  emit()
end

function M.setPinned(on)
  local nextPinned = on == true
  if nextPinned == data.pinned then return end
  data.pinned = nextPinned
  emit()
end

function M.tick()
  data.ticks = data.ticks + 1
  emit()
end

function M.reset()
  data.count = 0
  data.pinned = false
  emit()
end

return M
