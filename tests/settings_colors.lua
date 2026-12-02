local Config = require("lib.config")
local Settings = require("lib.settings")
local Palette = require("lib.palette")
local Controls = require("lib.controls")
local colors = require("colors")
local plugin = assert(loadfile("plugins/settings/init.lua"))()
local configPath, prefsPath = os.tmpname(), os.tmpname()
os.remove(prefsPath)
local f = assert(io.open(configPath, "w"))
assert(f:write([[
local colors = require("colors")
return { bar = { background = colors.bg }, style = { fg = "#dddddd" } }
]]))
assert(f:close())

local cfg, model = Config.startup(configPath, prefsPath)
local group = assert(model.groups.Shell[2])
assert(group.title == "Colors")
for _, field in ipairs(Palette.fields) do
  assert(model.fieldById[field.id].base == colors[field.key])
end
assert(model.fieldById["colors.bg"] and model.fieldById["colors.bg"].title == "Shell background")
assert(not model.fieldById["colors.sec_bg"])
assert(not model.fieldById["colors.transparent"] and not model.fieldById["colors.annotation_red"])
assert(model.locate("colors.border").title == "Colors")
local defaults = colors.bg
assert(cfg.bar.background == defaults)

local buttons, inputs, swatches, texts = {}, {}, {}, {}
local function makeView()
  local view = {}
  function view:clear() end
  function view:separator() end
  function view:scroll() return makeView() end
  function view:text(label) texts[#texts + 1] = label end
  function view:button(label, opts) buttons[label] = opts end
  function view:input(opts) inputs[#inputs + 1] = opts end
  function view:swatch(value, opts)
    local swatch = Controls.view({}):swatch(value, opts)
    swatches[#swatches + 1] = swatch
    return swatch
  end
  function view:split() return { left = makeView(), right = makeView() } end
  function view:row() return makeView() end
  function view:column() return makeView() end
  function view:form(opts)
    return {
      width = opts.width,
      row = view.split,
      finish = function() end,
      getOffset = function() return 1 end,
    }
  end
  return view
end

local writes = 0
plugin.panel.open(makeView(), {
  preferences = function() return model end,
  saveSettings = function(values)
    local _, revision = Settings.read(prefsPath)
    assert(Settings.commit(model, values, revision))
    cfg, model = model.build(values)
    writes = writes + 1
    return true
  end,
})
buttons.Shell.onClick()
inputs, swatches = {}, {}
buttons.Colors.onClick()
assert(inputs[1].value == defaults)
assert(swatches[1].props.value == defaults:upper())
inputs[1].onChange("#12")
assert(swatches[1].props.value == defaults:upper())
buttons.Save.onClick()
assert(writes == 0 and texts[#texts]:find("Use #RRGGBB", 1, true))

-- The repaint returns a fresh form; use its latest input handles.
local first = #inputs - #group.fields + 1
inputs[first].onChange("#233A52")
assert(swatches[first].props.value == "#233A52")
local border = assert(model.locate("colors.border")).row
inputs[first + border].onChange("#f8ebfa42")
assert(swatches[first + border].props.value == "#F8EBFA42")
buttons.Save.onClick()
assert(writes == 1 and model.colorsPending)
assert(texts[#texts] == "Saved. Restart ht-shell to apply colors.")
assert(cfg.bar.background == defaults and colors.bg == defaults)
assert(Settings.read(prefsPath)["colors.bg"] == "#233A52")

cfg, model = Config.startup(configPath, prefsPath)
assert(cfg.bar.background == "#233a52" and colors.bg == "#233a52")
assert(colors.border == "#f8ebfa42" and not model.colorsPending)
assert(cfg.style.fg == "#dddddd")
assert(model.fieldById["colors.bg"].base == defaults)
buttons["Reset section"].onClick()
buttons.Save.onClick()
assert(writes == 2 and model.colorsPending)
assert(Settings.read(prefsPath)["colors.bg"] == nil)
assert(colors.bg == "#233a52")

cfg, model = Config.startup(configPath, prefsPath)
assert(cfg.bar.background == defaults and colors.bg == defaults and not model.colorsPending)
os.remove(configPath)
os.remove(prefsPath)
