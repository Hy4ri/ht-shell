local colors = require("colors")

local DEVICES = {
  mouse = "mouse", keyboard = "keyboard", touchpad = "mouse",
  gaming_input = "gamepad", headphones = "headphones", headset = "headphones",
  speakers = "volume_high", phone = "phone", tablet = "tablet", pen = "pen",
  ups = "battery", wearable = "watch", remote_control = "gamepad",
  camera = "camera", bluetooth_generic = "bluetooth",
}

local function presentation(w, dev)
  local icons = w.shell.icons
  local custom = (w.opts and w.opts.icons) or {}
  local pct = dev.percentage or 0
  local opts = w.opts or {}
  local charging = opts.show_status ~= false and dev.state == "charging"
  local resolve = icons.resolve or function(v, fb) return v or fb end
  local customCharging = custom.charging and custom.charging ~= "" and resolve(custom.charging) or nil
  local customLaptop = custom.laptop and custom.laptop ~= ""
  if dev.is_laptop and opts.show_icon ~= false and opts.show_percentage ~= false
    and not customLaptop and not (charging and customCharging) then
    return icons.batteryReadout(pct, charging)
  end

  local level = pct <= 10 and icons.battery or pct <= 33 and icons.battery_low
    or pct <= 66 and icons.battery_mid or icons.battery_high
  local symbol
  if dev.is_laptop then
    if charging and type(customCharging) == "table" then
      symbol = customCharging
    elseif customLaptop then
      symbol = resolve(custom.laptop, level)
    elseif charging and not customCharging then
      symbol = icons.battery_charging
    else
      symbol = level
    end
  else
    symbol = resolve(custom[dev.kind] or custom.device, icons[DEVICES[dev.kind]] or level)
  end
  local suffix = charging and type(customCharging) ~= "table"
    and (type(symbol) == "string" or not dev.is_laptop or customCharging)
    and (customCharging or "+")
  if suffix and type(symbol) == "string" then symbol, suffix = symbol .. suffix, nil end
  local value = opts.show_percentage ~= false and string.format("%d%%", pct) or ""
  if suffix then value = suffix .. (value ~= "" and (" " .. value) or "") end
  return symbol, value
end

