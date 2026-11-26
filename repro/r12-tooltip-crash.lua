-- 12. Hover until the tooltip shows, then move the pointer off the tooltip: SIGSEGV.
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

local r = box(300, 32, { 0.3, 0.3, 0.3, 1 }, true)
r:setTooltip("tooltip text")
win:root():addChild(r)
win:open()
say("ready")
backend:addTimer(tonumber(os.getenv("REPRO_MS")) or 15000, function() backend:destroy() end)
backend:enterLoop()
os.exit(0, false) -- skip lua_close (issue 1)
