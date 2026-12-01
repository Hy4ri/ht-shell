-- Pure Lua 5.5 D-Bus wire protocol client/service over unixsock.
-- Integrates directly with hyprtoolkit's backend:add_fd() for zero-polling IPC.
local unixsock = require("unixsock")
local util = require("lib.util")

local M = {}
M.__index = M

M.MSG_METHOD_CALL   = 1
M.MSG_METHOD_RETURN = 2
M.MSG_ERROR         = 3
M.MSG_SIGNAL        = 4

M.HDR_PATH         = 1
M.HDR_INTERFACE    = 2
M.HDR_MEMBER       = 3
M.HDR_ERROR_NAME   = 4
M.HDR_REPLY_SERIAL = 5
M.HDR_DESTINATION  = 6
M.HDR_SENDER       = 7
M.HDR_SIGNATURE    = 8
M.HDR_UNIX_FDS     = 9

local ALIGN = {
  y = 1, b = 4, n = 2, q = 2, i = 4, u = 4, h = 4,
  x = 8, t = 8, d = 8, s = 4, o = 4, g = 1, v = 1,
  a = 4, ["("] = 8, ["{"] = 8,
}

local VARIANT_MT = { __name = "dbus.variant" }

function M.variant(sig, val)
  return setmetatable({ sig = sig, val = val }, VARIANT_MT)
end

local function isVariant(v)
  return type(v) == "table" and getmetatable(v) == VARIANT_MT
end

local function readOneType(sig, i)
  local c = sig:sub(i, i)
  if c == "a" then
    local inner, nxt = readOneType(sig, i + 1)
    return "a" .. inner, nxt
  elseif c == "(" or c == "{" then
    local close = (c == "(") and ")" or "}"
    local depth = 1
    local j = i + 1
    local n = #sig
    while j <= n and depth > 0 do
      local ch = sig:sub(j, j)
      if ch == c then depth = depth + 1
      elseif ch == close then depth = depth - 1 end
      j = j + 1
    end
    return sig:sub(i, j - 1), j
  else
    return c, i + 1
  end
end

