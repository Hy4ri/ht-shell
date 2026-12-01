local Rotation = require("lib.wallpaper_rotation")
local Wallpaper = require("lib.wallpaper")
local util = require("lib.util")
local Config = require("lib.config")

local cfgFile, settingsFile = os.tmpname(), os.tmpname()
os.remove(settingsFile)
local f = assert(io.open(cfgFile, "w"))
f:write("return { wallpaper = { rotation_seconds = 12 } }")
f:close()
local config, model = Config.load(cfgFile, settingsFile)
os.remove(cfgFile)
assert(config.wallpaper.rotation_seconds == 12)
local key = "wallpaper.rotation_seconds"
for _, raw in ipairs({"-1", "1.5", "86401", "nan"}) do
  assert(not model.validate({[key] = raw}), raw)
end
for _, raw in ipairs({"0", "1", "86400"}) do
  assert(model.validate({[key] = raw}))
  assert(model.build({[key] = raw}).wallpaper.rotation_seconds == tonumber(raw))
end
assert(not Wallpaper.resolve({ enabled = false }, "one", nil, true))
assert(not Wallpaper.resolve({ outputs = { one = false } }, "one", nil, true))
assert(not Wallpaper.resolve({}, "one"))
assert(Wallpaper.resolve({}, "one", nil, true))

local ms, scans, files, applied = 0, 0, {}, {}
util.monoMs = function() return ms end
Wallpaper.scanPaths = function()
  scans = scans + 1
  return {table.unpack(files)}
end
local active
local backend = {add_timer = function(_, delay, fn)
  assert(not active, "overlapping timers")
  local timer = { delay = delay, fn = fn }
  function timer:cancel() assert(active == self); active = nil end
  active = timer
  return timer
end}
local function tick()
  local done = assert(active, "no timer to fire")
  active = nil
  ms = ms + done.delay
  done.fn()
