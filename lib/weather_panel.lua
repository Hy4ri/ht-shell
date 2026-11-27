-- Weather modal panel: current conditions, next 6 hours, and 5-day forecast.
-- Built on lib/modal.lua with fixed-slot layout (no dynamic child churn).
local colors = require("colors")
local util = require("lib.util")
local Modal = require("lib.modal")
local weather = require("lib.weather")

local WeatherPanel = {}
WeatherPanel.__index = WeatherPanel

local WIN_W     = 560
local WIN_H     = 528
local PAD       = 16
local GAP       = 10
local INNER_W   = WIN_W - PAD * 2

local HDR_H     = 34
local CUR_H     = 106
local SEC_H     = 18
local HOUR_SLOTS = 6
local HOUR_GAP  = 6
local HOUR_W    = math.floor((INNER_W - HOUR_GAP * (HOUR_SLOTS - 1)) / HOUR_SLOTS)
local HOUR_H    = 78
local DAY_ROWS  = 5
local DAY_ROW_H = 28
local DAY_GAP   = 4
local DAY_H     = DAY_ROWS * DAY_ROW_H + (DAY_ROWS - 1) * DAY_GAP
local FOOTER_H  = 22

local KEY_R_LO = 0x0072
local KEY_R_HI = 0x0052
local KEY_U_LO = 0x0075
local KEY_U_HI = 0x0055

function WeatherPanel.new(app)
  return setmetatable({
    app = app,
    modal = nil,
    unsub = nil,
    hourTiles = {},
    dayRows = {},
  }, WeatherPanel)
end

function WeatherPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function WeatherPanel:toggle(output)
  if self:isOpen() then self:close() else self:open(output) end
end

local function setText(el, str)
  if el then el:rebuild():text(str or ""):commence() end
end

