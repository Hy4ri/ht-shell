-- Built-in screenshot & annotation overlay for ht-shell.
--
-- Flow:
--   1. Freeze every active output via `grim -o <port> -l 1` and open a fullscreen
--      overlay layer-shell window on each output displaying the frozen capture.
--   2. Drag on any output to select a region (or press Enter for full screen).
--   3. Once selected, a border frames the region and two floating menus appear:
--      - Annotation toolbar: Draw (freehand), Line, Box, Circle, brush sizes,
--        color swatches, Undo, Clear, Reselect.
--      - Action menu: Save (to configured dir, default XDG Pictures), Copy
--        (clipboard via wl-copy), Save & Copy, Cancel.
--   4. Hold Shift + left-drag to move the selection border; plain left-drag
--      draws with the active annotation tool.
local colors = require("colors")
local util = require("lib.util")
local theme = require("lib.theme")
local icons = require("lib.bar_icons")

local okRender, render = pcall(require, "screenshot_render")
if not okRender then render = nil end

local Screenshot = {}
Screenshot.__index = Screenshot

local LAYER_OVERLAY = 3
local ANCHOR_ALL = 1 | 2 | 4 | 8

local KEY_ESCAPE   = 0xff1b
local KEY_RETURN   = 0xff0d
local KEY_KP_ENTER = 0xff8d
local KEY_SHIFT_L  = 0xffe1
local KEY_SHIFT_R  = 0xffe2
local KEY_CTRL_L   = 0xffe3
local KEY_CTRL_R   = 0xffe4

local BRUSH_PRESETS = {
  { size = 2,  dot = 5 },
  { size = 4,  dot = 8 },
  { size = 7,  dot = 11 },
  { size = 12, dot = 15 },
}
local COLOR_ORDER = { "red", "yellow", "green", "blue", "white", "black" }
local TOOLS = {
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

-- Fixed drawing pen inks (intentionally independent of the shell color theme).
Screenshot.INKS = {
  red = "#e23c3c",
  yellow = "#f2c94c",
  green = "#4cd964",
  blue = "#4da3ff",
  white = "#f5f5f5",
  black = "#141414",
}

function Screenshot.inkHex(name)
  return Screenshot.INKS[name] or Screenshot.INKS.red
end

-- ── Monitor metadata helper ─────────────────────────────────────────────────

local function queryMonitors()
  local out = util.capture("hyprctl monitors -j 2>/dev/null")
  local map = {}
  if not out or out == "" then return map end
  -- Minimal JSON object scanner for hyprctl monitors -j (no external jq dep).
  for block in out:gmatch("%{[^{}]-%}") do
    local name = block:match('"name"%s*:%s*"([^"]+)"')
    local w = tonumber(block:match('"width"%s*:%s*(%d+)'))
    local h = tonumber(block:match('"height"%s*:%s*(%d+)'))
    local scale = tonumber(block:match('"scale"%s*:%s*([%d%.]+)')) or 1
    local transform = tonumber(block:match('"transform"%s*:%s*(%d+)')) or 0
    if name and w and h then
      if transform % 2 == 1 then w, h = h, w end
      if scale <= 0 then scale = 1 end
      map[name] = {
        w = math.floor(w / scale + 0.5),
        h = math.floor(h / scale + 0.5),
        pixelW = w,
        pixelH = h,
        scale = scale,
      }
    end
  end
  return map
end

-- ── Surface / UI implementation ─────────────────────────────────────────────

function Screenshot.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    active = false,
    surfaces = {},
    tmpFiles = {},
    activeSurf = nil,
    state = "idle", -- idle | selecting | editing
    sel = nil,
    dragMode = nil, -- nil | "select" | "move" | "resize" | "draw"
    dragOrigin = nil,
    moveStart = nil,
    resizeStart = nil,
    shapes = {},
    activeShape = nil,
    tool = "draw",
    brushSize = 4,
    colorName = "red",
    shiftDown = false,
    ctrlDown = false,
  }, Screenshot)
end

function Screenshot:isActive()
  return self.active == true
end

function Screenshot:cfg()
  return (self.app.config and self.app.config.screenshot) or {}
end

function Screenshot:inkColor()
  return Screenshot.inkHex(self.colorName)
end

local function buildSvgImage(ht, iconName, colorHex, px)
  local spec = icons[iconName]
  if not spec or not spec.path then return nil end
  local svg = icons.svg(spec, colorHex or colors.fg, px or 16)
  if not svg then return nil end
  local ok, el = pcall(function()
    return ht.ImageBuilder.begin()
      :data(svg)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px or 16, px or 16))
      :commence()
  end)
  return ok and el or nil
end

local function makeDivider(ht)
  local wrap = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 5, 30))
    :commence()
  local bdCol = util.hex(ht, colors.border)
  local line = ht.RectangleBuilder.begin()
    :color(function() return bdCol end)
    :border_thickness(0)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 1, 18))
    :commence()
  line:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  line:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  wrap:add_child(line)
  return wrap
end

