local Config = require("lib.config")
local Plugin = require("lib.plugin")
local plugin = assert(Plugin.loadFile("plugins/settings/init.lua", "plugins/settings"))
local configPath, prefsPath = os.tmpname(), os.tmpname()
os.remove(prefsPath)
local file = assert(io.open(configPath, "w"))
assert(file:write([[return {
  layout = {start = {{"clock", format = "%H:%M"}, "clock"}, center = {}, ["end"] = {}},
  desktop = {widgets = {{"clock", options = {format = "%H.%M"}}}},
  lock = {format_24h = true},
}]]))
assert(file:close())
local _, prefs = Config.load(configPath, prefsPath)
os.remove(configPath)
local buttons, inputs, texts, forms, reveals, insets, saved
local view = {}
function view:size() return 640, 460 end
function view:clear()
  if self == view then buttons, inputs, texts, forms, reveals, insets = {}, {}, {}, {}, {}, {} end
end
function view:text(text) texts[text] = true; return {set = function() end} end
function view:button(label, opts) buttons[label], insets[label] = opts, self.inset or 0 end
function view:input(opts) inputs[#inputs + 1] = opts end
function view:row() return self end
function view:column() return setmetatable({}, {__index = self}) end
function view:split() return {left = self, right = self} end
function view:form(opts)
  local form = {width = opts.width, count = 0}
  forms[#forms + 1] = form
  function form:row(rowOpts)
    self.count = self.count + 1
    local row = view:split()
    if rowOpts then row.left = setmetatable({inset = rowOpts.inset}, {__index = view}) end
    return row
  end
  function form:getOffset() return 1 end
  function form:finish() end
  function form:reveal(row) if row then reveals[#reveals + 1] = {form = self, row = row} end end
  return form
end
function view:scroll() return self end
function view:select() end
function view:separator() end
function view:spacer() end
function view:icon() end
function view:swatch() return {set = function() end} end

plugin.panel.open(view, {
  preferences = function() return prefs end,
  plugins = function() return {order = {"volume"}, byId = {volume = {actions = {toggle = true}}}} end,
  saveSettings = function(values) saved = values; return true end,
})
local function click(label)
  local opts = assert(buttons[label], label)
  assert(opts.enabled ~= false, label .. " disabled")
  opts.onClick()
end

assert(buttons["Bar & Widgets"] and not buttons.Shell and not buttons.Plugins)
assert(insets["Bar & Widgets"] == 0 and insets["Widget positions"] >= 16)
assert(not buttons["Bar & Widgets"].selected and buttons["Widget positions"].selected)
click("Clock (2)")
click("Edit widget")
assert(texts["Clock (2)"])
local field = assert(prefs.fieldById["widget.clock.2.options.format"])
local formatInput
for _, input in ipairs(inputs) do if input.value == "%I:%M %p" then formatInput = input; break end end
assert(formatInput).onChange("%H:%M:%S")
local function textbox(value)
  for _, input in ipairs(inputs) do if input.value == value then return input end end
  error("missing editable value: " .. value)
end
click("Other clocks")
textbox("%H.%M").onChange("%-I:%M:%S %p")
textbox("%-I:%M %p").onChange("%H:%M")
click("Power & Lock")
click("Lock screen")
textbox("%H:%M").onChange("%I:%M %p")
click("Search settings…")
assert(inputs[#inputs].placeholder == "Search by setting or page")
inputs[#inputs].onChange("wallpaper rotation")
click("Random rotation (seconds, 0 = off)")
assert(texts.Wallpaper and texts["Unsaved changes"])
local reveal = assert(reveals[#reveals])
assert(reveal.form == forms[#forms] and reveal.row == 4, "search must reveal the matching field")
assert(not saved, "navigation must not save the draft")
click("Save")
assert(saved[field.id] == "%H:%M:%S" and not saved["widget.clock.1.options.format"])
assert(saved["desktop.clock_format"] == "%-I:%M:%S %p")
assert(saved["lock.clock_format"] == "%I:%M %p")
assert(saved["control_center.clock_format"] == "%H:%M")
local nextConfig = prefs.build(saved)
assert(nextConfig.desktop.clock_format == saved["desktop.clock_format"])
assert(nextConfig.lock.clock_format == saved["lock.clock_format"])
assert(nextConfig.control_center.clock_format == saved["control_center.clock_format"])
assert(nextConfig.layout.start[1].format == "%H:%M" and nextConfig.layout.start[2].format == saved[field.id])
assert(not prefs.validate({[field.id] = "%Q"}))
local resetConfig = prefs.build({["desktop.clock_format"] = "", ["lock.clock_format"] = "", [field.id] = ""})
assert(resetConfig.desktop.clock_format == "" and resetConfig.lock.clock_format == nil)
assert(resetConfig.layout.start[2].format == nil)
click("Advanced")
click("Plugin inspector")
click("Inspect")
assert(texts.volume and texts.Actions)
click("All plugins")
assert(texts["Loaded plugins (1)"])
print("settings navigation UI: ok")
