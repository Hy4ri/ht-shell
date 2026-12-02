local colors = require("colors")

local MAX_TEMP, MAX_GAMMA = 6500, 100

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local opts = w.opts or {}
  if not st.available then
    return icons.pick(custom, "unavailable", "moon_off"), nil, colors.muted
  end
  if st.blocked then return icons.pick(custom, "blocked", "warning"), nil, colors.warning end
  if not st.enabled then return icons.pick(custom, "off", "moon_off"), nil, colors.muted end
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
    style = { selected = colors.accent_bg },
    setup = function(w)
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(w.shell.nightlight, function(_, st)
        w.data.lbl:set(presentation(w, st))
        if w.setSelected and w.shell.nightlight.isFiltering then
          w:setSelected(w.shell.nightlight.isFiltering())
        end
      end)
    end,
    on = {
      left_click = function(w)
        if w.shell.nightlight.toggle then w.shell.nightlight.toggle() end
      end,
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
    toggle = function(shell, output) shell.panel.toggle("nightlight", output) end,
    toggle_enabled = function(shell)
      if shell.nightlight and shell.nightlight.toggle then shell.nightlight.toggle() end
    end,
  },
  panel = {
    title = "Night light",
    width = 420,
    height = 420,
    placement = "center",
    open = function(view, shell)
      local nl = shell.nightlight or {}
      view:bind(nl, function(v, st)
        v:toggle(st.enabled and "Night light on" or "Night light off", {
          value = st.enabled and true or false,
          onChange = function()
            if nl.toggle then nl.toggle() end
          end,
        })
        v:slider({
          label = (nl.tempLabel and st.temp and nl.tempLabel(st.temp)) or "Temperature",
          value = st.temp or 3500, min = 1000, max = 6500, step = 250,
          onChange = function(n)
            if nl.setTemp then nl.setTemp(n, true) end
          end,
        })
        v:toggle(st.auto and "Auto on" or "Auto off", {
          value = st.auto and true or false,
          onChange = function()
            if nl.toggleAuto then nl.toggleAuto() end
          end,
        })
      end)
    end,
  },
}
