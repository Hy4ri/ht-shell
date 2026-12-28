-- Media bar widget: current track with optional inline transport controls.
--   item prev / play_pause / next   transport
--   item info / left_click panel    toggle media panel
local colors = require("colors")

local function formatTrack(w, p)
  local title = p.title or ""
  local artist = p.artist or ""
  local raw
  if title ~= "" and artist ~= "" and w.opts.show_artist ~= false then
    raw = title .. " - " .. artist
  elseif title ~= "" then
    raw = title
  elseif artist ~= "" then
    raw = artist
  else
    raw = p.identity or "Media"
  end
  return w.shell.media.truncate(raw, w.opts.max_len or 32)
end

local function isVisiblePlayer(w, p)
  if not p then return false end
  if w.opts.hide_when_stopped and p.status == "Stopped" then return false end
  return true
end

local function render(w, st)
  local icons = w.shell.icons
  local p = st.active
  local visible = isVisiblePlayer(w, p)
  local custom = w.opts.icons

  if not visible then
    local empty = w.opts.hide_when_empty ~= false and "" or (w.opts.empty_text or "No media")
    local key = "EMPTY:" .. empty
    if key == w.data.key then return end
    w.data.key = key
    w:clearItems()
    if empty == "" then
      w:setContent(w:box(0))
    else
      local it = w:item({
        name = "empty",
        data = { action = "panel" },
        padding = w.opts.item_padding,
        content = w:badge(icons.pick(custom, "music", "music"), empty, { color = colors.fg_muted }),
      })
      local box = w:box(0)
      box:add_child(it.el)
      w:setContent(box)
    end
    return
  end

  local playing = p.status == "Playing"
  local playKey = playing and "pause" or "play"
  local playGlyph = icons.pick(custom, playKey, playKey)
  local trackText = formatTrack(w, p)
  local showControls = w.opts.show_controls ~= false
  local canPrev = p.can_go_previous ~= false
  local canNext = p.can_go_next ~= false

  local key = table.concat({
    p.bus,
    p.status,
    trackText,
    showControls and "C" or "N",
    canPrev and "1" or "0",
    canNext and "1" or "0",
  }, "|")

  if key == w.data.key then return end
  w.data.key = key

  w:clearItems()
  local box = w:box(w.opts.gap)

  if showControls then
    box:add_child(w:item({
      name = "prev",
      data = { action = "prev" },
      padding = w.opts.control_padding,
      content = w:iconOrText(icons.pick(custom, "prev", "prev"), "Prev", {
        icon_size = 14,
        color = canPrev and colors.fg_secondary or colors.fg_muted,
      }),
    }).el)
    box:add_child(w:item({
      name = "play_pause",
      data = { action = "play_pause" },
      padding = w.opts.control_padding,
      content = w:iconOrText(playGlyph, playing and "Pause" or "Play", {
        icon_size = 14,
        color = not playing and colors.fg_secondary or nil,
      }),
    }).el)
    box:add_child(w:item({
      name = "next",
      data = { action = "next" },
      padding = w.opts.control_padding,
      content = w:iconOrText(icons.pick(custom, "next", "next"), "Next", {
        icon_size = 14,
        color = canNext and colors.fg_secondary or colors.fg_muted,
      }),
    }).el)
  end

  box:add_child(w:item({
    name = "info",
    data = { action = "panel" },
    padding = w.opts.item_padding,
    content = w:badge(not showControls and icons.pick(custom, "music", "music") or nil, trackText, {
      color = not playing and colors.fg_muted or nil,
    }),
  }).el)

  w:setContent(box)
end

