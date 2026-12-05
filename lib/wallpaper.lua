-- Wallpaper: one background layer-shell surface per output, plus dir scan & state persistence.
--
-- Layout:
--   window root (layer = background, anchored to all 4 edges, exclusive_zone = -1)
--   └ bg Rectangle (100% x 100%, fallback / letterbox colour)
--     └ img Image  (100% x 100%, async-decoded via hyprgraphics)
local colors = require("colors")
local util = require("lib.util")

local Wallpaper = {}
Wallpaper.__index = Wallpaper

local LAYER_BACKGROUND = 0
local ANCHOR_ALL = 1 | 2 | 4 | 8 -- top | bottom | left | right

local function fitModes(ht)
  return {
    stretch = ht.IMAGE_FIT_MODE_STRETCH or 0,
    cover   = ht.IMAGE_FIT_MODE_COVER   or 1,
    contain = ht.IMAGE_FIT_MODE_CONTAIN or 2,
    tile    = ht.IMAGE_FIT_MODE_TILE    or 3,
  }
end

function Wallpaper.expandPath(p)
  if type(p) ~= "string" or p == "" then return nil end
  if p:sub(1, 2) == "~/" then
    local home = os.getenv("HOME")
    if home then return home .. p:sub(2) end
  end
  return p
end

function Wallpaper.fileReadable(p)
  if type(p) ~= "string" or p == "" then return false end
  local f = io.open(p, "r")
  if not f then return false end
  f:close()
  return true
end

function Wallpaper.statePath()
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    local home = os.getenv("HOME") or "/tmp"
    base = home .. "/.local/state"
  end
  return base .. "/ht-shell/wallpapers.tsv"
end

-- Returns { default = { path, fit }, outputs = { [port] = { path, fit } } }
function Wallpaper.loadState()
  local out = { outputs = {} }
  local f = io.open(Wallpaper.statePath(), "r")
  if not f then return out end
  for line in f:lines() do
    local key, path, fit = line:match("^([^\t]+)\t([^\t]+)\t?(.*)$")
    if key and path and path ~= "" then
      local entry = { path = path, fit = (fit ~= "" and fit) or nil }
      if key == "*" then
        out.default = entry
      else
        out.outputs[key] = entry
      end
    end
  end
  f:close()
  return out
end

function Wallpaper.saveState(state)
  local path = Wallpaper.statePath()
  local dir = path:match("^(.*)/[^/]+$")
  if dir then os.execute("mkdir -p " .. util.shellQuote(dir)) end
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then
    util.log("warn", "wallpaper: could not save state to %s", path)
    return false
  end
  if state.default and state.default.path then
    f:write(string.format("*\t%s\t%s\n", state.default.path, state.default.fit or ""))
  end
  for port, entry in pairs(state.outputs or {}) do
    if entry and entry.path then
      f:write(string.format("%s\t%s\t%s\n", port, entry.path, entry.fit or ""))
    end
  end
  f:close()
  os.rename(tmp, path)
  return true
end

