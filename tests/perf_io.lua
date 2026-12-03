-- Exercise service ordering with a manually stepped event loop and transport.
local function fixture(module)
  local timers, jobs, calls = {}, {}, {}
  local backend = {}
  function backend:add_timer(ms, fn)
    local t = { ms = ms, fn = fn, cancel = function(self) self.cancelled = true end }
    timers[#timers + 1] = t
    return t
  end
  local env = setmetatable({
    os = setmetatable({ execute = function(cmd) error("unexpected blocking command: " .. cmd) end }, {__index = os}),
    require = function(name)
    if name == "lib.process" then return { run = function(b, argv, _, fn)
      assert(b == backend and #jobs == 0, "commands must be serialized")
      local job = {argv = argv, fn = fn}
      jobs[#jobs + 1], calls[#calls + 1] = job, table.concat(argv, " ")
      return function() job.cancelled = true end
    end } end
    if name == "filewatch" then return { list_dir = function() return {} end } end
    if name == "lib.util" then
      local u = require(name)
      return setmetatable({
        log = function() end,
        capture = function(cmd)
          error("unexpected blocking command: " .. cmd)
        end,
      }, {__index = u})
    end
    return require(name)
  end }, { __index = _G })
  local function tick(ms)
    for _, t in ipairs(timers) do
      if t.ms == ms and not t.cancelled and not t.fired then
        t.fired = true
        t.fn()
        return
      end
    end
    error("no timer at " .. ms)
  end
  local function done(pattern, out, err)
    local job = assert(table.remove(jobs, 1), "no pending command")
    assert(table.concat(job.argv, " "):find(pattern, 1, true), table.concat(job.argv, " "))
    if not job.cancelled then job.fn(out, err) end
  end
  return assert(loadfile("lib/" .. module .. ".lua", "t", env))(), backend, tick, done, jobs, calls
end

local function status(vol, muted)
  return ([=[
Audio
 ├─ Sinks:
 │  *   51. Headphones [vol: %s%s]
 │      52. Speakers [vol: 0.30]
 ├─ Sources:
 │  *   53. Mic [vol: 0.50]
 └─ Streams:
Video
]=]):format(vol, muted and " MUTED" or "")
end

do
  local audio, backend, tick, done, jobs = fixture("audio")
  audio.init({backend = backend})
  assert(not audio.get().available and #jobs == 1, "startup must not wait")
  done("wpctl status", status("0.90"))
  assert(audio.get().sink.percent == 90)

  -- An older poll cannot overwrite volume changes queued while it was running.
  audio.refresh()
  assert(audio.adjustVolume(nil, 10))
  assert(audio.adjustVolume(nil, 10))
  assert(audio.adjustVolume(nil, -5))
  assert(audio.get().sink.percent == 105)
  done("wpctl status", status("0.90"))
  assert(audio.get().sink.percent == 105)
  done("set-volume -l 1.50 @DEFAULT_AUDIO_SINK@ 20%+", "")
  done("set-volume -l 1.50 @DEFAULT_AUDIO_SINK@ 5%-", "")
  done("wpctl status", status("1.05"))
  assert(audio.get().sink.percent == 105 and #jobs == 0)

  assert(audio.setVolume(nil, 20))
  assert(audio.setVolume(nil, 35))
  assert(#jobs == 0 and audio.get().sink.percent == 35)
  tick(35)
  done("set-volume @DEFAULT_AUDIO_SINK@ 0.35", nil, "failed")
  done("wpctl status", status("1.05"))
  assert(audio.get().sink.percent == 105)

  assert(audio.toggleMute())
  assert(audio.get().sink.muted)
  assert(audio.setDefault(52))
  assert(audio.get().sink.id == 52)
  done("set-mute @DEFAULT_AUDIO_SINK@ toggle", "")
  done("set-default 52", "")
  done("wpctl status", status("1.05", true):gsub("%*   51", "    51"):gsub("     52", " *   52"))
  assert(audio.get().sink.id == 52 and #jobs == 0)
end

local monitor = [[
Display 1
   I2C bus:          /dev/i2c-12
   DRM connector:    card0-HDMI-A-3
   Monitor:          RTK:ANMITE:
]]
do
  local bri, backend, tick, done, jobs = fixture("brightness")
  bri.init(backend)
  tick(300)
  assert(bri.get().scanning and #bri.get().displays == 0)
  bri.rescan(true)  -- Hotplug during detection must discard its older result.
  done("ddcutil detect --brief", monitor)
  assert(#bri.get().displays == 0)
  done("ddcutil detect --brief", monitor)
  assert(#bri.get().displays == 0, "never present a guessed brightness")
  done("getvcp 10 --brief", "VCP 10 C 60 100")
  local d = assert(bri.get().displays[1])
  assert(d.percent == 60 and not bri.get().scanning)

  bri.refreshDdc()
  assert(bri.setPercent(d, 70) and bri.setPercent(d, 80))
  tick(120)
  assert(d.percent == 80)
  done("getvcp 10 --brief", "VCP 10 C 60 100")
  assert(d.percent == 80, "discard a stale read while writing")
  done("setvcp 10 80", nil, "failed")
  done("getvcp 10 --brief", "VCP 10 C 60 100")
  assert(d.percent == 60 and #jobs == 0)

  bri.rescan(true)
  assert(bri.get().displays[1] == d, "keep known display while detecting")
  bri.configure({ddc = false})
  assert(#bri.get().displays == 0 and not bri.get().scanning)
  bri.configure({ddc = true})
  tick(20)
  done("ddcutil detect --brief", monitor)
  assert(#bri.get().displays == 0)
  done("ddcutil detect --brief", "")
  assert(#jobs == 0 and #bri.get().displays == 0 and not bri.get().scanning)
end

-- Kernel-backed watch: plain writes, renames, duplicate and unrelated names.
do
  local watch = require("filewatch")
  local dir = os.tmpname()
  assert(os.remove(dir))
  assert(os.execute("mkdir -m 700 -- " .. require("lib.util").shellQuote(dir)))
  local function write(path) assert(io.open(path, "w")):close() end
  local base, fired, fdCallback = dir .. "/ht-bar-local", 0
  local nextTick, idle, fd, removed
  local backend = {
    add_timer = function(_, delay, cb) assert(delay == 100); nextTick = cb end,
    add_fd = function(_, n, cb) fd, fdCallback = n, cb end,
    remove_fd = function(_, n) assert(fd == n); removed = true end,
    add_idle = function(_, cb) idle = cb end,
  }
  local app = {lock = function() fired = fired + 1 end, shell = {}}
  app.plugins = {order = {"test"}, byId = { test = {actions = { run = function(shell)
    assert(shell == app.shell)
    fired = fired + 10
  end}}}}
  local link = dir .. "/link"
  assert(os.execute("ln -s -- target " .. require("lib.util").shellQuote(link)))
  assert(watch.read_link(link) == "target" and table.concat(watch.list_dir(dir)) == "link")
  assert(os.remove(link))
  local snapshot = assert(watch.open(dir))
  write(dir .. "/state")
  assert(watch.drain(snapshot, "state") == false, "plain writes must not wake snapshot watchers")
  assert(os.rename(dir .. "/state", dir .. "/state.new"))
  assert(watch.drain(snapshot, "state.new") == true)
  assert(os.remove(dir .. "/state.new"))
  assert(watch.drain(snapshot, "state.new") == true)
  watch.close(snapshot)
  write(base .. ".lock")
  require("lib.triggers").start(backend, app, base)
  assert(fdCallback and not nextTick and fired == 0)
  write(base .. ".lock"); write(base .. ".lock")
  write(base .. "-other.lock")
  local temp = dir .. "/move"
  write(temp); assert(os.rename(temp, base .. ".test.run"))
  fdCallback(); fdCallback()
  assert(fired == 11 and not nextTick)
  assert(os.remove(base .. "-other.lock"), "unrelated flag was consumed")
  assert(os.remove(dir))
  fdCallback()
  assert(not removed and idle and nextTick, "switch to polling on watch loss")
  idle(); assert(removed)
  assert(os.execute("mkdir -m 700 -- " .. require("lib.util").shellQuote(dir)))
  write(base .. ".lock")
  nextTick()
  assert(fired == 12)
  assert(os.remove(dir))
  assert(type(watch.drain) == "function", "snapshot watch API remains")
end
print("performance I/O ordering and trigger tests passed")
