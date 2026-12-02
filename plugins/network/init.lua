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
    return icons.pick(custom, "offline", "wifi_off"), nil, colors.muted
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
      show_icon = true,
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
    placement = "bar",
    open = function(view, shell)
      local net = shell.network or {}
      if net.refresh then net.refresh(true) end
      view:bind(net, function(v, st)
        local p = st.primary
        v:text(p and (p.ssid or p.name or p.iface) or "Disconnected")
        if p and p.ip4 then v:text(p.ip4, { role = "caption" }) end
        v:toggle("Wi-Fi", {
          value = st.wifi_enabled ~= false,
          onChange = function(on)
            if net.setWifiEnabled then net.setWifiEnabled(on) end
          end,
        })
        v:button("Scan", { onClick = function() if net.requestScan then net.requestScan() end end })
        if p and p.iface and net.disconnectDevice then
          v:button("Disconnect", { onClick = function() net.disconnectDevice(p.path, p.iface) end })
        end
        local aps = st.wifi_aps or st.access_points or st.aps or {}
        if #aps > 0 then
          local list = v:scroll({ width = 388, height = 220, gap = 4, nav = true })
          for _, ap in ipairs(aps) do
            local name = ap.ssid or ap.name or "Network"
            local label = name
            if type(ap.strength) == "number" then
              label = string.format("%s  (%d%%)", label, ap.strength)
            end
            if ap.active then label = label .. "  ·  Connected" end
            list:button(label, {
              alignLeft = true,
              selected = ap.active == true,
              onClick = function()
                if net.connectWifi then net.connectWifi(ap.ssid or name) end
                if shell.panel and shell.panel.close then shell.panel.close() end
              end,
            })
          end
        end
      end)
    end,
  },
}
