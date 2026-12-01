-- System Tray (StatusNotifierWatcher + StatusNotifierItem + com.canonical.dbusmenu)
-- Pure Lua 5.5 service running directly on hyprtoolkit's event loop via backend:add_fd().
--
-- API matches lib/hypr.lua:
--   tray.init(backend)
--   tray.subscribe(fn)   -> unsub()
--   tray.getItems()      -> sorted list of item tables
--   tray.refresh()
--   tray.activate(item) / secondaryActivate(item) / contextMenu(item)
--   tray.getMenu(item, parentId) -> list of menu entries
--   tray.clickMenuItem(item, id)
local DBus = require("lib.dbus")
local unixsock = require("unixsock")
local util = require("lib.util")

local M = {}

local WATCHER_BUS   = "org.kde.StatusNotifierWatcher"
local WATCHER_PATH  = "/StatusNotifierWatcher"
local WATCHER_IFACE = "org.kde.StatusNotifierWatcher"
local ITEM_IFACE    = "org.kde.StatusNotifierItem"
local MENU_IFACE    = "com.canonical.dbusmenu"

local WATCHER_XML = [[<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
<node>
  <interface name="org.kde.StatusNotifierWatcher">
    <method name="RegisterStatusNotifierItem">
      <arg name="service" type="s" direction="in"/>
    </method>
    <method name="RegisterStatusNotifierHost">
      <arg name="service" type="s" direction="in"/>
    </method>
    <signal name="StatusNotifierItemRegistered">
      <arg name="service" type="s"/>
    </signal>
    <signal name="StatusNotifierItemUnregistered">
      <arg name="service" type="s"/>
    </signal>
    <signal name="StatusNotifierHostRegistered"/>
    <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
    <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
    <property name="ProtocolVersion" type="i" access="read"/>
  </interface>
  <interface name="org.freedesktop.DBus.Properties">
    <method name="Get">
      <arg name="interface" type="s" direction="in"/>
      <arg name="property" type="s" direction="in"/>
      <arg name="value" type="v" direction="out"/>
    </method>
    <method name="GetAll">
      <arg name="interface" type="s" direction="in"/>
      <arg name="props" type="a{sv}" direction="out"/>
    </method>
  </interface>
  <interface name="org.freedesktop.DBus.Introspectable">
    <method name="Introspect">
      <arg name="xml" type="s" direction="out"/>
    </method>
  </interface>
</node>
]]

-- ---------------------------------------------------------------------------
-- Pure Lua 5.5 uncompressed PNG encoder (for SNI ARGB32 IconPixmap)
-- ---------------------------------------------------------------------------
local CRC_TABLE = {}
for n = 0, 255 do
  local c = n
  for _ = 1, 8 do
    if (c & 1) ~= 0 then c = 0xedb88320 ~ (c >> 1) else c = c >> 1 end
  end
  CRC_TABLE[n] = c
end

local function crc32(data)
  local c = 0xffffffff
  for i = 1, #data do
    c = CRC_TABLE[(c ~ data:byte(i)) & 0xff] ~ (c >> 8)
  end
  return (c ~ 0xffffffff) & 0xffffffff
end

