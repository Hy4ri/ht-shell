local colors = require("colors")

local MONTHS = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}
local WEEKDAYS = { "Su", "Mo", "Tu", "We", "Th", "Fr", "Sa" }
local WEEK_STARTS = { { "Mon", 2 }, { "Sun", 1 }, { "Sat", 7 } }
local VIEWS = { { "Month", 1, 68 }, { "3 Months", 3, 91 }, { "Year", 12, 55 } }
local WIDTH = { [1] = 326, [3] = 508, [12] = 676 }
local PADDING = 12

local function shift(year, month, delta)
  local offset = month - 1 + delta
  return year + offset // 12, offset % 12 + 1
end

local function atNoon(year, month, day)
  return os.time({ year = year, month = month, day = day, hour = 12 })
end

local function daysIn(year, month)
  return tonumber(os.date("%d", atNoon(year, month + 1, 0)))
end

local function periodTitle(year, month, mode)
  if mode == 12 then return tostring(year) end
  if mode == 1 then return MONTHS[month], tostring(year) end
  local lastYear, lastMonth = shift(year, month, 2)
  return MONTHS[month]:sub(1, 3) .. " to " .. MONTHS[lastMonth]:sub(1, 3),
    year == lastYear and tostring(year) or ("%d / %d"):format(year, lastYear)
end

local function monthGrid(view, year, month, today, weekStart, compact, drill, textOnly)
  local width, gap = compact and 21 or 40, compact and 1 or 3
  local span = width * 7 + gap * 6
  local current = year == today.year and month == today.month
  local card = view:column({ width = span, gap = compact and 2 or 3 })
  if drill then
    local title = card:row(0)
    title:button(MONTHS[month], {
      width = span, height = 25, font_pt = 12, variant = "ghost",
      alignLeft = true, fg = current and colors.fg or colors.fg_secondary, onClick = drill,
    })
  end

  local function cell(row, label, color, mark)
    row:text(label, {
      width = width, height = compact and 18 or 28, center = true,
      role = "caption", font_pt = compact and 10 or 12, color = color,
      badge = mark and not textOnly and { size = compact and 18 or 26, bg = colors.accent_bg, border = colors.accent } or nil,
    })
  end
  local header = card:row(gap)
  for i = 0, 6 do
    cell(header, WEEKDAYS[(weekStart - 1 + i) % 7 + 1], colors.fg_muted)
  end

  local first = tonumber(os.date("%w", atNoon(year, month, 1))) + 1
  local lead = (first - weekStart) % 7
  local last = daysIn(year, month)
  local prevLast = not compact and daysIn(shift(year, month, -1))
  for start = 1, compact and 42 or (lead + last), 7 do
    local week = card:row(gap)
    for col = 0, 6 do
      local day = start + col - lead
      if day >= 1 and day <= last then
        local weekday = (weekStart - 1 + col) % 7 + 1
        local weekend = weekday == 1 or weekday == 7
        local mark = current and day == today.day
        cell(week, tostring(day), mark and (textOnly and colors.accent or colors.fg) or (weekend and colors.fg_secondary or colors.fg), mark)
      elseif not compact then
        cell(week, tostring(day < 1 and prevLast + day or day - last), colors.fg_muted)
      else
        cell(week, " ", colors.fg_muted)
      end
    end
  end
end

-- Keep display preferences across openings; browsing always starts at today.
local mode, weekStart = 1, 2
local function open(view)
  local today = os.date("*t")
  local year, month = today.year, today.month
  local weekOptions = false
  local paint
  local function move(delta)
    if mode == 12 then
      year = year + delta
    else
      year, month = shift(year, month, delta * mode)
    end
    paint()
  end

  paint = function()
    today = os.date("*t")
    view:redraw()
    local width = WIDTH[mode]
    local header = view:row(3)
    local title, subtitle = periodTitle(year, month, mode)
    local titleWidth = width - PADDING * 2 - 151
    local titles = header:column({ width = titleWidth, gap = 0 })
    titles:text(title, { width = titleWidth, height = 33, font_pt = 18, clamp = titleWidth, clampHeight = 33 })
    if subtitle then
      titles:text(subtitle, { width = titleWidth, height = 17, role = "caption", font_pt = 10, clamp = titleWidth, clampHeight = 17 })
    end
    header:button("", { icon = "svg:chevron_left", actionLabel = "Previous period", width = 36, height = 36, variant = "ghost", onClick = function() move(-1) end })
    header:button("", { icon = "svg:chevron_right", actionLabel = "Next period", width = 36, height = 36, variant = "ghost", onClick = function() move(1) end })
    header:button("Today", {
      width = 65, height = 36, font_pt = 11, variant = "ghost",
      onClick = function()
        local date = os.date("*t")
        year, month = date.year, date.month
        paint()
      end,
    })

    if mode == 1 then
      monthGrid(view:row(0), year, month, today, weekStart, false)
    else
      local columns = mode == 12 and 4 or 3
      local first = mode == 12 and 1 or month
      for offset = 0, mode - 1, columns do
        local row = view:row(12)
        for col = 0, columns - 1 do
          local y, m = shift(year, first, offset + col)
          monthGrid(row, y, m, today, weekStart, true, function()
            mode, year, month = 1, y, m
            paint()
          end)
        end
      end
    end

    view:separator()
    local footer = view:row(4)
    local tabs = footer:row({ width = width - PADDING * 2 - 68, gap = 4 })
    for _, tab in ipairs(VIEWS) do
      local label, value, tabWidth = table.unpack(tab)
      tabs:button(label, {
        width = tabWidth, height = 36, font_pt = 11, variant = "ghost", selected = mode == value,
        onClick = function()
          if mode == value then return end
          mode = value
          paint()
        end,
      })
    end
    footer:button("Week", {
      width = 64, height = 36, font_pt = 11, variant = "ghost", selected = weekOptions,
      onClick = function() weekOptions = not weekOptions; paint() end,
    })
    if weekOptions then
      local options = view:row(5)
      options:text("Week starts", { width = 86, height = 36, role = "caption", font_pt = 10 })
      for _, choice in ipairs(WEEK_STARTS) do
        local label, value = table.unpack(choice)
        options:button(label, {
          width = 54, height = 36, font_pt = 11, variant = "ghost", selected = weekStart == value,
          onClick = function()
            weekStart, weekOptions = value, false
            paint()
          end,
        })
      end
    end
    view:relayout(width)
  end

  paint()
