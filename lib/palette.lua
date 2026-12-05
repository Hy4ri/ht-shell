local colors = require("colors")
local util = require("lib.util")

local WallpaperPalette = require("lib.wallpaper_palette")
local M = { key = "palette.id", variantKey = "palette.variant", variants = WallpaperPalette.variants }
local defaults = require("palettes.default")
local roles = {
  {"bg", "Shell background"},
  {"bg_deep", "Input background"},
  {"surface", "Raised controls"},
  {"fg", "Primary text"},
  {"fg_secondary", "Secondary text"},
  {"fg_muted", "Muted text"},
  {"accent", "Accent"},
  {"accent_bg", "Selected background"},
  {"on_accent", "Text on accent"},
  {"hover", "Hover"},
  {"pressed", "Pressed"},
  {"border", "Borders"},
  {"scrim", "Backdrop"},
  {"danger", "Destructive actions"},
  {"success", "Success text"},
  {"warning", "Warning text"},
  {"error", "Error text"},
  {"info", "Info / active text"},
}

M.fields = {}
local listed = {}
local function add(key, label)
  M.fields[#M.fields + 1] = { key = key, label = label, id = "colors." .. key, default = colors[key] }
  listed[key] = true
end
for _, role in ipairs(roles) do add(table.unpack(role)) end

-- Include future theme roles without surfacing structural transparency.
local extra = {}
for key in pairs(colors) do
  if not listed[key] and key ~= "transparent" then
    extra[#extra + 1] = key
  end
end
table.sort(extra)
for _, key in ipairs(extra) do
  add(key, key:gsub("_bg$", "_background"):gsub("_", " "):gsub("^%l", string.upper))
end

-- Selectable color variables for widget styling (all theme roles + transparent).
M.STYLE_COLOR_KEYS = { "fg", "bg", "hover", "active", "selected" }
M.vars = {}
M.varByKey = {}
local function addVar(key, label)
  local entry = { key = key, label = label }
  M.vars[#M.vars + 1] = entry
  M.varByKey[key] = entry
end
for _, field in ipairs(M.fields) do addVar(field.key, field.label) end
if colors.transparent ~= nil then addVar("transparent", "Transparent") end

function M.isVar(name)
  return type(name) == "string" and M.varByKey[name] ~= nil
end

function M.resolveVar(name)
  if M.isVar(name) then return colors[name] end
  return nil
end

function M.varLabel(name)
  local entry = type(name) == "string" and M.varByKey[name] or nil
  return entry and entry.label or nil
end

-- Sanitize a widget/default style table: color keys must be color variable names
-- from colors.lua, never raw hex strings or arbitrary colors.
function M.sanitizeStyle(styleTable, source)
  if type(styleTable) ~= "table" then return {} end
  local out = util.merge(styleTable)
  for _, k in ipairs(M.STYLE_COLOR_KEYS) do
    local v = out[k]
    if v ~= nil and not M.isVar(v) then
      util.log("warn", "%s.style.%s: must be a color variable name (got %q), ignoring",
        source or "widget", k, tostring(v))
      out[k] = nil
    end
  end
  return out
end

local LEGACY_RENAMES = { sec_fg = "fg_secondary", muted = "fg_muted", active = "info" }
local LEGACY_DROPPED = {
  transparent = true, urgent_bg = true, fullscreen_bg = true,
  annotation_red = true, annotation_yellow = true, annotation_green = true,
  annotation_blue = true, annotation_white = true, annotation_black = true,
}

local function read(path, optionalName)
  local file, err, code = io.open(path, "rb")
  if not file then return nil, nil, code ~= 2 and err or nil end
  local data = file:read(16385)
  file:close()
  if not data or #data > 16384 then return nil, nil, "Empty or oversized palette." end
  -- Accept a deliberately small subset of Lua literals. Do not execute files.
  local source = data:gsub("[^\r\n]+", function(line)
    return line:match('^([^"]*"[^"]*"[^"]*)%-%-.*$')
      or line:match("^(%s*)%-%-.*$") or line
  end)
  local body = source:match("^%s*return%s*{%s*(.-)%s*}%s*$")
  if not body then return nil, nil, "Expected a literal palette table." end
  local out, name = {}, nil
  while body ~= "" do
    local key, value, after = body:match('^([%a_][%w_]*)%s*=%s*"([^"\r\n]*)"%s*()%s*')
    if not key then return nil, nil, "Expected a key and double-quoted value." end
    body = body:sub(after)
    if body ~= "" then
      local rest = body:match("^,%s*(.*)$")
      if not rest then return nil, nil, "Expected a comma after " .. key .. "." end
      body = rest
    end
    local target = optionalName and LEGACY_RENAMES[key] or key
    if key == "name" then
      if name or #value > 80 or not value:match("%S") or value:find("%c") or not utf8.len(value) then
        return nil, nil, "Invalid or repeated palette name."
      end
      name = value
    elseif optionalName and LEGACY_DROPPED[key] then
      if not util.colorHex(value) then
        return nil, nil, "Unknown, repeated, or invalid color: " .. key .. "."
      end
    elseif not defaults[target] or out[target] or not util.colorHex(value) then
      return nil, nil, "Unknown, repeated, or invalid color: " .. key .. "."
    else
      out[target] = util.colorHex(value):lower()
    end
  end
  if not name and not optionalName then return nil, nil, "Missing palette name." end
  if optionalName then
    if not out.on_accent then out.on_accent = defaults.on_accent end
    if not out.success then out.success = defaults.success end
  end
  for key in pairs(defaults) do
    if not out[key] then return nil, nil, "Missing color: " .. key .. "." end
  end
  return out, name, nil, data
end

local root = debug.getinfo(1, "S").source:match("^@(.*/)lib/palette%.lua$") or "./"
local function configDir()
  local xdg = os.getenv("XDG_CONFIG_HOME")
  if not xdg or xdg == "" then xdg = (os.getenv("HOME") or "") .. "/.config" end
  return xdg .. "/ht-shell/palettes"
end

local reserved = { default = true, custom = true, wallpaper = true }
function M.catalog(dir)
  local presets = {}
  for _, path in ipairs({root .. "palettes", dir or configDir()}) do
    -- NUL-delimited filenames keep discovery unambiguous even for invalid names.
    local list = util.capture("find " .. util.shellQuote(path) .. " -maxdepth 1 -type f -name '*.lua' -printf '%f\\0' 2>/dev/null")
    for file in list:gmatch("([^%z]+)%z") do
      local id = file:match("^([a-z0-9][a-z0-9_%-]*)%.lua$")
      if id and not reserved[id] then
        local theme, name, err = read(path .. "/" .. file)
        if theme then
          if presets[id] then
            util.log("warn", "palette %s ignored: duplicate ID %q", path .. "/" .. file, id)
          else
            presets[id] = { id = id, label = name, colors = theme }
          end
        elseif err then
          util.log("warn", "palette %s ignored: %s", path .. "/" .. file, err)
        end
      end
    end
  end
  return presets
end

function M.options(presets)
  local options = {
    { value = "default", label = "Default" },
    { value = "wallpaper", label = "Wallpaper" },
  }
  local sorted = {}
  for _, entry in pairs(presets) do sorted[#sorted + 1] = entry end
  table.sort(sorted, function(a, b)
    local al, bl = a.label:lower(), b.label:lower()
    return al == bl and a.id < b.id or al < bl
  end)
  for _, entry in ipairs(sorted) do
    options[#options + 1] = { value = entry.id, label = entry.label }
  end
  options[#options + 1] = { value = "custom", label = "Custom" }
  return options
end

function M.customPath(settingsPath)
  return settingsPath and (settingsPath .. ".palettes/custom.lua") or nil
end

local function legacy(values, presets)
  local base = presets.crimson and presets.crimson.colors or defaults
  local overrides = {}
  for _, field in ipairs(M.fields) do
    local hex = util.colorHex(values[field.id])
    if hex then overrides[field.key] = hex:lower() end
  end
  if next(overrides) then return util.merge(base, overrides) end
end

function M.selection(values, path, presets, existing, wallpaper)
  local requested = values[M.key]
  local variant = WallpaperPalette.variant(values[M.variantKey])
  local old = not requested and legacy(values, presets) or nil
  local id = requested or (old and "custom") or (existing and presets.crimson and "crimson") or "default"
  local custom, customError, customData
  if path then
    local theme, _, err, data = read(M.customPath(path), true)
    custom, customError, customData = theme, err, data
  end
  local theme, warning
  if id == "custom" then
    theme = custom or old
    if not theme then warning = customError and ("Custom palette could not be read: " .. customError)
      or "Custom palette is missing. Using Default." end
  elseif id == "wallpaper" then
    if not wallpaper or wallpaper.variant ~= variant then
      wallpaper = { colors = wallpaper and wallpaper.colors, variant = variant, warning = "Waiting for wallpaper colors." }
    end
    theme, warning = wallpaper.colors or defaults, wallpaper.warning
  elseif presets[id] then
    theme = presets[id].colors
  elseif id ~= "default" then
    warning = ("Palette %q is unavailable. Using Default."):format(id)
  end
  return {
    id = theme and id or "default", colors = theme or defaults, warning = warning, variant = variant,
    custom = custom or old, legacy = old, customError = customError, customData = customData,
    wallpaper = id == "wallpaper" and wallpaper or nil,
  }
end

function M.pending(theme)
  for key, value in pairs(theme) do if colors[key] ~= value then return true end end
  return false
end

function M.activate(theme)
  for key in pairs(defaults) do colors[key] = theme[key] end
end

local function serialize(theme)
  local keys = {}
  for key in pairs(defaults) do keys[#keys + 1] = key end
  table.sort(keys)
  local lines = {"return {\n"}
  for _, key in ipairs(keys) do
    lines[#lines + 1] = ('  %s = "%s",\n'):format(key, theme[key])
  end
  lines[#lines + 1] = "}\n"
  return table.concat(lines)
end

local function write(path, data)
  local dir = path:match("^(.*)/")
  if not os.execute("umask 077; mkdir -p -- " .. util.shellQuote(dir)) then
    return nil, "Could not create the Custom palette directory."
  end
  local tmp = util.capture("mktemp -- " .. util.shellQuote(path .. ".tmp.XXXXXXXX")):gsub("\n$", "")
  if tmp == "" then return nil, "Could not create a temporary Custom palette file." end
  local f, err = io.open(tmp, "wb")
  if not f then os.remove(tmp); return nil, err end
  local written, writeErr = f:write(data)
  local closed, closeErr = f:close()
  if not written or not closed then os.remove(tmp); return nil, writeErr or closeErr end
  local ok, renameErr = os.rename(tmp, path)
  if not ok then os.remove(tmp); return nil, renameErr end
  return true
end

function M.save(path, choices, values, previous, current)
  local id = values[M.key] or current.id
  -- Keep a stale selection on disk when saving unrelated settings, so restoring
  -- the missing file can restore that choice. Explicitly choosing Default clears it.
  if id ~= "default" and id ~= "custom" and id ~= "wallpaper" and not choices[id] and id ~= previous[M.key] then
    return nil, "Choose an available palette."
  end
  local stored = util.merge(values, {[M.key] = id})
  local theme
  local edit = false
  for _, field in ipairs(M.fields) do
    if values[field.id] ~= nil and values[field.id] ~= previous[field.id] then edit = true end
  end
  if id == "custom" and (id ~= previous[M.key] or edit or current.custom) then
    theme = util.merge(current.custom or colors)
    for _, field in ipairs(M.fields) do
      local hex = util.colorHex(values[field.id])
      if hex then theme[field.key] = hex:lower() end
    end
  elseif current.legacy and not current.customData then
    -- Preserve old per-role settings even if the first action is leaving Custom.
    theme = current.legacy
  end
  for _, field in ipairs(M.fields) do stored[field.id] = nil end
  if not theme then return stored end
  if current.customError then return nil, "Could not read Custom palette: " .. current.customError end
  if current.customData then
    local changed = false
    for key, value in pairs(theme) do
      if value ~= current.custom[key] then changed = true; break end
    end
    if not changed then return stored end
  end
  local file = M.customPath(path)
  local ok, err = write(file, serialize(theme))
  if not ok then return nil, err end
  return stored, nil, function()
    if current.customData then return write(file, current.customData) end
    return os.remove(file)
  end
end

return M
