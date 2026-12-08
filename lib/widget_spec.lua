-- Normalize user layout entries and resolve widget modules.
local util = require("lib.util")
local M = {}

function M.defaults(mod)
  return util.merge({ show_icon = true }, mod and mod.defaults)
end

-- Config entries: "name" | { "name", opt = ... }. Inline setup is not a plugin.
function M.normalize(raw)
  local spec
  if type(raw) == "string" then
    spec = { widget = raw }
  elseif type(raw) == "table" then
    spec = util.merge(raw)
    spec.widget = spec.widget or raw[1]
    spec[1] = nil
  else
    util.log("warn", "ignoring widget entry of type %s", type(raw))
    return nil
  end
  spec.name = spec.name or spec.widget or "inline"
  if spec.outputs then
    local set = {}
    for _, o in ipairs(spec.outputs) do set[o] = true end
    spec.outputs = set
  end
  return spec
end

function M.bind(plugins)
  M.plugins = plugins
end

function M.load(spec)
  if spec.setup and not spec.widget then
    util.log("warn", "inline widget %q is not a plugin", tostring(spec.name))
    return nil
  end
  local name = spec.widget
  if type(name) ~= "string" or name == "" then
    util.log("warn", "ignoring widget %q without a module name", tostring(spec.name))
    return nil
  end
  local plugin = M.plugins and M.plugins.byId and M.plugins.byId[name]
  if plugin then
    if type(plugin.widget) ~= "table" then return nil end
    plugin.widget.plugin = plugin
    return plugin.widget
  end
  if M.plugins then
    if M.plugins.ignored and M.plugins.ignored[name] then return nil end
    util.log("error", "plugin %q is not enabled", name)
    return nil
  end
  local Plugin = require("lib.plugin")
  local dir = "plugins/" .. name
  local path = dir .. "/init.lua"
  local f = io.open(path, "r")
  if not f then
    util.log("error", "plugin %q is not enabled", name)
    return nil
  end
  f:close()
  local mod, err = Plugin.loadFile(path, dir)
  if not mod then
    util.log("error", "plugin %q failed to load: %s", name, tostring(err))
    return nil
  end
  if mod.ignored == true then return nil end
  return Plugin.widgetOf(mod)
end

return M
