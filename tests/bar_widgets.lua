-- Run from the project root with Lua 5.4+.
local icons = require("lib.bar_icons")
local colors = require("colors")

assert(icons.pick({ on = "BT" }, "on", "bluetooth") == "BT")
assert(icons.pick({}, "on", "bluetooth") == icons.bluetooth)
local svg = icons.svg(icons.bluetooth, colors.fg, 16)
assert(svg:find('width="16"', 1, true) and svg:find(colors.fg, 1, true))
assert(icons.svg(icons.bluetooth, colors.fg, 16) == svg)

local Widget = require("lib.widget")
local function builder(kind)
  return { begin = function()
    local el = { kind = kind, children = {} }
    function el:add_child(child) table.insert(self.children, child) end
    function el:set_position_flag(flag) self.flag = flag end
    function el:set_text(value) self.value = value end
    local b = {}
    for _, k in ipairs({ "size", "gap", "color", "font_size" }) do b[k] = function() return b end end
    function b:text(value) el.value = value; return b end
    function b:async(flag) el.async = flag; return b end
    function b:data(data) el.data = data; return b end
    function b:commence() return el end
    return b
  end }
end
local ht = {
  ImageBuilder = builder("image"), TextBuilder = builder("text"),
  RowLayoutBuilder = builder("row"), ColumnLayoutBuilder = builder("column"),
  HT_POSITION_FLAG_VCENTER = 1, HT_POSITION_FLAG_HCENTER = 2,
  dynamic_size = function() end, color = function() end, font_size = function() end,
}
local layouts = 0
local widget = setmetatable({
  ctx = { ht = ht }, style = { fg = colors.fg }, padding = 6,
  setContent = function(self, content) self.content = content; layouts = layouts + 1 end,
  onContentChanged = function() layouts = layouts + 1 end,
}, { __index = Widget })
local label = widget:iconLabel()
label:set(icons.battery, "10%")
local row = widget.content
assert(row.kind == "row" and row.children[1].kind == "image" and row.children[2].value == "10%")
assert(row.children[1].flag == ht.HT_POSITION_FLAG_VCENTER)
label:set(icons.battery, "10%")
assert(layouts == 1)
label:set(icons.battery, "9%")
assert(widget.content == row and layouts == 2 and row.children[2].value == "9%")
label:set(icons.battery, "9%", colors.warning)
assert(widget.content ~= row and widget.content.children[1].data:find(colors.warning, 1, true))
label:set(nil)
assert(widget.content == nil and widget.padding == 0)
widget.vertical = true
label:set("BAT", "9%")
assert(widget.content.kind == "column" and widget.padding == 6)
assert(widget.content.children[1].value == "BAT")
assert(widget.content.children[2].flag == ht.HT_POSITION_FLAG_HCENTER)
widget.opts = { show_icon = false }
local verticalTextOnly = widget:iconLabel()
verticalTextOnly:set(icons.battery, "9%")
local batteryText = widget.content
assert(batteryText.kind == "text" and batteryText.value == "9%" and widget.padding == 6)
verticalTextOnly:set(icons.battery, "8%")
assert(widget.content == batteryText and batteryText.value == "8%")
verticalTextOnly:set(icons.battery)
assert(widget.content == nil and widget.padding == 0)
widget.opts, widget.padding = nil, 6
assert(require("lib.util").truncate("أبجد", 3) == "أب…")

-- Check the public setup/subscription seam, without a compositor or D-Bus.
local function pluginWidget(name)
  local plugin = require("lib.plugin")
  local dir = "plugins/" .. name
  return plugin.widgetOf(assert(plugin.loadFile(dir .. "/init.lua", dir)))
end
local function reactive(name, service, api, override)
  local mod = pluginWidget(name)
  local util = require("lib.util")
  local w = {
    shell = {
      icons = icons,
      text = { truncate = util.truncate, formatClock = util.formatClock },
      [service] = api or {},
    },
    opts = util.merge(mod.defaults, override),
    iconLabel = function(self) return { set = function(_, ...)
      self.presentation = table.pack(...)
    end } end,
    bindIconLabel = Widget.bindIconLabel,
    subscribe = function(self, _, fn) self.update = function(st) fn(self, st) end end,
    setSelected = function(self, selected) self.selected = selected end,
  }
  mod.setup(w)
  return w
