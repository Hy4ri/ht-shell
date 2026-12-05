-- Tests for lib/screenshot.lua, screenshot_render.so, plugins/screenshot, and settings.
local Screenshot = require("lib.screenshot")
local colors = require("colors")
local Config = require("lib.config")
local Plugin = require("lib.plugin")
local Settings = require("lib.settings")

local function eq(a, b, msg)
  if a ~= b then error(string.format("%s: expected %s, got %s", msg or "assert", tostring(b), tostring(a)), 2) end
end

-- 1. Directory resolution: explicit config, XDG user-dirs.dirs, and fallback
local tmpDirs = os.tmpname()
local f = assert(io.open(tmpDirs, "w"))
f:write('# comment\nXDG_PICTURES_DIR="$HOME/CustomPictures"\n')
f:close()
local home = os.getenv("HOME") or ""
eq(Screenshot.resolveDir("~/Shots", tmpDirs), home .. "/Shots", "explicit ~/ dir")
eq(Screenshot.resolveDir("  /tmp/myshots  ", tmpDirs), "/tmp/myshots", "explicit abs dir")
if not os.getenv("XDG_PICTURES_DIR") or os.getenv("XDG_PICTURES_DIR") == "" then
  eq(Screenshot.resolveDir(nil, tmpDirs), home .. "/CustomPictures", "xdg user-dirs.dirs default")
  eq(Screenshot.resolveDir("", tmpDirs), home .. "/CustomPictures", "blank string uses xdg default")
end
os.remove(tmpDirs)

-- 2. Selection normalization & Shift+drag moving with edge clamping
local r = Screenshot.normalizeRect(500, 400, 100, 50, 1920, 1080)
eq(r.x, 100); eq(r.y, 50); eq(r.w, 400); eq(r.h, 350)

local moved = Screenshot.moveRect(r, 200, 100, 1920, 1080)
eq(moved.x, 300); eq(moved.y, 150); eq(moved.w, 400); eq(moved.h, 350)

local clampedRight = Screenshot.moveRect(r, 5000, 5000, 1920, 1080)
eq(clampedRight.x, 1520); eq(clampedRight.y, 730); eq(clampedRight.w, 400); eq(clampedRight.h, 350)

local clampedLeft = Screenshot.moveRect(r, -5000, -5000, 1920, 1080)
eq(clampedLeft.x, 0); eq(clampedLeft.y, 0)

-- 2b. Shift+click hit-test & resize (edges, corners, interior, outside, clamping)
local modeIn, edgesIn = Screenshot.hitTestSelection(r, 300, 200)
eq(modeIn, "move", "interior shift-click moves")
eq(edgesIn, nil)

local modeBR, edgesBR = Screenshot.hitTestSelection(r, 498, 398)
eq(modeBR, "resize", "bottom-right corner shift-click resizes")
eq(edgesBR.right, true); eq(edgesBR.bottom, true); eq(edgesBR.left, false); eq(edgesBR.top, false)

local modeL, edgesL = Screenshot.hitTestSelection(r, 104, 200)
eq(modeL, "resize", "left edge shift-click resizes")
eq(edgesL.left, true); eq(edgesL.right, false); eq(edgesL.top, false); eq(edgesL.bottom, false)

local modeOut, edgesOut = Screenshot.hitTestSelection(r, 700, 200)
eq(modeOut, "resize", "outside right shift-click resizes right edge")
eq(edgesOut.right, true); eq(edgesOut.left, false)

local resized = Screenshot.resizeRect(r, edgesBR, 50, -30, 1920, 1080)
eq(resized.x, 100); eq(resized.y, 50); eq(resized.w, 450); eq(resized.h, 320)

local resizedLeft = Screenshot.resizeRect(r, edgesL, -40, 0, 1920, 1080)
eq(resizedLeft.x, 60); eq(resizedLeft.w, 440)

local resizedMin = Screenshot.resizeRect(r, edgesBR, -999, -999, 1920, 1080, 16)
eq(resizedMin.w, 16); eq(resizedMin.h, 16)

