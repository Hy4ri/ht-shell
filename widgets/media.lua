-- Media bar widget: shows current song/video playing with inline transport controls.
--   item prev       previous track
--   item play_pause toggle play / pause
--   item next       next track
--   item info       open media control modal panel
--   right_click     toggle play / pause
--   middle_click    cycle active player (if multiple) or show now-playing notification
local colors = require("colors")
local hypr = require("lib.hypr")
local media = require("lib.media")

local icons = require("lib.bar_icons")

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
  return media.truncate(raw, w.opts.max_len or 32)
end

local function isVisiblePlayer(w, p)
  if not p then return false end
  if w.opts.hide_when_stopped and p.status == "Stopped" then return false end
  return true
end

local function render(w, st)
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
        content = w:badge(icons.music, empty, { color = colors.fg_muted }),
      })
      local box = w:box(0)
      box:addChild(it.el)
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
    local prevItem = w:item({
      name = "prev",
      data = { action = "prev" },
      padding = w.opts.control_padding,
      content = w:icon(icons.pick(custom, "prev", "prev"), {
        icon_size = 14,
        color = canPrev and colors.fg_soft or colors.fg_muted,
      }),
    })
    box:addChild(prevItem.el)

    local ppItem = w:item({
      name = "play_pause",
      data = { action = "play_pause" },
      padding = w.opts.control_padding,
      content = w:icon(playGlyph, {
        icon_size = 14,
        color = playing and colors.fg_strong or colors.fg_soft,
      }),
    })
    box:addChild(ppItem.el)

    local nextItem = w:item({
      name = "next",
      data = { action = "next" },
      padding = w.opts.control_padding,
      content = w:icon(icons.pick(custom, "next", "next"), {
        icon_size = 14,
        color = canNext and colors.fg_soft or colors.fg_muted,
      }),
    })
    box:addChild(nextItem.el)
  end

  local infoItem = w:item({
    name = "info",
    data = { action = "panel" },
    padding = w.opts.item_padding,
    content = w:badge(not showControls and icons.music or nil, trackText, {
      color = playing and colors.fg or colors.fg_muted,
    }),
  })
  box:addChild(infoItem.el)

  w:setContent(box)
end

return {
  defaults = {
    show_controls = true,
    show_artist = true,
    hide_when_empty = true,
    hide_when_stopped = false,
    empty_text = "No media",
    max_len = 32,
    gap = 1,
    control_padding = 5,
    item_padding = 6,
    padding = 0,
    scroll_action = "none", -- "none" | "track" | "volume"
    volume_step = 0.05,
    tooltip = "Media",
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = { key = nil }
    w:subscribe(media, render)
  end,
  on = {
    left_click = function(w, ev)
      local act = ev.item and ev.item.data and ev.item.data.action or "panel"
      if act == "prev" then
        media.previous()
      elseif act == "play_pause" then
        media.playPause()
      elseif act == "next" then
        media.next()
      else
        w.bar.app.toggleMedia(w.bar.output)
      end
    end,
    right_click = function()
      local st = media.get()
      if st.active then
        media.playPause()
      end
    end,
    middle_click = function()
      local st = media.get()
      if #st.players > 1 then
        local nxt = media.cyclePlayer(1)
        if nxt then
          local label = nxt.title ~= "" and nxt.title or nxt.identity
          hypr.notify(string.format("Media: %s (%s)", nxt.identity, label))
        end
        return
      end
      local p = st.active
      if not p then
        hypr.notify("Media: nothing playing")
        return
      end
      local track = p.title ~= "" and p.title or p.identity
      if p.artist ~= "" then track = track .. " - " .. p.artist end
      hypr.notify(string.format("%s [%s]: %s", p.identity, p.status, track))
    end,
    scroll_up = function(w)
      local st = media.get()
      if not st.active then return end
      if w.opts.scroll_action == "track" then
        media.previous()
      elseif w.opts.scroll_action == "volume" and st.active.volume ~= nil then
        media.setVolume(st.active.volume + (w.opts.volume_step or 0.05))
      end
    end,
    scroll_down = function(w)
      local st = media.get()
      if not st.active then return end
      if w.opts.scroll_action == "track" then
        media.next()
      elseif w.opts.scroll_action == "volume" and st.active.volume ~= nil then
        media.setVolume(st.active.volume - (w.opts.volume_step or 0.05))
      end
    end,
  },
}
