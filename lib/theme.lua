-- One corner radius for the whole shell.
-- Set `rounding` once in config.lua (or in the Settings UI). Every surface,
-- widget target, panel, toast and menu reads it from ctx.rounding; toolkit
-- helpers that have no ctx get the value passed through opts.rounding.
local M = {}

-- Fallback for code paths that run without a loaded config (tests, helpers).
-- Keep this equal to the default in config.lua.
M.DEFAULT = 8

function M.resolve(value)
  if type(value) == "number" and value >= 0 then return value end
  return M.DEFAULT
end

function M.from(ctx)
  return M.resolve(ctx and ctx.rounding)
end

return M