end
local vol = reactive("volume", "audio")
vol.update({ available = true, sink = { percent = 75 } })
assert(vol.presentation[1] == icons.volume_high and vol.presentation[2] == "75%")
vol.update({ available = true, sink = { percent = 75, muted = true } })
assert(vol.presentation[1] == icons.volume_off and vol.presentation[2] == nil and vol.selected)
local net = reactive("network", "network", nil, { show_ssid = false, icons = { wifi = "Custom" } })
net.update({ connected = true, primary = { type = "wifi", ssid = "Network", signal = 52 } })
assert(net.presentation[1] == "Custom" and net.presentation[2] == "52%")
net.update({ connected = false })
assert(net.presentation[1] == icons.wifi_off and net.presentation[3] == colors.fg_muted)
-- The real widget subscription seam must switch live feeds, not just its label.
do
  local mod = pluginWidget("network")
  local st = { connected = true, primary = { type = "wifi", ssid = "Network", signal = 52 } }
  local callbacks = {}
  local function subscribe(kind)
    return function(fn)
      assert(next(callbacks) == nil, "only one active network subscription per widget")
      callbacks[kind] = fn
      fn(st)
      return function() callbacks[kind] = nil end
    end
  end
  local w = setmetatable({
    alive = true, unsubs = {}, opts = { show_signal = false, show_speed = true },
    shell = { icons = icons, network = {
      subscribe = subscribe("status"), subscribeRates = subscribe("rates"),
      formatRate = function(n) return n .. "B/s" end,
    } },
    iconLabel = function(self)
      return { set = function(_, ...) self.presentation = table.pack(...) end }
    end,
  }, { __index = Widget })
  mod.setup(w)
  assert(callbacks.rates and not callbacks.status, "speed mode subscribes to live rates")
  assert(w.presentation[1] == icons.wifi and w.presentation[2] == "Network ↓… ↑…")
  st.rates_available, st.rx_rate, st.tx_rate = true, 123, 45
  callbacks.rates(st)
  assert(w.presentation[2] == "Network ↓123B/s ↑45B/s")
  w.opts.show_signal = true
  callbacks.rates(st)
  assert(w.presentation[2] == "Network 52% ↓123B/s ↑45B/s")
  st.primary = { type = "ethernet" }
  callbacks.rates(st)
  assert(w.presentation[1] == icons.ethernet and w.presentation[2] == "↓123B/s ↑45B/s")
  callbacks.rates({ connecting = true })
  assert(w.presentation[2] == "…")
  callbacks.rates({ connected = false })
  assert(w.presentation[1] == icons.wifi_off and w.presentation[2] == nil)
  mod.on.right_click(w)
  assert(callbacks.status and not callbacks.rates and w.presentation[2] == nil)
  mod.on.right_click(w)
  assert(callbacks.rates and w.presentation[2] == "↓123B/s ↑45B/s")
  assert(#w.unsubs == 1, "toggles must not accumulate teardown callbacks")
  w.unsubs[1]() -- Invoked by Widget:destroy.
  assert(next(callbacks) == nil)
end
local bt = reactive("bluetooth", "bluetooth", nil, { hide_when_off = true })
bt.update({ available = true, powered = false })
assert(bt.presentation[1] == nil)
bt.update({ available = true, powered = true, connected = {{ name = "Device", battery = 88 }} })
assert(bt.presentation[1] == icons.bluetooth_connected and bt.presentation[2] == "Device 88%")
local notif = reactive("notifications", "notifications")
notif.update({ available = true, unread = 3, dnd = true })
assert(notif.presentation[1] == icons.bell_off and notif.presentation[2] == "3" and notif.selected)
local weather = reactive("weather", "weather", { formatTemp = function(n) return n .. "°C" end })
weather.update({ready = true, current = { key = "clear_night", temp_c = 17 }})
assert(weather.presentation[1] == icons.moon and weather.presentation[2] == "17°C")
weather.update({error = "offline"})
assert(weather.presentation[1] == icons.cloud and weather.presentation[3] == colors.warning)
for _, name in ipairs({ "power", "reboot", "logout", "hibernate" }) do
  local s = icons.svg(icons[name], colors.fg, 24)
  assert(s and s:find("viewBox=\"0 0 24 24\"", 1, true), "missing icon: " .. name)
end
local powerMod = pluginWidget("power")
local powerCalls = {}
local powerW = {
  shell = { icons = icons },
  opts = require("lib.util").merge(powerMod.defaults),
  action = function(self, name)
    if name == "toggle" then powerCalls[#powerCalls + 1] = "toggle:" .. self.bar.output
    elseif name == "lock" then powerCalls[#powerCalls + 1] = "lock" end
  end,
  bar = { output = "out1", app = {} },
  iconOrText = Widget.iconOrText,
  icon = function(_, i) return { icon = i } end,
  text = function(_, value) return { value = value } end,
  setContent = function(self, c) self.content = c end,
}
powerMod.setup(powerW)
assert(powerW.content.icon == icons.power)
powerMod.on.left_click(powerW)
powerMod.on.right_click(powerW)
assert(powerCalls[1] == "toggle:out1" and powerCalls[2] == "lock")
for name, pair in pairs({
  launcher = {"apps", "Apps"}, power = {"power", "Power"}, lock = {"lock", "Lock"},
  control_center = {"sliders", "Controls"}, screenshot = {"camera", "Screenshot"},
  emoji = {"smile", "Emoji"}, wallpaper = {"picture", "Wallpaper"},
}) do
  local mod = pluginWidget(name)
  powerW.opts = { label = icons[pair[1]] }
  mod.setup(powerW)
  assert(powerW.content.icon == icons[pair[1]], name)
  powerW.opts.show_icon = false
  mod.setup(powerW)
  assert(powerW.content.value == pair[2] and not powerW.content.icon, name)
end
local trayWidget = setmetatable({
  opts = {show_icon = false}, ctx = {ht = ht}, style = {fg = colors.fg},
}, {__index = Widget})
assert(trayWidget:trayIcon({title = "Example", iconPath = "/tmp/example.svg"}).value == "E")
local textBt = reactive("bluetooth", "bluetooth", nil, {show_icon = false, hide_when_off = true})
textBt.update({available = true, powered = true, connected = {}})
assert(textBt.presentation[2] == "Bluetooth")
textBt.update({available = true, powered = false})
assert(textBt.presentation[1] == nil and textBt.presentation[2] == nil)

local shownDisplay
local bri = reactive("brightness", "brightness", {
  controlDisplay = function() return shownDisplay end,
})
shownDisplay = { percent = 85 }
bri.update({ available = true })
assert(bri.presentation[1] == icons.brightness_high and bri.presentation[2] == "85%")
shownDisplay.percent = 50
bri.update({ available = true })
assert(bri.presentation[1] == icons.brightness_mid and bri.presentation[2] == "50%")
shownDisplay.percent = 15
bri.update({ available = true })
assert(bri.presentation[1] == icons.brightness_low and bri.presentation[2] == "15%")
bri.update({ available = false })
assert(bri.presentation[1] == icons.brightness_low and bri.presentation[3] == colors.fg_muted)
local syncTxt = widget:text("1", { async = false })
assert(syncTxt.value == "1" and syncTxt.async == false)
local wsMod = pluginWidget("workspaces")
assert(wsMod.defaults.animate == false)
local wsItems, wsTexts = {}, {}
local wsW = {
  output = "eDP-1",
  shell = { hypr = {} },
  opts = require("lib.util").merge(wsMod.defaults, { tooltips = true }),
  items = wsItems,
  clearItems = function(self) for i = #self.items, 1, -1 do self.items[i] = nil end end,
  box = function() return { children = {}, add_child = function(self, c) self.children[#self.children + 1] = c end } end,
  text = function(_, s, o) local t = { text = s, async = o and o.async }; wsTexts[#wsTexts + 1] = t; return t end,
  item = function(self, o)
    local it = { data = o.data, selected = o.selected, animate = o.animate, content = o.content, el = o,
      padding = o.padding, tooltip = o.tooltip }
    function it:setPadding(px)
      if self.padding == px then return false end
      self.padding = px
      return true
    end
    function it:setTooltip(text) self.tooltip = text end
    function it:setSelected(on, color) self.selected, self.statusColor = on, color end
    self.items[#self.items + 1] = it
    return it
  end,
  relayout = function(self) self.layouts = (self.layouts or 0) + 1 end,
  setContent = function(self, c) self.content = c end,
  subscribe = function(self, _, fn) self.update = function(st) fn(self, st) end end,
}
wsMod.setup(wsW)
local wsState = {
  active = { ["eDP-1"] = 2 },
  workspaces = {
    { id = 1, name = "1", monitor = "eDP-1", windows = 1 },
    { id = 2, name = "2", monitor = "eDP-1", windows = 0 },
    { id = 3, name = "3", monitor = "HDMI-A-3", windows = 1, urgent = true },
  },
}
wsW.update(wsState)
assert(#wsItems == 2)
assert(wsItems[1].animate == false and wsItems[1].selected == false and wsItems[1].content.async == false)
assert(wsItems[2].animate == false and wsItems[2].selected == true and wsItems[2].content.async == false)

local first, second = wsItems[1], wsItems[2]
assert(first.statusColor == colors.surface and second.statusColor == nil)
assert(first.padding == second.padding and not wsW.layouts)
wsW.opts.active_extra_padding = 6
wsState.workspaces[1].urgent = true
wsState.workspaces[1].has_fullscreen = true
wsState.workspaces[1].windows = 2
wsW.update(wsState)
assert(first.statusColor == colors.danger and first.tooltip == "2 windows · Urgent")
assert(second.padding == first.padding + 6 and wsW.layouts == 1)

wsState.workspaces[1].urgent = false
wsW.update(wsState)
assert(first.statusColor == colors.hover and wsW.layouts == 1)
wsState.active["eDP-1"] = 1
wsW.update(wsState)
assert(wsItems[1] == first and wsItems[2] == second and #wsTexts == 2)
assert(first.selected and first.statusColor == nil and first.padding == second.padding + 6)
assert(not second.selected and second.statusColor == nil and second.tooltip == "0 windows · Empty")
assert(wsW.layouts == 2) -- both chips resize in a single relayout


-- Window title: switching windows must show the new title on the same frame,
-- not after hyprtoolkit's idle-based async text draw-in. The flag is set once
-- on the text element, so later set_text() calls stay synchronous too.
local titleLabel = widget:iconLabel({ async = false })
titleLabel:set(nil, "Terminal")
assert(widget.content.async == false and widget.content.value == "Terminal")
titleLabel:set(nil, "Browser")
assert(widget.content.async == false and widget.content.value == "Browser")
local titleMod = pluginWidget("title")
assert(titleMod.defaults.async == false and titleMod.defaults.animate == false)
assert(type(titleMod.defaults.max_width) == "number" and titleMod.defaults.max_width > 0)

-- Fixed-width iconLabel avoids relayouts and element rebuilds on updates.
local fixedHt = {
  NullBuilder = { begin = function()
    local el = { kind = "null", children = {} }
    function el:add_child(child) table.insert(self.children, child) end
    function el:remove_child(child)
      for i, item in ipairs(self.children) do
        if item == child then table.remove(self.children, i); return end
      end
    end
    local function makeBuilder()
      local b = {}
      function b:size(sz) el.sizeSpec = sz; return b end
      function b:commence() return el end
      return b
    end
    function el:rebuild() return makeBuilder() end
    return makeBuilder()
  end },
  ImageBuilder = { begin = function()
    local el = { kind = "image", children = {} }
    function el:set_position_mode(m) self.posMode = m end
    function el:set_position_flag(f) self.posFlag = f end
    function el:set_absolute_position(p) self.absPos = p end
    function el:set_opacity(o) self.opacity = o end
    local b = {}
    for _, k in ipairs({ "data", "fit_mode", "icon", "path" }) do
      b[k] = function(_, value) el[k] = value; return b end
    end
    function b:size(value) el.sizeSpec = value; return b end
    function b:commence() return el end
    return b
  end },
  TextBuilder = { begin = function()
    local el = { kind = "text", children = {}, w = 80 }
    function el:set_text(v) self.value = v end
    function el:set_position_mode(m) self.posMode = m end
    function el:set_position_flag(f) self.posFlag = f end
    function el:set_absolute_position(p) self.absPos = p end
    function el:size() return { x = self.w, y = 14 } end
    local b = {}
    for _, k in ipairs({ "size", "gap", "color", "font_size" }) do b[k] = function() return b end end
    function b:text(v) el.value = v; return b end
    function b:async(f) el.async = f; return b end
    function b:clamp_size(v) el.clamp = v; return b end
    function b:callback(fn) el.cb = fn; return b end
    function b:commence() return el end
    return b
  end },
  RowLayoutBuilder = { begin = function()
    local el = { kind = "row", children = {} }
    function el:add_child(child) table.insert(self.children, child) end
    local b = {}
    for _, k in ipairs({ "size", "gap" }) do b[k] = function() return b end end
    function b:commence() return el end
    return b
  end },
  ColumnLayoutBuilder = { begin = function()
    local el = { kind = "column", children = {} }
    function el:add_child(child) table.insert(self.children, child) end
    local b = {}
    for _, k in ipairs({ "size", "gap" }) do b[k] = function() return b end end
    function b:commence() return el end
    return b
  end },
  HT_SIZE_ABSOLUTE = 1, HT_SIZE_PERCENT = 2,
  HT_POSITION_ABSOLUTE = 1, HT_POSITION_FLAG_CENTER = 2,
  HT_POSITION_FLAG_LEFT = 4, HT_POSITION_FLAG_RIGHT = 8, HT_POSITION_FLAG_VCENTER = 16,
  HT_POSITION_FLAG_HCENTER = 32,
  dynamic_size = function(...) return { ... } end,
  vec2 = function(x, y) return { x = x, y = y } end,
  color = function() end, font_size = function() end,
}
local fixedLayouts = 0
local fixedW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, padding = 6,
  setContent = function(self, content) self.content = content; fixedLayouts = fixedLayouts + 1 end,
  onContentChanged = function() fixedLayouts = fixedLayouts + 1 end,
}, { __index = Widget })
local fixedLbl = fixedW:iconLabel({ icon_size = 14, async = true, fixed_width = 440 })
assert(fixedLayouts == 1 and fixedW.content.kind == "null")
fixedLbl:set(icons.window, "Steam")
fixedLbl:set(icons.window, "Luna - Vivaldi")
fixedLbl:set(nil, "")
fixedLbl:set(icons.window, "zsh")
-- Never triggered a bar relayout after initial mount.
assert(fixedLayouts == 1)
assert(#fixedW.content.children == 2)
local fixedTxt, fixedGlyph = fixedW.content.children[1], fixedW.content.children[2]
assert(fixedTxt.value == "zsh" and fixedTxt.clamp.x == 422)
assert(fixedGlyph.kind == "image")

-- Left-aligned fixed-width iconLabel pins icon at x=0 and text right after it.
local leftW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, opts = { align = "left" }, padding = 6,
  setContent = function(self, content) self.content = content end,
  onContentChanged = function() end,
}, { __index = Widget })
local leftLbl = leftW:iconLabel({ icon_size = 14, async = true, fixed_width = 440 })
leftLbl:set(icons.window, "Luna - Vivaldi")
local leftTxt, leftGlyph = leftW.content.children[1], leftW.content.children[2]
assert(leftTxt.posFlag == (fixedHt.HT_POSITION_FLAG_LEFT | fixedHt.HT_POSITION_FLAG_VCENTER))
assert(leftTxt.absPos.x == 18 and leftGlyph.absPos.x == 0)
-- Shrink-to-fit max_width iconLabel sizes to measured text, caps at max_width,
-- and collapses padding + width to 0 when empty.
local shrinkLayouts = 0
local shrinkW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, padding = 6,
  setContent = function(self, content) self.content = content; shrinkLayouts = shrinkLayouts + 1 end,
  onContentChanged = function() shrinkLayouts = shrinkLayouts + 1 end,
}, { __index = Widget })
local shrinkLbl = shrinkW:iconLabel({ icon_size = 14, async = true, max_width = 440 })
assert(shrinkW.content.sizeSpec[3] == 0 and shrinkW.padding == 0)
local shrinkStage = shrinkW.content.children[1]
assert(shrinkStage.sizeSpec[3] == 440)
shrinkLbl:set(icons.window, "zsh")
local shrinkTxt = shrinkStage.children[1]
assert(shrinkTxt.clamp.x == 422)
shrinkTxt.w = 40
shrinkTxt.cb()
assert(shrinkW.content.sizeSpec[3] == 58 and shrinkW.padding == 6)
shrinkTxt.w = 500
shrinkTxt.cb()
assert(shrinkW.content.sizeSpec[3] == 440 and shrinkW.padding == 6)
shrinkLbl:set(icons.window, "hi")
shrinkTxt.w = 18
shrinkTxt.cb()
assert(shrinkW.content.sizeSpec[3] == 36 and shrinkW.padding == 6)
shrinkLbl:set(nil, "")
assert(shrinkW.content.sizeSpec[3] == 0 and shrinkW.padding == 0)

-- Text-only horizontal labels size naturally, up to max_width, without
-- constructing an icon or a staging container.
local textOnlyW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, opts = { show_icon = false }, padding = 6,
  setContent = function(self, content) self.content = content end,
  onContentChanged = function() end,
}, { __index = Widget })
local textOnlyLbl = textOnlyW:iconLabel({ max_width = 150, icon_size = 14 })
textOnlyLbl:set(icons.window, "Window title")
local titleText = textOnlyW.content
assert(titleText.kind == "text" and titleText.value == "Window title")
assert(titleText.clamp.x == 150 and textOnlyW.padding == 6)
textOnlyLbl:set(icons.window, "")
assert(textOnlyW.content == nil and textOnlyW.padding == 0)

textOnlyW.padding = 6
local fixedTextOnlyLbl = textOnlyW:iconLabel({ fixed_width = 150, icon_size = 14 })
fixedTextOnlyLbl:set(icons.window, "Window title")
assert(textOnlyW.content.sizeSpec[3] == 150 and #textOnlyW.content.children == 1)
assert(textOnlyW.content.children[1].clamp.x == 150)

-- Unclamped horizontal iconLabel also uses a wide measuring stage, centers
-- icon-only content without a trailing gap, and grows without a fixed width.
local freeW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, padding = 6,
  setContent = function(self, content) self.content = content end,
  onContentChanged = function() end,
}, { __index = Widget })
local freeLbl = freeW:iconLabel()
local freeStage = freeW.content.children[1]
assert(freeStage.sizeSpec[3] == 1024)
freeLbl:set(icons.wifi, "")
local freeTxt, freeGlyph = freeStage.children[1], freeStage.children[2]
assert(freeTxt.clamp == nil)
assert(freeGlyph.absPos.x == 0 and freeW.content.sizeSpec[3] == 16 and freeW.padding == 6)
freeLbl:set(icons.wifi, "MyLongWiFiNetworkName_5G")
freeTxt.w = 198
freeTxt.cb()
assert(freeW.content.sizeSpec[3] == 218 and freeW.padding == 6)

-- Media controls-off uses badge(icon, text) as a plain AUTO row. The old
-- +iconSpace px/frame crawl no longer reproduces on hyprtoolkit 9733214
-- (measured 2026-12-11: full text width in one frame after set_text).
local badgeW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, padding = 6,
  setContent = function() end,
  relayout = function() end,
  onContentChanged = function() end,
}, { __index = Widget })
local badgeEl, badgeTxt = badgeW:badge(icons.wifi, "Track")
assert(badgeEl.kind == "row", "horizontal icon badge should be an AUTO row")
assert(badgeEl.children[1].kind == "image" and badgeEl.children[2] == badgeTxt)
assert(badgeTxt.value == "Track")
badgeW.opts = { show_icon = false }
local track = badgeW:badge(icons.music, "Track")
assert(track.kind == "text" and track.value == "Track")
assert(badgeW:badge(icons.music, "") == nil)
assert(badgeW:icon(icons.play).kind == "image", "standalone media controls must still render")

