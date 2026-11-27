-- Clipboard bar widget: click to open clipboard history menu (text & images).
--   left_click    toggle clipboard history panel
--   right_click   copy most recent entry or notify latest clipboard preview
--   middle_click  show clipboard history count notification
local colors = require("colors")
local hypr = require("lib.hypr")
local clipboard = require("lib.clipboard")

local icons = require("lib.bar_icons")

local function presentation(w, st)
  local symbol = w.opts.label or icons.clipboard
  if not st.available then return symbol, nil, colors.fg_muted end
  local count = st.count or 0
  return symbol, w.opts.show_count ~= false and count > 0 and tostring(count) or nil
end

return {
  defaults = {
    tooltip = "Clipboard history",
    show_count = true,
  },
  setup = function(w)
    w.data = {}
    w.data.lbl = w:iconLabel()
    w:subscribe(clipboard, function(_, st)
      w.data.lbl:set(presentation(w, st))
    end)
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleClipboard(w.bar.output)
    end,
    right_click = function()
      local st = clipboard.get()
      if not st.available then
        hypr.notify("Clipboard: wl-clipboard unavailable")
        return
      end
      local top = st.items and st.items[1]
      if not top then
        hypr.notify("Clipboard: history is empty")
        return
      end
      if top.kind == "image" then
        hypr.notify(string.format("Clipboard latest: %s (%s)", top.preview, clipboard.formatBytes(top.bytes)))
      else
        hypr.notify("Clipboard latest: " .. clipboard.truncate(top.preview, 80))
      end
    end,
    middle_click = function()
      local st = clipboard.get()
      hypr.notify(string.format("Clipboard: %d %s saved", st.count or 0, (st.count == 1) and "entry" or "entries"))
    end,
  },
}
