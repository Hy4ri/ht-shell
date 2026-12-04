local Controls = require("lib.controls")
local keys = require("lib.modal").KEY
local icons = require("lib.bar_icons")
local view = Controls.view({}, nil)
local clicked
local function press(symbol)
  return view:handleKey({ down = true, xkb_keysym = symbol })
end
local function render(label)
  local caption = view:text("Audio")
  local row = view:row()
  local output = row:button("", {
    icon = "svg:volume_high", actionLabel = label, actionId = "speaker",
    hint = caption, onClick = function() clicked = "speaker" end,
  })
  row:button("", {
    icon = "svg:mic", actionLabel = "Mute missing microphone", hint = caption, enabled = false,
    onClick = function() error("disabled button must not activate") end,
  })
  local mic = row:button("", {
    icon = "svg:mic", actionLabel = "Mute microphone", hint = caption,
    onClick = function() clicked = "mic" end,
  })
  return caption, output, mic
end

local caption, output, mic = render("Mute output")
output.props.onHover(true)
assert(caption.props.text == "Mute output")
output.props.onHover(false)
assert(caption.props.text == "Audio")
assert(not press(keys.RETURN))
assert(press(keys.TAB) and caption.props.text == "Mute output")
mic.props.onHover(true)
assert(caption.props.text == "Mute microphone")
mic.props.onHover(false)
assert(caption.props.text == "Mute output")
assert(press(keys.RETURN) and clicked == "speaker")
assert(press(keys.TAB) and caption.props.text == "Mute microphone", "Tab skips disabled controls")
assert(press(keys.SPACE) and clicked == "mic")
assert(press(keys.SHIFT_TAB) and caption.props.text == "Mute output")
assert(view:clear())
assert(not press(keys.RETURN), "cleared actions do not receive keyboard input")
caption = render("Unmute output")
assert(caption.props.text == "Unmute output", "focus persists across a reactive paint using stable action ID")
assert(not press(keys.SHIFT_TAB) and caption.props.text == "Audio")
view:destroy()
assert(not press(keys.TAB), "destroy removes all keyboard actions")

local subtree = Controls.view({}, nil)
local parentCaption = subtree:text("Toolbar")
local child = subtree:row()
child:button("", { actionLabel = "Refresh", hint = parentCaption, onClick = function() end })
assert(subtree:handleKey({ down = true, xkb_keysym = keys.TAB }))
assert(parentCaption.props.text == "Refresh")
assert(child:clear())
assert(parentCaption.props.text == "Toolbar", "a surviving caption loses stale hints on subtree clear")
for _, icon in ipairs({ "refresh", "arrow_up", "arrow_down", "chevron_left", "chevron_right" }) do
  assert(icons.resolve("svg:" .. icon) == icons[icon])
end
print("action icons: ok")
