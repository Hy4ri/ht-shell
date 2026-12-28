local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if not st.available then
    return icons.pick(custom, "unavailable", "bluetooth_off"), nil, colors.fg_muted
  end
  if not st.powered then
    if opts.hide_when_off then return nil end
    return icons.pick(custom, "off", "bluetooth_off"), nil, colors.fg_muted
  end
  local connected = st.connected or {}
  if #connected == 1 then
    local dev, parts = connected[1], {}
    if opts.show_name ~= false and dev.name and dev.name ~= "" then
      local trunc = w.shell.text and w.shell.text.truncate
      parts[#parts + 1] = trunc and trunc(dev.name, opts.max_name or 14) or dev.name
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
      show_icon = true,
      show_name = true,
      show_battery = true,
      max_name = 14,
      tooltip = "Bluetooth",
      hide_when_off = false,
    },
    setup = function(w)
      w:bindIconLabel(w.shell.bluetooth, presentation)
    end,
    on = {
      right_click = function(w) w:action("toggle_power") end,
    },
  },
  actions = {
    toggle_power = function(shell)
      local bt = shell.bluetooth
      local st = bt and bt.get and bt.get() or {}
      if st.available and bt.setPowered then bt.setPowered(not st.powered) end
    end,
  },
  panel = {
    title = "Bluetooth",
    width = 380,
    max_height = 560,
    open = function(view, shell)
      local PANEL_WIDTH = 380
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local bt = shell.bluetooth or {}
      view:bind(bt, function(v, st)
        local available = st.available ~= false
        local header = v:split(36, 8)
        header.left:icon(st.powered and "bluetooth" or "bluetooth_off", {
          size = 18,
          color = (available and st.powered) and colors.fg_secondary or colors.fg_muted,
          box_w = 20, box_h = 36,
        })
        header.left:text("Bluetooth", {
          role = "title",
          height = 36,
          clamp = CONTENT_WIDTH - 20 - 36 - 16,
          clampHeight = 36,
        })
        header.right:button("", {
          icon = "svg:refresh",
          actionLabel = st.discovering and "Stop Bluetooth scan" or "Scan for Bluetooth devices",
          width = 36,
          height = 36,
          enabled = available and st.powered == true and bt.setDiscovering ~= nil,
          onClick = function()
            if bt.setDiscovering then bt.setDiscovering(not st.discovering) end
          end,
        })

        if not available then
          local box = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("bluetooth_off", { size = 18, color = colors.fg_muted, box_w = 20, box_h = 22 })
          box:text("Bluetooth unavailable", { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 58 })
          return
        end

        local ctrl = v:card({ width = CONTENT_WIDTH, padding = 10, gap = 8, bg = colors.bg_deep, border = colors.border })
        ctrl:toggle(st.powered and "Bluetooth on" or "Bluetooth off", {
          value = st.powered and true or false,
          enabled = available and bt.setPowered ~= nil,
          onChange = function(on)
            if bt.setPowered then bt.setPowered(on) end
          end,
        })
        if st.discovering then
          ctrl:text("Scanning for nearby devices...", { role = "caption", color = colors.fg_muted })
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

        local paired = st.paired or st.devices or {}
        local discovered = st.discovered or {}
        local busy = st.busy or {}
        local totalRows = #paired + #discovered

        if totalRows == 0 then
          local empty = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 12, gap = 8, bg = colors.surface })
          empty:text(st.discovering and "Scanning for devices..." or (st.powered and "No devices" or "Turn on Bluetooth to see devices"), {
            role = "caption",
            color = colors.fg_muted,
            clamp = CONTENT_WIDTH - 24,
          })
          return
        end

        local list = totalRows > 6
          and v:scroll({ width = CONTENT_WIDTH, height = 280, gap = 4, nav = true })
          or v:column({ gap = 4, nav = true })

        if #paired > 0 then
          list:text("PAIRED", { role = "caption", color = colors.fg_muted })
          for _, dev in ipairs(paired) do
            local label = dev.name or dev.address or "Device"
            if busy[dev.path] then
              label = label .. "  ·  Working..."
            elseif dev.connected then
              label = label .. "  ·  Connected"
              if type(dev.battery) == "number" then
                label = label .. string.format(" (%d%%)", math.floor(dev.battery + 0.5))
              end
            end
            list:button(label, {
              alignLeft = true,
              height = 36,
              selected = dev.connected == true,
              onClick = function()
                if dev.connected and bt.disconnect then bt.disconnect(dev.path)
                elseif bt.connect then bt.connect(dev.path) end
                if shell.panel and shell.panel.close then shell.panel.close() end
              end,
            })
          end
        end
        if #discovered > 0 then
          if #paired > 0 then list:spacer(6) end
          list:text("NEARBY", { role = "caption", color = colors.fg_muted })
          for _, dev in ipairs(discovered) do
            local label = dev.name or dev.address or "Device"
            label = label .. (busy[dev.path] and "  ·  Pairing..." or "  ·  Pair")
            list:button(label, {
              alignLeft = true,
              height = 36,
              onClick = function()
                if bt.pair then bt.pair(dev.path)
                elseif bt.connect then bt.connect(dev.path) end
                if shell.panel and shell.panel.close then shell.panel.close() end
              end,
            })
          end
        end
      end)
    end,
  },
}
