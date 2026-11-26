-- 4. setMargin(m) on an AUTO-sized element: content box shrinks by 2m, AUTO size does not add 2m.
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

local row = ht.RowLayoutBuilder.begin():gap(10)
  :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1)):commence()
local function auto(margin)
  local r = ht.RectangleBuilder.begin():color(function() return ht.color(0.3, 0.3, 0.3, 1) end)
    :size(ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_PERCENT, 0, 1)):commence()
  r:setMargin(margin)
  local t = ht.TextBuilder.begin():text("margin " .. margin):commence()
  r:addChild(t)
  row:addChild(r)
  return r, t
end
local r0, t0 = auto(0)
local r8, t8 = auto(8)
win:root():addChild(row)
win:open()
backend:addTimer(500, function()
  say("margin 0: rect pos " .. v(r0:posFromParent()) .. " rect " .. v(r0:size()) .. "  text " .. v(t0:size()))
  say("margin 8: rect pos " .. v(r8:posFromParent()) .. " rect " .. v(r8:size()) .. "  text " .. v(t8:size()) .. "  text pos " .. v(t8:posFromParent()))
  say("expected (margin = inset): margin-8 rect slot = text + 16, text fits inside")
end)
backend:addTimer(800, function() backend:destroy() end)
backend:enterLoop()
os.exit(0, false) -- skip lua_close (issue 1)
