-- Resize on a background worker before handing images to the renderer. A fast
-- scroll replaces queued requests, rather than decoding every wallpaper passed.
local util = require("lib.util")
local Thumbnails = {}
Thumbnails.__index = Thumbnails

local function key(path)
  local a, b = 5381, 2166136261
  for i = 1, #path do
    local n = path:byte(i)
    a = (a * 33 + n) & 0xffffffff
    b = ((b ~ n) * 16777619) & 0xffffffff
  end
  return string.format("%08x%08x", a, b)
end

function Thumbnails.new(backend)
  local cache = os.getenv("XDG_CACHE_HOME")
  if not cache or cache == "" then cache = (os.getenv("HOME") or "/tmp") .. "/.cache" end
  return setmetatable({ backend = backend, dir = cache .. "/ht-shell/previews", queued = {}, ready = {} }, Thumbnails)
end

function Thumbnails:request(path, alive, attach)
  local ready = self.ready[path]
  if ready then attach(ready); return end
  self.queued[#self.queued + 1] = { path = path, alive = alive, attach = attach }
  if not self.timer then self:schedule() end
end

function Thumbnails:schedule()
  self.timer = self.backend:add_timer(80, function()
    self.timer = nil
    self:tick()
  end)
end

function Thumbnails:tick()
  if self.batch then
    local done = io.open(self.marker, "r")
    if done then
      local result = done:read("a")
      done:close()
      if result:find("done\n", 1, true) then
        for index in result:gmatch("(%d+)\n") do
          local job = self.batch[tonumber(index)]
          self.ready[job.path] = job.dest
        end
        for _, job in ipairs(self.batch) do
          if job.alive() then job.attach(self.ready[job.path] or job.path) end
        end
        os.remove(self.marker)
        self.batch, self.marker = nil, nil
      end
    end
  end
  if not self.batch then
    local jobs, cmds = {}, {}
    for _, request in ipairs(self.queued) do
      if request.alive() then
        local ready = self.ready[request.path]
        if ready then
          request.attach(ready)
        else
          request.dest = self.dir .. "/" .. key(request.path) .. ".png"
          jobs[#jobs + 1] = request
          local src, dest = util.shellQuote(request.path), util.shellQuote(request.dest)
          cmds[#cmds + 1] = "if [ " .. dest .. " -nt " .. src .. " ] || (tmp=" .. dest
            .. ".part.$$; timeout 5s gdk-pixbuf-thumbnailer -s 448 -- " .. src .. ' "$tmp"'
            .. ' && mv -f "$tmp" ' .. dest .. ' || { rm -f "$tmp"; false; }); then echo '
            .. #jobs .. "; fi"
        end
      end
    end
    self.queued = {}
    if #jobs > 0 then
      self.batch, self.marker = jobs, os.tmpname()
      -- Open the marker once; closing the panel can unlink it even while the
      -- worker is writing, without leaving an orphaned completion file.
      local marker = util.shellQuote(self.marker)
      util.spawn("[ -f " .. marker .. " ] && { mkdir -p " .. util.shellQuote(self.dir)
        .. "; if command -v gdk-pixbuf-thumbnailer >/dev/null; then " .. table.concat(cmds, "; ")
        .. "; fi; echo done; } >> " .. marker)
    end
  end
  if self.batch or #self.queued > 0 then self:schedule() end
end

function Thumbnails:close()
  if self.timer then self.timer:cancel(); self.timer = nil end
  if self.marker then os.remove(self.marker) end
  self.batch, self.marker, self.queued, self.ready = nil, nil, {}, {}
end

return Thumbnails
