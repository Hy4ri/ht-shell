local Desktop = require("lib.desktop")
local Plugin = require("lib.plugin")
local Controls = require("lib.controls")
local Appearance = require("lib.desktop_appearance")
local colors = require("colors")

local fill, border, opacity = Appearance.resolve({ unframed = true })
assert(fill == colors.transparent and border == nil and opacity == 0)
fill, border, opacity = Appearance.resolve({})
assert(fill == colors.bg and border == colors.border and opacity == 100)
fill, border, opacity = Appearance.resolve({ unframed = true }, "surface", 50)
assert(fill == colors.surface .. "80" and border == nil and opacity == 50)
assert(Appearance.resolve({}, "surface", 0) == colors.transparent)

-- Appearance uses a denser catalog. Its pager must still reserve room for the
-- action hints, and changing views must drop the old keyboard actions.
do
  local Editor = require("lib.layout_editor")
  local keys = require("lib.modal").KEY
  local defs = { pinned = { id = "pinned", title = "Pinned" } }
  for i = 1, 12 do
    local id = "card" .. i
    defs[id] = { id = id, title = "Card " .. i }
  end
  local editor = setmetatable({
    owner = { definitions = defs, appearance = function() return nil, nil, 50 end,
      style = function() return "surface" end },
    monitor = { w = 960, h = 560 },
    area = { w = 960, h = 560 },
    canvas = { x = 250, y = 104, w = 600, h = 400 },
    graphics = { clear_children = function() end },
    ht = {},
    mouse = { x = 0, y = 0 },
    draft = { { id = "pinned", x = 0, y = 0, w = 100, h = 40 } },
    selected = "pinned",
    page = 1,
  }, Editor)
  local background, pageHint
  function editor:rect() return {} end
  function editor:icon() return true end
  function editor:drawCard() end
  function editor:label(_, text)
    if text == "" then
      return { set_text = function(_, value) pageHint = value end }
    end
    return {}
  end
  function editor:button(_, text, click)
    if text == "Background…" then background = click end
  end
  editor:paint()
  assert(background and #editor.pageActions == 1)
  editor:key({ down = true, xkb_keysym = keys.TAB })
  assert(editor.pageFocus == 1 and pageHint == "Next page")
  editor:key({ down = true, xkb_keysym = keys.RETURN })
  assert(editor.page == 2)
  background()
  assert(editor.editingStyle and #editor.pageActions == 0 and editor.pageFocus == nil)
end

local clock = assert(Plugin.validate("clock", require("plugins.clock.init")))
assert(clock.widget and clock.desktop)
assert(not Plugin.validate("invalid", { api = 1, desktop = true }))
assert(not Plugin.validate("invalid", { api = 1, desktop = { setup = function() end, width = 0 } }))
local desktopOnly = assert(Plugin.validate("other", { api = 1, desktop = { setup = function() end } }))
assert(not desktopOnly.widget)
local multi = assert(Plugin.validate("multi", {
  api = 1,
  desktop = { setup = function() end },
  desktops = { card = { title = "Card", setup = function() end,
    toggle = { key = "graph", title = "Graph", default = false },
  } },
}))
assert(not Plugin.validate("bad", { api = 1, desktops = { ["with.dot"] = { setup = function() end } } }))
assert(not Plugin.validate("bad", { api = 1, desktop = { setup = function() end, toggle = { key = "graph" } } }))
local variants = Desktop.resolve({ widgets = { "multi", "multi.card" } }, { byId = { multi = multi } })
assert(#variants == 2 and variants[2].id == "multi.card" and variants[2].toggle.key == "graph")

local warnings = {}
local cards = Desktop.resolve({ widgets = {
  { "clock", outputs = { "A" }, options = { format = "%H:%M" }, background = "accent_bg", opacity = 35 },
  { "other", position = "bottom-right" },
  "other", "disabled", { "clock", position = "fake" },
} }, { byId = { clock = clock, other = desktopOnly } }, function(msg) warnings[#warnings + 1] = msg end)
assert(#warnings == 3)
assert(#Desktop.plan(cards, "B") == 1)
local plan = Desktop.plan(cards, "A")
assert(#plan == 2 and plan[1].id == "clock" and plan[1].options.format == "%H:%M")
assert(plan[1].background == "accent_bg" and plan[1].opacity == 35)
assert(plan[2].pos.right == 16)
assert(plan[2].pos.bottom == plan[1].pos.bottom + plan[1].height + 10)
assert(#Desktop.resolve({}, { byId = { clock = clock } }) == 0)

local timers = {}
local backend = { add_timer = function(_, interval, fn)
  local t = { fire = fn, interval = interval, cancel = function(self) self.cancelled = true end }
  timers[#timers + 1] = t
  return t
end }
local view = Controls.view({ backend = backend })
local n = 0
view:every(1000, function() n = n + 1 end, true)
assert(n == 1 and #timers == 1)
timers[1].fire()
assert(n == 2 and #timers == 2)
view:destroy()
assert(timers[2].cancelled)
timers[2].fire()
assert(n == 2 and #timers == 2)
local liveView = Controls.view()
local update, unsubscribed, value
liveView:subscribe({ subscribe = function(fn)
  update = fn
  fn({ value = 10 })
  return function() unsubscribed = true end
end }, function(st) value = st.value end)
assert(value == 10)
liveView:destroy()
assert(unsubscribed)
update({ value = 20 })
assert(value == 10)

-- Exercise card/window ownership with the compositor signals represented as callbacks.
local function connection(disconnect)
  return { disconnect = disconnect or function() end }
end
local function fakeBuilder(make)
  return { begin = function()
    local props = {}
    local b = {}
    return setmetatable(b, { __index = function(_, key)
      if key == "commence" then return function() return make(props) end end
      return function(_, value) props[key] = value; return b end
    end })
  end }
end
local function element()
  return { add_child = function() end, set_margin = function() end }
end
local windows, rectangles, columns = {}, {}, {}
local ht = {
  HT_WINDOW_LAYER = 1, HT_SIZE_PERCENT = 1,
  vec2 = function(x, y) return { x = x, y = y } end,
  dynamic_size = function() end, color = function(...) return { ... } end,
  RectangleBuilder = fakeBuilder(function(props)
    rectangles[#rectangles + 1] = props
    return element()
  end),
  ColumnLayoutBuilder = fakeBuilder(function(props)
    columns[#columns + 1] = props
    return element()
  end),
  WindowBuilder = fakeBuilder(function(props)
    local win = { props = props, root = element, open = function(self) self.opened = true end,
      close = function(self) self.closes = (self.closes or 0) + 1 end,
      on_layer_closed = function(self, fn) self.layerClosed = fn; return connection() end }
    windows[#windows + 1] = win
    return win
  end),
}
local removed
local output = { port = function() return "A" end, on_removed = function(_, fn)
  removed = fn
  return connection(function() removed = nil end)
end }
local function setup(v)
  v:every(1000, function() end)
end
local function fail(v)
  setup(v)
  error("intentional setup failure")
end
local app = {
  ctx = { ht = ht, backend = backend },
  config = { desktop = { widgets = { "bad", { "good", background = "surface", opacity = 50 }, { "another", opacity = 0 } } } },
  plugins = { byId = {
    bad = { desktop = { setup = fail } },
    good = { desktop = { setup = setup, unframed = true } },
    another = { desktop = { setup = setup } },
  } },
}
local desktop = Desktop.new(app)
desktop.areas.A = { w = 1000, h = 600 }
local draft = desktop:rectangles("A", true)
assert(draft[2].background == nil and draft[2].opacity == nil)
assert(select(3, desktop:appearance(draft[2])) == 50)
desktop.saved.A = draft
assert(desktop:planOutput("A")[2].opacity == 50)
draft[2].opacity = 0
assert(desktop:planOutput("A")[2].opacity == 0)
desktop.saved.A = nil
desktop:attach(output)
desktop:attach(output)
assert(#rectangles == 2 and #columns == 3)
assert(rectangles[2].color()[4] == 128 / 255 and rectangles[2].border_thickness == 0)
assert(columns[2].color == nil and columns[3].color == nil)
assert(#windows == 3 and windows[2].opened and windows[3].opened)
assert(windows[1].closes == 1 and not windows[1].opened and timers[3].cancelled)
assert(windows[2].props.layer == 1 and windows[2].props.exclusive_zone == 0)
windows[2].layerClosed()
assert(windows[2].closes == 1 and timers[4].cancelled)
removed()
assert(not desktop.outputs.A and not removed)
assert(windows[2].closes == 1 and windows[3].closes == 1 and timers[5].cancelled)

-- The real media declaration uses the active player and its capabilities.
local mediaCard = require("plugins.media.init").desktop
local state, notify, invoked = { available = true }, nil, {}
local svc = {
  get = function() return state end,
  subscribe = function(cb)
    notify = cb
    cb(state)
    return function() notify = nil end
  end,
  playPause = function(bus) invoked[#invoked + 1] = bus end,
  previous = function() error("disabled Previous invoked") end,
  next = function() error("disabled Next invoked") end,
}
local mediaView = Controls.view()
mediaCard.setup(mediaView, { media = svc }, {}, { content_width = 220 })
assert(mediaView._items[1].props.text == "Nothing playing")
state.active = {
  bus = "test.media", identity = "Test", title = "Title", artist = "Artist",
  status = "Playing", can_control = true, can_play = true, can_pause = false,
}
notify(state)
local function button(label)
  for _, item in ipairs(mediaView._items) do
    if item.kind == "button" and item.props.label == label then return item.props end
  end
  error("button not found: " .. label)
end
assert(not button("Pause").enabled and not button("Pause").onClick)
assert(not button("Prev").onClick and not button("Next").onClick)
state.active.can_pause = true
notify(state)
local pause = assert(button("Pause").onClick)
pause()
assert(invoked[1] == "test.media")
state.active = { bus = "new.player" }
pause() -- A click held across a player change must not control the old player.
assert(#invoked == 1)
state.active = nil
notify(state)
assert(#mediaView._items == 1 and mediaView._items[1].props.text == "Nothing playing")
mediaView:destroy()
assert(not notify)

print("desktop: ok")
