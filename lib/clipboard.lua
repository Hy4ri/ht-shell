-- Clipboard history service for ht-shell.
-- Read-only history snapshots and commands for the session clipboard daemon.
local util = require("lib.util")

local M = {}

local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./lib/"
local daemonLib = os.getenv("HT_CLIPBOARD_WAYLAND_LIB")
local sockOk, socket = pcall(require, "unixsock")
local hasFilewatch, filewatch = pcall(require, "filewatch")
local daemonBin = os.getenv("HT_CLIPBOARDD_BIN")
local nextLaunch = 0
local settingsDirty = true

local EXT_BY_MIME = {
  ["image/png"]  = "png",
  ["image/webp"] = "webp",
  ["image/jpeg"] = "jpg",
  ["image/gif"]  = "gif",
  ["image/bmp"]  = "bmp",
}

local backendRef = nil
local cfgRef = {
  max_items = 100,
  max_bytes = 20 * 1024 * 1024,
}
local listeners = {}
local pollTimer = nil
local panelOpen = false
local lastSeq = -1
local storeDir = nil

local state = {
  available = false,
  items = {},
  count = 0,
  current_hash = nil,
  last_error = nil,
}

local function resolveStoreDir()
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = (os.getenv("HOME") or "/tmp") .. "/.local/state"
  end
  return base .. "/ht-shell/clipboard"
end

local function fileExists(path)
  if not path or path == "" then return false end
  local f = io.open(path, "r")
  if not f then return false end
  f:close()
  return true
end

local function readTrimmed(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  if not s then return nil end
  local trimmed = s:gsub("^%s+", ""):gsub("%s+$", "")
  return trimmed
end

local function notify()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, state)
      if not ok then util.log("error", "clipboard listener: %s", tostring(err)) end
    end
  end
end

local function extFor(kind, mime)
  if kind == "image" then
    return EXT_BY_MIME[mime] or "png"
  end
  return "txt"
end

function M.itemPath(item)
  if not item or not storeDir then return nil end
  return storeDir .. "/items/" .. item.id .. "." .. extFor(item.kind, item.mime)
end

local DIRECT_IMAGE_MIMES = {
  ["image/png"] = true,
  ["image/jpeg"] = true,
  ["image/webp"] = true,
}

local DEFAULT_PREVIEW_BYTES = 32768

function M.thumbPath(item)
  if not item or item.kind ~= "image" or not storeDir then return nil end
  local thumb = storeDir .. "/thumbs/" .. item.id .. ".png"
  if fileExists(thumb) then return thumb end
  local raw = M.itemPath(item)
  if fileExists(raw) then return raw end
  return nil
end

function M.previewImagePath(item)
  if not item or item.kind ~= "image" then return nil end
  if type(item.path) == "string" and item.path ~= "" then return item.path end
  if not storeDir then return nil end
  if DIRECT_IMAGE_MIMES[item.mime] then
    local raw = M.itemPath(item)
    if fileExists(raw) then return raw end
  end
  return M.thumbPath(item)
end

function M.readText(item, maxBytes)
  if not item or item.kind == "image" then return nil, false end
  local limit = tonumber(maxBytes) or DEFAULT_PREVIEW_BYTES
  local raw = nil
  local path = M.itemPath(item)
  if path then
    local f = io.open(path, "r")
    if f then
      raw = f:read(limit + 1)
      f:close()
    end
  end
  if raw == nil then
    raw = item.text or item.preview or ""
  end
  local truncated = false
  if limit > 0 and #raw > limit then
    truncated = true
    local cut = limit
    while cut > 0 and (raw:byte(cut + 1) or 0) >= 0x80 and (raw:byte(cut + 1) or 0) < 0xC0 do
      cut = cut - 1
    end
    raw = raw:sub(1, cut)
  end
  return raw, truncated
end

