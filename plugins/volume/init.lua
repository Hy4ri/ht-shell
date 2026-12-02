local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  if not st.available or not st.sink then
    return icons.pick(custom, "unavailable", "volume_off"), nil, colors.muted
  end
  local sink = st.sink
  local pct = sink.percent or 0
  local value = string.format("%d%%", pct)
  if sink.muted then
    local show = w.opts and w.opts.show_percent_when_muted
    return icons.pick(custom, "muted", "volume_off"), show and value or nil
  end
  local key = pct == 0 and "zero" or pct <= 33 and "low" or pct <= 66 and "mid" or "high"
  local symbol = pct == 0 and "volume_zero" or pct <= 66 and "volume_low" or "volume_high"
  if w.opts and w.opts.show_mic_muted and st.source and st.source.muted then
    value = value .. " " .. ((custom and custom.mic_muted) or "Mic off")
  end
  if key == "zero" and custom and not custom.zero and custom.low then return custom.low, value end
  return icons.pick(custom, key, symbol), value
end

return {
  api = 1,
  id = "volume",
  settings = {
    { key = "step", scope = "plugin", type = "number", min = 1, max = 100, default = 5, label = "Volume step (%)" },
  },
  widget = {
    defaults = {
      show_icon = true,
      tooltip = "Volume",
      show_percent_when_muted = false,
      show_mic_muted = false,
    },
    style = { selected = colors.accent_bg },
    setup = function(w)
      local audio = w.shell.audio
      w.data = {}
      w.data.lbl = w:iconLabel()
      w:subscribe(audio, function(_, st)
        w.data.lbl:set(presentation(w, st))
        local muted = st.sink and st.sink.muted == true or false
        if w.setSelected then w:setSelected(muted) end
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        w.shell.audio.toggleMute("@DEFAULT_AUDIO_SINK@")
      end,
      middle_click = function(w)
        local audio = w.shell.audio
        audio.toggleMute("@DEFAULT_AUDIO_SOURCE@")
        local st = audio.get()
        if st and st.source and w.shell.notify then
          local name = st.source.name or "mic"
          if audio.truncate then name = audio.truncate(name, 28) end
          w.shell.notify(string.format(
            "Mic (%s): %s",
            name,
            st.source.muted and "MUTED" or string.format("%d%%", st.source.percent or 0)
          ))
        end
      end,
      scroll_up = function(w, ev)
        local n = w.shell.config and w.shell.config("volume", "step")
        if type(n) ~= "number" then n = 5 end
        w.shell.audio.adjustVolume("@DEFAULT_AUDIO_SINK@", n * math.max(1, ev and ev.steps or 1))
      end,
      scroll_down = function(w, ev)
        local n = w.shell.config and w.shell.config("volume", "step")
        if type(n) ~= "number" then n = 5 end
        w.shell.audio.adjustVolume("@DEFAULT_AUDIO_SINK@", -n * math.max(1, ev and ev.steps or 1))
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("volume", output) end,
    toggle_mute = function(shell)
      if shell.audio and shell.audio.toggleMute then shell.audio.toggleMute("@DEFAULT_AUDIO_SINK@") end
    end,
    toggle_mic_mute = function(shell)
      if not (shell.audio and shell.audio.toggleMute) then return end
      shell.audio.toggleMute("@DEFAULT_AUDIO_SOURCE@")
      local st = shell.audio.get and shell.audio.get()
      if st and st.source and shell.notify then
        local name = st.source.name or "mic"
        if shell.audio.truncate then name = shell.audio.truncate(name, 28) end
        shell.notify(string.format(
          "Mic (%s): %s",
          name,
          st.source.muted and "MUTED" or string.format("%d%%", st.source.percent or 0)
        ))
      end
    end,
    volume_up = function(shell)
      local n = shell.config and shell.config("volume", "step")
      if type(n) ~= "number" then n = 5 end
      if shell.audio and shell.audio.adjustVolume then shell.audio.adjustVolume("@DEFAULT_AUDIO_SINK@", n) end
    end,
    volume_down = function(shell)
      local n = shell.config and shell.config("volume", "step")
      if type(n) ~= "number" then n = 5 end
      if shell.audio and shell.audio.adjustVolume then shell.audio.adjustVolume("@DEFAULT_AUDIO_SINK@", -n) end
    end,
  },
  panel = {
    title = "Volume",
    width = 420,
    height = 480,
    placement = "center",
    open = function(view, shell)
      local audio = shell.audio or {}
      local MAX_LABEL = 40
      local function trim(s)
        if not s then return "" end
        if audio.truncate then return audio.truncate(s, MAX_LABEL) end
        return s
      end
      view:bind(audio, function(v, st)
        local sink = st.sink or {}
        v:text(sink.name and trim(sink.name) or "Output")
        if sink.muted then v:text("Muted", { role = "caption", color = colors.warning }) end
        v:button(sink.muted and "Unmute" or "Mute", { onClick = function()
          if audio.toggleMute then audio.toggleMute("@DEFAULT_AUDIO_SINK@") end
        end })
        v:slider({
          label = "Output",
          value = sink.percent or 0, min = 0,
          max = audio.maxVolume and audio.maxVolume() or 150,
          step = shell.config and shell.config("volume", "step") or 5,
          onChange = function(n)
            if audio.setVolume then audio.setVolume("@DEFAULT_AUDIO_SINK@", n) end
          end,
        })
        for _, item in ipairs(st.sinks or {}) do
          v:button(trim(item.name or item.description or tostring(item.id or "Sink")), { onClick = function()
            if audio.setDefault and item.id then audio.setDefault(item.id) end
          end })
        end
        local src = st.source or {}
        v:text(src.name and trim("Mic: " .. src.name) or "Microphone")
        v:button(src.muted and "Unmute mic" or "Mute mic", { onClick = function()
          if audio.toggleMute then audio.toggleMute("@DEFAULT_AUDIO_SOURCE@") end
        end })
      end)
    end,
  },
}
