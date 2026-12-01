-- Run from the project root with Lua 5.3+. No compositor or native module required.
local function fixture(useWatch, initialRaw, failures, attachFails)
  local raw, now = initialRaw, 0
  local installs, reads, closed, removed = 0, 0, 0, 0
  local timers, idle = {}, {}
  local result, fdCallback, stateName
  local handle = {}
  local backend = {}
  function backend:add_fd(fd, fn)
    assert(fd == 42)
    if attachFails then error("fd unavailable") end
    fdCallback = fn -- add_fd has no return value on the real backend.
  end
  function backend:remove_fd(fd)
    assert(fd == 42)
    removed = removed + 1
  end
  function backend:add_idle(fn) idle[#idle + 1] = fn end
  function backend:add_timer(delay, fn)
    local timer = { delay = delay, fn = fn, cancel = function(t) t.cancelled = true end }
    timers[#timers + 1] = timer
    return timer
  end
  local env = setmetatable({
    os = { getenv = function(key) if key == "XDG_RUNTIME_DIR" then return "/isolated" end end },
    io = { open = function(path)
      assert(path == "/isolated/ht-bar-default.tsv")
      reads = reads + 1
      if raw then return { read = function() return raw end, close = function() end } end
    end },
    require = function(name)
      if name == "lib.util" then return {
        monoMs = function() return now end,
        shellQuote = function(s) return s end,
        log = function() end,
        capture = function(command)
          assert(command:find("hypr_hook.lua", 1, true))
          installs = installs + 1
          if installs <= failures then return "unavailable" end
          raw = "TITLE\tRecovered\nMON\tTEST\t1\ttrue\n"
          return "ok"
        end,
      } end
      assert(name == "filewatch")
      if not useWatch then error("native helper not installed") end
      return {
        open = function(dir) assert(dir == "/isolated"); return handle, 42 end,
        close = function(h) assert(h == handle); closed = closed + 1 end,
        drain = function(h, name)
          assert(h == handle)
          stateName = name
          return result
        end,
      }
    end,
  }, { __index = _G })
  local hypr = assert(loadfile("lib/hypr.lua", "t", env))()
  hypr.init(backend, 100)
  return {
    hypr = hypr,
    timers = timers,
    installs = function() return installs end,
    reads = function() return reads end,
    setRaw = function(s) raw = s end,
    setNow = function(ms) now = ms end,
    fireFd = function(v)
      result = v
      fdCallback()
      assert(stateName == "ht-bar-default.tsv")
    end,
    idle = idle,
    removed = function() return removed end,
    closed = function() return closed end,
  }
end

local f = fixture(true, nil, 0)
local applied = {}
local unsubscribe = f.hypr.subscribe(function(st) applied[#applied + 1] = st end)
assert(#f.timers == 0 and f.installs() == 1 and applied[1].title == "Recovered")
local reads = f.reads()
f.setRaw("TITLE\tSecond\nMON\tTEST\t2\ttrue\t720\t450\nWS\t2\t2\tTEST\t1\tfalse\ttrue\nWS\t3\t3\tTEST\t0\tfalse\n")
f.fireFd(false) -- unrelated rename
assert(f.reads() == reads and #applied == 1)
f.fireFd(true)
assert(#applied == 2 and applied[2].title == "Second" and applied[2].active.TEST == 2)
assert(applied[2].workspaces[1].urgent and applied[2].workspaces[2].urgent == false)
assert(applied[2].output_sizes.TEST.w == 720 and applied[2].output_sizes.TEST.h == 450)
f.fireFd(true) -- duplicate notification should not fan out
f.hypr.poke()
assert(#applied == 2 and #f.timers == 0)

f.setRaw("RELOAD\n")
f.fireFd(true) -- too soon to reinstall, so keep the last good snapshot and retry
assert(#applied == 2 and #f.timers == 1 and f.timers[1].delay == 500)
f.setNow(500)
f.timers[1].fn()
assert(#applied == 3 and applied[3].active.TEST == 1 and f.installs() == 2)
f.fireFd(nil) -- invalidated watch switches to polling; teardown after FD dispatch
assert(#f.timers == 2 and f.timers[2].delay == 100 and f.removed() == 0 and f.closed() == 0)
f.idle[1]()
assert(f.removed() == 1 and f.closed() == 1)
unsubscribe()
f.setRaw("TITLE\tPolling\n")
f.timers[2].fn()
assert(f.hypr.state.title == "Polling" and #applied == 3)

local startup = fixture(true, "TITLE\tStale\n", 1)
assert(startup.hypr.state == nil and startup.installs() == 1)
startup.setNow(500)
startup.timers[1].fn()
assert(startup.hypr.state.title == "Recovered" and #startup.timers == 1)

local fallback = fixture(false, nil, 0)
assert(#fallback.timers == 1 and fallback.timers[1].delay == 100)
local failedAttach = fixture(true, nil, 0, true)
assert(#failedAttach.timers == 1 and failedAttach.closed() == 1)

print("Hyprland snapshot watch, reload recovery and polling fallback: OK")