assert(titleMod.style.bg == nil)
assert(titleMod.style.hover == nil)
assert(titleMod.style.active == nil)
local titleIconLabelOpts
local titleCalls = 0
local titleW = {
  shell = { icons = icons, hypr = {}, launcher = {
    resolveWindowIcon = function() error("default title must not resolve app icons") end,
  } },
  opts = require("lib.util").merge(titleMod.defaults),
  iconLabel = function(_, o)
    titleIconLabelOpts = o
    return { set = function() titleCalls = titleCalls + 1 end }
  end,
  subscribe = function(self, _, fn) self.update = function(st) fn(self, st) end end,
}
titleMod.setup(titleW)
assert(titleIconLabelOpts.async == false)
assert(titleIconLabelOpts.max_width == titleMod.defaults.max_width)
assert(titleIconLabelOpts.fixed_width == nil)
titleW.update({ title = "Steam" })
titleW.update({ title = "Steam" })
assert(titleCalls == 1)
titleW.update({ title = "Luna - Vivaldi" })
assert(titleCalls == 2)

-- App icons replace the normal title icon, even when the new window shares its title.
local desc = {}
local resolved, lookups = {}, 0
local appTitleW = setmetatable({
  ctx = { ht = fixedHt }, style = { fg = colors.fg }, padding = 6,
  opts = require("lib.util").merge(titleMod.defaults, { show_app_icon = true, icon = "svg:sun" }),
  shell = { icons = icons, hypr = {}, launcher = {
    resolveWindowIcon = function(class)
      lookups = lookups + 1
      local icon = resolved[class]
      if icon then return icon.desc, icon.path end
    end,
    subscribe = true,
  } },
  setContent = function(self, content) self.content = content end,
  relayout = function() end,
}, { __index = Widget })
appTitleW.subscribe = function(self, service, fn)
  if service == self.shell.hypr then
    self.update = function(st) fn(self, st) end
  else
    self.rescan = function() fn(self) end
  end