function WeatherPanel:update(st)
  if not self:isOpen() then return end

  -- Header location & unit toggle label
  local locTitle = "Weather"
  if st.location and st.location ~= "" then
    locTitle = (st.country and st.country ~= "")
      and string.format("%s, %s", st.location, st.country)
      or st.location
  elseif st.loading then
    locTitle = "Locating..."
  end
  setText(self.titleText, locTitle)
  setText(self.unitBtnTxt, st.units == "imperial" and "°F" or "°C")
  setText(self.refreshBtnTxt, st.loading and "..." or "Refresh")

  -- Current conditions card
  if st.ready and st.current then
    local c = st.current
    setText(self.curMainTxt, string.format("%s   %s", weather.formatTemp(c.temp_c, st.units), c.label or ""))

    local today = st.daily and st.daily[1]
    if today then
      setText(self.curHiLoTxt, string.format(
        "H: %s  L: %s",
        weather.formatTempShort(today.temp_max_c, st.units),
        weather.formatTempShort(today.temp_min_c, st.units)
      ))
      setText(self.curSubTxt, string.format(
        "Feels like %s   |   Sunrise %s   |   Sunset %s",
        weather.formatTemp(c.feels_c, st.units),
        util.formatClock(today.sunrise, st.format_24h),
        util.formatClock(today.sunset, st.format_24h)
      ))
    else
      setText(self.curHiLoTxt, "")
      setText(self.curSubTxt, string.format("Feels like %s", weather.formatTemp(c.feels_c, st.units)))
    end

    local dir = weather.windCompass(c.wind_dir)
    local windStr = weather.formatWind(c.wind_kmh, st.units) .. (dir ~= "" and (" " .. dir) or "")
    local humStr = c.humidity and string.format("%d%%", math.floor(c.humidity + 0.5)) or "--"
    local cldStr = c.cloud_cover and string.format("%d%%", math.floor(c.cloud_cover + 0.5)) or "--"
    local presStr = c.pressure_hpa and string.format("%d hPa", math.floor(c.pressure_hpa + 0.5)) or "--"
    setText(self.curMetaTxt, string.format(
      "Humidity %s   |   Wind %s   |   Clouds %s   |   %s",
      humStr, windStr, cldStr, presStr
    ))
  elseif st.loading then
    setText(self.curMainTxt, "Fetching weather...")
    setText(self.curHiLoTxt, "")
    setText(self.curSubTxt, "Contacting Open-Meteo")
    setText(self.curMetaTxt, "")
  else
    setText(self.curMainTxt, "Weather unavailable")
    setText(self.curHiLoTxt, "")
    setText(self.curSubTxt, st.error or "No data")
    setText(self.curMetaTxt, "Press Refresh or R to retry")
  end

  -- Hourly forecast tiles (next 6 hours)
  local hourly = st.hourly or {}
  for i = 1, HOUR_SLOTS do
    local tile = self.hourTiles[i]
    local h = hourly[i]
    if h then
      tile.active = true
      setText(tile.timeTxt, util.formatClock(h.time, st.format_24h))
      setText(tile.iconTxt, h.short or "")
      setText(tile.tempTxt, weather.formatTempShort(h.temp_c, st.units))
      setText(tile.rainTxt, (h.precip_prob and h.precip_prob > 0) and string.format("%d%%", h.precip_prob) or "")
    else
      tile.active = false
      setText(tile.timeTxt, "")
      setText(tile.iconTxt, "")
      setText(tile.tempTxt, "")
      setText(tile.rainTxt, "")
    end
    tile.box:rebuild():commence()
  end

  -- 5-day forecast rows
  local daily = st.daily or {}
  for i = 1, DAY_ROWS do
    local row = self.dayRows[i]
    local d = daily[i]
    if d then
      row.active = true
      row.isToday = (i == 1)
      setText(row.dayTxt, d.day or "")
      setText(row.condTxt, string.format("%s  %s", d.short or "", d.label or ""))
      local extraParts = {}
      if d.precip_prob and d.precip_prob > 0 then
        extraParts[#extraParts + 1] = string.format("Rain %d%%", d.precip_prob)
      end
      if d.uv_max then
        extraParts[#extraParts + 1] = string.format("UV %d", math.floor(d.uv_max + 0.5))
      end
      setText(row.extraTxt, table.concat(extraParts, "  "))
      setText(row.tempTxt, string.format(
        "%s / %s",
        weather.formatTempShort(d.temp_min_c, st.units),
        weather.formatTempShort(d.temp_max_c, st.units)
      ))
    else
      row.active = false
      row.isToday = false
      setText(row.dayTxt, "")
      setText(row.condTxt, "")
      setText(row.extraTxt, "")
      setText(row.tempTxt, "")
    end
    row.box:rebuild():commence()
  end

  -- Footer status
  if st.error then
    setText(self.statusText, "Error: " .. st.error)
  elseif st.updated_at then
    local suffix = st.stale and " (stale)" or ""
    setText(self.statusText, "Updated " .. weather.formatUpdatedAgo(st.updated_at) .. suffix)
  elseif st.loading then
    setText(self.statusText, "Refreshing...")
  else
    setText(self.statusText, "Open-Meteo")
  end

  self.modal:relayout()
end

function WeatherPanel:open(output)
  if self:isOpen() then return end
  local ctx = self.app.ctx
  local ht = ctx.ht
  self.hourTiles = {}
  self.dayRows = {}

  local m = Modal.new(ctx, {
    output = output,
    title = "Weather",
    namespace = "ht-weather",
    width = WIN_W,
    height = WIN_H,
    padding = PAD,
    gap = GAP,
    on_key = function(ev)
      local k = ev.xkbKeysym
      if k == KEY_R_LO or k == KEY_R_HI then
        weather.refresh(true)
      elseif k == KEY_U_LO or k == KEY_U_HI then
        weather.toggleUnits()
      end
    end,
    on_close = function()
      if self.unsub then self.unsub(); self.unsub = nil end
      self.modal = nil
    end,
  })
  self.modal = m

  -- 1. Header row
  local hdr = Modal.splitRow(ht, HDR_H, 8)
  m.body:addChild(hdr.el)

  self.titleText = Modal.text(ht, "Weather", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
    clamp = ht.vec2(INNER_W - 150, HDR_H),
  })
  hdr.left:addChild(self.titleText)

  local unitBtn, unitBtnTxt = Modal.button(ht, "°C", {
    width = 48,
    height = 28,
    onClick = function() weather.toggleUnits() end,
  })
  self.unitBtnTxt = unitBtnTxt
  hdr.right:addChild(unitBtn)

  local refBtn, refBtnTxt = Modal.button(ht, "Refresh", {
    width = 76,
    height = 28,
    onClick = function() weather.refresh(true) end,
  })
  self.refreshBtnTxt = refBtnTxt
  hdr.right:addChild(refBtn)

  -- 2. Current conditions card
  local cardBg = util.hex(ht, colors.surface)
  local cardBorder = util.hex(ht, colors.border)
  local curCard = ht.RectangleBuilder.begin()
    :color(function() return cardBg end)
    :borderColor(function() return cardBorder end)
    :borderThickness(1)
    :rounding(6)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, CUR_H))
    :commence()

  local curCol = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  curCol:setMargin(12)
  curCard:addChild(curCol)

  local curTop = Modal.splitRow(ht, 28, 8)
  curCol:addChild(curTop.el)

  self.curMainTxt = Modal.text(ht, "Fetching weather...", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
    clamp = ht.vec2(INNER_W - 140, 28),
  })
  curTop.left:addChild(self.curMainTxt)

  self.curHiLoTxt = Modal.text(ht, "", {
    color = colors.fg_soft,
  })
  curTop.right:addChild(self.curHiLoTxt)

  self.curSubTxt = Modal.text(ht, "", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 24, 18),
    vcenter = false,
  })
  curCol:addChild(self.curSubTxt)

  self.curMetaTxt = Modal.text(ht, "", {
    color = colors.fg_soft,
    clamp = ht.vec2(INNER_W - 24, 18),
    vcenter = false,
  })
  curCol:addChild(self.curMetaTxt)

  m.body:addChild(curCard)

  -- 3. Hourly section
  m.body:addChild(Modal.text(ht, "Next Hours", {
    color = colors.fg_soft,
    clamp = ht.vec2(INNER_W, SEC_H),
  }))

  local hourRow = ht.RowLayoutBuilder.begin()
    :gap(HOUR_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, HOUR_H))
    :commence()
  m.body:addChild(hourRow)

  local tileBg = util.hex(ht, colors.tile)
  local tileBgEmpty = util.hex(ht, colors.transparent)
  local tileBorder = util.hex(ht, colors.border_subtle)
  local tileBorderEmpty = util.hex(ht, colors.transparent)

  for i = 1, HOUR_SLOTS do
    local tile = { active = false }
    local box = ht.RectangleBuilder.begin()
      :color(function() return tile.active and tileBg or tileBgEmpty end)
      :borderColor(function() return tile.active and tileBorder or tileBorderEmpty end)
      :borderThickness(1)
      :rounding(5)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, HOUR_W, HOUR_H))
      :commence()

    local col = ht.ColumnLayoutBuilder.begin()
      :gap(2)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    col:setMargin(6)
    box:addChild(col)

    tile.timeTxt = Modal.text(ht, "", { color = colors.fg_muted, clamp = ht.vec2(HOUR_W - 12, 15), vcenter = false })
    tile.iconTxt = Modal.text(ht, "", { color = colors.fg_soft, clamp = ht.vec2(HOUR_W - 12, 15), vcenter = false })
    tile.tempTxt = Modal.text(ht, "", { color = colors.fg_strong, clamp = ht.vec2(HOUR_W - 12, 16), vcenter = false })
    tile.rainTxt = Modal.text(ht, "", { color = colors.fg_muted, clamp = ht.vec2(HOUR_W - 12, 14), vcenter = false })

    col:addChild(tile.timeTxt)
    col:addChild(tile.iconTxt)
    col:addChild(tile.tempTxt)
    col:addChild(tile.rainTxt)

    tile.box = box
    self.hourTiles[i] = tile
    hourRow:addChild(box)
  end

  -- 4. 5-Day forecast section
  m.body:addChild(Modal.text(ht, "5-Day Forecast", {
    color = colors.fg_soft,
    clamp = ht.vec2(INNER_W, SEC_H),
  }))

  local dayCol = ht.ColumnLayoutBuilder.begin()
    :gap(DAY_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, DAY_H))
    :commence()
  m.body:addChild(dayCol)

  local todayBorder = util.hex(ht, colors.accent_bright)

  for i = 1, DAY_ROWS do
    local row = { active = false, isToday = false }
    local box = ht.RectangleBuilder.begin()
      :color(function() return row.active and tileBg or tileBgEmpty end)
      :borderColor(function()
        if not row.active then return tileBorderEmpty end
        return row.isToday and todayBorder or tileBorder
      end)
      :borderThickness(1)
      :rounding(5)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, INNER_W, DAY_ROW_H))
      :commence()

    local split = Modal.splitRow(ht, DAY_ROW_H, 10)
    split.el:setMargin(8)
    box:addChild(split.el)

    row.dayTxt = Modal.text(ht, "", { color = colors.fg_strong, clamp = ht.vec2(54, 18) })
    row.condTxt = Modal.text(ht, "", { color = colors.fg_soft, clamp = ht.vec2(210, 18) })
    split.left:addChild(row.dayTxt)
    split.left:addChild(row.condTxt)

    row.extraTxt = Modal.text(ht, "", { color = colors.fg_muted, clamp = ht.vec2(120, 18) })
    row.tempTxt = Modal.text(ht, "", { color = colors.fg_strong })
    split.right:addChild(row.extraTxt)
    split.right:addChild(row.tempTxt)

    row.box = box
    self.dayRows[i] = row
    dayCol:addChild(box)
  end

  -- 5. Footer
  local ftr = Modal.splitRow(ht, FOOTER_H, 8)
  m.body:addChild(ftr.el)

  self.statusText = Modal.text(ht, "Open-Meteo", {
    color = colors.fg_muted,
    clamp = ht.vec2(INNER_W - 220, FOOTER_H),
  })
  ftr.left:addChild(self.statusText)

  ftr.right:addChild(Modal.text(ht, "R: refresh  U: °C/°F  Esc: close", {
    color = colors.fg_muted,
  }))

  m:open()
  self.unsub = weather.subscribe(function(st) self:update(st) end)
end

function WeatherPanel:close()
  if self.modal then self.modal:close() end
end

return WeatherPanel