return {
  api = 1,
  id = "battery",
  desktop = {
    title = "Battery",
    icon = "battery",
    unframed = true,
    width = 260,
    height = 148,
    min_width = 190,
    min_height = 120,
    setup = function(view, shell, _, bounds)
      local bat = shell.battery or {}
      local width = bounds.content_width
      view:bind(bat, function(v, st)
        local stack = v:column({ gap = 2 })
        stack:text("POWER", { role = "caption", color = colors.fg_secondary, clamp = width })
        local laptop = (st.laptop and st.laptop[1]) or st.primary
        local peripherals = st.devices or {}
        if not laptop and #peripherals == 0 then
          v:text("No battery detected", { role = "caption", color = colors.fg_muted, clamp = width })
          return
        end
        if laptop then
          local pct = laptop.percentage
          local stateStr = (bat.formatState and laptop.state) and bat.formatState(laptop.state) or nil
          local line = type(pct) == "number" and ("%d%%"):format(pct) or "Charge unavailable"
          local low = laptop.state ~= "charging" and type(pct) == "number" and pct <= 20
          stack:text(line, { font_pt = 26, color = low and colors.warning or colors.fg, clamp = width })
          if stateStr and stateStr ~= "" and stateStr ~= "Unknown" then
            stack:text(stateStr, { role = "caption", clamp = width })
          end
        end
        if #peripherals == 0 then return end
        local devices = v:column({ gap = 3 })
        local slots = math.max(1, math.min(3, (bounds.height - 108) // 19))
        for i = 1, math.min(#peripherals, slots) do
          local item = peripherals[i]
          local label = item.name or (bat.formatKind and bat.formatKind(item.kind)) or "Device"
          local ipct = item.percentage
          local line = (type(ipct) == "number" and ("%d%%"):format(ipct) or "--") .. "  ·  " .. label
          local istate = (bat.formatState and item.state) and bat.formatState(item.state) or nil
          if istate and istate ~= "" and istate ~= "Unknown" then
            line = line .. " (" .. istate .. ")"
          end
          local ilow = item.state ~= "charging" and type(ipct) == "number" and ipct <= 20
          devices:text(line, { role = "caption", color = ilow and colors.warning or colors.fg_muted, clamp = width })
        end
      end)
    end,
  },
  widget = {
    defaults = {
      show_icon = true,
      show_laptop = true,
      show_devices = true,
      show_percentage = true,
      show_status = true,
      tooltip = "Battery and devices",
    },
    setup = function(w)
      w:bindIconLabel(w.shell.battery, function(widget, st)
        local dev = (st.laptop and st.laptop[1]) or (st.devices and st.devices[1])
        if not dev then return widget.shell.icons.battery, nil, colors.fg_muted end
        local symbol, value = presentation(widget, dev)
        local low = dev.state ~= "charging" and (dev.percentage or 0) <= 20
        return symbol, value, low and colors.warning or nil
      end, { icon_size = 24 })
    end,
  },
  panel = {
    title = "Battery",
    width = 340,
    height = 380,
    open = function(view, shell)
      local bat = shell.battery or {}
      view:bind(bat, function(v, st)
        local dev = st.primary or (st.devices and st.devices[1]) or (st.all and st.all[1])
        if not dev then
          v:heading("Battery")
          v:text("No battery detected", { role = "caption", color = colors.fg_muted })
          return
        end
        local pct = dev.percent or dev.percentage or st.percent
        v:heading(dev.name or "Battery")
        local stateStr = (bat.formatState and dev.state) and bat.formatState(dev.state) or nil
        local summary = string.format("%s%%", tostring(pct or "--"))
        if stateStr and stateStr ~= "" and stateStr ~= "Unknown" then
          summary = summary .. "  ·  " .. stateStr
        end
        v:text(summary)
        if pct then v:progress({ value = pct }) end
        local eta = nil
        if bat.formatDuration then
          if dev.state == "charging" and type(dev.time_to_full) == "number" and dev.time_to_full > 0 then
            local dur = bat.formatDuration(dev.time_to_full)
            if dur then eta = dur .. " until full" end
          elseif type(dev.time_to_empty) == "number" and dev.time_to_empty > 0 then
            local dur = bat.formatDuration(dev.time_to_empty)
            if dur then eta = dur .. " remaining" end
          end
        end
        if eta then v:text(eta, { role = "caption", color = colors.fg_muted }) end
        local details = {}
        if type(dev.energy_rate) == "number" and dev.energy_rate > 0.1 then
          details[#details + 1] = string.format("%.1f W", dev.energy_rate)
        end
        if type(dev.health) == "number" and dev.health > 0 then
          details[#details + 1] = string.format("Health %d%%", math.floor(dev.health + 0.5))
        end
        if #details > 0 then
          v:text(table.concat(details, "  ·  "), { role = "caption", color = colors.fg_muted })
        end
        local others = {}
        local pool = (st.all and #st.all > 0) and st.all or (st.devices or {})
        for _, item in ipairs(pool) do
          if item ~= dev and (not dev.id or item.id ~= dev.id) then
            others[#others + 1] = item
          end
        end
        if #others > 0 then
          v:separator()
          v:text("Devices", { role = "caption", color = colors.fg_muted })
          for _, item in ipairs(others) do
            local label = item.name or (bat.formatKind and bat.formatKind(item.kind)) or "Device"
            local ipct = item.percentage
            local line = string.format("%s  ·  %s%%", label, tostring(ipct or "--"))
            local istate = (bat.formatState and item.state) and bat.formatState(item.state) or nil
            if istate and istate ~= "" and istate ~= "Unknown" then
              line = line .. "  (" .. istate .. ")"
            end
            v:text(line)
          end
        end
      end)
    end,
  },
}
