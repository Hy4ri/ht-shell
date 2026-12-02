local Feedback = require("lib.system_feedback")

local function feed(initial)
  local listener
  return {
    subscribe = function(fn) listener = fn; fn(initial) end,
    emit = function(state) listener(state) end,
  }
end

local wifi = { backend = "nm", connected = true, wifi_enabled = true, has_wifi = true,
  primary = { name = "Home", type = "wifi" } }
local bt = { available = true, adapter = { path = "/hci0" }, powered = false }
local sink = { id = 1, percent = 47, muted = false }
local display = { id = "eDP", connector = "eDP-1", percent = 72 }
local services = {
  network = feed(wifi), bluetooth = feed(bt), audio = feed({sink = sink}),
  brightness = feed({displays = {display}}),
}
local alerts, levels = {}, {}
local locked = false
local app = {
  config = { notifications = {} },
  isLocked = function() return locked end,
  notify = function(_, title, body) alerts[#alerts + 1] = { title, body } end,
  levelOsd = { show = function(_, ...) levels[#levels + 1] = { ... } end },
}
Feedback.start(app, services, function() return "eDP-1" end)
assert(#alerts == 0 and #levels == 0, "startup is silent")

wifi.rx_rate = 42
services.network.emit(wifi)
assert(#alerts == 0, "traffic is not a transition")
wifi.wifi_enabled, wifi.connected = false, false
services.network.emit(wifi)
assert(#alerts == 1 and alerts[1][1] == "Wi-Fi off", "one alert for the radio and resulting lost link")
wifi.wifi_enabled = true
services.network.emit(wifi)
assert(alerts[2][1] == "Wi-Fi on")
wifi.connected = true
services.network.emit(wifi)
assert(alerts[3][1] == "Network connected" and alerts[3][2] == "Home")
wifi.connecting, wifi.connected = true, false
services.network.emit(wifi)
assert(#alerts == 3, "no disconnect during reassociation")
wifi.connecting = false
services.network.emit(wifi)
assert(alerts[4][1] == "Network disconnected")
wifi.backend = "sysfs"
services.network.emit(wifi)
assert(#alerts == 4, "backend changes rebaseline")

bt.powered = true
services.bluetooth.emit(bt)
bt.discovering = true
services.bluetooth.emit(bt)
bt.powered = false
services.bluetooth.emit(bt)
assert(#alerts == 6 and alerts[5][1] == "Bluetooth on" and alerts[6][1] == "Bluetooth off")
app.config.notifications.system_alerts = false
bt.powered = true
services.bluetooth.emit(bt)
app.config.notifications.system_alerts = true
services.bluetooth.emit(bt)
assert(#alerts == 6, "disabling alerts doesn't make old transitions replay")

sink.percent = 125
services.audio.emit({sink = sink})
assert(levels[1][1] == "Volume" and levels[1][2] == 125 and not levels[1][3])
sink.muted = true
services.audio.emit({sink = sink})
assert(levels[2][3] == true)
services.audio.emit({sink = {id = 2, percent = 25}})
assert(#levels == 2, "device switches are silent")
services.audio.emit({})
services.audio.emit({sink = sink})
assert(#levels == 2, "audio recovery is silent")
local external = {id = "ddc", connector = "HDMI-A-1", percent = 10}
services.brightness.emit({displays = {external, display}})
assert(#levels == 2, "display discovery is silent")
external.percent, display.percent = 20, 60
services.brightness.emit({displays = {external, display}})
assert(levels[3][1] == "Brightness" and levels[3][2] == 60 and levels[3][4] == nil)
locked, display.percent = true, 65
services.brightness.emit({displays = {external, display}})
locked = false
services.brightness.emit({displays = {external, display}})
assert(#levels == 3, "level changes while locked are not replayed")

-- Exercise the window/timeout lifecycle independent of the Wayland backend.
local Osd = require("lib.level_osd")
local timers, opened, closed, text, width = {}, 0, 0, nil, nil
local hypr = require("lib.hypr")
local originalHyprState = hypr.state
local primary = {port = function() return "eDP-1" end}
local secondary = {port = function() return "DP-1" end}
local outputs = {primary, secondary}
local rendererApp = {
  config = {osd = {timeout_ms = 1400}},
  ctx = {
    ht = {color = function() end, dynamic_size = function(_, _, w) return w end},
    backend = {get_outputs = function() return outputs end, add_timer = function(_, timeout, callback)
      local timer = {timeout = timeout, run = callback, cancel = function(t) t.cancelled = true end}
      timers[#timers + 1] = timer
      return timer
    end},
  },
}
local openedPositions = {}
local osd = Osd.new(rendererApp)
function osd:build(output, pos)
  openedPositions[#openedPositions + 1] = pos
  local surface = {position = pos.name}
  surface.win = {
    open = function() opened = opened + 1 end,
    close = function() closed = closed + 1 end,
    on_layer_closed = function(_, cb)
      surface.layerClosed = cb
      return {disconnect = function() end}
    end,
  }
  surface.label = {set_text = function(_, label) surface.labelText = label end}
  surface.value = {set_text = function(_, value) text = value; surface.valueText = value end}
  local builder = {
    size = function(b, w) width = w; return b end,
    color = function(b) return b end,
    commence = function() end,
  }
  surface.fill = {rebuild = function() return builder end}
  return surface
end
hypr.state = {focused = "DP-1"}
osd:show("Volume", 140, false)
local full = width
assert(text == "140%" and #timers == 1 and timers[1].timeout == 1400)
assert(osd.windows["DP-1"] and not osd.windows["eDP-1"])
assert(openedPositions[1].name == "bottom-center" and openedPositions[1].anchor == 2)
osd:show("Volume", 60, false)
assert(opened == 1 and width < full and timers[1].cancelled)
rendererApp.config.osd.position = "top-left"
osd:show("Volume", 55, false)
assert(opened == 2 and closed == 1 and openedPositions[2].name == "top-left" and openedPositions[2].anchor == (1 | 4))
osd:show("Volume", 60, true)
assert(opened == 2 and width == 1 and text == "Muted" and timers[3].cancelled)
timers[4].run()
assert(closed == 2 and not next(osd.windows) and not osd.timer)
outputs = {}
osd:show("Volume", 10, false)
assert(opened == 2)
outputs = {primary, secondary}
rendererApp.config.osd.enabled = false
osd:show("Volume", 10, false)
assert(opened == 2)

rendererApp.config.osd.enabled = true
rendererApp.config.osd.output = "all"
osd:show("Brightness", 25, false)
local first, second = osd.windows["eDP-1"], osd.windows["DP-1"]
assert(first.labelText == "Brightness" and second.valueText == "25%" and opened == 4)
local timer = timers[#timers]
osd:show("Volume", 50, false)
assert(first.valueText == "50%" and second.valueText == "50%" and opened == 4 and timer.cancelled)
second.layerClosed()
assert(osd.windows["eDP-1"] == first and not osd.windows["DP-1"])
timers[#timers].run()
assert(not next(osd.windows) and not osd.timer)
rendererApp.config.osd.output = "eDP-1"
osd:show("Volume", 15, false)
assert(osd.windows["eDP-1"] and not osd.windows["DP-1"], "named target overrides focus")
outputs = {secondary}
osd:show("Volume", 20, false)
assert(not next(osd.windows) and not osd.timer, "a disconnected named output never falls back")
rendererApp.config.osd.output = "active"
hypr.state = {focused = "eDP-1"}
osd:show("Volume", 30, false)
assert(osd.windows["DP-1"], "stale focus falls back to an available output")
osd:close()

-- Screen position normalization, anchors, margins, and config/settings wiring.
local ScreenPosition = require("lib.screen_position")
assert(#ScreenPosition.CHOICES == 9)
local expectedAnchors = {
  ["top-left"]      = { anchor = 1 | 4, left = 12, top = 12, right = 0,  bottom = 0,  bottom_up = false },
  ["top-center"]    = { anchor = 1,     left = 0,  top = 12, right = 0,  bottom = 0,  bottom_up = false },
  ["top-right"]     = { anchor = 1 | 8, left = 0,  top = 12, right = 12, bottom = 0,  bottom_up = false },
  ["center-left"]   = { anchor = 4,     left = 12, top = 0,  right = 0,  bottom = 0,  bottom_up = false },
  ["center"]        = { anchor = 0,     left = 0,  top = 0,  right = 0,  bottom = 0,  bottom_up = false },
  ["center-right"]  = { anchor = 8,     left = 0,  top = 0,  right = 12, bottom = 0,  bottom_up = false },
  ["bottom-left"]   = { anchor = 2 | 4, left = 12, top = 0,  right = 0,  bottom = 12, bottom_up = true },
  ["bottom-center"] = { anchor = 2,     left = 0,  top = 0,  right = 0,  bottom = 12, bottom_up = true },
  ["bottom-right"]  = { anchor = 2 | 8, left = 0,  top = 0,  right = 12, bottom = 12, bottom_up = true },
}
for name, exp in pairs(expectedAnchors) do
  local got = ScreenPosition.layout(name, 12, 12)
  assert(got.name == name and got.anchor == exp.anchor
    and got.left == exp.left and got.top == exp.top
    and got.right == exp.right and got.bottom == exp.bottom
    and got.bottom_up == exp.bottom_up, "layout mismatch for " .. name)
end
local aliasChecks = {
  { "top", "top-center" }, { "bottom", "bottom-center" }, { "down", "bottom-center" },
  { "left", "center-left" }, { "right", "center-right" }, { "middle", "center" },
  { "Top Center", "top-center" }, { "down_left", "bottom-left" }, { "right-down", "bottom-right" },
}
for _, pair in ipairs(aliasChecks) do
  local norm, ok = ScreenPosition.normalize(pair[1], "center")
  assert(ok and norm == pair[2], "alias failed: " .. pair[1])
end
local fallback, badOk = ScreenPosition.normalize("diagonal", "top-right")
assert(not badOk and fallback == "top-right")

local Config, Settings = require("lib.config"), require("lib.settings")
local tmpCfg = os.tmpname()
local f = assert(io.open(tmpCfg, "w"))
f:write('return { osd = { position = "top center" }, notifications = { toast_position = "down" } }\n')
f:close()
local loadedCfg, loadedPrefs = Config.load(tmpCfg, "/nonexistent/settings.tsv")
os.remove(tmpCfg)
assert(loadedCfg.osd.position == "top-center", "config normalizes osd.position alias")
assert(loadedCfg.notifications.toast_position == "bottom-center", "config normalizes toast_position alias")
assert(loadedPrefs.fieldById["osd.position"], "Settings exposes osd.position")
assert(loadedCfg.notifications.toast_output == "active" and loadedCfg.osd.output == "active")
assert(loadedPrefs.fieldById["notifications.toast_output"].rule == "monitor-target"
  and loadedPrefs.fieldById["osd.output"].rule == "monitor-target")
loadedPrefs.apply({["notifications.toast_output"] = "DP-1", ["osd.output"] = "all"})
assert(loadedCfg.notifications.toast_output == "DP-1" and loadedCfg.osd.output == "all")
assert(loadedPrefs.fieldById["notifications.toast_position"], "Settings exposes notifications.toast_position")
loadedPrefs.apply({ ["osd.position"] = "center-right", ["notifications.toast_position"] = "bottom-left" })
assert(loadedCfg.osd.position == "center-right")
assert(loadedCfg.notifications.toast_position == "bottom-left")

-- NotificationToasts anchor, margin, and bottom-up stack order.
local previousNotifications, previousDbus = package.loaded["lib.notifications"], package.loaded["lib.dbus"]
local previousToasts = package.loaded["lib.notification_toasts"]
package.loaded["lib.notifications"], package.loaded["lib.dbus"], package.loaded["lib.notification_toasts"] = nil, {}, nil
local notifications = require("lib.notifications")
notifications.clearAll()
notifications.setDnd(false)

local NotificationToasts = require("lib.notification_toasts")
local toastWinProps, stackedIds, propsByPort = nil, {}, {}
outputs = {primary, secondary}
hypr.state = {focused = "DP-1"}
local function makeBuilder(capture)
  local b = {}
  local mt = {
    __index = function(_, key)
      return function(self, ...)
        if capture then capture[key] = { ... } end
        return self
      end
    end,
  }
  return setmetatable(b, mt)
end
local toastApp = {
  config = {
    bar = { size = 32, margin = {} },
    notifications = { show_toasts = true, toast_width = 360, toast_position = "bottom-right" },
  },
  ctx = {
    defaultFont = "Sans Serif",
    palette = { var = function() return "Sans Serif" end },
    backend = { get_outputs = function() return outputs end },
    ht = {
      HT_WINDOW_LAYER = 1, HT_SIZE_PERCENT = 1, HT_SIZE_ABSOLUTE = 0,
      vec2 = function(x, y) return { x = x, y = y } end,
      dynamic_size = function(_, _, w, h) return { w = w, h = h } end,
      WindowBuilder = {
        begin = function()
          toastWinProps = {}
          local props = toastWinProps
          local b = makeBuilder(props)
          function b:commence()
            local root = { add_child = function(_, child) props.stack = child end }
            propsByPort[props.preferred_output[1]:port()] = props
            return {
              root = function() return root end,
              on_layer_closed = function(_, cb)
                props.layerClosed = cb
                return { disconnect = function() end }
              end,
              open = function() props.opened = true end,
              close = function() props.closed = true end,
            }
          end
          return b
        end,
      },
      ColumnLayoutBuilder = {
        begin = function()
          stackedIds = {}
          local b = makeBuilder()
          function b:commence()
            return { add_child = function(_, child) stackedIds[#stackedIds + 1] = child.id end }
          end
          return b
        end,
      },
    },
  },
}
local toasts = NotificationToasts.new(toastApp)
function toasts:buildCard(item) return { id = item.id } end
local firstId = notifications.push({ summary = "First" })
local secondId = notifications.push({ summary = "Second" })
assert(toastWinProps and toastWinProps.opened and toasts.windows["DP-1"] and not toasts.windows["eDP-1"])
assert(toastWinProps.anchor[1] == (2 | 8), "bottom-right anchor")
assert(toastWinProps.margin_top_left[1].x == 0 and toastWinProps.margin_top_left[1].y == 0)
assert(toastWinProps.margin_bottom_right[1].x == 12 and toastWinProps.margin_bottom_right[1].y == 12)
assert(stackedIds[1] == firstId and stackedIds[2] == secondId, "bottom-anchored toasts stack newest at the bottom")

stackedIds = {}
toastApp.config.notifications.toast_position = "center"
toasts:configure()
assert(toastWinProps.anchor[1] == 0, "center anchor")
assert(toastWinProps.margin_top_left[1].x == 0 and toastWinProps.margin_top_left[1].y == 0)
assert(toastWinProps.margin_bottom_right[1].x == 0 and toastWinProps.margin_bottom_right[1].y == 0)
assert(stackedIds[1] == secondId and stackedIds[2] == firstId, "non-bottom toasts stack newest at the top")
toastApp.config.notifications.toast_output = "all"
toasts:configure()
assert(toasts.windows["eDP-1"] and toasts.windows["DP-1"])
propsByPort["DP-1"].layerClosed()
assert(toasts.windows["eDP-1"] and not toasts.windows["DP-1"], "a layer closure is local")
outputs = {primary}
toasts:sync(notifications.get())
outputs = {primary, secondary}
toasts:sync(notifications.get())
assert(toasts.windows["DP-1"], "hotplug reopens an active stack")
notifications.dismissToast(secondId)
assert(#notifications.get().active_toasts == 1 and #notifications.get().items == 2)
assert(toasts.windows["eDP-1"] and toasts.windows["DP-1"] and stackedIds[1] == firstId)
toastApp.config.notifications.toast_output = "eDP-1"
toasts:configure()
assert(toasts.windows["eDP-1"] and not toasts.windows["DP-1"], "named target overrides focus")
outputs = {secondary}
toasts:sync(notifications.get())
assert(not next(toasts.windows) and #notifications.get().items == 2, "missing named output hides only pop-ups")
toastApp.config.notifications.toast_output = "all"
outputs = {primary, secondary}
toasts:configure()
notifications.setDnd(true)
assert(not next(toasts.windows), "DND closes every copy")
toastApp.config.notifications.show_toasts = false
toasts:configure()
hypr.state = originalHyprState

notifications.clearAll()
notifications.setDnd(true)
local id = notifications.push({ summary = "Network connected", body = "Home <5G> & work" })
assert(notifications.get().items[1].id == id)
assert(notifications.get().items[1].body == "Home <5G> & work", "local plain text is preserved")
assert(#notifications.get().active_toasts == 0, "DND suppresses local toasts")
notifications.setDnd(false)
id = notifications.push({ summary = "Bluetooth on" })
assert(notifications.get().active_toasts[1].id == id, "local alerts use regular toasts")
notifications.clearAll()

package.loaded["lib.notifications"], package.loaded["lib.dbus"], package.loaded["lib.notification_toasts"] = previousNotifications, previousDbus, previousToasts
print("system feedback tests passed")
