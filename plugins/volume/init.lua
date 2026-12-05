local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  if not st.available or not st.sink then
    return icons.pick(custom, "unavailable", "volume_off"), nil, colors.fg_muted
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
    setup = function(w)
      w:bindIconLabel(w.shell.audio, function(widget, st)
        local icon, val, col = presentation(widget, st)
        local muted = st.sink and st.sink.muted == true or false
        return icon, val, col, muted
      end)
    end,
    on = {
      right_click = function(w) w:action("toggle_mute") end,
      middle_click = function(w) w:action("toggle_mic_mute") end,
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
    width = 360,
    height = 460,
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
        local sinkHead = v:split(36, 8)
        local sinkTitle = sinkHead.left:text(sink.name and trim(sink.name) or "Output", { clamp = 272 })
        sinkHead.right:button("", {
          icon = sink.muted and "svg:volume_off" or "svg:volume_high", actionId = "output_mute",
          actionLabel = sink.muted and "Unmute output" or "Mute output", hint = sinkTitle,
          width = 44, height = 36, variant = sink.muted and "danger" or "secondary",
          enabled = audio.toggleMute ~= nil and st.sink ~= nil,
          onClick = function() audio.toggleMute("@DEFAULT_AUDIO_SINK@") end,
        })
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
        local srcHead = v:split(36, 8)
        local srcTitle = srcHead.left:text(src.name and trim("Mic: " .. src.name) or "Microphone", { clamp = 272 })
        srcHead.right:button("", {
          icon = src.muted and "svg:mic_off" or "svg:mic", actionId = "microphone_mute",
          actionLabel = src.muted and "Unmute microphone" or "Mute microphone", hint = srcTitle,
          width = 44, height = 36, variant = src.muted and "danger" or "secondary",
          enabled = audio.toggleMute ~= nil and st.source ~= nil,
          onClick = function() audio.toggleMute("@DEFAULT_AUDIO_SOURCE@") end,
        })
      end)
    end,
  },
}
