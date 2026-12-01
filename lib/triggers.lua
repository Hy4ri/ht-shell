-- Consume file triggers from the shell's helper scripts without forks.
local util = require("lib.util")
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

local function invoke(app, id, action, legacy)
  local plugin = app.plugins and app.plugins.byId and app.plugins.byId[id]
  local fn = plugin and plugin.actions and plugin.actions[action]
  if type(fn) == "function" then
    local ok, err = xpcall(function() fn(app.shell, nil) end, debug.traceback)
    if not ok then util.log("error", "%s.%s: %s", id, action, tostring(err)) end
    return
  end
  local method = legacy and app[legacy]
  if type(method) ~= "function" then
    util.log("error", "unknown action %s.%s", tostring(id), tostring(action))
    return
  end
  local ok, err = xpcall(method, debug.traceback)
  if not ok then util.log("error", "%s: %s", legacy, tostring(err)) end
end

function M.start(backend, app, base)
  base = base or ((os.getenv("XDG_RUNTIME_DIR") or "/tmp")
    .. "/ht-bar-" .. (os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "default"))
  local watched = {}
  for _, alias in ipairs(aliases) do
    local path = base .. alias[1]
    os.remove(path)
    watched[#watched + 1] = { path = path, id = alias[2], action = alias[3], legacy = alias[4] }
  end
  if app.plugins and app.plugins.order then
    for _, id in ipairs(app.plugins.order) do
      local mod = app.plugins.byId[id]
      for name in pairs(mod.actions or {}) do
        local path = base .. "." .. id .. "." .. name
        os.remove(path)
        watched[#watched + 1] = { path = path, id = id, action = name }
      end
    end
  end

  local function poll()
    for _, item in ipairs(watched) do
      if os.remove(item.path) then invoke(app, item.id, item.action, item.legacy) end
    end
    backend:add_timer(100, poll)
  end
  backend:add_timer(100, poll)
end

return M
