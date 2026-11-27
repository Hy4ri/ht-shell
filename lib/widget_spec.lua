-- Normalize user layout entries and resolve widget modules.
local util = require("lib.util")
local M = {}

-- Config entries: "name" | { "name", opt = ... } | { setup = fn, ... } (inline)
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

function M.load(spec)
  if spec.setup or spec.on and not spec.widget then
    return { setup = spec.setup, on = nil, defaults = {} } -- inline widget; spec.on applies via config handlers
  end
  local name = spec.widget
  if type(name) ~= "string" or name == "" then
    util.log("warn", "ignoring widget %q without a module name or inline setup", tostring(spec.name))
    return nil
  end
  local ok, mod = pcall(require, "widgets." .. name)
  if not ok or type(mod) ~= "table" then
    util.log("error", "widget %q failed to load: %s", tostring(name), tostring(mod))
    return nil
  end
  return mod
end

return M
