-- Debug widget: shows the last event it received. Handy for checking bindings.
local icons = require("lib.bar_icons")

local NAMES = {
  "hover_enter", "hover_leave", "press", "release",
  "left_click", "right_click", "middle_click", "click",
  "left_double_click", "right_double_click", "middle_double_click", "double_click",
  "scroll_up", "scroll_down", "scroll_left", "scroll_right",
}

local on = {}
for _, n in ipairs(NAMES) do
  on[n] = function(w, ev)
    local extra = ev.button or (ev.steps and ("x" .. ev.steps)) or ""
    local h = w.data.hist
    table.insert(h, 1, n .. (extra ~= "" and ("(" .. extra .. ")") or ""))
    h[4] = nil
    w.data.lbl:set(icons.terminal, table.concat(h, "  ‹  "))
  end
end

return {
  setup = function(w)
    w.data = { hist = {} }
    w.data.lbl = w:iconLabel()
    w.data.lbl:set(icons.terminal, "Hover to inspect events")
  end,
  on = on,
}