local function makeIconButton(ht, opts)
  opts = opts or {}
  local selected = opts.selected == true
  local primary = opts.primary == true
  local danger = opts.danger == true
  local w = opts.width or 32
  local h = opts.height or 30
  local radius = opts.rounding or 6

  local bgNorm = util.hex(ht, primary and colors.accent or (selected and colors.accent_bg or colors.surface))
  local bgHov = util.hex(ht, primary and colors.danger or (danger and colors.danger or colors.hover))
  local bgAct = util.hex(ht, colors.pressed)
  local bdCol = util.hex(ht, (selected or primary) and colors.accent or colors.border)

  local hovered, pressed = false, false
  local box = ht.RectangleBuilder.begin()
    :color(function()
      if pressed then return bgAct end
      return hovered and bgHov or bgNorm
    end)
    :border_color(function() return bdCol end)
    :border_thickness(1)
    :rounding(radius)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()

  local iconFg = primary and colors.on_accent or colors.fg
  if opts.dot then
    local d = opts.dot
    local dotCol = util.hex(ht, iconFg)
    local dot = ht.RectangleBuilder.begin()
      :color(function() return dotCol end)
      :border_thickness(0)
      :rounding(math.ceil(d * 0.5))
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, d, d))
      :commence()
    dot:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    dot:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    box:add_child(dot)
  elseif opts.icons and #opts.icons == 2 then
    local px = opts.icon_size or 15
    local row = ht.RowLayoutBuilder.begin()
      :gap(4)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px * 2 + 4, px))
      :commence()
    row:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    row:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    for _, name in ipairs(opts.icons) do
      local el = buildSvgImage(ht, name, iconFg, px)
      if el then row:add_child(el) end
    end
    box:add_child(row)
  elseif opts.icon then
    local el = buildSvgImage(ht, opts.icon, iconFg, opts.icon_size or 16)
    if el then
      el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
      el:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
      box:add_child(el)
    end
  end

  box:set_receives_mouse(true)
  box:set_mouse_enter(function()
    hovered = true
    box:rebuild():commence()
    if opts.on_hover then opts.on_hover(true, box) end
  end)
  box:set_mouse_leave(function()
    hovered = false
    pressed = false
    box:rebuild():commence()
    if opts.on_hover then opts.on_hover(false, box) end
  end)
  box:set_mouse_button(function(btn, down)
    if btn ~= 1 then return end
    if down then
      pressed = true
      box:rebuild():commence()
    else
      local fire = pressed and hovered
      pressed = false
      box:rebuild():commence()
      if fire and opts.on_click then opts.on_click() end
    end
  end)
  return box
end

local function makeSwatch(ht, hex, selected, onClick, onHover)
  local col = util.hex(ht, hex)
  local bd = util.hex(ht, selected and colors.fg or colors.border)
  local box = ht.RectangleBuilder.begin()
    :color(function() return col end)
    :border_color(function() return bd end)
    :border_thickness(selected and 2 or 1)
    :rounding(10)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 22, 22))
    :commence()
  box:set_receives_mouse(true)
  if onHover then
    box:set_mouse_enter(function() onHover(true, box) end)
    box:set_mouse_leave(function() onHover(false, box) end)
  end
  box:set_mouse_button(function(btn, down)
    if btn == 1 and not down and onClick then onClick() end
  end)
  return box
end

function Screenshot:toNormPoints(surf, pts)
  local ht = self.ctx.ht
  local out = {}
  local w = math.max(1, surf.w)
  local h = math.max(1, surf.h)
  for i = 1, #pts do
    out[i] = ht.vec2(clamp(pts[i][1] / w, 0, 1), clamp(pts[i][2] / h, 0, 1))
  end
  return out
end

function Screenshot:createShapeElement(surf, shape)
  local ht = self.ctx.ht
  local col = util.hex(ht, shape.color)
  local sz = shape.size or 4

  if shape.kind == "box" then
    local rx = math.min(shape.x1, shape.x2)
    local ry = math.min(shape.y1, shape.y2)
    local rw = math.max(2, math.abs(shape.x2 - shape.x1))
    local rh = math.max(2, math.abs(shape.y2 - shape.y1))
    local transparent = util.hex(ht, colors.transparent)
    local el = ht.RectangleBuilder.begin()
      :color(function() return transparent end)
      :border_color(function() return col end)
      :border_thickness(sz)
      :rounding(0)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, rw, rh))
      :commence()
    el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    el:set_absolute_position(ht.vec2(rx, ry))
    surf.annoLayer:add_child(el)
    return el
  end

  local pts
  if shape.kind == "draw" then
    pts = shape.points
    if #pts == 1 then
      pts = { pts[1], { pts[1][1] + 0.5, pts[1][2] + 0.5 } }
    end
  elseif shape.kind == "line" then
    pts = { { shape.x1, shape.y1 }, { shape.x2, shape.y2 } }
  elseif shape.kind == "circle" then
    pts = Screenshot.circlePoints(shape.x1, shape.y1, shape.x2, shape.y2, 48)
  else
    return nil
  end

  local el = ht.LineBuilder.begin()
    :color(function() return col end)
    :thick(sz)
    :points(self:toNormPoints(surf, pts))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, surf.w, surf.h))
    :commence()
  el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  el:set_absolute_position(ht.vec2(0, 0))
  surf.annoLayer:add_child(el)
  return el
end

function Screenshot:updateShapeElement(surf, shape, el)
  if not el then return end
  local ht = self.ctx.ht
  if shape.kind == "box" then
    local rx = math.min(shape.x1, shape.x2)
    local ry = math.min(shape.y1, shape.y2)
    local rw = math.max(2, math.abs(shape.x2 - shape.x1))
    local rh = math.max(2, math.abs(shape.y2 - shape.y1))
    el:rebuild()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, rw, rh))
      :commence()
    el:set_absolute_position(ht.vec2(rx, ry))
    return
  end

  local pts
  if shape.kind == "draw" then
    pts = shape.points
    if #pts == 1 then
      pts = { pts[1], { pts[1][1] + 0.5, pts[1][2] + 0.5 } }
    end
  elseif shape.kind == "line" then
    pts = { { shape.x1, shape.y1 }, { shape.x2, shape.y2 } }
  elseif shape.kind == "circle" then
    pts = Screenshot.circlePoints(shape.x1, shape.y1, shape.x2, shape.y2, 48)
  else
    return
  end
  el:rebuild():points(self:toNormPoints(surf, pts)):commence()
