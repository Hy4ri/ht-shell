-- Timer plugin: bar chip, desktop card, and panel over the shared
-- shell.timer service (lib/timer.lua). The same named timers appear in the
-- Control Center's Timer tab; every surface binds the service, so they all
-- show the same countdowns.
local colors = require("colors")

local PRESETS = {
  { "1m", 60 }, { "5m", 300 }, { "10m", 600 }, { "15m", 900 },
  { "25m", 1500 }, { "45m", 2700 }, { "1h", 3600 },
}
local PANEL_W = 396
local PANEL_PAD = 14
local CONTENT_W = PANEL_W - PANEL_PAD * 2

local function clockText(shell, ts)
  local text = shell.text and shell.text.clock
  if text and ts then return text(nil, nil, false, ts) end
  return ""
end

local function statusColor(t)
  if t.status == "done" then return colors.warning end
  if t.status == "paused" then return colors.fg_secondary end
  return colors.fg
end

local function metaLine(shell, t)
  if t.status == "done" then
    return "Finished · was " .. t.total_label
  elseif t.status == "paused" then
    return "Paused · of " .. t.total_label .. " total"
  end
  local ends = clockText(shell, t.ends_at_wall)
  return (ends ~= "" and ("Ends " .. ends) or "Running")
    .. " · of " .. t.total_label .. " total"
end

-- Soonest timer that can still be paused/extended (running first, then paused).
local function activeTimer(st)
  if st.next then return st.next end
  for _, t in ipairs(st.timers) do
    if t.status == "paused" then return t end
  end
  return nil
end

local function firstDone(st)
  for _, t in ipairs(st.timers) do
    if t.status == "done" then return t end
  end
  return nil
end

local function scrollStepMin(w)
  local mins = w.shell.config and w.shell.config("timer", "scroll_minutes")
  if type(mins) ~= "number" then
    mins = w.opts and tonumber(w.opts.scroll_minutes) or 1
  end
  if mins < 1 then mins = 1 end
  return math.floor(mins)
end

local function scrollStepSec(w)
  return scrollStepMin(w) * 60
end

-- ---------------------------------------------------------------------------
-- Panel

local function timerControls(timer, t, compact)
  return {
    toggleLabel = t.status == "running" and "Pause" or "Resume",
    toggle = function() timer.toggle(t.id) end,
    plus1 = function() timer.extend(t.id, 60) end,
    plus5 = function() timer.extend(t.id, 300) end,
    restart = function() timer.restart(t.id) end,
    cancel = function() timer.cancel(t.id) end,
    dismiss = function() timer.dismiss(t.id) end,
  }
end

local function paintTimerList(v, shell, st, width, nameW, handles)
  local timer = shell.timer
  if st.count == 0 then
    v:text("No timers yet. Pick a preset above.", {
      role = "caption", color = colors.fg_muted, clamp = width,
    })
    return
  end

  local head = v:split(24, 8)
  local label = st.count == 1 and "1 TIMER" or (st.count .. " TIMERS")
  head.left:text(label, { role = "caption", color = colors.fg_secondary, clamp = width - 140 })
  if st.done > 0 then
    head.right:button("Clear finished", {
      width = 128, height = 36, variant = "ghost", font_pt = 11,
      onClick = function() timer.clearFinished() end,
    })
  end

  for i, t in ipairs(st.timers) do
    if i > 1 then v:spacer(4) end
    local ctl = timerControls(timer, t, false)
    local block = v:column({ gap = 4, width = width })
    local title = block:row({ gap = 8, height = 28 })
    title:text(t.name, {
      width = nameW, height = 28, clamp = nameW, clampHeight = 28, font_pt = 13,
      color = t.status == "done" and colors.warning or colors.fg,
    })
    local remaining = title:text(t.status == "done" and "Done" or t.remaining_label, {
      width = width - nameW - 8, height = 28, center = true, font_pt = 20,
      color = statusColor(t),
    })
    local bar = block:progress({ value = t.progress, fraction = true, height = 6 })
    local meta = block:text(metaLine(shell, t), { role = "caption", color = colors.fg_muted, clamp = width })
    if handles then handles[t.id] = { remaining = remaining, meta = meta, progress = bar } end

    local row = block:row(6)
    if t.status == "done" then
      row:button("Restart", {
        width = 92, height = 36, variant = "primary", onClick = ctl.restart,
      })
      row:button("+1m", {
        width = 60, height = 36, variant = "secondary", font_pt = 12, onClick = ctl.plus1,
      })
      row:button("Dismiss", {
        width = 92, height = 36, variant = "secondary", onClick = ctl.dismiss,
      })
    else
      row:button(ctl.toggleLabel, {
        width = 80, height = 36,
        variant = t.status == "paused" and "primary" or "secondary",
        onClick = ctl.toggle,
      })
      row:button("+1m", {
        width = 56, height = 36, variant = "secondary", font_pt = 12, onClick = ctl.plus1,
      })
      row:button("+5m", {
        width = 56, height = 36, variant = "secondary", font_pt = 12, onClick = ctl.plus5,
      })
      row:button("Restart", {
        width = 76, height = 36, variant = "ghost", onClick = ctl.restart,
      })
      row:button("Cancel", {
        width = 76, height = 36, variant = "danger", onClick = ctl.cancel,
      })
    end
  end
