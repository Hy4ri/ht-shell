-- Run with hyprtoolkit-lua inside a test compositor. Set HT_CONTROL_REPRO_LAYER=1
-- to exercise a layer surface instead of a resizable toplevel.
local ht = assert(hyprtoolkit)
local backend = assert(ht.Backend.create())
local layer = os.getenv("HT_CONTROL_REPRO_LAYER") == "1"
local builder = ht.WindowBuilder.begin():app_title("Toolkit Controls"):app_class("ht-control-repro")
if layer then
  builder:type(ht.HT_WINDOW_LAYER):preferred_size(ht.vec2(0, 0)):layer(3):anchor(15)
    :exclusive_zone(-1):kb_interactive(0)
else
  builder:type(ht.HT_WINDOW_TOPLEVEL):preferred_size(ht.vec2(640, 480)):resizable(true)
end
local win = assert(builder:commence())
local root = win:root()
local function abs(w, h)
  return ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h)
end
local function place(el, x, y)
  el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  el:set_absolute_position(ht.vec2(x, y))
  root:add_child(el)
  return el
end
local function label(text, x, y)
  return place(ht.TextBuilder.begin():text(text):size(abs(420, 24)):commence(), x, y)
end
local function select(items, id, x, y)
  return place(ht.ComboboxBuilder.begin():items(items):size(abs(220, 34))
    :on_changed(function(_, index)
      print("chosen", id, index)
      io.stdout:flush()
      if id == "short" then win:close() end
    end):commence(), x, y)
end

label("Checkbox, radio, and indeterminate progress", 60, 40)
place(ht.CheckboxBuilder.begin():toggled(true):size(abs(24, 24)):commence(), 60, 74)
place(ht.CheckboxBuilder.begin():style(ht.HT_CHECKBOX_STYLE_RADIO):toggled(true):size(abs(24, 24)):commence(), 96, 74)
place(ht.ProgressBarBuilder.begin():indeterminate(true):size(abs(190, 16)):commence(), 135, 78)
label("Click an item to close this fixture", 60, 116)
select({ "First", "Second", "Third" }, "short", 60, 145)

local options = {}
for i = 1, 60 do options[i] = string.format("Option %02d", i) end
local long = select(options, "long", 60, 320)
local resized = win:on_resized(function(size)
  local y = math.max(220, math.floor(size.y) - 60)
  long:set_absolute_position(ht.vec2(60, y))
  print("ready", math.floor(size.x), math.floor(size.y), y)
  io.stdout:flush()
end)
win:open()
backend:enter_loop()
resized:disconnect()
