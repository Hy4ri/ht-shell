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
assert(shell.audio.onFeedback == nil, "shell.audio must not expose onFeedback")
assert(shell.brightness.init == nil, "shell.brightness must not expose init")
assert(shell.brightness.onFeedback == nil, "shell.brightness must not expose onFeedback")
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
        if key == "commence" then
          local el = element()
          if tag == "ComboboxBuilder" then
            function el:set_current(index)
              calls[#calls + 1] = { tag = tag, key = "set_current", args = { index } }
            end
          end
          return el
        end
        return b
      end
    end,
  })
end
local toolkit = setmetatable({
  color = function() return {} end,
  dynamic_size = function() return {} end,
  font_size = function() return {} end,
  vec2 = function(x, y) return { x = x, y = y } end,
  HT_SIZE_ABSOLUTE = 0, HT_SIZE_PERCENT = 1, HT_SIZE_AUTO = 2,
  HT_FONT_SMALL = 1, HT_FONT_H3 = 2,
  HT_POSITION_FLAG_VCENTER = 1, HT_POSITION_FLAG_CENTER = 2,
  HT_POSITION_FLAG_LEFT = 4, HT_POSITION_FLAG_RIGHT = 8,
  HT_POSITION_FLAG_TOP = 16,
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
local onChanged = last("SliderBuilder", "on_changed").args[1]
onChanged({ sliding = function() return true end }, 14)
assertEq(changed, 14, "slider onChange receives the number")
assert(controls:clear() == false, "bind must not rebuild a slider mid-drag")
onChanged({ sliding = function() return false end }, 16)
assertEq(changed, 16, "slider release still reports the number")
assert(controls:clear() == true, "clear proceeds after the drag")

-- Real Hyprtoolkit slider: onChanged does NOT fire on mouse-up, only sliding() flips false.
do
  local timers = {}
  local fakeBackend = {
    add_timer = function(_, _ms, fn)
      local t = { fn = fn, cancelled = false }
      function t:cancel() self.cancelled = true end
      timers[#timers + 1] = t
      return t
    end,
  }
  local dragView = Controls.view({ ht = toolkit, backend = fakeBackend }, element())
  local headTxt = dragView:text("Output (20%)")
  local dragSlider = dragView:slider({
    value = 20, min = 0, max = 100, step = 1,
    formatLabel = function(n) return string.format("Volume (%d%%)", n) end,
    onChange = function(n) headTxt:set(string.format("Output (%d%%)", n)) end,
  })
  local cb = last("SliderBuilder", "on_changed").args[1]
  local isSliding = true
  local sliderEl = { sliding = function() return isSliding end }
  cb(sliderEl, 45)
  assertEq(dragSlider.props.label, "Volume (45%)", "slider formatLabel updates live during drag")
  assertEq(headTxt.props.text, "Output (45%)", "text:set updates live during drag")
  local repainted = 0
  assertEq(dragView:clear(function() repainted = repainted + 1 end), false, "clear suppresses rebuild while sliding")
  assert(#timers >= 1, "drag watcher timer scheduled while sliding")
  -- Release mouse without firing onChanged again:
  isSliding = false
  local activeTimer = timers[#timers]
  activeTimer.fn()
  assertEq(repainted, 1, "deferred repaint runs once sliding() becomes false")
  assertEq(dragView:clear(), true, "clear succeeds after mouse-up without second onChanged")
end

do
  local owner = Controls.view({ ht = toolkit }, element())
  local picked, changedCount = nil, 0
  local select = owner:select({
    { label = "Speakers", value = "sp" },
    { label = "Headphones", value = "hp" },
    { label = "Disconnected", value = "off", disabled = true },
  }, { value = "hp", onChange = function(value, index, label)
    changedCount = changedCount + 1
    picked = { value, index, label }
    assert(owner:clear(), "select handler can clear its owning view")
  end })
  local onChanged = last("ComboboxBuilder", "on_changed").args[1]
  onChanged({}, 3)
  assertEq(select.props.value, "hp", "disabled select row preserves value")
  assertEq(select.props.index, 2, "disabled select row preserves index")
  assertEq(last("ComboboxBuilder", "set_current").args[1], 2, "disabled row restores native selection")
  assertEq(changedCount, 0, "disabled select row does not dispatch")
  onChanged({}, 1)
  assertEq(changedCount, 1, "valid select row dispatches exactly once")
  assertEq(picked[1], "sp", "select onChange value")
  assertEq(picked[2], 1, "select onChange index")
  assertEq(picked[3], "Speakers", "select onChange label")
end

local choice
controls:choice({ "Left", "Right" }, {
  value = "Left",
  onChange = function(value) choice = value end,
})
local toggles = {}
for i = #calls, 1, -1 do
  if calls[i].tag == "CheckboxBuilder" and calls[i].key == "on_toggled" then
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

do
  local Modal = require("lib.modal")
  local events = {}
  local modal = setmetatable({
    win = { open = function() events[#events + 1] = "open" end },
  }, Modal)
  local cancel = modal:focusOnOpen({ focus = function() error("removed input must not receive focus") end })
  cancel()
  modal:focusOnOpen({ focus = function(_, focused)
    assert(focused)
    events[#events + 1] = "focus"
  end })
  modal:focusOnOpen({ focus = function() error("later input must not steal focus") end })
  assertEq(#events, 0, "initial focus waits for the native window to open")
  modal:open()
  modal:open()
  assertEq(table.concat(events, ","), "open,focus", "open first, focus once")
  assert(not modal:focusOnOpen({}), "an already-open modal must not be refocused")
end

do
  local registered, cancelled = 0, 0
  local view = Controls.view({ ht = toolkit }, element(), {
    focusOnOpen = function(_, box)
      assert(type(box.focus) == "function")
      registered = registered + 1
      return function() cancelled = cancelled + 1 end
    end,
  })
  local search = view:column()
  view:input({ placeholder = "No autofocus" })
  search:input({ placeholder = "Search", autofocus = true })
  assertEq(registered, 1, "only the marked input is forwarded to the modal")
  view:column():clear()
  assertEq(cancelled, 0, "clearing results must not cancel sibling focus")
  view:clear()
  assertEq(cancelled, 1, "clearing the parent cancels pending focus in its descendants")
end

do
  local launcher = assert(loadfile("plugins/launcher/init.lua"))().panel
  local view = Controls.view({ ht = toolkit }, element())
  local query, launched, closed
  local app = { name = "Editor" }
  launcher.open(view, {
    launcher = {
      search = function(q)
        query = q
        return (q == "" or q == "edi") and { app } or {}
      end,
      cachedIcon = function() end,
      resolveIcon = function() end,
      launch = function(picked) launched = picked; return true end,
    },
    panel = { close = function() closed = true end },
  })
  local edited = last("TextboxBuilder", "on_text_edited")
  edited.args[1](nil, "e")
  assertEq(query, "e", "launcher searches on edit")
  assertEq(view._items[1].props.text, "No matching applications", "launcher shows an empty result")
  edited.args[1](nil, "edi")
  assertEq(last("TextboxBuilder", "on_text_edited"), edited, "launcher does not rebuild the input")
  view._items[1].props.onClick()
  assert(launched == app and closed, "filtered result launches the original entry")
end

do
  local y, renders, lookups, timers = 0, {}, {}, {}
  local scroll = element()
  function scroll:get_current_scroll() return { x = 0, y = y } end
  function scroll:set_scroll(pos) y = pos.y end
  local native = setmetatable({ ScrollAreaBuilder = { begin = function()
    local b = builder("ScrollAreaBuilder")
    function b:commence() return scroll end
    return b
  end } }, { __index = toolkit })
  local backend = { add_timer = function(_, _, callback)
    local timer = { callback = callback }
    function timer:cancel() self.cancelled = true end
    timers[#timers + 1] = timer
    return timer
  end }
  local view = Controls.view({ ht = native, backend = backend }, element())
  view:scrollRows(500, { width = 300, height = 100, rowHeight = 40, gap = 10 }, function(row, i)
    renders[#renders + 1] = i
    row:button("Item " .. i, {
      icon = "svg:apps", loadIcon = function() lookups[#lookups + 1] = i end,
    })
  end)
  assertEq(#renders, 3, "only viewport rows are allocated on open")
  assertEq(#lookups, 0, "artwork lookups do not block first paint")
  y = 5000
  local artworkTimer, scrollTimer = timers[1], timers[2]
  scrollTimer.callback()
  assertEq(#renders, 7, "a jump mounts only the new viewport")
  artworkTimer.callback()
  assertEq(#lookups, 1, "one lookup per tick")
  assertEq(lookups[1], 100, "evicted rows skip their queued artwork")
  view:clear()
  assert(timers[#timers].cancelled and timers[#timers - 1].cancelled, "clear cancels artwork and scroll timers")
end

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

-- 7. Control center plugin: widget icon, sidebar tabs, quick toggles, Power/Settings handoff.
do
  local ccLoaded = Plugin.load({ plugins = { "control_center" } }, {
    roots = { "plugins" },
    ids = { "control_center" },
  })
  local cc = assert(ccLoaded.byId.control_center, "control_center plugin did not load")
  assert(cc.widget and cc.panel and cc.actions and cc.actions.toggle, "control_center shape")

  local toggledPanel
  local btPowered, wifiEnabled, idleToggled, nlToggled, dndToggled, mutedSink, briSet, volSet
  local unsubCount = 0
  local openId = "control_center"

  local function stubSvc(state, extra)
    local svc = {
      get = function() return state end,
      subscribe = function()
        return function() unsubCount = unsubCount + 1 end
      end,
    }
    for k, v in pairs(extra or {}) do svc[k] = v end
    return svc
  end

  local mockShell = {
    icons = require("lib.bar_icons"),
    controlCenterTime = function() return "9:05 AM" end,
    panel = {
      toggle = function(id) toggledPanel = id; openId = id end,
      close = function() openId = nil end,
      openId = function() return openId end,
    },
    bluetooth = stubSvc({
      available = true, powered = true, discovering = false,
      connected = { { path = "/bt/1", name = "AirPods", connected = true, battery = 80 } },
      paired = { { path = "/bt/1", name = "AirPods", connected = true, battery = 80 } },
    }, {
      setPowered = function(v) btPowered = v end,
      setDiscovering = function() end,
      disconnect = function() end,
      connect = function() end,
    }),
    network = stubSvc({
      connected = true, wifi_enabled = true,
      primary = { type = "wifi", ssid = "HomeNet", signal = 84, ip4 = "192.168.1.10", iface = "wlan0" },
      access_points = { { ssid = "HomeNet", signal = 84 }, { ssid = "Guest", signal = 50 } },
    }, {
      setWifiEnabled = function(v) wifiEnabled = v end,
      setWatchAps = function() end,
      requestScan = function() end,
      connectWifi = function() end,
      disconnectDevice = function() end,
    }),
    notifications = stubSvc({
      available = true, dnd = false, unread = 2, count = 2,
      items = { { id = 1, app_name = "Mail", summary = "Hello" } },
    }, {
      toggleDnd = function() dndToggled = true end,
      markAllRead = function() end,
      clearAll = function() end,
      dismiss = function() end,
    }),
    brightness = stubSvc({
      available = true,
      primary = { name = "eDP-1", percent = 65 },
      displays = { { name = "eDP-1", percent = 65 } },
    }, {
      setPercent = function(_, n) briSet = n end,
      toggleDim = function() end,
      step = function() return 5 end,
      minPercent = function() return 1 end,
    }),
    audio = stubSvc({
      available = true,
      sink = { id = 1, name = "Speakers", percent = 50, muted = false },
      sinks = { { id = 1, name = "Speakers", is_default = true } },
      source = { id = 2, name = "Built-in Mic", percent = 70, muted = false },
      sources = { { id = 2, name = "Built-in Mic", is_default = true } },
    }, {
      setVolume = function(_, n) volSet = n end,
      toggleMute = function(target) mutedSink = target end,
      setDefault = function() end,
      maxVolume = function() return 150 end,
    }),
    idle = stubSvc({ enabled = false }, { toggle = function() idleToggled = true end }),
    nightlight = stubSvc({ enabled = false, temp = 3500 }, { toggle = function() nlToggled = true end }),
    battery = stubSvc({ available = true, laptop = { percent = 88, charging = false } }),
    power = { formatUptime = function() return "up 2h" end },
  }

  local ccView = Controls.view({}, nil)
  local bri = mockShell.brightness
  bri.controlDisplay = function() return bri.get().primary end
  bri.controlMinPercent = function() return bri.minPercent() end
  bri.applyPercent = function(n, port)
    assertEq(port, "DP-1", "quick brightness follows the panel output")
    briSet = n
  end
  cc.panel.open(ccView, mockShell)

  local function findButton(prefix)
    for _, it in ipairs(ccView._items) do
      if it.kind == "button" and it.props and type(it.props.label) == "string"
        and ((it.props.actionLabel or it.props.label):find(prefix, 1, true)) then
        return it
      end
    end
  end

  -- Sidebar items with live info + Power & Settings buttons exist
  assert(findButton("Main · "), "sidebar Main missing")
  assert(findButton("Bluetooth · AirPods"), "sidebar Bluetooth info missing")
  assert(findButton("Wi-Fi · HomeNet"), "sidebar Wi-Fi info missing")
  assert(findButton("Notifications · 2"), "sidebar Notifications info missing")
  assert(findButton("Brightness · 65%"), "sidebar Brightness info missing")
  assert(findButton("Volume · 50%"), "sidebar Volume info missing")
  assertEq(findButton("Power menu").props.icon, "svg:power", "sidebar uses a power icon")
  assertEq(findButton("Open Settings").props.icon, "svg:settings", "sidebar uses a settings icon")

  -- Main quick toggles fire service actions
  findButton("Keep Awake · Auto").props.onClick()
  assertEq(idleToggled, true, "Keep Awake toggle")
  findButton("Night Light · Off").props.onClick()
  assertEq(nlToggled, true, "Night Light toggle")
  findButton("Do Not Disturb · Off").props.onClick()
  assertEq(dndToggled, true, "DND toggle")
  findButton("Sound · On").props.onClick()
  assertEq(mutedSink, "@DEFAULT_AUDIO_SINK@", "Audio mute toggle")

  -- Switch through every sidebar menu
  findButton("Bluetooth · AirPods").props.onClick()
  assert(findButton("Bluetooth · On"), "Bluetooth tab rendered")
  findButton("Wi-Fi · HomeNet").props.onClick()
  assert(findButton("Guest  ·  50%"), "Wi-Fi tab rendered")
  findButton("Notifications · 2").props.onClick()
  assert(findButton("Mail: Hello"), "Notifications tab rendered")
  findButton("Brightness · 65%").props.onClick()
  assert(findButton("Dim 20%"), "Brightness tab rendered")
  findButton("Volume · 50%").props.onClick()
  assertEq(findButton("Mute output").props.icon, "svg:volume_high", "speaker mute icon")
  local muteMic = findButton("Mute microphone").props
  assertEq(muteMic.icon, "svg:mic", "mic mute icon")
  assertEq(muteMic.enabled, true, "mic icon enabled for the default source")
  muteMic.onClick()
  assertEq(mutedSink, "@DEFAULT_AUDIO_SOURCE@", "mic icon toggles the default source")

  -- Power & Settings buttons switch panels and clean up subscriptions
  findButton("Power").props.onClick()
  assertEq(toggledPanel, "power", "Power button opens power panel")
  assert(unsubCount >= 8, "subscriptions cleaned up on panel switch")

  -- Reopen and test Settings button
  openId = "control_center"
  cc.panel.open(ccView, mockShell)
  findButton("Settings").props.onClick()
  assertEq(toggledPanel, "settings", "Settings button opens settings panel")

  -- Brightness slider respects minPercent() == 0 in both control center and brightness panel
  mockShell.brightness.minPercent = function() return 0 end
  openId = "control_center"
  cc.panel.open(ccView, mockShell, "DP-1")
  local function findSlider(items, labelPrefix)
    for _, it in ipairs(items) do
      if it.kind == "slider" and it.props then
        if not labelPrefix or (type(it.props.label) == "string" and it.props.label:find(labelPrefix, 1, true)) then
          return it
        end
      end
    end
  end
  local quickBriSlider = findSlider(ccView._items, "Brightness")
  assert(quickBriSlider, "control center quick brightness slider exists")
  assertEq(quickBriSlider.props.min, 0, "control center quick brightness slider min is 0")
  local function stepBrightness(view)
    for i = #view._items, 1, -1 do
      local item = view._items[i]
      if item.kind == "button" and item.props.label == "+" then
        item.props.onClick()
        return
      end
    end
    error("brightness step button missing")
  end
  stepBrightness(ccView)
  assertEq(briSet, 70, "quick slider uses scoped brightness")
  findButton("Brightness · 65%").props.onClick()
  local tabBriSlider = findSlider(ccView._items)
  assert(tabBriSlider, "control center brightness tab slider exists")
  assertEq(tabBriSlider.props.min, 0, "control center brightness tab slider min is 0")

  local briMod = assert(loadfile("plugins/brightness/init.lua"))()
  local briView = Controls.view({}, nil)
  local briShell = {
    brightness = {
      get = mockShell.brightness.get,
      subscribe = function(fn) fn(mockShell.brightness.get()); return function() end end,
      controlDisplay = mockShell.brightness.controlDisplay,
      applyPercent = mockShell.brightness.applyPercent,
      controlMinPercent = mockShell.brightness.controlMinPercent,
      step = mockShell.brightness.step,
    },
  }
  briMod.panel.open(briView, briShell, "DP-1")
  local panelBriSlider = findSlider(briView._items)
  assert(panelBriSlider, "brightness panel slider exists")
  assertEq(panelBriSlider.props.min, 0, "brightness panel slider min is 0")
  briSet = nil
  stepBrightness(briView)
  assertEq(briSet, 70, "panel slider uses scoped brightness")
end

-- 10. Individual plugin panels render live service data (prayers, emoji, network, idle, media).
do
  local Controls = require("lib.controls")
  local function stubSvc(st, extra)
    local svc = {
      get = function() return st end,
      subscribe = function(fn)
        fn(st)
        return function() end
      end,
    }
    for k, v in pairs(extra or {}) do svc[k] = v end
    return svc
  end

  local function hasText(view, needle)
    for _, it in ipairs(view._items) do
      if it.kind == "text" and it.props and type(it.props.text) == "string"
        and it.props.text:find(needle, 1, true) then
        return true
      end
    end
    return false
  end

  local function findBtn(view, needle)
    for _, it in ipairs(view._items) do
      if it.kind == "button" and it.props and type(it.props.label) == "string"
        and it.props.label:find(needle, 1, true) then
        return it
      end
    end
  end

  local function findIcon(view, name)
    for _, item in ipairs(view._items) do
      if item.kind == "button" and item.props.label == "" and item.props.icon == "svg:" .. name then return item end
    end
  end

  -- Prayers panel reads state.prayers and formats times
  local prayersPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "prayers" } }).byId.prayers
  local pView = Controls.view({}, nil)
  prayersPlugin.panel.open(pView, {
    prayers = stubSvc({
      ready = true,
      city = "Salt",
      country = "Jordan",
      format_24h = true,
      date_readable = "30 Nov 2026",
      hijri = "20 Jumada 1448",
      next_prayer = { key = "Asr", name = "Asr", time = "14:45", remaining_sec = 2700 },
      prayers = {
        { key = "Fajr", name = "Fajr", time = "05:12", passed = true, is_next = false },
        { key = "Dhuhr", name = "Dhuhr", time = "11:48", passed = true, is_next = false },
        { key = "Asr", name = "Asr", time = "14:45", passed = false, is_next = true },
      },
    }, {
      formatClock = function(hhmm) return hhmm end,
      formatRemaining = function() return "45m" end,
    }),
  })
  assert(hasText(pView, "Salt, Jordan"), "prayers panel city/country")
  assert(hasText(pView, "Next: Asr in 45m"), "prayers panel next countdown")
  assert(hasText(pView, "Fajr") and hasText(pView, "05:12"), "prayers panel Fajr row")
  assert(hasText(pView, "Asr") and hasText(pView, "14:45"), "prayers panel Asr row")

  -- Emoji panel reads lib/emoji_data fields (e, n) and falls back to all() when recents empty
  local emojiPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "emoji" } }).byId.emoji
  local copied = nil
  local eView = Controls.view({}, nil)
  local sampleEmojis = {
    { e = "😀", n = "grinning face", c = 1, k = "smile" },
    { e = "😊", n = "smiling face with smiling eyes", c = 1, k = "smile" },
  }
  emojiPlugin.panel.open(eView, {
    panel = { close = function() end },
    emoji = {
      recents = function() return {} end,
      all = function() return sampleEmojis end,
      search = function(q) return q == "smile" and sampleEmojis or {} end,
      copy = function(entry) copied = entry end,
    },
  })
  local grinBtn = findBtn(eView, "😀")
  assert(grinBtn and grinBtn.props.label == "😀", "emoji panel renders glyph-only square tile")
  assert(not findBtn(eView, "grinning face"), "emoji panel omits text label")
  assert(not findBtn(eView, "?"), "emoji panel must not render ? fallback")
  grinBtn.props.onClick()
  assertEq(copied and copied.e, "😀", "emoji panel click copies entry")

  -- Network panel reads state.wifi_aps
  local netPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "network" } }).byId.network
  local netView = Controls.view({}, nil)
  local connectedSsid = nil
  netPlugin.panel.open(netView, {
    network = stubSvc({
      wifi_enabled = true,
      primary = { ssid = "HomeNet", iface = "wlan0", ip4 = "192.168.1.50" },
      wifi_aps = {
        { ssid = "HomeNet", strength = 85, active = true },
        { ssid = "Guest", strength = 45, active = false },
      },
    }, {
      connectWifi = function(ssid) connectedSsid = ssid end,
    }),
  })
  local guestBtn = findBtn(netView, "Guest  (45%)")
  assert(guestBtn, "network panel renders wifi_aps")
  guestBtn.props.onClick()
  assertEq(connectedSsid, "Guest", "network panel click connects wifi")

  -- Idle panel reads state.inhibited, state.remaining_sec, state.reason
  local idlePlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "idle" } }).byId.idle
  local iView = Controls.view({}, nil)
  idlePlugin.panel.open(iView, {
    idle = stubSvc({
      inhibited = true,
      remaining_sec = 900,
      reason = "Manual inhibitor",
    }, {
      formatRemaining = function() return "15m" end,
    }),
  })
  assert(hasText(iView, "Manual inhibitor"), "idle panel shows reason")
  assert(hasText(iView, "15m"), "idle panel shows remaining_sec")
  assert(findBtn(iView, "Allow idle"), "idle panel reflects inhibited state")

  -- Media panel reads state.active and selects player by bus
  local mediaPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "media" } }).byId.media
  local mView = Controls.view({}, nil)
  local selectedBus, pausedBus
  mediaPlugin.panel.open(mView, {
    media = stubSvc({
      active = {
        bus = "org.mpris.MediaPlayer2.spotify",
        identity = "Spotify",
        title = "Midnight City",
        artist = "M83",
        status = "Playing",
      },
      players = {
        { bus = "org.mpris.MediaPlayer2.spotify", identity = "Spotify" },
        { bus = "org.mpris.MediaPlayer2.vlc", identity = "VLC" },
      },
    }, {
      selectPlayer = function(bus) selectedBus = bus end,
      playPause = function(bus) pausedBus = bus end,
    }),
  })
  assert(hasText(mView, "Midnight City"), "media panel shows active track title")
  assert(hasText(mView, "M83"), "media panel shows active artist")
  local pause = assert(findIcon(mView, "pause"), "media panel shows Pause icon when playing")
  assertEq(pause.props.actionLabel, "Pause", "media icon retains an action label")
  pause.props.onClick()
  assertEq(pausedBus, "org.mpris.MediaPlayer2.spotify", "Pause reaches the active player")
  local vlcBtn = findBtn(mView, "VLC")
  assert(vlcBtn, "media panel lists players")
  vlcBtn.props.onClick()
  assertEq(selectedBus, "org.mpris.MediaPlayer2.vlc", "media panel selects player by bus")

  -- Hiding inline transport must not change clicks or panel controls.
  assertEq(mediaPlugin.widget.defaults.show_controls, false, "media bar buttons off by default")
  local activePlayer = {
    bus = "org.mpris.MediaPlayer2.vivaldi",
    identity = "Vivaldi",
    title = "Bohemian Rhapsody",
    artist = "Queen",
    status = "Playing",
  }
  local pauseCalls, toggled = 0, nil
  local media = stubSvc({ active = activePlayer, players = { activePlayer } }, {
    truncate = function(text) return text end,
    playPause = function() pauseCalls = pauseCalls + 1 end,
  })
  local items = {}
  local widget = {
    opts = { show_controls = false },
    shell = { media = media, icons = { pick = function(_, _, fallback) return fallback end } },
    subscribe = function(w, svc, render) render(w, svc.get()) end,
    clearItems = function() items = {} end,
    box = function() return { add_child = function() end } end,
    badge = function(_, _, text) return text end,
    iconOrText = require("lib.widget").iconOrText,
    icon = function(_, glyph) return glyph end,
    text = function(_, value) return value end,
    item = function(_, item) items[#items + 1] = item; return { el = item } end,
    setContent = function() end,
    action = function(_, name) toggled = name end,
  }
  mediaPlugin.widget.setup(widget)
  assertEq(#items, 1, "media bar only renders track info when controls are off")
  assertEq(items[1].name, "info", "track info remains in the bar widget")
  mediaPlugin.widget.on.left_click(widget, { item = items[1] })
  assertEq(toggled, "toggle", "media bar left-click opens the panel")
  mediaPlugin.widget.on.right_click(widget)
  assertEq(pauseCalls, 1, "media bar right-click still toggles playback")
  widget.opts.show_controls = true
  mediaPlugin.widget.setup(widget)
  assertEq(#items, 4, "media bar still supports explicitly enabling transport buttons")
  assertEq(items[2].content, "pause", "transport uses icons by default")
  widget.opts.show_icon = false
  mediaPlugin.widget.setup(widget)
  assertEq(items[1].content, "Prev", "previous becomes text")
  assertEq(items[2].content, "Pause", "pause becomes text")
  assertEq(items[3].content, "Next", "next becomes text")
  mediaPlugin.widget.on.left_click(widget, { item = items[2] })
  assertEq(pauseCalls, 2, "text transport remains clickable")

  local mNoCtrlView = Controls.view({}, nil)
  mediaPlugin.panel.open(mNoCtrlView, {
    preferences = function()
      return { saved = { ["widget.media.1.options.show_controls"] = "false" } }
    end,
    media = media,
  })
  assert(findIcon(mNoCtrlView, "prev"), "media panel retains Previous with bar controls off")
  local pause = findIcon(mNoCtrlView, "pause")
  assert(pause, "media panel retains Pause with bar controls off")
  pause.props.onClick()
  assertEq(pauseCalls, 3, "media panel Pause still toggles playback")
  assert(findIcon(mNoCtrlView, "next"), "media panel retains Next with bar controls off")

  -- Media panel empty state omits transport buttons
  local mEmptyView = Controls.view({}, nil)
  mediaPlugin.panel.open(mEmptyView, {
    media = stubSvc({
      active = nil,
      players = {},
    }),
  })
  assert(hasText(mEmptyView, "Nothing playing"), "media panel shows Nothing playing when empty")
  assert(not findIcon(mEmptyView, "prev"), "media panel hides Previous when nothing is playing")
  assert(not findIcon(mEmptyView, "play"), "media panel hides Play when nothing is playing")
  assert(not findIcon(mEmptyView, "pause"), "media panel hides Pause when nothing is playing")
  assert(not findIcon(mEmptyView, "next"), "media panel hides Next when nothing is playing")

  local clipPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "clipboard" } }).byId.clipboard
  local clipView = Controls.view({}, nil)
  local clips, copied = {}, nil
  clips[1] = {
    id = "1_aaa",
    kind = "text",
    mime = "text/plain;charset=utf-8",
    bytes = 42,
    preview = "Short line",
    text = "Full multi-line text\nSecond line <tag> & more",
  }
  clips[2] = {
    id = "2_bbb",
    kind = "image",
    mime = "image/png",
    bytes = 2048,
    width = 640,
    height = 480,
    preview = "PNG 640x480",
    path = "/tmp/clip-preview-2.png",
  }
  for i = 3, 100 do
    clips[i] = { id = i .. "_ccc", kind = "text", preview = "Clipboard entry " .. i, text = "Full entry " .. i }
  end
  clipPlugin.panel.open(clipView, { clipboard = stubSvc({ available = true, items = clips }, {
    copy = function(id) copied = id end,
    readText = function(item) return item.text or item.preview or "", false end,
    previewImagePath = function(item) return item.path end,
    formatBytes = function(n) return tostring(n) .. " B" end,
  }) })
  local mainRow = clipView._nodes[2]
  assertEq(mainRow._kind, "row", "clipboard uses a two-pane row")
  local previewPane = mainRow._nodes[3]
  assertEq(mainRow._nodes[1], 384, "history stays within the panel")
  assert(not findBtn(clipView, "Clipboard entry 100"), "offscreen rows are not built on open")
  assertEq(previewPane._kind, "column", "preview pane sits on the right")
  local textScroll = previewPane._nodes[2]
  assertEq(textScroll.kind, "scroll", "full text preview is scrollable")
  assertEq(textScroll._items[1].props.text, "Full multi-line text\nSecond line <tag> & more",
    "default preview shows full text of first item")

  -- Hovering an image entry switches the right pane to an image preview
  local imageBtn = findBtn(clipView, "PNG 640x480")
  imageBtn.props.onHover(true)
  local imgItem = nil
  for _, item in ipairs(previewPane._items) do
    if item.kind == "image" then imgItem = item end
  end
  assert(imgItem ~= nil, "hovering image item renders image preview")
  assertEq(imgItem.props.path, "/tmp/clip-preview-2.png", "image preview uses item image path")

  -- Leaving hover keeps the preview visible so users can move into the preview pane
  imageBtn.props.onHover(false)
  assertEq(previewPane._items[2].kind, "image", "leaving hover keeps current preview sticky")

  -- Keyboard navigation still reaches entries not built on open.
  local keys = require("lib.modal").KEY
  for _ = 1, 12 do assert(clipView:handleKey({ down = true, xkb_keysym = keys.PAGE_DOWN })) end
  assert(clipView:handleKey({ down = true, xkb_keysym = keys.RETURN }))
  assertEq(copied, "100_ccc", "oldest visible entry can be copied")
  assertEq(previewPane._nodes[2]._items[1].props.text, "Full entry 100",
    "selecting another text item updates full text preview")

  -- Notifications panel disables Mark read and Clear when there is nothing to act on
  local notifPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "notifications" } }).byId.notifications
  local markedRead, clearedAll, toggled = 0, 0, 0
  local nEmptyView = Controls.view({}, nil)
  notifPlugin.panel.open(nEmptyView, {
    notifications = stubSvc({
      dnd = false,
      unread = 0,
      count = 0,
      items = {},
      active_toasts = {},
    }, {
      toggleDnd = function() toggled = toggled + 1 end,
      markAllRead = function() markedRead = markedRead + 1 end,
      clearAll = function() clearedAll = clearedAll + 1 end,
    }),
  })
  local dndBtn = findIcon(nEmptyView, "bell")
  local markBtn = findIcon(nEmptyView, "mark_read")
  local clearBtn = findBtn(nEmptyView, "Clear")
  assert(dndBtn and dndBtn.props.enabled == true, "notifications panel keeps DND enabled when empty")
  assertEq(dndBtn.props.selected, false, "DND off is not selected")
  dndBtn.props.onClick()
  assertEq(toggled, 1, "bell invokes toggleDnd")
  local nDndView = Controls.view({}, nil)
  notifPlugin.panel.open(nDndView, { notifications = stubSvc({ dnd = true }) })
  assert(findIcon(nDndView, "bell_off").props.selected, "DND on is selected")
  assert(markBtn and markBtn.props.enabled == false and markBtn.props.onClick == nil,
    "notifications panel disables Mark read when empty and unread == 0")
  assert(clearBtn and clearBtn.props.enabled == false and clearBtn.props.onClick == nil and clearBtn.props.variant ~= "danger",
    "notifications panel disables Clear when empty")
  assert(hasText(nEmptyView, "No notifications"), "notifications panel shows empty state text")

  -- Notifications panel with read items enables Clear but keeps Mark read disabled
  local nReadView = Controls.view({}, nil)
  notifPlugin.panel.open(nReadView, {
    notifications = stubSvc({
      dnd = false,
      unread = 0,
      count = 1,
      items = { { id = 1, summary = "Read note", unread = false } },
    }, {
      markAllRead = function() markedRead = markedRead + 1 end,
      clearAll = function() clearedAll = clearedAll + 1 end,
    }),
  })
  local markReadBtn2 = findIcon(nReadView, "mark_read")
  local clearBtn2 = findBtn(nReadView, "Clear")
  assert(markReadBtn2 and markReadBtn2.props.enabled == false and markReadBtn2.props.onClick == nil,
    "notifications panel keeps Mark read disabled when all items are read")
  assert(clearBtn2 and clearBtn2.props.enabled == true and clearBtn2.props.variant == "danger",
    "notifications panel enables Clear when items exist")
  clearBtn2.props.onClick()
  assertEq(clearedAll, 1, "notifications Clear button invokes clearAll")

  -- Notifications panel with unread items enables both Mark read and Clear
  local nUnreadView = Controls.view({}, nil)
  notifPlugin.panel.open(nUnreadView, {
    notifications = stubSvc({
      dnd = false,
      unread = 1,
      count = 1,
      items = { { id = 2, summary = "Unread note", unread = true } },
    }, {
      markAllRead = function() markedRead = markedRead + 1 end,
      clearAll = function() clearedAll = clearedAll + 1 end,
    }),
  })
  local markReadBtn3 = findIcon(nUnreadView, "mark_read")
  local clearBtn3 = findBtn(nUnreadView, "Clear")
  assert(markReadBtn3 and markReadBtn3.props.enabled == true, "notifications panel enables Mark read when unread > 0")
  assert(clearBtn3 and clearBtn3.props.enabled == true, "notifications panel enables Clear when unread items exist")
  markReadBtn3.props.onClick()
  assertEq(markedRead, 1, "notifications Mark read button invokes markAllRead")

  -- Weather panel renders current metrics, hourly, and 5-day forecast
  local weatherPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "weather" } }).byId.weather
  local wView = Controls.view({}, nil)
  local forceRefresh
  local weatherState = {
    ready = true,
    location = "Salt",
    country = "Jordan",
    units = "metric",
    current = { key = "clear_day", temp_c = 19, feels_c = 18, humidity = 52,
      wind_kmh = 12, wind_dir = 270, pressure_hpa = 1016, label = "Clear sky" },
    hourly = { { time = "15:00", key = "partly_cloudy", temp_c = 20, label = "Partly cloudy", precip_prob = 20 } },
    daily = { { day = "Today", key = "clear_day", temp_max_c = 21, temp_min_c = 11,
      label = "Clear sky", precip_prob = 10, sunrise = "06:34", sunset = "16:48", uv_max = 4 } },
  }
  local weatherService = stubSvc(weatherState, {
    formatTemp = function(c) return tostring(c) .. "°C" end,
    formatTempShort = function(c) return tostring(c) .. "°" end,
    formatWind = function(w) return tostring(w) .. " km/h" end,
    windCompass = function() return "W" end,
    refresh = function(force) forceRefresh = force end,
  })
  weatherPlugin.panel.open(wView, { weather = weatherService })
  local header = wView._items[1]
  assertEq(header.kind, "split", "weather header is above the forecast")
  assert(hasText(header.left, "Salt, Jordan"), "weather panel location")
  local function conditionIcon(row)
    for _, item in ipairs(row._items) do
      if item.kind == "icon" then return item.props.name end
    end
  end
  assertEq(conditionIcon(header.left), "sun", "weather header shows current condition")
  local refresh = assert(findIcon(header.right, "refresh"), "weather refresh is an icon in the header")
  refresh.props.onClick()
  assertEq(forceRefresh, true, "weather header requests a forced refresh")
  assert(hasText(wView, "19°C") and hasText(wView, "Clear sky"), "weather panel hero current")
  assert(hasText(wView, "Feels 18°C"), "weather panel feels like")
  assert(hasText(wView, "Humidity") and hasText(wView, "52%"), "weather panel humidity tile")
  assert(hasText(wView, "Wind") and hasText(wView, "12 km/h W"), "weather panel wind tile")
  assert(hasText(wView, "Pressure") and hasText(wView, "1016 hPa"), "weather panel pressure tile")
  assert(hasText(wView, "06:34") and hasText(wView, "16:48") and hasText(wView, "UV 4"), "weather panel daylight strip")
  assert(hasText(wView, "Now") and hasText(wView, "20°") and hasText(wView, "20%"), "weather panel hourly strip")
  assert(hasText(wView, "Today") and hasText(wView, "21°") and hasText(wView, "11°"), "weather panel daily row")
  local function hasKind(node, target)
    if node.kind == target then return true end
    for _, item in ipairs(node._items or {}) do
      if hasKind(item, target) then return true end
    end
    return false
  end
  assert(hasKind(wView, "card"), "weather panel uses card containers")
  assert(hasKind(wView, "rangeBar"), "weather panel daily forecast uses range bars")
  assert(not findBtn(wView, "Use °F") and not findBtn(wView, "Use °C"), "weather units are managed in Settings")

  local weatherDesktop = Controls.view({}, nil, nil, 216)
  weatherPlugin.desktop.setup(weatherDesktop, { weather = weatherService }, nil, { content_width = 216, height = 190 })
  local forecastIcon
  for _, item in ipairs(weatherDesktop._items) do
    if item.kind == "icon" then forecastIcon = item.props.name end
  end
  assertEq(forecastIcon, "sun", "desktop forecast uses a condition icon")
  assert(hasText(weatherDesktop, "Today 21° / 11°"), "desktop forecast keeps day and temperatures")

  local loadingWeather = Controls.view({}, nil)
  weatherPlugin.panel.open(loadingWeather, {
    weather = stubSvc({ loading = true }, { refresh = weatherService.refresh }),
  })
  local loadingHeader = loadingWeather._items[1]
  assertEq(conditionIcon(loadingHeader.left), "cloud", "weather header has a fallback icon")
  assertEq(findIcon(loadingHeader.right, "refresh").props.enabled, false, "refresh is disabled while loading")

  -- Battery panel passes dev.state to formatState, shows time_to_full, and lists peripheral devices
  local batPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "battery" } }).byId.battery
  local bView = Controls.view({}, nil)
  local sawStateArg = nil
  batPlugin.panel.open(bView, {
    battery = stubSvc({
      primary = {
        id = "bat0", name = "Laptop Battery", percentage = 74, state = "charging",
        time_to_full = 2700, energy_rate = 18.5, health = 91,
      },
      all = {
        { id = "bat0", name = "Laptop Battery", percentage = 74, state = "charging" },
        { id = "mouse0", name = "MX Master", kind = "mouse", percentage = 60, state = "discharging" },
      },
    }, {
      formatState = function(s)
        sawStateArg = s
        return s == "charging" and "Charging" or (s == "discharging" and "Discharging" or "Unknown")
      end,
      formatDuration = function() return "45m" end,
    }),
  })
  assert(hasText(bView, "74%"), "battery panel renders dev.percentage")
  assert(hasText(bView, "Charging"), "battery panel renders dev.state")
  assert(hasText(bView, "45m until full"), "battery panel renders time_to_full")
  assert(hasText(bView, "18.5 W  ·  Health 91%"), "battery panel renders power/health")
  assert(hasText(bView, "MX Master (Discharging)"), "battery panel lists peripheral devices")
  assert(hasText(bView, "60%"), "battery panel renders peripheral percentage")

  -- Bluetooth panel renders paired and discovered devices and pairs discovered ones
  local btPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "bluetooth" } }).byId.bluetooth
  local btView = Controls.view({}, nil)
  local pairedPath = nil
  btPlugin.panel.open(btView, {
    bluetooth = stubSvc({
      powered = true,
      discovering = true,
      paired = { { path = "/dev/1", name = "AirPods", connected = true, battery = 85 } },
      discovered = { { path = "/dev/2", name = "Keychron K2", connected = false } },
      busy = {},
    }, {
      pair = function(path) pairedPath = path end,
    }),
  })
  assert(findBtn(btView, "AirPods  ·  Connected (85%)"), "bluetooth panel renders paired device")
  local pairBtn = findBtn(btView, "Keychron K2  ·  Pair")
  assert(pairBtn, "bluetooth panel renders discovered device")
  pairBtn.props.onClick()
  assertEq(pairedPath, "/dev/2", "bluetooth panel click pairs discovered device")

  -- Volume panel truncates long mic and device names with ellipsis
  local prevAudio = package.loaded["lib.audio"]
  package.loaded["lib.audio"] = nil
  local audioMod = require("lib.audio")
  package.loaded["lib.audio"] = prevAudio
  assertEq(audioMod.truncate("أبجد", 3), "أب…", "audio.truncate uses UTF-8 ellipsis")
  local volPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "volume" } }).byId.volume
  local vView = Controls.view({}, nil)
  local longSink = "400 Series Chipset Family HD Audio HDMI / DisplayPort 3 Output (Stereo)"
  local longMic = "HyperX 7.1 Audio Digital Stereo (IEC958)"
  volPlugin.panel.open(vView, {
    audio = stubSvc({
      available = true,
      sink = { id = 61, name = longSink, percent = 50, muted = false },
      sinks = { { id = 61, name = longSink } },
      source = { id = 60, name = longMic, percent = 100, muted = false },
    }, {
      truncate = audioMod.truncate,
      maxVolume = function() return 150 end,
    }),
  })
  assert(hasText(vView, audioMod.truncate("Mic: " .. longMic, 40)), "volume panel truncates long mic name with ellipsis")
  assert(not hasText(vView, "Mic: " .. longMic), "volume panel does not render unclipped long mic name")
  assert(hasText(vView, audioMod.truncate(longSink, 40)), "volume panel truncates long sink name")
  assert(findBtn(vView, audioMod.truncate(longSink, 40)), "volume panel truncates long sink button label")

  -- Panels shrink to fit rendered content height, clamp to maxHeight, and respect fixed_height
  local Modal = require("lib.modal")
  local function mockModal(opts)
    local m = setmetatable({
      cardW = opts.width or 420,
      cardH = (opts.height or 420) + 45,
      chrome = 45,
      padding = 14,
      gap = 8,
      maxHeight = opts.height or 420,
      minHeight = opts.min_height or 64,
      fixedHeight = opts.fixed_height == true,
      positioner = opts.positioner,
      closed = false,
    }, Modal)
    return m
  end

  -- Empty notifications panel shrinks well below its 520px max height, then expands when items arrive
  local notePlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "notifications" } }).byId.notifications
  local noteModal = mockModal({ width = notePlugin.panel.width, height = notePlugin.panel.height })
  local noteCb
  local noteSvc = {
    get = function() return { dnd = false, items = {} } end,
    subscribe = function(fn) noteCb = fn; fn({ dnd = false, items = {} }) end,
  }
  local noteView = Controls.view({}, nil, noteModal)
  notePlugin.panel.open(noteView, { notifications = noteSvc })
  local emptyH = noteModal.cardH
  assert(emptyH < 260, "empty notifications panel should shrink below 260px, got " .. tostring(emptyH))
  noteCb({ dnd = false, items = {
    { id = 1, summary = "One" }, { id = 2, summary = "Two" }, { id = 3, summary = "Three" },
  } })
  assert(noteModal.cardH > emptyH, "populated notifications panel should grow to fit items")
  assert(noteModal.cardH <= (notePlugin.panel.max_height or notePlugin.panel.height) + 45, "notifications panel must not exceed max height")

  -- Bluetooth scroll area shrinks when empty and caps at maxHeight when full
  local btModal = mockModal({ width = btPlugin.panel.width, height = btPlugin.panel.height })
  local btEmptyView = Controls.view({}, nil, btModal)
  btPlugin.panel.open(btEmptyView, { bluetooth = stubSvc({ powered = true, paired = {}, discovered = {} }) })
  assert(btModal.cardH < 240, "empty bluetooth panel should shrink below 240px, got " .. tostring(btModal.cardH))

  -- Idle panel shrinks to compact height
  local idleModal = mockModal({ width = idlePlugin.panel.width, height = idlePlugin.panel.height })
  local idleFitView = Controls.view({}, nil, idleModal)
  idlePlugin.panel.open(idleFitView, { idle = stubSvc({ inhibited = false }) })
  assert(idleModal.cardH < 220, "idle panel should shrink below 220px, got " .. tostring(idleModal.cardH))

  -- Fixed-height panels (settings, control_center) opt out of auto-shrinking
  local fixedPlugins = Plugin.load({}, { roots = { "plugins" }, ids = { "settings", "control_center" } }).byId
  assertEq(fixedPlugins.settings.panel.fixed_height, true, "settings panel keeps fixed_height")
  assertEq(fixedPlugins.control_center.panel.fixed_height, true, "control_center panel keeps fixed_height")
  local fixedModal = mockModal({ width = 820, height = 560, fixed_height = true })
  assertEq(fixedModal:setContentHeight(120), false, "fixed_height modal ignores setContentHeight")
  assertEq(fixedModal.cardH, 560 + 45, "fixed_height modal retains configured height")