-- Scan metadata only. The rotation doesn't need sorting or picker labels.
function Wallpaper.scanPaths(dir)
  local resolved = Wallpaper.expandPath(dir)
  if not resolved then return {} end
  if resolved:match("^[-!()]") then resolved = "./" .. resolved end
  local cmd = "exec find " .. util.shellQuote(resolved)
    .. " -maxdepth 2 -type f \\( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' -o -iname '*.jxl' \\) -print0 2>/dev/null"
  local paths = {}
  for path in util.capture(cmd):gmatch("([^%z]+)%z") do
    paths[#paths + 1] = path
  end
  return paths
end

function Wallpaper.listDir(dir)
  local paths = Wallpaper.scanPaths(dir)
  table.sort(paths)
  local files = {}
  for _, line in ipairs(paths) do
    local name = line:match("([^/]+)$") or line
    local label = name:gsub("%.%w+$", ""):gsub("[_%-]+", " ")
    files[#files + 1] = {
      path = line,
      name = name,
      label = label,
      search = (name .. " " .. label):lower(),
    }
  end
  return files
end

-- Resolve effective { path, fit, background } for a given output port.
-- Returns nil if no wallpaper should be mounted on this output.
function Wallpaper.resolve(cfg, port, saved, allowEmpty)
  if not cfg or cfg.enabled == false then return nil end
  local per = cfg.outputs and cfg.outputs[port]
  if per == false then return nil end

  local spec = {
    path = cfg.path,
    fit = cfg.fit or "cover",
    background = cfg.background or colors.bg_deep,
  }
  if type(per) == "string" then
    spec.path = per
  elseif type(per) == "table" then
    if per.path ~= nil then spec.path = per.path end
    if per.fit ~= nil then spec.fit = per.fit end
    if per.background ~= nil then spec.background = per.background end
  end

  -- Persisted picks override config defaults (if the file still exists).
  if cfg.persist ~= false and saved then
    local s = (saved.outputs and saved.outputs[port]) or saved.default
    if s and Wallpaper.fileReadable(s.path) then
      spec.path = s.path
      if s.fit then spec.fit = s.fit end
    end
  end

  if not spec.path and not allowEmpty and type(per) ~= "table" then return nil end
  spec.path = Wallpaper.expandPath(spec.path)
  return spec
end

function Wallpaper.new(app, output, spec)
  local ht, cfg = app.ctx.ht, app.config.wallpaper
  local self = setmetatable({
    app = app,
    ctx = app.ctx,
    output = output,
    port = output:port(),
    spec = spec,
    conns = {},
  }, Wallpaper)

  self.win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :app_title("ht-wallpaper")
    :app_class(cfg.namespace or "ht-wallpaper")
    :preferred_output(output)
    :preferred_size(ht.vec2(0, 0))
    :layer(LAYER_BACKGROUND)
    :anchor(ANCHOR_ALL)
    :exclusive_zone(-1)
    :kb_interactive(0)
    :commence())

  local bgColor = util.hex(ht, spec.background) or util.hex(ht, colors.bg_deep)
  -- Full-bleed background layer: square by design; the shell radius is config.rounding.
  self.bg = ht.RectangleBuilder.begin()
    :color(function() return bgColor end)
    :border_thickness(0)
    :rounding(0)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()

  self.win:root():add_child(self.bg)

  if spec.path then
    self:set(spec.path, spec.fit)
  end

  self.conns[#self.conns + 1] = self.win:on_layer_closed(function() self:destroy() end)
  self.conns[#self.conns + 1] = output:on_removed(function() self:destroy() end)
  self.win:open()
  return self
end

-- Set or hot-swap the wallpaper image on this output without recreating the layer surface.
function Wallpaper:set(path, fit)
  if self.dead then return false end
  local ht = self.ctx.ht
  local resolved = Wallpaper.expandPath(path)
  if not resolved then return false end
  if not Wallpaper.fileReadable(resolved) then
    util.log("warn", "wallpaper on %s: file not readable: %s", self.port, resolved)
    return false
  end

  local modes = fitModes(ht)
  local fitName = fit or self.spec.fit or "cover"
  local fit_mode = modes[fitName]
  if not fit_mode then
    util.log("warn", "wallpaper on %s: invalid fit %q, using cover", self.port, tostring(fitName))
    fit_mode = modes.cover
    fitName = "cover"
  end

  if self.img and self.spec.path == resolved and self.spec.fit == fitName then return true end

  if self.img then
    self.img:rebuild()
      :path(resolved)
      :fit_mode(fit_mode)
      :commence()
  else
    self.img = ht.ImageBuilder.begin()
      :path(resolved)
      :fit_mode(fit_mode)
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :commence()
    self.bg:add_child(self.img)
  end
  self.spec.path = resolved
  self.spec.fit = fitName
  return true
end

function Wallpaper:setBackground(hex)
  self.spec.background = hex
  local ht = self.ctx.ht
  local color = util.hex(ht, hex) or util.hex(ht, colors.bg_deep)
  self.bg:rebuild():color(function() return color end):commence()
end

function Wallpaper:destroy()
  if self.dead then return end
  self.dead = true
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.conns = {}
  self.app.wallpapers[self.port] = nil
  pcall(function() self.win:close() end)
  self.win, self.bg, self.img = nil, nil, nil
  if self.app.wallpaperRotation then self.app.wallpaperRotation:sync() end
  if self.app.syncWallpaperPalette then self.app.syncWallpaperPalette() end
end

return Wallpaper
