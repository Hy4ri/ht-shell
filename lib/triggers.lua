-- Consume file triggers from the shell's helper scripts without forks.
local util = require("lib.util")
local M = {}

local actions = {
  { ".lock", "lock" },
  { ".emoji", "toggleEmoji" },
  { ".launcher", "toggleLauncher" },
  { ".audio", "toggleAudio" },
  { ".brightness", "toggleBrightness" },
  { ".settings", "toggleSettings" },
  { ".power", "togglePower" },
}

function M.start(backend, app, base)
  base = base or ((os.getenv("XDG_RUNTIME_DIR") or "/tmp")
    .. "/ht-bar-" .. (os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "default"))
  local paths = {}
  for i, action in ipairs(actions) do
    paths[i] = base .. action[1]
    os.remove(paths[i])
  end

  local function poll()
    for i, path in ipairs(paths) do
      if os.remove(path) then
        local action = actions[i][2]
        local ok, err = xpcall(app[action], debug.traceback)
        if not ok then util.log("error", "%s: %s", action, tostring(err)) end
      end
    end
    backend:addTimer(100, poll)
  end
  backend:addTimer(100, poll)
end

return M
