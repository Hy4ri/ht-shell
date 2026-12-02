-- Load enabled plugin folders. A folder on disk does nothing until config lists it.
-- Plugin chunks cannot require hyprtoolkit or lib.*; colors and io stay available.
local util = require("lib.util")
local Palette = require("lib.palette")

local M = {}

local SEATS = { wallpaper = true, lock = true, toast = true }
local SETTING_TYPES = {
  boolean = true, text = true, name = true, color = true, time = true,
  number = true, choice = true,
}

local function projectRoot()
  local source = debug.getinfo(1, "S").source
  local dir = source:match("^@(.*/)lib/plugin%.lua$")
  return dir and dir:gsub("/$", "") or "."
end

function M.roots(configPath, root)
  local home = os.getenv("HOME") or ""
  local xdg = os.getenv("XDG_CONFIG_HOME")
  if not xdg or xdg == "" then xdg = home .. "/.config" end
  local configDir = "."
  if type(configPath) == "string" then
    configDir = configPath:match("^(.*)/[^/]+$") or "."
  end
  return {
    xdg .. "/ht-shell/plugins",
    configDir .. "/plugins",
    (root or projectRoot()) .. "/plugins",
  }
end

function M.find(id, roots)
  for _, root in ipairs(roots) do
    local path = root .. "/" .. id .. "/init.lua"
    local f = io.open(path, "r")
    if f then
      f:close()
      return path, root .. "/" .. id
    end
  end
end

local function pluginRequire(pluginDir, env, name)
  if type(name) ~= "string" then error("plugins cannot require that", 2) end
  if name == "hyprtoolkit" or name:match("^lib[%.%/]") then
    error("plugins cannot require '" .. name .. "'", 2)
  end
  if name == "colors" then return require("colors") end
  if name:sub(1, 2) == "./" then
    local rel = name:sub(3):gsub("%.lua$", "") .. ".lua"
    local path = pluginDir .. "/" .. rel
    local chunk, err = loadfile(path, "t", env)
    if not chunk then error(err, 2) end
    return chunk()
  end
  error("plugins cannot require '" .. name .. "'", 2)
end

local function loadChunk(path, pluginDir)
  local env = setmetatable({}, { __index = _G })
  function env.require(name)
    return pluginRequire(pluginDir, env, name)
  end
  local chunk, err = loadfile(path, "t", env)
  if not chunk then return nil, err end
  local ok, mod = pcall(chunk)
  if not ok then return nil, mod end
  if type(mod) ~= "table" then return nil, "plugin must return a table" end
  return mod
end

M.loadFile = loadChunk

local function provides(mod, seat)
  for _, name in ipairs(mod.provides or {}) do
    if name == seat then return true end
  end
end

function M.widgetOf(mod)
  if type(mod) ~= "table" then return nil end
  if type(mod.widget) ~= "table" and (mod.setup or mod.defaults or mod.on) then
    mod.widget = {
      defaults = mod.defaults,
      setup = mod.setup,
      on = mod.on,
      destroy = mod.destroy,
      style = mod.style,
    }
  end
  if type(mod.widget) == "table" then
    if type(mod.widget.style) == "table" then
      mod.widget.style = Palette.sanitizeStyle(mod.widget.style, mod.id or "plugin")
    end
    mod.widget.plugin = mod
    if type(mod.panel) == "table" then
      mod.widget.on = mod.widget.on or {}
      if mod.widget.on.left_click == nil then
        mod.widget.on.left_click = function(w) w:action("toggle") end
      end
    end
  end
  return mod.widget
end