function M.truncate(s, maxChars)
  if type(s) ~= "string" then return "" end
  s = s:gsub("[\r\n\t]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if not maxChars or maxChars <= 0 then return s end
  local ok, len = pcall(utf8.len, s)
  if ok and len then
    if len <= maxChars then return s end
    if maxChars <= 3 then
      local off = utf8.offset(s, maxChars + 1)
      return off and s:sub(1, off - 1) or s:sub(1, maxChars)
    end
    local off = utf8.offset(s, maxChars - 2)
    return (off and s:sub(1, off - 1) or s:sub(1, maxChars - 3)) .. "..."
  end
  if #s <= maxChars then return s end
  if maxChars <= 3 then return s:sub(1, maxChars) end
  return s:sub(1, maxChars - 3) .. "..."
end

-- Extract up to two clean display lines and total line count from a text entry.
function M.textPreviewLines(item, maxCharsPerLine)
  maxCharsPerLine = maxCharsPerLine or 64
  if not item or item.kind ~= "text" then return "", "", 0 end
  local path = M.itemPath(item)
  local raw = nil
  if path then
    local f = io.open(path, "r")
    if f then
      raw = f:read(2048)
      f:close()
    end
  end
  if not raw or raw == "" then
    return M.truncate(item.preview or "", maxCharsPerLine), "", 1
  end

  local lines = {}
  local totalLines = 0
  for line in (raw .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    totalLines = totalLines + 1
    local clean = line:gsub("\t", "  "):gsub("[%z\1-\31]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if clean ~= "" and #lines < 2 then
      lines[#lines + 1] = clean
    end
  end
  if totalLines > 1 and raw:sub(-1) == "\n" then
    totalLines = totalLines - 1
  end
  if #lines == 0 then
    return M.truncate(item.preview or "", maxCharsPerLine), "", math.max(1, totalLines)
  end
  if #lines == 1 then
    local s = lines[1]
    local ok, len = pcall(utf8.len, s)
    if ok and len and len > maxCharsPerLine then
      local off = utf8.offset(s, maxCharsPerLine + 1)
      if off then
        local first = s:sub(1, off - 1)
        local rest = s:sub(off):gsub("^%s+", "")
        return first, M.truncate(rest, maxCharsPerLine), math.max(1, totalLines)
      end
    end
    return M.truncate(s, maxCharsPerLine), "", math.max(1, totalLines)
  end
  return M.truncate(lines[1], maxCharsPerLine), M.truncate(lines[2], maxCharsPerLine), math.max(1, totalLines)
end

function M.formatBytes(n)
  n = tonumber(n) or 0
  if n < 1024 then return string.format("%d B", n) end
  if n < 1024 * 1024 then return string.format("%.1f KB", n / 1024) end
  return string.format("%.1f MB", n / (1024 * 1024))
end

function M.formatAge(ts)
  local diff = os.time() - (tonumber(ts) or 0)
  if diff < 0 then diff = 0 end
  if diff < 15 then return "Just now" end
  if diff < 60 then return string.format("%ds ago", diff) end
  if diff < 3600 then return string.format("%dm ago", math.floor(diff / 60)) end
  if diff < 86400 then return string.format("%dh ago", math.floor(diff / 3600)) end
  return string.format("%dd ago", math.floor(diff / 86400))
end

local function loadIndex()
  if not storeDir then return end
  local items = {}
  local f = io.open(storeDir .. "/index.tsv", "r")
  if f then
    for line in f:lines() do
      local id, kind, mime, bytes, ts, hash, w, h, prev =
        line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]*)\t([^\t]*)\t?(.*)$")
      if id and id:match("^%d+_%x+$") and kind and mime and hash then
        local item = {
          id = id,
          kind = kind,
          mime = mime,
          bytes = tonumber(bytes) or 0,
          timestamp = tonumber(ts) or 0,
          hash = hash,
          width = tonumber(w) or 0,
          height = tonumber(h) or 0,
          preview = prev or "",
        }
        item.search = (item.preview .. " " .. item.kind .. " " .. item.mime):lower()
        if fileExists(M.itemPath(item)) then
          items[#items + 1] = item
        end
      end
    end
    f:close()
  end

  state.items = items
  state.count = #items
end

local function connect()
  if not sockOk or not storeDir then return nil end
  return socket.connect(storeDir .. "/daemon.sock")
end

local function send(fd, message)
  local line = message .. "\n"
  return socket.send(fd, line) == #line
end

local function limits()
  local function clamped(key, fallback, max)
    return math.floor(math.max(1, math.min(max, tonumber(cfgRef[key]) or fallback)))
  end
  return clamped("max_items", 100, 2000), clamped("max_bytes", 20 * 1024 * 1024, 100 * 1024 * 1024)
end

local function checkDaemon()
  local fd = connect()
  if fd then
    if settingsDirty then
      local count, bytes = limits()
      settingsDirty = not send(fd, string.format("limits %d %d", count, bytes))
    end
    socket.close(fd)
    return true
  end
  if not sockOk or not daemonLib then
    return false, "Start ht-shell with run.sh to enable clipboard history"
  end
  local now = util.monoMs()
  if now >= nextLaunch then
    nextLaunch = now + 15000
    local count, bytes = limits()
    local quote = util.shellQuote
    local cmd
    if daemonBin and daemonBin ~= "" then
      cmd = string.format("%s %s %s %d %d </dev/null >/dev/null &",
        quote(daemonBin), quote(storeDir), quote(daemonLib or ""), count, bytes)
    else
      cmd = string.format("python3 %s %s %s %d %d </dev/null >/dev/null &",
        quote(here .. "clipboardd.py"), quote(storeDir), quote(daemonLib), count, bytes)
    end
    os.execute(cmd)
  end
  return false, "Clipboard daemon is not connected"
end

local function checkSeq(force)
  if not storeDir then return end
  local available, err = checkDaemon()
  local seq = tonumber(readTrimmed(storeDir .. "/seq")) or 0
  local current = readTrimmed(storeDir .. "/current.hash")
  state.current_hash = current ~= "" and current or nil
  if force or seq ~= lastSeq or available ~= state.available or err ~= state.last_error then
    lastSeq = seq
    state.available, state.last_error = available, err
    loadIndex()
    notify()
  end
end

local watchHandle, watchFd = nil, nil

local function schedulePoll()
  if pollTimer then
    pcall(function() pollTimer:cancel() end)
    pollTimer = nil
  end
  if not backendRef then return end
  local interval = panelOpen and 300 or 1200
  pollTimer = backendRef:add_timer(interval, function()
    pollTimer = nil
    checkSeq(false)
    schedulePoll()
  end)
end

-- Preferred wakeup: inotify on the store dir (daemon writes seq atomically).
-- Falls back to schedulePoll() if filewatch/add_fd is unavailable or dies.
local function startWatch()
  local backend = backendRef
  if not (hasFilewatch and backend and backend.add_fd and backend.remove_fd
      and backend.add_idle and storeDir) then
    schedulePoll()
    return
  end
  os.execute("mkdir -p " .. util.shellQuote(storeDir .. "/items")
    .. " " .. util.shellQuote(storeDir .. "/thumbs"))
  local handle, fd = filewatch.open(storeDir, true)
  if not handle then
    util.log("warn", "clipboard file watch unavailable: %s; falling back to polling", tostring(fd))
    schedulePoll()
    return
  end
  watchHandle, watchFd = handle, fd
  local ok, err = pcall(backend.add_fd, backend, fd, function()
    if watchHandle ~= handle then return end
    local events, overflow = filewatch.drain_events(handle)
    if events == nil then
      watchHandle, watchFd = nil, nil
      backend:add_idle(function()
        backend:remove_fd(fd)
        filewatch.close(handle)
      end)
      util.log("warn", "clipboard file watch lost; falling back to polling")
      schedulePoll()
      return
    end
    local sawSeq = overflow == true
    for _, name in ipairs(events) do
      if name == "seq" then sawSeq = true end
    end
    if sawSeq then checkSeq(false) end
  end)
  if not ok then
    watchHandle, watchFd = nil, nil
    filewatch.close(handle)
    util.log("warn", "Could not attach clipboard file watch: %s; falling back to polling", tostring(err))
    schedulePoll()
  end
end

function M.setPanelOpen(isOpen)
  panelOpen = isOpen == true
  if panelOpen then
    checkSeq(false)
  end
  if not watchHandle then schedulePoll() end
end

function M.refresh()
  checkSeq(true)
  return state
end

local function command(message, callback)
  local fd = connect()
  if not fd then
    if callback then callback(false, "Clipboard daemon is not connected") end
    return false
  end
  local sent = send(fd, message)
  if not sent or not callback then
    socket.close(fd)
    if callback then callback(false, "Clipboard command could not be sent") end
    return sent
  end
  socket.set_nonblock(fd, true)
  local reply, attempts = "", 0
  local function readReply()
    attempts = attempts + 1
    local data, err = socket.recv(fd, 16)
    reply = reply .. (data or "")
    if not reply:find("\n", 1, true) and (err == "EAGAIN" or (data and #data > 0))
      and attempts < 40 and backendRef then
      backendRef:add_timer(25, readReply)
      return
    end
    socket.close(fd)
    if reply == "ok\n" then callback(true) else callback(false, "Clipboard command failed") end
  end
  readReply()
  return true
end

local function validId(id)
  return type(id) == "string" and id:match("^%d+_%x+$") ~= nil
end

function M.copy(id, cb)
  if validId(id) then return command("copy " .. id, cb) end
  if cb then cb(false, "Invalid entry") end
  return false
end

function M.delete(id)
  return validId(id) and command("delete " .. id)
end

function M.clear()
  return command("clear")
end

function M.get()
  return state
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  local ok, err = pcall(fn, state)
  if not ok then util.log("error", "clipboard initial notify: %s", tostring(err)) end
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        break
      end
    end
  end
end

function M.configure(cfg)
  cfgRef = util.merge(cfgRef, cfg)
  settingsDirty = true
  checkSeq(true)
end

function M.init(backend, cfg)
  backendRef = backend
  if type(cfg) == "table" then cfgRef = util.merge(cfgRef, cfg) end
  storeDir = resolveStoreDir()
  checkSeq(true)
  startWatch()
end

return M