end

return {
  api = 1,
  desktop = {
    title = "Clock",
    icon = "clock",
    unframed = true,
    height = 104,
    min_width = 172,
    min_height = 92,
    setup = function(view, shell, opts, bounds)
      local width = bounds.content_width
      local maxLine = math.min(57, bounds.height - 47)
      local font = math.max(18, math.min(42, maxLine - 10, width // 6))
      local dial = view:column({ gap = 1 })
      local time = dial:text("", { font_pt = font, clamp = width, clampHeight = maxLine, color = colors.fg })
      local date = dial:text("", { role = "caption", clamp = width, color = colors.fg })
      -- No %S in either pattern: a 60s tick always shows the right minute.
      local hasSeconds = ((opts.format or ""):find("%%S", 1, true) ~= nil)
        or (((opts.date_format or ""):find("%%S", 1, true) ~= nil))
      view:every(hasSeconds and 1000 or 60000, function()
        local now = os.time()
        time:set(shell.text.clock(opts.format, opts.format_24h, false, now))
        date:set(os.date(opts.date_format or "%A, %d %B", now))
      end, true)
    end,
  },
  desktops = {
    calendar = {
      title = "Calendar",
      icon = "calendar",
      unframed = true,
      width = 326,
      height = 276,
      min_width = 316,
      min_height = 260,
      setup = function(view, _shell, opts, bounds)
        opts = opts or {}
        local function resolveWeekStart(val)
          if val == 1 or val == 2 or val == 7 then return val end
          if type(val) == "string" then
            local s = val:lower()
            if s == "sun" or s == "sunday" then return 1 end
            if s == "mon" or s == "monday" then return 2 end
            if s == "sat" or s == "saturday" then return 7 end
          end
          return weekStart
        end

        local lastYear, lastMonth, lastDay, lastWeekStart
        local function paintIfNeeded()
          local now = os.date("*t")
          local ws = resolveWeekStart(opts.week_start)
          if now.year == lastYear and now.month == lastMonth
            and now.day == lastDay and ws == lastWeekStart then
            return
          end
          lastYear, lastMonth, lastDay, lastWeekStart = now.year, now.month, now.day, ws

          view:redraw()
          local contentWidth = (bounds and bounds.content_width) or 298
          local header = view:row(0)
          header:text(MONTHS[now.month] .. " " .. tostring(now.year), {
            width = contentWidth,
            height = 24,
            font_pt = 17,
            color = colors.fg,
            clamp = contentWidth,
          })
          monthGrid(view, now.year, now.month, now, ws, false, nil, true)
        end

        view:every(60000, paintIfNeeded, true)
      end,
    },
  },
  style = { bg = "surface", fg = "fg" },
  defaults = {
    show_icon = true,
    interval = 1000,
  },
  setup = function(w)
    local icons = w.shell.icons
    local use24h = w.ctx and w.ctx.format24h == true
    local lbl = w:iconLabel({ color = colors.fg_secondary, text_color = w.style.fg })
    local symbol = (icons.resolve and icons.resolve(w.opts.icon, icons.clock)) or (w.opts.icon or icons.clock)
    -- Without %S a per-second tick is pure wakeup waste: 60s ticks keep
    -- the displayed minute correct at any phase.
    local fmt = w.opts.format or ""
    local interval = fmt:find("%%S", 1, true) and (w.opts.interval or 1000) or 60000
    w:every(interval, function()
      lbl:set(symbol, w.shell.text.clock(w.opts.format, use24h, true))
      if w.tip then w:tip(os.date("%A %d %B %Y")) end
    end, true)
  end,
  panel = {
    title = "Calendar", header = false, backdrop = false,
    padding = PADDING, gap = 8, width = WIDTH[1], max_height = 680, open = open,
  },
}