end

function Screenshot:rebuildAnnotations(surf)
  if not surf or not surf.annoLayer then return end
  surf.annoLayer:clear_children()
  for _, shape in ipairs(self.shapes) do
    shape.el = self:createShapeElement(surf, shape)
  end
end

local function setRectBox(ht, el, x, y, w, h)
  w = math.max(0, math.floor(w + 0.5))
  h = math.max(0, math.floor(h + 0.5))
  el:rebuild()
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h))
    :commence()
  el:set_absolute_position(ht.vec2(math.floor(x + 0.5), math.floor(y + 0.5)))
end

function Screenshot:updateSelectionVisuals(surf)
  local ht = self.ctx.ht
  local sel = self.sel
  if not surf then return end

  if not sel then
    setRectBox(ht, surf.scrimTop, 0, 0, surf.w, surf.h)
    setRectBox(ht, surf.scrimBottom, 0, 0, 0, 0)
    setRectBox(ht, surf.scrimLeft, 0, 0, 0, 0)
    setRectBox(ht, surf.scrimRight, 0, 0, 0, 0)
    setRectBox(ht, surf.borderEl, -10, -10, 0, 0)
    for _, hEl in ipairs(surf.handles or {}) do
      hEl:set_absolute_position(ht.vec2(-50, -50))
    end
    surf.sizePill:set_absolute_position(ht.vec2(-500, -500))
    return
  end

  local x, y, w, h = sel.x, sel.y, sel.w, sel.h
  setRectBox(ht, surf.scrimTop, 0, 0, surf.w, y)
  setRectBox(ht, surf.scrimBottom, 0, y + h, surf.w, math.max(0, surf.h - (y + h)))
  setRectBox(ht, surf.scrimLeft, 0, y, x, h)
  setRectBox(ht, surf.scrimRight, x + w, y, math.max(0, surf.w - (x + w)), h)

  -- Border wraps around the outside of the selected pixels.
  local bx = math.max(0, x - 2)
  local by = math.max(0, y - 2)
  local bw = math.min(surf.w - bx, w + 4)
  local bh = math.min(surf.h - by, h + 4)
  setRectBox(ht, surf.borderEl, bx, by, bw, bh)

  -- Corner resize handles
  if surf.handles and #surf.handles == 4 then
    local hs = 4
    local corners = {
      { bx - hs + 1,          by - hs + 1 },
      { bx + bw - hs - 1,     by - hs + 1 },
      { bx - hs + 1,          by + bh - hs - 1 },
      { bx + bw - hs - 1,     by + bh - hs - 1 },
    }
    for i, c in ipairs(corners) do
      surf.handles[i]:set_absolute_position(ht.vec2(clamp(c[1], 0, surf.w - 8), clamp(c[2], 0, surf.h - 8)))
    end
  end

  -- Dimension badge
  local prefix = (self.dragMode == "move" and "Move  ") or (self.dragMode == "resize" and "Resize  ") or ""
  local label = prefix .. string.format("%d x %d", w, h)
  surf.sizeTxt:rebuild():text(label):commence()
  local pillY = (y >= 34) and (y - 30) or (y + 8)
  local pillX = clamp(x, 8, math.max(8, surf.w - 130))
  surf.sizePill:set_absolute_position(ht.vec2(pillX, pillY))

  self:positionToolbars(surf)
end

function Screenshot:positionToolbars(surf)
  if not surf or not surf.annoBar or not surf.actionBar or not self.sel then return end
  local ht = self.ctx.ht
  local annoPos, actPos = Screenshot.placeToolbars(
    self.sel, surf.w, surf.h, surf.annoW, surf.annoH, surf.actW, surf.actH
  )
  surf.annoBar:set_absolute_position(ht.vec2(annoPos.x, annoPos.y))
  surf.actionBar:set_absolute_position(ht.vec2(actPos.x, actPos.y))
end

function Screenshot:showTip(surf, text, el)
  if not surf or not surf.tipPill or not text then return end
  local ht = self.ctx.ht
  local w = math.max(56, #text * 7 + 18)
  surf.tipPill:rebuild():size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, 24)):commence()
  surf.tipTxt:rebuild():text(text):commence()
  local pos = el and el:pos_from_parent(surf.stage)
  local sz = el and el:size()
  local tx = pos and sz and (pos.x + (sz.x - w) * 0.5) or (surf.w * 0.5 - w * 0.5)
  local ty = pos and (pos.y - 30) or 16
  if ty < 8 and pos and sz then ty = pos.y + sz.y + 6 end
  surf.tipPill:set_absolute_position(ht.vec2(clamp(math.floor(tx + 0.5), 8, math.max(8, surf.w - w - 8)), clamp(math.floor(ty + 0.5), 8, math.max(8, surf.h - 32))))
end

function Screenshot:hideTip(surf)
  if surf and surf.tipPill then
    surf.tipPill:set_absolute_position(self.ctx.ht.vec2(-500, -500))
  end
end

function Screenshot:clearToolbars(surf)
  if not surf then return end
  self:hideTip(surf)
  if surf.annoBar then
    pcall(function() surf.stage:remove_child(surf.annoBar) end)
    surf.annoBar = nil
  end
  if surf.actionBar then
    pcall(function() surf.stage:remove_child(surf.actionBar) end)
    surf.actionBar = nil
  end
