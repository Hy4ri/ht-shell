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
    width = 380,
    max_height = 560,
    open = function(view, shell)
      local PANEL_WIDTH = 380
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local net = shell.network or {}
      if net.refresh then net.refresh(true) end
      view:bind(net, function(v, st)
        local available = st.available ~= false
        local p = st.primary
        local header = v:split(36, 8)
        local hIcon = (not available or not st.connected or not p) and "wifi_off"
          or (p.type == "ethernet" and "ethernet" or (p.type == "vpn" and "vpn" or "wifi"))
        header.left:icon(hIcon, {
          size = 18,
          color = (available and st.connected) and colors.fg_secondary or colors.fg_muted,
          box_w = 20, box_h = 36,
        })
        header.left:text("Network", {
          role = "title",
          height = 36,
          clamp = CONTENT_WIDTH - 20 - 36 - 16,
          clampHeight = 36,
        })
        header.right:button("", {
          icon = "svg:refresh",
          actionLabel = "Scan Wi-Fi networks",
          width = 36,
          height = 36,
          enabled = available and st.wifi_enabled ~= false and net.requestScan ~= nil,
          onClick = function()
            if net.requestScan then net.requestScan() end
          end,
        })

        if not available then
          local box = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("wifi_off", { size = 18, color = colors.fg_muted, box_w = 20, box_h = 22 })
          box:text("Network unavailable", { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 58 })
          return
        end

        local hero = v:card({ width = CONTENT_WIDTH, padding = 12, gap = 8, bg = colors.bg_deep, border = colors.border })
        local connLabel = st.connecting and "Connecting..."
          or (p and (p.ssid or p.name or p.iface) or "Disconnected")
        hero:text(connLabel, {
          color = (st.connected or st.connecting) and colors.fg or colors.fg_secondary,
          clamp = CONTENT_WIDTH - 24,
        })
        if p and p.ip4 then
          hero:text(p.ip4, { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 24 })
        end
        hero:toggle("Wi-Fi", {
          value = st.wifi_enabled ~= false,
          enabled = available and net.setWifiEnabled ~= nil,
          onChange = function(on)
            if net.setWifiEnabled then net.setWifiEnabled(on) end
          end,
        })
        if p and p.iface and net.disconnectDevice then
          hero:button("Disconnect", {
            height = 36,
            onClick = function() net.disconnectDevice(p.path, p.iface) end,
          })
        end

        if st.last_error and st.last_error ~= "" then
          local errCard = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 10, gap = 8, bg = colors.bg_deep, border = colors.border })
          errCard:icon("warning", { size = 16, color = colors.error, box_w = 18, box_h = 20 })
          errCard:text(tostring(st.last_error), {
            role = "caption",
            color = colors.error,
            clamp = CONTENT_WIDTH - 46,
          })
        end

        local aps = st.wifi_aps or st.access_points or st.aps or {}
        if #aps == 0 then
          local empty = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 12, gap = 8, bg = colors.surface })
          empty:text(st.wifi_enabled == false and "Wi-Fi is turned off" or (st.scanning and "Scanning for networks..." or "No networks found"), {
            role = "caption",
            color = colors.fg_muted,
            clamp = CONTENT_WIDTH - 24,
          })
          return
        end

        v:text("WI-FI NETWORKS", { role = "caption", color = colors.fg_muted })
        local list = #aps > 6
          and v:scroll({ width = CONTENT_WIDTH, height = 240, gap = 4, nav = true })
          or v:column({ gap = 4, nav = true })
        for _, ap in ipairs(aps) do
          local name = ap.ssid or ap.name or "Network"
          local label = name
          if type(ap.strength) == "number" then
            label = string.format("%s  (%d%%)", label, ap.strength)
          end
          if ap.active then label = label .. "  ·  Connected" end
          list:button(label, {
            alignLeft = true,
            height = 36,
            selected = ap.active == true,
            onClick = function()
              if net.connectWifi then net.connectWifi(ap.ssid or name) end
              if shell.panel and shell.panel.close then shell.panel.close() end
            end,
          })
        end
      end)
    end,
  },
}
