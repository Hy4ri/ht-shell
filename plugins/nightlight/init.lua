local colors = require("colors")

local MAX_TEMP, MAX_GAMMA = 6500, 100

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if not st.available then
    return icons.pick(custom, "unavailable", "moon_off"), nil, colors.fg_muted
  end
  if st.blocked then return icons.pick(custom, "blocked", "warning"), nil, colors.warning end
  if not st.enabled then return icons.pick(custom, "off", "moon_off"), nil, colors.fg_muted end
  if st.auto and st.auto_phase == "day" and st.temp >= MAX_TEMP and st.gamma >= MAX_GAMMA then
    if custom and custom.auto_day then return icons.pick(custom, "on", "sun"), custom.auto_day end
    return icons.pick(custom, "on", "sun")
  end
  local parts = {}
  if opts.show_temp ~= false then
    local suffix = (st.auto and (st.auto_phase == "dusk" or st.auto_phase == "dawn")) and "~" or ""
    parts[#parts + 1] = string.format("%dK%s", st.temp, suffix)
  end
  if st.gamma and (opts.show_gamma or st.gamma < 100) then
    parts[#parts + 1] = string.format("%d%%", st.gamma)
  end
  return icons.pick(custom, "on", "moon"), table.concat(parts, " ")
end

return {
  api = 1,
  id = "nightlight",
  widget = {
    defaults = { show_icon = true, step = 250, show_temp = true, tooltip = "Night Light", show_gamma = false },
    setup = function(w)
      w:bindIconLabel(w.shell.nightlight, function(widget, st)
        local icon, val, col = presentation(widget, st)
        local nl = widget.shell.nightlight
        return icon, val, col, nl and nl.isFiltering and nl.isFiltering() or false
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle_enabled") end,
      right_click = function(w) w:action("toggle") end,
      scroll_up = function(w, ev)
        local step = ((w.opts and w.opts.step) or 250) * math.max(1, ev and ev.steps or 1)
        w.shell.nightlight.adjustTemp(-step, true)
      end,
      scroll_down = function(w, ev)
        local step = ((w.opts and w.opts.step) or 250) * math.max(1, ev and ev.steps or 1)
        w.shell.nightlight.adjustTemp(step, false)
      end,
    },
  },
  actions = {
    toggle_enabled = function(shell)
      if shell.nightlight and shell.nightlight.toggle then shell.nightlight.toggle() end
    end,
  },
  panel = {
    title = "Night light",
    width = 360,
    max_height = 420,
    open = function(view, shell)
      local PANEL_WIDTH = 360
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local nl = shell.nightlight or {}
      view:bind(nl, function(v, st)
        local available = st.available ~= false
        local header = v:row({ gap = 8, height = 28 })
        local hIcon = st.blocked and "warning" or (st.enabled and "moon" or "moon_off")
        local hColor = st.blocked and colors.warning or ((available and st.enabled) and colors.fg_secondary or colors.fg_muted)
        header:icon(hIcon, { size = 18, color = hColor, box_w = 20, box_h = 28 })
        header:text("Night light", {
          role = "title",
          height = 28,
          clamp = CONTENT_WIDTH - 28,
          clampHeight = 28,
        })

        if not available then
          local box = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("moon_off", { size = 18, color = colors.fg_muted, box_w = 20, box_h = 22 })
          box:text("Night light unavailable", { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 58 })
          return
        end

        if st.blocked then
          local warn = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 10, gap = 8, bg = colors.bg_deep, border = colors.border })
          warn:icon("warning", { size = 16, color = colors.warning, box_w = 18, box_h = 20 })
          warn:text("Night light is blocked by another color filter", {
            role = "caption",
            color = colors.warning,
            clamp = CONTENT_WIDTH - 46,
          })
        end

        local card = v:card({ width = CONTENT_WIDTH, padding = 12, gap = 10, bg = colors.bg_deep, border = colors.border })
        card:toggle(st.enabled and "Night light on" or "Night light off", {
          value = st.enabled and true or false,
          enabled = available and not st.blocked and nl.toggle ~= nil,
          onChange = function()
            if nl.toggle then nl.toggle() end
          end,
        })
        card:slider({
          label = (nl.tempLabel and st.temp and nl.tempLabel(st.temp)) or "Temperature",
          value = st.temp or 3500,
          min = 1000,
          max = 6500,
          step = 250,
          enabled = available and not st.blocked and nl.setTemp ~= nil,
          onChange = function(n)
            if nl.setTemp then nl.setTemp(n, true) end
          end,
        })
        card:toggle(st.auto and "Auto schedule on" or "Auto schedule off", {
          value = st.auto and true or false,
          enabled = available and not st.blocked and nl.toggleAuto ~= nil,
          onChange = function()
            if nl.toggleAuto then nl.toggleAuto() end
          end,
        })
      end)
    end,
  },
}
