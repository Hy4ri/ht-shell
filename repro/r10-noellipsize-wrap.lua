-- 10. noEllipsize(true) also enables wrapping: a too-long single-line label grows in height.
local ht = hyprtoolkit
local backend = assert(ht.Backend.create())
backend:setLogFn(function() end)
-- REPRO_OUTPUT picks the monitor (default: first). Bar: 32px, bottom edge, overlay layer.
local output
for _, o in ipairs(backend:getOutputs()) do
  if not output or o:port() == os.getenv("REPRO_OUTPUT") then output = o end
end
local win = assert(ht.WindowBuilder.begin():type(ht.HT_WINDOW_LAYER):appClass("ht-repro")
  :preferredOutput(output):preferredSize(ht.vec2(0, 32))
  :layer(3):anchor(2 | 4 | 8):exclusiveZone(0):kbInteractive(0):commence())
local function say(...) print(...) io.stdout:flush() end
local function v(p) return string.format("%gx%g", p.x, p.y) end
local function box(w, h, rgba, receives)
  local c = ht.color(table.unpack(rgba))
  local r = ht.RectangleBuilder.begin():color(function() return c end)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h)):commence()
  if receives then r:setReceivesMouse(true) end
  return r
end

local row = ht.RowLayoutBuilder.begin():gap(10):size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1)):commence()
local function label(noEllipsize)
  local holder = ht.NullBuilder.begin():size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_PERCENT, 120, 1)):commence()
  local t = ht.TextBuilder.begin():text("a label that is longer than 120px"):noEllipsize(noEllipsize):commence()
  holder:addChild(t)
  row:addChild(holder)
  return t
end
local a, b = label(false), label(true)
win:root():addChild(row)
win:open()
backend:addTimer(500, function()
  say("noEllipsize(false): text " .. v(a:size()))
  say("noEllipsize(true):  text " .. v(b:size()) .. "  (window is 32px tall)")
end)
backend:addTimer(800, function() backend:destroy() end)
backend:enterLoop()
os.exit(0, false) -- skip lua_close (issue 1)
