local GitHub = require("lib.github_notifications")
local util = require("lib.util")

local now, timers, requests, states = 0, {}, {}, {}
local backend = {}
function backend:add_timer(ms, cb)
  local timer = { at = now + ms, run = cb, cancel = function(t) t.cancelled = true end }
  timers[#timers + 1] = timer
  return timer
end
local function tick(ms)
  now = now + ms
  local pending = timers
  timers = {}
  for _, t in ipairs(pending) do
    if not t.cancelled then
      if t.at <= now then t.run() else timers[#timers + 1] = t end
    end
  end
end
local oldNow, oldSpawn = util.monoMs, util.spawn
util.monoMs = function() return now end
util.spawn = function(cmd) requests[#requests + 1] = cmd end
local function result(contents)
  local path = assert(requests[#requests]:match(">'([^']+)'$"))
  local f = assert(io.open(path, "w"))
  assert(f:write(contents))
  f:close()
  tick(250)
  return path
end
local function observe(st) states[#states + 1] = st end
local function current() return states[#states] end

local service = GitHub.new(backend)
assert(#requests == 0 and #timers == 0)
local stop1 = service.subscribe(observe)
local mirrored
local stop2 = service.subscribe(function(st) mirrored = st end)
service.refresh()
assert(current().loading and mirrored.loading and #requests == 1)
assert(requests[1]:find("--paginate", 1, true))
assert(requests[1]:find("/notifications?per_page=100", 1, true))
local path = result("100\n")
assert(current().loading, "partial pagination must not publish a count")
result("100\n23\nok\n")
assert(current().count == 123 and mirrored.count == 123)
assert(not io.open(path), "completed result must be removed")
service.refresh()
assert(#requests == 1, "manual refresh must respect the poll floor")

tick(120000)
assert(#requests == 2)
result("100\nfailed\n")
assert(current().error == "Could not read GitHub notifications" and current().count == nil)
tick(120000)
assert(#requests == 2, "failure backs off automatic polling")
service.refresh()
result("0\nok\n")
assert(current().count == 0 and not current().error)
stop1()
tick(120000)
assert(#requests == 4, "the remaining monitor must keep polling")
stop2()
local stop3 = service.subscribe(observe)
assert(#requests == 4, "remount must reuse the in-flight request")
result("missing\n")
assert(current().error == "GitHub CLI (gh) is not installed")
service.open()
assert(requests[#requests] == "xdg-open https://github.com/notifications")
stop3()
tick(300000)
assert(#requests == 5, "hidden widget must not poll")
local stop4 = service.subscribe(observe)
assert(#requests == 6)
local timeoutPath = assert(requests[#requests]:match(">'([^']+)'$"))
tick(20000)
assert(current().error and not current().loading and not io.open(timeoutPath))
stop4()
util.spawn, util.monoMs = oldSpawn, oldNow

local configPath = os.tmpname()
local configFile = assert(io.open(configPath, "w"))
configFile:write("return {}")
configFile:close()
local _, prefs = require("lib.config").load(configPath, configPath .. ".settings")
os.remove(configPath)
assert(prefs.plugins.byId.github)
local field = "widget.github.1.section"
assert(prefs.fieldById[field].base == "hidden")
local placed = prefs.build({ [field] = "end" })
assert(require("lib.widget_spec").normalize(placed.layout["end"][1]).name == "github")

local widget = prefs.plugins.byId.github.widget
local w = { opts = {}, shell = { icons = require("lib.bar_icons"), github = {} } }
function w:bindIconLabel(_, render) self.render = render end
widget.setup(w)
assert(w.render(w, { loading = true }) == w.shell.icons.github)
assert(select(2, w.render(w, { loading = true })) == "…")
assert(select(2, w.render(w, { count = 0 })) == "0")
assert(select(2, w.render(w, { count = 150 })) == "99+")
assert(select(5, w.render(w, { count = 150 })):find("150 unread", 1, true))
assert(select(2, w.render(w, { error = "Unavailable" })) == "!")
local clicks = {}
function w:action(id) clicks[#clicks + 1] = id end
widget.on.left_click(w)
widget.on.right_click(w)
assert(table.concat(clicks, ",") == "open,refresh")

print("GitHub notification tests passed")
