-- One unread inbox per shell, shared by the bar badges and the popover.
local util = require("lib.util")
local M = {}

local POLL_MS, RETRY_MS, MIN_REFRESH_MS = 120000, 300000, 60000
local CHECK_MS, DEADLINE_MS = 250, 20000
local GH = "GH_PROMPT_DISABLED=1 timeout -k 2s 15s gh api --hostname github.com "
local FETCH = GH .. [[--paginate '/notifications?all=false&per_page=50' --jq '
  def clean: if type == "string" then gsub("[\\x00-\\x1f\\x7f]"; " ") else "" end;
  if type == "array" then "page",
    (.[] | [.id, .repository.full_name, .subject.type, .subject.title] | map(clean) | join("\t"))
  else error("expected array") end']]
local FETCH_ERROR = "Could not read GitHub notifications"
local MARK_ALL = [[response=$(]] .. GH .. [[-X PUT --include --silent /notifications) &&
  printf '%s\n' "$response" | sed -n '1s/^HTTP\/[^ ]* \([0-9][0-9][0-9]\).*/\1/p']]

local function readResult(path)
  local f = io.open(path, "r")
  if not f then return "" end
  local raw = f:read("a")
  f:close()
  return raw
end

local function decode(raw)
  if raw == "missing\n" then return nil, "GitHub CLI (gh) is not installed" end
  local pages = raw:match("^(page\n.*)ok\n$")
  if not pages then return nil, FETCH_ERROR end
  local items, seen = {}, {}
  for line in pages:gmatch("(.-)\n") do
    if line ~= "page" then
      local id, repo, kind, title = line:match("^(%d+)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
      if not id then return nil, FETCH_ERROR end
      if not seen[id] then
        items[#items + 1] = { id = id, repo = repo, kind = kind, title = title }
        seen[id] = true
      end
    end
  end
  return items
end

function M.new(backend)
  local listeners, state = {}, {}
  local timer, pending, finishedAt, delay
  local refresh, schedule

  local function publish(nextState)
    state = nextState
    for _, fn in pairs(listeners) do fn(state) end
  end

  local function request(command, busyState, complete)
    -- os.tmpname creates a private file; delete it after the bounded request.
    -- The footer keeps partial pages and HTTP failures out of the snapshot.
    local ok, path = pcall(os.tmpname)
    if not ok or not path then complete(""); return end
    pending = true
    local startedAt = util.monoMs()
    local cmd = "if ! command -v gh >/dev/null 2>&1; then printf 'missing\\n';"
      .. " elif " .. command .. "; then printf 'ok\\n'; else printf 'failed\\n'; fi"
    util.spawn("(" .. cmd .. ") >" .. util.shellQuote(path))
    publish(busyState)

    local function check()
      local raw = readResult(path)
      if raw == "ok\n" or raw == "failed\n" or raw == "missing\n"
          or raw:sub(-4) == "\nok\n" or raw:sub(-8) == "\nfailed\n"
          or util.monoMs() - startedAt >= DEADLINE_MS then
        os.remove(path)
        pending = nil
        complete(raw)
      else
        backend:add_timer(CHECK_MS, check)
      end
    end
    backend:add_timer(CHECK_MS, check)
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
    if finishedAt and util.monoMs() - finishedAt < MIN_REFRESH_MS then return end
    if timer then timer:cancel(); timer = nil end

    local previous, awaiting = state.items, state.bulkPending
    request(FETCH, { items = previous, loading = true, bulkPending = awaiting }, function(raw)
      local items, err = decode(raw)
      finishedAt, delay = util.monoMs(), err and RETRY_MS or POLL_MS
      publish({ items = items or previous, error = err, bulkPending = err and awaiting or nil })
      schedule()
    end)
  end

  local function markRead(id)
    local items = state.items
    if pending or state.bulkPending or not items or type(id) ~= "string" or not id:match("^%d+$") then return end
    local remaining = {}
    for _, item in ipairs(items) do
      if item.id ~= id then remaining[#remaining + 1] = item end
    end
    if #remaining == #items then return end
    local command = GH .. "-X PATCH --silent " .. util.shellQuote("/notifications/threads/" .. id)
    request(command, { items = items, marking = id, error = state.error }, function(raw)
      if raw == "ok\n" then
        publish({ items = remaining, error = state.error })
      else
        publish({ items = items, error = state.error, markError = id })
      end
      schedule()
    end)
  end

  local function markAllRead()
    local items, err = state.items, state.error
    if pending or state.bulkPending or not items or #items == 0 then return end
    request(MARK_ALL, { items = items, markingAll = true, error = err }, function(raw)
      if raw == "205\nok\n" then
        publish({ items = {} })
      elseif raw == "202\nok\n" then
        -- GitHub queued the write. Keep the rows until the next allowed GET.
        if timer then timer:cancel(); timer = nil end
        delay = MIN_REFRESH_MS
        publish({ items = items, bulkPending = true })
      else
        publish({ items = items, error = err, markError = "all" })
      end
      schedule()
    end)
  end

  return {
    get = function() return state end,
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
    markRead = markRead,
    markAllRead = markAllRead,
    open = function() util.spawn("xdg-open https://github.com/notifications") end,
  }
end

return M
