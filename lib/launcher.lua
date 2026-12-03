-- Application launcher service: XDG .desktop discovery, icon resolution,
-- usage tracking, A-Z + most-used sorting, live search, and Hyprland launch.
local util = require("lib.util")
local hypr = require("lib.hypr")

local M = {}

local cfg = {
  terminal = nil,       -- nil = auto-detect ($TERMINAL, kitty, foot, alacritty, wezterm)
  show_hidden = false,  -- include NoDisplay=true entries
  notify_on_launch = false,
}

local backend = nil
local sysIcons = nil
local apps = {}
local appsById = {}
local appsByClass, appsByDesktopName = {}, {}
local usage = {}        -- [desktop_id] = { count = N, last = epoch }
local iconCache = {}    -- [icon_name] = { desc = ..., path = ... }
local listeners = {}
local initialized = false
local resolvedTerminal = nil

local function cacheDir()
  local base = os.getenv("XDG_CACHE_HOME")
  if not base or base == "" then
    base = (os.getenv("HOME") or "/tmp") .. "/.cache"
  end
  return base .. "/ht-shell"
end

local function usagePath()
  return cacheDir() .. "/launcher-usage.tsv"
end

local function fileExists(p)
  if not p or p == "" then return false end
  local f = io.open(p, "rb")
  if f then f:close(); return true end
  return false
end

