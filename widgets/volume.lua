-- Volume bar widget: PipeWire/WirePlumber output volume, mute toggle, and audio mixer panel.
--   left_click    toggle Audio & Volume modal panel (sliders, mute, output/input switcher, app streams)
--   right_click   toggle output mute
--   middle_click  toggle microphone mute (with notification)
--   scroll_up     increase output volume
--   scroll_down   decrease output volume
local colors = require("colors")
local hypr = require("lib.hypr")
local audio = require("lib.audio")

local icons = require("lib.bar_icons")

local function presentation(w, st)
  local custom = w.opts.icons
  if not st.available or not st.sink then
    return icons.pick(custom, "unavailable", "volume_off"), nil, colors.fg_muted
  end
  local sink = st.sink
  local pct = sink.percent or 0
  local value = string.format("%d%%", pct)
  if sink.muted then
    return icons.pick(custom, "muted", "volume_off"), w.opts.show_percent_when_muted and value or nil
  end
  local key = pct == 0 and "zero" or pct <= 33 and "low" or pct <= 66 and "mid" or "high"
  local symbol = pct == 0 and "volume_zero" or pct <= 66 and "volume_low" or "volume_high"
  if w.opts.show_mic_muted and st.source and st.source.muted then
    value = value .. " " .. ((custom and custom.mic_muted) or "Mic off")
  end
  if key == "zero" and custom and not custom.zero and custom.low then return custom.low, value end
  return icons.pick(custom, key, symbol), value
end

return {
  defaults = {
    step = 5,
    tooltip = "Volume",
    show_percent_when_muted = false,
    show_mic_muted = false,
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(audio, function(_, st)
      w.data.lbl:set(presentation(w, st))
      local muted = st.sink and st.sink.muted == true or false
      w:setSelected(muted)
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleAudio(w.bar.output)
    end,
    right_click = function()
      audio.toggleMute("@DEFAULT_AUDIO_SINK@")
    end,
    middle_click = function()
      audio.toggleMute("@DEFAULT_AUDIO_SOURCE@")
      local st = audio.get()
      if st.source then
        hypr.notify(string.format(
          "Mic (%s): %s",
          audio.truncate(st.source.name, 28),
          st.source.muted and "MUTED" or string.format("%d%%", st.source.percent or 0)
        ))
      end
    end,
    scroll_up = function(w, ev)
      local step = (w.opts.step or audio.step()) * math.max(1, ev.steps or 1)
      audio.adjustVolume("@DEFAULT_AUDIO_SINK@", step)
    end,
    scroll_down = function(w, ev)
      local step = (w.opts.step or audio.step()) * math.max(1, ev.steps or 1)
      audio.adjustVolume("@DEFAULT_AUDIO_SINK@", -step)
    end,
  },
}
