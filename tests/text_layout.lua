-- Run with the hyprtoolkit-lua runner and the compiled helper on LUA_CPATH.
-- No Wayland connection is needed: the runner itself loads Pango.
local fit = require("text_layout")
local function layout(text, width, lines)
  local rows, height = fit(text, "Sans Serif", 12, width, lines)
  local total = 0
  for _, row in ipairs(rows) do
    assert(utf8.len(row[1]), "layout must not split UTF-8 code points")
    assert(row[2] > 0)
    total = total + row[2]
  end
  assert(total == height)
  return rows, height
end

local short, shortHeight = layout("Short alert", 240, 8)
assert(#short == 1 and short[1][1] == "Short alert")
local paragraphs, paragraphHeight = layout("First paragraph\n\nNew paragraph", 240, 8)
assert(#paragraphs == 3 and paragraphs[2][1] == "" and paragraphs[3][1] == "New paragraph")
assert(paragraphHeight > shortHeight)

local long = string.rep("Notification wraps with its actual rendered width. ", 20)
local wide = layout(long:sub(1, 98), 340, 8)
local narrow = layout(long:sub(1, 98), 165, 8)
assert(#wide < #narrow)
local capped = layout(long, 240, 8)
assert(#capped == 8 and capped[8][1]:sub(-3) == "…")
local unbroken = layout(string.rep("漢字", 120), 150, 2)
assert(#unbroken == 2 and unbroken[2][1]:sub(-3) == "…")
print("Notification text layout: OK")
