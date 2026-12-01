-- Desktop Notification Daemon (org.freedesktop.Notifications 1.2)
-- Pure Lua 5.5 D-Bus service running directly on hyprtoolkit's event loop via backend:add_fd().
--
-- API:
--   notifications.init(backend, opts)
--   notifications.push({ summary, body }) -> id (local plain-text alert)
--   notifications.subscribe(fn)   -> unsub()
--   notifications.get()           -> state table
--   notifications.setPanelOpen(open)
--   notifications.setDnd(enabled) / toggleDnd()
--   notifications.dismissToast(id, reason)
--   notifications.dismissAllToasts()
--   notifications.dismiss(id)
--   notifications.clearAll()
--   notifications.invokeAction(id, actionKey)
--   notifications.markAllRead()
--   notifications.formatAge(ts)
--   notifications.truncate(str, maxLen)
local DBus = require("lib.dbus")
local util = require("lib.util")

local M = {}

local NOTIF_BUS   = "org.freedesktop.Notifications"
local NOTIF_PATH  = "/org/freedesktop/Notifications"
local NOTIF_IFACE = "org.freedesktop.Notifications"

local INTROSPECT_XML = [[<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <interface name="org.freedesktop.Notifications">
    <method name="GetCapabilities">
      <arg name="capabilities" type="as" direction="out"/>
    </method>
    <method name="Notify">
      <arg name="app_name" type="s" direction="in"/>
      <arg name="replaces_id" type="u" direction="in"/>
      <arg name="app_icon" type="s" direction="in"/>
      <arg name="summary" type="s" direction="in"/>
      <arg name="body" type="s" direction="in"/>
      <arg name="actions" type="as" direction="in"/>
      <arg name="hints" type="a{sv}" direction="in"/>
      <arg name="expire_timeout" type="i" direction="in"/>
      <arg name="id" type="u" direction="out"/>
    </method>
    <method name="CloseNotification">
      <arg name="id" type="u" direction="in"/>
    </method>
    <method name="GetServerInformation">
      <arg name="name" type="s" direction="out"/>
      <arg name="vendor" type="s" direction="out"/>
      <arg name="version" type="s" direction="out"/>
      <arg name="spec_version" type="s" direction="out"/>
    </method>
    <signal name="NotificationClosed">
      <arg name="id" type="u"/>
      <arg name="reason" type="u"/>
    </signal>
    <signal name="ActionInvoked">
      <arg name="id" type="u"/>
      <arg name="action_key" type="s"/>
    </signal>
  </interface>
  <interface name="org.freedesktop.DBus.Introspectable">
    <method name="Introspect">
      <arg name="xml" type="s" direction="out"/>
    </method>
  </interface>
  <interface name="org.freedesktop.DBus.Peer">
    <method name="Ping"/>
  </interface>
</node>
]]

local CAPABILITIES = {
  "body",
  "body-markup",
  "actions",
  "icon-static",
  "persistence",
}

local REASON_EXPIRED   = 1
local REASON_DISMISSED = 2
local REASON_CLOSED    = 3

local DEFAULT_OPTS = {
  max_items = 100,
  default_timeout_ms = 5000,
  critical_timeout_ms = 0, -- 0 = stay until dismissed
  max_toasts = 4,
  dnd_allow_critical = false,
}

local backendRef = nil
local bus = nil
local sysIcons = nil
local initialized = false
local opts = util.merge(DEFAULT_OPTS)

local nextId = 1
local items = {}         -- newest first (persistent history)
local activeToasts = {}  -- newest first (currently visible floating toasts)
local toastTimers = {}   -- id -> timer handle
local closedEmitted = {} -- id -> true once NotificationClosed was sent
local subscribers = {}

local state = {
  available = false,
  bus_owned = false,
  last_error = nil,
  dnd = false,
  panel_open = false,
  unread = 0,
  count = 0,
  items = items,
  active_toasts = activeToasts,
}