end

function Screenshot:mountToolbars(surf)
  if not surf or not self.sel then return end
  self:clearToolbars(surf)

  local ht = self.ctx.ht
  local radius = theme.from(self.ctx)
  local bgCol = util.hex(ht, colors.bg)
  local bdCol = util.hex(ht, colors.border)

  -- 1) Icon annotation toolbar: Tools | Brush dots | Color swatches | Undo / Clear
  -- Width: 14 margin + (4*32 + 5 + 4*30 + 5 + 6*24 + 5 + 2*32) + 18*5 gap = 575
  local annoW, annoH = 575, 44
  surf.annoW, surf.annoH = annoW, annoH
  local annoBar = ht.RectangleBuilder.begin()
    :color(function() return bgCol end)
    :border_color(function() return bdCol end)
    :border_thickness(1)
    :rounding(radius)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, annoW, annoH))
    :commence()
  annoBar:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  annoBar:set_receives_mouse(true)
  annoBar:set_mouse_button(function() end)
  annoBar:set_mouse_move(function() end)

  local aRow = ht.RowLayoutBuilder.begin()
    :gap(5)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  aRow:set_margin(7)
  annoBar:add_child(aRow)

  local function tipHover(label)
    return function(enter, el)
      if enter then self:showTip(surf, label, el) else self:hideTip(surf) end
    end
  end

  for _, t in ipairs(TOOLS) do
    aRow:add_child(makeIconButton(ht, {
      icon = t.icon,
      width = 32,
      height = 30,
      rounding = radius,
      selected = self.tool == t.id,
      on_hover = tipHover(t.tip),
      on_click = function()
        self.tool = t.id
        self:mountToolbars(surf)
      end,
    }))
  end

  aRow:add_child(makeDivider(ht))

  -- Brush size dots
  for _, preset in ipairs(BRUSH_PRESETS) do
    aRow:add_child(makeIconButton(ht, {
      dot = preset.dot,
      width = 30,
      height = 30,
      rounding = radius,
      selected = self.brushSize == preset.size,
      on_hover = tipHover(tostring(preset.size) .. "px"),
      on_click = function()
        self.brushSize = preset.size
        self:mountToolbars(surf)
      end,
    }))
  end

  aRow:add_child(makeDivider(ht))

  -- Color swatches
  for _, cname in ipairs(COLOR_ORDER) do
    local swWrap = ht.NullBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 24, 30))
      :commence()
    local label = cname:gsub("^(%a)", string.upper)
    local sw = makeSwatch(ht, Screenshot.inkHex(cname), self.colorName == cname, function()
      self.colorName = cname
      self:mountToolbars(surf)
    end, tipHover(label))
    sw:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    sw:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
    swWrap:add_child(sw)
    aRow:add_child(swWrap)
  end

  aRow:add_child(makeDivider(ht))

  -- Undo & Clear
  aRow:add_child(makeIconButton(ht, {
    icon = "undo",
    width = 32,
    height = 30,
    rounding = radius,
    on_hover = tipHover("Undo (Ctrl+Z)"),
    on_click = function() self:undo() end,
  }))
  aRow:add_child(makeIconButton(ht, {
    icon = "trash",
    width = 32,
    height = 30,
    rounding = radius,
    on_hover = tipHover("Clear annotations"),
    on_click = function() self:clearAnnotations() end,
  }))

  surf.stage:add_child(annoBar)
  surf.annoBar = annoBar

  -- 2) Icon action bar: Save | Copy | Save & Copy | Reselect | Cancel
  -- Width: 14 margin + (36 + 36 + 56 + 5 + 36 + 36) + 5*5 gap = 244
  local actW, actH = 244, 44
  surf.actW, surf.actH = actW, actH
  local actionBar = ht.RectangleBuilder.begin()
    :color(function() return bgCol end)
    :border_color(function() return bdCol end)
    :border_thickness(1)
    :rounding(radius)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, actW, actH))
    :commence()
  actionBar:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  actionBar:set_receives_mouse(true)
  actionBar:set_mouse_button(function() end)
  actionBar:set_mouse_move(function() end)

  local actRow = ht.RowLayoutBuilder.begin()
    :gap(5)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  actRow:set_margin(7)
  actionBar:add_child(actRow)

  actRow:add_child(makeIconButton(ht, {
    icon = "save",
    width = 36,
    height = 30,
    rounding = radius,
    on_hover = tipHover("Save (Ctrl+S)"),
    on_click = function() self:finish("save") end,
  }))
  actRow:add_child(makeIconButton(ht, {
    icon = "copy",
    width = 36,
    height = 30,
    rounding = radius,
    on_hover = tipHover("Copy (Ctrl+C)"),
    on_click = function() self:finish("copy") end,
  }))
  actRow:add_child(makeIconButton(ht, {
    icons = { "save", "copy" },
    width = 56,
    height = 30,
    rounding = radius,
    primary = true,
    on_hover = tipHover("Save & Copy (Enter)"),
    on_click = function() self:finish("both") end,
  }))
  actRow:add_child(makeDivider(ht))
  actRow:add_child(makeIconButton(ht, {
    icon = "crop",
    width = 36,
    height = 30,
    rounding = radius,
    on_hover = tipHover("Reselect (R)"),
    on_click = function() self:resetSelection() end,
  }))
  actRow:add_child(makeIconButton(ht, {
    icon = "close",
    width = 36,
    height = 30,
    rounding = radius,
    danger = true,
    on_hover = tipHover("Cancel (Esc)"),
    on_click = function() self:cancel() end,
  }))

  surf.stage:add_child(actionBar)
  surf.actionBar = actionBar

  self:positionToolbars(surf)
