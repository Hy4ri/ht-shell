-- Pure geometry, path, and ink helpers for lib/screenshot.lua.
local util = require("lib.util")

local Screenshot = {}

Screenshot.BRUSH_PRESETS = {
  { size = 2,  dot = 5 },
  { size = 4,  dot = 8 },
  { size = 7,  dot = 11 },
  { size = 12, dot = 15 },
}
Screenshot.COLOR_ORDER = { "red", "yellow", "green", "blue", "white", "black" }
Screenshot.TOOLS = {
  { id = "draw",   icon = "pen",    tip = "Draw (1)" },
  { id = "line",   icon = "line",   tip = "Line (2)" },
  { id = "box",    icon = "square", tip = "Box (3)" },
  { id = "circle", icon = "circle", tip = "Circle (4)" },
}

-- ── Pure helpers (unit-tested without a Wayland display) ────────────────────

local function expandHome(p)
  if type(p) ~= "string" or p == "" then return nil end
  local home = os.getenv("HOME") or ""
  if p == "~" then return home end
  if p:sub(1, 2) == "~/" then return home .. p:sub(2) end
  p = p:gsub("%$HOME", home)
  return p
end

-- Resolve default XDG Pictures dir from $XDG_PICTURES_DIR or ~/.config/user-dirs.dirs.
function Screenshot.xdgPicturesDir(userDirsPath)
  local env = os.getenv("XDG_PICTURES_DIR")
  if env and env ~= "" then return expandHome(env) end

  local path = userDirsPath or ((os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")) .. "/user-dirs.dirs")
  local f = io.open(path, "r")
  if f then
    for line in f:lines() do
      local val = line:match('^%s*XDG_PICTURES_DIR%s*=%s*"([^"]+)"')
        or line:match("^%s*XDG_PICTURES_DIR%s*=%s*'([^']+)'")
        or line:match("^%s*XDG_PICTURES_DIR%s*=%s*([^#%s]+)")
      if val and val ~= "" then
        f:close()
        return expandHome(val)
      end
    end
    f:close()
  end

  local home = os.getenv("HOME") or "/tmp"
  return home .. "/Pictures"
end

function Screenshot.resolveDir(configuredDir, userDirsPath)
  if type(configuredDir) == "string" then
    local trimmed = configuredDir:match("^%s*(.-)%s*$")
    if trimmed ~= "" then
      return expandHome(trimmed)
    end
  end
  return Screenshot.xdgPicturesDir(userDirsPath)
end

local function hintPos(surf)
  return surf.ht.vec2(math.max(12, math.floor((surf.w - 500) * 0.5)), 16)
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function Screenshot.normalizeRect(x1, y1, x2, y2, maxW, maxH)
  local ax = clamp(math.min(x1, x2), 0, maxW)
  local ay = clamp(math.min(y1, y2), 0, maxH)
  local bx = clamp(math.max(x1, x2), 0, maxW)
  local by = clamp(math.max(y1, y2), 0, maxH)
  return {
    x = math.floor(ax + 0.5),
    y = math.floor(ay + 0.5),
    w = math.floor((bx - ax) + 0.5),
    h = math.floor((by - ay) + 0.5),
  }
end

function Screenshot.moveRect(rect, dx, dy, maxW, maxH)
  local w = clamp(rect.w, 1, maxW)
  local h = clamp(rect.h, 1, maxH)
  local x = clamp(math.floor((rect.x + dx) + 0.5), 0, math.max(0, maxW - w))
  local y = clamp(math.floor((rect.y + dy) + 0.5), 0, math.max(0, maxH - h))
  return { x = x, y = y, w = w, h = h }
end

-- Decide whether a Shift+click at (x, y) resizes an edge/corner or moves the box.
function Screenshot.hitTestSelection(sel, x, y, edgeMargin)
  local x1, y1 = sel.x, sel.y
  local x2, y2 = sel.x + sel.w, sel.y + sel.h
  local margin = math.min(edgeMargin or 18, math.max(8, math.floor(math.min(sel.w, sel.h) / 3)))

  local nearX = x >= x1 - margin and x <= x2 + margin
  local nearY = y >= y1 - margin and y <= y2 + margin

  if nearX and nearY then
    local dL, dR = math.abs(x - x1), math.abs(x - x2)
    local dT, dB = math.abs(y - y1), math.abs(y - y2)
    local left = dL <= margin
    local right = dR <= margin
    local top = dT <= margin
    local bottom = dB <= margin
    if left and right then
      if dL <= dR then right = false else left = false end
    end
    if top and bottom then
      if dT <= dB then bottom = false else top = false end
    end
    if left or right or top or bottom then
      return "resize", { left = left, right = right, top = top, bottom = bottom }
    end
    return "move", nil
  end

  local left = x < x1
  local right = x > x2
  local top = y < y1
  local bottom = y > y2
  if not left and not right and not top and not bottom then
    return "move", nil
  end
  return "resize", { left = left, right = right, top = top, bottom = bottom }
end

function Screenshot.resizeRect(rect, edges, dx, dy, maxW, maxH, minSize)
  local minS = minSize or 16
  local x1, y1 = rect.x, rect.y
  local x2, y2 = rect.x + rect.w, rect.y + rect.h

  if edges.left then
    x1 = clamp(math.floor((x1 + dx) + 0.5), 0, x2 - minS)
  elseif edges.right then
    x2 = clamp(math.floor((x2 + dx) + 0.5), x1 + minS, maxW)
  end

  if edges.top then
    y1 = clamp(math.floor((y1 + dy) + 0.5), 0, y2 - minS)
  elseif edges.bottom then
    y2 = clamp(math.floor((y2 + dy) + 0.5), y1 + minS, maxH)
  end

  return { x = x1, y = y1, w = math.max(minS, x2 - x1), h = math.max(minS, y2 - y1) }
end

function Screenshot.circlePoints(x1, y1, x2, y2, segments)
  local n = segments or 48
  local cx = (x1 + x2) * 0.5
  local cy = (y1 + y2) * 0.5
  local rx = math.abs(x2 - x1) * 0.5
  local ry = math.abs(y2 - y1) * 0.5
  local pts = {}
  for i = 0, n do
    local a = (i / n) * math.pi * 2
    pts[#pts + 1] = { cx + math.cos(a) * rx, cy + math.sin(a) * ry }
  end
  return pts
end

-- Place the annotation toolbar and save/copy action menu near the selection,
-- keeping both fully inside [margin, winW - margin] x [margin, winH - margin].
function Screenshot.placeToolbars(sel, winW, winH, annoW, annoH, actW, actH)
  local margin = 12
  local gap = 8
  local cx = sel.x + sel.w * 0.5
  local totalH = annoH + gap + actH

  local annoY, actY
  if sel.y + sel.h + gap + totalH + margin <= winH then
    annoY = sel.y + sel.h + gap
    actY = annoY + annoH + gap
  elseif sel.y - gap - totalH >= margin then
    actY = sel.y - gap - actH
    annoY = actY - gap - annoH
  else
    -- Fullscreen or tall selection: dock inside the bottom of the selection.
    actY = clamp(sel.y + sel.h - margin - actH, margin, math.max(margin, winH - margin - actH))
    annoY = clamp(actY - gap - annoH, margin, math.max(margin, actY - gap - annoH))
  end

  local annoX = clamp(math.floor(cx - annoW * 0.5 + 0.5), margin, math.max(margin, winW - margin - annoW))
  local actX = clamp(math.floor(cx - actW * 0.5 + 0.5), margin, math.max(margin, winW - margin - actW))

  return { x = annoX, y = annoY }, { x = actX, y = actY }
end

local function fileExists(p)
  local f = io.open(p, "r")
  if f then f:close(); return true end
  return false
end

function Screenshot.buildFilename(dir, now, fmt)
  local base = os.date(fmt or "screenshot-%Y-%m-%d_%H-%M-%S", now)
  local cleanDir = dir:gsub("/+$", "")
  local path = cleanDir .. "/" .. base .. ".png"
  if not fileExists(path) then return path end
  for i = 1, 999 do
    local cand = string.format("%s/%s-%d.png", cleanDir, base, i)
    if not fileExists(cand) then return cand end
  end
  return cleanDir .. "/" .. base .. "-" .. tostring(os.time()) .. ".png"
end


Screenshot.expandHome = expandHome
Screenshot.hintPos = hintPos
Screenshot.clamp = clamp
Screenshot.fileExists = fileExists

return Screenshot
