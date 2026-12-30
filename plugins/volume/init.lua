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

local function resolveAudioTarget(raw)
  if raw == nil or raw == "" or raw == "sink" or raw == "output" then
    return "@DEFAULT_AUDIO_SINK@"
  end
  if raw == "source" or raw == "mic" or raw == "input" then
    return "@DEFAULT_AUDIO_SOURCE@"
  end
  return tostring(raw)
end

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
    set = function(shell, _, value, target)
      local pct = parsePercent(value)
      if not pct then return false end
      if shell.audio and shell.audio.setVolume then
        return shell.audio.setVolume(resolveAudioTarget(target), pct)
      end
      return false
    end,
  },
  panel = {
    title = "Volume",
    width = 380,
    max_height = 560,
    open = function(view, shell)
      local PANEL_WIDTH = 380
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local audio = shell.audio or {}
      local MAX_LABEL = 40
      local function trim(s)
        if not s then return "" end
        if audio.truncate then return audio.truncate(s, MAX_LABEL) end
        return s
      end
      view:bind(audio, function(v, st)
        local available = st.available ~= false
        local header = v:row({ gap = 8, height = 28 })
        local sink = st.sink
        header:icon(sink and sink.muted and "volume_off" or "volume_high", {
          size = 18,
          color = available and colors.fg_secondary or colors.fg_muted,
          box_w = 20, box_h = 28,
        })
        header:text("Volume", {
          role = "title",
          height = 28,
          clamp = CONTENT_WIDTH - 28,
          clampHeight = 28,
        })

        if not available or (not st.sink and not st.source and #(st.sinks or {}) == 0) then
          local box = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("volume_off", { size = 18, color = colors.fg_muted, box_w = 20, box_h = 22 })
          box:text("Audio unavailable", { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 58 })
          return
        end

        local outCard = v:card({ width = CONTENT_WIDTH, padding = 12, gap = 8, bg = colors.bg_deep, border = colors.border })
        local sinkHead = outCard:split(36, 8)
        local sinkTitle = sinkHead.left:text(sink and sink.name and trim(sink.name) or "Output", {
          height = 36,
          clamp = CONTENT_WIDTH - 24 - 36 - 8,
          clampHeight = 36,
        })
        sinkHead.right:button("", {
          icon = (sink and sink.muted) and "svg:volume_off" or "svg:volume_high",
          actionId = "output_mute",
          actionLabel = (sink and sink.muted) and "Unmute output" or "Mute output",
          hint = sinkTitle,
          width = 36,
          height = 36,
          variant = (sink and sink.muted) and "danger" or "secondary",
          enabled = audio.toggleMute ~= nil and sink ~= nil,
          onClick = function() audio.toggleMute("@DEFAULT_AUDIO_SINK@") end,
        })
        outCard:slider({
          label = "Output",
          value = sink and sink.percent or 0,
          min = 0,
          max = audio.maxVolume and audio.maxVolume() or 150,
          step = shell.config and shell.config("volume", "step") or 5,
          enabled = sink ~= nil and audio.setVolume ~= nil,
          onChange = function(n)
            if audio.setVolume then audio.setVolume("@DEFAULT_AUDIO_SINK@", n) end
          end,
        })

        local sinks = st.sinks or {}
        if #sinks > 0 then
          v:text("OUTPUT DEVICES", { role = "caption", color = colors.fg_muted })
          local list = #sinks > 6
            and v:scroll({ width = CONTENT_WIDTH, height = 220, gap = 4, nav = true })
            or v:column({ gap = 4 })
          for _, item in ipairs(sinks) do
            local active = item.is_default == true or (sink and item.id ~= nil and item.id == sink.id)
            list:button(trim(item.name or item.description or tostring(item.id or "Sink")), {
              alignLeft = true,
              height = 36,
              selected = active,
              onClick = function()
                if audio.setDefault and item.id then audio.setDefault(item.id) end
              end,
            })
          end
        end

        local src = st.source
        local micCard = v:card({ width = CONTENT_WIDTH, padding = 12, gap = 8, bg = colors.bg_deep, border = colors.border })
        local srcHead = micCard:split(36, 8)
        local srcTitle = srcHead.left:text(src and src.name and trim("Mic: " .. src.name) or "Microphone", {
          height = 36,
          clamp = CONTENT_WIDTH - 24 - 36 - 8,
          clampHeight = 36,
        })
        srcHead.right:button("", {
          icon = (src and src.muted) and "svg:mic_off" or "svg:mic",
          actionId = "microphone_mute",
          actionLabel = (src and src.muted) and "Unmute microphone" or "Mute microphone",
          hint = srcTitle,
          width = 36,
          height = 36,
          variant = (src and src.muted) and "danger" or "secondary",
          enabled = audio.toggleMute ~= nil and src ~= nil,
          onClick = function() audio.toggleMute("@DEFAULT_AUDIO_SOURCE@") end,
        })
      end)
    end,
  },
}
