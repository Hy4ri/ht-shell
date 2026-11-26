-- Active window title.
local hypr = require("lib.hypr")

return {
  defaults = { max_chars = 60, empty = "" },
  setup = function(w)
    local lbl = w:label("")
    w:subscribe(hypr, function(_, st)
      local t = st.title ~= "" and st.title or w.opts.empty
      if utf8.len(t) and utf8.len(t) > w.opts.max_chars then
        t = t:sub(1, utf8.offset(t, w.opts.max_chars + 1) - 1) .. "…"
      end
      lbl:set(t)
    end)
  end,
}
