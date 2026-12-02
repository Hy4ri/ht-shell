-- Full-output lock geometry. Only these host-owned widgets can be mounted.
local Layout = require("lib.desktop_layout")
local M = { STATUS_HEIGHT = 24 }

function M.area(monitor)
  return monitor and Layout.area({ w = monitor.w, h = monitor.h }) or nil
end

local function px(value, fallback)
  if type(value) ~= "number" or not (value >= 1 and value <= 2048) then return fallback end
  return math.floor(value + 0.5)
end

function M.definitions(cfg)
  local clock = px(cfg.clock_size, 96)
  local date = px(cfg.date_size, 18)
  return {
    clock = { id = "clock", title = "Clock", icon = "clock", font = clock,
      width = math.ceil(clock * 6), height = math.ceil(clock * 1.25), min_width = 160, min_height = 42 },
    date = { id = "date", title = "Date", icon = "calendar", font = date,
      width = math.max(280, date * 18), height = math.ceil(date * 1.6), min_width = 140, min_height = 24 },
    battery = { id = "battery", title = "Battery", icon = "battery", font = 20,
      width = 230, height = 54, min_width = 144, min_height = 32 },
    weather = { id = "weather", title = "Weather", icon = "partly_cloudy", font = 20,
      width = 240, height = 54, min_width = 148, min_height = 32 },
    prayers = { id = "prayers", title = "Next prayer", icon = "prayer", font = 20,
      width = 260, height = 54, min_width = 165, min_height = 32 },
    password = { id = "password", title = "Password input", icon = "lock",
      width = px(cfg.input_width, 320), height = px(cfg.input_height, 44) + M.STATUS_HEIGHT,
      required = true, fixed_size = true },
  }
end

function M.inputHeight(def, rect)
  return math.min(def.height - M.STATUS_HEIGHT, rect.h)
end

local function fit(def, area, r)
  return Layout.fit(def, area, {
    id = def.id, x = r.x, y = r.y,
    w = def.fixed_size and def.width or r.w, h = def.fixed_size and def.height or r.h,
  })
end

function M.rectangles(cfg, defs, area, saved)
  local defaults = {}
  local gap = 12
  local total = defs.clock.height + defs.password.height + gap * 2
  if cfg.show_date ~= false then total = total + defs.date.height + gap end
  local y = (area.h - total) / 2
  local function place(id)
    local d = defs[id]
    defaults[#defaults + 1] = fit(d, area, { x = (area.w - d.width) / 2, y = y, w = d.width, h = d.height })
    y = y + d.height + gap
  end
  place("clock")
  if cfg.show_date ~= false then place("date") end
  y = y + gap
  place("password")
  if not saved then return defaults end

  local result, password = {}, defaults[#defaults]
  for _, r in ipairs(saved) do
    local d = defs[r.id]
    if d then
      local rect = fit(d, area, r)
      if d.required then password = rect else result[#result + 1] = rect end
    end
  end
  -- Recover from missing entries and always draw the input above the widgets.
  result[#result + 1] = password
  return result
end

return M