local function adler32(data)
  local a, b = 1, 0
  for i = 1, #data do
    a = (a + data:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return ((b << 16) | a) & 0xffffffff
end

local function pngChunk(ctype, payload)
  return string.pack(">I4", #payload) .. ctype .. payload .. string.pack(">I4", crc32(ctype .. payload))
end

local function encodeArgb32Png(w, h, argb)
  if not w or not h or w <= 0 or h <= 0 or type(argb) ~= "string" then return nil end
  local need = w * h * 4
  if #argb < need then return nil end

  local rows = {}
  local stride = w * 4
  for y = 0, h - 1 do
    local base = y * stride
    local row = { "\0" }
    for x = 1, stride, 4 do
      local a, r, g, b = argb:byte(base + x, base + x + 3)
      row[#row + 1] = string.char(r, g, b, a)
    end
    rows[#rows + 1] = table.concat(row)
  end
  local raw = table.concat(rows)

  -- Zlib stream with stored (uncompressed) DEFLATE blocks
  local zparts = { "\x78\x01" }
  local pos, total = 1, #raw
  while pos <= total do
    local n = math.min(65535, total - pos + 1)
    local last = (pos + n - 1 >= total) and 1 or 0
    zparts[#zparts + 1] = string.pack("<B I2 I2", last, n, (~n) & 0xffff)
    zparts[#zparts + 1] = raw:sub(pos, pos + n - 1)
    pos = pos + n
  end
  zparts[#zparts + 1] = string.pack(">I4", adler32(raw))

  local ihdr = string.pack(">I4I4BBBBB", w, h, 8, 6, 0, 0, 0)
  return "\137PNG\r\n\26\n"
    .. pngChunk("IHDR", ihdr)
    .. pngChunk("IDAT", table.concat(zparts))
    .. pngChunk("IEND", "")
end

-- ---------------------------------------------------------------------------
-- State & Icon Resolution (native hyprtoolkit system_icons + path + pixmap)
-- ---------------------------------------------------------------------------
local bus = nil
local sysIcons = nil
local isWatcher = false
local items = {}       -- key "service|path" -> item table
local ordered = {}     -- cached sorted list
local subscribers = {}
local initialized = false

local function fileExists(p)
  if not p or p == "" then return false end
  local f = io.open(p, "rb")
  if f then f:close(); return true end
  return false
end

local function resolveIconName(name, themePath)
  if not name or name == "" then return nil, nil end
  if name:find("/", 1, true) and fileExists(name) then
    return nil, name
  end
  if themePath and themePath ~= "" then
    for _, ext in ipairs({ ".png", ".svg" }) do
      local p = themePath .. "/" .. name .. ext
      if fileExists(p) then return nil, p end
    end
  end
  if sysIcons then
    local ok, desc = pcall(function() return sysIcons:lookup_icon(name) end)
    if ok and desc and desc:exists() then
      return desc, nil
    end
  end
  return nil, nil
end

local function resolvePixmap(pixmaps)
  if type(pixmaps) ~= "table" or #pixmaps == 0 then return nil end
  local best = nil
  for _, p in ipairs(pixmaps) do
    local w, h, data = p[1], p[2], p[3]
    if type(w) == "number" and type(h) == "number" and w > 0 and h > 0 and type(data) == "string" and #data >= w * h * 4 then
      if not best then
        best = p
      else
        local bw = best[1]
        if bw >= 24 and w >= 24 then
          if w < bw then best = p end
        elseif w >= 24 then
          best = p
        elseif bw < 24 and w > bw then
          best = p
        end
      end
    end
  end
  if not best then return nil end
  return encodeArgb32Png(best[1], best[2], best[3])
end

local function rebuildOrdered()
  local list = {}
  for _, it in pairs(items) do
    list[#list + 1] = it
  end
  table.sort(list, function(a, b)
    local ta, tb = (a.title or ""):lower(), (b.title or ""):lower()
    if ta ~= tb then return ta < tb end
    local ia, ib = (a.id or ""):lower(), (b.id or ""):lower()
    if ia ~= ib then return ia < ib end
    return (a.service or "") < (b.service or "")
  end)
  ordered = list
end

local function notify()
  rebuildOrdered()
  for fn in pairs(subscribers) do
    local ok, err = pcall(fn, ordered)
    if not ok then util.log("error", "tray subscriber: %s", tostring(err)) end
  end
end

local function applyProps(it, props)
  if type(props) ~= "table" then return end
  it.id = tostring(props.Id or it.id or "")
  it.status = tostring(props.Status or "Active")
  it.menu = tostring(props.Menu or "")
  it.is_menu = props.ItemIsMenu == true

  local ttTitle, ttDesc = "", ""
  if type(props.ToolTip) == "table" then
    ttTitle = tostring(props.ToolTip[3] or ""):gsub("^%s+", ""):gsub("%s+$", "")
    ttDesc = tostring(props.ToolTip[4] or ""):gsub("^%s+", ""):gsub("%s+$", "")
  end

  local title = tostring(props.Title or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if title == "" then
    title = (ttTitle ~= "" and ttTitle) or (it.id ~= "" and it.id) or it.service
  end
  it.title = title
  if ttDesc ~= "" and ttDesc ~= title then
    it.tooltip = ttDesc
  elseif ttTitle ~= "" and ttTitle ~= title then
    it.tooltip = ttTitle
  else
    it.tooltip = ""
  end

  local themePath = tostring(props.IconThemePath or "")
  local desc, path, pngData = nil, nil, nil
  if it.status == "NeedsAttention" then
    desc, path = resolveIconName(props.AttentionIconName, themePath)
    if not desc and not path then
      pngData = resolvePixmap(props.AttentionIconPixmap)
    end
  end
  if not desc and not path and not pngData then
    desc, path = resolveIconName(props.IconName, themePath)
  end
  if not desc and not path and not pngData then
    pngData = resolvePixmap(props.IconPixmap)
  end

  it.iconDesc = desc
  it.iconPath = path
  it.iconData = pngData
  it.rev = (it.rev or 0) + 1
end

local function refreshItem(key)
  local it = items[key]
  if not it or not bus then return end
  bus:call(it.service, it.path, "org.freedesktop.DBus.Properties", "GetAll", "s", { ITEM_IFACE }, function(msg)
    if not items[key] then return end
    if msg and msg.type == DBus.MSG_METHOD_RETURN and type(msg.body[1]) == "table" then
      applyProps(items[key], msg.body[1])
      notify()
    end
  end)
end

local function registerItem(service, path)
  if not service or service == "" or not path or path == "" then return end
  local key = service .. "|" .. path
  local isNew = (items[key] == nil)
  if isNew then
    items[key] = {
      key = key,
      service = service,
      owner = service:sub(1, 1) == ":" and service or "",
      path = path,
      id = "",
      title = service,
      tooltip = "",
      status = "Active",
      menu = "",
      is_menu = false,
      iconDesc = nil,
      iconPath = nil,
      iconData = nil,
      rev = 0,
    }
    if service:sub(1, 1) ~= ":" then
      bus:call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
        "GetNameOwner", "s", { service }, function(msg)
          if items[key] and msg and msg.type == DBus.MSG_METHOD_RETURN and msg.body[1] then
            items[key].owner = msg.body[1]
          end
        end)
    end
    if isWatcher then
      bus:emitSignal(WATCHER_PATH, WATCHER_IFACE, "StatusNotifierItemRegistered", "s", { service .. path })
    end
  end
  refreshItem(key)
  notify()
end

local function unregisterOwner(nameOrOwner)
  if not nameOrOwner or nameOrOwner == "" then return end
  local removed = {}
  for k, it in pairs(items) do
    if it.owner == nameOrOwner or it.service == nameOrOwner then
      removed[#removed + 1] = it
      items[k] = nil
    end
  end
  if #removed > 0 then
    if isWatcher then
      for _, it in ipairs(removed) do
        bus:emitSignal(WATCHER_PATH, WATCHER_IFACE, "StatusNotifierItemUnregistered", "s", { it.service .. it.path })
      end
    end
    notify()
  end
end

local function parseWatcherEntry(entry)
  local slash = entry:find("/", 1, true)
  if slash then
    return entry:sub(1, slash - 1), entry:sub(slash)
  end
  return entry, "/StatusNotifierItem"
end

local function syncFromExternalWatcher()
  if not bus or isWatcher then return end
  bus:call(WATCHER_BUS, WATCHER_PATH, "org.freedesktop.DBus.Properties",
    "Get", "ss", { WATCHER_IFACE, "RegisteredStatusNotifierItems" }, function(msg)
      if msg and msg.type == DBus.MSG_METHOD_RETURN and type(msg.body[1]) == "table" then
        for _, entry in ipairs(msg.body[1]) do
          local svc, ipath = parseWatcherEntry(tostring(entry))
          registerItem(svc, ipath)
        end
      end
    end)
end

local function handleMessage(msg)
  if msg.type == DBus.MSG_SIGNAL then
    local iface, member = msg.interface, msg.member
    if iface == "org.freedesktop.DBus" and member == "NameOwnerChanged" then
      local name, oldOwner, newOwner = msg.body[1], msg.body[2], msg.body[3]
      if oldOwner and oldOwner ~= "" and (not newOwner or newOwner == "") then
        unregisterOwner(name)
        unregisterOwner(oldOwner)
      end
    elseif iface == ITEM_IFACE then
      if member == "NewTitle" or member == "NewIcon" or member == "NewAttentionIcon"
        or member == "NewOverlayIcon" or member == "NewToolTip" or member == "NewStatus" then
        local sender, path = msg.sender, msg.path
        for k, it in pairs(items) do
          if (it.owner == sender or it.service == sender) and (path == "" or it.path == path) then
            refreshItem(k)
          end
        end
      end
    elseif not isWatcher and iface == WATCHER_IFACE then
      if member == "StatusNotifierItemRegistered" and msg.body[1] then
        local svc, ipath = parseWatcherEntry(tostring(msg.body[1]))
        registerItem(svc, ipath)
      elseif member == "StatusNotifierItemUnregistered" and msg.body[1] then
        local svc = parseWatcherEntry(tostring(msg.body[1]))
        unregisterOwner(svc)
      end
    end
    return
  end

  if msg.type == DBus.MSG_METHOD_CALL then
    local iface, member, path = msg.interface, msg.member, msg.path
    if iface == "org.freedesktop.DBus.Peer" and member == "Ping" then
      bus:reply(msg)
      return
    end

    if path == WATCHER_PATH and isWatcher then
      if iface == "org.freedesktop.DBus.Introspectable" and member == "Introspect" then
        bus:reply(msg, "s", { WATCHER_XML })
        return
      end
      if iface == WATCHER_IFACE then
        if member == "RegisterStatusNotifierItem" and msg.body[1] then
          local arg = tostring(msg.body[1])
          local svc, ipath
          if arg:sub(1, 1) == "/" then
            svc, ipath = msg.sender, arg
          else
            svc, ipath = arg, "/StatusNotifierItem"
          end
          bus:reply(msg)
          registerItem(svc, ipath)
          return
        elseif member == "RegisterStatusNotifierHost" and msg.body[1] then
          bus:reply(msg)
          bus:emitSignal(WATCHER_PATH, WATCHER_IFACE, "StatusNotifierHostRegistered")
          return
        end
      elseif iface == "org.freedesktop.DBus.Properties" then
        local function listEntries()
          local vals = {}
          for _, it in pairs(items) do
            vals[#vals + 1] = it.service .. it.path
          end
          return vals
        end
        if member == "Get" and msg.body[2] then
          local prop = msg.body[2]
          if prop == "RegisteredStatusNotifierItems" then
            bus:reply(msg, "v", { DBus.variant("as", listEntries()) })
            return
          elseif prop == "IsStatusNotifierHostRegistered" then
            bus:reply(msg, "v", { DBus.variant("b", true) })
            return
          elseif prop == "ProtocolVersion" then
            bus:reply(msg, "v", { DBus.variant("i", 0) })
            return
          end
        elseif member == "GetAll" then
          bus:reply(msg, "a{sv}", { {
            RegisteredStatusNotifierItems = DBus.variant("as", listEntries()),
            IsStatusNotifierHostRegistered = DBus.variant("b", true),
            ProtocolVersion = DBus.variant("i", 0),
          } })
          return
        end
      end
    end

    bus:replyError(msg, "org.freedesktop.DBus.Error.UnknownMethod", "Unknown " .. iface .. "." .. member)
  end
end

function M.init(backend)
  if initialized then return true end
  initialized = true

  pcall(function() sysIcons = backend:system_icons() end)

  local conn, err = DBus.connect()
  if not conn then
    util.log("error", "tray: D-Bus connect failed: %s", tostring(err))
    return false
  end
  bus = conn

  local hostName = "org.kde.StatusNotifierHost-" .. tostring(unixsock.getpid())
  bus:callSync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
    "RequestName", "su", { hostName, 4 }, 1000)

  local wres = bus:callSync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
    "RequestName", "su", { WATCHER_BUS, 4 }, 1000)
  local code = (wres and wres.type == DBus.MSG_METHOD_RETURN and wres.body[1]) or 0
  isWatcher = (code == 1 or code == 4)

  bus:call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s", {
    "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged'",
  })
  bus:call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s", {
    "type='signal',interface='" .. ITEM_IFACE .. "'",
  })

  if not isWatcher then
    bus:call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s", {
      "type='signal',interface='" .. WATCHER_IFACE .. "'",
    })
    bus:call(WATCHER_BUS, WATCHER_PATH, WATCHER_IFACE, "RegisterStatusNotifierHost", "s", { hostName })
    syncFromExternalWatcher()
  else
    bus:emitSignal(WATCHER_PATH, WATCHER_IFACE, "StatusNotifierHostRegistered")
  end

  bus:attach(backend, handleMessage)
  return true
end

function M.subscribe(fn)
  subscribers[fn] = true
  fn(ordered)
  return function() subscribers[fn] = nil end
end

function M.getItems()
  return ordered
end

function M.refresh()
  if not bus then return end
  if not isWatcher then syncFromExternalWatcher() end
  for k in pairs(items) do refreshItem(k) end
end

function M.activate(item)
  if not bus or not item then return end
  bus:call(item.service, item.path, ITEM_IFACE, "Activate", "ii", { 0, 0 })
end

function M.secondaryActivate(item)
  if not bus or not item then return end
  bus:call(item.service, item.path, ITEM_IFACE, "SecondaryActivate", "ii", { 0, 0 })
end

function M.contextMenu(item)
  if not bus or not item then return end
  bus:call(item.service, item.path, ITEM_IFACE, "ContextMenu", "ii", { 0, 0 })
end

local function parseMenuNode(node)
  if type(node) ~= "table" or #node < 3 then return nil end
  local mid, props, children = node[1], node[2], node[3]
  if type(props) ~= "table" then props = {} end
  if props.visible == false then return nil end

  local label = tostring(props.label or "")
  -- Strip GTK/Qt mnemonic underscores while preserving literal "__"
  label = label:gsub("__", "\1"):gsub("_", ""):gsub("\1", "_")

  local sub = {}
  if type(children) == "table" then
    for _, ch in ipairs(children) do
      local cnode = parseMenuNode(ch)
      if cnode then sub[#sub + 1] = cnode end
    end
  end

  return {
    id = tonumber(mid) or 0,
    label = label,
    type = tostring(props.type or "standard"),
    enabled = (props.enabled ~= false),
    toggle_type = tostring(props["toggle-type"] or ""),
    toggle_state = tonumber(props["toggle-state"]) or -1,
    has_submenu = (props["children-display"] == "submenu") or (#sub > 0),
    children = sub,
  }
end

function M.getMenu(item, parentId)
  if not bus or not item or not item.menu or item.menu == "" then return nil end
  parentId = parentId or 0
  bus:callSync(item.service, item.menu, MENU_IFACE, "AboutToShow", "i", { parentId }, 800)
  local res = bus:callSync(
    item.service, item.menu, MENU_IFACE, "GetLayout", "iias",
    { parentId, 2, { "label", "enabled", "visible", "type", "toggle-type", "toggle-state", "children-display" } },
    1500
  )
  if not res or res.type ~= DBus.MSG_METHOD_RETURN or not res.body[2] then return nil end
  local root = parseMenuNode(res.body[2])
  return root and root.children or {}
end

function M.clickMenuItem(item, menuItemId)
  if not bus or not item or not item.menu or item.menu == "" then return end
  bus:call(
    item.service, item.menu, MENU_IFACE, "Event", "isvu",
    { menuItemId, "clicked", DBus.variant("s", ""), os.time() }
  )
end

return M