end

-- 8. Bar visibility plugin: actions exist without a widget.
local barPlugin = Plugin.load({}, { roots = { "plugins" }, ids = { "bar" } }).byId.bar
assert(barPlugin, "bar plugin not loaded")
assert(type(barPlugin.actions.toggle) == "function", "bar toggle action missing")
assert(type(barPlugin.actions.hide) == "function", "bar hide action missing")
assert(type(barPlugin.actions.show) == "function", "bar show action missing")
assert(barPlugin.widget == nil, "bar plugin must not add a widget")

-- 9. Ignored plugins (including plugins/example) never load or show up, and
--    copying plugins/example without ignored = true yields a valid working plugin.
do
  local Config = require("lib.config")
  local WidgetSpec = require("lib.widget_spec")
  local Controls = require("lib.controls")

  -- Default config does not include "example".
  local cfgPath = root .. "/empty-config.lua"
  local prefsPath = root .. "/empty-settings.tsv"
  writeFile(cfgPath, "return {}")
  local defaultCfg = Config.load(cfgPath, prefsPath)
  for _, pid in ipairs(defaultCfg.plugins or {}) do
    assert(pid ~= "example", "default config.plugins must not list example")
  end

  -- Even if explicitly listed in ids/config.plugins, ignored = true skips loading.
  local ignoredLoad = Plugin.load({ plugins = { "example" } }, { roots = { "plugins" } })
  assert(ignoredLoad.byId.example == nil, "example plugin must be ignored by Plugin.load")
  assertEq(#ignoredLoad.order, 0, "ignored plugin must not appear in order")
  assertEq(ignoredLoad.ignored and ignoredLoad.ignored.example, true, "ignored table tracks example")

  -- WidgetSpec.load returns nil for ignored plugins both bound and unbound.
  WidgetSpec.bind(ignoredLoad)
  assert(WidgetSpec.load({ widget = "example", name = "example" }) == nil,
    "WidgetSpec.load must return nil for bound ignored plugin")
  WidgetSpec.bind(nil)
  assert(WidgetSpec.load({ widget = "example", name = "example" }) == nil,
    "WidgetSpec.load must return nil for unbound ignored plugin")

  -- Copying plugins/example/ to a new id with ignored removed works end-to-end.
  local function readAll(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
  end
  local copySrc = readAll("plugins/example/init.lua")
    :gsub('local PLUGIN_ID = "example"', 'local PLUGIN_ID = "my_demo"')
    :gsub("ignored = true,", "ignored = false,")
  writeFile(tree .. "/my_demo/state.lua", readAll("plugins/example/state.lua"))
  writeFile(tree .. "/my_demo/init.lua", copySrc)

  local demoLoaded = Plugin.load({}, { roots = { tree }, ids = { "my_demo" } })
  local demo = demoLoaded.byId.my_demo
  assert(demo, "copied example plugin with ignored = false must load")
  assertEq(demo.id, "my_demo", "copied plugin id")
  assert(type(demo.start) == "function", "copied plugin start")
  assert(type(demo.widget) == "table" and type(demo.widget.setup) == "function", "copied plugin widget")
  assert(type(demo.panel) == "table" and type(demo.panel.open) == "function", "copied plugin panel")

  -- Exercise start, actions, widget setup/handlers, and panel rendering.
  local toggled, notified, logged = nil, nil, nil
  local demoShell = {
    config = function(id, key)
      return Plugin.pluginValue(demo, key, { my_demo = { step = 3 } })
    end,
    log = function(fmt, ...) logged = string.format(fmt, ...) end,
    notify = function(summary, body) notified = { summary = summary, body = body } end,
    panel = {
      toggle = function(id, out) toggled = { id = id, output = out } end,
      close = function() toggled = "closed" end,
    },
    icons = require("lib.bar_icons"),
    hypr = {
      subscribe = function(fn)
        fn({ title = "Terminal" })
        return function() end
      end,
    },
  }
  demo.start(demoShell)
  assert(logged and logged:find("step=3", 1, true), "start hook ran with configured step")

  local lastLabel, lastTip, lastSelected
  local fakeWidget = {
    shell = demoShell,
    opts = { prefix = "Demo", show_ticks = false },
    style = { fg = require("colors").fg },
    iconLabel = function()
      return {
        set = function(_, icon, text, color)
          lastLabel = { icon = icon, text = text, color = color }
        end,
      }
    end,
    subscribe = function(_, svc, fn)
      svc.subscribe(function(st) fn(fakeWidget, st) end)
    end,
    every = function() end,
    setSelected = function(_, on) lastSelected = on end,
    tip = function(_, txt) lastTip = txt end,
    action = function(_, name)
      demo.actions[name](demoShell, "eDP-1")
    end,
  }
  demo.widget.setup(fakeWidget)
  assertEq(lastLabel.text, "Demo 0", "initial widget text")
  assertEq(lastSelected, false, "initial widget not selected")
  assert(lastTip and lastTip:find("Focused: Terminal", 1, true), "tooltip includes hypr title")

  demo.widget.on.right_click(fakeWidget)
  assertEq(lastLabel.text, "Demo 3", "right_click increments by step")
  demo.widget.on.scroll_up(fakeWidget, { steps = 2 })
  assertEq(lastLabel.text, "Demo 9", "scroll_up increments by step * steps")
  demo.widget.on.left_click(fakeWidget)
  assertEq(toggled and toggled.id, "my_demo", "left_click toggles panel")

  local demoView = Controls.view({}, nil)
  demo.panel.open(demoView, demoShell)
  local foundHeading, foundPlusBtn, foundToggle, foundInput
  for _, it in ipairs(demoView._items or {}) do
    if it.kind == "text" and it.props.text == "Count: 9" then foundHeading = true end
    if it.kind == "button" and it.props.label == "+3" then foundPlusBtn = it end
    if it.kind == "toggle" then foundToggle = it end
    if it.kind == "input" then foundInput = it end
  end
  assert(foundHeading, "panel displays live count heading")
  assert(foundPlusBtn and foundToggle and foundInput, "panel renders buttons, toggle, and input")

  foundPlusBtn.props.onClick()
  assertEq(lastLabel.text, "Demo 12", "panel button updates shared state and widget")
  foundInput.props.onSubmit("Custom note")
  assert(lastTip and lastTip:find("Note: Custom note", 1, true), "panel input updates tooltip note")

  demo.widget.on.middle_click(fakeWidget)
  assertEq(lastLabel.text, "Demo 0", "middle_click resets count")
  assert(notified and notified.summary == "Example plugin", "reset sends toast notification")
  demo.widget.destroy(fakeWidget)
end

-- 10. Toplevel window panels (Settings): independent of overlay panels and excluded from Panel placement.
do
  local Panel = require("lib.panel")
  local Settings = require("lib.settings")
  local loaded = Plugin.load({}, { roots = { "plugins" }, ids = { "settings", "volume" } })
  assertEq(loaded.byId.settings.panel.window, true, "settings declares panel.window = true")
  assertEq(loaded.byId.settings.panel.resizable, true, "settings declares resizable = true")

  local Config = require("lib.config")
  local baseCfg = Config.load(root .. "/empty-config.lua", root .. "/empty-settings.tsv")
  local prefs = Settings.model(baseCfg, {}, loaded)
  assert(prefs.fieldById["panels.volume"] ~= nil, "overlay panel appears in Panel placement")
  assert(prefs.fieldById["panels.settings"] == nil, "toplevel window panel omitted from Panel placement")

  local winOpened, ovOpened = 0, 0
  local testApp = {
    ctx = {},
    shell = {},
    plugins = {
      byId = {
        win_demo = {
          panel = {
            window = true,
            width = 800,
            height = 540,
            open = function() winOpened = winOpened + 1 end,
          },
        },
        ov_demo = {
          panel = {
            open = function() ovOpened = ovOpened + 1 end,
          },
        },
      },
    },
  }
  local pm = Panel.new(testApp)
  pm:toggle("win_demo")
  assertEq(pm:isOpen("win_demo"), true, "window panel opens")
  assertEq(pm.openId, nil, "window panel does not occupy overlay openId")
  assertEq(winOpened, 1, "window panel open called once")

  -- Opening an overlay panel leaves the window open.
  pm:toggle("ov_demo")
  assertEq(pm.openId, "ov_demo", "overlay panel opens alongside window")
  assertEq(pm:isOpen("win_demo"), true, "window panel stays open when overlay opens")
  assertEq(ovOpened, 1, "overlay panel open called once")

  -- Closing without id closes only the overlay panel.
  pm:close()
  assertEq(pm.openId, nil, "close() closes overlay panel")
  assertEq(pm:isOpen("win_demo"), true, "close() leaves window panel open")

  -- Opening a window closes any active overlay panel so it does not cover the window.
  pm:close("win_demo")
  assertEq(pm:isOpen("win_demo"), false, "close(id) closes window panel")
  pm:toggle("ov_demo")
  assertEq(pm.openId, "ov_demo", "overlay reopened")
  pm:toggle("win_demo")
  assertEq(pm.openId, nil, "opening window dismisses active overlay")
  assertEq(pm:isOpen("win_demo"), true, "window reopened")
  pm:closeAll()
  assertEq(pm:isOpen("win_demo"), false, "closeAll closes window panels")
end

-- Panel item arrow-key navigation and close-on-select.
do
  local Modal = require("lib.modal")
  local function press(view, keysym)
    return view:handleKey({ down = true, xkb_keysym = keysym })
  end

  -- Launcher: arrow navigation moves through results, Enter launches and closes.
  local launcher = assert(loadfile("plugins/launcher/init.lua"))().panel
  local view = Controls.view({}, nil)
  local launched, closed = nil, 0
  local apps = { { name = "Alpha" }, { name = "Beta" }, { name = "Gamma" } }
  launcher.open(view, {
    launcher = {
      search = function() return apps end,
      cachedIcon = function() end,
      resolveIcon = function() end,
      launch = function(app) launched = app; return true end,
    },
    panel = { close = function() closed = closed + 1 end },
  })
  assert(press(view, Modal.KEY.DOWN), "launcher DOWN moves to second item")
  assert(press(view, Modal.KEY.DOWN), "launcher DOWN moves to third item")
  assert(press(view, Modal.KEY.UP), "launcher UP moves back to second item")
  assert(press(view, Modal.KEY.RETURN), "launcher RETURN activates selected item")
  assert(launched == apps[2] and closed == 1, "launcher launches selected app and closes")

  -- Clipboard: arrows only navigate clips (never Clear), Enter copies and closes.
  local clipboard = assert(loadfile("plugins/clipboard/init.lua"))().panel
  local keyHandler, publish
  local clipView = Controls.view({}, nil, {
    onKey = function(_, fn)
      keyHandler = fn
      return function() keyHandler = nil end
    end,
  })
  local cleared, copied, clipClosed = false, nil, 0
  local state = {
    available = true,
    items = {
      { id = "c1", text = "First clip" },
      { id = "c2", text = "Second clip" },
    },
  }
  clipboard.open(clipView, {
    clipboard = {
      subscribe = function(fn) publish = fn; fn(state) end,
      clear = function() cleared = true end,
      copy = function(id) copied = id end,
    },
    panel = { close = function() clipClosed = clipClosed + 1 end },
  })
  local function clipKey(sym)
    return assert(keyHandler, "modal key listener survives clipboard repaint")({ down = true, xkb_keysym = sym })
  end
  local function shownText()
    local pane = clipView._nodes[2]._nodes[3]
    return pane._nodes[2]._items[1].props.text
  end
  assert(clipKey(Modal.KEY.DOWN), "clipboard DOWN selects second clip")
  assertEq(shownText(), "Second clip", "keyboard navigation updates preview without copying")
  assert(not copied and clipClosed == 0)
  publish(state)
  assertEq(shownText(), "First clip", "refreshed preview matches the reset keyboard selection")
  assert(clipKey(Modal.KEY.DOWN) and clipKey(Modal.KEY.RETURN))
  assert(not cleared and copied == "c2" and clipClosed == 1, "clipboard copies and closes without clearing")
  clipView:destroy()
  assert(not keyHandler, "destroy unregisters modal key handler")

  -- Wallpaper: 2D grid navigation (5 columns) moves across tiles, Enter applies and closes.
  local wallpaper = assert(loadfile("plugins/wallpaper/init.lua"))().panel
  local wpView = Controls.view({}, nil)
  local wpApplied, wpClosed = nil, 0
  local walls = {}
  for i = 1, 7 do walls[i] = { path = "/w/" .. i .. ".png", label = "W" .. i } end
  wallpaper.open(wpView, {
    wallpaper = {
      list = function() return walls end,
      set = function(p) wpApplied = p; return true end,
    },
    panel = { close = function() wpClosed = wpClosed + 1 end },
  })
  assert(press(wpView, Modal.KEY.RIGHT), "wallpaper RIGHT moves to col 2")
  assert(press(wpView, Modal.KEY.DOWN), "wallpaper DOWN moves down one row (+5 -> #7)")
  assert(press(wpView, Modal.KEY.LEFT), "wallpaper LEFT moves to #6")
  assert(press(wpView, Modal.KEY.RETURN), "wallpaper RETURN applies selected tile")
  assert(wpApplied == "/w/6.png" and wpClosed == 1, "wallpaper applies #6 and closes")

  -- Emoji: 2D grid arrow navigation + Enter copies and closes.
  local emoji = assert(loadfile("plugins/emoji/init.lua"))().panel
  local emojiView = Controls.view({}, nil)
  local emojiCopied, emojiClosed = nil, 0
  local emojis = {}
  for i = 1, 10 do emojis[i] = { e = tostring(i), n = "emoji " .. i } end
  emoji.open(emojiView, {
    emoji = {
      recents = function() return emojis end,
      copy = function(e) emojiCopied = e end,
    },
    panel = { close = function() emojiClosed = emojiClosed + 1 end },
  })
  assert(press(emojiView, Modal.KEY.RIGHT), "emoji RIGHT moves to col 2")
  assert(press(emojiView, Modal.KEY.DOWN), "emoji DOWN moves down one row (+8 -> #10)")
  assert(press(emojiView, Modal.KEY.LEFT), "emoji LEFT moves to #9")
  assert(press(emojiView, Modal.KEY.KP_ENTER), "emoji KP_ENTER copies selected item")
  assert(emojiCopied == emojis[9] and emojiClosed == 1, "emoji copies #9 and closes")

  -- Power: one icon-only row, horizontal navigation, and confirmation.
  local power = assert(loadfile("plugins/power/init.lua"))().panel
  local catalog = require("lib.power")
  local powerView = Controls.view({}, nil)
  local executed, powerClosed = nil, 0
  local powerShell = {
    power = {
      isAvailable = function(id) return id ~= "hibernate" end,
      getAction = catalog.getAction,
      needsConfirm = catalog.needsConfirm,
      execute = function(id) executed = id end,
    },
    panel = { close = function() powerClosed = powerClosed + 1 end },
    lock = function() executed = "lock" end,
  }
  power.open(powerView, powerShell)
  local row = powerView._nodes[1]
  assert(power.header == false and row.kind == "row" and #powerView._nodes == 1)
  local icons = require("lib.bar_icons")
  local names = { "lock", "moon", "logout", "reboot", "power" }
  assertEq(#row._items, #names, "unavailable power actions are omitted")
  for i, name in ipairs(names) do
    assertEq(row._items[i].props.label, "", "power buttons have no visible label")
    assertEq(row._items[i].props.variant, "default", "all power buttons use the neutral background")
    assertEq(icons.resolve(row._items[i].props.icon), icons[name], "power action resolves to a vector icon")
  end
  assert(not press(powerView, Modal.KEY.DOWN), "vertical arrows do not navigate the power row")
  assert(press(powerView, Modal.KEY.RIGHT), "power RIGHT selects Sleep")
  assert(press(powerView, Modal.KEY.RETURN), "power RETURN executes Sleep")
  assert(executed == "suspend" and powerClosed == 1, "power executes selected action and closes")

  powerView = Controls.view({}, nil)
  executed, powerClosed = nil, 0
  power.open(powerView, powerShell)
  local buttons = powerView._nodes[1]._items
  buttons[3].props.onClick()
  assert(not executed and powerClosed == 0, "first click does not log out")
  buttons[4].props.onClick()
  assert(not executed and powerClosed == 0, "changing action requires a fresh confirmation")
  assertEq(#powerView._nodes, 2, "only one confirmation prompt is shown")
  assertEq(powerView._items[#powerView._items].props.text, "Reboot? Select again to confirm")
  buttons[4].props.onClick()
  assert(executed == "reboot" and powerClosed == 1, "second click executes the confirmed action")

  powerView = Controls.view({}, nil)
  power.open(powerView, powerShell)
  assert(press(powerView, Modal.KEY.RIGHT) and press(powerView, Modal.KEY.LEFT))
  assert(press(powerView, Modal.KEY.RETURN) and executed == "lock", "LEFT returns focus to Lock")

  -- Exercise the real modal paint callbacks with a headless toolkit stub.
  local paints = {}
  local function paintBuilder(record)
    local el, builder = {}, {}
    setmetatable(el, { __index = function() return function() end end })
    setmetatable(builder, { __index = function() return function(self) return self end end })
    function builder:commence() return el end
    function el:rebuild() return builder end
    if record then
      function builder:color(fn) record.fill = fn; return self end
      function builder:border_color(fn) record.border = fn; return self end
      function builder:size(size) record.size = size; return self end
    end
    return builder
  end
  local toolkit = {
    color = function(r, g, b, a)
      return ("#%02x%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
        math.floor(b * 255 + 0.5), math.floor(a * 255 + 0.5))
    end,
    dynamic_size = function(_, _, w, h) return { w = w, h = h } end,
    font_size = function() end, vec2 = function() end,
    HT_POSITION_FLAG_LEFT = 1, HT_POSITION_FLAG_VCENTER = 2, Animation = {},
    RowLayoutBuilder = { begin = function() return paintBuilder() end },
    TextBuilder = { begin = function() return paintBuilder() end },
    RectangleBuilder = { begin = function()
      local record = {}
      paints[#paints + 1] = record
      return paintBuilder(record)
    end },
  }
  local palette = require("colors")
  local accent, surface = palette.accent_bg .. "ff", palette.surface .. "ff"
  powerView = Controls.view({ ht = toolkit }, nil)
  power.open(powerView, powerShell)
  assertEq(power.width, 462, "the centered panel fits six wider buttons")
  assertEq(paints[1].size.w, 64, "power buttons are 64 px wide")
  assertEq(paints[1].size.h, 56, "power buttons are 56 px tall")
  assertEq(paints[1].fill(), accent, "focused Lock uses the selected fill")
  assertEq(paints[1].border(), accent, "focused Lock uses the selected border")
  assert(press(powerView, Modal.KEY.RIGHT) and press(powerView, Modal.KEY.RIGHT))
  assertEq(paints[1].fill(), surface, "unfocused Lock returns to gray")
  assertEq(paints[1].border(), palette.border, "unfocused Lock returns to the normal border")
  assertEq(paints[3].fill(), accent, "focused Log Out uses the same selected fill")
  assertEq(paints[3].border(), accent, "focused Log Out uses the same selected border")

  -- Bluetooth & Network & Tray: arrow navigation + Enter selects and closes.
  local bt = assert(loadfile("plugins/bluetooth/init.lua"))().panel
  local btView = Controls.view({}, nil)
  local btConnected, btClosed = nil, 0
  bt.open(btView, {
    bluetooth = {
      get = function()
        return {
          powered = true,
          paired = { { path = "/dev/1", name = "One", connected = false }, { path = "/dev/2", name = "Two", connected = false } },
        }
      end,
      connect = function(p) btConnected = p end,
    },
    panel = { close = function() btClosed = btClosed + 1 end },
  })
  assert(press(btView, Modal.KEY.DOWN) and press(btView, Modal.KEY.RETURN))
  assert(btConnected == "/dev/2" and btClosed == 1, "bluetooth connects selected device and closes")

  local net = assert(loadfile("plugins/network/init.lua"))().panel
  local netView = Controls.view({}, nil)
  local netConnected, netClosed = nil, 0
  net.open(netView, {
    network = {
      get = function()
        return {
          wifi_enabled = true,
          wifi_aps = { { ssid = "Alpha" }, { ssid = "Beta" } },
        }
      end,
      connectWifi = function(s) netConnected = s end,
    },
    panel = { close = function() netClosed = netClosed + 1 end },
  })
  assert(press(netView, Modal.KEY.DOWN) and press(netView, Modal.KEY.RETURN))
  assert(netConnected == "Beta" and netClosed == 1, "network connects selected AP and closes")

  local tray = assert(loadfile("plugins/tray/init.lua"))().panel
  local trayView = Controls.view({}, nil)
  local trayActivated, trayClosed = nil, 0
  tray.open(trayView, {
    tray = {
      get = function() return { items = { { id = "a", title = "A" }, { id = "b", title = "B" } } } end,
      activate = function(it) trayActivated = it.id end,
    },
    panel = { close = function() trayClosed = trayClosed + 1 end },
  })
  assert(press(trayView, Modal.KEY.DOWN) and press(trayView, Modal.KEY.RETURN))
  assert(trayActivated == "b" and trayClosed == 1, "tray activates selected item and closes")
end

-- 14. Built-in plugin defaults & helpers: auto toggle/left_click/placement, bindIconLabel, shell.text, searchable, trigger_cli.
do
  local colors = require("colors")
  local Controls = require("lib.controls")
  local Widget = require("lib.widget")
  local TriggerCli = require("lib.trigger_cli")

  -- Auto-synthesized panel toggle action, left_click, and placement = "bar"
  local minimal = Plugin.validate("mini", {
    api = 1,
    widget = { setup = function() end },
    panel = { title = "Mini", open = function() end },
  })
  assertEq(minimal.panel.placement, "bar", "overlay panel defaults to bar placement")
  assertEq(type(minimal.actions.toggle), "function", "panel plugin gets auto actions.toggle")
  assertEq(type(minimal.widget.on.left_click), "function", "panel widget gets auto left_click")
  local toggledId, toggledOut
  minimal.actions.toggle({ panel = { toggle = function(id, out) toggledId, toggledOut = id, out end } }, "DP-1")
  assertEq(toggledId, "mini", "auto toggle passes plugin id")
  assertEq(toggledOut, "DP-1", "auto toggle forwards output")
  local clickedAct
  minimal.widget.on.left_click({ action = function(_, name) clickedAct = name end })
  assertEq(clickedAct, "toggle", "auto left_click invokes toggle action")

  -- Explicit overrides and window panels are respected
  local custom = Plugin.validate("custom", {
    api = 1,
    widget = { setup = function() end, on = { left_click = false } },
    actions = { toggle = function() return "custom" end },
    panel = { title = "Custom", window = true, open = function() end },
  })
  assertEq(custom.panel.placement, nil, "window panel does not force bar placement")
  assertEq(custom.actions.toggle(), "custom", "custom toggle action is preserved")
  assertEq(custom.widget.on.left_click, false, "explicit left_click = false is preserved")

  -- Widget:bindIconLabel updates label, color, selected, and tip
  local lastSet, lastSelected, lastTip
  local cb
  local fakeW = {
    iconLabel = function() return { set = function(_, icon, val, col) lastSet = { icon, val, col } end } end,
    subscribe = function(self, _, fn) cb = function(st) fn(self, st) end end,
    setSelected = function(_, s) lastSelected = s end,
    tip = function(_, t) lastTip = t end,
    bindIconLabel = Widget.bindIconLabel,
  }
  fakeW:bindIconLabel({}, function(_, st)
    return st.icon, st.val, st.col, st.sel, st.tip
  end)
  assert(fakeW.data and fakeW.data.lbl, "bindIconLabel stores handle on w.data.lbl")
  cb({ icon = "I", val = "42%", col = colors.warning, sel = true, tip = "Hello" })
  assertEq(lastSet[1], "I", "bindIconLabel sets icon")
  assertEq(lastSet[2], "42%", "bindIconLabel sets text")
  assertEq(lastSet[3], colors.warning, "bindIconLabel sets color")
  assertEq(lastSelected, true, "bindIconLabel updates selected")
  assertEq(lastTip, "Hello", "bindIconLabel updates tooltip")

  -- shell.text.truncate handles ASCII, UTF-8, and non-strings
  local sh = Shell.open()
  assertEq(sh.text.truncate("hello world", 5), "hell…", "shell.text.truncate ASCII")
  assertEq(sh.text.truncate("أبجد", 3), "أب…", "shell.text.truncate UTF-8")
  assertEq(sh.text.truncate(nil, 5), "", "shell.text.truncate nil safe")

  -- view:searchable renders initial query, updates on input, and guards re-entrancy
  local sView = Controls.view({}, nil)
  local queries = {}
  local handle = sView:searchable({ placeholder = "Find..." }, function(results, q)
    queries[#queries + 1] = q
    results:text("q=" .. q)
  end)
  assertEq(#queries, 1, "searchable renders initial empty query")
  assertEq(queries[1], "", "initial query is empty")
  handle.input.props.onChange("abc")
  assertEq(queries[2], "abc", "onChange re-renders with new query")
  handle.refresh()
  assertEq(queries[3], "abc", "refresh re-renders last query")

  -- lib/trigger_cli path resolution and trigger file creation
  local env = { XDG_RUNTIME_DIR = root, HYPRLAND_INSTANCE_SIGNATURE = "sig1" }
  assertEq(TriggerCli.resolvePath("settings", nil, env), root .. "/ht-bar-sig1.settings", "legacy alias path")
  assertEq(TriggerCli.resolvePath("volume", "toggle_mute", env), root .. "/ht-bar-sig1.volume.toggle_mute", "plugin+action path")
  assertEq(TriggerCli.resolvePath("weather.refresh", nil, env), root .. "/ht-bar-sig1.weather.refresh", "dotted target path")
  assertEq(TriggerCli.resolvePath("weather", nil, env), root .. "/ht-bar-sig1.weather.toggle", "default toggle action path")
  local created = assert(TriggerCli.trigger("weather", "refresh", { skipRunningCheck = true, env = env }))
  local f = io.open(created, "r")
  assert(f, "trigger file created on disk")
  f:close()
  os.remove(created)
end

-- 15. Bar widget popover defaults, centered modal preservation, placement overrides, and edge clamping.
do
  local Panel = require("lib.panel")
  local allIds = {
    "weather", "battery", "bluetooth", "brightness", "clock", "control_center",
    "idle", "media", "network", "nightlight", "notifications", "prayers", "tray", "volume",
    "launcher", "clipboard", "wallpaper", "emoji", "power", "settings",
  }
  local loaded = Plugin.load({ plugins = allIds }, { projectRoot = "." })

  local popoverIds = {
    "weather", "battery", "bluetooth", "brightness", "clock", "control_center",
    "idle", "media", "network", "nightlight", "notifications", "prayers", "tray", "volume",
  }
  local topAnchor = { side = "top", along = 1280, edge = 34, w = 1360, h = 768 }
  for _, id in ipairs(popoverIds) do
    local mod = assert(loaded.byId[id], "loaded " .. id)
    local opts = Panel.modalOptions(id, mod.panel, { anchor = topAnchor })
    assertEq(opts.header, false, id .. " popover omits redundant title bar")
    assertEq(opts.backdrop, false, id .. " popover omits dimming backdrop")
    assert(type(opts.positioner) == "function", id .. " popover attaches anchor positioner")
    local pos = opts.positioner(opts.width, opts.height)
    assert(pos.x >= 8 and pos.x + opts.width <= topAnchor.w - 8, id .. " popover x clamped to output")
    assertEq(pos.y, 40, id .. " popover sits below top bar")
  end

  local centeredIds = { "launcher", "clipboard", "wallpaper", "emoji", "power" }
  for _, id in ipairs(centeredIds) do
    local mod = assert(loaded.byId[id], "loaded " .. id)
    local opts = Panel.modalOptions(id, mod.panel, { anchor = topAnchor })
    assertEq(opts.header, id ~= "power", id .. " centered modal header policy")
    assertEq(opts.backdrop, nil, id .. " centered modal keeps dimming backdrop")
    assertEq(opts.positioner, nil, id .. " centered modal does not anchor to bar")
  end
  assertEq(loaded.byId.settings.panel.window, true, "settings stays a standalone window")

  -- Explicit placement override (e.g. config.panels.weather = "center") restores centered modal behavior
  local weatherOverride = Panel.modalOptions("weather", loaded.byId.weather.panel, {
    mode = "center",
    anchor = topAnchor,
  })
  assertEq(weatherOverride.positioner, nil, "explicit center override ignores bar anchor")
  assertEq(weatherOverride.header, true, "explicit center override restores modal header")
  assertEq(weatherOverride.backdrop, nil, "explicit center override restores modal backdrop")

  -- Explicit plugin header/backdrop overrides on a bar popover are preserved
  local customPop = Panel.modalOptions("custom_pop", {
    title = "Custom",
    header = true,
    backdrop = "#112233",
    padding = 16,
    width = 320,
    height = 240,
  }, { anchor = topAnchor })
  assertEq(customPop.header, true, "explicit header=true preserved on bar popover")
  assertEq(customPop.backdrop, "#112233", "explicit backdrop preserved on bar popover")
  assertEq(customPop.padding, 16, "explicit padding preserved on bar popover")

  -- Multi-edge placement and height clamping on short outputs
  local edges = {
    { side = "top",    along = 10,   edge = 34,   w = 1360, h = 768, expectX = 8,    expectY = 40 },
    { side = "bottom", along = 1350, edge = 734,  w = 1360, h = 768, expectX = 992,  expectY = 428 },
    { side = "left",   along = 760,  edge = 38,   w = 1360, h = 768, expectX = 44,   expectY = 460 },
    { side = "right",  along = 10,   edge = 1322, w = 1360, h = 768, expectX = 956,  expectY = 8 },
  }
  for _, e in ipairs(edges) do
    local p = Panel.computePosition(e, 360, 300)
    assertEq(p.x, e.expectX, e.side .. " edge x clamping")
    assertEq(p.y, e.expectY, e.side .. " edge y clamping")
  end
  local shortAnchor = { side = "top", along = 500, edge = 34, w = 800, h = 300 }
  local shortOpts = Panel.modalOptions("weather", loaded.byId.weather.panel, { anchor = shortAnchor })
  assertEq(shortOpts.max_height, 252, "short output clamps popover max_height to available space")
  assertEq(shortOpts.height, 252, "short output clamps popover initial height")
end

os.execute("rm -rf " .. root)
print("plugin tests passed")