local function splitSignature(sig)
  local out = {}
  local i, n = 1, #sig
  while i <= n do
    local sub, nxt = readOneType(sig, i)
    out[#out + 1] = sub
    i = nxt
  end
  return out
end

local function typeAlign(t)
  return ALIGN[t:sub(1, 1)] or 1
end

-- Writer buffer (0-based byte length tracking)
local function newWriter()
  return { chunks = {}, len = 0 }
end

local function wPut(w, s)
  if #s > 0 then
    w.chunks[#w.chunks + 1] = s
    w.len = w.len + #s
  end
end

local function wPad(w, align)
  local rem = w.len % align
  if rem ~= 0 then
    wPut(w, string.rep("\0", align - rem))
  end
end

local function marshalValue(w, t, val)
  local c = t:sub(1, 1)
  if c == "y" then
    wPut(w, string.char((val or 0) & 0xff))
  elseif c == "b" then
    wPad(w, 4)
    wPut(w, string.pack("<I4", val and 1 or 0))
  elseif c == "n" then
    wPad(w, 2)
    wPut(w, string.pack("<i2", val or 0))
  elseif c == "q" then
    wPad(w, 2)
    wPut(w, string.pack("<I2", val or 0))
  elseif c == "i" then
    wPad(w, 4)
    wPut(w, string.pack("<i4", val or 0))
  elseif c == "u" or c == "h" then
    wPad(w, 4)
    wPut(w, string.pack("<I4", val or 0))
  elseif c == "x" then
    wPad(w, 8)
    wPut(w, string.pack("<i8", val or 0))
  elseif c == "t" then
    wPad(w, 8)
    wPut(w, string.pack("<I8", val or 0))
  elseif c == "d" then
    wPad(w, 8)
    wPut(w, string.pack("<d", val or 0))
  elseif c == "s" or c == "o" then
    wPad(w, 4)
    local s = tostring(val or "")
    wPut(w, string.pack("<I4", #s))
    wPut(w, s)
    wPut(w, "\0")
  elseif c == "g" then
    local s = tostring(val or "")
    wPut(w, string.char(#s & 0xff))
    wPut(w, s)
    wPut(w, "\0")
  elseif c == "v" then
    local vsig, vval
    if isVariant(val) then
      vsig, vval = val.sig, val.val
    elseif type(val) == "boolean" then
      vsig, vval = "b", val
    elseif type(val) == "number" then
      vsig, vval = "i", math.floor(val)
    else
      vsig, vval = "s", tostring(val or "")
    end
    marshalValue(w, "g", vsig)
    marshalValue(w, vsig, vval)
  elseif c == "a" then
    local elemT = t:sub(2)
    wPad(w, 4)
    local lenIdx = #w.chunks + 1
    w.chunks[lenIdx] = "\0\0\0\0"
    w.len = w.len + 4
    wPad(w, typeAlign(elemT))
    local startLen = w.len
    if elemT == "y" and type(val) == "string" then
      wPut(w, val)
    elseif elemT:sub(1, 1) == "{" and type(val) == "table" then
      local subs = splitSignature(elemT:sub(2, -2))
      local kt, vt = subs[1], subs[2]
      for k, v in pairs(val) do
        wPad(w, 8)
        marshalValue(w, kt, k)
        marshalValue(w, vt, v)
      end
    elseif type(val) == "table" then
      for i = 1, #val do
        marshalValue(w, elemT, val[i])
      end
    end
    w.chunks[lenIdx] = string.pack("<I4", w.len - startLen)
  elseif c == "(" then
    wPad(w, 8)
    local subs = splitSignature(t:sub(2, -2))
    for i = 1, #subs do
      marshalValue(w, subs[i], val[i])
    end
  elseif c == "{" then
    wPad(w, 8)
    local subs = splitSignature(t:sub(2, -2))
    marshalValue(w, subs[1], val[1])
    marshalValue(w, subs[2], val[2])
  else
    error("unknown D-Bus type: " .. tostring(t))
  end
end

local function alignPos(pos, align)
  local rem = (pos - 1) % align
  if rem ~= 0 then pos = pos + (align - rem) end
  return pos
end

local function unmarshalValue(data, pos, t, endian)
  local c = t:sub(1, 1)
  if c == "y" then
    return data:byte(pos), pos + 1
  elseif c == "b" then
    pos = alignPos(pos, 4)
    local v, nxt = string.unpack(endian .. "I4", data, pos)
    return v ~= 0, nxt
  elseif c == "n" then
    pos = alignPos(pos, 2)
    return string.unpack(endian .. "i2", data, pos)
  elseif c == "q" then
    pos = alignPos(pos, 2)
    return string.unpack(endian .. "I2", data, pos)
  elseif c == "i" then
    pos = alignPos(pos, 4)
    return string.unpack(endian .. "i4", data, pos)
  elseif c == "u" or c == "h" then
    pos = alignPos(pos, 4)
    return string.unpack(endian .. "I4", data, pos)
  elseif c == "x" then
    pos = alignPos(pos, 8)
    return string.unpack(endian .. "i8", data, pos)
  elseif c == "t" then
    pos = alignPos(pos, 8)
    return string.unpack(endian .. "I8", data, pos)
  elseif c == "d" then
    pos = alignPos(pos, 8)
    return string.unpack(endian .. "d", data, pos)
  elseif c == "s" or c == "o" then
    pos = alignPos(pos, 4)
    local slen, p = string.unpack(endian .. "I4", data, pos)
    return data:sub(p, p + slen - 1), p + slen + 1
  elseif c == "g" then
    local slen = data:byte(pos)
    return data:sub(pos + 1, pos + slen), pos + slen + 2
  elseif c == "v" then
    local vsig, p = unmarshalValue(data, pos, "g", endian)
    return unmarshalValue(data, p, vsig, endian)
  elseif c == "a" then
    local elemT = t:sub(2)
    pos = alignPos(pos, 4)
    local byteLen, p = string.unpack(endian .. "I4", data, pos)
    p = alignPos(p, typeAlign(elemT))
    local endPos = p + byteLen
    if elemT == "y" then
      return data:sub(p, endPos - 1), endPos
    elseif elemT:sub(1, 1) == "{" then
      local subs = splitSignature(elemT:sub(2, -2))
      local kt, vt = subs[1], subs[2]
      local dict = {}
      while p < endPos do
        p = alignPos(p, 8)
        local k, v
        k, p = unmarshalValue(data, p, kt, endian)
        v, p = unmarshalValue(data, p, vt, endian)
        dict[k] = v
      end
      return dict, endPos
    else
      local arr = {}
      while p < endPos do
        local item
        item, p = unmarshalValue(data, p, elemT, endian)
        arr[#arr + 1] = item
      end
      return arr, endPos
    end
  elseif c == "(" then
    pos = alignPos(pos, 8)
    local subs = splitSignature(t:sub(2, -2))
    local vals = {}
    for i = 1, #subs do
      local v
      v, pos = unmarshalValue(data, pos, subs[i], endian)
      vals[i] = v
    end
    return vals, pos
  elseif c == "{" then
    pos = alignPos(pos, 8)
    local subs = splitSignature(t:sub(2, -2))
    local k, v
    k, pos = unmarshalValue(data, pos, subs[1], endian)
    v, pos = unmarshalValue(data, pos, subs[2], endian)
    return { k, v }, pos
  else
    error("unknown D-Bus type: " .. tostring(t))
  end
end

local function encodeMessage(msgType, serial, fields, sig, args, flags)
  local bodyW = newWriter()
  local flds = {}
  for i = 1, #fields do flds[i] = fields[i] end
  if sig and sig ~= "" then
    local subs = splitSignature(sig)
    for i = 1, #subs do
      marshalValue(bodyW, subs[i], args[i])
    end
    flds[#flds + 1] = { M.HDR_SIGNATURE, M.variant("g", sig) }
  end
  local body = table.concat(bodyW.chunks)

  local hdrW = newWriter()
  wPut(hdrW, string.pack("<BBBBI4I4", string.byte("l"), msgType, flags or 0, 1, #body, serial))
  marshalValue(hdrW, "a(yv)", flds)
  wPad(hdrW, 8)
  wPut(hdrW, body)
  return table.concat(hdrW.chunks)
end

local function parseMessage(buf)
  if #buf < 16 then return nil, buf end
  local endian = (buf:byte(1) == string.byte("l")) and "<" or ">"
  local msgType, flags, _ver, bodyLen, serial, fieldsLen =
    string.unpack(endian .. "BBBI4I4I4", buf, 2)
  local hdrEnd = ((16 + fieldsLen + 7) // 8) * 8
  local totalLen = hdrEnd + bodyLen
  if #buf < totalLen then return nil, buf end

  local rawFields = unmarshalValue(buf, 13, "a(yv)", endian)
  local fields = {}
  for i = 1, #rawFields do
    fields[rawFields[i][1]] = rawFields[i][2]
  end

  local sig = fields[M.HDR_SIGNATURE] or ""
  local bodyVals = {}
  if sig ~= "" and bodyLen > 0 then
    local pos = hdrEnd + 1
    local subs = splitSignature(sig)
    for i = 1, #subs do
      local v
      v, pos = unmarshalValue(buf, pos, subs[i], endian)
      bodyVals[i] = v
    end
  end

  local msg = {
    type = msgType,
    flags = flags,
    serial = serial,
    path = fields[M.HDR_PATH] or "",
    interface = fields[M.HDR_INTERFACE] or "",
    member = fields[M.HDR_MEMBER] or "",
    error = fields[M.HDR_ERROR_NAME] or "",
    reply_serial = fields[M.HDR_REPLY_SERIAL] or 0,
    destination = fields[M.HDR_DESTINATION] or "",
    sender = fields[M.HDR_SENDER] or "",
    signature = sig,
    body = bodyVals,
  }
  return msg, buf:sub(totalLen + 1)
end

local function parseAddress(addr)
  addr = addr or os.getenv("DBUS_SESSION_BUS_ADDRESS") or ""
  if addr:sub(1, 5) == "unix:" then
    for part in addr:sub(6):gmatch("[^,]+") do
      local p = part:match("^path=(.+)$")
      if p then return p, false end
      local a = part:match("^abstract=(.+)$")
      if a then return a, true end
    end
  end
  return "/run/user/" .. tostring(unixsock.geteuid()) .. "/bus", false
end

local function toHex(s)
  return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

function M.connect(address)
  local path, abstract = parseAddress(address)
  local fd, err = unixsock.connect(path, abstract)
  if not fd then return nil, err end

  -- SASL EXTERNAL authentication
  local uidHex = toHex(tostring(unixsock.geteuid()))
  local ok, serr = unixsock.send(fd, "\0AUTH EXTERNAL " .. uidHex .. "\r\n")
  if not ok then
    unixsock.close(fd)
    return nil, serr
  end

  local line = ""
  while not line:find("\r\n", 1, true) do
    local ch, rerr = unixsock.recv(fd, 1)
    if not ch or ch == "" then
      unixsock.close(fd)
      return nil, rerr or "D-Bus auth EOF"
    end
    line = line .. ch
  end
  if line:sub(1, 3) ~= "OK " then
    unixsock.close(fd)
    return nil, "D-Bus auth failed: " .. line
  end

  unixsock.send(fd, "BEGIN\r\n")
  unixsock.set_nonblock(fd, true)

  local self = setmetatable({
    fd = fd,
    serial = 0,
    buf = "",
    unique_name = "",
    pending = {},
    on_message = nil,
  }, M)

  local res = self:callSync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "Hello", "", {}, 2000)
  if res and res.type == M.MSG_METHOD_RETURN and res.body[1] then
    self.unique_name = res.body[1]
  end
  return self
end

function M:nextSerial()
  self.serial = self.serial + 1
  return self.serial
end

function M:call(dest, path, iface, member, sig, args, cb)
  local ser = self:nextSerial()
  local fields = {
    { M.HDR_PATH, M.variant("o", path) },
    { M.HDR_MEMBER, M.variant("s", member) },
  }
  if dest and dest ~= "" then
    fields[#fields + 1] = { M.HDR_DESTINATION, M.variant("s", dest) }
  end
  if iface and iface ~= "" then
    fields[#fields + 1] = { M.HDR_INTERFACE, M.variant("s", iface) }
  end
  if cb then self.pending[ser] = cb end
  local raw = encodeMessage(M.MSG_METHOD_CALL, ser, fields, sig, args)
  unixsock.send(self.fd, raw)
  return ser
end

function M:reply(req, sig, args)
  local ser = self:nextSerial()
  local fields = {
    { M.HDR_REPLY_SERIAL, M.variant("u", req.serial) },
  }
  if req.sender and req.sender ~= "" then
    fields[#fields + 1] = { M.HDR_DESTINATION, M.variant("s", req.sender) }
  end
  unixsock.send(self.fd, encodeMessage(M.MSG_METHOD_RETURN, ser, fields, sig, args))
end

function M:replyError(req, errName, errMsg)
  local ser = self:nextSerial()
  local fields = {
    { M.HDR_ERROR_NAME, M.variant("s", errName) },
    { M.HDR_REPLY_SERIAL, M.variant("u", req.serial) },
  }
  if req.sender and req.sender ~= "" then
    fields[#fields + 1] = { M.HDR_DESTINATION, M.variant("s", req.sender) }
  end
  unixsock.send(self.fd, encodeMessage(M.MSG_ERROR, ser, fields, "s", { errMsg or "" }))
end

function M:emitSignal(path, iface, member, sig, args)
  local ser = self:nextSerial()
  local fields = {
    { M.HDR_PATH, M.variant("o", path) },
    { M.HDR_INTERFACE, M.variant("s", iface) },
    { M.HDR_MEMBER, M.variant("s", member) },
  }
  unixsock.send(self.fd, encodeMessage(M.MSG_SIGNAL, ser, fields, sig, args))
end

function M:drain(targetSerial)
  local found = nil
  while true do
    local chunk, err = unixsock.recv(self.fd, 65536)
    if chunk and #chunk > 0 then
      self.buf = self.buf .. chunk
    elseif chunk == "" then
      return found, "EOF"
    else
      if err ~= "EAGAIN" then return found, err end
      break
    end
  end

  while true do
    local ok, msg, rest = pcall(parseMessage, self.buf)
    if not ok then
      util.log("error", "dbus parse error: %s", tostring(msg))
      self.buf = ""
      break
    end
    if not msg then break end
    self.buf = rest

    if targetSerial and (msg.type == M.MSG_METHOD_RETURN or msg.type == M.MSG_ERROR) and msg.reply_serial == targetSerial then
      found = msg
    else
      local cb = (msg.type == M.MSG_METHOD_RETURN or msg.type == M.MSG_ERROR) and self.pending[msg.reply_serial]
      if cb then
        self.pending[msg.reply_serial] = nil
        local cok, cerr = pcall(cb, msg)
        if not cok then util.log("error", "dbus cb: %s", tostring(cerr)) end
      elseif self.on_message then
        local mok, merr = pcall(self.on_message, msg)
        if not mok then util.log("error", "dbus handler: %s", tostring(merr)) end
      end
    end
  end
  return found
end

function M:callSync(dest, path, iface, member, sig, args, timeoutMs)
  timeoutMs = timeoutMs or 1500
  local ser = self:call(dest, path, iface, member, sig, args)
  local deadline = util.monoMs() + timeoutMs
  while true do
    local msg, err = self:drain(ser)
    if msg then return msg end
    if err == "EOF" then return nil end
    local rem = deadline - util.monoMs()
    if rem <= 0 then return nil end
    unixsock.poll_read(self.fd, math.min(rem, 100))
  end
end

function M:attach(backend, onMessage)
  self.on_message = onMessage
  self._fdConn = backend:add_fd(self.fd, function()
    self:drain(nil)
  end)
  -- Drain anything already queued before add_fd attached.
  self:drain(nil)
end

return M
