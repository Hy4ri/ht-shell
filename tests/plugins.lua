-- Run from the project root: lua tests/plugins.lua
-- No Wayland. Fixtures live under os.tmpname().

local Plugin = require("lib.plugin")
local Shell = require("lib.shell")

local function assertEq(actual, expected, msg)
  if actual ~= expected then
    error(("%s: expected %s, got %s"):format(
      msg or "assert", tostring(expected), tostring(actual)), 2)
  end
end

local function tmpdir()
  local path = os.tmpname()
  os.remove(path)
  assert(os.execute("mkdir -p " .. path) == 0 or os.execute("mkdir -p " .. path) == true,
    "mkdir " .. path)
  return path
end

local function writeFile(path, body)
  local dir = path:match("^(.*)/[^/]+$")
  if dir then os.execute("mkdir -p " .. dir) end
  local f = assert(io.open(path, "w"))
  f:write(body)
  f:close()
end

local function exists(path)
  local f = io.open(path, "r")
  if not f then return false end
  f:close()
  return true
end

-- 1. Load, start, precedence, api, require sandbox.
local root = tmpdir()
local user = root .. "/user"
local tree = root .. "/tree"
local ran = root .. "/enabled-start"
local ghost = root .. "/disabled-ran"

writeFile(user .. "/demo/init.lua", string.format([[
local M = { api = 1, from = "user" }
function M.start()
  local f = assert(io.open(%q, "w"))
  f:write("started")
  f:close()
end
function M.badRequire(name)
  return require(name)
end
function M.colorsFg()
  return require("colors").fg
end
M.start()
return M
]], ran))

writeFile(tree .. "/demo/init.lua", [[
return { api = 1, from = "tree" }
]])

writeFile(tree .. "/hidden/init.lua", string.format([[
local f = assert(io.open(%q, "w"))
f:write("nope")
f:close()
return { api = 1 }
]], ghost))

writeFile(tree .. "/oldapi/init.lua", [[
return { api = 2 }
]])

local loaded = Plugin.load({ plugins = { "nope" } }, {
  roots = { user, tree },
  ids = { "demo", "oldapi" },
})
assert(loaded.byId.demo, "enabled plugin did not load")
assertEq(loaded.byId.demo.from, "user", "user dir must beat in-tree")
assert(exists(ran), "enabled plugin did not run start")
assert(not exists(ghost), "disabled plugin was executed")
assert(loaded.byId.oldapi == nil, "api other than 1 must be rejected")
local bad, why = pcall(loaded.byId.demo.badRequire, "hyprtoolkit")
assert(not bad, "require('hyprtoolkit') must error")
assert(tostring(why):find("hyprtoolkit", 1, true), "hyprtoolkit error lost the module name")
bad, why = pcall(loaded.byId.demo.badRequire, "lib.audio")
assert(not bad, "require('lib.audio') must error")
assert(tostring(why):find("lib.audio", 1, true), "lib.audio error lost the module name")
assert(loaded.byId.demo.colorsFg() ~= nil, "require('colors') must work")

-- 2. Shell facades call stubbed services and hide init.
local audioCalls, brightCalls, hyprCalls = {}, {}, {}
package.loaded["lib.audio"] = {
  init = function() audioCalls.init = true end,
  get = function()
    audioCalls.get = true
    return { marker = "audio" }
  end,
  subscribe = function(fn)
    audioCalls.subscribe = fn
    return function() audioCalls.unsub = true end
  end,
  adjustVolume = function(target, delta)
    audioCalls.adjust = { target, delta }
    return true
  end,
}
package.loaded["lib.brightness"] = {
  init = function() brightCalls.init = true end,
  adjust = function(target, delta)
    brightCalls.adjust = { target, delta }
    return true
  end,
}
package.loaded["lib.hypr"] = {
  init = function() hyprCalls.init = true end,
  subscribe = function(fn)
    hyprCalls.subscribe = fn
    return function() end
  end,
}

