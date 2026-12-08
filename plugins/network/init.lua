local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local opts = w.opts or {}
  local custom = opts.icons
  st = st or {}
  if st.connecting then return icons.pick(custom, "connecting", "wifi"), "…" end
  if not st.connected or not st.primary then
    return icons.pick(custom, "offline", "wifi_off"), nil, colors.fg_muted
  end
  local p = st.primary
  local icon, parts = nil, {}
  if p.type == "wifi" then
    icon = icons.pick(custom, "wifi", "wifi")
    if opts.show_ssid ~= false and p.ssid and p.ssid ~= "" then
      local trunc = w.shell.text and w.shell.text.truncate
      parts[#parts + 1] = trunc and trunc(p.ssid, opts.max_ssid or 14) or p.ssid
    end
    if opts.show_signal ~= false and p.signal then parts[#parts + 1] = string.format("%d%%", p.signal) end
  elseif p.type == "ethernet" then
    icon = icons.pick(custom, "ethernet", "ethernet")
  elseif p.type == "vpn" then
    icon = icons.pick(custom, "vpn", "vpn")
  else
    icon = icons.ethernet
    parts[#parts + 1] = p.iface
  end
  if w.data.showSpeed then
    local fmt = w.shell.network.formatRate
    parts[#parts + 1] = fmt and st.rates_available
      and string.format("↓%s ↑%s", fmt(st.rx_rate), fmt(st.tx_rate)) or "↓… ↑…"
  end
  return icon, #parts > 0 and table.concat(parts, " ") or nil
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
      max_ssid = 14,
    },
    setup = function(w)
      local net = w.shell.network
      local data = { showSpeed = w.opts and w.opts.show_speed == true }
      w.data = data
      w:bindIconLabel({ subscribe = function(fn)
        local stop
        local function resubscribe()
          if stop then stop() end
          local subscribe = (data.showSpeed and net.subscribeRates) or net.subscribe
          stop = subscribe(fn)
        end
        data.toggleSpeed = function()
          data.showSpeed = not data.showSpeed
          resubscribe()
        end
        resubscribe()
        return function() if stop then stop() end end
      end }, presentation)
    end,
    on = {
      right_click = function(w) w.data.toggleSpeed() end,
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
  desktop = {
    title = "Network",
    icon = "globe",
    unframed = true,
    width = 240,
    height = 116,
    min_width = 200,
    min_height = 104,
    setup = function(view, shell, _, bounds)
      local net = shell.network or {}
      local width = bounds and bounds.content_width or 216
      local stack = view:column({ gap = 3 })
      stack:text("NETWORK", { role = "caption", color = colors.fg_secondary })
      local nameLbl = stack:text("", { font_pt = 16, clamp = width })
      local statusLbl = stack:text("", { role = "caption", clamp = width })
      local rateLbl = stack:text("", { role = "caption", color = colors.fg_secondary, clamp = width })
      view:subscribe({ subscribe = net.subscribeRates or net.subscribe, get = net.get }, function(st)
        st = st or {}
        if st.connecting then
          nameLbl:set("Connecting...")
          statusLbl:set(st.primary and (st.primary.ssid or st.primary.name or st.primary.iface) or "")
          rateLbl:set("")
          return
        end
        if not st.connected or not st.primary then
          nameLbl:set("Disconnected")
          statusLbl:set(st.has_wifi and st.wifi_enabled == false and "Wi-Fi off" or "No active connection")
          rateLbl:set("")
          return
        end
        local p = st.primary
        local connName = (p.ssid and p.ssid ~= "" and p.ssid) or p.name or p.iface or "Connected"
        nameLbl:set(connName)

        local details = {}
        if p.type == "wifi" and type(p.signal) == "number" then
          details[#details + 1] = string.format("Signal %d%%", p.signal)
        elseif p.type and p.type ~= "" then
          details[#details + 1] = p.type
        end
        statusLbl:set(table.concat(details, "  ·  "))

        local fmt = net.formatRate
        if fmt and st.rates_available then
          rateLbl:set(string.format("↓ %s   ↑ %s", fmt(st.rx_rate or 0), fmt(st.tx_rate or 0)))
        else
          rateLbl:set("Speed unavailable")
        end
      end)
    end,
  },
  panel = {
    title = "Network",
    width = 360,
    height = 460,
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
          local list = v:scroll({ width = 336, height = 220, gap = 4, nav = true })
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
