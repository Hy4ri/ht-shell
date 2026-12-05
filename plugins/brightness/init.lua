local colors = require("colors")

local function outputPort(output)
  if type(output) == "string" then return output end
  return output and output:port()
end

local function scroll(w, ev, direction)
  local step = w.opts.step or w.shell.brightness.step()
  w.shell.brightness.applyAdjust(direction * step * math.max(1, ev and ev.steps or 1), w.output)
end

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local d = w.shell.brightness.controlDisplay(w.output)
  if not st or not st.available or not d then
    return icons.pick(custom, "unavailable", "brightness_low"), nil, colors.fg_muted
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
      w:bindIconLabel(w.shell.brightness, presentation)
    end,
    on = {
      right_click = function(w)
        w.shell.brightness.applyToggleDim(w.opts.dim_percent or 20, w.output)
      end,
      middle_click = function(w) w:action("cycle_keyboard") end,
      scroll_up = function(w, ev) scroll(w, ev, 1) end,
      scroll_down = function(w, ev) scroll(w, ev, -1) end,
    },
  },
  actions = {
    toggle_dim = function(shell, output)
      shell.brightness.applyToggleDim(20, outputPort(output))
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
      shell.brightness.applyAdjust(shell.brightness.step(), outputPort(output))
    end,
    brightness_down = function(shell, output)
      shell.brightness.applyAdjust(-shell.brightness.step(), outputPort(output))
    end,
  },
  panel = {
    title = "Brightness",
    width = 340,
    height = 380,
    open = function(view, shell, port)
      local bri = shell.brightness
      view:bind(bri, function(v, st)
        local target = bri.controlDisplay(port)
        if not target then
          v:text(st.available and "Brightness unavailable on this monitor." or "No controllable displays.",
            { role = "caption" })
        else
          v:slider({
            label = st.target == "synced" and "All displays" or target.name or target.id or "Display",
            value = target.percent or 0,
            min = bri.controlMinPercent(target),
            max = 100,
            step = (bri.step and bri.step()) or 5,
            onChange = function(n)
              bri.applyPercent(n, port)
            end,
          })
          v:button("Dim", { onClick = function()
            bri.applyToggleDim(20, port)
          end })
        end
        if st.keyboard and bri.cycleKeyboard then
          v:button("Keyboard backlight", { onClick = function() bri.cycleKeyboard() end })
        end
      end)
    end,
  },
}
