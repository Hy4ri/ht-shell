local util = require("lib.util")
local Wallpaper = require("lib.wallpaper")

local Rotation = { MAX_SECONDS = 86400 }
Rotation.__index = Rotation

local RESCAN_MS = 60000

function Rotation.validInterval(seconds)
  return type(seconds) == "number" and seconds >= 0 and seconds <= Rotation.MAX_SECONDS and seconds % 1 == 0
end

function Rotation.interval(cfg)
  local seconds = cfg.rotation_seconds
  return cfg.enabled ~= false and Rotation.validInterval(seconds) and seconds or 0
end

function Rotation.new(app, apply)
  return setmetatable({ app = app, apply = apply }, Rotation)
end

function Rotation:tick()
  local now = util.monoMs()
  if not self.paths or now >= self.rescanAt then
    self.paths = Wallpaper.scanPaths(self.dir)
    self.rescanAt = now + RESCAN_MS
  end
  if #self.paths == 0 then return end

  local showing, count = {}, 0
  for _, wp in pairs(self.app.wallpapers) do
    local path = wp.spec.path
    if path then showing[path] = (showing[path] or 0) + 1 end
    count = count + 1
  end

  -- The common case needs just one draw. If it hits a displayed image,
  -- sample uniformly from the rest without allocating a second list.
  local pick = math.random(#self.paths)
  if showing[self.paths[pick]] then
    local candidate, eligible = nil, 0
    for i, path in ipairs(self.paths) do
      if not showing[path] then
        eligible = eligible + 1
        if math.random(eligible) == 1 then candidate = i end
      end
    end
    pick = candidate or pick -- With only displayed images, still sync differing outputs.
  end
  local path = self.paths[pick]
  if showing[path] == count then return end
  if not self.apply(path, { persist = false }) then
    -- A file may have vanished since the scan. Drop it until the next scan.
    self.paths[pick] = self.paths[#self.paths]
    self.paths[#self.paths] = nil
  end
end

function Rotation:sync()
  local cfg = self.app.config.wallpaper
  local seconds = next(self.app.wallpapers) and Rotation.interval(cfg) or 0
  if self.timer and self.seconds == seconds and self.dir == cfg.dir then return end

  if self.timer then
    self.timer:cancel()
    self.timer = nil
  end
  if seconds == 0 or self.dir ~= cfg.dir then self.paths = nil end
  self.seconds, self.dir = seconds, cfg.dir
  if seconds == 0 then return end

  local timer
  timer = self.app.ctx.backend:add_timer(seconds * 1000, function()
    if self.timer ~= timer then return end
    self.timer = nil
    local ok, err = pcall(self.tick, self)
    if not ok then util.log("error", "wallpaper rotation: %s", tostring(err)) end
    self:sync()
  end)
  self.timer = timer
end

return Rotation
