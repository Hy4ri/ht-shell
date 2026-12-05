-- Headless wallpaper accent sampler. The shell owns the palette and its lifecycle.
local defaults = require("palettes.default")
local Process = require("lib.process")

local M = {
  variants = {
    -- name, label, surface tint, selection fill, accent saturation
    {"tonal", "Tonal", 0.07, 0.19, 0.90},
    {"vibrant", "Vibrant", 0.10, 0.25, 1.00},
    {"neutral", "Neutral", 0.02, 0.12, 0.74},
    {"muted", "Muted", 0.05, 0.15, 0.54},
    {"m3", "M3"},
  },
}
local variants = {}
for _, variant in ipairs(M.variants) do variants[variant[1]] = variant end

function M.variant(id)
  return variants[id] and id or "tonal"
end

local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./lib/"
local SIZE = 96
local BYTES = SIZE * SIZE * 3

local function rgb(hex)
  return { tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16) }
end

local function mix(a, b, amount)
  local function channel(i) return math.floor(a[i] + (b[i] - a[i]) * amount + 0.5) end
  return ("#%02x%02x%02x"):format(channel(1), channel(2), channel(3))
end

local function luminance(hex)
  local c = rgb(hex)
  for i, v in ipairs(c) do
    v = v / 255
    c[i] = v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3]
end

function M.fromSample(bytes, variant)
  if not bytes or #bytes ~= BYTES then return nil end
  -- bins[k] = { w_sum, r_sum, g_sum, b_sum, count, max_chroma, interior_count }
  local bins, totalChrom = {}, 0
  for idx = 0, SIZE * SIZE - 1 do
    local i = idx * 3 + 1
    local r, g, b = bytes:byte(i, i + 2)
    local hi, lo = math.max(r, g, b), math.min(r, g, b)
    local chroma = hi - lo
    if chroma >= 12 then
      totalChrom = totalChrom + 1
      local hue = hi == r and (g - b) / chroma
        or hi == g and 2 + (b - r) / chroma or 4 + (r - g) / chroma
      local k = math.floor(hue * 2 + 0.5) % 12
      local bin = bins[k] or { 0, 0, 0, 0, 0, 0, 0 }
      local weight = chroma * chroma
      bin[1], bin[2], bin[3], bin[4] = bin[1] + weight,
        bin[2] + r * weight, bin[3] + g * weight, bin[4] + b * weight
      bin[5] = bin[5] + 1
      if chroma > bin[6] then bin[6] = chroma end
      local x, y = idx % SIZE, idx // SIZE
      if x >= 12 and x < SIZE - 12 and y >= 12 and y < SIZE - 12 then
        bin[7] = bin[7] + 1
      end
      bins[k] = bin
    end
  end
  local theme = {}
  for k, v in pairs(defaults) do theme[k] = v end
  if totalChrom == 0 then
    local function gray(v) return mix({ v, v, v }, { v, v, v }, 0) end
    if variant == "m3" then return theme, gray(128) end
    -- Monochrome / B&W wallpaper: use neutral grays instead of the blue default.
    theme.bg_deep = gray(17)
    theme.bg = gray(24)
    theme.surface = gray(40)
    theme.hover = gray(53)
    theme.pressed = gray(68)
    theme.accent = gray(168)
    theme.accent_bg = gray(54)
    theme.on_accent = gray(18)
    theme.info = gray(216)
    return theme
  end

  local bgKey, bgBin = nil, { 0 }
  for k, bin in pairs(bins) do
    if bin[1] > bgBin[1] then bgKey, bgBin = k, bin end
  end

  local best = bgBin
  -- 1. Vivid contrasting pop-accent (e.g. red nebula over dark blue space):
  -- >= 90 deg from background, >= 2% chromatic pixels, higher peak chroma than bg.
  local popBin, popScore = nil, 0
  for k, bin in pairs(bins) do
    local dist = math.min((k - bgKey) % 12, (bgKey - k) % 12)
    if dist >= 3 and bin[5] / totalChrom >= 0.02 and bin[6] > bgBin[6] * 1.15 then
      local score = bin[1] * (dist / 6)
      if score > popScore then popScore, popBin = score, bin end
    end
  end
  if popBin then
    best = popBin
  elseif bgKey == 6 or bgKey == 7 or bgKey == 8 then
    -- 2. Cool/sky backdrop suppression (e.g. backlit cherry blossoms on blue sky):
    -- promote warm/magenta/pink interior subjects over cool cyan/blue backdrops.
    local warmKeys = { 10, 11, 0, 1, 2 }
    local warmAll, warmInterior = 0, 0
    for _, k in ipairs(warmKeys) do
      local bin = bins[k]
      if bin then
        warmAll = warmAll + bin[5]
        warmInterior = warmInterior + bin[7]
      end
    end
    if warmAll / totalChrom >= 0.02 and warmInterior / totalChrom >= 0.012 then
      local warmBin, warmWeight = nil, 0
      for _, k in ipairs(warmKeys) do
        local bin = bins[k]
        if bin and bin[6] >= 40 and bin[1] > warmWeight then
          warmWeight, warmBin = bin[1], bin
        end
      end
      if warmBin then best = warmBin end
    end
  end
  local seed = { best[2] / best[1], best[3] / best[1], best[4] / best[1] }
  -- Separate hue from exposure: a thin red line on black is still red,
  -- even if downsampling lowered every channel of its representative color.
  local peak, base = math.max(table.unpack(seed)), math.min(table.unpack(seed))
  local hue, normalized = {}, {}
  for i, channel in ipairs(seed) do
    hue[i] = 255 * (channel - base) / (peak - base)
    normalized[i] = 255 * channel / peak
  end
  if variant == "m3" then return theme, mix(normalized, normalized, 0) end
  local _, _, tint, fill, saturation = table.unpack(variants[M.variant(variant)])
  local strength = math.min(1, 1.25 * (peak - base) / peak)
  local anchor = rgb(mix({128, 128, 128}, hue, saturation * strength))
  local tintSeed = rgb(mix({0, 0, 0}, anchor, 0.65))
  for _, role in ipairs({ "bg_deep", "bg", "surface", "hover", "pressed" }) do
    theme[role] = mix(rgb(defaults[role]), tintSeed, tint)
  end
  theme.accent_bg = mix(rgb(theme.surface), tintSeed, fill)
  local black, white = {0, 0, 0}, {255, 255, 255}
  -- Chromatic accents preserve deep vivid hues (e.g. crimson reds) using WCAG 3:1
  -- UI-component contrast on the shell background; muted stays at 4.5:1 on resting surfaces.
  local function floor(ratio, a, b)
    return ratio * (math.max(luminance(a), luminance(b)) + 0.05)
  end
  local threshold = variant == "muted"
    and math.max(floor(4.5, theme.bg, theme.surface), floor(3, theme.pressed, theme.accent_bg))
    or floor(3.0, theme.bg, theme.bg)
  local function at(step)
    return step <= 50 and mix(black, anchor, step / 50) or mix(anchor, white, step / 50 - 1)
  end
  local low, high = 0, 100
  while low < high do
    local step = (low + high) // 2
    if luminance(at(step)) + 0.05 >= threshold then high = step else low = step + 1 end
  end
  theme.accent = at(low)
  local accLum = luminance(theme.accent)
  theme.on_accent = (1.05 / (accLum + 0.05)) >= ((accLum + 0.05) / 0.06) and mix(white, white, 0) or defaults.bg_deep
  theme.info = mix(rgb(theme.accent), white, 0.24)
  return theme
