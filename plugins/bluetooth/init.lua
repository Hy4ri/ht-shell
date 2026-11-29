local colors = require("colors")

local function truncate(s, n)
  if not s or not n or #s <= n then return s end
  return s:sub(1, math.max(0, n - 1)) .. "…"
end

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if not st.available then
    return icons.pick(custom, "unavailable", "bluetooth_off"), nil, colors.text.muted
  end
  if not st.powered then
    if opts.hide_when_off then return nil end
    return icons.pick(custom, "off", "bluetooth_off"), nil, colors.text.muted
  end
  local connected = st.connected or {}
  if #connected == 1 then
    local dev, parts = connected[1], {}
    if opts.show_name ~= false and dev.name and dev.name ~= "" then
      parts[#parts + 1] = truncate(dev.name, opts.max_name or 14)
    end
    if opts.show_battery ~= false and dev.battery then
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
  api = 1,
  id = "bluetooth",
  widget = {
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
      w:subscribe(w.shell.bluetooth, function(_, st)
        w.data.lbl:set(presentation(w, st))
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        local st = w.shell.bluetooth.get() or {}
        if st.available then w.shell.bluetooth.setPowered(not st.powered) end
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("bluetooth", output) end,
  },
  panel = {
    title = "Bluetooth",
    width = 420,
    height = 480,
    placement = "center",
    open = function(view, shell)
      local bt = shell.bluetooth or {}
      view:bind(bt, function(v, st)
        v:toggle(st.powered and "Bluetooth on" or "Bluetooth off", {
          value = st.powered and true or false,
          onChange = function(on)
            if bt.setPowered then bt.setPowered(on) end
          end,
        })
        v:button(st.discovering and "Stop scan" or "Scan", { onClick = function()
          if bt.setDiscovering then bt.setDiscovering(not st.discovering) end
        end })
        for _, dev in ipairs(st.paired or st.devices or {}) do
          local label = dev.name or dev.address or "Device"
          if dev.connected then label = label .. " (connected)" end
          v:button(label, { onClick = function()
            if dev.connected and bt.disconnect then bt.disconnect(dev.path)
            elseif bt.connect then bt.connect(dev.path) end
          end })
        end
      end)
    end,
  },
}
