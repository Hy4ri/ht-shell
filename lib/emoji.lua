-- Emoji service: Unicode catalog + CLDR keywords, search/ranking, recents persistence,
-- and Wayland copy / type actions.
local util = require("lib.util")
local hypr = require("lib.hypr")

local M = {}

-- The Unicode catalog (~1 MB of Lua heap) is loaded lazily on first real
-- use (get/search/all/copy_last). Just starting the shell must not pay for it.
local CATEGORIES, ALL = {}, {}
local CAT_BY_ID, BY_CAT, BY_GLYPH = {}, {}, {}
local dataLoaded = false
local recentsLoaded = false

local function ensureData()
  if dataLoaded then return end
  dataLoaded = true
  local data = require("lib.emoji_data")
  CATEGORIES = data.categories or {}
  ALL = data.emojis or {}
  for i, cat in ipairs(CATEGORIES) do
    CAT_BY_ID[cat.id] = i
    BY_CAT[i] = {}
  end
  for i, item in ipairs(ALL) do
    item.idx = i
    item.name_lower = (item.n or ""):lower()
    item.kw_lower = (item.k or ""):lower()
    item.search = item.kw_lower ~= "" and (item.name_lower .. " " .. item.kw_lower) or item.name_lower
    BY_GLYPH[item.e] = item
    local bucket = BY_CAT[item.c]
    if bucket then bucket[#bucket + 1] = item end
  end
end

local cfg = {
  max_recents = 50,
  notify_on_copy = false,
}

local recents = {}
local recentRank = {}
local listeners = {}
local initialized = false

local function cacheDir()
  local base = os.getenv("XDG_CACHE_HOME")
  if not base or base == "" then
    base = (os.getenv("HOME") or "/tmp") .. "/.cache"
  end
  return base .. "/ht-shell"
end

local function recentsPath()
  return cacheDir() .. "/emoji-recents.tsv"
end

local function rebuildRank()
  recentRank = {}
  for i, item in ipairs(recents) do
    recentRank[item.e] = i
  end
end

local function loadRecents()
  if recentsLoaded then return end
  recentsLoaded = true
  ensureData()
  recents = {}
  local f = io.open(recentsPath(), "r")
  if not f then
    rebuildRank()
    return
  end
  local seen = {}
  for line in f:lines() do
    local g = line:gsub("^%s+", ""):gsub("%s+$", "")
    if g ~= "" and not seen[g] then
      local entry = BY_GLYPH[g]
      if entry then
        seen[g] = true
        recents[#recents + 1] = entry
        if #recents >= cfg.max_recents then break end
      end
    end
  end
  f:close()
  rebuildRank()
end

local function ensureRecents()
  if not recentsLoaded then loadRecents() end
end

local function saveRecents()
  os.execute("mkdir -p " .. util.shellQuote(cacheDir()))
  local path = recentsPath()
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  for _, item in ipairs(recents) do
    f:write(item.e, "\n")
  end
  f:close()
  os.rename(tmp, path)
  return true
end

local function notifyListeners()
  local st = M.get()
  for i = #listeners, 1, -1 do
    local fn = listeners[i]
    if fn then
      local ok, err = pcall(fn, st)
      if not ok then util.log("error", "emoji listener: %s", tostring(err)) end
    end
  end
end

function M.init(_backend, opts)
  if type(opts) == "table" then
    if type(opts.max_recents) == "number" and opts.max_recents > 0 then
      cfg.max_recents = math.floor(opts.max_recents)
    end
    if opts.notify_on_copy ~= nil then
      cfg.notify_on_copy = opts.notify_on_copy == true
    end
  end
  if not initialized then
    initialized = true
    -- Data and recents load lazily via ensureRecents() on first use.
  end
end

function M.configure(opts)
  M.init(nil, opts)
  while #recents > cfg.max_recents do table.remove(recents) end
  notifyListeners()
end

function M.get()
  ensureData()
  ensureRecents()
  return {
    total = #ALL,
    recents = recents,
    recent_count = #recents,
    last = recents[1],
  }
end

function M.subscribe(fn)
  listeners[#listeners + 1] = fn
  pcall(fn, M.get())
  return function()
    for i = #listeners, 1, -1 do
      if listeners[i] == fn then
        table.remove(listeners, i)
        return
      end
    end
  end
end

function M.categories()
  ensureData()
  return CATEGORIES
end

function M.all()
  ensureData()
  return ALL
end

function M.recents()
  ensureData()
  ensureRecents()
  return recents
end

function M.recordRecent(entry)
  if not entry or not entry.e then return end
  ensureData()
  ensureRecents()
  local canonical = BY_GLYPH[entry.e] or entry
  for i = #recents, 1, -1 do
    if recents[i].e == canonical.e then
      table.remove(recents, i)
    end
  end
  table.insert(recents, 1, canonical)
  while #recents > cfg.max_recents do
    recents[#recents] = nil
  end
  rebuildRank()
  saveRecents()
  notifyListeners()
end

function M.copy(entry)
  if not entry or not entry.e then return false end
  util.spawn("wl-copy -- " .. util.shellQuote(entry.e))
  M.recordRecent(entry)
  if cfg.notify_on_copy then
    hypr.notify("Copied " .. entry.e .. " " .. (entry.n or ""))
  end
  return true
end

function M.typeEmoji(entry)
  if not entry or not entry.e then return false end
  local q = util.shellQuote(entry.e)
  util.spawn("wl-copy -- " .. q .. "; sleep 0.08; wtype -- " .. q)
  M.recordRecent(entry)
  return true
end

function M.search(query, tabId)
  ensureData()
  ensureRecents()
  local q = (query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if q == "" then
    if tabId == "recent" then return recents end
    if not tabId or tabId == "all" then return ALL end
    local idx = CAT_BY_ID[tabId]
    return (idx and BY_CAT[idx]) or ALL
  end

  local terms = {}
  for w in q:gmatch("%S+") do
    terms[#terms + 1] = w
  end
  if #terms == 0 then return ALL end

  local scored = {}
  local maxBonus = cfg.max_recents + 10
  for _, item in ipairs(ALL) do
    local s = item.search
    local ok = true
    for i = 1, #terms do
      if not s:find(terms[i], 1, true) then
        ok = false
        break
      end
    end
    if ok then
      local nl = item.name_lower
      local score = 200
      if nl == q then
        score = 1000
      elseif nl:sub(1, #q) == q then
        score = 800
      else
        local pos = nl:find(q, 1, true)
        if pos then
          if pos == 1 or nl:sub(pos - 1, pos - 1):match("[%s%-_:]") then
            score = 600
          else
            score = 450
          end
        elseif item.kw_lower:find(q, 1, true) then
          score = 320
        end
      end
      local rank = recentRank[item.e]
      if rank then
        score = score + (maxBonus - rank)
      end
      scored[#scored + 1] = { item = item, score = score }
    end
  end

  table.sort(scored, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.item.idx < b.item.idx
  end)

  local out = {}
  for i = 1, #scored do
    out[i] = scored[i].item
  end
  return out
end

return M