local shell = Shell.open()
assert(shell.audio.init == nil, "shell.audio must not expose init")
assert(shell.brightness.init == nil, "shell.brightness must not expose init")
assertEq(shell.audio.get().marker, "audio", "shell.audio.get")
assert(audioCalls.get, "shell.audio.get did not call the stub")
local unsub = shell.audio.subscribe(function() end)
assert(type(audioCalls.subscribe) == "function", "shell.audio.subscribe")
unsub()
assert(audioCalls.unsub, "audio unsubscribe did not run")
assert(shell.audio.adjustVolume("@DEFAULT_AUDIO_SINK@", 5) == true, "adjustVolume")
assertEq(audioCalls.adjust[1], "@DEFAULT_AUDIO_SINK@", "adjustVolume target")
assertEq(audioCalls.adjust[2], 5, "adjustVolume delta")
assert(shell.brightness.adjust("eDP-1", -5) == true, "brightness.adjust")
assertEq(brightCalls.adjust[1], "eDP-1", "brightness target")
assertEq(brightCalls.adjust[2], -5, "brightness delta")
local seen
shell.hypr.subscribe(function() seen = true end)
assert(type(hyprCalls.subscribe) == "function", "shell.hypr.subscribe")
hyprCalls.subscribe(function() end)
assert(audioCalls.init == nil and brightCalls.init == nil and hyprCalls.init == nil,
  "facade must not call init")