end

function M.source(wallpapers)
  local first
  for port, wp in pairs(wallpapers) do
    if wp.spec.path and (not first or port < first) then first = port end
  end
  return first and wallpapers[first].spec.path or nil
end

function M.new(backend, publish)
  local request, requestedVariant, cancel = false, nil, nil
  return function(path, variant) -- false: off; nil: enabled but no image
    variant = path ~= false and M.variant(variant) or nil
    if path == request and variant == requestedVariant then return end
    request, requestedVariant = path, variant
    if cancel then cancel(); cancel = nil end
    if path == false then return end
    if not path or path:find("%z") then
      publish(path, variant, nil, "Set a wallpaper to generate shell colors.")
      return
    end
    -- Redirect a literal path into stdin so ImageMagick never parses filename syntax.
    local script = [[test -f "$1" && exec magick -limit thread 1 '-[0]' -colorspace sRGB \
      -background black -alpha remove -thumbnail "$2" -depth 8 rgb:- < "$1"]]
    cancel = Process.run(backend, { "sh", "-c", script, "wallpaper-palette", path, ("%dx%d!"):format(SIZE, SIZE) },
      { max_output = BYTES, timeout_ms = 5000 }, function(bytes)
        cancel = nil
        local theme, seed = M.fromSample(bytes, variant)
        if not seed then
          publish(path, variant, theme, not theme and "Could not sample wallpaper. Check the image and ImageMagick (magick)." or nil)
          return
        end
        cancel = Process.run(backend, { "node", here .. "material/generate.mjs", seed },
          { max_output = 1024, timeout_ms = 3000 }, function(output)
            cancel = nil
            local seen, count = {}, 0
            for line in (output or ""):gmatch("[^\n]+") do
              local role, hex = line:match("^(%w[%w_]*) (#%x+)$")
              if not role or seen[role] or not theme[role]
                or #hex ~= (role == "scrim" and 9 or 7) then
                count = -1
                break
              end
              seen[role], theme[role], count = true, hex, count + 1
            end
            if count == 18 and output:match("\n$") then
              publish(path, variant, theme)
            else
              publish(path, variant, nil, "M3 needs Node.js and npm ci --prefix lib/material.")
            end
          end)
      end)
  end
end

return M
