-- Shared, on-demand Linux system metrics. No subprocesses or per-card timers.
local util = require("lib.util")
local M = {}

function M.cpu(text)
  local counters = type(text) == "string" and text:match("^cpu[ \t]+([^\n]+)")
  if not counters then return end
  local values, total = {}, 0
  for token in counters:gmatch("%S+") do
    local n = token:match("^%d+$") and math.tointeger(token)
    if not n then return end
    values[#values + 1] = n
    total = total + n
    -- guest and guest_nice are already counted in user and nice.
    if #values == 8 then break end
  end
  if not values[4] then return end
  return { total = total, idle = values[4] + (values[5] or 0) }
end

function M.memory(text)
  if type(text) ~= "string" then return end
  local total, available
  for line in text:gmatch("[^\n]+") do
    local key, amount = line:match("^(%w+):%s*(%d+)%s+kB%s*$")
    if key == "MemTotal" then total = tonumber(amount) end
    if key == "MemAvailable" then available = tonumber(amount) end
    if total and available then break end
  end
  if not total or total <= 0 or not available or available > total then return end
  return { total = total, used = total - available }
end

local function readFile(path)
  local file = io.open(path, "r")
  if not file then return end
  local text = file:read(path == "/proc/stat" and "l" or "a")
  file:close()
  return text
end

local HISTORY = 60

local function appendHistory(history, sample)
  history = history or {}
  local out = {}
  for i = math.max(1, #history - HISTORY + 2), #history do
    out[#out + 1] = history[i]
  end
  out[#out + 1] = sample or false -- an unavailable sample is a gap, not 0%
  return out
end

function M.new(backend, read)
  read = read or readFile
  local listeners, state = {}, {}
  local previous, timer, generation

  local function sample()
    local cpu = M.cpu(read("/proc/stat"))
    local memory = M.memory(read("/proc/meminfo"))
    local nextState = {}
    if cpu and previous then
      local total, idle = cpu.total - previous.total, cpu.idle - previous.idle
      if total > 0 and idle >= 0 and idle <= total then
        nextState.cpu_percent = 100 * (total - idle) / total
      end
    end
    previous = cpu
    if memory then
      nextState.memory_percent = 100 * memory.used / memory.total
      nextState.memory_used_kib, nextState.memory_total_kib = memory.used, memory.total
    end
    nextState.cpu_history = appendHistory(state.cpu_history, nextState.cpu_percent)
    nextState.memory_history = appendHistory(state.memory_history, nextState.memory_percent)
    state = nextState
  end

  local function notify(fn)
    local ok, err = pcall(fn, state)
    if not ok then util.log("error", "system metrics listener: %s", tostring(err)) end
  end

  local function schedule(active)
    timer = backend:add_timer(1000, function()
      if active ~= generation then return end
      timer = nil
      sample()
      for _, fn in pairs(listeners) do notify(fn) end
      if active == generation then schedule(active) end
    end)
  end

  return {
    get = function() return state end,
    subscribe = function(fn)
      local first = not next(listeners)
      local key = {}
      listeners[key] = fn
      if first then
        sample()
        generation = key
        schedule(generation)
      end
      notify(fn)
      return function()
        if not listeners[key] then return end
        listeners[key] = nil
        if not next(listeners) then
          generation = nil
          if timer then timer:cancel(); timer = nil end
          previous, state = nil, {}
        end
      end
    end,
  }
end

return M