function M.validate(id, mod)
  if mod.api ~= 1 then return nil, "api must be 1" end
  if mod.id ~= nil and mod.id ~= id then return nil, "id does not match folder" end
  local function validateDesktop(desktop)
    if type(desktop) ~= "table" or type(desktop.setup) ~= "function" then
      return nil, "desktop needs a setup function"
    end
    if desktop.title ~= nil and (type(desktop.title) ~= "string" or desktop.title == "") then
      return nil, "desktop.title must be a nonempty string"
    end
    for _, key in ipairs({ "width", "height", "min_width", "min_height" }) do
      local n = desktop[key]
      if n ~= nil and (type(n) ~= "number" or not math.tointeger(n) or n < 48 or n > 2048) then
        return nil, "desktop." .. key .. " must be an integer from 48 to 2048"
      end
    end
    if (desktop.min_width or 0) > (desktop.width or 248) or (desktop.min_height or 0) > (desktop.height or 120) then
      return nil, "desktop minimum size cannot exceed its default size"
    end
    if desktop.icon ~= nil and type(desktop.icon) ~= "string" then
      return nil, "desktop.icon must be a stock icon name"
    end
    if desktop.unframed ~= nil and type(desktop.unframed) ~= "boolean" then
      return nil, "desktop.unframed must be a boolean"
    end
    local toggle = desktop.toggle
    if toggle ~= nil and (type(toggle) ~= "table" or type(toggle.key) ~= "string" or toggle.key == ""
        or type(toggle.title) ~= "string" or toggle.title == ""
        or (toggle.default ~= nil and type(toggle.default) ~= "boolean")) then
      return nil, "desktop.toggle needs a key, title and optional boolean default"
    end
    return true
  end
  if mod.desktop ~= nil then
    local ok, err = validateDesktop(mod.desktop)
    if not ok then return nil, err end
  end
  if mod.desktops ~= nil then
    if type(mod.desktops) ~= "table" then return nil, "desktops must be a map" end
    for name, spec in pairs(mod.desktops) do
      if type(name) ~= "string" or not name:match("^[%w][%w_%-]*$") then
        return nil, "desktops must use simple variant names"
      end
      local ok, err = validateDesktop(spec)
      if not ok then return nil, "desktops." .. name .. ": " .. err end
    end
  end
  mod.id = id
  local scopeOf = {}
  for _, field in ipairs(mod.settings or {}) do
    if type(field) ~= "table" or type(field.key) ~= "string" then
      return nil, "setting is missing a key"
    end
    if field.scope ~= "plugin" and field.scope ~= "instance" then
      return nil, "setting " .. field.key .. " needs scope plugin or instance"
    end
    if not SETTING_TYPES[field.type] then
      return nil, "setting " .. field.key .. " has unknown type"
    end
    if scopeOf[field.key] and scopeOf[field.key] ~= field.scope then
      return nil, "setting " .. field.key .. " is in both scopes"
    end
    scopeOf[field.key] = field.scope
  end
  for _, seat in ipairs(mod.provides or {}) do
    if not SEATS[seat] then return nil, "unknown seat " .. tostring(seat) end
  end
  -- "near" was the documented spelling for widget-adjacent placement.
  if type(mod.panel) == "table" then
    if mod.panel.placement == "near" or (mod.panel.placement == nil and not mod.panel.window) then
      mod.panel.placement = "bar"
    end
    mod.actions = mod.actions or {}
    if mod.actions.toggle == nil then
      mod.actions.toggle = function(shell, output)
        if shell and shell.panel and shell.panel.toggle then
          shell.panel.toggle(id, output)
        end
      end
    end
  end
  M.widgetOf(mod)
  return mod
end

function M.load(config, opts)
  opts = opts or {}
  local roots = opts.roots or M.roots(opts.configPath, opts.projectRoot)
  local byId, order, ignored = {}, {}, {}
  local enabled = opts.ids or config.plugins or {}
  for _, id in ipairs(enabled) do
    if type(id) == "string" and id ~= "" then
      local path, dir = M.find(id, roots)
      if not path then
        util.log("error", "plugin %s not found", id)
      else
        local mod, err = loadChunk(path, dir)
        if not mod then
          util.log("error", "plugin %s failed to load: %s", id, tostring(err))
        elseif mod.ignored == true then
          ignored[id] = true
        else
          local valid, why = M.validate(id, mod)
          if not valid then
            util.log("error", "plugin %s rejected: %s", id, tostring(why))
          else
            byId[id] = valid
            order[#order + 1] = id
          end
        end
      end
    end
  end
  return { byId = byId, order = order, ignored = ignored, roots = roots }
end

function M.seats(plugins, slots)
  local seated, rejected = {}, {}
  local providers = { wallpaper = {}, lock = {}, toast = {} }
  for _, id in ipairs(plugins.order or {}) do
    local mod = plugins.byId[id]
    for _, seat in ipairs(mod.provides or {}) do
      local list = providers[seat]
      if list then list[#list + 1] = id end
    end
  end
  for seat, id in pairs(slots or {}) do
    if providers[seat] then
      local mod = plugins.byId[id]
      if not mod or not provides(mod, seat) then
        util.log("error", "slot %s: %s does not provide it", seat, tostring(id))
      else
        seated[seat] = mod
      end
    end
  end
  for seat, ids in pairs(providers) do
    for _, id in ipairs(ids) do
      if not seated[seat] or seated[seat].id ~= id then
        rejected[#rejected + 1] = id
        util.log("error", "plugin %s seat %s rejected", id, seat)
      end
    end
  end
  return seated, rejected
end

function M.setting(mod, key, scope)
  for _, field in ipairs(mod.settings or {}) do
    if field.key == key and (not scope or field.scope == scope) then return field end
  end
end

function M.pluginValue(mod, key, overrides)
  local field = M.setting(mod, key, "plugin")
  if not field then return nil end
  local values = overrides and overrides[mod.id]
  if values and values[key] ~= nil then return values[key] end
  return field.default
end

function M.schemas(plugins)
  local out = {}
  for _, id in ipairs(plugins.order or {}) do
    local mod = plugins.byId[id]
    local fields = {}
    for _, field in ipairs(mod.settings or {}) do fields[#fields + 1] = field end
    if #fields > 0 then out[#out + 1] = { id = id, fields = fields } end
  end
  return out
end

return M
