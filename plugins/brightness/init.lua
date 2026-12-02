local colors = require("colors")

local function targetDisplay(w, st)
  local brightness = w.shell.brightness
  local port = w.bar and w.bar.output and w.bar.output.port and w.bar.output:port()
  if port and brightness.forOutput then
    local d = brightness.forOutput(port)
    if d then return d end
  end
  return st and st.primary
end

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local d = targetDisplay(w, st)
  if not st or not st.available or not d then
    return icons.pick(custom, "unavailable", "brightness_low"), nil, colors.muted
  end
  local pct = d.percent or 0
  local key = pct <= 33 and "low" or pct <= 66 and "mid" or "high"
  local symbol = pct <= 33 and "brightness_low" or pct <= 66 and "brightness_mid" or "brightness_high"
  return icons.pick(custom, key, symbol), string.format("%d%%", pct)
end

return {
  api = 1,
  id = "brightness",
  widget = {
    defaults = { show_icon = true, step = 5, dim_percent = 20, tooltip = "Brightness" },
    setup = function(w)
      local brightness = w.shell.brightness
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(brightness, function(_, st)
        w.data.lbl:set(presentation(w, st))
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        local d = targetDisplay(w, w.shell.brightness.get())
        if d then w.shell.brightness.toggleDim(d, w.opts and w.opts.dim_percent or 20) end
      end,
      middle_click = function(w)
        local st = w.shell.brightness.get()
        if st and st.keyboard then
          w.shell.brightness.cycleKeyboard()
          local k = w.shell.brightness.get().keyboard
          if k and w.shell.notify then
            w.shell.notify(string.format("Keyboard backlight: %d/%d", k.current or 0, k.max or 0))
          end
        end
      end,
      scroll_up = function(w, ev)
        local d = targetDisplay(w, w.shell.brightness.get())
        if not d then return end
        local step = ((w.opts and w.opts.step) or 5) * math.max(1, ev and ev.steps or 1)
        w.shell.brightness.adjust(d, step)
      end,
      scroll_down = function(w, ev)
        local d = targetDisplay(w, w.shell.brightness.get())
        if not d then return end
        local step = ((w.opts and w.opts.step) or 5) * math.max(1, ev and ev.steps or 1)
        w.shell.brightness.adjust(d, -step)
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("brightness", output) end,
    toggle_dim = function(shell, output)
      local bri = shell.brightness
      if not (bri and bri.get and bri.toggleDim) then return end
      local st = bri.get()
      local port = type(output) == "table" and output.port and output:port() or output
      local d = (port and bri.forOutput and bri.forOutput(port)) or (st and st.primary)
      if d then bri.toggleDim(d, 20) end
    end,
    cycle_keyboard = function(shell)
      local bri = shell.brightness
      if not (bri and bri.get and bri.cycleKeyboard) then return end
      local st = bri.get()
      if st and st.keyboard then
        bri.cycleKeyboard()
        local k = bri.get().keyboard
        if k and shell.notify then
          shell.notify(string.format("Keyboard backlight: %d/%d", k.current or 0, k.max or 0))
        end
      end
    end,
    brightness_up = function(shell, output)
      local bri = shell.brightness
      if not (bri and bri.get and bri.adjust) then return end
      local st = bri.get()
      local port = type(output) == "table" and output.port and output:port() or output
      local d = (port and bri.forOutput and bri.forOutput(port)) or (st and st.primary)
      if d then bri.adjust(d, 5) end
    end,
    brightness_down = function(shell, output)
      local bri = shell.brightness
      if not (bri and bri.get and bri.adjust) then return end
      local st = bri.get()
      local port = type(output) == "table" and output.port and output:port() or output
      local d = (port and bri.forOutput and bri.forOutput(port)) or (st and st.primary)
      if d then bri.adjust(d, -5) end
    end,
  },
  panel = {
    title = "Brightness",
    width = 420,
    height = 420,
    placement = "center",
    open = function(view, shell)
      local bri = shell.brightness or {}
      view:bind(bri, function(v, st)
        local displays = st.displays or {}
        if st.primary then displays = { st.primary } end
        if #displays == 0 and st.available then displays = { st.primary or {} } end
        if not st.available then v:text("No display", { role = "caption" }) end
        local target = (st.primary) or displays[1]
        if target then
          v:slider({
            label = target.name or target.id or "Display",
            value = target.percent or 0,
            min = (bri.minPercent and bri.minPercent()) or 1,
            max = 100,
            step = (bri.step and bri.step()) or 5,
            onChange = function(n)
              if bri.setPercent then bri.setPercent(target, n) end
            end,
          })
          v:button("Dim", { onClick = function()
            if bri.toggleDim then bri.toggleDim(target, 20) end
          end })
        end
        if st.keyboard and bri.cycleKeyboard then
          v:button("Keyboard backlight", { onClick = function() bri.cycleKeyboard() end })
        end
      end)
    end,
  },
}
