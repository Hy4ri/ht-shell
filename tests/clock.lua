local Plugin = require("lib.plugin")
local colors = require("colors")

local path = "plugins/clock"
local clock = assert(Plugin.loadFile(path .. "/init.lua", path))
assert(Plugin.validate("clock", clock))
assert(clock.desktop and clock.desktop.setup, "calendar must preserve the desktop clock")
local widget = Plugin.widgetOf(clock)
local toggles, shown = 0
local w = {
  shell = { icons = { clock = "clock" } },
  opts = { format = "%H:%M", interval = 1000, alt_format = "%Y" },
  style = { fg = colors.fg },
  action = function(_, name)
    clock.actions[name]({ panel = { toggle = function(id) assert(id == "clock"); toggles = toggles + 1 end } })
  end,
  iconLabel = function() return { set = function(_, _, s) shown = s end } end,
  every = function(_, _, tick) tick() end,
}

local realDate = os.date
local now = os.time({ year = 2024, month = 12, day = 31, hour = 15, min = 42 })
os.date = function(format, ts) return realDate(format, ts or now) end
widget.setup(w)
widget.on.left_click(w)
widget.on.left_click(w)
assert(toggles == 2 and shown == "15:42", "clock clicks toggle the popup, not the format")

local function fakeView()
  local ui = {}
  function ui:row() return self end
  function ui:column() return self end
  function ui:separator() end
  function ui:relayout(width) self.width = width end
  function ui:redraw() self.labels, self.buttons = {}, {} end
  function ui:text(s, opts) self.labels[#self.labels + 1] = { s = s, opts = opts } end
  function ui:button(s, opts) self.buttons[s] = opts end
  function ui:has(s, color)
    for _, label in ipairs(self.labels) do
      if label.s == s and (not color or label.opts.color == color) then return label.opts or true end
    end
  end
  function ui:click(s) assert(self.buttons[s], s).onClick() end
  ui:redraw()
  return ui
end

local ui = fakeView()
clock.panel.open(ui)
assert(ui:has("December") and ui:has("2024"))
local monthWidth = ui.width
assert(ui:has("31", colors.fg).badge.border == colors.accent)
assert(ui:has("Mo") and ui:has("Su"))
ui:click("›")
assert(ui:has("January") and ui:has("2025"))
ui:click("‹")
assert(ui:has("December") and ui:has("2024"))
ui:click("3 Months")
assert((ui:has("Dec to Feb") and ui:has("2024 / 2025")) and ui.buttons.December and ui.buttons.January and ui.buttons.February)
ui:click("›")
assert((ui:has("Mar to May") and ui:has("2025")) and ui.buttons.March and ui.buttons.May)
ui:click("Today")
assert((ui:has("Dec to Feb") and ui:has("2024 / 2025")) and ui.buttons.December)
local threeWidth = ui.width
ui:click("Year")
assert(monthWidth < threeWidth and threeWidth < ui.width)
assert(ui:has("2024") and ui.buttons.January and ui.buttons.December)
ui:click("February")
assert(ui:has("February") and ui:has("2024") and ui:has("29", colors.fg) and not ui:has("30", colors.fg))
ui:click("Year")
ui:click("›")
ui:click("February")
assert(ui:has("February") and ui:has("2025") and ui:has("28", colors.fg) and not ui:has("29", colors.fg))

ui:click("Today")
local function firstWeekday()
  for _, label in ipairs(ui.labels) do
    if label.s == "Su" or label.s == "Mo" then return label.s end
  end
end
assert(firstWeekday() == "Mo")
assert(not ui.buttons.Sun, "week settings are tucked away until requested")
ui:click("Week")
ui:click("Sun")
assert(firstWeekday() == "Su")
ui:click("3 Months")
clock.panel.open(ui)
assert(ui.buttons["3 Months"].selected and firstWeekday() == "Su")
os.date = realDate
print("clock: ok")
