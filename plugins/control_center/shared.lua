-- Shared layout constants and tiny helpers for the Control Center plugin.
local M = {
  WIDTH = 760,
  HEIGHT = 520,
  PAD = 14,
  GAP = 10,
  RAIL_W = 216,
  HEADER_H = 34,
}
M.INNER_W = M.WIDTH - M.PAD * 2
M.INNER_H = M.HEIGHT - M.PAD * 2
M.PANE_W = M.INNER_W - M.RAIL_W - 1 - 28
M.BODY_H = M.INNER_H - M.HEADER_H - 1 - 18

local shellTrunc

function M.setTrunc(fn)
  shellTrunc = fn
end

function M.truncate(s, n)
  if shellTrunc then return shellTrunc(s, n) end
  if type(s) ~= "string" then return "" end
  if not n or n <= 0 then return s end
  local count = utf8.len(s)
  if count and count > n then return s:sub(1, utf8.offset(s, n) - 1) .. "…" end
  return s
end

function M.safeGet(svc)
  if svc and svc.get then
    local ok, st = pcall(svc.get)
    if ok and type(st) == "table" then return st end
  end
  return {}
end

function M.maxVolumePct(audio)
  local m = audio and audio.maxVolume and audio.maxVolume()
  if type(m) ~= "number" or m <= 0 then return 150 end
  if m <= 5 then return math.floor(m * 100 + 0.5) end
  return math.floor(m + 0.5)
end

return M
