-- Bluetooth bar widget: live adapter/connection status and BlueZ modal panel.
--   left_click    toggle Bluetooth panel (power, scan, pair, connect/disconnect, forget)
--   right_click   toggle Bluetooth adapter power on/off
--   middle_click  send quick summary notification
local colors = require("colors")
local hypr = require("lib.hypr")
local bluetooth = require("lib.bluetooth")

local icons = require("lib.bar_icons")

local util = require("lib.util")

local function presentation(w, st)
  local custom = w.opts.icons
  if not st.available then
    return icons.pick(custom, "unavailable", "bluetooth_off"), nil, colors.fg_muted
  end
  if not st.powered then
    if w.opts.hide_when_off then return nil end
    return icons.pick(custom, "off", "bluetooth_off"), nil, colors.fg_muted
  end
  local connected = st.connected or {}
  if #connected == 1 then
    local dev, parts = connected[1], {}
    if w.opts.show_name and dev.name and dev.name ~= "" then
      parts[#parts + 1] = util.truncate(dev.name, w.opts.max_name)
    end
    if w.opts.show_battery and dev.battery then
      parts[#parts + 1] = string.format("%d%%", dev.battery)
    end
    return icons.pick(custom, "connected", "bluetooth_connected"), table.concat(parts, " ")
  elseif #connected > 1 then
    return icons.pick(custom, "connected", "bluetooth_connected"), tostring(#connected)
  end
  if st.discovering then return icons.pick(custom, "scanning", "bluetooth"), "…" end
  return icons.pick(custom, "on", "bluetooth")
end

return {
  defaults = {
    show_name = true,
    show_battery = true,
    max_name = 14,
    tooltip = "Bluetooth",
    hide_when_off = false,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(bluetooth, function(_, st)
      w.data.lbl:set(presentation(w, st))
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleBluetooth(w.bar.output)
    end,
    right_click = function()
      local st = bluetooth.get()
      if not st.available then
        hypr.notify("Bluetooth: no adapter detected")
        return
      end
      local nextOn = not st.powered
      bluetooth.setPowered(nextOn, function(ok, err)
        if not ok then
          hypr.notify("Bluetooth error: " .. tostring(err))
        end
      end)
    end,
    middle_click = function()
      local st = bluetooth.get()
      if not st.available then
        hypr.notify("Bluetooth: unavailable")
        return
      end
      if not st.powered then
        hypr.notify("Bluetooth: off")
        return
      end
      local n = #(st.connected or {})
      if n == 0 then
        hypr.notify(string.format("Bluetooth: on (no connected devices, %d paired)", #(st.paired or {})))
        return
      end
      local parts = {}
      for _, dev in ipairs(st.connected) do
        local s = dev.name
        if dev.battery then s = s .. string.format(" (%d%%)", dev.battery) end
        parts[#parts + 1] = s
      end
      hypr.notify("Bluetooth: " .. table.concat(parts, ", "))
    end,
  },
}
