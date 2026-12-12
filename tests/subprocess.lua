-- Requires the built subprocess helper; exercises real children and pipes.
local process = require("lib.process")
local native = require("subprocess")

local function run(argv, opts, cancelImmediately)
  local calls, results, ticks = 0, nil, 0
  local runTimer
  local backend = { add_timer = function(_, _, fn)
    assert(not runTimer)
    local timer = { fn = fn, cancel = function() runTimer = nil end }
    runTimer = timer
    return timer
  end }
  local cancel = process.run(backend, argv, opts, function(out, err)
    calls = calls + 1
    results = {out, err}
  end)
  assert(calls == 0, "callback was not deferred")
  if cancelImmediately then cancel(); cancel() end
  while runTimer do
    assert(ticks < 300, "transport never quiesced")
    local nextTimer = runTimer
    runTimer = nil
    os.execute("sleep 0.01")
    nextTimer.fn()
    ticks = ticks + 1
  end
  if cancelImmediately then assert(calls == 0); return end
  assert(calls == 1)
  return table.unpack(results, 1, 2)
end

local out, err = run({"printf", "%s", "literal; $HOME"})
assert(out == "literal; $HOME" and err == nil)
out, err = run({"head", "-c", "140000", "/dev/zero"})
assert(out and #out == 140000 and out:sub(-1) == "\0" and not err)
out, err = run({"head", "-c", "50000", "/dev/zero"}, {max_output = 32000})
assert(out == nil and err == "output limit exceeded")
out, err = run({"sh", "-c", "printf partial; exit 7"})
assert(out == nil and err == "exited with status 7")
out, err = run({"/nonexistent/ht-shell-test-command"})
assert(out == nil and err)
local start = native.now()
out, err = run({"sh", "-c", "sleep 5 & exit 0"}, {timeout_ms = 30})
assert(out == nil and err == "timed out" and native.now() - start < 1500)
run({"sleep", "5"}, nil, true)
local streamJob = native.spawn({ "printf", "streamed" })
assert(streamJob, "stream spawn failed")
local streamFd = native.fd(streamJob)
assert(type(streamFd) == "number" and streamFd >= 3, "fd() must expose the stdout pipe")
local streamOut = ""
for _ = 1, 50 do
  local chunk = native.read(streamJob, 4096)
  if chunk == "" then break end
  if type(chunk) == "string" then streamOut = streamOut .. chunk end
  if chunk == false then os.execute("sleep 0.01") end
end
assert(streamOut == "streamed", "streamed read mismatch")
print("native subprocess tests passed")
