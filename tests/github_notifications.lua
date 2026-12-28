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
assert(requests[1]:find("/notifications?all=false&per_page=50", 1, true))
local first = "42\towner/repo\tPullRequest\tRead the book\n"
local second = "81\towner/next\tIssue\tFix <layout> & spacing\n"
local path = result("page\n" .. first)
assert(current().loading, "a title ending in 'ok' is not the success footer")
result("page\n" .. first .. "page\n" .. second .. first .. "ok\n")
assert(#current().items == 2 and mirrored.items == current().items)
assert(current().items[2].title == "Fix <layout> & spacing")
assert(not io.open(path), "completed result must be removed")
service.refresh()
service.markRead("42;invalid")
service.markRead("99")
assert(#requests == 1, "invalid IDs and early refreshes must not spawn")

service.markRead("42")
assert(current().marking == "42" and #current().items == 2)
assert(requests[2]:find("-X PATCH --silent '/notifications/threads/42'", 1, true))
service.markRead("81")
service.refresh()
assert(#requests == 2, "writes and reads must share the same in-flight gate")
result("failed\n")
assert(current().markError == "42" and #current().items == 2)
service.markRead("42")
result("ok\n")
assert(#current().items == 1 and current().items[1].id == "81")
service.markRead("81")
result("ok\n")
assert(#current().items == 0)

tick(120000)
assert(#requests == 5)
result("page\n" .. first .. "failed\n")
assert(current().error and #current().items == 0, "failed later pages cannot replace the snapshot")
tick(120000)
assert(#requests == 5, "failure backs off automatic polling")
service.refresh()
result("page\nok\n")
assert(#current().items == 0 and not current().error)
stop1()
tick(120000)
assert(#requests == 7, "the remaining monitor must keep polling")
stop2()
local stop3 = service.subscribe(observe)
assert(#requests == 7, "remount must reuse the in-flight request")
result("missing\n")
assert(current().error == "GitHub CLI (gh) is not installed")
service.open()
assert(requests[#requests] == "xdg-open https://github.com/notifications")
stop3()
tick(300000)
assert(#requests == 8, "hidden widget must not poll")
local stop4 = service.subscribe(observe)
assert(#requests == 9)
local timeoutPath = assert(requests[#requests]:match(">'([^']+)'$"))
tick(20000)
assert(current().error and not current().loading and not io.open(timeoutPath))
stop4()

local bulk = GitHub.new(backend)
local stopBulk = bulk.subscribe(observe)
local start = #requests
bulk.markAllRead()
assert(#requests == start, "don't write when the inbox is unknown")
result("page\n" .. first .. second .. "ok\n")
bulk.markAllRead()
assert(current().markingAll and #current().items == 2)
assert(requests[#requests]:find("-X PUT --include --silent /notifications", 1, true))
bulk.markAllRead()
assert(#requests == start + 1, "can't duplicate an in-flight bulk write")
result("failed\n")
assert(current().markError == "all" and #current().items == 2)
bulk.markAllRead()
result("202\nok\n")
assert(current().bulkPending and #current().items == 2, "202 is queued, not complete")
bulk.markRead("42")
bulk.markAllRead()
assert(#requests == start + 2)
tick(60000)
assert(#requests == start + 3 and current().loading)
result("page\n" .. second .. "ok\n")
assert(not current().bulkPending and #current().items == 1, "a fresh GET determines what's unread")
bulk.markAllRead()
result("205\nok\n")
assert(#current().items == 0)
bulk.markAllRead()
assert(#requests == start + 4, "don't write when the inbox is empty")
stopBulk()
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

local plugin = prefs.plugins.byId.github
local widget = plugin.widget
local w = { opts = {}, shell = { icons = require("lib.bar_icons"), github = service } }
function w:bindIconLabel(_, render) self.render = render end
widget.setup(w)
assert(w.render(w, { loading = true }) == nil)
assert(w.render(w, { items = {} }) == nil)
local many = {}
for k = 1, 150 do many[k] = {} end
assert(select(2, w.render(w, { items = many })) == "99+")
assert(select(5, w.render(w, { items = many })):find("150 unread", 1, true))
assert(select(2, w.render(w, { error = "Unavailable" })) == "!")

local items = {}
local opened, marked, closed = {}, nil, false
local shell = {
  github = {
    get = function() return { items = items } end,
    markRead = function(id) marked = id end,
    markAllRead = function() marked = "all" end,
  },
  panel = { toggle = function(id) opened[#opened+1] = id end, close = function(id) closed = id end },
}
local host = require("lib.panel").new({ plugins = prefs.plugins, shell = shell })
host.openId = "weather"
host:toggle("github")
assert(host.openId == "weather", "empty GitHub must not interrupt the current panel")
assert(not plugin.panel.can_open(shell))
items[1] = { id = "81", repo = "owner/next", kind = "Issue", title = "Fix <layout> & spacing" }
assert(plugin.panel.can_open(shell))
assert(plugin.panel.placement == "bar" and plugin.panel.backdrop == false and plugin.panel.header == false)
local clicks = {}
function w:action(id) clicks[#clicks + 1] = id end
widget.on.left_click(w)
widget.on.right_click(w)
assert(table.concat(clicks, ",") == "toggle,refresh")
plugin.actions.toggle(shell)
assert(opened[1] == "github")

local view, row, texts, one, all, nav, status, hover = {}, {}, {}
function view:bind(_, render) self.render = render end
function view:scrollRows(n, opts, draw)
  assert(n == 1 and opts.nav.initialFocus == false and opts.nav.count == 2)
  assert(opts.rowBg == require("colors").surface and opts.rowInset > 0)
  nav = opts.nav
  draw(row, 1)
end
local emptyText
function view:card()
  return {
    icon = function() end,
    text = function(_, s) emptyText = s end,
  }
end
function view:split()
  return {
    left = { text = function(_, text) status = text; return { set = function(_, s) status = s end } end },
    right = { button = function(_, text, opts) assert(text == "Mark all read" and opts.enabled); all = opts.onClick end },
  }
end
function row:column() return self end
function row:spacer() end
function row:icon(name) assert(name == "git_issue") end
function row:text(s, opts) texts[#texts + 1] = { s, opts } end
function row:button(label, opts)
  assert(label == "" and opts.enabled and opts.variant == "ghost")
  assert(require("lib.bar_icons").resolve(opts.icon) == require("lib.bar_icons").check)
  one, hover = opts.onClick, opts.onHover
end
plugin.panel.open(view, shell)
view.render(view, { items = items })
assert(texts[1][1] == "Fix <layout> & spacing" and texts[2][1] == "owner/next  ·  Issue")
assert(texts[1][2].wrap and texts[1][2].maxLines == 2, "wrapping must use the host's plain-text path")
assert(status == "1 unread")
hover(true)
assert(status == "Mark as read")
hover(false)
assert(status == "1 unread")
one()
assert(marked == "81")
all()
assert(marked == "all")
marked = nil
nav.onActivate(2)
assert(marked == "all")
view.render(view, { items = {} })
assert(emptyText == "No unread notifications")

local Controls, Modal = require("lib.controls"), require("lib.modal")
local pane, activated = Controls.view({}, nil), nil
pane:scrollRows(2, {
  width = 400, height = 200, rowHeight = 56, nav = {
    initialFocus = false, onActivate = function(i) activated = i end,
  },
}, function() end)
assert(not pane._nav:onKey(Modal.KEY.RETURN) and not activated, "Enter on open must not change the inbox")
assert(pane._nav:onKey(Modal.KEY.DOWN) and pane._nav.index == 1)
assert(pane._nav:onKey(Modal.KEY.RETURN) and activated == 1)
pane:destroy()

print("GitHub notification tests passed")
