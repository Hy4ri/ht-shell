-- One unread count per shell, shared by all mounted GitHub widgets.
local util = require("lib.util")
local M = {}

local POLL_MS, RETRY_MS, MIN_REFRESH_MS = 120000, 300000, 60000
local CHECK_MS, DEADLINE_MS = 250, 20000
local FETCH = [[
if ! command -v gh >/dev/null 2>&1; then
  printf 'missing\n'
elif GH_PROMPT_DISABLED=1 timeout -k 2s 15s gh api --hostname github.com --paginate \
    '/notifications?per_page=100' --jq 'if type == "array" then length else error("expected array") end'; then
  printf 'ok\n'
else
  printf 'failed\n'
fi]]

local function readResult(path)
  local f = io.open(path, "r")
  if not f then return "" end
  local raw = f:read("a")
  f:close()
  return raw
end

local function decode(raw)
  if raw == "missing\n" then return nil, "GitHub CLI (gh) is not installed" end
  local pages = raw:match("^(.*\n)ok\n$")
  if pages then
    local total = 0
    for line in pages:gmatch("(.-)\n") do
      local n = line:match("^%d+$") and math.tointeger(line)
      if not n or n > 100 then return nil, "Could not read GitHub notifications" end
      total = total + n
    end
    return total
  end
  return nil, "Could not read GitHub notifications"
end

function M.new(backend)
  local listeners, state = {}, { loading = true }
  local timer, pending, finishedAt, delay
  local refresh, schedule

  local function publish(nextState)
    state = nextState
    for _, fn in pairs(listeners) do fn(state) end
  end

  local function finish(count, err)
    pending = nil
    finishedAt, delay = util.monoMs(), err and RETRY_MS or POLL_MS
    publish({ count = count, error = err })
    schedule()
  end

  schedule = function()
    if timer or pending or not next(listeners) then return end
    local remaining = finishedAt and finishedAt + delay - util.monoMs() or 0
    if remaining <= 0 then refresh(); return end
    timer = backend:add_timer(remaining, function()
      timer = nil
      schedule()
    end)
  end

  refresh = function()
    if pending or not next(listeners) then return end
    local now = util.monoMs()
    if finishedAt and now - finishedAt < MIN_REFRESH_MS then return end
    if timer then timer:cancel(); timer = nil end

    -- Lua creates this private file. Only page lengths and a final status go
    -- into it, so a failed later page cannot be mistaken for a complete total.
    local ok, path = pcall(os.tmpname)
    if not ok or not path then finish(nil, "Could not start GitHub refresh"); return end
    pending = path
    publish({ count = state.count, loading = true })
    util.spawn("(\n" .. FETCH .. "\n) >" .. util.shellQuote(path))

    local function check()
      local raw = readResult(path)
      if raw:sub(-3) == "ok\n" or raw:sub(-7) == "failed\n" or raw == "missing\n"
          or util.monoMs() - now >= DEADLINE_MS then
        os.remove(path)
        finish(decode(raw))
      else
        backend:add_timer(CHECK_MS, check)
      end
    end
    backend:add_timer(CHECK_MS, check)
  end

  return {
    subscribe = function(fn)
      local key, before = {}, state
      listeners[key] = fn
      schedule()
      if state == before then fn(state) end
      return function()
        listeners[key] = nil
        if not next(listeners) and timer then timer:cancel(); timer = nil end
        -- A bounded request already in flight finishes and cleans up normally.
      end
    end,
    refresh = refresh,
    open = function() util.spawn("xdg-open https://github.com/notifications") end,
  }
end

return M