end

function Screenshot:undo()
  if #self.shapes == 0 then return end
  local last = table.remove(self.shapes)
  if last and last.el and self.activeSurf and self.activeSurf.annoLayer then
    pcall(function() self.activeSurf.annoLayer:remove_child(last.el) end)
  end
end

function Screenshot:clearAnnotations()
  self.shapes = {}
  self.activeShape = nil
  if self.activeSurf and self.activeSurf.annoLayer then
    self.activeSurf.annoLayer:clear_children()
  end
end

function Screenshot:resetSelection()
  self:clearAnnotations()
  if self.activeSurf then
    self:clearToolbars(self.activeSurf)
    self.sel = nil
    self.state = "selecting"
    self.dragMode = nil
    self:updateSelectionVisuals(self.activeSurf)
    if self.activeSurf.hintPill then
      self.activeSurf.hintPill:set_absolute_position(hintPos(self.activeSurf))
    end
  end
  self.activeSurf = nil
end



function Screenshot:exportImage(mode)
  local surf = self.activeSurf
  local sel = self.sel
  if not surf or not sel then return nil, "No region selected." end
  if not render then return nil, "screenshot_render helper is not loaded." end

  local save = (mode == "save" or mode == "both")
  local copy = (mode == "copy" or mode == "both")

  local outPath
  local cleanupOut = false
  if save then
    local cfg = self:cfg()
    local dir = Screenshot.resolveDir(cfg.dir)
    os.execute("mkdir -p " .. util.shellQuote(dir))
    outPath = Screenshot.buildFilename(dir, nil, cfg.filename_format)
  else
    outPath = string.format("/tmp/ht-screenshot-export-%d.png", os.time())
    cleanupOut = true
  end

  local ok, err = render.composite(
    surf.capturePath, outPath,
    sel.x, sel.y, sel.w, sel.h,
    surf.w, surf.h,
    self.shapes
  )
  if not ok then
    if cleanupOut then os.remove(outPath) end
    return nil, err or "Failed to render screenshot."
  end

  if copy then
    -- wl-copy forks to background to serve clipboard requests; remove temp file after reading.
    local q = util.shellQuote(outPath)
    if cleanupOut then
      os.execute("wl-copy -t image/png < " .. q .. " && rm -f " .. q)
    else
      os.execute("wl-copy -t image/png < " .. q)
    end
  end

  return { saved = save and outPath or nil, copied = copy }
end

function Screenshot:finish(mode)
  if not self.active then return end
  local res, err = self:exportImage(mode)
  self:cancel()
  if not res then
    util.log("error", "screenshot export failed: %s", tostring(err))
    if self.app and self.app.notify then
      self.app:notify("Screenshot failed", tostring(err))
    end
    return
  end
  if self.app and self.app.notify then
    if res.saved and res.copied then
      self.app:notify("Screenshot saved & copied", res.saved)
    elseif res.saved then
      self.app:notify("Screenshot saved", res.saved)
    elseif res.copied then
      self.app:notify("Screenshot copied", "Copied to clipboard")
    end
  end
end

function Screenshot:cancel()
  if not self.active and #self.surfaces == 0 then return end
  self.active = false
  self.state = "idle"
  self.dragMode = nil
  self.dragOrigin = nil
  self.moveStart = nil
  self.resizeStart = nil
  self.activeShape = nil
  self.shapes = {}
  self.sel = nil
  self.activeSurf = nil
  self.shiftDown = false
  self.ctrlDown = false

  for _, surf in ipairs(self.surfaces) do
    for _, conn in ipairs(surf.conns or {}) do
      pcall(function() conn:disconnect() end)
    end
    pcall(function() surf.win:close() end)
  end
  self.surfaces = {}

  for _, p in ipairs(self.tmpFiles) do
    os.remove(p)
  end
  self.tmpFiles = {}
end

