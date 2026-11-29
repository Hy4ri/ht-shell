local colors = require("colors")

local function truncate(s, n)
  if not s or not n or #s <= n then return s end
  return s:sub(1, math.max(0, n - 1)) .. "…"
end

local function presentation(w, st)
  local icons = w.shell.icons
  local network = w.shell.network
  local custom = w.opts and w.opts.icons
  if w.data and w.data.showSpeed and st.connected and network.formatRate then
    return nil, string.format("↓%s ↑%s", network.formatRate(st.rx_rate), network.formatRate(st.tx_rate))
  end
  if st.connecting then return icons.pick(custom, "connecting", "wifi"), "…" end
  if not st.connected or not st.primary then
    return icons.pick(custom, "offline", "wifi_off"), nil, colors.text.muted
  end
  local p = st.primary
  local opts = w.opts or {}
  if p.type == "wifi" then
    local parts = {}
    if opts.show_ssid ~= false and p.ssid and p.ssid ~= "" then
      parts[#parts + 1] = truncate(p.ssid, opts.max_ssid or 14)
    end
    if opts.show_signal ~= false and p.signal then parts[#parts + 1] = string.format("%d%%", p.signal) end
    return icons.pick(custom, "wifi", "wifi"), table.concat(parts, " ")
  elseif p.type == "ethernet" then
    return icons.pick(custom, "ethernet", "ethernet")
  elseif p.type == "vpn" then
    return icons.pick(custom, "vpn", "vpn")
  end
  return icons.ethernet, p.iface
end

return {
  api = 1,
  id = "network",
  widget = {
    defaults = {
      show_ssid = true,
      tooltip = "Network",
      show_signal = true,
      show_speed = false,
      speed_interval = 1000,
      max_ssid = 14,
    },
    setup = function(w)
      local network = w.shell.network
      w.data = { showSpeed = w.opts and w.opts.show_speed == true }
      w.data.lbl = w:iconLabel()
      w:subscribe(network, function(_, st)
        w.data.lbl:set(presentation(w, st))
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        w.data.showSpeed = not w.data.showSpeed
        if w.data.lbl then w.data.lbl:set(presentation(w, w.shell.network.get() or {})) end
      end,
      middle_click = function(w)
        if not w.shell.notify then return end
        local st = w.shell.network.get() or {}
        if not st.connected or not st.primary then
          w.shell.notify("Network: disconnected")
          return
        end
        local p = st.primary
        w.shell.notify(string.format("%s (%s) %s", p.name or p.iface, p.iface, p.ip4 or "no IP"))
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("network", output) end,
  },
  panel = {
    title = "Network",
    width = 420,
    height = 480,
    placement = "center",
    open = function(view, shell)
      local net = shell.network or {}
      view:bind(net, function(v, st)
        local p = st.primary
        v:text(p and (p.ssid or p.name or p.iface) or "Disconnected")
        if p and p.ip4 then v:text(p.ip4) end
        v:button(st.wifi_enabled == false and "Enable Wi-Fi" or "Disable Wi-Fi", { onClick = function()
          if net.setWifiEnabled then net.setWifiEnabled(st.wifi_enabled == false) end
        end })
        v:button("Scan", { onClick = function() if net.requestScan then net.requestScan() end end })
        if p and p.iface and net.disconnectDevice then
          v:button("Disconnect", { onClick = function() net.disconnectDevice(p.path, p.iface) end })
        end
        for _, ap in ipairs(st.access_points or st.aps or {}) do
          local name = ap.ssid or ap.name or "Network"
          v:button(name, { onClick = function()
            if net.connectWifi then net.connectWifi(ap.ssid or name) end
          end })
        end
      end)
    end,
  },
}
