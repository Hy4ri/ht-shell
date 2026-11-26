-- 7. A mouse-receiving parent gets no events while the pointer is over a child that
--    receives mouse. Left child: plain. Right child: only setTooltip() (no setReceivesMouse).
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

local row = ht.RowLayoutBuilder.begin():size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1)):commence()
local function parent(name, tooltip)
  local p = box(200, 32, { 0.3, 0.3, 0.3, 1 }, true)
  p:setMouseEnter(function() say(name .. " parent: enter") end)
  p:setMouseLeave(function() say(name .. " parent: leave") end)
  p:setMouseButton(function(b, d) say(name .. " parent: button", b, d) end)
  local c = box(100, 20, { 0.6, 0, 0, 1 })
  c:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  c:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  if tooltip then c:setTooltip("child tooltip") end
  p:addChild(c)
  row:addChild(p)
end
parent("A(plain child)", false)    -- x 0..200, child 50..150
parent("B(tooltip child)", true)   -- x 200..400, child 250..350
win:root():addChild(row)
win:open()
backend:addTimer(tonumber(os.getenv("REPRO_MS")) or 8000, function() backend:destroy() end)
backend:enterLoop()
os.exit(0, false) -- skip lua_close (issue 1)
