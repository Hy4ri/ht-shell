local default = require("palettes.default")
local Palette = require("lib.wallpaper_palette")
local Process = require("lib.process")

local function sample(r, g, b)
  return string.char(r, g, b):rep(96 * 96)
end
local function luminance(hex)
  local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)")
  local function lin(v)
    v = tonumber(v, 16) / 255
    return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
end
local function contrast(a, b)
  a, b = luminance(a) + 0.05, luminance(b) + 0.05
  return math.max(a, b) / math.min(a, b)
end

local red = assert(Palette.fromSample(sample(255, 0, 0)))
local gray = assert(Palette.fromSample(sample(127, 127, 127)))
assert(red.bg ~= default.bg and red.accent ~= default.accent)
for key in pairs(default) do
  assert(gray[key] and red[key])
end
do
  local r, g, b = gray.accent:match("^#(%x%x)(%x%x)(%x%x)$")
  assert(r == g and g == b, "monochrome wallpaper should stay neutral gray, got " .. gray.accent)
  assert(contrast(gray.accent, gray.bg) >= 4.5)
end
assert(red.danger == default.danger and red.success == default.success)
assert(contrast(red.on_accent, red.accent) >= 4.5, "on_accent must contrast with accent")
assert(contrast(gray.on_accent, gray.accent) >= 4.5, "gray on_accent must contrast with gray accent")
assert(not Palette.fromSample("") and not Palette.fromSample(nil))

-- Vivid pop-accent: red nebula ridge over dominant dark blue space picks red.
do
  local px = {}
  for idx = 0, 96 * 96 - 1 do
    if idx < 96 * 96 - 700 then
      px[idx + 1] = string.char(0, 57, 91)
    else
      px[idx + 1] = string.char(220, 20, 20)
    end
  end
  local popTheme = assert(Palette.fromSample(table.concat(px), "tonal"))
  local r, g, b = popTheme.accent:match("#(%x%x)(%x%x)(%x%x)")
  assert(tonumber(r, 16) > tonumber(b, 16) + 80, "expected red pop-accent, got " .. popTheme.accent)
end

-- Cool-backdrop suppression: warm/pink interior over blue sky picks pink/magenta.
do
  local px = {}
  for idx = 0, 96 * 96 - 1 do
    local x, y = idx % 96, idx // 96
    if x >= 38 and x < 58 and y >= 38 and y < 58 then
      px[idx + 1] = string.char(175, 115, 165)
    else
      px[idx + 1] = string.char(75, 120, 165)
    end
  end
  local cherryTheme = assert(Palette.fromSample(table.concat(px), "tonal"))
  local r, g, b = cherryTheme.accent:match("#(%x%x)(%x%x)(%x%x)")
  assert(tonumber(r, 16) > tonumber(g, 16) + 40, "expected pink/magenta accent over blue sky, got " .. cherryTheme.accent)
end
local backgrounds = {}
for _, variant in ipairs({"tonal", "vibrant", "neutral", "muted"}) do
  local theme = assert(Palette.fromSample(sample(255, 0, 0), variant))
  assert(not backgrounds[theme.bg], "variant should be visually distinct")
  backgrounds[theme.bg] = true
  local minBg = variant == "muted" and 4.5 or 3.0
  assert(contrast(theme.accent, theme.bg) >= minBg)
  if variant == "muted" then
    assert(contrast(theme.accent, theme.surface) >= 4.5)
    assert(contrast(theme.accent, theme.pressed) >= 3)
  end
end
local _, materialSeed = Palette.fromSample(sample(255, 0, 0), "m3")
assert(materialSeed == "#ff0000")