-- ---------------------------------------------------------------------------
-- Text & Markup Helpers
-- ---------------------------------------------------------------------------
local ENTITIES = {
  amp = "&",
  lt = "<",
  gt = ">",
  quot = '"',
  apos = "'",
}

local function stripMarkup(s)
  if type(s) ~= "string" or s == "" then return "" end
  local out = s:gsub("<[^>]->", "")
  out = out:gsub("&(%a+);", function(k) return ENTITIES[k] or ("&" .. k .. ";") end)
  out = out:gsub("&#(%d+);", function(n)
    local code = tonumber(n)
    if code and code >= 32 and code < 127 then return string.char(code) end
    return ""
  end)
  out = out:gsub("\r\n", "\n"):gsub("\r", "\n")
  out = out:gsub("^%s+", ""):gsub("%s+$", "")
  return out
end

local function singleLine(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("[%c]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.truncate(s, maxLen)
  s = tostring(s or "")
  if #s <= maxLen then return s end
  if maxLen <= 3 then return s:sub(1, maxLen) end
  return s:sub(1, maxLen - 3) .. "..."
end

function M.formatAge(ts)
  if not ts then return "" end
  local diff = math.max(0, os.time() - ts)
  if diff < 10 then return "now" end
  if diff < 60 then return string.format("%ds", diff) end
  if diff < 3600 then return string.format("%dm", math.floor(diff / 60)) end
  if diff < 86400 then return string.format("%dh", math.floor(diff / 3600)) end
  return string.format("%dd", math.floor(diff / 86400))
end

-- ---------------------------------------------------------------------------
-- Icon Resolution
-- ---------------------------------------------------------------------------
local function fileExists(p)
  if type(p) ~= "string" or p == "" then return false end
  local f = io.open(p, "rb")
  if f then f:close(); return true end
  return false
end

local function normalizePath(p)
  if type(p) ~= "string" or p == "" then return nil end
  if p:sub(1, 7) == "file://" then
    p = p:sub(8):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
  end
  if fileExists(p) then return p end
  return nil
end

local function resolveIcon(appIcon, hints)
  local hintPath = hints and (hints["image-path"] or hints["image_path"])
  local p = normalizePath(hintPath)
  if p then return nil, p end

  if type(appIcon) == "string" and appIcon ~= "" then
    p = normalizePath(appIcon)
    if p then return nil, p end
    if sysIcons then
      local ok, desc = pcall(function() return sysIcons:lookup_icon(appIcon) end)
      if ok and desc and desc:exists() then
        return desc, nil
      end
    end
  end

  local desktopEntry = hints and hints["desktop-entry"]
  if type(desktopEntry) == "string" and desktopEntry ~= "" and sysIcons then
    local ok, desc = pcall(function() return sysIcons:lookup_icon(desktopEntry) end)
    if ok and desc and desc:exists() then
      return desc, nil
    end
  end
  return nil, nil
end

-- ---------------------------------------------------------------------------
-- State & Subscribers
-- ---------------------------------------------------------------------------
local function syncCounts()
  state.count = #items
  state.items = items
  state.active_toasts = activeToasts
end

local function emit()
  syncCounts()
  for fn in pairs(subscribers) do
    local ok, err = pcall(fn, state)
    if not ok then util.log("error", "notifications subscriber: %s", tostring(err)) end
  end
end

local function cancelTimer(id)
  local t = toastTimers[id]
  if t then
    toastTimers[id] = nil
    pcall(function() t:cancel() end)
  end
end

local function emitClosedSignal(item, reason)
  if not bus or not item or item.internal then return end
  local id = item.id
  if closedEmitted[id] then return end
  closedEmitted[id] = true
  bus:emitSignal(NOTIF_PATH, NOTIF_IFACE, "NotificationClosed", "uu", { id, reason or REASON_DISMISSED })
end

local function findIndex(list, id)
  for i = 1, #list do
    if list[i].id == id then return i end
  end
  return nil
end

local function removeToastInternal(id, reason, sendSignal)
  cancelTimer(id)
  local idx = findIndex(activeToasts, id)
  local item = idx and table.remove(activeToasts, idx)
  if sendSignal then
    local historyIndex = not item and findIndex(items, id)
    emitClosedSignal(item or (historyIndex and items[historyIndex]), reason)
  end
  return idx ~= nil
end

local function scheduleToastExpiry(item)
  cancelTimer(item.id)
  if not backendRef then return end
  local timeoutMs = item.timeout_ms
  if not timeoutMs or timeoutMs <= 0 then return end
  local id = item.id
  toastTimers[id] = backendRef:add_timer(timeoutMs, function()
    toastTimers[id] = nil
    local removed = removeToastInternal(id, REASON_EXPIRED, true)
    if removed then
      if item.transient then
        local hidx = findIndex(items, id)
        if hidx then table.remove(items, hidx) end
      end
      emit()
    end
  end)
end

local function parseActions(rawActions)
  local out = {}
  if type(rawActions) ~= "table" then return out end
  local i = 1
  while i + 1 <= #rawActions do
    local key = tostring(rawActions[i] or "")
    local label = tostring(rawActions[i + 1] or "")
    if key ~= "" then
      out[#out + 1] = { key = key, label = label ~= "" and label or key }
    end
    i = i + 2
  end
  return out
end

local function computeTimeoutMs(rawTimeout, urgency)
  if type(rawTimeout) == "number" then
    if rawTimeout == 0 then return 0 end
    if rawTimeout > 0 then
      return math.min(rawTimeout, 60000)
    end
  end
  if urgency == 2 then
    return opts.critical_timeout_ms or 0
  end
  return opts.default_timeout_ms or 5000
end

local function handleNotify(body, internal)
  local appName = tostring(body[1] or "")
  local replacesId = tonumber(body[2]) or 0
  local appIcon = tostring(body[3] or "")
  local title, text = tostring(body[4] or ""), tostring(body[5] or "")
  local summary = singleLine(internal and title or stripMarkup(title))
  local bodyText = internal and text or stripMarkup(text)
  local actions = parseActions(body[6])
  local hints = type(body[7]) == "table" and body[7] or {}
  local rawTimeout = tonumber(body[8]) or -1

  local urgency = tonumber(hints.urgency)
  if urgency ~= 0 and urgency ~= 2 then urgency = 1 end
  local transient = hints.transient == true
  local resident = hints.resident == true
  local category = type(hints.category) == "string" and hints.category or ""

  if appName == "" then appName = "Notification" end
  local bodyOnly = summary == "" and bodyText ~= ""
  if summary == "" then
    summary = bodyOnly and util.truncate(singleLine(bodyText), 80) or appName
  end

  local id
  local existingIdx = (replacesId > 0) and findIndex(items, replacesId) or nil
  local existingToastIdx = (replacesId > 0) and findIndex(activeToasts, replacesId) or nil
  if replacesId > 0 and (existingIdx or existingToastIdx) then
    id = replacesId
    if existingIdx then table.remove(items, existingIdx) end
    if existingToastIdx then table.remove(activeToasts, existingToastIdx) end
    cancelTimer(id)
  else
    id = nextId
    nextId = nextId + 1
  end
  closedEmitted[id] = nil

  local iconDesc, iconPath = resolveIcon(appIcon, hints)
  local bodyOneLine = singleLine(bodyText)
  local timeoutMs = computeTimeoutMs(rawTimeout, urgency)

  local defaultAction = nil
  local namedActions = {}
  for _, act in ipairs(actions) do
    if act.key == "default" then
      defaultAction = act
    else
      namedActions[#namedActions + 1] = act
    end
  end

  local item = {
    id = id,
    internal = internal == true,
    app_name = appName,
    app_icon = appIcon,
    icon_desc = iconDesc,
    icon_path = iconPath,
    summary = summary,
    body = bodyText,
    body_only = bodyOnly,
    body_preview = bodyOneLine,
    actions = actions,
    default_action = defaultAction,
    named_actions = namedActions,
    urgency = urgency, -- 0=low, 1=normal, 2=critical
    transient = transient,
    resident = resident,
    category = category,
    timeout_ms = timeoutMs,
    timestamp = os.time(),
    unread = not state.panel_open,
    search = (appName .. " " .. summary .. " " .. bodyOneLine .. " " .. category):lower(),
  }

  -- Store in history (unless transient; transient still appears as toast)
  if not transient then
    table.insert(items, 1, item)
    local maxItems = opts.max_items or 100
    while #items > maxItems do
      local dropped = table.remove(items)
      if dropped then
        cancelTimer(dropped.id)
      end
    end
    if not state.panel_open then
      state.unread = state.unread + 1
    end
  end

  -- Show floating toast unless DND suppresses it or panel is already open
  local allowToast = (not state.panel_open) and (not state.dnd or (opts.dnd_allow_critical and urgency == 2))
  if allowToast then
    table.insert(activeToasts, 1, item)
    local maxToasts = opts.max_toasts or 4
    while #activeToasts > maxToasts do
      local oldest = table.remove(activeToasts)
      if oldest then
        cancelTimer(oldest.id)
      end
    end
    scheduleToastExpiry(item)
  end

  emit()
  return id
end

local function handleCloseNotification(id)
  id = tonumber(id) or 0
  if id <= 0 then return end
  local changed = removeToastInternal(id, REASON_CLOSED, true)
  local hidx = findIndex(items, id)
  if hidx then
    local removed = table.remove(items, hidx)
    if removed and removed.unread and state.unread > 0 then
      state.unread = state.unread - 1
    end
    changed = true
  end
  if changed then emit() end
end

local function handleMessage(msg)
  if msg.type ~= DBus.MSG_METHOD_CALL then return end
  local iface, member, path = msg.interface, msg.member, msg.path

  if iface == "org.freedesktop.DBus.Peer" and member == "Ping" then
    bus:reply(msg)
    return
  end

  if path == NOTIF_PATH or path == "" then
    if iface == "org.freedesktop.DBus.Introspectable" and member == "Introspect" then
      bus:reply(msg, "s", { INTROSPECT_XML })
      return
    end
    if iface == NOTIF_IFACE or iface == "" then
      if member == "GetCapabilities" then
        bus:reply(msg, "as", { CAPABILITIES })
        return
      elseif member == "GetServerInformation" then
        bus:reply(msg, "ssss", { "ht-shell", "ht-shell", "1.0", "1.2" })
        return
      elseif member == "Notify" then
        local id = handleNotify(msg.body)
        bus:reply(msg, "u", { id })
        return
      elseif member == "CloseNotification" then
        handleCloseNotification(msg.body[1])
        bus:reply(msg)
        return
      end
    end
  end

  bus:replyError(msg, "org.freedesktop.DBus.Error.UnknownMethod", "Unknown " .. tostring(iface) .. "." .. tostring(member))
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------
function M.push(note)
  return handleNotify({ "ht-shell", 0, "", note.summary, note.body }, true)
end

function M.configure(userOpts)
  opts = util.merge(DEFAULT_OPTS, userOpts)
  while #items > opts.max_items do table.remove(items) end
  while #activeToasts > opts.max_toasts do
    removeToastInternal(activeToasts[#activeToasts].id)
  end
  emit()
end

function M.init(backend, userOpts)
  if initialized then return state.available end
  initialized = true
  backendRef = backend
  if type(userOpts) == "table" then
    opts = util.merge(DEFAULT_OPTS, userOpts)
  end

  pcall(function() sysIcons = backend:system_icons() end)

  local conn, err = DBus.connect()
  if not conn then
    state.available = false
    state.last_error = "D-Bus connect failed: " .. tostring(err)
    util.log("error", "notifications: %s", state.last_error)
    return false
  end
  bus = conn

  local res = bus:callSync(
    "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
    "RequestName", "su", { NOTIF_BUS, 4 }, 1000
  )
  local code = (res and res.type == DBus.MSG_METHOD_RETURN and res.body[1]) or 0
  state.bus_owned = (code == 1 or code == 4)
  state.available = state.bus_owned

  if not state.bus_owned then
    state.last_error = "Another notification daemon owns org.freedesktop.Notifications"
    util.log("warn", "notifications: %s (code=%s)", state.last_error, tostring(code))
  else
    state.last_error = nil
  end

  bus:attach(backend, handleMessage)
  return state.available
end

function M.subscribe(fn)
  subscribers[fn] = true
  syncCounts()
  fn(state)
  return function() subscribers[fn] = nil end
end

function M.get()
  syncCounts()
  return state
end

function M.setPanelOpen(open)
  state.panel_open = open and true or false
  if state.panel_open then
    -- Dismiss active floating toasts when user opens the full panel, and mark read.
    for i = #activeToasts, 1, -1 do
      cancelTimer(activeToasts[i].id)
      activeToasts[i] = nil
    end
    for _, it in ipairs(items) do it.unread = false end
    state.unread = 0
  end
  emit()
end

function M.markAllRead()
  local changed = state.unread > 0
  for _, it in ipairs(items) do
    if it.unread then
      it.unread = false
      changed = true
    end
  end
  state.unread = 0
  if changed then emit() end
end

function M.setDnd(enabled)
  local v = enabled and true or false
  if state.dnd == v then return end
  state.dnd = v
  if v then
    -- Clear visible floating toasts when entering DND
    for i = #activeToasts, 1, -1 do
      cancelTimer(activeToasts[i].id)
      activeToasts[i] = nil
    end
  end
  emit()
end

function M.toggleDnd()
  M.setDnd(not state.dnd)
  return state.dnd
end

function M.dismissToast(id, reason)
  local removed = removeToastInternal(id, reason or REASON_DISMISSED, true)
  if removed then
    local hidx = findIndex(items, id)
    if hidx and items[hidx].transient then
      table.remove(items, hidx)
    end
    emit()
  end
  return removed
end

function M.dismissAllToasts()
  if #activeToasts == 0 then return false end
  for i = #activeToasts, 1, -1 do
    local it = activeToasts[i]
    cancelTimer(it.id)
    emitClosedSignal(it, REASON_DISMISSED)
    activeToasts[i] = nil
  end
  emit()
  return true
end

function M.dismiss(id)
  local changed = removeToastInternal(id, REASON_DISMISSED, true)
  local hidx = findIndex(items, id)
  if hidx then
    local removed = table.remove(items, hidx)
    if removed and removed.unread and state.unread > 0 then
      state.unread = state.unread - 1
    end
    changed = true
  end
  if changed then emit() end
  return changed
end

function M.clearAll()
  if #items == 0 and #activeToasts == 0 then return false end
  for i = #activeToasts, 1, -1 do
    local it = activeToasts[i]
    cancelTimer(it.id)
    emitClosedSignal(it, REASON_DISMISSED)
    activeToasts[i] = nil
  end
  for i = #items, 1, -1 do
    local it = items[i]
    cancelTimer(it.id)
    emitClosedSignal(it, REASON_DISMISSED)
    items[i] = nil
  end
  state.unread = 0
  emit()
  return true
end

function M.invokeAction(id, actionKey)
  if not bus or not id or not actionKey then return false end
  bus:emitSignal(NOTIF_PATH, NOTIF_IFACE, "ActionInvoked", "us", { id, tostring(actionKey) })
  local idx = findIndex(activeToasts, id)
  local hidx = findIndex(items, id)
  local item = (idx and activeToasts[idx]) or (hidx and items[hidx])
  if item and not item.resident then
    removeToastInternal(id, REASON_DISMISSED, true)
    emit()
  end
  return true
end

return M