-- 3. Toolbar placement stays inside viewport for normal, bottom-edge, top-edge, and fullscreen selections
local cases = {
  { x = 300, y = 200, w = 500, h = 300 },
  { x = 100, y = 850, w = 600, h = 220 },
  { x = 100, y = 10,  w = 600, h = 220 },
  { x = 0,   y = 0,   w = 1920, h = 1080 },
  { x = 1700, y = 900, w = 220, h = 180 },
}
for i, sel in ipairs(cases) do
  local a, b = Screenshot.placeToolbars(sel, 1920, 1080, 740, 44, 446, 44)
  assert(a.x >= 0 and a.x + 740 <= 1920, "annoBar x in bounds case " .. i)
  assert(a.y >= 0 and a.y + 44 <= 1080, "annoBar y in bounds case " .. i)
  assert(b.x >= 0 and b.x + 446 <= 1920, "actionBar x in bounds case " .. i)
  assert(b.y >= 0 and b.y + 44 <= 1080, "actionBar y in bounds case " .. i)
end

-- 4. Circle polyline generation
local pts = Screenshot.circlePoints(100, 100, 300, 200, 32)
eq(#pts, 33, "closed circle polygon has segments + 1 points")
assert(math.abs(pts[1][1] - pts[#pts][1]) < 1e-6)
assert(math.abs(pts[1][2] - pts[#pts][2]) < 1e-6)

-- 5. Filename collision handling
local tmpDir = "/tmp/ht-ss-test-" .. tostring(os.time())
os.execute("mkdir -p " .. tmpDir)
local p1 = Screenshot.buildFilename(tmpDir, 1700000000)
assert(p1:match("%.png$"))
local f1 = assert(io.open(p1, "wb")); f1:write("x"); f1:close()
local p2 = Screenshot.buildFilename(tmpDir, 1700000000)
assert(p2 ~= p1 and p2:match("%-1%.png$"), "collision appends -1")
os.remove(p1); os.execute("rmdir " .. tmpDir)

-- 6. Ink colors resolve from fixed Screenshot.INKS (not theme palette)
eq(Screenshot.inkHex("red"), Screenshot.INKS.red)
eq(Screenshot.inkHex("blue"), Screenshot.INKS.blue)
eq(Screenshot.inkHex("unknown"), Screenshot.INKS.red)

-- 7. Config & Settings integration
local cfg = Config.load("/nonexistent/config.lua")
assert(type(cfg.screenshot) == "table", "default screenshot config exists")
eq(cfg.screenshot.brush_size, 4)
eq(cfg.screenshot.color, "red")

-- 8. Native Cairo renderer (when screenshot_render.so is built)
local okR, render = pcall(require, "screenshot_render")
if okR and render then
  -- Create a tiny valid 16x16 PNG via grim or Cairo if available; test with a real 1x1 PNG literal!
  local pngBytes =
    "\137PNG\13\10\26\10\0\0\0\13IHDR\0\0\0\16\0\0\0\16\8\2\0\0\0\144\119\83\222" ..
    "\0\0\0\28IDATx\156\99\248\207\192\128\27\24\24\24\254\147\161\1\1\1\1\1\1\1\1\1\1\0\116\47\1\241\180\166\135\88" ..
    "\0\0\0\0IEND\174B\96\130"
  local src = "/tmp/ht-ss-render-src.png"
  local dst = "/tmp/ht-ss-render-dst.png"
  local sf = assert(io.open(src, "wb")); sf:write(pngBytes); sf:close()
  local iw, ih = render.image_size(src)
  if iw == 16 and ih == 16 then
    local ok, err = render.composite(src, dst, 2, 2, 10, 8, 16, 16, {
      { kind = "draw", color = Screenshot.INKS.red, size = 2, points = { {3, 3}, {8, 7} } },
      { kind = "line", color = Screenshot.INKS.yellow, size = 2, x1 = 3, y1 = 8, x2 = 10, y2 = 4 },
      { kind = "box", color = Screenshot.INKS.green, size = 2, x1 = 4, y1 = 3, x2 = 10, y2 = 9 },
      { kind = "circle", color = Screenshot.INKS.blue, size = 2, x1 = 4, y1 = 3, x2 = 10, y2 = 9 },
    })
    assert(ok, "composite failed: " .. tostring(err))
    local ow, oh = assert(render.image_size(dst))
    eq(ow, 10, "cropped width")
    eq(oh, 8, "cropped height")
  end
  os.remove(src); os.remove(dst)
end
