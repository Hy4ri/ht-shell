local System = require("lib.system_metrics")

local a = assert(System.cpu("cpu  40 0 10 30 20 0 0 0 100 200\ncpu0 10 0 10 20"))
local b = assert(System.cpu("cpu  60 0 10 40 30 0 0 0 120 220"))
assert(a.total == 100 and a.idle == 50 and b.total == 140 and b.idle == 70)
assert(not System.cpu("cpu0  90 0 10 0"))
assert(not System.cpu("cpu  1 2 three 4"))
local m = assert(System.memory("MemTotal: 1000 kB\nMemFree: 5 kB\nMemAvailable: 400 kB\n"))
assert(m.used == 600 and m.total == 1000)
assert(not System.memory("MemTotal: 1000 kB\nMemFree: 5 kB\n"))
assert(not System.memory("MemTotal: 1000 kB\nMemAvailable: 2000 kB\n"))

local timers, reads = {}, {}
local backend = { add_timer = function(_, ms, fn)
  assert(ms == 1000)
  local timer = { fire = fn, cancel = function(self) self.cancelled = true end }
  timers[#timers + 1] = timer
  return timer
end }
local input = { ["/proc/stat"] = "cpu  40 0 10 30 20", ["/proc/meminfo"] = "MemTotal: 1000 kB\nMemAvailable: 400 kB" }
local service = System.new(backend, function(path)
  reads[path] = (reads[path] or 0) + 1
  return input[path]
end)
assert(not next(service.get()) and #timers == 0)
local first, second
local stopA = service.subscribe(function(st) first = st end)
local stopB = service.subscribe(function(st) second = st end)
assert(first == second and first.cpu_percent == nil and first.memory_percent == 60)
assert(first.memory_used_kib == 600 and reads["/proc/stat"] == 1 and #timers == 1)
assert(first.cpu_history[1] == false and first.memory_history[1] == 60)
local initial = first

input["/proc/stat"] = "cpu  60 0 10 40 30"
timers[1].fire()
assert(first == second and first.cpu_percent == 50 and reads["/proc/meminfo"] == 2 and #timers == 2)
assert(first.cpu_history[2] == 50 and #initial.cpu_history == 1)
stopB()
input["/proc/stat"] = nil
input["/proc/meminfo"] = nil
timers[2].fire()
assert(first.cpu_percent == nil and first.memory_percent == nil and second.cpu_percent == 50)
input["/proc/stat"] = "cpu  60 0 10 40 30"
timers[3].fire()
assert(first.cpu_percent == nil) -- Re-establish baseline after an unavailable sample.
input["/proc/stat"] = "cpu  60 0 10 40 30"
timers[4].fire()
assert(first.cpu_percent == nil) -- No elapsed CPU ticks.
input["/proc/stat"] = "cpu  1 0 1 1 0"
timers[5].fire()
assert(first.cpu_percent == nil) -- Counters reset.
stopA()
assert(timers[6].cancelled and not next(service.get()))
timers[6].fire()
assert(#timers == 6)
local stop = service.subscribe(function(st) first = st end)
input["/proc/meminfo"] = "MemTotal: 1000 kB\nMemAvailable: 700 kB"
for _ = 1, 65 do timers[#timers].fire() end
assert(#first.cpu_history == 60 and #first.memory_history == 60)
assert(first.memory_history[1] == 30 and first.memory_history[60] == 30)
stop()
print("system metrics: ok")
