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
assert(levels[3][1] == "Brightness" and levels[3][2] == 60 and levels[3][4] == "eDP-1")
locked, display.percent = true, 65
services.brightness.emit({displays = {external, display}})
locked = false
services.brightness.emit({displays = {external, display}})
assert(#levels == 3, "level changes while locked are not replayed")

-- Exercise the window/timeout lifecycle independent of the Wayland backend.
local Osd = require("lib.level_osd")
local timers, opened, closed, text, width = {}, 0, 0, nil, nil
local rendererApp = {
  config = {osd = {timeout_ms = 1400}},
  ctx = {
    ht = {color = function() end, dynamic_size = function(_, _, w) return w end},
    backend = {add_timer = function(_, timeout, callback)
      local timer = {timeout = timeout, run = callback, cancel = function(t) t.cancelled = true end}
      timers[#timers + 1] = timer
      return timer
    end},
  },
}
local out = {port = function() return "eDP-1" end}
local osd = Osd.new(rendererApp, function() return out end)
function osd:open(output)
  self.port = output:port()
  self.win = {open = function() opened = opened + 1 end, close = function() closed = closed + 1 end}
  self.label = {set_text = function() end}
  self.value = {set_text = function(_, value) text = value end}
  local builder = {
    size = function(b, w) width = w; return b end,
    color = function(b) return b end,
    commence = function() end,
  }
  self.fill = {rebuild = function() return builder end}
  return self.win
end
osd:show("Volume", 140, false)
local full = width
assert(text == "140%" and #timers == 1 and timers[1].timeout == 1400)
osd:show("Volume", 60, false)
assert(opened == 1 and width < full and timers[1].cancelled)
osd:show("Volume", 60, true)
assert(opened == 1 and width == 1 and text == "Muted" and timers[2].cancelled)
timers[3].run()
assert(closed == 1 and not osd.win and not osd.timer)
out = nil
osd:show("Volume", 10, false)
assert(opened == 1)
out = {port = function() return "second" end}
rendererApp.config.osd.enabled = false
osd:show("Volume", 10, false)
assert(opened == 1)

local previousNotifications, previousDbus = package.loaded["lib.notifications"], package.loaded["lib.dbus"]
package.loaded["lib.notifications"], package.loaded["lib.dbus"] = nil, {}
local notifications = require("lib.notifications")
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

package.loaded["lib.notifications"], package.loaded["lib.dbus"] = previousNotifications, previousDbus
print("system feedback tests passed")
