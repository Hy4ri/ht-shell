-- Contract test through the Settings plugin's real controls and save callbacks.
local Settings = require("lib.settings")
local Schedule = require("lib.idle_schedule")
local plugin = assert(loadfile("plugins/settings/init.lua"))()
local model = Settings.model({ layout = {}, idle = {
  enabled = false, dim_percent = 20, triggers = Schedule.defaults(),
}}, {})
model.saved = {}
local buttons, inputs, texts = {}, {}, {}
local view = {}
local width, height, resize = 980, 660, nil
function view:size() return width, height end
function view:onResize(fn) resize = fn end
function view:clear() buttons, inputs, texts = {}, {}, {} end
function view:text(label)
  texts[#texts + 1] = label
  return {set = function(_, value) texts[#texts + 1] = value end}
end
function view:button(label, opts)
  buttons[label] = buttons[label] or {}
  buttons[label][#buttons[label] + 1] = opts
end
function view:input(opts) inputs[#inputs + 1] = opts end
function view:scroll() return self end
function view:row() return self end
function view:column() return self end
function view:split() return { left = self, right = self } end
function view:form(opts)
  return { width = opts.width - 12, row = function() return view:split() end, getOffset = function() return 1 end,
    finish = function() end, reveal = function() end }
end
function view:spacer() end
function view:separator() end

local writes = {}
plugin.panel.open(view, {
  preferences = function() return model end,
  saveSettings = function(values) writes[#writes + 1] = values; return true end,
})
local function click(label, i)
  local opts = assert((buttons[label] or {})[i or 1], label)
  assert(opts.enabled ~= false, label .. " disabled")
  opts.onClick()
end
local function hasText(part)
  for _, text in ipairs(texts) do if text:find(part, 1, true) then return true end end
end
click("Shell")
click("Idle actions")
assert(hasText("Triggers  3 / 10"))
click("On", 4) -- Apply the last row's Off without changing the master switch.
click("Save")
local saved = assert(Schedule.decode(writes[1]["idle.triggers"]))
assert(saved[3].action == "sleep" and not saved[3].enabled)

click("Add trigger")
click("Lock  ▾", 2)
assert(buttons["Run shell command"] and buttons["Shut down"])
click("Run shell command")
click("Save")
assert(#writes == 1 and hasText("single-line shell command"))
for _, opts in ipairs(inputs) do
  if opts.placeholder == "Command to run as your user" then opts.onChange("printf '%s' 'a:b'") end
end
click("Save")
assert(#writes == 2)
saved = assert(Schedule.decode(writes[2]["idle.triggers"]))
assert(saved[2].action == "command" and saved[2].command == "printf '%s' 'a:b'")

click("Shell command  ▾")
click("Shut down")
click("On") -- master default is still off
click("Save")
assert(#writes == 2 and buttons["Save schedule"] and hasText("Enable automatic shutdown?"))
click("Keep editing")
assert(#writes == 2)
click("Save")
click("Save schedule")
assert(#writes == 3 and writes[3]["idle.enabled"] == "true")

for _ = 1, 6 do click("Add trigger") end
assert(hasText("Triggers  10 / 10") and buttons["Add trigger"][1].enabled == false)
click("Remove", 1)
assert(hasText("Triggers  9 / 10") and buttons["Add trigger"][1].enabled)
width, height = 640, 460
assert(resize)(width, height)
assert(buttons["Add trigger"][1].enabled)
click("Lock  ▾")
assert(buttons["Run command"] and not buttons["Run shell command"])
assert(2 * buttons["Run command"][1].width + 8 <= 413)
click("Run command")
assert(buttons["Command  ▾"])
print("idle settings UI: ok")
