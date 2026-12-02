-- Fake Wayland transport and action spies. Never talks to the desktop or logind.
local IdleActions = require("lib.idle_actions")
local Schedule = require("lib.idle_schedule")
local cfg = { enabled = true, dim_percent = 20, triggers = {
  {after = 300, action = "sleep"}, {after = 200, action = "dim"}, {after = 100, action = "lock"},
  {after = 1, action = "shutdown", enabled = false},
}}

local function fixture(hasLockEvents)
  local f = { calls = {}, warnings = {}, arms = {}, idles = {}, opens = 0 }
  local watch = {}
  local ready
  local function add(name)
    f.calls[#f.calls + 1] = name
  end
  local backend = {
    add_fd = function(_, fd, fn) assert(fd == 42); ready = fn end,
    remove_fd = function(_, fd) assert(fd == 42); ready = nil; add("remove") end,
    add_idle = function(_, fn) f.idles[#f.idles + 1] = fn end,
  }
  local native = {
    open = function() f.opens = f.opens + 1; return watch, 42, hasLockEvents end,
    arm = function(h, delays)
      assert(h == watch)
      f.arms[#f.arms + 1] = table.concat(delays, "/")
      return true
    end,
    close = function(h) assert(h == watch); add("close") end,
    drain = function(h) assert(h == watch); return table.unpack(f.event, 1, 3) end,
  }
  local saved = {}
  f.policy = IdleActions.start(backend, native, {
    lock = function() add("lock") end,
    dim = function(pct) assert(pct == 20); add("dim"); return saved end,
    restore = function(snapshot) assert(snapshot == saved); add("restore") end,
    power = function(method) add(method) end,
    command = function(cmd) add(cmd) end,
    warn = function(msg) f.warnings[#f.warnings + 1] = msg end,
  })
  function f.emit(reached, resumed, locked)
    f.event = { reached, resumed, locked }
    ready()
  end
  function f.expect(expected)
    local actual = table.concat(f.calls, ",")
    assert(actual == expected, ("expected [%s] but got [%s]"):format(expected, actual))
  end
  return f
end

do
  local f = fixture(true)
  f.policy.configure({ enabled = false })
  assert(f.opens == 0)
  f.policy.configure(cfg)
  assert(f.arms[1] == "100000/200000/300000")
  f.emit(1, 0, false)
  f.emit(3, 0, true)
  f.emit(7, 0, true)
  f.emit(7, 0, true)
  f.emit(0, 7, true)
  f.expect("lock,dim,Suspend,restore")
  f.emit(1, 0, false) -- input reset, then a fresh 100 seconds
  f.expect("lock,dim,Suspend,restore,lock")
end

do
  local f = fixture(true)
  f.policy.configure(cfg)
  f.emit(0, 1, false) -- lock deadline and input arrived in the same batch
  f.expect("")
  f.emit(7, 0, false)
  f.expect("lock,dim")
  assert(f.warnings[1]:find("not confirmed", 1, true))
  f.emit(7, 0, true) -- stale deadline must not fire now
  f.expect("lock,dim")
  f.policy.prepareForSleep(true)
  assert(f.arms[#f.arms] == "")
  f.emit(7, 0, true)
  f.policy.prepareForSleep(false)
  assert(f.arms[#f.arms] == "100000/200000/300000")
  f.expect("lock,dim,restore")
end

do
  local f = fixture(true)
  f.policy.configure(cfg)
  f.policy.inhibitors(false, true)
  f.emit(1, 0, false)
  f.emit(7, 0, true)
  f.expect("lock,dim")
  f.policy.inhibitors(true, true)
  assert(f.arms[#f.arms] == "")
  f.emit(7, 0, true)
  f.policy.inhibitors(false, false)
  assert(f.arms[#f.arms] == "100000/200000/300000")
  f.emit(3, 0, true)
  f.policy.configure({ enabled = false })
  assert(f.arms[#f.arms] == "")
  f.policy.shutdown()
  f.expect("lock,dim,restore,dim,restore,remove,close")
end

do
  local f = fixture(false)
  f.policy.configure(cfg)
  assert(f.arms[1] == "100000/200000" and #f.warnings == 1)
  f.emit(3, 0, false)
  f.emit(nil, "lost", nil)
  f.expect("lock,dim,restore")
  assert(#f.idles == 1)
  f.idles[1]()
  f.expect("lock,dim,restore,remove,close")
end

do
  local f = fixture(true)
  local all = {enabled = true, dim_percent = 20, triggers = {}}
  for i = 1, 10 do all.triggers[i] = {after = i, action = "command", command = "mark" .. i} end
  f.policy.configure(all)
  f.emit(1023, 0, false)
  f.emit(1023, 0, false)
  f.expect("mark1,mark2,mark3,mark4,mark5,mark6,mark7,mark8,mark9,mark10")
  all.triggers[11] = {after = 11, action = "shutdown"}
  f.policy.configure(all)
  assert(f.arms[2] == "" and f.warnings[1]:match("10 triggers"))
end

do
  local f = fixture(true)
  f.policy.configure({enabled = true, dim_percent = 20, triggers = {
    {after = 100, action = "command", command = "marker"},
    {after = 200, action = "shutdown"}, {after = 300, action = "sleep"},
  }})
  f.emit(7, 0, true)
  f.expect("marker,PowerOff")
  f.emit(0, 7, true)
  f.emit(7, 0, true)
  f.expect("marker,PowerOff,marker,PowerOff")
end

do
  local Settings = require("lib.settings")
  local config = { layout = {}, idle = { enabled = false, dim_percent = 20, triggers = Schedule.defaults() } }
  local model = Settings.model(config, {})
  assert(model.locate("idle.triggers").title == "Idle actions")
  local rows = {{after = 130, action = "shutdown", enabled = false}, {after = 100, action = "lock"},
    {after = 110, action = "command", command = "printf '%s' 'a:b'"}}
  local values = { ["idle.enabled"] = "true", ["idle.triggers"] = Schedule.encode(rows) }
  assert(model.validate(values))
  model.apply(values)
  assert(config.idle.enabled and config.idle.triggers[1].enabled == false)
  assert(config.idle.triggers[3].command == rows[3].command)
  assert(not model.idleTriggers.confirmShutdown(values, {}))
  rows[1].enabled = true
  values["idle.triggers"] = Schedule.encode(rows)
  assert(model.idleTriggers.confirmShutdown(values, {}))
  assert(not model.idleTriggers.confirmShutdown(values, values))
  local sorted = assert(Schedule.decode(model.idleTriggers.sortDraft(values["idle.triggers"])))
  assert(sorted[1].after == "100" and sorted[3].action == "shutdown")
  rows[1].after = "1.5"
  values["idle.triggers"] = Schedule.encode(rows)
  local ok, _, id, issues = model.validate(values)
  assert(not ok and id == "idle.triggers" and issues[1].row == 1)
  values["idle.triggers"] = ""
  assert(model.validate(values))
  model.apply(values)
  assert(#config.idle.triggers == 0)
end

print("idle actions: ok")
