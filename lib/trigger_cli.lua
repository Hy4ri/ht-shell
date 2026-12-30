-- Shared helper for triggering actions on a running ht-shell instance.
local M = {}

local LEGACY_ALIAS = {
  lock = ".lock",
  emoji = ".emoji",
  launcher = ".launcher",
  audio = ".audio",
  brightness = ".brightness",
  settings = ".settings",
  power = ".power",
  screenshot = ".screenshot",
}

function M.isRunning()
  local ok = os.execute('pgrep -f "ht-shell.*main\\.lua" >/dev/null 2>&1')
  return ok == true or ok == 0
end

function M.resolvePath(target, action, env)
  if type(target) ~= "string" or target == "" then
    return nil, "missing plugin or trigger name"
  end
  local runtime = (env and env.XDG_RUNTIME_DIR) or os.getenv("XDG_RUNTIME_DIR")
  if not runtime or runtime == "" then runtime = "/tmp" end
  local sig = (env and env.HYPRLAND_INSTANCE_SIGNATURE) or os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
  if not sig or sig == "" then sig = "default" end
  local base = runtime .. "/ht-bar-" .. sig

  if target:sub(1, 1) == "." then
    return base .. target
  end
  if not action and LEGACY_ALIAS[target] then
    return base .. LEGACY_ALIAS[target]
  end
  if target:find(".", 1, true) then
    return base .. "." .. target
  end
  return base .. "." .. target .. "." .. (action or "toggle")
end

local function collectArgs(opts)
  local out = {}
  if not opts then return out end
  if type(opts.args) == "table" then
    for i = 1, #opts.args do
      local v = opts.args[i]
      if v ~= nil then
        out[#out + 1] = tostring(v):gsub("[\r\n]+", " ")
      end
    end
  elseif opts.arg ~= nil then
    out[1] = tostring(opts.arg):gsub("[\r\n]+", " ")
  end
  return out
end

function M.parseCli(argv)
  argv = argv or {}
  local target = argv[1]
  if type(target) ~= "string" or target == "" then
    return nil, nil, {}
  end
  local action, startIdx
  if target:find(".", 1, true) then
    action = nil
    startIdx = 2
  else
    action = argv[2]
    startIdx = 3
  end
  local args = {}
  for i = startIdx, #argv do
    args[#args + 1] = argv[i]
  end
  return target, action, args
end

function M.trigger(target, action, opts)
  opts = opts or {}
  if not opts.skipRunningCheck and not M.isRunning() then
    return nil, "ht-shell is not running; start it with ./run.sh first."
  end
  local path, err = M.resolvePath(target, action, opts.env)
  if not path then return nil, err end
  local args = collectArgs(opts)
  if #args > 0 then
    local tag = tostring({}):match("0x[%da-fA-F]+") or tostring(os.time())
    local tmp = string.format("%s.tmp.%d.%s", path, math.floor(os.clock() * 1e6), tag)
    local f, openErr = io.open(tmp, "wb")
    if not f then
      return nil, "failed to write trigger " .. path .. ": " .. tostring(openErr)
    end
    local wrote, writeErr = f:write(table.concat(args, "\n"), "\n")
    local closed, closeErr = f:close()
    if not wrote or not closed then
      os.remove(tmp)
      return nil, "failed to write trigger " .. path .. ": " .. tostring(writeErr or closeErr)
    end
    local renamed, renameErr = os.rename(tmp, path)
    if not renamed then
      os.remove(tmp)
      return nil, "failed to move trigger " .. path .. ": " .. tostring(renameErr)
    end
    return path
  end
  local f, openErr = io.open(path, "w")
  if not f then
    return nil, "failed to write trigger " .. path .. ": " .. tostring(openErr)
  end
  f:close()
  return path
end

function M.run(target, action, opts)
  local ok, err = M.trigger(target, action, opts)
  if not ok then
    io.stderr:write(tostring(err) .. "\n")
    os.exit(1)
  end
  return ok
end

return M