local function trim(s)
  return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function detectTerminal()
  if cfg.terminal and cfg.terminal ~= "" then return cfg.terminal end
  if resolvedTerminal then return resolvedTerminal end
  local envTerm = os.getenv("TERMINAL")
  local candidates = {}
  if envTerm and envTerm ~= "" then candidates[#candidates + 1] = envTerm end
  for _, c in ipairs({ "kitty", "foot", "alacritty", "wezterm", "ghostty", "xterm" }) do
    candidates[#candidates + 1] = c
  end
  for _, c in ipairs(candidates) do
    local out = util.capture("command -v " .. util.shellQuote(c) .. " 2>/dev/null")
    if trim(out) ~= "" then
      resolvedTerminal = c
      return c
    end
  end
  resolvedTerminal = "kitty"
  return resolvedTerminal
end

local function terminalCommand(term, cmd)
  local base = term:match("([^/]+)$") or term
  if base == "kitty" or base == "foot" then
    return term .. " -- sh -c " .. util.shellQuote(cmd)
  elseif base == "wezterm" then
    return term .. " start -- sh -c " .. util.shellQuote(cmd)
  else
    return term .. " -e sh -c " .. util.shellQuote(cmd)
  end
end

local function cleanExec(raw)
  if not raw or raw == "" then return "" end
  local s = raw:gsub("%%%%", "\1")
  s = s:gsub("%%[fFuUdDnNickvm]", "")
  s = s:gsub("\1", "%%")
  s = s:gsub("%s+", " ")
  return trim(s)
end

local function loadUsage()
  usage = {}
  local f = io.open(usagePath(), "r")
  if not f then return end
  for line in f:lines() do
    local id, cnt, last = line:match("^([^\t]+)\t(%d+)\t?(%d*)$")
    if id and id ~= "" then
      local n = tonumber(cnt) or 0
      if n > 0 then
        usage[id] = { count = n, last = tonumber(last) or 0 }
      end
    end
  end
  f:close()
end

local function saveUsage()
  local dir = cacheDir()
  os.execute("mkdir -p " .. util.shellQuote(dir))
  local tmp = usagePath() .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return end
  local keys = {}
  for id in pairs(usage) do keys[#keys + 1] = id end
  table.sort(keys)
  for _, id in ipairs(keys) do
    local u = usage[id]
    if u and u.count and u.count > 0 then
      f:write(string.format("%s\t%d\t%d\n", id, u.count, u.last or 0))
    end
  end
  f:close()
  os.rename(tmp, usagePath())
end

local function currentDesktops()
  local raw = os.getenv("XDG_CURRENT_DESKTOP") or ""
  local set = {}
  for part in raw:gmatch("[^:]+") do
    local p = trim(part):lower()
    if p ~= "" then set[p] = true end
  end
  if not next(set) then set["hyprland"] = true end
  return set
end

local function matchesDesktopList(listStr, deskSet)
  if not listStr or listStr == "" then return false end
  for part in listStr:gmatch("[^;]+") do
    local p = trim(part):lower()
    if p ~= "" and deskSet[p] then return true end
  end
  return false
end

local function parseDesktopFile(path, desktopId, deskSet)
  local f = io.open(path, "r")
  if not f then return nil, false end

  local inMain = false
  local fields = {}
  for line in f:lines() do
    local trimmed = trim(line)
    if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
      local sec = trimmed:match("^%[(.+)%]$")
      if sec then
        if sec == "Desktop Entry" then
          inMain = true
        elseif inMain then
          break
        end
      elseif inMain then
        local k, v = line:match("^([A-Za-z0-9%-]+)%s*=%s*(.*)$")
        if k and not fields[k] then
          fields[k] = trim(v)
        end
      end
    end
  end
  f:close()

  if fields.Hidden == "true" then return nil, true end
  if fields.Type ~= "Application" then return nil, false end
  local suppressed = (not cfg.show_hidden and fields.NoDisplay == "true")
    or matchesDesktopList(fields.NotShowIn, deskSet)
    or (fields.OnlyShowIn and not matchesDesktopList(fields.OnlyShowIn, deskSet))

  local name = fields.Name
  local execRaw = fields.Exec
  if not name or name == "" or not execRaw or execRaw == "" then return nil, false end

  local execCmd = cleanExec(execRaw)
  if execCmd == "" then return nil, false end

  local generic = fields.GenericName or ""
  local comment = fields.Comment or ""
  local keywords = (fields.Keywords or ""):gsub(";", " ")
  local categories = (fields.Categories or ""):gsub(";", " ")
  local primaryCat = (fields.Categories or ""):match("^([^;]+)") or ""
  local subtitle = (generic ~= "" and generic:lower() ~= name:lower()) and generic or comment

  local nameLower = name:lower()
  local searchParts = {
    nameLower,
    generic:lower(),
    keywords:lower(),
    comment:lower(),
    desktopId:lower(),
    execCmd:lower(),
    categories:lower(),
  }

  return {
    id = desktopId,
    name = name,
    name_lower = nameLower,
    generic = generic,
    comment = comment,
    subtitle = subtitle,
    exec_raw = execRaw,
    exec = execCmd,
    icon = fields.Icon or "",
    startup_wm_class = fields.StartupWMClass or "",
    path = fields.Path or "",
    terminal = fields.Terminal == "true",
    category = primaryCat,
    categories = categories,
    keywords = keywords,
    desktop_path = path,
    search = table.concat(searchParts, " "),
  }, suppressed
end

local function applicationDirs()
  local home = os.getenv("HOME") or ""
  local xdgHome = os.getenv("XDG_DATA_HOME")
  if not xdgHome or xdgHome == "" then
    xdgHome = home .. "/.local/share"
  end

  local rawDirs = { xdgHome }
  local xdgData = os.getenv("XDG_DATA_DIRS") or ""
  for part in xdgData:gmatch("[^:]+") do
    local p = trim(part)
    if p ~= "" then rawDirs[#rawDirs + 1] = p end
  end

  local fallbacks = {
    home .. "/.nix-profile/share",
    "/etc/profiles/per-user/" .. (os.getenv("USER") or "") .. "/share",
    "/run/current-system/sw/share",
    "/usr/local/share",
    "/usr/share",
  }
  for _, p in ipairs(fallbacks) do
    rawDirs[#rawDirs + 1] = p
  end

  local out = {}
  local seen = {}
  for _, base in ipairs(rawDirs) do
    local dir = base:gsub("/+$", "") .. "/applications"
    if not seen[dir] then
      seen[dir] = true
      out[#out + 1] = dir
    end
  end
  return out
end

local function notifyListeners()
  for _, fn in pairs(listeners) do
    pcall(fn, apps)
  end
end

-- Default comparator: most used on top (count desc, last used desc),
-- then alphabetical A to Z by name (case-insensitive), tie-break by id.
local function defaultCompare(a, b)
  local ua = usage[a.id]
  local ub = usage[b.id]
  local ca = ua and ua.count or 0
  local cb = ub and ub.count or 0
  if ca ~= cb then return ca > cb end
  if ca > 0 then
    local la = ua.last or 0
    local lb = ub.last or 0
    if la ~= lb then return la > lb end
  end
  if a.name_lower ~= b.name_lower then return a.name_lower < b.name_lower end
  return a.id < b.id
end

local function sortApps()
  table.sort(apps, defaultCompare)
end

function M.scan()
  local dirs = applicationDirs()
  local deskSet = currentDesktops()
  local seenId = {}
  local seenSignature = {}
  local list = {}
  local byId = {}
  local byClass, byDesktopName = {}, {}

  -- Single shell pass over existing application directories in exact XDG priority order.
  local parts = {}
  for _, d in ipairs(dirs) do
    parts[#parts + 1] = util.shellQuote(d)
  end
  local cmd = "for d in " .. table.concat(parts, " ") .. "; do "
    .. "[ -d \"$d\" ] || continue; "
    .. "find -L \"$d\" -maxdepth 2 -type f -name '*.desktop' -print 2>/dev/null "
    .. "| while IFS= read -r f; do printf '%s\\t%s\\n' \"$d\" \"$f\"; done; "
    .. "done"

  local raw = util.capture(cmd)
  for line in raw:gmatch("[^\n]+") do
    local base, full = line:match("^([^\t]+)\t(.+)$")
    if base and full then
      local rel = full:sub(#base + 2)
      if rel and rel ~= "" then
        local desktopId = rel:gsub("/", "-")
        if not seenId[desktopId] then
          seenId[desktopId] = true
          local entry, suppressed = parseDesktopFile(full, desktopId, deskSet)
          if entry then
            -- Window icons also use entries that are not shown in the launcher.
            local name = desktopId:gsub("%.desktop$", ""):lower()
            local class = entry.startup_wm_class:lower()
            byDesktopName[name] = byDesktopName[name] or entry
            if class ~= "" then byClass[class] = byClass[class] or entry end
            if not suppressed then
              local sig = entry.name_lower .. "\0" .. entry.exec
              if not seenSignature[sig] then
                seenSignature[sig] = true
                list[#list + 1] = entry
                byId[entry.id] = entry
              end
            end
          end
        end
      end
    end
  end

  apps = list
  appsById = byId
  appsByClass, appsByDesktopName = byClass, byDesktopName
  iconCache = {}
  sortApps()
  notifyListeners()
  return apps
end

function M.configure(opts, previous)
  cfg.terminal = opts.terminal
  cfg.show_hidden, cfg.notify_on_launch = opts.show_hidden, opts.notify_on_launch
  if opts.show_hidden ~= previous.show_hidden then M.scan() end
end

function M.init(b, userCfg)
  backend = b
  if type(userCfg) == "table" then
    for k, v in pairs(userCfg) do
      if v ~= nil then cfg[k] = v end
    end
  end
  if backend then
    pcall(function() sysIcons = backend:system_icons() end)
  end
  if initialized then return end
  initialized = true
  loadUsage()
  M.scan()
end

function M.all()
  if not initialized then
    initialized = true
    loadUsage()
    M.scan()
  end
  return apps
end

function M.getUsage(id)
  local u = usage[id]
  return u and u.count or 0
end

function M.topUsed(limit)
  local out = {}
  local maxN = limit or 5
  for _, app in ipairs(M.all()) do
    local c = M.getUsage(app.id)
    if c > 0 then
      out[#out + 1] = { app = app, count = c }
      if #out >= maxN then break end
    else
      break
    end
  end
  return out
end

-- Render cached artwork immediately, but distinguish a cached miss from a
-- name that has not been looked up (cold theme searches can be expensive).
function M.cachedIcon(app)
  local name = app and app.icon
  if not name or name == "" then return nil, nil, true end
  local cached = iconCache[name]
  if cached == false then return nil, nil, true end
  if cached then return cached.desc, cached.path, true end
  return nil, nil, false
end

function M.resolveIcon(app)
  local desc, path, known = M.cachedIcon(app)
  if known then return desc, path end
  local name = app.icon

  if name:find("/", 1, true) and fileExists(name) then
    iconCache[name] = { desc = nil, path = name }
    return nil, name
  end

  if sysIcons then
    local ok, desc = pcall(function() return sysIcons:lookup_icon(name) end)
    if ok and desc and desc:exists() then
      iconCache[name] = { desc = desc, path = nil }
      return desc, nil
    end
  end

  iconCache[name] = false
  return nil, nil
end

-- Hyprland reports a Wayland app ID or X11 class. Prefer the desktop entry's
-- Icon field; some apps only have a theme icon named after their class.
function M.resolveWindowIcon(class)
  if type(class) ~= "string" or class == "" then return nil, nil end
  local key = class:lower()
  local desc, path = M.resolveIcon(appsByDesktopName[key])
  if desc or path then return desc, path end
  desc, path = M.resolveIcon(appsByClass[key])
  if desc or path then return desc, path end
  -- A window-provided class is not a file path.
  if not class:match("^[%w_.-]+$") or class:match("^%.+$") then return nil, nil end
  desc = M.resolveIcon({ icon = class })
  if not desc and key ~= class then desc = M.resolveIcon({ icon = key }) end
  return desc, nil
end

-- Search & rank apps.
-- Empty query returns the default order (most used on top, then A to Z).
function M.search(query)
  local list = M.all()
  local q = trim(query):lower()
  if q == "" then return list end

  local tokens = {}
  for tok in q:gmatch("%S+") do
    tokens[#tokens + 1] = tok
  end
  if #tokens == 0 then return list end

  local scored = {}
  for _, app in ipairs(list) do
    local ok = true
    for _, tok in ipairs(tokens) do
      if not app.search:find(tok, 1, true) then
        ok = false
        break
      end
    end
    if ok then
      local score = 0
      local nl = app.name_lower
      if nl == q then
        score = 1000
      elseif nl:sub(1, #q) == q then
        score = 800
      elseif nl:find(" " .. q, 1, true) then
        score = 650
      elseif nl:find(q, 1, true) then
        score = 500
      elseif app.generic:lower():find(q, 1, true) then
        score = 350
      elseif app.keywords:lower():find(q, 1, true) then
        score = 300
      elseif app.id:lower():find(q, 1, true) then
        score = 250
      else
        score = 150
      end

      -- Usage boost keeps frequently launched matches near the top within a tier.
      local cnt = M.getUsage(app.id)
      if cnt > 0 then
        score = score + math.min(120, cnt * 12)
      end

      scored[#scored + 1] = { app = app, score = score }
    end
  end

  table.sort(scored, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return defaultCompare(a.app, b.app)
  end)

  local out = {}
  for i = 1, #scored do out[i] = scored[i].app end
  return out
end

function M.launch(app)
  if not app or not app.exec or app.exec == "" then return false end

  local cmd = app.exec
  if app.path and app.path ~= "" then
    cmd = "cd " .. util.shellQuote(app.path) .. " && " .. cmd
  end
  if app.terminal then
    cmd = terminalCommand(detectTerminal(), cmd)
  end

  hypr.dispatch(string.format("hl.dsp.exec_cmd(%q)", cmd))

  local u = usage[app.id]
  if not u then
    u = { count = 0, last = 0 }
    usage[app.id] = u
  end
  u.count = u.count + 1
  u.last = os.time()
  saveUsage()
  sortApps()
  notifyListeners()

  if cfg.notify_on_launch then
    hypr.notify("Launched " .. app.name)
  end
  return true
end

function M.subscribe(fn)
  local id = tostring(fn) .. tostring(util.monoMs())
  listeners[id] = fn
  return function() listeners[id] = nil end
end

return M
