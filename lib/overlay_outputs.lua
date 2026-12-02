-- Resolve destinations by Wayland connector, not by bar placement.
local M = {}

function M.valid(target)
  return type(target) == "string" and target:match("^[%w_.-]+$") ~= nil
end

function M.resolve(outputs, target, focused)
  target = target or "active"
  local targets = {}
  for _, output in ipairs(outputs) do
    local port = output:port()
    if target == "all" then
      targets[port] = output
    elseif port == (target == "active" and focused or target) then
      return { [port] = output }
    end
  end
  -- The initial Hyprland snapshot may not be available yet.
  if target == "active" and outputs[1] then targets[outputs[1]:port()] = outputs[1] end
  return targets
end

return M
