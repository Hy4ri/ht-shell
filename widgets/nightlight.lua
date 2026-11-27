-- Night Light bar widget: color temperature & brightness toggle via native Hyprland CTM.
--   left_click    toggle Night Light on/off
--   right_click   open Night Light modal panel (temperature, presets, brightness, auto mode)
--   middle_click  send status summary notification
--   scroll_up     warmer (-step K, auto-enables)
--   scroll_down   cooler (+step K)
local colors = require("colors")
local hypr = require("lib.hypr")
local nightlight = require("lib.nightlight")

local icons = require("lib.bar_icons")

local function presentation(w, st)
  local custom = w.opts.icons
  if not st.available then
    return icons.pick(custom, "unavailable", "moon_off"), nil, colors.fg_muted
  end
  if st.blocked then return icons.pick(custom, "blocked", "warning"), nil, colors.status_warning end
  if not st.enabled then return icons.pick(custom, "off", "moon_off"), nil, colors.fg_muted end
  if st.auto and st.auto_phase == "day" and st.temp >= nightlight.MAX_TEMP and st.gamma >= nightlight.MAX_GAMMA then
    if custom and custom.auto_day then return icons.pick(custom, "on", "sun"), custom.auto_day end
    return icons.pick(custom, "on", "sun")
  end
  local parts = {}
  if w.opts.show_temp ~= false then
    local suffix = (st.auto and (st.auto_phase == "dusk" or st.auto_phase == "dawn")) and "~" or ""
    parts[#parts + 1] = string.format("%dK%s", st.temp, suffix)
  end
  if st.gamma and (w.opts.show_gamma or st.gamma < 100) then
    parts[#parts + 1] = string.format("%d%%", st.gamma)
  end
  return icons.pick(custom, "on", "moon"), table.concat(parts, " ")
end

return {
  defaults = {
    step = 250,
    show_temp = true,
    tooltip = "Night Light",
    show_gamma = false,
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(nightlight, function(_, st)
      w.data.lbl:set(presentation(w, st))
      w:setSelected(nightlight.isFiltering())
    end)
  end,
  on = {
    left_click = function()
      nightlight.toggle()
    end,
    right_click = function(w)
      w.bar.app.toggleNightLight(w.bar.output)
    end,
    middle_click = function()
      local st = nightlight.get()
      if not st.available then
        hypr.notify("Night Light: CTM unavailable")
        return
      end
      if st.blocked then
        hypr.notify("Night Light: blocked by another CTM client")
        return
      end
      local mode = st.auto
        and string.format(" · %s (Day %dK -> Night %dK, %s)",
          nightlight.phaseLabel(), st.day_temp, st.night_temp, nightlight.formatWindow())
        or " · Manual"
      if st.enabled then
        hypr.notify(string.format("Night Light: ON (%dK, %d%%)%s", st.temp, st.gamma, mode))
      else
        hypr.notify(string.format("Night Light: OFF (saved %dK, %d%%)%s", st.temp, st.gamma, mode))
      end
    end,
    scroll_up = function(w, ev)
      local step = (w.opts.step or 250) * math.max(1, ev.steps or 1)
      nightlight.adjustTemp(-step, true)
    end,
    scroll_down = function(w, ev)
      local step = (w.opts.step or 250) * math.max(1, ev.steps or 1)
      nightlight.adjustTemp(step, false)
    end,
  },
}
