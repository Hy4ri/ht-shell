-- Policy for compositor-timed actions. No wall clock or periodic input polling.
local Schedule = require("lib.idle_schedule")
local M = {}

function M.start(backend, native, actions)
  local handle, fd, lockEvents
  local rows, armed, dimPercent = {}, {}, 20
  local paused, asleep, blockedSleep = false, false, false
  local reached, dimmed, powerFired = 0, nil, false
  local stopped = false

  local function restore()
    if dimmed then
      local saved = dimmed
      dimmed = nil
      actions.restore(saved)
    end
  end

  local function close(defer)
    local old, oldFd = handle, fd
    handle, fd, lockEvents, reached = nil, nil, nil, 0
    if old then
      local function release()
        backend:remove_fd(oldFd)
        native.close(old)
      end
      -- Never mutate the toolkit's fd list from inside its fd callback.
      if defer then backend:add_idle(release) else release() end
    end
    restore()
  end

  local function read()
    if not handle then return end
    local current, resumed, locked = native.drain(handle)
    if not current then
      actions.warn(resumed)
      close(true)
      return
    end
    if paused or asleep or stopped then return end

    -- Use the final state in this Wayland batch. An idle event immediately
    -- followed by resume must never lock, dim or suspend the active session.
    if resumed ~= 0 then restore(); powerFired = false end
    local newlyReached = current & ~(reached & ~resumed)
    reached = current
    for i, row in ipairs(armed) do
      if (newlyReached & (1 << (i - 1))) ~= 0 then
        local action = row.action
        if action == "lock" then
          if not locked then actions.lock() end
        elseif action == "dim" then
          if not dimmed then dimmed = actions.dim(dimPercent) end
        elseif action == "command" then
          actions.command(row.command)
        elseif not powerFired then
          if action == "shutdown" then
            powerFired = actions.power("PowerOff") ~= false
          elseif action == "sleep" and not blockedSleep then
            if locked then powerFired = actions.power("Suspend") ~= false
            else actions.warn("skipping idle sleep: session lock was not confirmed") end
          end
          if powerFired then break end
        end
      end
    end
  end

  local function restart(allowOpen)
    restore()
    reached, powerFired, armed = 0, false, {}
    if stopped then return end
    if not handle and allowOpen and #rows > 0 then
      if not (native and backend.add_fd and backend.remove_fd and backend.add_idle) then
        actions.warn("Wayland idle watcher unavailable")
        return
      end
      local watcher, watchFd, hasLockEvents = native.open()
      if not watcher then actions.warn(watchFd); return end
      local ok, err = pcall(backend.add_fd, backend, watchFd, function()
        if handle == watcher then read() end
      end)
      if not ok then
        native.close(watcher)
        actions.warn(err)
        return
      end
      handle, fd, lockEvents = watcher, watchFd, hasLockEvents
    end
    if not handle then return end
    local delays = {}
    if not paused and not asleep then
      for _, row in ipairs(rows) do
        if row.action ~= "sleep" or lockEvents then
          armed[#armed + 1] = row
          delays[#delays + 1] = row.after * 1000
        end
      end
    end
    local ok, err = native.arm(handle, delays)
    if not ok then actions.warn(err); close(true) end
  end

  return {
    configure = function(cfg)
      cfg = type(cfg) == "table" and cfg or {}
      rows = {}
      if cfg.enabled == true then
        local valid, err, index = Schedule.normalize(cfg.triggers)
        local pct = type(cfg.dim_percent) == "number" and math.tointeger(cfg.dim_percent)
        if not valid then
          actions.warn((index and ("trigger %d: "):format(index) or "") .. err)
        elseif not pct or pct < 1 or pct > 90 then
          actions.warn("idle triggers disabled: dim_percent must be 1–90")
        else
          rows, dimPercent = Schedule.ordered(valid), pct
        end
      end
      restart(true)
      if handle and not lockEvents then
        for _, row in ipairs(rows) do
          if row.action == "sleep" then
            actions.warn("idle sleep disabled: Hyprland lock notifications unavailable")
            break
          end
        end
      end
    end,
    inhibitors = function(blockIdle, blockSleep)
      blockedSleep = blockSleep
      if paused ~= blockIdle then
        paused = blockIdle
        restart()
      end
    end,
    prepareForSleep = function(sleeping)
      -- This also resets a pre-suspend idle period after waking without input.
      asleep = sleeping
      restart()
    end,
    shutdown = function()
      stopped = true
      close(false)
    end,
  }
end

return M
