local Icons = require("lib.bar_icons")
local Controls = require("lib.controls")
local Desktop = require("lib.desktop")
local Plugin = require("lib.plugin")
local plugins = { byId = {} }
for _, id in ipairs({ "battery", "clock", "control_center", "media", "network", "prayers", "weather" }) do
  local dir = "plugins/" .. id
  plugins.byId[id] = assert(Plugin.validate(id, assert(Plugin.loadFile(dir .. "/init.lua", dir))))
end
local defs = Desktop.definitions(plugins)
local expected = {
  battery = "Battery", clock = "Clock", ["clock.calendar"] = "Calendar",
  control_center = "CPU", ["control_center.ram"] = "RAM", media = "Media",
  network = "Network", prayers = "Prayer Times", weather = "Weather",
}
local count = 0
for id, def in pairs(defs) do
  assert(expected[id] == def.title, id)
  assert(def.unframed and Icons[def.icon], id .. " must use unframed text and an editor icon")
  count = count + 1
end
assert(count == 9)

local function mount(id, shell, opts)
  local view = Controls.view({ backend = { add_timer = function()
    return { cancel = function() end }
  end } })
  local def = defs[id]
  def.setup(view, shell, opts or {}, { width = def.width, height = def.height, content_width = def.width - 28 })
  return view
end

local function contains(view, str)
  for _, item in ipairs(view._items) do
    if item.props.text and item.props.text:find(str, 1, true) then return true end
  end
  for _, node in ipairs(view._nodes) do
    if type(node) == "table" and contains(node, str) then return true end
  end
  return false
end

local function withState(state, extra)
  extra = extra or {}
  extra.get = function() return state end
  return extra
end

local battery = mount("battery", { battery = withState({
  primary = { percentage = 71, state = "charging" },
  devices = { { name = "Headphones", percentage = 35 } },
}, { formatState = function(state) return state == "charging" and "Charging" end }) })
assert(contains(battery, "71%") and contains(battery, "Charging") and contains(battery, "Headphones"))
assert(contains(mount("battery", {}), "No battery detected"))

local weather = mount("weather", { weather = withState({
  location = "Amman", current = { temp_c = 12, label = "Overcast" },
  daily = { { temp_max_c = 14, temp_min_c = 8 }, { day = "Thu", temp_max_c = 13, temp_min_c = 7 } },
}) })
assert(contains(weather, "Amman") and contains(weather, "Overcast")
  and contains(weather, "Today") and contains(weather, "Thu"))
assert(contains(mount("weather", {}), "Weather unavailable"))

local prayers = mount("prayers", { prayers = withState({
  ready = true, next_prayer = { name = "Isha", remaining_sec = 300 },
  prayers = { { name = "Fajr", time = "05:30" }, { name = "Isha", time = "19:00", is_next = true } },
}, { formatRemaining = function() return "5m" end }) })
assert(contains(prayers, "in 5m") and contains(prayers, "Fajr") and contains(prayers, "19:00"))

local notify, rateUnsub
local network = mount("network", { network = {
  subscribeRates = function(fn)
    notify = fn
    fn({ connected = false })
    return function() rateUnsub = true end
  end,
  formatRate = tostring,
} })
assert(contains(network, "Disconnected"))
notify({ connected = true, primary = { type = "wifi", ssid = "Test network", signal = 81 } })
assert(contains(network, "Test network") and contains(network, "81%") and contains(network, "Speed unavailable"))
notify({ connected = true, primary = { type = "wifi", ssid = "Test network", signal = 81 },
  rates_available = true, rx_rate = 123, tx_rate = 45 })
assert(contains(network, "↓ 123   ↑ 45"))
network:destroy()
assert(rateUnsub)

local cal = mount("clock.calendar", {}, { week_start = "sun" })
assert(contains(cal, tostring(os.date("*t").year)) and contains(cal, "Su") and contains(cal, "Sa"))
cal:destroy()

local metrics = { system = withState({
  cpu_percent = 22, cpu_history = { false, 22 },
  memory_percent = 40, memory_history = { 39, 40 }, memory_used_kib = 4 * 1048576, memory_total_kib = 10 * 1048576,
}) }
local function graph(view)
  for _, item in ipairs(view._items) do if item.kind == "sparkline" then return item.props.values end end
end
local cpu = mount("control_center", metrics, { graph = true })
local ram = mount("control_center.ram", metrics, { graph = true })
assert(contains(cpu, "22%") and graph(cpu)[1] == false and graph(cpu)[2] == 22)
assert(contains(ram, "4.0 / 10.0 GiB") and graph(ram)[2] == 40)
assert(not graph(mount("control_center", metrics, { graph = false })))
print("desktop catalog: ok")