local function desktopMedia(view, shell, _, bounds)
  local media = shell.media
  local width = bounds.content_width
  local transportWidth = math.min(width, 300)
  local sideWidth = (transportWidth - 22) // 3
  view:text("NOW PLAYING", { role = "caption", color = colors.fg_secondary })
  local body = view:column({ gap = 8 })
  body:bind(media, function(v, st)
    local p = st.active
    if not p then
      v:text(st.available and "Nothing playing" or "Media unavailable")
      return
    end
    v:text(p.title ~= "" and p.title or p.identity, {
      font_pt = math.max(14, math.min(19, width // 12)), clamp = width, clampHeight = 29,
    })
    v:text(p.artist ~= "" and p.artist or p.identity, { role = "caption", clamp = width })

    if transportWidth < 168 then return end
    local transport = v:row(8)
    local playing = p.status == "Playing"
    local function button(label, width, allowed, run)
      transport:button(label, {
        variant = "ghost", width = width, height = 36,
        font_pt = 11, fg = colors.fg_secondary,
        enabled = p.can_control == true and allowed == true,
        onClick = function()
          local current = media.get().active
          if current and current.bus == p.bus then run(current.bus) end
        end,
      })
    end
    button("Prev", sideWidth, p.can_go_previous, media.previous)
    local canToggle = (playing and p.can_pause) or (not playing and p.can_play)
    button(playing and "Pause" or "Play", math.min(102, transportWidth - 16 - sideWidth * 2), canToggle, media.playPause)
    button("Next", sideWidth, p.can_go_next, media.next)
  end)
end

return {
  api = 1,
  desktop = { title = "Media", icon = "music", unframed = true, height = 156, min_width = 214, min_height = 148, setup = desktopMedia },
  defaults = {
    show_icon = true,
    show_controls = false, -- Inline bar buttons only; the panel always has transport controls.
    show_artist = true,
    hide_when_empty = true,
    hide_when_stopped = false,
    empty_text = "No media",
    max_len = 32,
    gap = 1,
    control_padding = 5,
    item_padding = 6,
    padding = 0,
    scroll_action = "none",
    volume_step = 0.05,
    tooltip = "Media",
  },

  setup = function(w)
    w.data = { key = nil }
    w:subscribe(w.shell.media, render)
  end,
  on = {
    left_click = function(w, ev)
      local act = ev.item and ev.item.data and ev.item.data.action or "panel"
      if act == "prev" then
        w.shell.media.previous()
      elseif act == "play_pause" then
        w.shell.media.playPause()
      elseif act == "next" then
        w.shell.media.next()
      else
        w:action("toggle")
      end
    end,
    right_click = function(w)
      local st = w.shell.media.get()
      if st.active then w.shell.media.playPause() end
    end,
    middle_click = function(w)
      local st = w.shell.media.get()
      if #st.players > 1 then
        local nxt = w.shell.media.cyclePlayer(1)
        if nxt then
          local label = nxt.title ~= "" and nxt.title or nxt.identity
          w.shell.hypr.notify(string.format("Media: %s (%s)", nxt.identity, label))
        end
        return
      end
      local p = st.active
      if not p then
        w.shell.hypr.notify("Media: nothing playing")
        return
      end
      local track = p.title ~= "" and p.title or p.identity
      if p.artist ~= "" then track = track .. " - " .. p.artist end
      w.shell.hypr.notify(string.format("%s [%s]: %s", p.identity, p.status, track))
    end,
    scroll_up = function(w)
      local st = w.shell.media.get()
      if not st.active then return end
      if w.opts.scroll_action == "track" then
        w.shell.media.previous()
      elseif w.opts.scroll_action == "volume" and st.active.volume ~= nil then
        w.shell.media.setVolume(st.active.volume + (w.opts.volume_step or 0.05))
      end
    end,
    scroll_down = function(w)
      local st = w.shell.media.get()
      if not st.active then return end
      if w.opts.scroll_action == "track" then
        w.shell.media.next()
      elseif w.opts.scroll_action == "volume" and st.active.volume ~= nil then
        w.shell.media.setVolume(st.active.volume - (w.opts.volume_step or 0.05))
      end
    end,
  },
  actions = {
    play_pause = function(shell)
      if shell.media and shell.media.playPause then shell.media.playPause() end
    end,
    next = function(shell)
      if shell.media and shell.media.next then shell.media.next() end
    end,
    previous = function(shell)
      if shell.media and shell.media.previous then shell.media.previous() end
    end,
    stop = function(shell)
      if shell.media and shell.media.stop then shell.media.stop() end
    end,
    cycle_player = function(shell)
      if not (shell.media and shell.media.cyclePlayer) then return end
      local nxt = shell.media.cyclePlayer(1)
      if nxt and shell.hypr and shell.hypr.notify then
        local label = nxt.title ~= "" and nxt.title or nxt.identity
        shell.hypr.notify(string.format("Media: %s (%s)", nxt.identity, label))
      end
    end,
  },
  panel = {
    title = "Media",
    width = 360,
    max_height = 420,
    open = function(view, shell)
      local media = shell.media or {}
      view:bind(media, function(v, st)
        st = st or {}
        local contentW = 360 - 24
        local player = st.active or st.player or st.current
        if type(player) ~= "table" or next(player) == nil then
          local box = v:card({ dir = "row", padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("music", { size = 18, color = colors.fg_muted })
          box:text(st.available == false and "Media unavailable" or "Nothing playing", {
            role = "caption", color = colors.fg_muted, clamp = contentW - 56,
          })
          for _, p in ipairs(st.players or {}) do
            local pbus = p.bus or p.name
            v:button(p.identity or p.short_name or p.name or "Player", {
              height = 36,
              onClick = function()
                if media.selectPlayer and pbus then media.selectPlayer(pbus) end
              end,
            })
          end
          return
        end
        local title = (type(player.title) == "string" and player.title ~= "") and player.title
          or (player.identity or player.short_name or player.name or "Media")
        local hero = v:card({ padding = 14, gap = 6, bg = colors.bg_deep, border = colors.border })
        hero:text(title, { clamp = contentW - 28, clampHeight = 22 })
        if type(player.artist) == "string" and player.artist ~= "" then
          hero:text(player.artist, { role = "caption", color = colors.fg_secondary, clamp = contentW - 28 })
        end
        local bus = player.bus or player.name
        local playing = player.status == "Playing"
        local hint = hero:text("Playback controls", { role = "caption", color = colors.fg_muted, clamp = contentW - 28 })
        local transport = hero:row(8)
        local function button(icon, name, id, allowed, run)
          transport:button("", {
            icon = "svg:" .. icon, actionLabel = name, actionId = id, hint = hint,
            width = 44, height = 36,
            enabled = type(run) == "function" and player.can_control ~= false and allowed ~= false,
            onClick = function() run(bus) end,
          })
        end
        local canToggle
        if playing then canToggle = player.can_pause else canToggle = player.can_play end
        button("prev", "Previous track", "previous", player.can_go_previous, media.previous)
        button(playing and "pause" or "play", playing and "Pause" or "Play", "play_pause", canToggle, media.playPause)
        button("next", "Next track", "next", player.can_go_next, media.next)
        for _, p in ipairs(st.players or {}) do
          local pbus = p.bus or p.name
          v:button(p.identity or p.short_name or p.name or "Player", {
            height = 36,
            selected = bus ~= nil and pbus == bus,
            onClick = function()
              if media.selectPlayer and pbus then media.selectPlayer(pbus) end
            end,
          })
        end
      end)
    end,
  },
}