-- A tiny, dim colored mark on black still supplies a saturated red, not gray.
local dimRed = string.char(0, 0, 0):rep(96 * 96 - 12) .. string.char(42, 3, 4):rep(12)
local last = {}
for _, variant in ipairs({"tonal", "vibrant", "neutral", "muted"}) do
  local theme = Palette.fromSample(dimRed, variant)
  local r, g, b = theme.accent:match("#(%x%x)(%x%x)(%x%x)")
  assert(tonumber(r,16) - math.max(tonumber(g,16), tonumber(b,16)) >= 46, theme.accent)
  assert(not last[theme.accent], theme.accent)
  last[theme.accent] = true
end
local _, dimSeed = Palette.fromSample(dimRed, "m3")
assert(dimSeed == "#ff1218", dimSeed)
for r = 0, 255, 51 do
  for g = 0, 255, 51 do
    for b = 0, 255, 51 do
      local theme = Palette.fromSample(sample(r, g, b))
      for _, bg in ipairs({ theme.bg, theme.surface, theme.hover, theme.pressed, theme.accent_bg }) do
        assert(contrast(theme.fg, bg) >= 4.5)
      end
      assert(contrast(theme.fg_muted, theme.bg) >= 4.5)
      if r ~= g or r ~= b then
        assert(contrast(theme.accent, theme.bg) >= 3.0)
      end
    end
  end
end

local function wp(path) return { spec = { path = path } } end
assert(Palette.source({ A = wp(nil), B = wp("first"), C = wp("second") }) == "first")
assert(Palette.source({ A = wp(nil) }) == nil)

local jobs, published = {}, {}
local run = Process.run
Process.run = function(_, argv, opts, cb)
  assert(opts.max_output == (argv[1] == "node" and 1024 or 96 * 96 * 3))
  local job = { path = argv[5], seed = argv[3], done = cb }
  jobs[#jobs + 1] = job
  return function() job.cancelled = true end
end
local sync = Palette.new({}, function(path, variant, theme, warning)
  published[#published + 1] = { path = path, variant = variant, theme = theme, warning = warning }
end)
sync(false)
sync(nil)
assert(#published == 1 and published[1].warning and #jobs == 0)
sync("a.png")
sync("a.png")
sync("b.png")
assert(#jobs == 2 and jobs[1].cancelled and jobs[2].path == "b.png")
jobs[2].done(sample(255, 0, 0))
assert(published[2].theme.accent == red.accent and not published[2].warning)
sync("invalid.png")
jobs[3].done(nil)
assert(published[3].warning and not published[3].theme)
sync("c.png")
sync(false)
assert(jobs[4].cancelled and #published == 3)
sync("variant.png", "m3")
jobs[5].done(sample(255, 0, 0))
assert(jobs[6].seed == "#ff0000")
sync("variant.png", "muted")
assert(jobs[6].cancelled and #jobs == 7)
jobs[7].done(sample(255, 0, 0))
assert(published[4].variant == "muted")
sync("variant.png", "m3")
jobs[8].done(sample(255, 0, 0))
jobs[9].done(nil)
assert(published[5].warning:find("Node.js", 1, true))
Process.run = run

-- Optional real subprocess check, with the real timer runner pumped headlessly.
local fixture = os.getenv("HT_PALETTE_TEST_IMAGE")
if fixture then
  local timers = {}
  local done, theme, warning
  local sampleFile = Palette.new({
    add_timer = function(_, _, fn) timers[#timers + 1] = fn end,
  }, function(_, _, result, err) done, theme, warning = true, result, err end)
  sampleFile(fixture, os.getenv("HT_PALETTE_TEST_VARIANT"))
  for _ = 1, 700 do
    if done then break end
    assert(table.remove(timers, 1))()
    if not done then os.execute("sleep 0.01") end
  end
  assert(done and theme and not warning, warning or "timed out")
  local minBg = os.getenv("HT_PALETTE_TEST_VARIANT") == "muted" and 4.5 or 3.0
  assert(contrast(theme.accent, theme.bg) >= minBg)
  print(("wallpaper sample: bg %s, accent %s"):format(theme.bg, theme.accent))
end
print("wallpaper palette: ok")
