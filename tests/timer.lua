-- Timer service logic with a fake backend and a manually advanced clock.
local Timer = require("lib.timer")

local now = 100000
local scheduled = nil
local finished = {}

local backend = {
  add_timer = function(_, ms, fn)
    assert(ms == 250)
    scheduled = fn
    return { cancel = function() scheduled = nil end }
  end,
}

Timer.init(backend, {
  nowMs = function() return now end,
  notify = function(snap) finished[#finished + 1] = snap end,
})

local function tick()
  local fn = scheduled
  scheduled = nil
  if fn then fn() end
end

local function advance(ms)
  now = now + ms
  tick()
end

local function byName(st, name)
  for _, t in ipairs(st.timers) do
    if t.name == name then return t end
  end
end

-- Format.
assert(Timer.formatRemaining(0) == "0:00")
assert(Timer.formatRemaining(65) == "1:05")
assert(Timer.formatRemaining(3599) == "59:59")
assert(Timer.formatRemaining(3600) == "1:00:00")
assert(Timer.formatRemaining(3661) == "1:01:01")
assert(Timer.formatRemaining(nil) == "0:00")

-- Validation and auto naming.
local bad, err = Timer.start("Nope", 0)
assert(bad == nil and err)
local a = Timer.start("  Pasta   bake ", 600)
assert(a.name == "Pasta bake" and a.total_sec == 600 and a.status == "running")
assert(a.remaining_sec == 600 and a.progress == 0)
local b = Timer.start(nil, 300)
local c = Timer.start("", 9000)
assert(b.name == "Timer" and c.name == "Timer 2", b.name .. "/" .. c.name)

-- Countdown, pause freezes, resume continues.
advance(61000)
local st = Timer.get()
assert(byName(st, "Pasta bake").remaining_sec == 539)
assert(st.next.name == "Timer")
Timer.pause(a.id)
advance(120000)
st = Timer.get()
assert(byName(st, "Pasta bake").status == "paused")
assert(byName(st, "Pasta bake").remaining_sec == 539)
Timer.resume(a.id)
advance(1000)
assert(byName(Timer.get(), "Pasta bake").remaining_sec == 538)

-- Extend running and paused; shrink past zero finishes.
Timer.extend(a.id, 60)
assert(byName(Timer.get(), "Pasta bake").remaining_sec == 598)
assert(byName(Timer.get(), "Pasta bake").total_sec == 660)
Timer.extend(a.id, -1000)
st = Timer.get()
assert(byName(st, "Pasta bake").status == "done")
assert(st.done == 1 and st.timers[1].id == a.id, "done sorts first")
assert(#finished == 1 and finished[1].name == "Pasta bake")

-- Huge extend clamps total and remaining together (running and paused).
Timer.extend(c.id, 10 ^ 9)
st = Timer.get()
local big = byName(st, "Timer 2")
assert(big.total_sec == 99 * 3600 + 59 * 60 + 59)
assert(big.remaining_sec <= big.total_sec, "remaining clamped to total")
Timer.pause(c.id)
Timer.extend(c.id, 10 ^ 9)
assert(byName(Timer.get(), "Timer 2").remaining_sec <= big.total_sec)
Timer.resume(c.id)

-- Extending a finished timer revives it; restart resets to full.
Timer.extend(a.id, 30)
st = Timer.get()
assert(byName(st, "Pasta bake").status == "running")
assert(byName(st, "Pasta bake").remaining_sec == 30)
Timer.restart(a.id)
assert(byName(Timer.get(), "Pasta bake").remaining_sec == 30)

-- Short timer finishes on tick and notifies exactly once.
local quick = Timer.start("Tea", 2)
advance(2500)
st = Timer.get()
assert(byName(st, "Tea").status == "done")
assert(#finished == 2 and finished[2].name == "Tea")
advance(5000)
assert(#finished == 2)

-- Dismiss only works on done; cancel removes anything.
assert(Timer.dismiss(b.id) == false)
assert(Timer.dismiss(quick.id) == true)
assert(Timer.cancel(b.id) == true)
Timer.clearFinished()
assert(Timer.get().count == 2) -- Pasta bake + Timer 2

-- Subscribers see changes and unsubscribe stops them.
local seen = 0
local unsub = Timer.subscribe(function() seen = seen + 1 end)
local before = seen
Timer.start("Sub", 10)
assert(seen == before + 1)
unsub()
Timer.start("Sub2", 10)
assert(seen == before + 1)

print("timer service: ok")
