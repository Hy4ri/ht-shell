local Layout = require("lib.lock_layout")
local Store = require("lib.desktop_layout")

local area = Layout.area({ w = 1200, h = 800, reserved = { top = 30, bottom = 20 } })
assert(area.w == 1200 and area.h == 800)
assert(not Layout.area({ w = 0, h = 640 }))
local defs = Layout.definitions({ input_width = 360, input_height = 50 })
assert(Layout.definitions({ clock_size = "invalid", input_width = -10 }).password.width == 320)
local function keyed(rects)
  local result = {}
  for _, r in ipairs(rects) do
    assert(not result[r.id])
    result[r.id] = r
  end
  return result
end

local defaults = Layout.rectangles({}, defs, area)
local initial = keyed(defaults)
assert(initial.clock and initial.date and not initial.battery)
assert(initial.password.w == 360 and initial.password.x == 420)
assert(initial.password.h == 50 + Layout.STATUS_HEIGHT)
assert(defaults[#defaults].id == "password")
assert(not keyed(Layout.rectangles({show_date = false}, defs, area)).date)

local saved = {
  { id = "unknown", x = 10, y = 10, w = 40, h = 40 },
  { id = "battery", x = 20, y = 25, w = 250, h = 75 },
  { id = "password", x = 859, y = 790, w = 900, h = 100 },
}
local edited = keyed(Layout.rectangles({}, defs, area, saved))
assert(not edited.unknown and not edited.clock and not edited.date)
assert(edited.battery.x == 20 and edited.battery.h == 75)
assert(edited.password.x == 840 and edited.password.y == 800 - edited.password.h)
assert(edited.password.w == initial.password.w and edited.password.h == initial.password.h)
assert(keyed(Layout.rectangles({}, defs, area, {})).password.x == initial.password.x)

local tiny = keyed(Layout.rectangles({}, defs, {w = 140, h = 40}, saved))
assert(tiny.password.x == 0 and tiny.password.y == 0)
assert(tiny.password.w == 140 and tiny.password.h == 40)
assert(Layout.inputHeight(defs.password, tiny.password) > 0)

local path = os.tmpname()
os.remove(path)
assert(Store.write(path, "A", saved))
assert(Store.write(path, "B", {}))
assert(keyed(Layout.rectangles({}, defs, area, assert(Store.read(path)).A)).battery.y == 25)
assert(Store.write(path, "A", nil))
local outputs = assert(Store.read(path))
assert(not outputs.A and outputs.B and #outputs.B == 0)
os.remove(path)
print("lock layout: ok")
