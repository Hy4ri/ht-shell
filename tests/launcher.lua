local Plugin = require("lib.plugin")
local panel = assert(Plugin.loadFile("plugins/launcher/init.lua", "plugins/launcher")).panel

local apps = {}
for i = 1, 42 do apps[i] = { name = "App " .. i } end
local themeIcon, fileIcon = {}, "/icons/app.svg"
local rows, viewport, total, message, onChange, launched
local closed, inputCount, iconLookups = 0, 0, 0
local results = {}
function results:clear() rows, viewport, message = nil, nil, nil end
function results:relayout() end
function results:text(text) message = text end
function results:scrollRows(count, opts, render)
  viewport, total, rows = opts, count, {}
  local row = { button = function(_, label, buttonOpts)
    rows[#rows + 1] = { label = label, opts = buttonOpts }
  end }
  for i = 1, math.min(count, math.ceil(opts.height / (opts.rowHeight + opts.gap)) + 1) do
    render(row, i)
  end
end

local view = {
  input = function(_, opts) inputCount, onChange = inputCount + 1, opts.onChange end,
  column = function() return results end,
  relayout = function() end,
  searchable = function(self, opts, render)
    local function paint(query)
      results:clear()
      render(results, tostring(query or ""))
      self:relayout()
    end
    self:input({ placeholder = opts.placeholder, height = opts.height, onChange = paint })
    paint(opts.value or "")
  end,
}
local shell = {
  launcher = {
    search = function(query)
      if query == "" then return apps end
      if query == "App 42" then return { apps[42] } end
      return {}
    end,
    cachedIcon = function(app)
      if app == apps[4] then return themeIcon, nil, true end
    end,
    resolveIcon = function(app)
      iconLookups = iconLookups + 1
      if app == apps[1] then return themeIcon end
      if app == apps[2] then return nil, fileIcon end
    end,
    launch = function(app) launched = app; return app == apps[42] end,
  },
  panel = { close = function() closed = closed + 1 end },
}

panel.open(view, shell)
assert(panel.width > 480 and viewport.fixed)
assert(total == #apps and #rows < #apps)
assert(iconLookups == 0, "opening builds usable rows without resolving artwork")
assert(rows[4].opts.icon_desc == themeIcon and not rows[4].opts.loadIcon, "cached art paints immediately")
assert(rows[1].opts.width < viewport.width)
for _, state in ipairs({ "bg", "hover", "active" }) do
  assert(rows[1].opts[state]:sub(-2) == "fe", state .. " fill must not be fully opaque")
end
assert(rows[1].opts.loadIcon() == themeIcon and select(2, rows[2].opts.loadIcon()) == fileIcon)
assert(rows[3].opts.icon == "svg:apps" and rows[3].opts.loadIcon() == nil)
viewport.nav.onActivate(42)
assert(launched == apps[42] and closed == 1, "keyboard can activate an unmounted row")
rows[1].opts.onClick()
assert(launched == apps[1] and closed == 1)

local originalViewport = viewport
onChange("App 42")
assert(inputCount == 1 and viewport ~= originalViewport and #rows == 1)
rows[1].opts.onClick()
assert(launched == apps[42] and closed == 2)
onChange("does not exist")
assert(message == "No matching applications" and not viewport)

apps = {}
onChange("")
assert(message == "No applications found" and not viewport)
print("launcher tests passed")
