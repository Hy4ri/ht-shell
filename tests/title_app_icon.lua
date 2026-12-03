-- Run from the project root with Lua 5.4+.
local util = require("lib.util")
local launcher = require("lib.launcher")

local files, listing = {}, {}
local function tempFile(contents, name)
  local base = os.tmpname()
  local path = base
  if name then
    os.remove(base)
    -- Use a flat file; Launcher only needs the prefix length from the scan.
    path = base .. "-" .. name
  end
  local file = assert(io.open(path, "w"))
  assert(file:write(contents))
  assert(file:close())
  files[#files + 1] = path
  return path, base
end

-- Use real desktop-entry parsing but provide a deterministic directory listing.
local function desktopEntry(id, fields)
  local path, base = tempFile("[Desktop Entry]\nType=Application\nName=" .. id
    .. "\nExec=app\n" .. fields .. "\n", id)
  listing[#listing + 1] = base .. "\t" .. path
end

local iconFile = tempFile("<svg/>")
desktopEntry("org.example.App.desktop", "Icon=app-theme")
desktopEntry("different-id.desktop", "StartupWMClass=SomeClass\nNoDisplay=true\nIcon=" .. iconFile)
desktopEntry("hidden.desktop", "StartupWMClass=HiddenClass\nHidden=true\nIcon=app-theme")

local function icon()
  return { exists = function() return true end }
end
local appTheme, byClass = icon(), icon()
local themes = { ["app-theme"] = appTheme, fallback = byClass }
local lookedUp = {}
local backend = {
  system_icons = function()
    return { lookup_icon = function(_, name)
      lookedUp[name] = true
      return themes[name]
    end }
  end,
}
local capture = util.capture
util.capture = function() return table.concat(listing, "\n") end
launcher.init(backend)
util.capture = capture
assert(#launcher.all() == 1, "NoDisplay and Hidden entries must stay out of the launcher")
local app = launcher.all()[1]
assert(select(3, launcher.cachedIcon(app)) == false and not lookedUp["app-theme"])
assert(launcher.resolveWindowIcon("ORG.example.APP") == appTheme)
local cached, _, ready = launcher.cachedIcon(app)
assert(cached == appTheme and ready, "cachedIcon serves known artwork without a lookup")
local missing = { icon = "missing" }
assert(launcher.resolveIcon(missing) == nil and lookedUp.missing)
lookedUp.missing = nil
assert(select(3, launcher.cachedIcon(missing)) and launcher.resolveIcon(missing) == nil and not lookedUp.missing)
local desc, path = launcher.resolveWindowIcon("someclass")
assert(desc == nil and path == iconFile)
assert(launcher.resolveWindowIcon("Fallback") == byClass)
assert(launcher.resolveWindowIcon("HiddenClass") == nil)
assert(launcher.resolveWindowIcon("Unknown") == nil)
assert(launcher.resolveWindowIcon(iconFile) == nil and not lookedUp[iconFile])
assert(launcher.resolveWindowIcon("") == nil)
for _, file in ipairs(files) do os.remove(file) end

print("launcher window icon tests passed")