end

local function openPanel(view, shell)
  local timer = shell.timer
  local draftName = ""
  local draft = { h = "0", m = "25", s = "0" }
  local formError = nil

  local function parsePart(txt)
    local s = tostring(txt or ""):match("^%s*(.-)%s*$") or ""
    if s == "" then return 0 end
    local n = tonumber(s)
    if n == nil or n < 0 or n ~= math.floor(n) then return nil end
    return n
  end

  local function startCustom()
    local h, m, s = parsePart(draft.h), parsePart(draft.m), parsePart(draft.s)
    if not h or not m or not s then
      formError = "Enter hours, minutes and seconds as whole numbers."
      timer.refresh()
      return
    end
    local total = h * 3600 + m * 60 + s
    -- Clear before start(): it emits synchronously, so a lingering error
    -- would paint until the next tick's rebuild.
    formError = nil
    local snap, err = timer.start(draftName, total)
    if not snap then
      formError = err or "Could not start the timer."
      timer.refresh()
    end
  end

  view:text("NEW TIMER", { role = "caption", color = colors.fg_secondary, clamp = CONTENT_W })
  view:input({
    width = CONTENT_W, height = 36,
    value = "",
    placeholder = "Timer name (optional)",
    onChange = function(txt) draftName = txt or "" end,
    onSubmit = function(txt) draftName = txt or ""; startCustom() end,
  })

  local presets = view:row(6)
  local presetW = math.floor((CONTENT_W - 6 * 6) / 7)
  for _, preset in ipairs(PRESETS) do
    local secs = preset[2]
    presets:button(preset[1], {
      width = presetW, height = 36, variant = "secondary", font_pt = 11,
      onClick = function()
        formError = nil
        local snap, err = timer.start(draftName, secs)
        if not snap then
          formError = err
          timer.refresh()
        end
      end,
    })
  end

  local custom = view:row(8)
  local function partInput(key, placeholder)
    custom:input({
      width = 64, height = 36, value = draft[key], placeholder = placeholder,
      onChange = function(txt) draft[key] = txt or "" end,
      onSubmit = function(txt) draft[key] = txt or ""; startCustom() end,
    })
  end
  partInput("h", "0h")
  partInput("m", "25m")
  partInput("s", "0s")
  custom:button("Start custom", {
    width = 152, height = 36, variant = "primary", font_pt = 12, onClick = startCustom,
  })

  view:separator()

  -- Scroll height is a max, not fixed: the panel grows with the list (up to
  -- the panel max_height below), then the scroll area takes over.
  local live = view:scroll({ width = CONTENT_W, height = 360, gap = 8, nav = true })
  local inner = live:column({ gap = 8, width = CONTENT_W })
  -- The service emits every second while a timer runs. Rebuilding the list
  -- on each tick flickers and drops hover/scroll state, so rebuild only
  -- when the list shape changes (ids/statuses/error) and otherwise update
  -- the countdown text, meta line, and progress bar in place.
  -- Invariant: subscribe on `live`, clear only `inner`. view:subscribe
  -- registers its stop callback on the subscribing view's scope, so
  -- clearing that same view unsubscribes it forever (the first paint
  -- killed the subscription and the list froze); clearing a child only
  -- stops resources registered on the child subtree.
  local paintedShape, handles
  local renderList
  local function listShape(st)
    local parts = { formError or "", st.count, st.done }
    for _, t in ipairs(st.timers) do parts[#parts + 1] = t.id .. ":" .. t.status end
    return table.concat(parts, "|")
  end
  renderList = function(st)
    local shape = listShape(st)
    if shape ~= paintedShape then
      if inner:clear(function() renderList(timer.get()) end) == false then return end
      paintedShape = shape
      handles = {}
      if formError then
        inner:text(formError, { role = "caption", color = colors.error, clamp = CONTENT_W })
      end
      paintTimerList(inner, shell, st, CONTENT_W, CONTENT_W - 130, handles)
      -- Resize the panel to the new list height (modal caps it at max_height).
      if view.fit then pcall(function() view:fit() end) end
      if view.relayout then pcall(function() view:relayout() end) end
    else
      for _, t in ipairs(st.timers) do
        local h = handles and handles[t.id]
        if h then
          h.remaining:set(t.status == "done" and "Done" or t.remaining_label)
          h.meta:set(metaLine(shell, t))
          h.progress:set(t.progress)
        end
      end
    end
  end
  live:subscribe(timer, renderList)
end

-- ---------------------------------------------------------------------------
-- Desktop card

local function desktopSetup(view, shell, _opts, bounds)
  local timer = shell.timer
  local width = bounds.content_width
  view:text("TIMERS", { role = "caption", color = colors.fg_secondary, clamp = width })
  local body = view:column({ gap = 8 })
  -- Subscribe on `body`, rebuild only `inner` (see the panel invariant:
  -- clearing the subscribing view would kill the subscription).
  local inner = body:column({ gap = 8 })
  local showPresets = bounds.height >= 230
  local budget = bounds.height - (showPresets and 96 or 52)
  local slots = math.max(1, math.min(4, budget // 84))
  -- Same anti-flicker contract as the panel: rebuild on shape change only,
  -- otherwise set() the live handles in place on each one-second tick.
  local paintedShape, handles
  local renderList
  local function listShape(st)
    if st.count == 0 then return "empty|" .. tostring(showPresets) end
    local parts = { "list", tostring(showPresets) }
    for i, t in ipairs(st.timers) do
      if i <= slots then parts[#parts + 1] = t.id .. ":" .. t.status end
    end
    if st.count > slots then parts[#parts + 1] = "overflow:" .. (st.count - slots) end
    return table.concat(parts, "|")
  end
  local function rebuildList(v, st)
    handles = {}
    if st.count == 0 then
      v:text("No timers running", {
        font_pt = 20, color = colors.fg_muted, clamp = width, clampHeight = 30,
      })
      v:text("Start one with a preset below.", {
        role = "caption", clamp = width,
      })
    else
      for i, t in ipairs(st.timers) do
        if i > slots then
          v:text(("+" .. "%d more in the timer panel"):format(st.count - slots), {
            role = "caption", color = colors.fg_muted, clamp = width,
          })
          break
        end
        local ctl = timerControls(timer, t, true)
        local block = v:column({ gap = 3, width = width })
        local title = block:row(6)
        title:text(t.name, {
          width = width - 84, clamp = width - 84, font_pt = 12,
          color = t.status == "done" and colors.warning or colors.fg,
        })
        local remaining = title:text(t.status == "done" and "Done" or t.remaining_label, {
          width = 78, center = true, font_pt = 16, color = statusColor(t),
        })
        local bar = block:progress({ value = t.progress, fraction = true, height = 5 })
        handles[t.id] = { remaining = remaining, progress = bar }
        local row = block:row(6)
        if t.status == "done" then
          row:button("Restart", {
            width = 76, height = 28, variant = "primary", font_pt = 11, onClick = ctl.restart,
          })
          row:button("Dismiss", {
            width = 76, height = 28, variant = "secondary", font_pt = 11, onClick = ctl.dismiss,
          })
        else
          row:button(ctl.toggleLabel, {
            width = 72, height = 28, variant = "ghost", font_pt = 11,
            fg = colors.fg_secondary, onClick = ctl.toggle,
          })
          row:button("+1m", {
            width = 48, height = 28, variant = "ghost", font_pt = 11,
            fg = colors.fg_secondary, onClick = ctl.plus1,
          })
          row:button("Cancel", {
            width = 64, height = 28, variant = "ghost", font_pt = 11,
            fg = colors.fg_secondary, onClick = ctl.cancel,
          })
        end
        if i < slots then v:spacer(2) end
      end
    end

    if st.count == 0 or showPresets then
      local row = v:row(6)
      local presetW = math.max(48, math.min(64, math.floor((width - 12) / 3)))
      for _, preset in ipairs({ PRESETS[3], PRESETS[5], PRESETS[7] }) do
        local secs = preset[2]
        row:button("+" .. preset[1], {
          width = presetW, height = 30, variant = "secondary", font_pt = 11,
          onClick = function() timer.start(nil, secs) end,
        })
      end
    end
  end
  renderList = function(st)
    local shape = listShape(st)
    if shape ~= paintedShape then
      if inner:clear(function() renderList(timer.get()) end) == false then return end
      paintedShape = shape
      rebuildList(inner, st)
    else
      for i, t in ipairs(st.timers) do
        if i > slots then break end
        local h = handles and handles[t.id]
        if h then
          h.remaining:set(t.status == "done" and "Done" or t.remaining_label)
          h.progress:set(t.progress)
        end
      end
    end
  end
  body:subscribe(timer, renderList)
end

-- ---------------------------------------------------------------------------
-- Bar widget

local function truncate(shell, s, n)
  if shell and shell.text and shell.text.truncate then return shell.text.truncate(s, n) end
  if type(s) ~= "string" then return "" end
  local count = utf8.len(s)
  if count and count > n then return s:sub(1, utf8.offset(s, n) - 1) .. "…" end
  return s
end

local function barTip(shell, st, stepMin)
  if st.count == 0 then
    return "Timer\nClick to start a timer."
  end
  local lines = { "Timers" }
  for _, t in ipairs(st.timers) do
    if t.status == "done" then
      lines[#lines + 1] = t.name .. " — finished"
    elseif t.status == "paused" then
      lines[#lines + 1] = ("%s — paused at %s"):format(t.name, t.remaining_label)
    else
      lines[#lines + 1] = ("%s — %s left, ends %s"):format(
        t.name, t.remaining_label, clockText(shell, t.ends_at_wall))
    end
  end
  lines[#lines + 1] = ("Click: controls · Right-click: pause/resume · "
    .. "Scroll: ±%dm · Middle: cancel/dismiss"):format(stepMin)
  return table.concat(lines, "\n")
end

return {
  api = 1,
  id = "timer",

  settings = {
    {
      key = "hide_when_idle", scope = "instance", type = "boolean",
      default = false, label = "Hide bar chip when no timer is active",
    },
    {
      key = "show_name", scope = "instance", type = "boolean",
      default = false, label = "Show the next timer's name in the bar chip",
    },
    {
      key = "scroll_minutes", scope = "plugin", type = "number",
      min = 1, max = 60, default = 1, label = "Scroll extend step (minutes)",
    },
  },

  desktop = {
    title = "Timers",
    icon = "timer",
    unframed = true,
    width = 300,
    height = 270,
    min_width = 220,
    min_height = 170,
    setup = desktopSetup,
  },

  widget = {
    defaults = {
      show_icon = true,
      hide_when_idle = false,
      show_name = false,
      tooltip = "Timer",
    },
    style = { fg = "fg", selected = "accent_bg" },
    setup = function(w)
      local icons = w.shell.icons
      local timer = w.shell.timer
      local lbl = w:iconLabel({ color = colors.fg_secondary, text_color = w.style.fg })
      local stepMin = scrollStepMin(w)

      w:subscribe(timer, function(_, st)
        if st.count == 0 then
          if w.opts.hide_when_idle then
            lbl:set(nil, nil)
          elseif w.opts.show_icon == false then
            lbl:set(nil, "Timer", colors.fg_muted)
          else
            lbl:set(icons.pick(w.opts.icons, "idle", "timer"), nil, colors.fg_muted)
          end
          w:setSelected(false)
        else
          local done = firstDone(st)
          if done then
            local value = st.done > 1 and ("Done +%d"):format(st.done - 1) or "Done"
            lbl:set(icons.pick(w.opts.icons, "done", "bell"), value, colors.warning)
            w:setSelected(true)
          elseif st.next then
            local nx = st.next
            local value = nx.remaining_label
            if w.opts.show_name then value = truncate(w.shell, nx.name, 14) .. " " .. value end
            local others = st.count - 1
            if others > 0 and not w.opts.show_name then
              value = value .. " +" .. others
            end
            lbl:set(icons.pick(w.opts.icons, "running", "timer"), value, colors.accent)
            w:setSelected(false)
          else
            local paused = activeTimer(st)
            local value = paused and paused.remaining_label or nil
            if paused and w.opts.show_name then
              value = truncate(w.shell, paused.name, 14) .. " " .. value
            end
            if paused and not w.opts.show_name and st.count > 1 then
              value = value .. " +" .. (st.count - 1)
            end
            lbl:set(icons.pick(w.opts.icons, "paused", "pause"), value, colors.fg_secondary)
            w:setSelected(false)
          end
        end
        if w.tip then w:tip(barTip(w.shell, st, stepMin)) end
      end)
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w, ev)
        local timer = w.shell.timer
        local target = activeTimer(timer.get())
        if target then timer.toggle(target.id) end
        -- No w:default fallback: Widget:default re-dispatches this same
        -- handler, which recurses to a stack overflow when idle.
      end,
      middle_click = function(w)
        local timer = w.shell.timer
        local st = timer.get()
        local done = firstDone(st)
        if done then
          timer.dismiss(done.id)
          return
        end
        local target = activeTimer(st)
        if target then timer.cancel(target.id) end
      end,
      scroll_up = function(w, ev)
        local timer = w.shell.timer
        local steps = math.max(1, ev and ev.steps or 1)
        local st = timer.get()
        local target = activeTimer(st) or firstDone(st)
        if target then timer.extend(target.id, scrollStepSec(w) * steps) end
      end,
      scroll_down = function(w, ev)
        local timer = w.shell.timer
        local steps = math.max(1, ev and ev.steps or 1)
        local target = activeTimer(timer.get())
        if target then timer.extend(target.id, -scrollStepSec(w) * steps) end
      end,
    },
  },

  actions = {
    toggle = function(shell, output)
      if shell.panel and shell.panel.toggle then shell.panel.toggle("timer", output) end
    end,
    pause_next = function(shell)
      local timer = shell.timer
      local target = timer and activeTimer(timer.get())
      if target then timer.toggle(target.id) end
    end,
    cancel_next = function(shell)
      local timer = shell.timer
      if not timer then return end
      local st = timer.get()
      local done = firstDone(st)
      if done then
        timer.dismiss(done.id)
        return
      end
      local target = activeTimer(st)
      if target then timer.cancel(target.id) end
    end,
  },

  panel = {
    title = "Timers",
    width = PANEL_W,
    max_height = 600,
    padding = PANEL_PAD,
    gap = 10,
    open = openPanel,
  },
}
