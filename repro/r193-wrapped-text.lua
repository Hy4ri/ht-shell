-- hyprtoolkit#193: wrapped Text drops later paragraphs.
-- Still reproduces 2026-12-11 on hyprtoolkit 9733214 + hyprgraphics 8bd938d
-- (hyprtoolkit-lua 9ecd1bc): the fox paragraph wraps fine, but
-- "THIS LINE SHOULD RENDER." below the blank line never draws, even though
-- the element is 220x240. Screenshot evidence: the marker line is absent.
local ht = hyprtoolkit
local backend = assert(ht.Backend.create())
backend:set_log_fn(function() end)
local output
for _, o in ipairs(backend:get_outputs()) do if not output then output = o end end
local win = ht.WindowBuilder.begin():type(ht.HT_WINDOW_LAYER)
  :app_class("ht-repro"):preferred_output(output):preferred_size(ht.vec2(400, 280))
  :layer(3):anchor(1 | 4):margin_top_left(ht.vec2(16, 40)):exclusive_zone(0):kb_interactive(0):commence()
local bg = ht.RectangleBuilder.begin()
  :color(function() return ht.color(0.1, 0.1, 0.16, 1) end)
  :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 400, 280)):commence()
local tb = ht.TextBuilder.begin()
  :text("The quick brown fox jumps over the lazy dog. The quick brown fox jumps over the lazy dog. The quick brown fox jumps over the lazy dog.\n\nTHIS LINE SHOULD RENDER.")
  :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, 12))
  :color(function() return ht.color(1, 1, 1, 1) end)
if tb.no_ellipsize then tb:no_ellipsize(true) end
local txt = tb:size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 220, 240)):commence()
if txt.set_position_mode then txt:set_position_mode(ht.HT_POSITION_ABSOLUTE) end
if txt.set_absolute_position then txt:set_absolute_position(ht.vec2(10, 10)) end
win:root():add_child(bg)
win:root():add_child(txt)
win:open()
print("ready") io.stdout:flush()
backend:add_timer(15000, function() backend:destroy() end)
backend:enter_loop()
os.exit(0, false)
