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
for _, name in ipairs({ "button", "text", "row", "column", "scroll", "input", "slider", "image", "split" }) do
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

os.execute("rm -rf " .. root)
print("plugin tests passed")
