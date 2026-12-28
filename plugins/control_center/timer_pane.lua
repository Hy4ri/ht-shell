-- Timers tab pane for Control Center.
local colors = require("colors")
local Shared = require("./shared")

local truncate, safeGet, PANE_W, BODY_H = Shared.truncate, Shared.safeGet, Shared.PANE_W, Shared.BODY_H

local TIMER_PRESETS = {
  { "1m", 60 }, { "5m", 300 }, { "10m", 600 }, { "15m", 900 },
  { "25m", 1500 }, { "45m", 2700 }, { "1h", 3600 },
}

local function timerMetaLine(shell, t)
  if t.status == "done" then return "Finished · was " .. t.total_label end
  if t.status == "paused" then return "Paused · of " .. t.total_label .. " total" end
  local ends = ""
  if shell.text and shell.text.clock and t.ends_at_wall then
    ends = shell.text.clock(nil, nil, false, t.ends_at_wall)
  end
  return (ends ~= "" and ("Ends " .. ends) or "Running")
    .. " · of " .. t.total_label .. " total"
end

-- The form inputs live outside the bound list so the per-second tick never
-- rebuilds them; openPanel skips full repaints while this tab is active.
local function paintTimer(pane, shell, hint, form)
  local timer = shell.timer
  if not timer or not timer.start then
    pane:text("Timer service unavailable.", { role = "caption", color = colors.fg_muted })
    return
  end
  local function parsePart(txt)
    local s = tostring(txt or ""):match("^%s*(.-)%s*$") or ""
    if s == "" then return 0 end
    local n = tonumber(s)
    if n == nil or n < 0 or n ~= math.floor(n) then return nil end
    return n
  end
  local function startCustom()
    local h, m, s = parsePart(form.h), parsePart(form.m), parsePart(form.s)
    if not h or not m or not s then
      form.error = "Enter hours, minutes and seconds as whole numbers."
      if timer.refresh then timer.refresh() end
      return
    end
    form.error = nil
    local snap, err = timer.start(form.name, h * 3600 + m * 60 + s)
    if not snap then
      form.error = err or "Could not start the timer."
      if timer.refresh then timer.refresh() end
    end
  end

  pane:text("NEW TIMER", { role = "caption", color = colors.fg_secondary, clamp = PANE_W })
  pane:input({
    width = PANE_W, height = 34, value = form.name,
    placeholder = "Timer name (optional)",
    onChange = function(txt) form.name = txt or "" end,
    onSubmit = function(txt) form.name = txt or ""; startCustom() end,
  })

  local presets = pane:row(6)
  local presetW = math.floor((PANE_W - 6 * 6) / 7)
  for _, preset in ipairs(TIMER_PRESETS) do
    local secs = preset[2]
    presets:button(preset[1], {
      width = presetW, height = 32, variant = "secondary", font_pt = 11,
      onClick = function()
        form.error = nil
        local snap, err = timer.start(form.name, secs)
        if not snap then
          form.error = err
          if timer.refresh then timer.refresh() end
        end
      end,
    })
  end

  local custom = pane:row(8)
  local function partInput(key, placeholder)
    custom:input({
      width = 76, height = 34, value = form[key], placeholder = placeholder,
      onChange = function(txt) form[key] = txt or "" end,
      onSubmit = function(txt) form[key] = txt or ""; startCustom() end,
    })
  end
  partInput("h", "0h")
  partInput("m", "25m")
  partInput("s", "0s")
  custom:button("Start custom", {
    width = 150, height = 34, variant = "primary", font_pt = 12, onClick = startCustom,
  })

  pane:separator()

  local nameW = PANE_W - 160
  local list = pane:scroll({ width = PANE_W, height = BODY_H - 154, gap = 10, nav = true })
  local inner = list:column({ gap = 10, width = PANE_W })
  -- Anti-flicker: the service emits every second while a timer runs, so
  -- rebuild only when the list shape changes and otherwise update the
  -- countdown/meta/progress handles in place (see plugins/timer).
  -- Subscribe on `list`, clear only `inner`: clearing the subscribing
  -- view kills its own subscription and freezes the list (see timer).
  local paintedShape, handles
  local renderList
  local function listShape(st)
    local parts = { form.error or "", st.count, st.done }
    for _, t in ipairs(st.timers) do parts[#parts + 1] = t.id .. ":" .. t.status end
    return table.concat(parts, "|")
  end
  local function rebuildList(v, st)
    handles = {}
    if form.error then
      v:text(form.error, { role = "caption", color = colors.error, clamp = PANE_W })
    end
    if st.count == 0 then
      v:text("No timers yet. Pick a preset above.", {
        role = "caption", color = colors.fg_muted, clamp = PANE_W,
      })
      return
    end
    local head = v:split(24, 8)
    local label = st.count == 1 and "1 TIMER" or (st.count .. " TIMERS")
    head.left:text(label, { role = "caption", color = colors.fg_secondary, clamp = PANE_W - 140 })
    if st.done > 0 then
      head.right:button("Clear finished", {
        width = 128, height = 28, variant = "ghost", font_pt = 11, hint = hint,
        onClick = function() timer.clearFinished() end,
      })
    end
    for i, t in ipairs(st.timers) do
      if i > 1 then v:spacer(4) end
      local block = v:column({ gap = 4, width = PANE_W })
      local title = block:row({ gap = 8, height = 28 })
      title:text(t.name, {
        width = nameW, height = 28, clamp = nameW, clampHeight = 28, font_pt = 13,
        color = t.status == "done" and colors.warning or colors.fg,
      })
      local remaining = title:text(t.status == "done" and "Done" or t.remaining_label, {
        width = PANE_W - nameW - 8, height = 28, clampHeight = 28, center = true, font_pt = 20,
        color = t.status == "done" and colors.warning
          or (t.status == "paused" and colors.fg_secondary or colors.fg),
      })
      local bar = block:progress({ value = t.progress, fraction = true, height = 6 })
      local meta = block:text(timerMetaLine(shell, t), {
        role = "caption", color = colors.fg_muted, clamp = PANE_W,
      })
      handles[t.id] = { remaining = remaining, meta = meta, progress = bar }
      local row = block:row(6)
      if t.status == "done" then
        row:button("Restart", {
          width = 92, height = 32, variant = "primary", hint = hint,
          onClick = function() timer.restart(t.id) end,
        })
        row:button("+1m", {
          width = 60, height = 32, variant = "secondary", hint = hint, font_pt = 12,
          onClick = function() timer.extend(t.id, 60) end,
        })
        row:button("Dismiss", {
          width = 92, height = 32, variant = "secondary", hint = hint,
          onClick = function() timer.dismiss(t.id) end,
        })
      else
        row:button(t.status == "running" and "Pause" or "Resume", {
          width = 88, height = 32, hint = hint,
          variant = t.status == "paused" and "primary" or "secondary",
          onClick = function() timer.toggle(t.id) end,
        })
        row:button("+1m", {
          width = 60, height = 32, variant = "secondary", hint = hint, font_pt = 12,
          onClick = function() timer.extend(t.id, 60) end,
        })
        row:button("+5m", {
          width = 60, height = 32, variant = "secondary", hint = hint, font_pt = 12,
          onClick = function() timer.extend(t.id, 300) end,
        })
        row:button("Restart", {
          width = 84, height = 32, variant = "ghost", hint = hint,
          onClick = function() timer.restart(t.id) end,
        })
        row:button("Cancel", {
          width = 80, height = 32, variant = "danger", hint = hint,
          onClick = function() timer.cancel(t.id) end,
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
      for _, t in ipairs(st.timers) do
        local h = handles and handles[t.id]
        if h then
          h.remaining:set(t.status == "done" and "Done" or t.remaining_label)
          h.meta:set(timerMetaLine(shell, t))
          h.progress:set(t.progress)
        end
      end
    end
  end
  list:subscribe(timer, renderList)
end


return {
  paintTimer = paintTimer,
}
