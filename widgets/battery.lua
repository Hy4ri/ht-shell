-- Battery bar widget: laptop and peripheral device batteries, with hide-when-full options.
--   left_click    toggle battery & devices modal panel
--   right_click   toggle hiding full batteries live
--   middle_click  send quick summary notification
local colors = require("colors")
local hypr = require("lib.hypr")
local battery = require("lib.battery")

local icons = require("lib.bar_icons")

local DEVICES = {
  mouse = "mouse", keyboard = "keyboard", touchpad = "mouse",
  gaming_input = "gamepad", headphones = "headphones", headset = "headphones",
  speakers = "volume_high", phone = "phone", tablet = "tablet", pen = "pen",
  ups = "battery", wearable = "watch", remote_control = "gamepad",
  camera = "camera", bluetooth_generic = "bluetooth",
}

local function presentation(w, dev)
  local custom = w.opts.icons or {}
  local pct = dev.percentage or 0
  local level = pct <= 10 and icons.battery or pct <= 33 and icons.battery_low
    or pct <= 66 and icons.battery_mid or icons.battery_high
  local charging = w.opts.show_status and dev.state == "charging"
  local symbol = dev.is_laptop and (custom.laptop or (charging and not custom.charging and icons.battery_charging or level))
    or custom[dev.kind] or custom.device or icons[DEVICES[dev.kind]] or level
  local suffix = charging and (type(symbol) == "string" or not dev.is_laptop or custom.charging) and (custom.charging or "+")
  if suffix and type(symbol) == "string" then
    symbol, suffix = symbol .. suffix, nil
  end
  local value = w.opts.show_percentage and string.format("%d%%", pct) or ""
  if suffix then value = suffix .. (value ~= "" and (" " .. value) or "") end
  return symbol, value
end

local function collectVisible(w, st)
  local out = {}
  local fullThresh = w.opts.full_threshold or 100
  local hideLaptop = battery.effectiveHideLaptop(w.opts)
  local hideDevices = battery.effectiveHideDevices(w.opts)

  if w.opts.show_laptop ~= false then
    for _, dev in ipairs(st.laptop or {}) do
      if not (hideLaptop and battery.isFull(dev, fullThresh)) then
        out[#out + 1] = dev
      end
    end
  end

  if w.opts.show_devices ~= false then
    local maxDev = w.opts.max_devices or 4
    local count = 0
    for _, dev in ipairs(st.devices or {}) do
      if not (hideDevices and battery.isFull(dev, fullThresh)) then
        count = count + 1
        if count <= maxDev then
          out[#out + 1] = dev
        end
      end
    end
  end

  return out
end

local function isLow(w, dev)
  if dev.state == "charging" or dev.state == "fully_charged" then return false end
  return (dev.percentage or 0) <= (w.opts.low_threshold or 20)
end

local function isCritical(w, dev)
  if dev.state == "charging" or dev.state == "fully_charged" then return false end
  return (dev.percentage or 0) <= (w.opts.critical_threshold or 10)
end

local function render(w, st)
  local visible = collectVisible(w, st)
  local sig = {}
  for _, dev in ipairs(visible) do
    sig[#sig + 1] = string.format(
      "%s:%d:%s:%s:%s",
      dev.id or dev.name,
      dev.percentage or 0,
      dev.state or "",
      isLow(w, dev) and "L" or "",
      isCritical(w, dev) and "C" or ""
    )
  end
  local key = table.concat(sig, "|")
  if key == w.data.key then return end
  w.data.key = key

  w:clearItems()
  if #visible == 0 then
    w:setContent(w:box(0))
    return
  end

  local box = w:box(w.opts.gap)
  for _, dev in ipairs(visible) do
    local crit = isCritical(w, dev)
    local low = isLow(w, dev)
    local textCol = (low and not crit) and colors.status_warning or nil
    local symbol, value = presentation(w, dev)
    local item = w:item({
      name = dev.native_path ~= "" and dev.native_path or (dev.name or "battery"),
      data = dev,
      padding = w.opts.item_padding,
      content = w:badge(symbol, value, { color = textCol }),
    })
    item:setSelected(crit)
    box:addChild(item.el)
  end
  w:setContent(box)
end

return {
  defaults = {
    show_laptop = true,
    show_devices = true,
    hide_when_full = false,
    hide_laptop_when_full = nil,  -- nil = inherits hide_when_full
    hide_devices_when_full = nil, -- nil = inherits hide_when_full
    full_threshold = 100,
    low_threshold = 20,
    critical_threshold = 10,
    show_percentage = true,
    show_status = true,
    max_devices = 4,
    gap = 2,
    item_padding = 6,
    padding = 0,
    tooltip = "Battery and devices",
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = { key = nil }
    -- Seed shared panel defaults from widget config if not yet overridden at runtime.
    local p = battery.getPrefs()
    if p.hide_laptop_when_full == nil and (w.opts.hide_laptop_when_full ~= nil or w.opts.hide_when_full) then
      p.hide_laptop_when_full = battery.effectiveHideLaptop(w.opts)
    end
    if p.hide_devices_when_full == nil and (w.opts.hide_devices_when_full ~= nil or w.opts.hide_when_full) then
      p.hide_devices_when_full = battery.effectiveHideDevices(w.opts)
    end
    w:subscribe(battery, render)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleBattery(w.bar.output)
    end,
    right_click = function(w)
      local nextVal = not (battery.effectiveHideLaptop(w.opts) and battery.effectiveHideDevices(w.opts))
      battery.setPrefs({
        hide_laptop_when_full = nextVal,
        hide_devices_when_full = nextVal,
      })
      hypr.notify("Battery: hide when full " .. (nextVal and "ON" or "OFF"))
    end,
    middle_click = function()
      local st = battery.get()
      local parts = {}
      for _, dev in ipairs(st.all or {}) do
        parts[#parts + 1] = string.format(
          "%s %d%% (%s)",
          dev.is_laptop and "Laptop" or (dev.name or battery.formatKind(dev.kind)),
          dev.percentage or 0,
          battery.formatState(dev.state)
        )
      end
      if #parts == 0 then
        hypr.notify("Battery: no batteries detected")
      else
        hypr.notify(table.concat(parts, " | "))
      end
    end,
  },
}
