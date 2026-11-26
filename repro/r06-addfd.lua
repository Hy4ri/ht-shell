-- 6. addFd takes a raw integer; Lua file handles can't be passed and have no fileno.
local backend = assert(hyprtoolkit.Backend.create())
local f = assert(io.open("/dev/null"))
print("addFd(file handle):", select(2, pcall(function() return backend:addFd(f, function() end) end)))
print("io has fileno:", io.fileno ~= nil, " file has fileno:", f.fileno ~= nil)
os.exit(0, false)
