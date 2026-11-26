-- Bluetooth bar widget: live adapter/connection status and BlueZ modal panel.
--   left_click    toggle Bluetooth panel (power, scan, pair, connect/disconnect, forget)
--   right_click   toggle Bluetooth adapter power on/off
--   middle_click  send quick summary notification
local hypr = require("lib.hypr")
local bluetooth = require("lib.bluetooth")

local function truncate(s, maxLen)
  if not s then return "" end
  if not maxLen or maxLen <= 0 or #s <= maxLen then return s end
  if maxLen <= 3 then return s:sub(1, maxLen) end
  return s:sub(1, maxLen - 2) .. ".."
end

local function formatBarText(w, st)
  local icons = w.opts.icons or {}
  if not st.available then
    return icons.unavailable or "BT --"
  end

  if not st.powered then
    if w.opts.hide_when_off then return "" end
    return icons.off or "BT OFF"
  end

  local n = #(st.connected or {})
  if n == 1 then
    local dev = st.connected[1]
    local parts = { icons.connected or "BT" }
    if w.opts.show_name and dev.name and dev.name ~= "" then
      parts[#parts + 1] = truncate(dev.name, w.opts.max_name)
    end
    if w.opts.show_battery and dev.battery then
      parts[#parts + 1] = string.format("%d%%", dev.battery)
    end
    return table.concat(parts, " ")
  elseif n > 1 then
    return string.format("%s %d", icons.connected or "BT", n)
  end

  if st.discovering then
    return icons.scanning or "BT..."
  end

  return icons.on or "BT"
end

return {
  defaults = {
    show_name = true,
    show_battery = true,
    max_name = 14,
    hide_when_off = false,
    icons = {
      on = "BT",
      off = "BT OFF",
      connected = "BT",
      scanning = "BT...",
      unavailable = "BT --",
    },
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:label("")
    w:subscribe(bluetooth, function(_, st)
      w.data.lbl:set(formatBarText(w, st))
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
