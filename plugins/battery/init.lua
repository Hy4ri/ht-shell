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
  local level = pct <= 10 and icons.battery or pct <= 33 and icons.battery_low
    or pct <= 66 and icons.battery_mid or icons.battery_high
  local charging = w.opts and w.opts.show_status ~= false and dev.state == "charging"
  local symbol = dev.is_laptop and (custom.laptop or (charging and not custom.charging and icons.battery_charging or level))
    or custom[dev.kind] or custom.device or icons[DEVICES[dev.kind]] or level
  local suffix = charging and (type(symbol) == "string" or not dev.is_laptop or custom.charging) and (custom.charging or "+")
  if suffix and type(symbol) == "string" then symbol, suffix = symbol .. suffix, nil end
  local value = (not w.opts or w.opts.show_percentage ~= false) and string.format("%d%%", pct) or ""
  if suffix then value = suffix .. (value ~= "" and (" " .. value) or "") end
  return symbol, value
end

return {
  api = 1,
  id = "battery",
  widget = {
    defaults = {
      show_laptop = true,
      show_devices = true,
      show_percentage = true,
      show_status = true,
      tooltip = "Battery and devices",
    },
    style = { selected = colors.bar.selected },
    setup = function(w)
      local battery = w.shell.battery
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(battery, function(_, st)
        local dev = (st.laptop and st.laptop[1]) or (st.devices and st.devices[1])
        if not dev then
          w.data.lbl:set(w.shell.icons.battery, nil, colors.text.muted)
          return
        end
        local symbol, value = presentation(w, dev)
        local low = dev.state ~= "charging" and (dev.percentage or 0) <= 20
        w.data.lbl:set(symbol, value, low and colors.text.warning or nil)
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("battery", output) end,
  },
  panel = {
    title = "Battery",
    width = 380,
    height = 320,
    placement = "center",
    open = function(view, shell)
      local bat = shell.battery or {}
      view:bind(bat, function(v, st)
        local dev = st.primary or (st.devices and st.devices[1]) or {}
        local pct = dev.percent or dev.percentage or st.percent
        v:text(dev.name or "Battery")
        v:text(string.format("%s%%", tostring(pct or "--")))
        if pct then v:progress({ value = pct }) end
        if bat.formatState then v:text(bat.formatState(st) or "") end
        if dev.time_to_empty and bat.formatDuration then v:text(bat.formatDuration(dev.time_to_empty)) end
      end)
    end,
  },
}
