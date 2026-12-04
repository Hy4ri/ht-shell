local Editor = require("lib.layout_editor")
local LockLayout = require("lib.lock_layout")
local LockScreen = require("lib.lockscreen")

local area = { w = 1000, h = 700 }
local out = { port = function() return "A" end }
local idle
local ctx = { ht = { HT_MODIFIER_SHIFT = 1, vec2 = function() end, dynamic_size = function() end },
  backend = { add_idle = function(_, fn) idle = fn end } }
local path = os.tmpname()
os.remove(path)
local lock = LockScreen.new({ctx = ctx, config = { lock = {} }, preferences = { path = path }})
local editor = Editor.new(lock, out, area, area)
lock.editor = editor
editor.paint = function() end
local original = editor.draft[#editor.draft]
editor.selected = "password"
editor:remove()
assert(editor:selection() == original and not editor.dirty)
editor:key({ down = true, xkb_keysym = 0xffff })
assert(editor:selection() == original and not editor.dirty)
editor:key({ down = true, xkb_keysym = 0xff53, modmask = 1 })
assert(editor:selection() == original and not editor.dirty)

local node = { bg = {set_absolute_position = function() end} }
editor.nodes = { password = node }
editor.detail = { set_text = function() end }
editor:adjust(#editor.draft, original, -32, 19, false)
local moved = editor:selection()
assert(moved.x == original.x - 32 and moved.y == original.y + 19)
assert(moved.w == original.w and moved.h == original.h)
editor:add(lock.definitions.weather)
local widget = editor:selection()
assert(widget.id == "weather")
local update = { size = function(self) return self end, commence = function() end }
node.bg.rebuild = function() return update end
editor.nodes.weather = node
editor:key({ down = true, xkb_keysym = 0xff53, modmask = 1 })
assert(editor:selection().w == widget.w + 8 and editor:selection().x == widget.x)
editor:remove()
assert(not editor.draft[4] and editor:selection().id == "password")
editor:finish(false)
idle()
assert(not lock.editor and not lock.saved.A)

editor = Editor.new(lock, out, area, area)
lock.editor = editor
editor.draft = {moved}
editor:finish(true)
idle()
assert(not lock.editor and lock.saved.A[1].x == moved.x)
assert(lock:rectangles("A", false, area)[1].y == moved.y)
assert(lock:rectangles("B", false, area)[1].id == "clock")
local reloaded = LockScreen.new(lock.app)
assert(reloaded:rectangles("A", false, area)[1].x == moved.x)

editor = Editor.new(lock, out, area, area)
lock.editor = editor
editor.paint = function() end
editor:resetConfig()
editor:finish(true)
idle()
assert(not lock.saved.A)

editor = Editor.new(lock, out, area, area)
lock.editor = editor
editor:finish(true)
lock:cancelEdit() -- A queued Save becomes stale if the session locks first.
idle()
assert(not lock.saved.A)
local keys = require("lib.modal").KEY
editor = Editor.new(lock, out, area, area)
editor.paint = function() end
editor.selected = editor.draft[#editor.draft].id
local paged = false
editor.pageActions = {{ delta = 1, click = function() paged = true end }}
editor:key({ down = true, xkb_keysym = keys.TAB })
assert(editor.pageFocus == 1, "Tab after the last widget focuses the next page")
editor:key({ down = true, xkb_keysym = keys.RETURN })
assert(paged, "Enter activates focused pagination")
editor:key({ down = true, xkb_keysym = keys.SHIFT_TAB })
assert(not editor.pageFocus and editor.selected == editor.draft[#editor.draft].id,
  "Shift+Tab returns from pagination to the last widget")

local unavailable = { notify = function() error("should not try to open across lock") end }
lock.app.isLocked = function() return true end
Editor.toggle(lock, nil, nil, unavailable, LockLayout.area)
idle()
assert(not lock.editor)
os.remove(path .. ".lock")
print("lock editor: ok")
