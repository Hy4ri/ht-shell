-- Emoji picker bar widget:
--   left_click    toggle emoji picker modal
--   right_click   copy most recently used emoji (or open picker if none yet)
--   middle_click  notify recent emojis
local hypr = require("lib.hypr")
local emoji = require("lib.emoji")

local icons = require("lib.bar_icons")

return {
  defaults = { tooltip = "Emoji picker" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or icons.smile))
  end,
  on = {
    left_click = function(w)
      w.bar.app.toggleEmoji(w.bar.output)
    end,
    right_click = function(w)
      local st = emoji.get()
      if st.last then
        emoji.copy(st.last)
        hypr.notify("Copied " .. st.last.e .. " " .. st.last.n)
      else
        w.bar.app.toggleEmoji(w.bar.output)
      end
    end,
    middle_click = function()
      local st = emoji.get()
      if #st.recents == 0 then
        hypr.notify("No recent emojis yet")
        return
      end
      local glyphs = {}
      for i = 1, math.min(12, #st.recents) do
        glyphs[#glyphs + 1] = st.recents[i].e
      end
      hypr.notify("Recent emojis: " .. table.concat(glyphs, " "))
    end,
  },
}
