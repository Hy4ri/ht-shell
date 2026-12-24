-- Run from the project root with Lua 5.3+; no Wayland or D-Bus required.
local util = require("lib.util")
local logs = {}
util.log = function(level, fmt, ...)
  logs[#logs + 1] = level .. ": " .. string.format(fmt, ...)
end

local function eq(actual, expected)
  assert(actual == expected, ("expected %s, got %s"):format(tostring(expected), tostring(actual)))
end

local function testTarget()
  local rebuilds = 0
  local ht = { color = function(...) return { ... } end, dynamic_size = function() end, Animation = {} }
  local function builder(isRectangle)
    local b, el = {}, {}
    function b:color(fn) el.color = fn; return self end
    function b:commence()
      if el.color then el.painted = el.color() end
      return el
    end
    function el:rebuild() rebuilds = rebuilds + 1; return b end
    for _, k in ipairs({ "size", "rounding", "gap" }) do b[k] = function() return b end end
    for _, k in ipairs({ "set_position_mode", "set_position_flag", "add_child", "clear_children", "animate_color",
                          "set_receives_mouse" }) do el[k] = function() end end
    if isRectangle then
      for _, k in ipairs({ "set_mouse_enter", "set_mouse_leave", "set_mouse_move", "set_mouse_button", "set_mouse_axis" }) do
        el[k] = function(self, fn) self[k .. "Fn"] = fn end
      end
      function el:size() return { x = 50, y = 25 } end
    end
    return b
  end
  ht.RectangleBuilder = { begin = function() return builder(true) end }
  ht.RowLayoutBuilder = { begin = function() return builder(false) end }
  ht.NullBuilder = ht.RowLayoutBuilder
  local presses = 0
  local target = require("lib.target").new({ ht = ht, events = { double_click_ms = 300, double_click_slop = 6 } }, {
    padding = 0, style = { selected = "accent_bg" },
    handlers = { { press = function() presses = presses + 1 end } },
  })
  local el = target.el
  local function paint(role) eq(el.painted, target.colors[role]) end
  paint("bg")
  target:setSelected(false); paint("bg")
  el.set_mouse_enterFn({ x = 1, y = 1 }); paint("hover")
  target:setSelected(true); paint("hover")
  el.set_mouse_buttonFn(1, true); paint("active")
  el.set_mouse_buttonFn(2, true); paint("active")
  el.set_mouse_buttonFn(1, false); paint("active")
  el.set_mouse_buttonFn(2, false); paint("hover")
  el.set_mouse_leaveFn(); paint("selected")
  target:setSelected(false); paint("bg")
  eq(presses, 2)
  print("Native rebuilds for pointer/selection sequence: " .. rebuilds)
  eq(rebuilds, 5)

  target:setSelected(true, "#cc8800"); paint("status")
  eq(target.selected, true)
  target:setSelected(true, "#cc8800"); eq(rebuilds, 6)
  target:setSelected(true); paint("selected")
  local content = {}
  target:setContent(content)
  eq(target:setPadding(6), true)
  eq(target:setPadding(6), false)
  eq(target.el, el)
  eq(target.content, content)

  -- Side buttons emit back_click/forward_click (toolkit codes 4/5 when the
  -- ht stub carries no MOUSE_BUTTON_* constants), and pointer events carry
  -- the backend held-modifier mask as ev.modifiers.
  local seen = {}
  local side = require("lib.target").new({
    ht = ht, backend = { current_modifiers = function() return 5 end },
    events = { double_click_ms = 300, double_click_slop = 6 },
  }, {
    padding = 0,
    handlers = { {
      press = function(_, ev) seen.press = ev end,
      back_click = function(_, ev) seen.back = ev end,
      forward_click = function(_, ev) seen.forward = ev end,
    } },
  })
  local sel = side.el
  sel.set_mouse_enterFn({ x = 1, y = 1 })
  sel.set_mouse_buttonFn(4, true)
  eq(seen.press.button, "back"); eq(seen.press.modifiers, 5)
  sel.set_mouse_buttonFn(4, false)
  eq(seen.back.button, "back"); eq(seen.back.modifiers, 5)
  sel.set_mouse_buttonFn(5, true)
  sel.set_mouse_buttonFn(5, false)
  eq(seen.forward.button, "forward"); eq(seen.forward.modifiers, 5)
end

local function testBarLayout()
  local Bar = require("lib.bar")
  local axis, span, start, center, ending = "x", 1920, 400, 104, 836
  local position, moves = { x = 0, y = 0 }, 0
  local function element(length)
    return {
      size = function() return { [axis] = length() } end,
      set_absolute_position = function(_, p) position = p; moves = moves + 1 end,
    }
  end
  local area = element(function() return span end)
  local areaRepositions = 0
  area.force_reposition = function() areaRepositions = areaRepositions + 1 end
  local bar = setmetatable({
    ctx = { ht = { vec2 = function(x, y) return { x = x, y = y } end } },
    app = { config = { bar = { spacing = 4, size = 25 } } },
    area = area,
    sections = {
      start = element(function() return start end),
      center = element(function() return center end),
      ["end"] = element(function() return ending end),
    },
    centerX = 0, centerY = 0,
  }, Bar)
  bar:relayout(); eq(moves, 0) -- spacious bar stays absolutely centered
  span = 1352
  bar:relayout(); eq(position.x, -216); eq(position.y, 0)
  bar:relayout(); eq(moves, 1) -- unchanged layout is not repositioned again
  center = 160
  bar:relayout(); eq(position.x, 0); eq(position.y, 26) -- no room, out of the hit region
  center = 104
  bar:relayout(); eq(position.x, -216); eq(position.y, 0)
  axis, bar.vertical, start, ending = "y", true, 836, 400
  bar:relayout(); eq(position.x, 0); eq(position.y, 216)
  center = 160
  bar:relayout(); eq(position.x, 26); eq(position.y, 0)

  -- A widget-driven relayout reflows only that widget (or its section), not the whole area.
  local widgetRepositions, sectionRepositions = 0, 0
  bar.sections.center.force_reposition = function() sectionRepositions = sectionRepositions + 1 end
  local widget = { el = { force_reposition = function()
    widgetRepositions = widgetRepositions + 1
  end } }
  local before = areaRepositions
  bar:relayout(widget)
  eq(widgetRepositions, 1)
  eq(areaRepositions, before)
  bar:relayout({ section = "center", el = widget.el })
  eq(sectionRepositions, 1)
  eq(widgetRepositions, 1)
  eq(areaRepositions, before)
end

local function testConfig()
  local cfg = require("lib.config")
  local path = os.tmpname()
  local f = assert(io.open(path, "w"))
  f:write([[return { format_24h = true, weather = { format_24h = false }, font = { family = "Test Sans" },
                     bar = { position = "diagonal", margin = { left = 4 }, size = -2 },
                     layout = { start = { "clock" } } }]])
  f:close()
  local c = cfg.load(path)
  os.remove(path)
  eq(c.bar.position, "top")
  eq(c.bar.size, 32)
  eq(c.bar.margin.left, 4)
  eq(c.bar.margin.right, 0)
  eq(c.layout.start[1], "clock")
  eq(c.prayers.format_24h, true)
  eq(c.nightlight.format_24h, true)
  eq(c.weather.format_24h, false)
  eq(c.font.family, "Test Sans")
  local defaults = cfg.load(path)
  eq(defaults.prayers.format_24h, false)
  eq(defaults.bar.margin.left, 0)
  f = assert(io.open(path, "w"))
  f:write([[return { bar = { outputs = {}, margin = false }, nightlight = {}, weather = true, font = { family = 42 } }]])
  f:close()
  c = cfg.load(path)
  os.remove(path)
  eq(c.bar.size, 32)
  eq(c.bar.margin.left, 0)
  eq(next(c.bar.outputs), nil)
  eq(c.nightlight.temp, 3500)
  eq(c.weather.units, "metric")
  eq(c.font.family, nil)
end

local function testSettings()
  local widthKey = "widget.workspaces.1.options.active_extra_padding"
  local raw = {layout = {start = {"workspaces"}}}
  local workspacePrefs = require("lib.settings").model(raw)
  assert(workspacePrefs.fieldById[widthKey])
  assert(workspacePrefs.validate({[widthKey] = "6"}))
  assert(not workspacePrefs.validate({[widthKey] = "65"}))
  workspacePrefs.apply({[widthKey] = "6"})
  eq(raw.layout.start[1].active_extra_padding, 6)

  local Config, Settings = require("lib.config"), require("lib.settings")
  -- Widget defaults can be inspected without loading the native D-Bus library.
  local network, widget = package.loaded["lib.network"], package.loaded["widgets.network"]
  package.loaded["lib.network"] = network or {}
  local configPath, prefsPath = os.tmpname(), os.tmpname()
  os.remove(prefsPath)
  local source = [[return {
    bar = { size = 25, outputs = {} },
    format_24h = true,
    font = { family = "Source Sans" },
    weather = { format_24h = false },
    layout = {
      start = { { "clock", on = { left_click = function() return "custom" end } },
                { name = "inline", setup = function() end } },
      center = { "clock" },
      ["end"] = { { "network", show_signal = true } },
    },
  }]]
  local file = assert(io.open(configPath, "w"))
  assert(file:write(source)); assert(file:close())
  local base, model = Config.load(configPath, prefsPath)
  eq(next(base.bar.outputs), nil)
  eq(base.weather.format_24h, false)
  local unitsField = model.fieldById["weather.units"]
  eq(unitsField.category, "Shell"); eq(unitsField.group, "Weather")
  eq(unitsField.title, "Temperature units")
  eq(unitsField.rule.choices[1][1], "metric"); eq(unitsField.rule.choices[1][2], "Celsius (°C)")
  eq(unitsField.rule.choices[2][1], "imperial"); eq(unitsField.rule.choices[2][2], "Fahrenheit (°F)")
  eq(base.font.family, "Source Sans")
  local showIconKey = "widget.clock.1.options.show_icon"
  eq(model.fieldById[showIconKey].rule, "boolean")
  eq(model.fieldById[showIconKey].base, "true")
  local networkSignalKey = "widget.network.1.options.show_signal"
  local networkSpeedKey = "widget.network.1.options.show_speed"
  eq(model.fieldById[networkSignalKey].title, "Show Wi-Fi signal strength")
  eq(model.fieldById[networkSignalKey].base, "true")
  eq(model.fieldById[networkSpeedKey].title, "Show download and upload speeds")
  eq(model.fieldById[networkSpeedKey].base, "false")
  for _, item in ipairs(model.catalog) do
    local field = assert(model.fieldById["widget." .. item[1] .. ".1.options.show_icon"], item[1])
    eq(field.rule, "boolean"); eq(field.base, "true")
  end
  local custom = Settings.model({layout = {start = {"custom_widget"}}}, nil, {
    order = {"custom_widget"}, byId = {custom_widget = {widget = {defaults = {show_icon = false}}}},
  })
  eq(custom.fieldById["widget.custom_widget.1.options.show_icon"].base, "false")

  local preview = model.build({["bar.size"] = "38", ["bar.outputs"] = "",
    ["widget.clock.1.section"] = "hidden", ["weather.format_24h"] = "", ["font.family"] = ""})
  eq(preview.bar.size, 38)
  eq(preview.bar.outputs, nil)
  eq(#preview.layout.start, 1)
  eq(preview.weather.format_24h, true)
  eq(preview.font.family, nil)
  local reset = model.build({})
  eq(reset.bar.size, 25)
  eq(#reset.layout.start, 2)
  eq(reset.layout.start[1].on.left_click(), "custom")
  eq(reset.weather.format_24h, false)
  eq(reset.font.family, "Source Sans")
  eq(base.bar.size, 25)

  local saved, rev = Settings.read(prefsPath)
  eq(rev, false); eq(next(saved), nil)
  local values = {
    ["bar.position"] = "bottom",
    ["bar.size"] = "36",
    ["bar.outputs"] = "",
    ["bar.margin.top"] = "12",
    ["weather.format_24h"] = "",
    ["weather.units"] = "imperial",
    ["font.family"] = "DejaVu Sans Mono",
    ["prayers.school"] = "0",
    ["widget.clock.1.section"] = "center",
    ["widget.clock.1.order"] = "2",
    ["widget.clock.1.options.format"] = "%H:%M",
    [showIconKey] = "false",
    ["widget.clock.2.section"] = "hidden",
    ["widget.launcher.1.section"] = "center",
    ["widget.launcher.1.order"] = "1",
    ["widget.launcher.1.options.show_icon"] = "false",
    ["widget.network.1.options.icons.wifi"] = "Wi-Fi",
    [networkSignalKey] = "false",
    [networkSpeedKey] = "true",
    ["future.setting"] = "kept",
  }
  assert(model.validate(values))
  local revision = assert(Settings.save(prefsPath, values, rev))
  local got, actualRevision = Settings.read(prefsPath)
  eq(actualRevision, revision)
  for k, value in pairs(values) do eq(got[k], value) end
  assert(not Settings.save(prefsPath, values, false))
  local cfg = Config.load(configPath, prefsPath)
  eq(cfg.bar.position, "bottom"); eq(cfg.bar.size, 36)
  eq(cfg.bar.outputs, nil); eq(cfg.bar.margin.top, 12); eq(cfg.bar.margin.right, 0)
  eq(cfg.weather.format_24h, true); eq(cfg.weather.units, "imperial"); eq(cfg.prayers.school, 0)
  eq(cfg.font.family, "DejaVu Sans Mono")
  eq(#cfg.layout.start, 1); eq(cfg.layout.start[1].name, "inline")
  eq(#cfg.layout.center, 2); eq(cfg.layout.center[1][1], "launcher")
  eq(cfg.layout.center[1].show_icon, false)
  eq(cfg.layout.center[2].on.left_click(), "custom")
  eq(cfg.layout.center[2].format, "%H:%M")
  eq(cfg.layout.center[2].show_icon, false)
  eq(cfg.layout["end"][1].icons.wifi, "Wi-Fi"); eq(cfg.layout["end"][1].icons.offline, nil) -- nil uses the stock vector icon
  eq(cfg.layout["end"][1].show_signal, false)
  eq(cfg.layout["end"][1].show_speed, true)

  local dupPath = os.tmpname()
  os.remove(dupPath)
  local _, dup = Config.load(configPath, dupPath)
  eq(dup.groups.Bar[1].title, "Widget positions")
  eq(Settings.columnLabel.center, "Middle")
  local cols = Settings.arrange(dup.entries, function(e) return e.section end, function(e) return e.order end)
  local added = dup:admit("clock")
  eq(added.added, true); eq(added.idx, 3)
  cols["end"][#cols["end"] + 1] = added
  -- Put the duplicate first in End, ahead of the Lua network widget.
  cols["end"][1], cols["end"][2] = cols["end"][2], cols["end"][1]
  local placed = Settings.placementValues(cols)
  placed["widget.clock.3.options.format"] = "%M"
  local cfg2, model2 = dup.build(placed)
  local shown = Settings.arrange(model2.entries, function(e) return e.section end, function(e) return e.order end)
  local function rawName(raw)
    if type(raw) ~= "table" then return raw end
    return raw.widget or raw[1] or raw.name or "inline"
  end
  for _, section in ipairs(Settings.columns) do
    local col = {}
    for i, e in ipairs(shown[section]) do
      col[i] = e.name or e.spec.name or e.spec[1] or "inline"
    end
    local laid = {}
    for i, raw in ipairs(cfg2.layout[section]) do laid[i] = rawName(raw) end
    eq(table.concat(laid, ","), table.concat(col, ","))
  end
  eq(rawName(cfg2.layout["end"][1]), "clock")
  eq(cfg2.layout["end"][1].format, "%M")
  eq(rawName(cfg2.layout["end"][2]), "network")
  local without = {}
  for k, v in pairs(placed) do
    if not k:match("^widget%.clock%.3%.") then without[k] = v end
  end
  local cfg3 = model2.build(without)
  local clocks = 0
  for _, section in ipairs(Settings.columns) do
    for _, raw in ipairs(cfg3.layout[section]) do
      if rawName(raw) == "clock" then clocks = clocks + 1 end
    end
  end
  eq(clocks, 2)
  local ghost = model2.build({["widget.emoji.4.section"] = "hidden", ["widget.clock.9.section"] = "nope"})
  eq(ghost.layout["end"][1].show_signal, true)
  os.remove(dupPath)
  local original = assert(io.open(configPath))
  eq(original:read("a"), source); original:close()

  local ok, err, key, problems = model.validate({
    ["bar.size"] = "-8",
    ["bar.position"] = "somewhere",
  })
  eq(ok, nil); eq(key, "bar.position")
  eq(err, "Bar / Layout & style / Position: Choose one of the listed values.")
  eq(#problems, 2)
  eq(problems[2].id, "bar.size")
  eq(problems[2].where, "Bar / Layout & style / Thickness (px)")
  local sizePlace = Settings.locate(model, "bar.size")
  eq(sizePlace.category, "Bar"); eq(sizePlace.title, "Layout & style"); eq(sizePlace.row, 1)
  local sectionPlace = Settings.locate(model, "widget.clock.1.section")
  eq(sectionPlace.category, "Widgets"); eq(sectionPlace.placement, true)
  assert(not model.validate({["widget.clock.1.options.format"] = "%\0"}))
  assert(not model.validate({["font.family"] = "Bad\0Font"}))
  assert(not model.validate({["bar.position"] = "somewhere"}))
  local before = assert(io.open(prefsPath, "rb")):read("a")
  local committed, commitErr, commitKey = Settings.commit(model, {["bar.size"] = "-8"}, revision)
  eq(committed, nil); eq(commitKey, "bar.size")
  eq(commitErr, "Bar / Layout & style / Thickness (px): Enter a whole number from 1 to 256.")
  eq(assert(io.open(prefsPath, "rb")):read("a"), before)
  assert(Settings.save(prefsPath, {["bar.size"] = "-8", ["bar.position"] = "left"}, revision))
  cfg = Config.load(configPath, prefsPath)
  eq(cfg.bar.size, 25); eq(cfg.bar.position, "left")

  file = assert(io.open(prefsPath, "w"))
  file:write("return {['bar.size']=99}\n"); file:close()
  eq(Settings.read(prefsPath), nil)
  eq(Settings.save(prefsPath, {}, false), nil)
  eq(Config.load(configPath, prefsPath).bar.size, 25)
  os.remove(configPath); os.remove(prefsPath)
  package.loaded["lib.network"], package.loaded["widgets.network"] = network, widget
end

local function testModalScroll()
  local Modal = require("lib.modal")
  local y = 0
  local ht = {vec2 = function(x, yy) return {x = x, y = yy} end}
  local scroll = {
    get_current_scroll = function() return {y = y} end,
    set_scroll = function(_, pos) y = pos.y end,
  }
  local view = {ht = ht, scroll = scroll, height = 120}
  Modal.revealRow(view, 2, 30, 10); eq(y, 0)
  Modal.revealRow(view, 5, 30, 10); eq(y, 70)
  Modal.revealRow(view, 2, 30, 10); eq(y, 40)
  Modal.scrollPage(view, 1); eq(y, 116)
  Modal.scrollTo(view, -12); eq(y, 0)
  eq(Modal.snap(47, 0, 100, 5), 45)
  eq(Modal.snap(-4, 1, 100, 5), 1)
  eq(Modal.snap(150, 0, 100, 5), 100)
  eq(Modal.snap(12.2, 0, 20, 0), 12.2)

  local children, clears = {}, 0
  view.column = {
    add_child = function(_, el) children[#children + 1] = el end,
    clear_children = function() children = {}; clears = clears + 1 end,
  }
  local rows = {{el = "row1"}, {el = "row2"}}
  Modal.mountPooledRows(view, rows, "top", "bottom", 1)
  eq(table.concat(children, ","), "row1")
  Modal.mountPooledRows(view, rows, "top", "bottom", 8)
  eq(table.concat(children, ","), "top,row1,row2,bottom")
  Modal.mountPooledRows(view, rows, "top", "bottom", 7); eq(clears, 2)
  Modal.mountPooledRows(view, rows, "top", "bottom", 0); eq(#children, 0)

  local nextTick, cancelled, observed
  local backend = {add_timer = function(_, ms, fn)
    eq(ms, 25); nextTick = fn
    return {cancel = function() cancelled = true end}
  end}
  local cancel = Modal.watchScroll(backend, view, function(offset) observed = offset end)
  nextTick(); eq(observed, nil)
  Modal.scrollTo(view, 153)
  nextTick(); eq(observed, 153)
  cancel(); eq(cancelled, true)
  nextTick(); eq(observed, 153)
end

local function testApp()
  local calls = {}
  local function note(...) calls[#calls + 1] = { ... } end
  local names = { "hypr", "tray", "network", "battery", "bluetooth", "idle", "weather",
    "nightlight", "prayers", "clipboard", "emoji", "launcher", "notifications", "audio", "brightness", "media", "power", "power_profiles", "timer" }
  for _, name in ipairs(names) do
    package.loaded["lib." .. name] = { init = function(...) note(name, ...) end,
      configure = function(...) note("configure " .. name, ...) end,
      subscribe = function(fn) fn({}) end }
  end
  require("lib.idle").startActions = function(...) note("idle actions", ...) end
  local hypr = require("lib.hypr")
  hypr.state = { focused = "second" }
  require("lib.nightlight").reapply = function() note("reapply") end
  require("lib.notifications").get = function() return {} end
  require("lib.brightness").rescan = function(inc) note("rescan", inc) end
  local views = { "tray_menu", "notification_toasts", "lockscreen" }
  local legacy = { "picker", "network_panel", "battery_panel", "bluetooth_panel", "idle_panel",
    "nightlight_panel", "weather_panel", "prayers_panel", "clipboard_panel", "emoji_panel", "launcher_panel",
    "notification_panel", "audio_panel", "brightness_panel", "media_panel", "settings_panel", "power_panel" }
  for _, name in ipairs(views) do
    package.loaded["lib." .. name] = {
      new = function()
        note("new " .. name)
        return {
          toggle = function(_, output) note(name, output:port()) end,
          toggleItemMenu = function(_, output, item) note(name, output:port(), item) end,
          close = function() end,
          configure = function() note("configure " .. name) end,
          observe = function() end,
          sync = function() end,
          lock = function() return "locked" end,
          isLocked = function() return true end,
        }
      end,
    }
  end
  for _, name in ipairs(legacy) do
    package.loaded["lib." .. name] = package.loaded["lib." .. name] or {
      new = function()
        note("new " .. name)
        return {
          toggle = function(_, output) note(name, output:port()) end,
          close = function() end,
          configure = function() end,
        }
      end,
    }
  end

  package.loaded["lib.wallpaper"] = {
    loadState = function() return { outputs = {} } end,
    resolve = function() return {} end,
    new = function(_, output) note("wallpaper", output:port()); return {} end,
  }
  package.loaded["lib.bar"] = { new = function(app, output)
    local port = output:port()
    note("bar", port, app.config.bar.size)
    return {destroy = function() note("destroy bar", port); app.bars[port] = nil end}
  end }
  local function output(name) return { port = function() return name end } end
  local first, second, third = output("first"), output("second"), output("third")
  local outputs = { first, second }
  local onAdded, connection, rotationTimer
  connection = {}
  local fontVars = {}
  local palette = {
    var = function(_, name) return fontVars[name] end,
    set_var = function(_, name, value) fontVars[name] = value end,
  }
  local backend = {
    get_palette = function() return palette end,
    get_outputs = function() return outputs end,
    on_output_added = function(_, fn) onAdded = fn; return connection end,
    add_timer = function(_, ms)
      assert(not rotationTimer)
      rotationTimer = { delay = ms, cancel = function() rotationTimer = nil end }
      return rotationTimer
    end,
  }
  local path = os.tmpname()
  os.remove(path)
  local c = require("lib.config").load(path)
  c.bar.outputs = { "first", "third" }
  local app = require("lib.app").start({}, backend, c, false)
  eq(fontVars.font_family, "Sans Serif")

  for i, name in ipairs(names) do
    eq(calls[i][1], name)
    eq(calls[i][2], name == "audio" and app.ctx or backend)
  end
  for i, name in ipairs(views) do eq(calls[#names + i][1], "new " .. name) end
  eq(#calls, #names + #views + 4) -- two wallpapers, one allowed bar, then idle actions
  eq(calls[#calls][1], "idle actions"); eq(calls[#calls][2], backend); eq(calls[#calls][3], c.idle)
  assert(app.bars.first and app.wallpapers.first and app.wallpapers.second)
  eq(app.bars.second, nil)
  eq(app.outputConnection, connection)
  onAdded(third)
  assert(app.wallpapers.third and app.bars.third)
  eq(calls[#calls - 1][1], "reapply")
  eq(calls[#calls][1], "rescan")
  local before = #calls
  onAdded(third)
  eq(#calls, before + 2) -- reapply + rescan, but do not remount
  local function portOf(output)
    return output and output.port and output:port() or output
  end
  app.toggleMedia()
  eq(app.panel.openId, "media")
  eq(portOf(app.panel.output), "first")
  app.toggleAudio()
  eq(app.panel.openId, "volume")
  eq(portOf(app.panel.output), "second")
  app.toggleEmoji(first)
  eq(app.panel.openId, "emoji")
  eq(portOf(app.panel.output), "first")
  hypr.state.focused = "unplugged"
  app.toggleLauncher()
  eq(app.panel.openId, "launcher")
  eq(portOf(app.panel.output), "first")
  local item = {}
  app.openTrayItemMenu(second, item)
  eq(calls[#calls][2], "second")
  eq(calls[#calls][3], item)
  eq(app.lock(), "locked")
  eq(app.isLocked(), true)
  local nextConfig = util.merge(c, {bar = util.merge(c.bar, {size = 40, outputs = {"second"}}),
    audio = util.merge(c.audio, {step = 10}), font = {family = "Test Mono"}})
  local model = {}
  app.applySettings(nextConfig, model)
  eq(app.preferences, model)
  eq(app.bars.first, nil)
  assert(app.bars.second)
  eq(calls[#calls - 2][1], "configure audio")
  eq(calls[#calls - 2][2].step, 10)
  eq(calls[#calls][1], "bar")
  eq(calls[#calls][2], "second")
  eq(calls[#calls][3], 40)
  eq(fontVars.font_family, "Test Mono")
  local bar = app.bars.second
  app.applySettings(util.merge(nextConfig, {font = {family = "Test Mono", weight = 700}}), {})
  eq(fontVars.font_family, "Test Mono Bold")
  assert(app.bars.second and app.bars.second ~= bar, "weight alone must rebuild the bar")
  app.applySettings(util.merge(nextConfig, {font = {}}), {})
  eq(fontVars.font_family, "Sans Serif")
  eq(app.outputConnection, connection)
  local originalWallpaper = app.wallpapers.first
  local function setRotation(seconds)
    local config = app.config
    app.applySettings(util.merge(config, { wallpaper = util.merge(config.wallpaper, { rotation_seconds = seconds }) }), {})
    eq(app.wallpapers.first, originalWallpaper)
  end
  setRotation(1)
  eq(rotationTimer.delay, 1000)
  setRotation(5)
  eq(rotationTimer.delay, 5000)
  setRotation(0)
  eq(rotationTimer, nil)
  outputs = {}
  before = #calls
  app.toggleMedia()
  app.openTrayItemMenu(nil, item)
  eq(#calls, before)

  local widget = require("lib.widget_spec")
  local raw = { "clock", outputs = { "first" } }
  local spec = widget.normalize(raw)
  eq(spec.name, "clock")
  eq(spec[1], nil)
  assert(spec.outputs.first and raw.outputs[1] == "first")
  local setup = function() end
  eq(widget.load(widget.normalize({ setup = setup })), nil)
  eq(widget.load(widget.normalize({})), nil)
end

local function testTriggers()
  local app, fired = {}, {}
  for _, action in ipairs({ "lock", "toggleEmoji", "toggleLauncher", "toggleAudio", "toggleBrightness", "toggleSettings", "togglePower" }) do
    app[action] = function()
      fired[#fired + 1] = action
      if action == "toggleEmoji" then error("mock panel failure") end
    end
  end
  local base = os.tmpname()
  os.remove(base)
  local function flag(ext) assert(io.open(base .. "." .. ext, "w")):close() end
  flag("lock")
  local tick
  local backend = { add_timer = function(_, ms, fn) eq(ms, 100); tick = fn end }
  require("lib.triggers").start(backend, app, base)
  tick()
  eq(#fired, 0) -- stale flags are ignored at launch
  for _, ext in ipairs({ "lock", "emoji", "launcher", "audio", "brightness", "settings", "power" }) do flag(ext) end
  local run = tick
  tick = nil
  run()
  eq(table.concat(fired, ","), "lock,toggleEmoji,toggleLauncher,toggleAudio,toggleBrightness,toggleSettings,togglePower")
  assert(logs[#logs]:match("error: toggleEmoji"))
  tick()
  eq(#fired, 7) -- unlink is the consume operation
end

local function testPanelPosition()
  local Config = require("lib.config")
  local Settings = require("lib.settings")
  local Panel = require("lib.panel")
  local Modal = require("lib.modal")
  local Bar = require("lib.bar")
  local Target = require("lib.target")
  local hypr = require("lib.hypr")

  local cfgPath, prefsPath = os.tmpname(), os.tmpname()
  os.remove(prefsPath)
  local file = assert(io.open(cfgPath, "wb"))
  file:write("return { panels = { weather = 'center', volume = 'invalid' } }")
  file:close()

  local cfg, prefs = Config.load(cfgPath, prefsPath)
  eq(cfg.panels.volume, nil)
  eq(prefs.fieldById["panel.position"], nil)
  eq(prefs.fieldById["panels.volume"].base, "bar")
  eq(prefs.fieldById["panels.weather"].base, "center")
  eq(prefs.fieldById["panels.launcher"].base, "center")
  eq(prefs.fieldById["panels.power"].base, "center")
  assert(not prefs.validate({ ["panels.volume"] = "click" }))
  local _, revision = Settings.read(prefs.path)
  assert(Settings.commit(prefs, { ["panels.volume"] = "center", ["panel.position"] = "click" }, revision))
  local reloaded = Config.load(cfgPath, prefsPath)
  eq(reloaded.panels.volume, "center")
  eq(reloaded.panels.weather, "center")
  eq(reloaded.panels.power, nil)
  eq((prefs.build({})).panels.volume, nil)
  os.remove(cfgPath)
  os.remove(prefsPath)

  local function checkPosition(side, along, edge, x, y)
    local p = Panel.computePosition({ side = side, along = along, edge = edge, w = 1920, h = 1080 }, 420, 405)
    eq(p.x, x)
    eq(p.y, y)
  end
  checkPosition("top", 1860, 44, 1920 - 420 - 8, 50)
  checkPosition("top", 20, 44, 8, 50)
  checkPosition("top", 1000, 44, 1000 - 210, 50)
  checkPosition("bottom", 1860, 1036, 1920 - 420 - 8, 1036 - 405 - 6)
  checkPosition("left", 900, 50, 56, 1080 - 405 - 8)
  checkPosition("right", 500, 1870, 1870 - 420 - 6, math.floor(500 - 405 / 2))

  local w, h = Modal.cardSize({ title = "Volume", width = 420, height = 360 })
  eq(w, 420)
  eq(h, 360 + Modal.THEME.header + 1)
  w, h = Modal.cardSize({ title = "Control Center", header = false, width = 740, height = 520 })
  eq(w, 740)
  eq(h, 520)

  local captured, originalNew, originalState = {}, Modal.new, hypr.state
  Modal.new = function(_, opts)
    captured[#captured + 1] = opts
    return { body = {}, open = function() end, close = function() end }
  end
  hypr.state = { output_sizes = { ["eDP-1"] = { w = 1920, h = 1080 } } }
  local outA = { port = function() return "eDP-1" end }
  local outB = { port = function() return "HDMI-A-3" end }
  local app = {
    ctx = { ht = { WindowBuilder = {} } },
    config = { panels = {}, bar = { position = "top", margin = { left = 10, top = 7 } } },
    plugins = { byId = { demo = { panel = { placement = "bar", title = "Demo" } } } },
  }
  local panel = Panel.new(app)
  local function el(x, y, width, height)
    return {
      pos_from_parent = function() return { x = x, y = y } end,
      size = function() return { x = width, y = height } end,
    }
  end
  local bar = setmetatable({
    app = app, output = outA, port = "eDP-1",
    bg = el(0, 0, 1910, 34), area = el(4, 4),
    sections = { center = el(870, 0) },
  }, Bar)
  local clickOutput
  local widget = setmetatable({
    ctx = {}, bar = bar, section = "center", attached = true, el = el(40, 0, 60, 26),
    handlers = { {
      left_click = function() panel:toggle("demo", clickOutput) end,
      hover = function() panel:toggle("demo", clickOutput) end,
    } },
  }, Target)

  widget:emit("left_click", { x = 1 })
  eq(captured[1].output, outA)
  eq(captured[1].position.x, 10 + 4 + 870 + 40 + 30 - 210)
  eq(captured[1].position.y, 7 + 34 + 6)
  eq(captured[1].positioner(420, 100).x, captured[1].position.x)
  eq(captured[1].positioner(420, 100).y, captured[1].position.y)
  eq(app.barClick, nil)
  panel:close()

  widget:emit("left_click", { x = 59 })
  eq(captured[2].position.x, captured[1].position.x)
  panel:close()

  panel:toggle("demo", outA)
  eq(captured[3].position, nil)
  panel:close()

  widget:emit("hover", { x = 1 })
  eq(captured[4].position, nil)
  panel:close()

  clickOutput = outB
  widget:emit("left_click")
  eq(captured[5].position, nil)
  eq(captured[5].output, outB)
  panel:close()

  clickOutput = nil
  app.config.panels.demo = "center"
  widget:emit("left_click")
  eq(captured[6].position, nil)
  panel:close()

  Modal.new, hypr.state = originalNew, originalState
end

testTarget()
testBarLayout()
testConfig()
testSettings()
testModalScroll()
testPanelPosition()
testApp()
local function testPower()
  package.loaded["lib.power"] = nil
  local spawned, dispatched = {}, {}
  local util = require("lib.util")
  local hypr = require("lib.hypr")
  local origSpawn, origDispatch = util.spawn, hypr.dispatch
  util.spawn = function(cmd) spawned[#spawned + 1] = cmd end
  hypr.dispatch = function(expr) dispatched[#dispatched + 1] = expr end
  local power = require("lib.power")
  eq(#power.ACTIONS, 6)
  eq(power.needsConfirm("lock", { confirm = true }), false)
  eq(power.needsConfirm("suspend", { confirm = true }), false)
  eq(power.needsConfirm("shutdown", { confirm = true }), true)
  eq(power.needsConfirm("shutdown", { confirm = false }), false)
  eq(power.formatUptime(45), "Up 0m")
  eq(power.formatUptime(3720), "Up 1h 2m")
  eq(power.formatUptime(90000), "Up 1d 1h")
  local locked, timerFn = 0, nil
  local mockApp = {
    lock = function() locked = locked + 1; return true end,
    isLocked = function() return false end,
    config = { power = { lock_before_sleep = true } },
    ctx = { backend = { add_timer = function(_, ms, fn) eq(ms, 250); timerFn = fn end } },
  }
  assert(power.execute("lock", mockApp))
  eq(locked, 1)
  assert(power.execute("logout", mockApp))
  eq(dispatched[1], "hl.dsp.exit()")
  assert(power.execute("suspend", mockApp))
  eq(locked, 2)
  eq(#spawned, 0)
  timerFn()
  eq(spawned[1], "systemctl suspend")
  assert(power.execute("reboot", mockApp))
  eq(spawned[2], "systemctl reboot")
  assert(power.execute("shutdown", mockApp, { config = { commands = { shutdown = "custom-off" } } }))
  eq(spawned[3], "custom-off")
  local ok, err = power.execute("bogus", mockApp)
  eq(ok, false); eq(err, "unknown action")
  util.spawn, hypr.dispatch = origSpawn, origDispatch
end

local function testBrightness()
  package.loaded["lib.brightness"] = nil
  local bri = require("lib.brightness")
  local detected = bri.parseDdcDetect([[
Invalid display
   I2C bus:          /dev/i2c-4
   DRM connector:    card1-eDP-1
   Monitor:          CMN::

Display 1
   I2C bus:          /dev/i2c-12
   DRM connector:    card0-HDMI-A-3
   drm_connector_id: 828
   Monitor:          RTK:ANMITE:
]])
  eq(#detected, 1)
  eq(detected[1].id, "ddc:12")
  eq(detected[1].bus, 12)
  eq(detected[1].connector, "HDMI-A-3")
  eq(detected[1].name, "HDMI-A-3 · ANMITE")
  local cur, max = bri.parseVcp10("VCP 10 C 65 100")
  eq(cur, 65); eq(max, 100)
  cur, max = bri.parseVcp10("VCP code 0x10 (Brightness): current value = 42, max value = 100")
  eq(cur, 42); eq(max, 100)
  cur, max = bri.parseVcp10("error")
  eq(cur, nil); eq(max, nil)

  -- allow_zero toggle overrides min_percent floor and emits on change
  local tmpDir = os.tmpname()
  os.remove(tmpDir)
  assert(os.execute("mkdir -p " .. tmpDir))
  local briFile = tmpDir .. "/brightness"
  local f = assert(io.open(briFile, "w")); f:write("50"); f:close()

  local d = { id = "backlight:test", kind = "backlight", device = "test", path = tmpDir, current = 50, max = 100, percent = 50 }
  eq(bri.minPercent(), 1)
  assert(bri.setPercent(d, 0))
  eq(d.percent, 1); eq(d.current, 1)

  local emits = 0
  local unsub = bri.subscribe(function() emits = emits + 1 end)
  emits = 0
  bri.configure({ allow_zero = true }, { allow_zero = false })
  eq(bri.minPercent(), 0)
  eq(emits, 1)
  assert(bri.setPercent(d, 0))
  eq(d.percent, 0); eq(d.current, 0)
  local rf = assert(io.open(briFile, "r")); eq(rf:read("*a"), "0"); rf:close()

  bri.configure({ allow_zero = false, min_percent = 5 }, { allow_zero = true, min_percent = 1 })
  eq(bri.minPercent(), 5)
  assert(bri.setPercent(d, 0))
  eq(d.percent, 5); eq(d.current, 5)
  local focus = "DP-1"
  local origCapture = util.capture
  util.capture = function() return "" end
  bri.init(nil, nil, function() return focus end)
  util.capture = origCapture
  local extDir = tmpDir .. "/external"
  assert(os.execute("mkdir " .. extDir))
  d.connector, d.percent, d.current = "eDP-1", 40, 40
  local ext = { id = "backlight:external", kind = "backlight", connector = "DP-1",
    path = extDir, max = 200, percent = 65, current = 130 }
  local st = bri.get()
  st.primary, st.displays, st.available = d, { d, ext }, true
  assert(bri.applyAdjust(5))
  eq(ext.current, 140); eq(d.current, 40)
  focus = "eDP-1"
  assert(bri.applyAdjust(-5))
  eq(d.current, 35); eq(ext.current, 140)
  assert(not bri.applyPercent(90, "HDMI-A-1"), "unsupported output must not change another display")
  eq(d.current, 35); eq(ext.current, 140)
  assert(bri.applyPercent(60, "DP-1"))
  eq(d.current, 35); eq(ext.current, 120)

  emits = 0
  bri.configure({ target = "synced" })
  eq(emits, 1); eq(st.target, "synced")
  eq(d.current, 35); eq(ext.current, 120) -- changing mode alone never writes
  assert(bri.applyAdjust(5, "DP-1"))
  eq(d.current, 65); eq(ext.current, 130); eq(emits, 2)
  assert(bri.applyPercent(0))
  eq(d.current, 5); eq(ext.current, 10)
  assert(bri.setPercent(d, 80))
  eq(ext.current, 10) -- explicit per-display controls still work
  assert(bri.applyToggleDim(20))
  eq(d.current, 20); eq(ext.current, 40)
  assert(bri.applyToggleDim(20, "DP-1"))
  eq(d.current, 80); eq(ext.current, 10)
  bri.configure({ target = "active" })
  assert(bri.applyAdjust(5))
  eq(d.current, 85); eq(ext.current, 10)
  unsub()
  os.execute("rm -rf " .. tmpDir)

  -- Settings exposes brightness.allow_zero boolean field and applies it
  local Config = require("lib.config")
  local Settings = require("lib.settings")
  local cfg = Config.load("/nonexistent/config.lua", "/nonexistent/settings.tsv")
  eq(cfg.brightness.allow_zero, false)
  local model = Settings.model(cfg, {})
  local field = model.fieldById["brightness.allow_zero"]
  assert(field, "brightness.allow_zero setting exists")
  eq(field.rule, "boolean")
  local ok = model.validate({ ["brightness.allow_zero"] = "true" })
  eq(ok, true)
  model.apply({ ["brightness.allow_zero"] = "true" })
  eq(cfg.brightness.allow_zero, true)
  model.apply({ ["brightness.allow_zero"] = "false" })
  eq(cfg.brightness.allow_zero, false)
  eq(cfg.brightness.target, "active")
  eq(model.validate({ ["brightness.target"] = "synced" }), true)
  assert(not model.validate({ ["brightness.target"] = "invalid" }))
  model.apply({ ["brightness.target"] = "synced" })
  eq(cfg.brightness.target, "synced")
end

local function testSettingsWindow()
  local mod = assert(require("lib.plugin").loadFile("plugins/settings/init.lua", "plugins/settings"))
  local items = {}
  local view = {}
  function view:clear() items = {} end
  function view:text(str, opts) items[#items + 1] = {kind = "text", text = str, opts = opts} end
  function view:button(label, opts) items[#items + 1] = {kind = "button", label = label, opts = opts} end
  function view:input(opts) items[#items + 1] = {kind = "input", opts = opts} end
  function view:scroll() return view end
  local wrote = false
  local shell = {
    preferences = function()
      return {
        fields = {
          {id = "bar.size", title = "Thickness (px)", base = "32", rule = {min = 1, max = 256},
            where = "Bar / Layout & style / Thickness (px)"},
        },
        validate = function(values)
          if values["bar.size"] == "-8" then
            return nil, "Bar / Layout & style / Thickness (px): Enter a whole number from 1 to 256.",
              "bar.size", {{
                id = "bar.size", title = "Thickness (px)",
                where = "Bar / Layout & style / Thickness (px)",
                message = "Enter a whole number from 1 to 256.",
              }}
          end
          return true
        end,
      }
    end,
    saveSettings = function() wrote = true; return true end,
    panel = {close = function() end},
  }
  mod.panel.open(view, shell)
  local input, save
  for _, item in ipairs(items) do
    if item.kind == "input" then input = item end
    if item.kind == "button" and item.label == "Save" then save = item end
  end
  assert(input and save)
  input.opts.onChange("-8")
  save.opts.onClick()
  eq(wrote, false)
  local marked, notice = false, false
  for _, item in ipairs(items) do
    if item.kind == "text" and item.text:find("Not saved", 1, true) then notice = item.text end
    if item.kind == "text" and item.text:find("Thickness", 1, true) and item.opts then marked = true end
  end
  eq(notice, "Not saved. Bar / Layout & style / Thickness (px): Enter a whole number from 1 to 256.")
  eq(marked, true)
end

local function testSettingsReorderAndPersist()
  local Config = require("lib.config")
  local Settings = require("lib.settings")
  local mod = assert(require("lib.plugin").loadFile("plugins/settings/init.lua", "plugins/settings"))
  local prefsPath = "/tmp/ht-shell-test-reorder-" .. tostring(os.time()) .. ".tsv"
  os.remove(prefsPath)

  local _, prefs = Config.load("config.lua", prefsPath)
  local buttons = {}
  local function makeView()
    local v = {}
    function v:clear() buttons = {} end
    function v:text() end
    function v:separator() end
    function v:spacer() end
    function v:relayout() end
    function v:input() end
    function v:button(label, opts)
      buttons[#buttons + 1] = { label = label, opts = opts or {} }
    end
    function v:row() return makeView() end
    function v:column() return makeView() end
    function v:scroll() return makeView() end
    function v:split() return { left = makeView(), right = makeView() } end
    function v:select() end
    function v:swatch() return { set = function() end } end
    function v:form()
      local f = { width = 200 }
      function f:row() return { left = makeView(), right = makeView() } end
      function f:finish() end
      function f:getOffset() return 1 end
      return f
    end
    return v
  end

  local shell = {
    preferences = function() return prefs end,
    plugins = function() return { order = {}, byId = {} } end,
    saveSettings = function(values)
      local _, rev = Settings.read(prefs.path)
      local ok, err = Settings.commit(prefs, values, rev)
      if not ok then return nil, err end
      local _, nextPrefs = prefs.build(values)
      prefs = nextPrefs
      return true
    end,
    panel = { close = function() end },
  }

  local function findBtn(label)
    for _, b in ipairs(buttons) do
      if b.label == label or b.opts.actionLabel == label then return b end
    end
  end

  local function startLabels()
    local cols = Settings.arrange(prefs.entries,
      function(e) return (prefs.saved or {})[e.sectionId] or e.section end,
      function(e) return (prefs.saved or {})[e.orderId] or tostring(e.order) end)
    local out = {}
    for _, e in ipairs(cols.start) do out[#out + 1] = e.label end
    return out
  end

  local initial = startLabels()
  assert(#initial >= 3, "expected at least 3 widgets in start column")
  local firstLabel = initial[1]

  -- Open Settings, select first widget, click Down TWICE (even reusing the same callback).
  mod.panel.open(makeView(), shell)
  assert(findBtn(firstLabel), "first widget button missing").opts.onClick()
  local downBtn = assert(findBtn("Move widget down"), "Move widget down button missing")
  downBtn.opts.onClick()
  downBtn.opts.onClick()
  assert(findBtn("Save"), "Save button missing").opts.onClick()

  -- Verify saved order moved firstLabel to position 3.
  local afterSave = startLabels()
  eq(afterSave[3], firstLabel)

  -- Reopen Settings and verify the rendered buttons reflect the saved order, not config.lua order.
  mod.panel.open(makeView(), shell)
  local firstPos, secondPos, thirdPos
  for idx, b in ipairs(buttons) do
    if b.label == afterSave[1] and not firstPos then firstPos = idx end
    if b.label == afterSave[2] and not secondPos then secondPos = idx end
    if b.label == afterSave[3] and not thirdPos then thirdPos = idx end
  end
  assert(firstPos and secondPos and thirdPos and firstPos < secondPos and secondPos < thirdPos,
    "reopened Settings must preserve saved widget order")
  os.remove(prefsPath)
end

local function testModalHeaderClose()
  local Modal = require("lib.modal")
  local function element(kind)
    local el = { kind = kind, children = {} }
    function el:add_child(child) self.children[#self.children + 1] = child end
    function el:set_mouse_button(fn) self.click = fn end
    function el:set_receives_mouse(value) self.receivesMouse = value end
    function el:set_absolute_position(value) self.offset = value end
    function el:set_margin(value) self.margin = value end
    return setmetatable(el, { __index = function(_, key)
      if key == "commence" then return function() return el end end
      return function() return el end
    end })
  end
  local root = element("root")
  local ht = {
    color = function(...) return { ... } end,
    vec2 = function(x, y) return { x = x, y = y } end,
    dynamic_size = function(...) return { ... } end,
    font_size = function() end,
    HT_POSITION_FLAG_LEFT = 1, HT_POSITION_FLAG_RIGHT = 2, HT_POSITION_FLAG_VCENTER = 4,
    Animation = {},
  }
  for _, name in ipairs({ "Rectangle", "Null", "ColumnLayout", "Text", "Image", "Window" }) do
    ht[name .. "Builder"] = { begin = function()
      local el = element(name)
      if name == "Window" then function el:root() return root end end
      return el
    end }
  end

  local closes = 0
  local modal = Modal.new({ ht = ht }, { title = "Weather", on_close = function() closes = closes + 1 end })
  modal:open()
  local header = modal.card.children[1].children[1]
  local close = header.children[2]
  local offset = assert(rawget(close, "offset"), "close control needs a horizontal inset without shrinking its hit area")
  eq(offset.x, -Modal.THEME.pad)
  eq(offset.y, 0)
  eq(rawget(close, "margin"), nil)
  eq(close.receivesMouse, true)
  eq(#close.children, 1)
  eq(close.children[1].kind, "Image")
  close.click(1, true)
  eq(modal:isOpen(), true)
  close.click(1, false)
  eq(modal:isOpen(), false)
  eq(closes, 1)
end

local function testModalInputSizing()
  local f = assert(io.open("lib/modal.lua", "rb"))
  local src = f:read("*a")
  f:close()
  local inputFn = src:match("function Modal%.input.-\nfunction Modal%.slider") or ""
  assert(inputFn:find(":size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_ABSOLUTE, 1, h))", 1, true),
    "Modal.input must size its textbox at the absolute control height")
  assert(not inputFn:find("ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT", 1, true),
    "a percent-height textbox crashes hyprtoolkit's async postTexLoad callback")
end

local function testColorRoles()
  local colors = require("colors")
  for k, v in pairs(colors) do
    assert(type(v) == "string" and v:match("^#%x%x%x%x%x%x%x?%x?$"),
      "colors." .. tostring(k) .. " must be a flat hex string")
  end
  local function differs(a, b, what)
    assert(a ~= b, what .. " must not share a fill")
  end
  differs(colors.surface, colors.bg, "surface/bg")
  differs(colors.bg_deep, colors.bg, "bg_deep/bg")
  differs(colors.hover, colors.surface, "hover/surface")
  differs(colors.pressed, colors.hover, "pressed/hover")
  differs(colors.accent_bg, colors.surface, "accent_bg/surface")
  differs(colors.error, colors.accent, "error text/accent chrome")
  differs(colors.fg_secondary, colors.fg, "fg_secondary/fg")
  differs(colors.fg_muted, colors.fg_secondary, "fg_muted/fg_secondary")
  differs(colors.on_accent, colors.accent, "on_accent/accent")
  differs(colors.success, colors.error, "success/error")

  -- Enforce: zero hardcoded hex/ht.color literals outside colors.lua (and util.hex),
  -- and every colors.<key> reference must exist in colors.lua.
  local p = assert(io.popen("find config.lua test-config.lua main.lua lib plugins -name '*.lua' | sort"))
  for path in p:lines() do
    local f = assert(io.open(path, "rb"))
    local src = f:read("*a")
    f:close()
    local checkSrc = path == "lib/screenshot.lua"
      and src:gsub("Screenshot%.INKS%s*=%s*%b{}", "") or src
    assert(not checkSrc:match('["\']#%x%x%x+["\']'),
      "hardcoded hex color in " .. path)
    if path ~= "lib/util.lua" then
      assert(not src:match("ht%.color%("),
        "hardcoded ht.color(...) in " .. path)
    end
    for prefix, ref in src:gmatch("([^.%w_])(colors%.[%w_%.]+)") do
      if ref ~= "colors.lua" then
        local key = ref:sub(8)
        assert(colors[key] ~= nil, "unknown color variable " .. ref .. " in " .. path)
      end
    end
  end
  p:close()
end

local function testRounding()
  local theme = require("lib.theme")
  eq(theme.from({ rounding = 11 }), 11)
  eq(theme.from({ style = { rounding = 2 } }), theme.DEFAULT)
  eq(theme.from(nil), theme.DEFAULT)
  local Settings = require("lib.settings")
  local model = Settings.model({
    rounding = 8, bar = {}, style = {}, events = {},
    layout = { start = {}, center = {}, ["end"] = {} },
  }, {})
  assert(model.fieldById["rounding"], "corner radius needs one Settings field")
  assert(not model.fieldById["bar.rounding"] and not model.fieldById["style.rounding"],
    "corner radius must not have per-section Settings fields")
end

local function testFonts()
  local Fonts = require("lib.fonts")
  local parsed = Fonts.parse("DejaVu Sans,DejaVu Sans Mono\nLiberation Serif\nDejaVu Sans\n")
  eq(#parsed, 3)
  eq(parsed[1], "DejaVu Sans")
  eq(parsed[2], "DejaVu Sans Mono")
  eq(parsed[3], "Liberation Serif")
  local util = require("lib.util")
  local capture = util.capture
  util.capture = function() return "DejaVu Sans,DejaVu Sans Mono\nLiberation Serif\n" end
  Fonts.invalidate()
  local hits = Fonts.match("deja")
  eq(#hits, 2)
  eq(hits[1], "DejaVu Sans")
  eq(#Fonts.match("sans", 1), 1)
  util.capture = capture
  Fonts.invalidate()
end

local function testFontPicker()
  local Config = require("lib.config")
  local mod = assert(require("lib.plugin").loadFile("plugins/settings/init.lua", "plugins/settings"))
  local configPath, prefsPath = os.tmpname(), os.tmpname()
  os.remove(prefsPath)
  local file = assert(io.open(configPath, "w"))
  assert(file:write("return {}\n")); assert(file:close())
  local _, prefs = Config.load(configPath, prefsPath)
  local buttons, inputs = {}, {}
  local function makeView()
    local v = {}
    function v:clear() end
    function v:text() end
    function v:separator() end
    function v:spacer() end
    function v:relayout() end
    function v:scroll() return makeView() end
    function v:button(label, opts)
      local item = { label = label, opts = opts or {} }
      buttons[#buttons + 1] = item
      return item
    end
    function v:input(opts)
      local item = { opts = opts or {} }
      inputs[#inputs + 1] = item
      return item
    end
    function v:split() return { left = makeView(), right = makeView() } end
    function v:row() return makeView() end
    function v:column() return makeView() end
    function v:select() end
    function v:swatch() return { set = function() end } end
    function v:form(opts)
      local form = { width = opts and opts.width or 200 }
      function form:row() return { left = makeView(), right = makeView() } end
      function form:finish() end
      function form:getOffset() return 1 end
      function form:reveal() end
      return form
    end
    return v
  end
  local function lastButton(label)
    for i = #buttons, 1, -1 do if buttons[i].label == label then return buttons[i] end end
  end
  local function lastInput(placeholder)
    for i = #inputs, 1, -1 do if inputs[i].opts.placeholder == placeholder then return inputs[i] end end
  end
  local saved, closed = nil, 0
  local shell = {
    preferences = function() return prefs end,
    plugins = function() return { order = {}, byId = {} } end,
    saveSettings = function(values) saved = values; return true end,
    panel = { close = function() closed = closed + 1 end },
    fonts = {
      list = function()
        return { "DejaVu Sans Mono", "DejaVu Sans", "DejaVu Serif", "Liberation Sans" }
      end,
    },
  }
  mod.panel.open(makeView(), shell)
  lastButton("Appearance").opts.onClick()
  local browse = lastButton("Browse")
  assert(browse, "font field needs a browse button")
  browse.opts.onClick()
  local search = lastInput("Search fonts")
  assert(search, "font picker needs a search field")
  buttons, inputs = {}, {}
  search.opts.onChange("deja")
  assert(lastButton("DejaVu Sans"))
  assert(lastButton("DejaVu Sans Mono"))
  assert(not lastButton("Liberation Sans"))
  lastButton("DejaVu Sans").opts.onClick()
  local function closeButton()
    local button = assert(lastButton(""))
    eq(button.opts.icon, "svg:close")
    return button
  end
  closeButton().opts.onClick()
  eq(closed, 0)
  assert(lastButton("Discard & close"), "dirty Settings must prompt before closing")
  lastButton("Keep editing").opts.onClick()
  lastButton("Save").opts.onClick()
  closeButton().opts.onClick()
  eq(closed, 1)
  eq(saved["font.family"], "DejaVu Sans")
  os.remove(configPath); os.remove(prefsPath)
end

local function testWidgetClickActions()
  local Widget = require("lib.widget")
  local Plugin = require("lib.plugin")
  local spawned = {}
  local origSpawn = util.spawn
  util.spawn = function(cmd) spawned[#spawned + 1] = cmd end

  local ht = {
    color = function(...) return { ... } end,
    dynamic_size = function() end,
    Animation = {},
    HT_POSITION_FLAG_VCENTER = 1,
    HT_POSITION_FLAG_HCENTER = 2,
  }
  local function builder()
    local b, el = {}, {}
    function b:color(fn) el.color = fn; return self end
    function b:commence() return el end
    function el:rebuild() return b end
    for _, k in ipairs({ "size", "rounding", "gap", "text", "font_size", "async", "data" }) do
      b[k] = function() return b end
    end
    for _, k in ipairs({ "set_position_mode", "set_position_flag", "add_child", "clear_children",
                         "animate_color", "set_receives_mouse", "set_mouse_enter", "set_mouse_leave",
                         "set_mouse_move", "set_mouse_button", "set_mouse_axis", "set_tooltip" }) do
      el[k] = function() end
    end
    function el:size() return { x = 60, y = 24 } end
    return b
  end
  ht.RectangleBuilder = { begin = builder }
  ht.RowLayoutBuilder = { begin = builder }
  ht.ColumnLayoutBuilder = { begin = builder }
  ht.TextBuilder = { begin = builder }
  ht.ImageBuilder = { begin = builder }

  local calls = {}
  local mediaPlugin = assert(loadfile("plugins/media/init.lua"))()
  local mediaMod = Plugin.widgetOf(mediaPlugin)
  local otherPlugin = {
    api = 1,
    actions = {
      ping = function(_, output) calls[#calls + 1] = "other.ping:" .. tostring(output) end,
    },
  }
  local shell = {
    media = {
      get = function() return { players = {}, active = nil } end,
      subscribe = function() return function() end end,
      next = function() calls[#calls + 1] = "media.next" end,
      playPause = function() calls[#calls + 1] = "media.playPause" end,
      previous = function() calls[#calls + 1] = "media.previous" end,
      stop = function() calls[#calls + 1] = "media.stop" end,
    },
    panel = {
      toggle = function(id) calls[#calls + 1] = "panel:" .. id end,
    },
    icons = require("lib.bar_icons"),
  }
  local ctx = {
    ht = ht,
    style = { padding = 4 },
    events = { double_click_ms = 300, double_click_slop = 6, scroll_step = 15, scroll_reset_ms = 250 },
  }
  local bar = {
    ctx = ctx,
    port = "DP-1",
    output = "DP-1",
    vertical = false,
    relayout = function() end,
    app = {
      shell = shell,
      plugins = { byId = { media = mediaPlugin, other = otherPlugin } },
    },
  }

  local w = Widget.new(bar, {
    name = "media",
    widget = "media",
    on = {
      left_click = "action:next",
      right_click = "action:play_pause",
      middle_click = "none",
    },
  }, mediaMod)
  w:emit("left_click", { button = "left" })
  w:emit("right_click", { button = "right" })
  w:emit("middle_click", { button = "middle" })
  eq(#calls, 2)
  eq(calls[1], "media.next")
  eq(calls[2], "media.playPause")
  eq(#spawned, 0)

  -- Cross-plugin action, cmd: prefix, plain command, empty string fallback, unknown action
  local w2 = Widget.new(bar, {
    name = "media",
    widget = "media",
    on = {
      left_click = "",
      right_click = "action:other.ping",
      middle_click = "cmd:echo hi",
    },
  }, mediaMod)
  calls, spawned = {}, {}
  w2:emit("left_click", { button = "left" })
  w2:emit("right_click", { button = "right" })
  w2:emit("middle_click", { button = "middle" })
  eq(calls[1], "panel:media")
  eq(calls[2], "other.ping:DP-1")
  eq(spawned[1], "echo hi")

  local w3 = Widget.new(bar, {
    name = "media",
    widget = "media",
    on = {
      left_click = "pavucontrol",
      right_click = "action:nonexistent",
    },
  }, mediaMod)
  spawned = {}
  local logStart = #logs
  w3:emit("left_click", { button = "left" })
  w3:emit("right_click", { button = "right" })
  eq(spawned[1], "pavucontrol")
  eq(#spawned, 1)
  assert(#logs > logStart and logs[#logs]:find("unknown action", 1, true), "unknown action should warn")

  util.spawn = origSpawn
end

local function testClickActionSettings()
  local Config = require("lib.config")
  local Settings = require("lib.settings")
  local mod = assert(require("lib.plugin").loadFile("plugins/settings/init.lua", "plugins/settings"))
  local configPath, prefsPath = os.tmpname(), os.tmpname()
  os.remove(prefsPath)
  local file = assert(io.open(configPath, "w"))
  assert(file:write([[
return {
  layout = {
    start = { "media" },
    center = {},
    ["end"] = {
      { "clock", on = { right_click = function() return "lua-cb" end } },
    },
  },
}
]]))
  assert(file:close())

  local _, prefs = Config.load(configPath, prefsPath)
  local leftField = prefs.fieldById["widget.media.1.options.on.left_click"]
  local rightField = prefs.fieldById["widget.media.1.options.on.right_click"]
  local clockRight = prefs.fieldById["widget.clock.1.options.on.right_click"]
  assert(leftField and rightField and clockRight, "click action fields must exist")
  eq(leftField.rule.allowCustom, true)
  eq(clockRight.base, "")

  local hasNext, hasPlayPause, hasNone = false, false, false
  for _, c in ipairs(leftField.rule.choices) do
    if c[1] == "action:next" then hasNext = true end
    if c[1] == "action:play_pause" then hasPlayPause = true end
    if c[1] == "none" then hasNone = true end
  end
  assert(hasNext and hasPlayPause and hasNone, "media click choices must include next, play_pause, and none")

  -- Commit presets + custom command and reload
  local _, rev = Settings.read(prefsPath)
  local values = {
    ["widget.media.1.options.on.left_click"] = "action:next",
    ["widget.media.1.options.on.right_click"] = "action:play_pause",
    ["widget.clock.1.options.on.left_click"] = "gnome-calendar",
  }
  assert(Settings.commit(prefs, values, rev))
  local reloaded = Config.load(configPath, prefsPath)
  eq(reloaded.layout.start[1].on.left_click, "action:next")
  eq(reloaded.layout.start[1].on.right_click, "action:play_pause")
  eq(reloaded.layout["end"][1].on.left_click, "gnome-calendar")
  eq(type(reloaded.layout["end"][1].on.right_click), "function")

  -- Exercise Settings UI dropdown + custom command input
  os.remove(prefsPath)
  local _, uiPrefs = Config.load(configPath, prefsPath)
  local buttons, inputs, selects = {}, {}, {}
  local function makeView()
    local v = {}
    function v:clear() selects = {} end
    function v:text() end
    function v:icon() end
    function v:separator() end
    function v:spacer() end
    function v:relayout() end
    function v:scroll() return makeView() end
    function v:button(label, opts)
      local item = { label = label, opts = opts or {} }
      buttons[#buttons + 1] = item
      return item
    end
    function v:select(items, opts)
      selects[#selects + 1] = { items = items, opts = opts }
    end
    function v:input(opts)
      local item = { opts = opts or {} }
      inputs[#inputs + 1] = item
      return item
    end
    function v:split() return { left = makeView(), right = makeView() } end
    function v:row() return makeView() end
    function v:column() return makeView() end
    function v:swatch() return { set = function() end } end
    function v:form(opts)
      local form = { width = opts and opts.width or 200 }
      function form:row() return { left = makeView(), right = makeView() } end
      function form:finish() end
      function form:getOffset() return 1 end
      function form:reveal() end
      return form
    end
    return v
  end
  local function findButton(label)
    for i = #buttons, 1, -1 do if buttons[i].label == label then return buttons[i] end end
  end
  local function choose(select, label)
    for _, item in ipairs(select.items) do
      if item.label == label then select.opts.onChange(item.value); return end
    end
    error("Missing click action: " .. label)
  end
  local function findInput(placeholder)
    for i = #inputs, 1, -1 do if inputs[i].opts.placeholder == placeholder then return inputs[i] end end
  end
  local saved
  local shell = {
    preferences = function() return uiPrefs end,
    plugins = function() return { order = {}, byId = {} } end,
    saveSettings = function(v) saved = v; return true end,
    panel = { close = function() end },
  }
  mod.panel.open(makeView(), shell)
  local widgetsPage = findButton("Widget settings")
  buttons, inputs = {}, {}
  widgetsPage.opts.onClick()
  local mediaBtn = findButton("Media")
  buttons, inputs = {}, {}
  mediaBtn.opts.onClick()
  assert(#selects >= 3 and selects[1].opts.value == "" and selects[2].opts.value == "",
    "Media click actions should default to Default")
  assert(not findButton("Next track"), "options must not be form buttons")
  buttons, inputs = {}, {}
  choose(selects[1], "Next track")
  buttons, inputs = {}, {}
  choose(selects[2], "Custom command…")
  local cmdInput = findInput("Shell command (e.g. pavucontrol)")
  assert(cmdInput, "Custom command input should render")
  cmdInput.opts.onChange("playerctl play-pause")
  findButton("Save").opts.onClick()
  eq(saved["widget.media.1.options.on.left_click"], "action:next")
  eq(saved["widget.media.1.options.on.right_click"], "playerctl play-pause")

  os.remove(configPath); os.remove(prefsPath)
end
local function testIconPicker()
  local Config = require("lib.config")
  local icons = require("lib.bar_icons")
  local mod = assert(require("lib.plugin").loadFile("plugins/settings/init.lua", "plugins/settings"))
  local configPath = os.tmpname() .. ".lua"
  local prefsPath = os.tmpname() .. ".tsv"
  local file = assert(io.open(configPath, "w"))
  assert(file:write("return {}\n")); assert(file:close())
  local _, prefs = Config.load(configPath, prefsPath)

  -- Validate icon? rule: accepts stock svg:<name>, Nerd glyphs, file paths; rejects unknown svg:<name>.
  local ok1 = prefs.validate({ ["widget.launcher.1.options.label"] = "svg:rocket" })
  assert(ok1 == true)
  local ok2 = prefs.validate({ ["widget.clock.1.options.icon"] = icons.nerdList()[1].glyph })
  assert(ok2 == true)
  local ok3 = prefs.validate({ ["widget.title.1.options.icon"] = "~/icons/custom.svg" })
  assert(ok3 == true)
  local showAppIcon = "widget.title.1.options.show_app_icon"
  local appIconField = assert(prefs.fieldById[showAppIcon])
  eq(appIconField.rule, "boolean")
  eq(appIconField.base, "false")
  local enabled = prefs.build({ ["widget.title.1.section"] = "center", [showAppIcon] = "true" })
  eq(enabled.layout.center[1].show_app_icon, true)
  local ok4 = prefs.validate({ ["widget.launcher.1.options.label"] = "svg:definitely_not_real_icon" })
  assert(not ok4, "unknown svg:<name> must fail validation")

  -- All icon-bearing widgets expose icon? fields (including clock, title, prayers, control_center).
  for _, id in ipairs({
    "widget.launcher.1.options.label",
    "widget.control_center.1.options.label",
    "widget.clock.1.options.icon",
    "widget.title.1.options.icon",
    "widget.prayers.1.options.icon",
    "widget.network.1.options.icons.wifi",
    "widget.media.1.options.icons.music",
  }) do
    local f = prefs.fieldById[id]
    assert(f and f.rule == "icon?", "expected icon? field for " .. id)
  end

  local buttons, inputs = {}, {}
  local function makeView()
    local v = {}
    function v:clear() end
    function v:text() end
    function v:icon() end
    function v:separator() end
    function v:spacer() end
    function v:relayout() end
    function v:scroll() return makeView() end
    function v:button(label, opts)
      local item = { label = label, opts = opts or {} }
      buttons[#buttons + 1] = item
      return item
    end
    function v:input(opts)
      local item = { opts = opts or {} }
      inputs[#inputs + 1] = item
      return item
    end
    function v:split() return { left = makeView(), right = makeView() } end
    function v:row() return makeView() end
    function v:column() return makeView() end
    function v:select() end
    function v:swatch() return { set = function() end } end
    function v:form(opts)
      local form = { width = opts and opts.width or 200 }
      function form:row() return { left = makeView(), right = makeView() } end
      function form:finish() end
      function form:getOffset() return 1 end
      function form:reveal() end
      return form
    end
    return v
  end
  local function lastButton(label)
    for i = #buttons, 1, -1 do if buttons[i].label == label then return buttons[i] end end
  end
  local function findButtonMatch(pat)
    for i = #buttons, 1, -1 do
      if type(buttons[i].label) == "string" and buttons[i].label:find(pat, 1, true) then return buttons[i] end
    end
  end
  local function lastInput(placeholder)
    for i = #inputs, 1, -1 do if inputs[i].opts.placeholder == placeholder then return inputs[i] end end
  end

  local saved
  local shell = {
    icons = icons,
    preferences = function() return prefs end,
    plugins = function() return { order = {}, byId = {} } end,
    saveSettings = function(values) saved = values; return true end,
    panel = { close = function() end },
  }
  mod.panel.open(makeView(), shell)
  lastButton("Widget settings").opts.onClick()
  lastButton("App launcher").opts.onClick()
  local pick = lastButton("Pick")
  assert(pick, "icon field needs a Pick button")
  pick.opts.onClick()
  local search = lastInput("Search SVG icons...")
  assert(search, "icon picker needs SVG search input")
  buttons, inputs = {}, {}
  search.opts.onChange("rocket")
  local rocketBtn = lastButton("Rocket")
  assert(rocketBtn and rocketBtn.opts.icon == icons.rocket)
  rocketBtn.opts.onClick()
  lastButton("Save").opts.onClick()
  eq(saved["widget.launcher.1.options.label"], "svg:rocket")

  -- Switch to Nerd tab and pick NixOS icon.
  lastButton("Pick").opts.onClick()
  lastButton("Nerd").opts.onClick()
  local nerdSearch = lastInput("Search Nerd Font icons...")
  assert(nerdSearch, "icon picker needs Nerd search input")
  buttons, inputs = {}, {}
  nerdSearch.opts.onChange("nixos")
  local nixBtn = findButtonMatch("NixOS")
  assert(nixBtn, "Nerd search should match NixOS")
  nixBtn.opts.onClick()
  lastButton("Save").opts.onClick()
  eq(saved["widget.launcher.1.options.label"], utf8.char(0xf313))

  os.remove(configPath); os.remove(prefsPath)
end
testWidgetClickActions()
testClickActionSettings()
testFonts()
testFontPicker()
testIconPicker()
testRounding()
testColorRoles()
testModalHeaderClose()
testModalInputSizing()
testSettingsWindow()
testSettingsReorderAndPersist()
testTriggers()
testPower()
testBrightness()
dofile("tests/screenshot.lua")
dofile("tests/settings_colors.lua")
dofile("tests/system_feedback.lua")
print("ht-shell tests passed")
