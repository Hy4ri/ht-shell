-- Short-lived, argv-only command runner. Never wait for a child inside the UI loop.
local available, native = pcall(require, "subprocess")
local M = {}
local POLL_MS, CHUNK_SIZE, CHUNKS_PER_TICK = 10, 32768, 4

-- callback(stdout, error) is always deferred; cancel suppresses delivery and
-- terminates the child's process group. The timer continues until it is reaped.
function M.run(backend, argv, opts, callback)
  opts = opts or {}
  local job, spawnError
  if available then job, spawnError = native.spawn(argv) end
  if not job then
    local timer = backend:add_timer(1, function()
      callback(nil, spawnError or "subprocess helper unavailable (launch with run.sh)")
    end)
    return function() timer:cancel() end
  end

  local limit = opts.max_output or 256 * 1024
  local deadline = native.now() + (opts.timeout_ms or 5000)
  local chunks, size, eof, failure, cancelled, finished = {}, 0, false
  local function abort(reason)
    failure = reason
    native.kill(job)
    chunks = nil
  end
  local function finish(stdout, err)
    finished = true
    if not cancelled then callback(stdout, err) end
  end
  local function tick()
    if not failure and not eof then
      for _ = 1, CHUNKS_PER_TICK do
        local chunk, err = native.read(job, math.min(CHUNK_SIZE, limit - size + 1))
        if chunk == false then break end
        if not chunk then abort(err); break end
        if chunk == "" then eof = true; break end
        size = size + #chunk
        if size > limit then abort("output limit exceeded"); break end
        chunks[#chunks + 1] = chunk
      end
    end
    -- Avoid reaping the group leader while a possible descendant still owns
    -- stdout, so timeout/cancellation can terminate the whole group safely.
    if not failure and native.now() >= deadline and not eof then abort("timed out") end
    if failure or eof then
      local status, err = native.poll(job)
      if status ~= false then
        if failure or err then finish(nil, failure or err)
        elseif status == 0 then finish(table.concat(chunks), nil)
        elseif status < 0 then finish(nil, "killed by signal " .. -status)
        else finish(nil, "exited with status " .. status) end
        return
      end
      if not failure and native.now() >= deadline then abort("timed out") end
    end
    backend:add_timer(POLL_MS, tick)
  end
  backend:add_timer(POLL_MS, tick)
  return function()
    if finished or cancelled then return end
    cancelled = true
    if not failure then abort("cancelled") end
  end
end

return M