function Screenshot:handlePointerMove(surf, pos)
  if not self.active or not self.dragMode then return end
  if self.activeSurf and self.activeSurf ~= surf then return end
  local x = clamp(pos.x, 0, surf.w)
  local y = clamp(pos.y, 0, surf.h)

  if self.dragMode == "select" and self.dragOrigin then
    self.sel = Screenshot.normalizeRect(self.dragOrigin.x, self.dragOrigin.y, x, y, surf.w, surf.h)
    self:updateSelectionVisuals(surf)
  elseif self.dragMode == "move" and self.moveStart then
    local dx = x - self.moveStart.mx
    local dy = y - self.moveStart.my
    self.sel = Screenshot.moveRect(self.moveStart.rect, dx, dy, surf.w, surf.h)
    self:updateSelectionVisuals(surf)
  elseif self.dragMode == "resize" and self.resizeStart then
    local dx = x - self.resizeStart.mx
    local dy = y - self.resizeStart.my
    self.sel = Screenshot.resizeRect(self.resizeStart.rect, self.resizeStart.edges, dx, dy, surf.w, surf.h)
    self:updateSelectionVisuals(surf)
  elseif self.dragMode == "draw" and self.activeShape then
    local s = self.activeShape
    if s.kind == "draw" then
      local last = s.points[#s.points]
      local dx = x - last[1]
      local dy = y - last[2]
      if dx * dx + dy * dy >= 9 then
        s.points[#s.points + 1] = { x, y }
        self:updateShapeElement(surf, s, s.el)
      end
    else
      s.x2, s.y2 = x, y
      self:updateShapeElement(surf, s, s.el)
    end
  end
end

function Screenshot:handlePointerButton(surf, btn, down, pos)
  if not self.active or btn ~= 1 then return end
  local x = clamp(pos.x, 0, surf.w)
  local y = clamp(pos.y, 0, surf.h)

  if down then
    if self.state == "selecting" then
      self.activeSurf = surf
      self.dragMode = "select"
      self.dragOrigin = { x = x, y = y }
      self.sel = { x = math.floor(x + 0.5), y = math.floor(y + 0.5), w = 1, h = 1 }
      if surf.hintPill then surf.hintPill:set_absolute_position(self.ctx.ht.vec2(-1000, -1000)) end
      self:updateSelectionVisuals(surf)
    elseif self.state == "editing" and surf == self.activeSurf and self.sel then
      if self.shiftDown then
        local mode, edges = Screenshot.hitTestSelection(self.sel, x, y)
        local snap = { x = self.sel.x, y = self.sel.y, w = self.sel.w, h = self.sel.h }
        if mode == "resize" and edges then
          self.dragMode = "resize"
          self.resizeStart = { mx = x, my = y, edges = edges, rect = snap }
        else
          self.dragMode = "move"
          self.moveStart = { mx = x, my = y, rect = snap }
        end
        self:updateSelectionVisuals(surf)
      else
        self.dragMode = "draw"
        local shape = {
          kind = self.tool,
          color = self:inkColor(),
          size = self.brushSize,
          x1 = x, y1 = y, x2 = x, y2 = y,
          points = (self.tool == "draw") and { { x, y } } or nil,
        }
        shape.el = self:createShapeElement(surf, shape)
        self.activeShape = shape
      end
    end
  else
    if self.dragMode == "select" then
      self.dragMode = nil
      self.dragOrigin = nil
      if self.sel and self.sel.w >= 8 and self.sel.h >= 8 then
        self.state = "editing"
        self:updateSelectionVisuals(surf)
        self:mountToolbars(surf)
      else
        self.sel = nil
        self.activeSurf = nil
        self:updateSelectionVisuals(surf)
        if surf.hintPill then surf.hintPill:set_absolute_position(hintPos(surf)) end
      end
    elseif self.dragMode == "move" then
      self.dragMode = nil
      self.moveStart = nil
      self:updateSelectionVisuals(surf)
    elseif self.dragMode == "resize" then
      self.dragMode = nil
      self.resizeStart = nil
      self:updateSelectionVisuals(surf)
    elseif self.dragMode == "draw" then
      self.dragMode = nil
      if self.activeShape then
        self.shapes[#self.shapes + 1] = self.activeShape
        self.activeShape = nil
      end
    end
  end
end

function Screenshot:handleKey(surf, ev)
  local ht = self.ctx.ht
  local sym = ev.xkb_keysym
  local mods = ev.modifiers or 0

  if sym == KEY_SHIFT_L or sym == KEY_SHIFT_R then
    self.shiftDown = ev.down == true
    return
  end
  if sym == KEY_CTRL_L or sym == KEY_CTRL_R then
    self.ctrlDown = ev.down == true
    return
  end

  if ht.HT_MODIFIER_SHIFT and (mods & ht.HT_MODIFIER_SHIFT) ~= 0 then
    self.shiftDown = true
  end

  if not ev.down then return end

  if sym == KEY_ESCAPE then
    self:cancel()
    return
  end

  if sym == KEY_RETURN or sym == KEY_KP_ENTER then
    if self.state == "selecting" then
      self.activeSurf = surf
      self.sel = { x = 0, y = 0, w = surf.w, h = surf.h }
      self.state = "editing"
      if surf.hintPill then surf.hintPill:set_absolute_position(ht.vec2(-1000, -1000)) end
      self:updateSelectionVisuals(surf)
      self:mountToolbars(surf)
    elseif self.state == "editing" then
      self:finish("both")
    end
    return
  end

  local ctrl = self.ctrlDown or (ht.HT_MODIFIER_CTRL and (mods & ht.HT_MODIFIER_CTRL) ~= 0)
  local ch = ev.utf8 and ev.utf8:lower() or ""

  if ctrl and ch == "z" then
    self:undo()
    return
  elseif ctrl and ch == "s" and self.state == "editing" then
    self:finish("save")
    return
  elseif ctrl and ch == "c" and self.state == "editing" then
    self:finish("copy")
    return
  end

  if self.state == "editing" and self.activeSurf then
    if ch == "1" then self.tool = "draw"; self:mountToolbars(self.activeSurf)
    elseif ch == "2" then self.tool = "line"; self:mountToolbars(self.activeSurf)
    elseif ch == "3" then self.tool = "box"; self:mountToolbars(self.activeSurf)
    elseif ch == "4" then self.tool = "circle"; self:mountToolbars(self.activeSurf)
    elseif ch == "r" then self:resetSelection()
    end
  end
end

function Screenshot:buildSurface(output, port, capturePath, monInfo)
  local ht = self.ctx.ht
  local w = (monInfo and monInfo.w) or 1920
  local h = (monInfo and monInfo.h) or 1080
  if (not monInfo) and render then
    local iw, ih = render.image_size(capturePath)
    if iw and ih then w, h = iw, ih end
  end

  local win = assert(ht.WindowBuilder.begin()
    :type(ht.HT_WINDOW_LAYER)
    :app_title("ht-screenshot")
    :app_class("ht-screenshot")
    :preferred_output(output)
    :preferred_size(ht.vec2(0, 0))
    :layer(LAYER_OVERLAY)
    :anchor(ANCHOR_ALL)
    :exclusive_zone(-1)
    :kb_interactive(1)
    :commence())

  local stage = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  win:root():add_child(stage)

  -- 1. Frozen screenshot image
  local img = ht.ImageBuilder.begin()
    :path(capturePath)
    :fit_mode(ht.IMAGE_FIT_MODE_STRETCH or 0)
    :sync(true)
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  stage:add_child(img)

  -- 2. Four dimming scrims around selection
  local scrimCol = util.hex(ht, colors.scrim)
  local function makeScrim(initW, initH)
    local r = ht.RectangleBuilder.begin()
      :color(function() return scrimCol end)
      :border_thickness(0)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, initW, initH))
      :commence()
    r:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    r:set_absolute_position(ht.vec2(0, 0))
    stage:add_child(r)
    return r
  end
  local scrimTop = makeScrim(w, h)
  local scrimBottom = makeScrim(0, 0)
  local scrimLeft = makeScrim(0, 0)
  local scrimRight = makeScrim(0, 0)

  -- 3. Annotation layer
  local annoLayer = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  stage:add_child(annoLayer)

  -- 4. Selection border
  local transparent = util.hex(ht, colors.transparent)
  local accentCol = util.hex(ht, colors.accent)
  local borderEl = ht.RectangleBuilder.begin()
    :color(function() return transparent end)
    :border_color(function() return accentCol end)
    :border_thickness(2)
    :rounding(0)
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 0, 0))
    :commence()
  borderEl:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  borderEl:set_absolute_position(ht.vec2(-10, -10))
  stage:add_child(borderEl)

  local handles = {}
  local handleBorder = util.hex(ht, colors.fg)
  for i = 1, 4 do
    local hEl = ht.RectangleBuilder.begin()
      :color(function() return accentCol end)
      :border_color(function() return handleBorder end)
      :border_thickness(1)
      :rounding(2)
      :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 8, 8))
      :commence()
    hEl:set_position_mode(ht.HT_POSITION_ABSOLUTE)
    hEl:set_absolute_position(ht.vec2(-50, -50))
    stage:add_child(hEl)
    handles[i] = hEl
  end

  -- 5. Dimension badge
  local pillBg = util.hex(ht, colors.bg)
  local pillBd = util.hex(ht, colors.border)
  local fgCol = util.hex(ht, colors.fg)
  local sizePill = ht.RectangleBuilder.begin()
    :color(function() return pillBg end)
    :border_color(function() return pillBd end)
    :border_thickness(1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 120, 24))
    :commence()
  sizePill:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  sizePill:set_absolute_position(ht.vec2(-500, -500))
  local sizeTxt = ht.TextBuilder.begin()
    :text("")
    :color(function() return fgCol end)
    :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, 11))
    :commence()
  sizeTxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  sizeTxt:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  sizePill:add_child(sizeTxt)
  stage:add_child(sizePill)

  -- 6. Hint pill (shown while selecting)
  local hintPill = ht.RectangleBuilder.begin()
    :color(function() return pillBg end)
    :border_color(function() return pillBd end)
    :border_thickness(1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 500, 32))
    :commence()
  hintPill:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  local hintTxt = ht.TextBuilder.begin()
    :text("Drag to select  ·  Shift+drag edge to resize / inside to move  ·  Enter = full  ·  Esc = cancel")
    :color(function() return fgCol end)
    :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, 12))
    :commence()
  hintTxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  hintTxt:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  hintPill:add_child(hintTxt)

  -- 6b. Hover tooltip pill (never uses native set_tooltip)
  local tipPill = ht.RectangleBuilder.begin()
    :color(function() return pillBg end)
    :border_color(function() return pillBd end)
    :border_thickness(1)
    :rounding(theme.from(self.ctx))
    :size(ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 100, 24))
    :commence()
  tipPill:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  tipPill:set_absolute_position(ht.vec2(-500, -500))
  local tipTxt = ht.TextBuilder.begin()
    :text("")
    :color(function() return fgCol end)
    :font_size(ht.font_size(ht.HT_FONT_ABSOLUTE, 11))
    :commence()
  tipTxt:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  tipTxt:set_position_flag(ht.HT_POSITION_FLAG_CENTER, true)
  tipPill:add_child(tipTxt)

  -- 7. Fullscreen mouse hit layer (sits below floating toolbars)
  local hitLayer = ht.NullBuilder.begin()
    :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
    :commence()
  hitLayer:set_receives_mouse(true)
  stage:add_child(hitLayer)
  stage:add_child(hintPill)
  stage:add_child(tipPill)

  local surf = {
    ht = ht,
    win = win,
    output = output,
    port = port,
    capturePath = capturePath,
    w = w,
    h = h,
    stage = stage,
    scrimTop = scrimTop,
    scrimBottom = scrimBottom,
    scrimLeft = scrimLeft,
    scrimRight = scrimRight,
    annoLayer = annoLayer,
    borderEl = borderEl,
    handles = handles,
    sizePill = sizePill,
    sizeTxt = sizeTxt,
    hintPill = hintPill,
    tipPill = tipPill,
    tipTxt = tipTxt,
    hitLayer = hitLayer,
    lastPos = { x = 0, y = 0 },
    conns = {},
  }
  hintPill:set_absolute_position(hintPos(surf))

  hitLayer:set_mouse_move(function(p)
    surf.lastPos = { x = p.x, y = p.y }
    self:handlePointerMove(surf, p)
  end)
  hitLayer:set_mouse_button(function(btn, down)
    self:handlePointerButton(surf, btn, down, surf.lastPos)
  end)

  surf.conns[#surf.conns + 1] = win:on_keyboard_key(function(ev)
    self:handleKey(surf, ev)
  end)
  surf.conns[#surf.conns + 1] = win:on_layer_closed(function()
    if self.active then self:cancel() end
  end)
  surf.conns[#surf.conns + 1] = output:on_removed(function()
    if self.active then self:cancel() end
  end)

  win:open()
  return surf