end
local cfg = {dir = "one", rotation_seconds = 0}
local one = {spec = {}}
local app = {ctx = {backend = backend}, config = {wallpaper = cfg}, wallpapers = {one = one}}
local rotation = Rotation.new(app, function(path, opts)
  assert(opts.persist == false)
  applied[#applied + 1] = path
  if path == "missing" then return false end
  for _, wp in pairs(app.wallpapers) do wp.spec.path = path end
  return true
end)
rotation:sync()
assert(not active and scans == 0)
cfg.rotation_seconds = 1
rotation:sync()
local first = assert(active)
assert(first.delay == 1000)
rotation:sync()
assert(active == first)
tick()
assert(scans == 1 and #applied == 0)
files = {"a", "b"}
tick()
assert(scans == 1 and #applied == 0, "cache empty folders too")
ms = ms + 60000
tick()
local previous = assert(applied[#applied])
for _ = 1, 10 do
  tick()
  local last = applied[#applied]
  assert(last ~= previous)
  previous = last
end
assert(scans == 2)
local old = active
cfg.rotation_seconds = 2
rotation:sync()
assert(active ~= old and active.delay == 2000)
old.fn()
assert(#applied == 11, "cancelled timer must not apply a frame")
tick()
assert(scans == 2 and #applied == 12)

cfg.dir = "two"
files = {"missing"}
rotation:sync()
tick()
assert(scans == 3 and #applied == 13 and applied[13] == "missing")
tick()
assert(#applied == 13, "unreadable files should not retry until the next scan")

ms = ms + 60000
one.spec.path = "a"
app.wallpapers.two = {spec = {path = "b"}}
files = {"a", "b", "c"}
tick()
assert(applied[14] == "c" and one.spec.path == app.wallpapers.two.spec.path)
cfg.dir = "one"
files = {"c"}
rotation:sync()
tick()
assert(#applied == 14)
app.wallpapers = {}
rotation:sync()
assert(not active)
app.wallpapers = {one = one}
rotation:sync()
assert(active and active.delay == 2000)
cfg.enabled = false
rotation:sync()
assert(not active)

Wallpaper.fileReadable = function(path) return path ~= "missing" end
local added, rebuilt = 0, 0
local img, builder = {}, {}
for _, method in ipairs({"path", "fit_mode", "size"}) do
  builder[method] = function(self) return self end
end
builder.commence = function() return img end
img.rebuild = function() rebuilt = rebuilt + 1; return builder end
local wp = setmetatable({ctx = {ht = {
  dynamic_size = function() return {} end,
  ImageBuilder = {begin = function() return builder end},
}}, port = "one", spec = {}, bg = {add_child = function(_, child)
  assert(child == img)
  added = added + 1
end}}, Wallpaper)
assert(wp:set("a"))
assert(wp:set("a"))
assert(wp:set("b"))
assert(wp:set("b", "contain"))
assert(added == 1 and rebuilt == 2 and wp.img == img and wp.spec.fit == "contain")
print("wallpaper rotation: settings, timer, path cache, and image reuse passed")

-- The picker presents all entries in five-column rows, and a tile applies its
-- original file (not a truncated label or the row index).
local picker = assert(loadfile("plugins/wallpaper/init.lua"))().panel
local entries = {}
for i = 1, 43 do entries[i] = { path = "/walls/" .. i .. ".png", label = "Wall " .. i } end
local tiles, selected, closed, input, empty = {}, nil, false, nil, false
local view = {
  scrollRows = function(_, count, opts, paint)
    assert(count == 9 and opts.height > opts.rowHeight)
    local row = { button = function(_, label, props) tiles[#tiles + 1] = { label, props } end }
    paint(row, 1)
    assert(#tiles == 5)
    paint(row, count)
    assert(#tiles == 8)
  end,
  text = function(_, message) empty = message:find("No images", 1, true) ~= nil end,
  input = function(_, props) input = props end,
}
local accepts = false
local shell = {
  wallpaper = {
    list = function() return entries end,
    set = function(path) selected = path; return accepts end,
  },
  panel = { close = function() closed = true end },
}
picker.open(view, shell)
assert(tiles[8][1] == "Wall 43" and tiles[8][2].preview == entries[43].path)
tiles[8][2].onClick()
assert(selected == entries[43].path and not closed)
accepts = true
tiles[8][2].onClick()
assert(closed)
entries = {}
picker.open(view, shell)
assert(empty)
input.onSubmit("/other/wall.png")
assert(selected == "/other/wall.png")
print("wallpaper picker: five columns, tail entries, selection and empty state passed")

-- Scrolling past a row drops its queued request, and a late worker result is
-- cached without trying to attach to a button that has been unmounted.
local thumbs = require("lib.thumbnails").new({
  add_timer = function(_, _, fn)
    active = { fn = fn, cancel = function() active = nil end }
    return active
  end,
})
local function thumbTick()
  local timer = assert(active)
  active = nil
  timer.fn()
end
local spawned, realSpawn = nil, util.spawn
util.spawn = function(cmd) spawned = cmd end
local visible, attached = true, nil
local function attach(path) attached = path end
thumbs:request("/past.png", function() return false end, attach)
thumbs:request("/visible.png", function() return visible end, attach)
thumbTick()
assert(spawned:find("/visible.png", 1, true) and not spawned:find("/past.png", 1, true))
visible = false
local marker = assert(io.open(thumbs.marker, "w"))
marker:write("1\ndone\n")
marker:close()
thumbTick()
assert(not attached and not active)
thumbs:request("/visible.png", function() return true end, attach)
assert(attached and attached:match("/previews/%x+%.png$"))
thumbs:request("/later.png", function() return true end, attach)
thumbTick()
marker = thumbs.marker
thumbs:close()
assert(not active and not io.open(marker, "r"))
util.spawn = realSpawn
print("wallpaper thumbnails: stale requests, cache reuse and close cleanup passed")
