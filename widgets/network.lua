-- Network bar widget: live connection status, optional throughput toggle, and panel modal.
--   left_click    toggle network panel (interfaces, throughput, Wi-Fi controls)
--   right_click   toggle live RX/TX speed display in the bar
--   middle_click  send quick summary notification
local hypr = require("lib.hypr")
local network = require("lib.network")

local function truncate(s, maxLen)
  if not s then return "" end
  if not maxLen or maxLen <= 0 or #s <= maxLen then return s end
  if maxLen <= 3 then return s:sub(1, maxLen) end
  return s:sub(1, maxLen - 2) .. ".."
end

local function formatBarText(w, st)
  local icons = w.opts.icons or {}
  if w.data.showSpeed and st.connected then
    return string.format(
      "↓%s ↑%s",
      network.formatRate(st.rx_rate),
      network.formatRate(st.tx_rate)
    )
  end

  if st.connecting then
    return icons.connecting or "NET..."
  end

  if not st.connected or not st.primary then
    return icons.offline or "NET --"
  end

  local p = st.primary
  if p.type == "wifi" then
    local parts = { icons.wifi or "WIFI" }
    if w.opts.show_ssid and p.ssid and p.ssid ~= "" then
      parts[#parts + 1] = truncate(p.ssid, w.opts.max_ssid)
    end
    if w.opts.show_signal and p.signal then
      parts[#parts + 1] = string.format("%d%%", p.signal)
    end
    return table.concat(parts, " ")
  elseif p.type == "ethernet" then
    return icons.ethernet or "ETH"
  elseif p.type == "vpn" then
    return icons.vpn or "VPN"
  else
    return (p.iface or "NET"):upper()
  end
end

local function syncSpeedTimer(w)
  if w.data.speedTimer then
    pcall(function() w.data.speedTimer:cancel() end)
    w.data.speedTimer = nil
  end
  if not w.data.showSpeed then return end
  network.sampleRates(false)
  local ms = w.opts.speed_interval or 1000
  local function tick()
    w.data.speedTimer = nil
    if not w.data.showSpeed or w.destroyed then return end
    network.sampleRates(false)
    if w.data.lbl then w.data.lbl:set(formatBarText(w, network.get())) end
    w.data.speedTimer = w.ctx.backend:addTimer(ms, tick)
  end
  w.data.speedTimer = w.ctx.backend:addTimer(ms, tick)
end

return {
  defaults = {
    show_ssid = true,
    show_signal = true,
    show_speed = false,
    speed_interval = 1000,
    max_ssid = 14,
    icons = {
      ethernet = "ETH",
      wifi = "WIFI",
      vpn = "VPN",
      connecting = "NET...",
      offline = "NET --",
    },
  },
  setup = function(w)
    w.data = {
      showSpeed = w.opts.show_speed == true,
      speedTimer = nil,
    }
    w.data.lbl = w:label("")
    w:subscribe(network, function(_, st)
      w.data.lbl:set(formatBarText(w, st))
    end)
    if w.data.showSpeed then
      syncSpeedTimer(w)
    end
  end,
  destroy = function(w)
    if w.data and w.data.speedTimer then
      pcall(function() w.data.speedTimer:cancel() end)
      w.data.speedTimer = nil
    end
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleNetwork(w.bar.output)
    end,
    right_click = function(w)
      w.data.showSpeed = not w.data.showSpeed
      syncSpeedTimer(w)
      if w.data.lbl then w.data.lbl:set(formatBarText(w, network.get())) end
    end,
    middle_click = function()
      local st = network.get()
      if not st.connected or not st.primary then
        hypr.notify("Network: disconnected")
        return
      end
      local p = st.primary
      local msg = string.format(
        "%s (%s) %s",
        p.name or p.iface,
        p.iface,
        p.ip4 or "no IP"
      )
      if p.type == "wifi" and p.signal then
        msg = msg .. string.format(" [%d%%]", p.signal)
      end
      if st.vpn and st.vpn.ip4 then
        msg = msg .. string.format(" | VPN %s", st.vpn.ip4)
      end
      hypr.notify(msg)
    end,
  },
}