end
titleMod.setup(appTitleW)
local stage = appTitleW.content.children[1]
resolved.first = { desc = desc }
resolved.second = { path = "/icons/app.svg" }
appTitleW.update({ title = "Same title", class = "first" })
assert(stage.children[2].icon == desc and stage.children[2].sizeSpec[3] == 14)
local firstGlyph = stage.children[2]
appTitleW.update({ title = "New title", class = "first" })
assert(stage.children[2] == firstGlyph and lookups == 1)
appTitleW.update({ title = "New title", class = "second" })
assert(#stage.children == 2 and stage.children[2].path == "/icons/app.svg")
appTitleW.update({ title = "New title", class = "unknown" })
assert(stage.children[2].data == icons.svg(icons.sun, colors.fg, 14))
resolved.unknown = { desc = desc }
appTitleW.rescan()
assert(stage.children[2].icon == desc)
appTitleW.update({ title = "", class = "" })
assert(stage.children[2].opacity == 0 and appTitleW.content.sizeSpec[3] == 0)

-- Icon catalog, svg:<name>, alpha-masked custom SVG files, and Nerd glyphs.
local svgList = icons.svgList()
local nerdList = icons.nerdList()
assert(#svgList >= 70, "expected expanded SVG icon catalog")
assert(#nerdList >= 60, "expected Nerd Font icon catalog")
for _, item in ipairs(svgList) do
  local rendered = icons.svg(item.icon, colors.fg, 16)
  assert(rendered and rendered:find('viewBox="0 0 24 24"', 1, true), "bad svg icon: " .. item.name)
end
for _, item in ipairs(nerdList) do
  assert(type(item.glyph) == "string" and #item.glyph > 0 and utf8.len(item.glyph), "bad nerd glyph: " .. item.name)
end
assert(icons.resolve("svg:sun") == icons.sun)
assert(icons.pick({ wifi = "svg:globe" }, "wifi", "wifi") == icons.globe)
assert(icons.resolve(nerdList[1].glyph) == nerdList[1].glyph)

local tmp = os.tmpname()
local tmpSvg = tmp .. ".svg"
assert(os.rename(tmp, tmpSvg))
local original = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="none" stroke="red" d="M2 2L10 10"/><path fill="blue" d="M2 8h8v8z"/></svg>'
local f = assert(io.open(tmpSvg, "wb"))
f:write(original)
f:close()
local fileIcon = icons.resolve(tmpSvg)
assert(type(fileIcon) == "table" and fileIcon.file == tmpSvg and fileIcon.is_svg == true)
local tinted = assert(icons.svgFile(tmpSvg, "#aabbcc"))
assert(tinted:find('flood-color="#aabbcc" flood-opacity="1"', 1, true))
assert(tinted:find('in2="SourceAlpha" operator="in"', 1, true))
assert(tinted:find('data:image/svg+xml;base64,', 1, true))
assert(icons.svgFile(tmpSvg, "#aabbcc") == tinted)
local faded = assert(icons.svgFile(tmpSvg, "#33445500"))
assert(tonumber(faded:match('flood%-color="#334455" flood%-opacity="([^"]+)"')) == 0)
assert(tinted:match("base64,([%w+/=]+)") == faded:match("base64,([%w+/=]+)"))
assert(icons.svgFile(tmpSvg, "not-a-color") == nil)
local importedWidget = setmetatable({
  ctx = { ht = ht }, style = { fg = "fg" }, opts = { style = { fg = "accent" } },
}, { __index = Widget })
assert(importedWidget:icon(tmpSvg, { color = colors.warning }).data == icons.svgFile(tmpSvg, colors.accent))
importedWidget.opts.style = nil
assert(importedWidget:icon(tmpSvg, { color = colors.warning }).data == icons.svgFile(tmpSvg, colors.warning))
assert(importedWidget:icon(tmpSvg).data == icons.svgFile(tmpSvg, colors.fg))
f = assert(io.open(tmpSvg, "rb"))
assert(f:read("*a") == original)
f:close()
os.remove(tmpSvg)

-- The stock laptop battery is one fixed-width icon, even at 0 or 100.
local stockBattery = reactive("battery", "battery")
local batteryWidth = icons.svgWidth(icons.batteryReadout(0, false), 24)
for pct = 0, 100 do
  local readout = icons.batteryReadout(pct, false)
  local charging = icons.batteryReadout(pct, true)
  assert(readout == icons.batteryReadout(pct, false) and readout.path ~= charging.path)
  assert(icons.svgWidth(readout, 24) == batteryWidth and icons.svgWidth(charging, 24) == batteryWidth)
  if pct > 0 then assert(readout.path ~= icons.batteryReadout(pct - 1, false).path) end
end
local laptop = { is_laptop = true, percentage = 9, state = "discharging" }
local batteryState = { laptop = { laptop } }
stockBattery.update(batteryState)
assert(stockBattery.presentation[1] == icons.batteryReadout(9, false))
assert(stockBattery.presentation[2] == nil and stockBattery.presentation[3] == colors.warning)
laptop.state = "charging"
stockBattery.update(batteryState)
assert(stockBattery.presentation[1] == icons.batteryReadout(9, true))
assert(stockBattery.presentation[2] == nil and stockBattery.presentation[3] == nil)
local textBattery = reactive("battery", "battery", nil, { show_icon = false })
textBattery.update(batteryState)
assert(textBattery.presentation[2] == "9%")

-- Clock, prayers, and battery honor svg:<name> overrides cleanly.
local clockSeen
local clockMod = assert(loadfile("plugins/clock/init.lua"))()
clockMod.setup({
  shell = { icons = icons, text = { clock = require("lib.clock_format").text } },
  opts = { icon = "svg:sun", interval = 1000 },
  style = { fg = colors.fg },
  iconLabel = function() return { set = function(_, ic) clockSeen = ic end } end,
  every = function(_, _, fn) fn() end,
})
assert(clockSeen == icons.sun)

local bat = reactive("battery", "battery", nil, { icons = { laptop = "svg:bolt", charging = "svg:flame" } })
bat.update({ laptop = { { is_laptop = true, percentage = 50, state = "charging" } }, devices = {} })
assert(bat.presentation[1] == icons.flame and bat.presentation[2] == "50%")
bat.update({ laptop = { { is_laptop = true, percentage = 50, state = "discharging" } }, devices = {} })
assert(bat.presentation[1] == icons.bolt and bat.presentation[2] == "50%")

print("bar widget visual regressions passed")