end

function Screenshot:start()
  if self.active then return false end
  if self.app and self.app.isLocked and self.app.isLocked() then return false end
  if self.app and self.app.panel then self.app.panel:close() end

  local backend = self.ctx.backend
  local outputs = backend:get_outputs()
  if not outputs or #outputs == 0 then
    util.log("warn", "screenshot: no active outputs")
    return false
  end

  local cfg = self:cfg()
  self.brushSize = tonumber(cfg.brush_size) or 4
  self.colorName = Screenshot.INKS[cfg.color] and cfg.color or "red"
  self.tool = "draw"
  self.shapes = {}
  self.activeShape = nil
  self.sel = nil
  self.activeSurf = nil
  self.state = "selecting"
  self.shiftDown = false
  self.ctrlDown = false

  if not render or not render.capture_output then
    util.log("error", "screenshot: screenshot_render.capture_output unavailable")
    if self.app and self.app.notify then
      self.app:notify("Screenshot failed", "Native screencopy helper is not loaded.")
    end
    return false
  end

  local monitors = queryMonitors()
  local stamp = string.format("%d-%d", os.time(), math.random(1000, 9999))
  local captures = {}

  for i, output in ipairs(outputs) do
    local port = output:port()
    local tmp = string.format("/tmp/ht-screenshot-%s-%d.png", stamp, i)
    captures[i] = { output = output, port = port, path = tmp }
    self.tmpFiles[#self.tmpFiles + 1] = tmp
    local ok, err = render.capture_output(port, tmp)
    if not ok then
      util.log("error", "screenshot: capture_output failed for %s: %s", port, tostring(err))
    end
  end

  self.active = true
  for _, cap in ipairs(captures) do
    if fileExists(cap.path) then
      local ok, surf = pcall(function()
        return self:buildSurface(cap.output, cap.port, cap.path, monitors[cap.port])
      end)
      if ok and surf then
        self.surfaces[#self.surfaces + 1] = surf
      else
        util.log("error", "screenshot overlay on %s: %s", cap.port, tostring(surf))
      end
    else
      util.log("error", "screenshot: grim failed for output %s", cap.port)
    end
  end

  if #self.surfaces == 0 then
    self:cancel()
    if self.app and self.app.notify then
      self.app:notify("Screenshot failed", "Could not capture screen.")
    end
    return false
  end

  return true
end

-- Headless capture for agents/scripts (no overlay, no grim).
-- opts: { mode = "focused"|"output"|"window"|"region", output = "eDP-1",
--         region = {x, y, w, h}, out = "/path.png", copy = false }
function Screenshot.captureHeadless(opts)
  opts = opts or {}
  if not render or not render.capture_output then
    return nil, "screenshot_render.capture_output unavailable"
  end

  local mode = opts.mode or (opts.output and "output") or (opts.region and "region") or "focused"
  local outPath = opts.out
  if not outPath or outPath == "" then
    local dir = Screenshot.resolveDir(opts.dir)
    os.execute("mkdir -p " .. util.shellQuote(dir))
    outPath = Screenshot.buildFilename(dir, nil, opts.filename_format)
  end
  local parent = outPath:match("^(.*)/[^/]+$")
  if parent and parent ~= "" then os.execute("mkdir -p " .. util.shellQuote(parent)) end

  local targetPort = opts.output
  local crop = opts.region

  if mode == "focused" or mode == "window" then
    local out = util.capture("hyprctl monitors -j 2>/dev/null")
    for block in out:gmatch("%{[^{}]-%}") do
      if block:match('"focused"%s*:%s*true') then
        targetPort = block:match('"name"%s*:%s*"([^"]+)"')
        break
      end
    end
  end

  if mode == "window" then
    local wout = util.capture("hyprctl activewindow -j 2>/dev/null")
    local ax, ay = wout:match('"at"%s*:%s*%[%s*(-?%d+)%s*,%s*(-?%d+)%s*%]')
    local sw, sh = wout:match('"size"%s*:%s*%[%s*(%d+)%s*,%s*(%d+)%s*%]')
    if not (ax and ay and sw and sh) then
      return nil, "no active window found"
    end
    crop = { tonumber(ax), tonumber(ay), tonumber(sw), tonumber(sh) }
  end

  if crop then
    local tmp = string.format("/tmp/ht-screenshot-raw-%d.png", os.time())
    local ok, err = render.capture_output(targetPort, tmp)
    if not ok then os.remove(tmp); return nil, err end
    local iw, ih = render.image_size(tmp)
    local cok, cerr = render.composite(tmp, outPath, crop[1], crop[2], crop[3], crop[4], iw, ih, nil)
    os.remove(tmp)
    if not cok then return nil, cerr end
  else
    local ok, err = render.capture_output(targetPort, outPath)
    if not ok then return nil, err end
  end

  if opts.copy then
    os.execute("wl-copy -t image/png < " .. util.shellQuote(outPath))
  end
  return outPath
end

return Screenshot
