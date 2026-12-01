-- Clipboard history service for ht-shell.
-- Captures text and image copies via `wl-paste --watch lib/clipboard_watch.sh`,
-- persists history under $XDG_STATE_HOME/ht-shell/clipboard/, and notifies
-- subscribers with zero-fork seq polling.
local util = require("lib.util")

local M = {}

local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./lib/"
local WATCH_SCRIPT = here .. "clipboard_watch.sh"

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

local function writeAtomic(path, content)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  f:write(content)
  f:close()
  os.rename(tmp, path)
  return true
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

function M.thumbPath(item)
  if not item or item.kind ~= "image" or not storeDir then return nil end
  local thumb = storeDir .. "/thumbs/" .. item.id .. ".png"
  if fileExists(thumb) then return thumb end
  local raw = M.itemPath(item)
  if fileExists(raw) then return raw end
  return nil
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
      if id and kind and mime and hash then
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
  state.current_hash = readTrimmed(storeDir .. "/current.hash")
end

local function saveIndexAndBump()
  if not storeDir then return end
  local buf = {}
  for _, item in ipairs(state.items) do
    buf[#buf + 1] = string.format(
      "%s\t%s\t%s\t%d\t%d\t%s\t%d\t%d\t%s\n",
      item.id,
      item.kind,
      item.mime,
      item.bytes or 0,
      item.timestamp or 0,
      item.hash or "",
      item.width or 0,
      item.height or 0,
      (item.preview or ""):gsub("[\r\n\t]", " ")
    )
  end
  writeAtomic(storeDir .. "/index.tsv", table.concat(buf))
  local seq = tonumber(readTrimmed(storeDir .. "/seq")) or 0
  seq = seq + 1
  writeAtomic(storeDir .. "/seq", tostring(seq) .. "\n")
  lastSeq = seq
end

local function checkSeq(force)
  if not storeDir then return end
  local seq = tonumber(readTrimmed(storeDir .. "/seq")) or 0
  if force or seq ~= lastSeq then
    lastSeq = seq
    loadIndex()
    notify()
  end
end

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

function M.setPanelOpen(isOpen)
  panelOpen = isOpen == true
  if panelOpen then
    checkSeq(false)
  end
  schedulePoll()
end

function M.refresh()
  checkSeq(true)
  return state
end

function M.copy(id, cb)
  local target = nil
  for _, item in ipairs(state.items) do
    if item.id == id then
      target = item
      break
    end
  end
  if not target then
    if cb then cb(false, "Entry not found") end
    return false
  end
  local path = M.itemPath(target)
  if not fileExists(path) then
    if cb then cb(false, "Stored payload missing") end
    return false
  end

  -- Suppress self-reorder when our watcher sees this wl-copy selection.
  writeAtomic(storeDir .. "/suppress.hash", string.format("%s\t%d\n", target.hash, os.time()))
  writeAtomic(storeDir .. "/current.hash", target.hash .. "\n")
  state.current_hash = target.hash

  local cmd = string.format(
    "wl-copy --type %s < %s",
    util.shellQuote(target.mime),
    util.shellQuote(path)
  )
  util.spawn(cmd)
  notify()
  if cb then cb(true) end
  return true
end

function M.delete(id)
  if not id or not storeDir then return false end
  local removed = nil
  local kept = {}
  for _, item in ipairs(state.items) do
    if item.id == id and not removed then
      removed = item
    else
      kept[#kept + 1] = item
    end
  end
  if not removed then return false end

  local payload = M.itemPath(removed)
  if payload then os.remove(payload) end
  os.remove(storeDir .. "/thumbs/" .. removed.id .. ".png")

  state.items = kept
  state.count = #kept
  if state.current_hash == removed.hash then
    state.current_hash = nil
    os.remove(storeDir .. "/current.hash")
  end
  saveIndexAndBump()
  notify()
  return true
end

function M.clear()
  if not storeDir then return false end
  for _, item in ipairs(state.items) do
    local payload = M.itemPath(item)
    if payload then os.remove(payload) end
    os.remove(storeDir .. "/thumbs/" .. item.id .. ".png")
  end
  state.items = {}
  state.count = 0
  state.current_hash = nil
  os.remove(storeDir .. "/current.hash")
  saveIndexAndBump()
  notify()
  return true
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

local function startWatcher()
  local check = util.capture("command -v wl-paste wl-copy 2>/dev/null")
  if not check:find("wl-paste", 1, true) or not check:find("wl-copy", 1, true) then
    state.available = false
    state.last_error = "wl-clipboard (wl-paste / wl-copy) not found"
    util.log("warn", "clipboard: %s", state.last_error)
    return
  end

  state.available = true
  state.last_error = nil

  os.execute("chmod +x " .. util.shellQuote(WATCH_SCRIPT) .. " 2>/dev/null")

  local pidFile = storeDir .. "/watcher.pid"
  local oldPid = tonumber(readTrimmed(pidFile))
  if oldPid and oldPid > 1 then
    local cmdline = readTrimmed(string.format("/proc/%d/cmdline", oldPid))
    if cmdline and cmdline:find("clipboard_watch.sh", 1, true) then
      os.execute(string.format("kill %d 2>/dev/null", oldPid))
    end
  end

  local launch = string.format(
    "wl-paste --watch %s %s %d %d >/dev/null 2>&1 & echo $! > %s",
    util.shellQuote(WATCH_SCRIPT),
    util.shellQuote(storeDir),
    tonumber(cfgRef.max_items) or 100,
    tonumber(cfgRef.max_bytes) or (20 * 1024 * 1024),
    util.shellQuote(pidFile)
  )
  os.execute(launch)
end

function M.configure(cfg)
  cfgRef = util.merge(cfgRef, cfg)
  startWatcher()
  checkSeq(true)
end

function M.init(backend, cfg)
  backendRef = backend
  if type(cfg) == "table" then
    cfgRef = util.merge(cfgRef, cfg)
  end
  storeDir = resolveStoreDir()
  os.execute("mkdir -p " .. util.shellQuote(storeDir .. "/items") .. " " .. util.shellQuote(storeDir .. "/thumbs"))
  startWatcher()
  checkSeq(true)
  schedulePoll()
end

return M
