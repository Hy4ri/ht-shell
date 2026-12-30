-- Consume file triggers from the shell's helper scripts without forks.
local util = require("lib.util")
local hasFilewatch, filewatch = pcall(require, "filewatch")
local M = {}

-- Legacy file names stay aliases. A new plugin is <base>.<id>.<action>.
local aliases = {
  { ".lock", "lock", "lock", "lock" },
  { ".emoji", "emoji", "toggle", "toggleEmoji" },
  { ".launcher", "launcher", "toggle", "toggleLauncher" },
  { ".audio", "volume", "toggle", "toggleAudio" },
  { ".brightness", "brightness", "toggle", "toggleBrightness" },
  { ".settings", "settings", "toggle", "toggleSettings" },
  { ".power", "power", "toggle", "togglePower" },
  { ".screenshot", "screenshot", "capture", nil },
}

local MAX_PAYLOAD = 4096
local unpack = table.unpack or unpack

local function parsePayload(body)
  if type(body) ~= "string" or body == "" then return nil end
  body = body:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\n+$", "")
  if body == "" then return nil end
  local args = {}
  local start = 1
  while true do
    local nl = body:find("\n", start, true)
    if not nl then
      args[#args + 1] = body:sub(start)
      break
    end
    args[#args + 1] = body:sub(start, nl - 1)
    start = nl + 1
  end
  return args
end

local function consume(path)
  local f = io.open(path, "rb")
  local body = nil
  if f then
    body = f:read(MAX_PAYLOAD)
    f:close()
  end
  if not os.remove(path) then return false end
  return true, parsePayload(body)
end

local function invoke(app, id, action, legacy, args)
  local plugin = app.plugins and app.plugins.byId and app.plugins.byId[id]
  local fn = plugin and plugin.actions and plugin.actions[action]
  if type(fn) == "function" then
    local ok, err = xpcall(function()
      if args and #args > 0 then
        fn(app.shell, nil, unpack(args, 1, #args))
      else
        fn(app.shell, nil)
      end
    end, debug.traceback)
    if not ok then util.log("error", "%s.%s: %s", id, action, tostring(err)) end
    return
  end
  local method = legacy and app[legacy]
  if type(method) ~= "function" then
    util.log("error", "unknown action %s.%s", tostring(id), tostring(action))
    return
  end
  local ok, err = xpcall(function()
    if args and #args > 0 then
      method(unpack(args, 1, #args))
    else
      method()
    end
  end, debug.traceback)
  if not ok then util.log("error", "%s: %s", legacy, tostring(err)) end
end

function M.start(backend, app, base)
  base = base or ((os.getenv("XDG_RUNTIME_DIR") or "/tmp")
    .. "/ht-bar-" .. (os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "default"))
  local dir, prefix = base:match("^(.*)/([^/]+)$")
  if not dir then
    dir, prefix = ".", base
  elseif dir == "" then
    dir = "/"
  end

  local watched = {}
  local byName = {}
  local function register(suffix, id, action, legacy)
    local path = base .. suffix
    os.remove(path)
    local item = { path = path, id = id, action = action, legacy = legacy }
    watched[#watched + 1] = item
    byName[prefix .. suffix] = item
  end

  for _, alias in ipairs(aliases) do
    register(alias[1], alias[2], alias[3], alias[4])
  end
  if app.plugins and app.plugins.order then
    for _, id in ipairs(app.plugins.order) do
      local mod = app.plugins.byId[id]
      for name in pairs(mod.actions or {}) do
        register("." .. id .. "." .. name, id, name)
      end
    end
  end

  local function scanAll()
    for _, item in ipairs(watched) do
      local ok, args = consume(item.path)
      if ok then invoke(app, item.id, item.action, item.legacy, args) end
    end
  end

  local function startPolling()
    local function poll()
      scanAll()
      backend:add_timer(100, poll)
    end
    backend:add_timer(100, poll)
  end

  if not hasFilewatch or type(filewatch.drain_events) ~= "function"
      or not (backend.add_fd and backend.remove_fd and backend.add_idle) then
    startPolling()
    return
  end

  local handle, fd = filewatch.open(dir, true)
  if not handle then
    util.log("warn", "Trigger file watch unavailable: %s; falling back to polling", tostring(fd))
    startPolling()
    return
  end

  local watch = handle
  local ok, err = pcall(backend.add_fd, backend, fd, function()
    if watch ~= handle then return end
    local events, overflow = filewatch.drain_events(handle)
    if events == nil then
      watch = nil
      -- The toolkit is iterating its FD list here. Remove it after dispatch.
      backend:add_idle(function()
        backend:remove_fd(fd)
        filewatch.close(handle)
      end)
      util.log("warn", "Trigger file watch lost; falling back to polling")
      startPolling()
      return
    end
    if overflow then
      scanAll()
      return
    end
    for _, name in ipairs(events) do
      local item = byName[name]
      if item then
        local consumed, args = consume(item.path)
        if consumed then
          invoke(app, item.id, item.action, item.legacy, args)
        end
      end
    end
  end)
  if not ok then
    filewatch.close(handle)
    util.log("warn", "Could not attach trigger file watch: %s; falling back to polling", tostring(err))
    startPolling()
  else
    -- A writer may have created a flag after stale cleanup but before watch setup.
    scanAll()
  end
end

return M