-- 3. No layout-id helper in lib/plugin.lua. Load still keeps one module per id.
writeFile(tree .. "/dup/init.lua", [[
return { api = 1, label = "dup" }
]])
local dup = Plugin.load({}, { roots = { tree }, ids = { "dup", "dup" } })
assert(dup.byId.dup and dup.byId.dup.label == "dup", "duplicate id still loads one module")
local modules = 0
for _ in pairs(dup.byId) do modules = modules + 1 end
assertEq(modules, 1, "Plugin.load must return one module per id")
-- bar dedupe is not in lib/plugin.lua; order may list the id twice.
assert(#dup.order >= 1, "order should record the id")

-- 4. Panel toggle, view surface, close.
local opened = {}
local function plugin(id)
  return {
    id = id,
    panel = {
      open = function(view, sh)
        opened[#opened + 1] = { id = id, view = view, shell = sh }
      end,
    },
  }
end
local app = {
  plugins = { byId = { demo = plugin("demo"), a = plugin("a"), b = plugin("b") } },
  ctx = {},
  shell = {},
}
local panel = require("lib.panel").new(app)
panel:toggle("demo")
assertEq(panel.openId, "demo", "first toggle opens")
local view = opened[1].view
assert(view.ht == nil, "view passed to panel.open must not carry ht")
for _, name in ipairs({
  "text", "heading", "button", "check", "radio", "toggle", "choice",
  "slider", "progress", "select", "spin", "input", "image", "icon",
  "row", "column", "split", "scroll", "separator", "spacer",
  "swatch", "date", "color",
}) do
  assert(type(view[name]) == "function", "view:" .. name .. " missing")
end
view:text("hi")
view:button("go", { onClick = function() end })
view:row(4)
view:column(4)
view:scroll({})
view:input({ value = "x" })
view:slider({ value = 10, min = 0, max = 20, step = 5, onChange = function() end })
view:image("/tmp/x.png")
view:split(32, 4)
panel:toggle("demo")
assert(panel.openId == nil, "second toggle closes")
panel:toggle("a")
panel:toggle("b")
assertEq(panel.openId, "b", "toggle a then b leaves b open")
panel:close()
assert(panel.openId == nil, "backdrop/escape close clears openId")

-- 5. Seats.
writeFile(tree .. "/wall/init.lua", [[
return { api = 1, provides = { "wallpaper" } }
]])
writeFile(tree .. "/otherwall/init.lua", [[
return { api = 1, provides = { "wallpaper" } }
]])
writeFile(tree .. "/clockp/init.lua", [[
return { api = 1, provides = { "toast" } }
]])
local seatedPlugins = Plugin.load({}, {
  roots = { tree },
  ids = { "wall", "otherwall", "clockp" },
})
local seated, rejected = Plugin.seats(seatedPlugins, { wallpaper = "wall" })
assert(seated.wallpaper and seated.wallpaper.id == "wall", "wallpaper seat")
local rejectedOther = false
for _, id in ipairs(rejected) do
  if id == "otherwall" then rejectedOther = true end
end
assert(rejectedOther, "second wallpaper provider must be rejected")
local notSeated, _ = Plugin.seats(seatedPlugins, { wallpaper = "clockp" })
assert(notSeated.wallpaper == nil, "slot owner that does not provide the seat is not seated")

-- 6. Schema scopes. Do not write config.lua.
local clash = {
  api = 1,
  settings = {
    { key = "accent", scope = "plugin", type = "color" },
    { key = "accent", scope = "instance", type = "color" },
  },
}
local valid, whyClash = Plugin.validate("clash", clash)
assert(valid == nil, "same key in plugin and instance scope must be rejected")
assert(tostring(whyClash):find("both scopes", 1, true), "both-scopes reason")
writeFile(tree .. "/clash/init.lua", [[
return {
  api = 1,
  settings = {
    { key = "accent", scope = "plugin", type = "color" },
    { key = "accent", scope = "instance", type = "color" },
  },
}
]])
writeFile(tree .. "/schema/init.lua", [[
return {
  api = 1,
  settings = {
    { key = "theme", scope = "plugin", type = "name", default = "dark" },
    { key = "label", scope = "instance", type = "text", default = "" },
  },
}
]])
local schemaLoad = Plugin.load({}, { roots = { tree }, ids = { "clash", "schema" } })
assert(schemaLoad.byId.clash == nil, "Plugin.load must reject dual-scope key")
assert(schemaLoad.byId.schema, "schema plugin should load")
local schemas = Plugin.schemas(schemaLoad)
local foundPlugin, foundInstance = false, false
for _, entry in ipairs(schemas) do
  if entry.id == "schema" then
    for _, field in ipairs(entry.fields) do
      if field.key == "theme" and field.scope == "plugin" then foundPlugin = true end
      if field.key == "label" and field.scope == "instance" then foundInstance = true end
    end
  end
end
assert(foundPlugin and foundInstance, "Plugin.schemas must return plugin and instance fields")

-- 7. Plugin actions, no triggers module.
writeFile(tree .. "/acts/init.lua", [[
return {
  api = 1,
  actions = {
    toggle = function(shell, output)
      return { shell = shell, output = output }
    end,
  },
}
]])
local acts = Plugin.load({}, { roots = { tree }, ids = { "acts" } })
local result = acts.byId.acts.actions.toggle({ name = "shell" }, { name = "output" })
assertEq(result.shell.name, "shell", "actions.toggle shell")
assertEq(result.output.name, "output", "actions.toggle output")

-- 8. Panel controls paint through the toolkit and never hand an element back.
local function element()
  return setmetatable({}, { __index = function() return function() end end })
end
local calls = {}
local function builder(tag)
  local b = { tag = tag }
  return setmetatable(b, {
    __index = function(_, key)
      return function(_, ...)
        calls[#calls + 1] = { tag = tag, key = key, args = { ... } }
        if key == "commence" then return element() end
        return b
      end
    end,
  })
end
local toolkit = setmetatable({
  color = function() return {} end,
  dynamicSize = function() return {} end,
  fontSize = function() return {} end,
  vec2 = function(x, y) return { x = x, y = y } end,
  HT_SIZE_ABSOLUTE = 0, HT_SIZE_PERCENT = 1, HT_SIZE_AUTO = 2,
  HT_FONT_SMALL = 1, HT_FONT_H3 = 2,
  HT_POSITION_FLAG_VCENTER = 1, HT_POSITION_FLAG_CENTER = 2,
  HT_POSITION_FLAG_LEFT = 4, HT_POSITION_FLAG_RIGHT = 8,
  HT_POSITION_ABSOLUTE = 1,
  HT_CHECKBOX_STYLE_RADIO = 1,
  IMAGE_FIT_MODE_CONTAIN = 2,
  Animation = { Fast = 1 },
}, {
  __index = function(_, key)
    if key:find("Builder$") then
      return { begin = function() return builder(key) end }
    end
  end,
})
local Controls = require("lib.controls")
local parent = element()
local controls = Controls.view({ ht = toolkit }, parent)
assert(controls.ht == nil, "control view must not expose ht")
local function last(tag, key)
  for i = #calls, 1, -1 do
    if calls[i].tag == tag and calls[i].key == key then return calls[i] end
  end
end
local changed
local slider = controls:slider({
  value = 10, min = 0, max = 20, step = 5,
  onChange = function(n) changed = n end,
})
assertEq(slider.kind, "slider", "slider kind")
assertEq(slider.props.engine, "native", "slider uses SliderBuilder")
assert(slider.el == nil and slider.ht == nil, "slider must not carry an element")
local onChanged = last("SliderBuilder", "onChanged").args[1]
onChanged({ sliding = function() return true end }, 14)
assertEq(changed, 14, "slider onChange receives the number")
assert(controls:clear() == false, "bind must not rebuild a slider mid-drag")
onChanged({ sliding = function() return false end }, 16)
assertEq(changed, 16, "slider release still reports the number")
assert(controls:clear() == true, "clear proceeds after the drag")

local picked
controls:select({
  { label = "Speakers", value = "sp" },
  { label = "Headphones", value = "hp" },
}, { value = "hp", onChange = function(value, index, label)
  picked = { value, index, label }
end })
last("ComboboxBuilder", "onChanged").args[1]({}, 1)
assertEq(picked[1], "sp", "select onChange value")
assertEq(picked[2], 1, "select onChange index")
assertEq(picked[3], "Speakers", "select onChange label")

local choice
controls:choice({ "Left", "Right" }, {
  value = "Left",
  onChange = function(value) choice = value end,
})
local toggles = {}
for i = #calls, 1, -1 do
  if calls[i].tag == "CheckboxBuilder" and calls[i].key == "onToggled" then
    toggles[#toggles + 1] = calls[i].args[1]
  end
end
assert(#toggles >= 2, "choice paints a radio per item")
toggles[1]({}, true)
assertEq(choice, "Right", "choice reports the selected value")

local row = controls:row(4)
row:text("in row")
assertEq(row.kind, "row", "row is a nested view")
local split = controls:split(32, 4)
split.left:text("L")
split.right:button("R", { onClick = function() end })
assert(split.left.ht == nil and split.right.ht == nil, "split sides must not expose ht")
controls:progress({ value = 40 })
assert(last("ProgressBarBuilder", "value"), "progress paints")
controls:image("/tmp/x.png", { fit = "contain" })
controls:icon("volume_high")
controls:check("On", { value = true })
controls:toggle("Wi-Fi", { value = false })
controls:spin({ "a", "b" }, { value = "b" })
controls:heading("Title")
controls:separator()
controls:spacer(12)
controls:input({ value = "secret", password = true })
assert(last("TextboxBuilder", "password"), "password input")
local pickedDate
local when = controls:date({
  mode = "both",
  value = "2026-11-29 15:40",
  onChange = function(value) pickedDate = value end,
})
assertEq(when.kind, "date", "date kind")
assertEq(when.props.mode, "both", "date mode both")
assertEq(when.props.value, "2026-11-29 15:40", "date keeps date and time")
assert(when.ht == nil and when.el == nil, "date must not carry an element")
when:set("3:05 PM")
assertEq(when.props.value:match("%d%d:%d%d$"), "15:05", "PM parses to 24h")
local timeOnly = controls:date({ mode = "time", value = "09:05" })
assertEq(timeOnly.props.value, "09:05", "time only")
local dateOnly = controls:date({ date = true, time = false, value = "2026-01-02 09:05" })
assertEq(dateOnly.props.mode, "date", "date flag wins")
assertEq(dateOnly.props.value, "2026-01-02", "date only drops the clock")
local changedColor
local ink = controls:color({
  value = "rgb(204, 34, 34)",
  onChange = function(hex, rgb) changedColor = { hex, rgb.r, rgb.g, rgb.b } end,
})
assertEq(ink.props.value, "#CC2222", "color accepts rgb()")
assert(ink.el == nil, "color must not carry an element")
ink:set("#abc")
assertEq(ink.props.value, "#AABBCC", "short hex expands")
ink:set({ r = 1, g = 2, b = 3 })
assertEq(ink.props.value, "#010203", "color table")
assert(changedColor == nil, "set does not fire onChange")
local hexInput
for i = #controls._items, 1, -1 do
  local it = controls._items[i]
  if it.kind == "input" and it.props and it.props.onChange and not hexInput then
    hexInput = it
  end
end
hexInput.props.onChange("#112233")
assertEq(changedColor[1], "#112233", "hex field sets the color")
assertEq(changedColor[2], 17, "hex red")

os.execute("rm -rf " .. root)
print("plugin tests passed")
