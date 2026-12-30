local colors = require("colors")

local function parsePercent(raw)
  if type(raw) == "number" then
    if raw ~= raw or math.abs(raw) == math.huge then return nil end
    return raw
  end
  if type(raw) ~= "string" then return nil end
  local s = raw:match("^%s*(.-)%s*$"):gsub("%%$", "")
  local n = tonumber(s)
  if not n or n ~= n or math.abs(n) == math.huge then return nil end
  return n
end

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
    set = function(shell, output, value, targetPort)
      local pct = parsePercent(value)
      if not pct then return false end
      local bri = shell.brightness
      if not bri then return false end
      if type(targetPort) == "string" and targetPort ~= "" then
        local d = (bri.forOutput and bri.forOutput(targetPort)) or (bri.find and bri.find(targetPort))
        if d and bri.setPercent then return bri.setPercent(d, pct) end
        return false
      end
      if bri.applyPercent then
        return bri.applyPercent(pct, outputPort(output))
      end
      return false
    end,
  },
  panel = {
    title = "Brightness",
    width = 360,
    max_height = 420,
    open = function(view, shell, port)
      local PANEL_WIDTH = 360
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local bri = shell.brightness or {}
      view:bind(bri, function(v, st)
        local target = bri.controlDisplay and bri.controlDisplay(port) or nil
        local header = v:row({ gap = 8, height = 28 })
        header:icon(target and "brightness_high" or "brightness_low", {
          size = 18,
          color = target and colors.fg_secondary or colors.fg_muted,
          box_w = 20, box_h = 28,
        })
        header:text("Brightness", {
          role = "title",
          height = 28,
          clamp = CONTENT_WIDTH - 28,
          clampHeight = 28,
        })

        if not target then
          local box = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("brightness_low", { size = 18, color = colors.fg_muted, box_w = 20, box_h = 22 })
          box:text(st.available and "Brightness unavailable on this monitor." or "No controllable displays.", {
            role = "caption",
            color = colors.fg_muted,
            clamp = CONTENT_WIDTH - 58,
          })
        else
          local card = v:card({ width = CONTENT_WIDTH, padding = 12, gap = 10, bg = colors.bg_deep, border = colors.border })
          card:slider({
            label = st.target == "synced" and "All displays" or target.name or target.id or "Display",
            value = target.percent or 0,
            min = bri.controlMinPercent and bri.controlMinPercent(target) or 0,
            max = 100,
            step = (bri.step and bri.step()) or 5,
            onChange = function(n)
              if bri.applyPercent then bri.applyPercent(n, port) end
            end,
          })
          local actions = card:row({ gap = 8 })
          actions:button("Dim", {
            height = 36,
            onClick = function()
              if bri.applyToggleDim then bri.applyToggleDim(20, port) end
            end,
          })
        end

        if st.keyboard and bri.cycleKeyboard then
          v:button("Keyboard backlight", {
            height = 36,
            alignLeft = true,
            onClick = function() bri.cycleKeyboard() end,
          })
        end
      end)
    end,
  },
}
