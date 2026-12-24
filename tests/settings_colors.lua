local Config = require("lib.config")
local Settings = require("lib.settings")
local Palette = require("lib.palette")
local Controls = require("lib.controls")
local Shell = require("lib.shell")
local util = require("lib.util")
local colors = require("colors")
local plugin = assert(require("lib.plugin").loadFile("plugins/settings/init.lua", "plugins/settings"))
local configPath, prefsPath = os.tmpname(), os.tmpname()
os.remove(prefsPath)
local f = assert(io.open(configPath, "w"))
assert(f:write([[
local colors = require("colors")
return { bar = { background = colors.bg }, style = { fg = "fg_secondary" } }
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
assert(model.fieldById["colors.fg_secondary"] and model.fieldById["colors.fg_muted"])
assert(model.fieldById["colors.on_accent"] and model.fieldById["colors.success"] and model.fieldById["colors.info"])
assert(not model.fieldById["colors.urgent_bg"] and not model.fieldById["colors.fullscreen_bg"])
assert(model.locate("colors.border").title == "Colors")
local defaults = colors.bg
local crimsonAccent = assert(loadfile("palettes/crimson.lua"))().accent
assert(cfg.bar.background == defaults)

local buttons, inputs, swatches, texts, selects = {}, {}, {}, {}, {}
local function makeView()
  local view = {}
  function view:clear()
    inputs, swatches, texts, selects = {}, {}, {}, {}
    for _, option in ipairs(Palette.variants) do buttons[option[2]] = nil end
  end
  function view:separator() end
  function view:scroll() return makeView() end
  function view:text(label) texts[#texts + 1] = label end
  function view:button(label, opts) buttons[label] = opts end
  function view:select(items, opts) selects[#selects + 1] = {items = items, opts = opts} end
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

local writes, recolors = 0, 0
local app = { config = cfg, preferences = model }
app.applySettings = function(nextConfig, nextModel, paletteChanged)
  assert(nextModel.plugins == model.plugins, "live changes must not reload plugins")
  if paletteChanged then recolors = recolors + 1 end
  app.config, app.preferences = nextConfig, nextModel
  cfg, model = nextConfig, nextModel
  writes = writes + 1
end
local shell = Shell.bind({}, app)
plugin.panel.open(makeView(), shell)
buttons.Appearance.onClick()
buttons["Reset section"] = nil
buttons.Colors.onClick()
assert(selects[1].opts.value == "default" and #inputs == 0)
assert(not buttons["Reset section"])
local choices = {}
for _, choice in ipairs(selects[1].items) do choices[choice.value] = choice end
assert(choices.crimson.label == "Crimson")
assert(selects[1].items[1].value == "default" and selects[1].items[2].value == "wallpaper")
assert(not choices.wallpaper.disabled and not buttons.Tonal)
-- Every bundled variant is parsed by the real loader and offered by Settings.
local stockIds = [[
catppuccin-frappe catppuccin-latte catppuccin-macchiato catppuccin-mocha
 dracula dracula-alucard
 everforest-dark-hard everforest-dark-medium everforest-dark-soft
 everforest-light-hard everforest-light-medium everforest-light-soft
 gruvbox-dark-hard gruvbox-dark gruvbox-dark-soft gruvbox-light-hard gruvbox-light gruvbox-light-soft
 kanagawa-dragon kanagawa-lotus kanagawa-wave nord one-dark one-light
 rose-pine rose-pine-dawn rose-pine-moon solarized-dark solarized-light
 tokyo-night-day tokyo-night-moon tokyo-night-night tokyo-night-storm
]]
local labels = {}
for id in stockIds:gmatch("%S+") do
  local choice = assert(choices[id], "Missing bundled palette: " .. id)
  assert(not choice.disabled and not labels[choice.label], "Unavailable or ambiguous palette: " .. id)
  labels[choice.label] = true
end
selects[1].opts.onChange("wallpaper")
assert(selects[1].opts.value == "wallpaper" and writes == 0)
assert(buttons.Tonal.selected and buttons.Muted and buttons.M3)
buttons.Muted.onClick()
assert(buttons.Muted.selected and not buttons.Tonal.selected and writes == 0)
selects[1].opts.onChange("crimson")
assert(not buttons.Muted and #inputs == 0 and colors.bg == defaults, "presets are uneditable and selection is staged")
buttons.Save.onClick()
assert(writes == 1 and recolors == 1 and cfg.bar.background == "#101010")
assert(colors.accent == crimsonAccent)
assert(Settings.read(prefsPath)[Palette.key] == "crimson")
assert(Settings.read(prefsPath)[Palette.variantKey] == "muted")

local customPath = Palette.customPath(prefsPath)
selects[1].opts.onChange("custom")
assert(inputs[1].value == colors.bg, "first Custom should copy the active preset")
assert(swatches[1].props.value == colors.bg:upper())
assert(io.open(customPath) == nil, "opening Custom must not create the file")
inputs[1].onChange("#12")
assert(swatches[1].props.value == colors.bg:upper())
buttons.Save.onClick()
assert(writes == 1 and texts[#texts]:find("Use #RRGGBB", 1, true))

inputs[1].onChange("#233A52")
assert(swatches[1].props.value == "#233A52")
local border = assert(model.locate("colors.border")).row
inputs[border].onChange("#f8ebfa42")
assert(swatches[border].props.value == "#F8EBFA42")
buttons.Save.onClick()
assert(writes == 2 and recolors == 2)
assert(texts[#texts] == "Saved and applied.")
assert(cfg.bar.background == "#233a52" and colors.bg == "#233a52" and colors.border == "#f8ebfa42")
assert(colors.accent == crimsonAccent, "Custom must retain all unedited roles from Crimson")
assert(require("lib.modal").THEME.bg == colors.bg, "loaded modal roles must update live")
assert(Settings.read(prefsPath)["colors.bg"] == nil, "colors belong in custom.lua, not preferences")
local function contents(path)
  local file = assert(io.open(path, "rb"))
  local data = assert(file:read("a"))
  file:close()
  return data
end
local savedCustom = contents(customPath)
selects[1].opts.onChange("default")
assert(#inputs == 0)
buttons.Save.onClick()
assert(writes == 3 and recolors == 3 and cfg.bar.background == defaults)
assert(contents(customPath) == savedCustom)
selects[1].opts.onChange("custom")
assert(inputs[1].value == "#233a52")
buttons.Save.onClick()
assert(writes == 4 and recolors == 4 and cfg.bar.background == "#233a52")
assert(contents(customPath) == savedCustom)
cfg, model = Config.startup(configPath, prefsPath)
assert(cfg.bar.background == "#233a52" and colors.border == "#f8ebfa42" and cfg.style.fg == "fg_secondary")
app.config, app.preferences = cfg, model
assert(shell.saveSettings({[Palette.key] = "default"}))
assert(colors.bg == defaults and require("lib.modal").THEME.bg == defaults)

-- New light and dark presets live-apply and survive a restart.
for _, preset in ipairs({{"tokyo-night-night", "#1a1b26"}, {"catppuccin-latte", "#eff1f5"}}) do
  local id, expectedBg = table.unpack(preset)
  assert(shell.saveSettings({[Palette.key] = id}))
  assert(colors.bg == expectedBg and cfg.bar.background == expectedBg)
  assert(Settings.read(prefsPath)[Palette.key] == id)
  local loaded = Config.startup(configPath, prefsPath)
  assert(loaded.bar.background == expectedBg)
end
assert(shell.saveSettings({[Palette.key] = "default"}))

-- Wallpaper selection persists; generated colors are live-only and survive unrelated saves.
assert(shell.saveSettings({[Palette.key] = "wallpaper"}))
assert(Settings.read(prefsPath)[Palette.key] == "wallpaper")
assert(model.palette.id == "wallpaper" and model.palette.warning)
local wallpaperTheme = util.merge(require("palettes.default"), { bg = "#301d25" })
assert(not model.validate({[Palette.variantKey] = "unknown"}))
local variant = model.palette.variant
local selected = Palette.selection(model.saved, prefsPath, {}, true, { colors = wallpaperTheme, variant = variant })
app.applySettings(model.buildLive(model.saved, selected))
assert(cfg.bar.background == wallpaperTheme.bg and not model.palette.warning)
assert(shell.saveSettings({[Palette.key] = "wallpaper", ["style.fg"] = "fg"}))
assert(colors.bg == wallpaperTheme.bg and model.palette.id == "wallpaper")
local _, restarted = Config.startup(configPath, prefsPath)
assert(restarted.palette.id == "wallpaper" and restarted.palette.active.bg == defaults)
assert(restarted.palette.variant == variant)
assert(shell.saveSettings({[Palette.key] = "default"}))
assert(colors.bg == defaults)

-- A data-only user palette can be added and removed without a code change.
local presetsDir = os.tmpname()
os.remove(presetsDir)
assert(os.execute("mkdir -- " .. util.shellQuote(presetsDir)))
local function write(path, data)
  local file = assert(io.open(path, "wb"))
  assert(file:write(data))
  assert(file:close())
end
local path = presetsDir .. "/a-user-palette.lua"
write(path, contents("palettes/crimson.lua"):gsub('"Crimson"', '"My palette"'))
write(presetsDir .. "/broken.lua", 'return { name = "Broken", bg = "#101010" }')
write(presetsDir .. "/unsafe.lua", 'os.exit(99); return {}')
local presets = Palette.catalog(presetsDir)
assert(presets["a-user-palette"].label == "My palette" and not presets.broken and not presets.unsafe)
assert(Palette.selection({[Palette.key] = "a-user-palette"}, nil, presets).colors.bg == "#101010")
assert(os.remove(path))
local disappeared = Palette.selection({[Palette.key] = "a-user-palette"}, nil, Palette.catalog(presetsDir))
assert(disappeared.id == "default" and disappeared.warning and disappeared.colors.bg == defaults)
assert(os.remove(presetsDir .. "/broken.lua"))
assert(os.remove(presetsDir .. "/unsafe.lua"))
assert(os.remove(presetsDir))

-- An old profile keeps its exact appearance, even on a switch to Default.
local migratedPath = os.tmpname()
os.remove(migratedPath)
local revision = assert(Settings.save(migratedPath, {
  ["colors.bg"] = "#102030", ["colors.accent"] = "#e23c3c",
}, false))
local _, migrated = Config.startup(configPath, migratedPath)
assert(colors.bg == "#102030" and colors.accent == "#e23c3c" and migrated.palette.id == "custom")
assert(Settings.commit(migrated, {[Palette.key] = "default"}, revision))
local _, migratedAgain = Config.startup(configPath, migratedPath)
assert(colors.bg == defaults and migratedAgain.palette.custom.bg == "#102030")
assert(migratedAgain.palette.custom.accent == "#e23c3c")
assert(os.remove(Palette.customPath(migratedPath)))
assert(os.remove(migratedPath .. ".palettes"))
assert(os.remove(migratedPath))

-- Widget & default styles must only accept color variable names, never hexes.
local badConfigPath = os.tmpname()
local bf = assert(io.open(badConfigPath, "w"))
assert(bf:write([[
return {
  style = { fg = "#ff00ff", bg = "unknown_var", hover = "accent_bg" },
  layout = {
    start = { { "battery", style = { fg = "#123456" } } },
    center = {},
    ["end"] = { { "clock", style = { bg = "#abcdef" } } },
  },
}
]]))
assert(bf:close())
local badCfg, badModel = Config.load(badConfigPath, prefsPath)
assert(badCfg.style.fg == "fg", "hex in config.style.fg must be rejected")
assert(badCfg.style.bg == "transparent", "unknown var in config.style.bg must be rejected")
assert(badCfg.style.hover == "accent_bg", "valid var in config.style.hover must be kept")
assert(badModel.fieldById["widget.battery.1.options.style.fg"].base == "", "hex in widget spec.style must be rejected")
assert(badModel.fieldById["widget.clock.1.options.style.bg"].base == "surface", "clock falls back to mod.style.bg")

-- Settings validation rejects hexes and unknown vars for both widget defaults and widgets.
local okHex1 = badModel.validate({ ["style.fg"] = "#ff0000" })
assert(not okHex1, "style.fg must reject hex")
local okHex2 = badModel.validate({ ["widget.clock.1.options.style.bg"] = "#123456" })
assert(not okHex2, "widget style.bg must reject hex")
local okUnknown = badModel.validate({ ["widget.clock.1.options.style.bg"] = "not_a_var" })
assert(not okUnknown, "widget style.bg must reject unknown var")
local okValid = badModel.validate({ ["widget.clock.1.options.style.bg"] = "accent" })
assert(okValid, "widget style.bg must accept valid color var")
local okInherit = badModel.validate({ ["widget.battery.1.options.style.fg"] = "" })
assert(okInherit, "widget style.fg without mod.style must allow inherit (blank)")

-- Plugin.widgetOf strips hexes from plugin mod.style.
local Plugin = require("lib.plugin")
local sanitizedMod = Plugin.widgetOf({ id = "fake", setup = function() end, style = { bg = "#112233", fg = "warning" } })
assert(sanitizedMod.style.bg == nil and sanitizedMod.style.fg == "warning")

-- Target.new rejects hexes and resolves color var names from colors.lua.
local Target = require("lib.target")
local fakeHt = { color = function(...) return { ... } end, dynamic_size = function() end, Animation = {} }
local function fakeBuilder()
  local b, el = {}, {}
  function b:color(fn) el.color = fn; return self end
  function b:commence() return el end
  for _, k in ipairs({ "size", "rounding", "gap" }) do b[k] = function() return b end end
  for _, k in ipairs({ "set_position_mode", "set_position_flag", "add_child", "clear_children", "animate_color",
                       "set_receives_mouse", "set_mouse_enter", "set_mouse_leave", "set_mouse_move",
                       "set_mouse_button", "set_mouse_axis" }) do el[k] = function() end end
  return b
end
fakeHt.RectangleBuilder = { begin = fakeBuilder }
fakeHt.RowLayoutBuilder = { begin = fakeBuilder }
fakeHt.NullBuilder = { begin = fakeBuilder }
local tBad = Target.new({ ht = fakeHt, style = { fg = "fg", bg = "transparent" }, events = {} }, {
  name = "tbad", padding = 0, style = { bg = "#ff0000", selected = "#00ff00" },
})
assert(tBad.style.bg == "transparent" and tBad.style.selected == nil)
local tGood = Target.new({ ht = fakeHt, style = { fg = "fg", bg = "transparent" }, events = {} }, {
  name = "tgood", padding = 0, style = { bg = "surface", selected = "accent_bg" },
})
assert(tGood.style.bg == "surface" and tGood.style.selected == "accent_bg")
assert(tGood.colors.selected ~= nil)

-- Settings UI: shows active color var with swatch, no hex inputs, and lets user pick another var.
local uiModel = badModel
local uiCfg = badCfg
local uiButtons, uiInputs, uiSwatches, uiSelects = {}, {}, {}, {}
local function makeUiView()
  local view = {}
  function view:clear() uiSelects = {} end
  function view:separator() end
  function view:scroll() return makeUiView() end
  function view:text() end
  function view:button(label, opts) uiButtons[label] = opts end
  function view:input(opts) uiInputs[#uiInputs + 1] = opts end
  function view:select(items, opts)
    uiSelects[#uiSelects + 1] = { items = items, opts = opts }
  end
  function view:swatch(value, opts)
    local sw = Controls.view({}):swatch(value, opts)
    uiSwatches[#uiSwatches + 1] = sw
    return sw
  end
  function view:split() return { left = makeUiView(), right = makeUiView() } end
  function view:row() return makeUiView() end
  function view:column() return makeUiView() end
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
-- Navigate to Bar & Widgets -> Widget settings -> Clock (has mod.style = { bg = "surface", fg = "fg" })
plugin.panel.open(makeUiView(), {
  preferences = function() return uiModel end,
  saveSettings = function(values)
    local _, revision = Settings.read(prefsPath)
    assert(Settings.commit(uiModel, values, revision))
    uiCfg, uiModel = uiModel.build(values)
    return true
  end,
})
uiButtons["Widget settings"].onClick()
local clockBtn = assert(uiButtons.Clock, "Clock widget button missing")
uiButtons, uiInputs, uiSwatches = {}, {}, {}
clockBtn.onClick()
local function picker(label)
  for _, select in ipairs(uiSelects) do
    for _, item in ipairs(select.items) do
      if item.label == label and item.value == select.opts.value then return select end
    end
  end
  error("Missing picker with selected label: " .. label)
end
local function choose(select, label)
  for _, item in ipairs(select.items) do
    if item.label == label then select.opts.onChange(item.value); return end
  end
  error("Missing color option: " .. label)
end
local background = picker("Raised controls")
picker("Primary text")
picker("Default · Selected background")
assert(not uiButtons.Accent, "color options must not be form buttons")
choose(background, "Accent")
picker("Accent")
uiButtons.Save.onClick()
assert(Settings.read(prefsPath)["widget.clock.1.options.style.bg"] == "accent")

uiButtons["Widget settings"].onClick()
uiButtons.Battery.onClick()
choose(picker("Default · Primary text"), "Warning text")
choose(picker("Warning text"), "Default · Primary text")
choose(picker("Default · Primary text"), "Warning text")
uiButtons.Save.onClick()
assert(Settings.read(prefsPath)["widget.battery.1.options.style.fg"] == "warning")

local defaultsBtn = assert(uiButtons["Widget defaults"], "Widget defaults button missing")
uiButtons, uiInputs, uiSwatches = {}, {}, {}
defaultsBtn.onClick()
assert(#uiInputs == 1, "Widget defaults should only have 1 text input (Padding), zero hex inputs")
picker("Primary text")
picker("Transparent")

-- Search and navigation share a draft: widget swatches preview the draft theme role,
-- but choosing a role still writes its stable variable name, never the hex color.
uiButtons.Appearance.onClick()
uiInputs = {}
uiButtons.Colors.onClick()
choose(picker("Default"), "Custom")
local surfaceRow
for i, field in ipairs(uiModel.groups.Shell[2].fields) do
  if field.id == "colors.surface" then surfaceRow = i - 1; break end
end
assert(uiInputs[assert(surfaceRow)]).onChange("#1a2b3c")
uiButtons["Bar & Widgets"].onClick()
uiButtons["Widget settings"].onClick()
uiButtons.Clock.onClick()
uiSwatches = {}
choose(picker("Accent"), "Raised controls")
assert(uiSwatches[2].props.value == "#1A2B3C", "widget swatch should use the draft palette")
assert(Settings.read(prefsPath)["colors.surface"] ~= "#1a2b3c", "preview must not write the palette")

-- Legacy hex style entries in saved settings must be dropped from preferences.saved
-- so they do not block saving new color_var choices (e.g. Workspaces -> Selected color = accent).
local legacyPrefsPath = os.tmpname()
os.remove(legacyPrefsPath)
assert(Settings.save(legacyPrefsPath, {
  ["style.bg"] = "#222222",
  ["widget.title.1.options.style.fg"] = "#ffffff",
  ["widget.workspaces.1.options.style.selected"] = "#990000",
}, false))
local legCfg, legModel = Config.load(badConfigPath, legacyPrefsPath)
assert(legModel.saved["style.bg"] == nil, "legacy hex style.bg must be dropped from saved")
assert(legModel.saved["widget.title.1.options.style.fg"] == nil, "legacy hex title fg must be dropped from saved")
assert(legModel.saved["widget.workspaces.1.options.style.selected"] == nil, "legacy hex workspaces selected must be dropped from saved")
local nextDraft = {}
for k, v in pairs(legModel.saved) do nextDraft[k] = v end
nextDraft["widget.workspaces.1.options.style.selected"] = "accent"
local _, legRev = Settings.read(legacyPrefsPath)
assert(Settings.commit(legModel, nextDraft, legRev), "saving workspaces selected=accent must succeed despite prior legacy hexes")
local savedAfter = Settings.read(legacyPrefsPath)
assert(savedAfter["widget.workspaces.1.options.style.selected"] == "accent")
assert(savedAfter["style.bg"] == nil and savedAfter["widget.title.1.options.style.fg"] == nil)
os.remove(legacyPrefsPath)

-- Widget.new must inherit bar.ctx.style.selected (e.g. "accent") instead of clobbering it with "accent_bg".
local Widget = require("lib.widget")
local fakeBar = {
  ctx = { ht = fakeHt, style = { fg = "fg", bg = "transparent", hover = "hover", active = "pressed", selected = "accent" }, events = {} },
  vertical = false,
  port = "eDP-1",
  relayout = function() end,
}
local wsWidget = Widget.new(fakeBar, { name = "workspaces", widget = "workspaces" }, { defaults = {}, setup = function() end })
assert(wsWidget.style.selected == "accent", "widget must inherit ctx.style.selected instead of hardcoding accent_bg")
local wsItem = wsWidget:item({ name = "1" })
assert(wsItem.style.selected == "accent", "workspace item must inherit widget selected color")
local wsOverride = Widget.new(fakeBar, { name = "workspaces", widget = "workspaces", style = { selected = "warning" } }, { defaults = {}, setup = function() end })
assert(wsOverride.style.selected == "warning", "per-widget style.selected must override ctx.style.selected")

-- Every stock palette in palettes/*.lua must load cleanly and meet WCAG contrast.
local function lum(hex)
  local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)")
  local function lin(v)
    v = tonumber(v, 16) / 255
    return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
end
local function contrast(a, b)
  local la, lb = lum(a) + 0.05, lum(b) + 0.05
  return math.max(la, lb) / math.min(la, lb)
end
local stockPresets = Palette.catalog("/nonexistent-user-palettes-dir")
local stockCount = 0
local function checkTheme(id, theme)
  assert(contrast(theme.fg, theme.bg) >= 4.5, id .. ": fg/bg contrast < 4.5")
  assert(contrast(theme.on_accent, theme.accent) >= 4.5, id .. ": on_accent/accent contrast < 4.5")
  assert(contrast(theme.on_accent, theme.danger) >= 4.5, id .. ": on_accent/danger contrast < 4.5")
  assert(contrast(theme.success, theme.bg) >= 4.5, id .. ": success/bg contrast < 4.5")
  assert(contrast(theme.info, theme.bg) >= 4.5, id .. ": info/bg contrast < 4.5")
end
checkTheme("default", require("palettes.default"))
for id, entry in pairs(stockPresets) do
  stockCount = stockCount + 1
  checkTheme(id, entry.colors)
end
assert(stockCount == 34, "expected 34 stock presets, got " .. tostring(stockCount))

os.remove(badConfigPath)
os.remove(configPath)
os.remove(prefsPath)
assert(os.remove(customPath))
assert(os.remove(prefsPath .. ".palettes"))
