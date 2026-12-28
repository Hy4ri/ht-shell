return {
  api = 1,
  id = "emoji",
  widget = {
    defaults = { tooltip = "Emoji picker" },
    setup = function(w)
      w:setContent(w:iconOrText(w.opts.label or w.shell.icons.smile, "Emoji"))
    end,
    on = {
      right_click = function(w) w:action("copy_last") end,
    },
  },
  actions = {
    copy_last = function(shell)
      local st = shell.emoji and shell.emoji.get and shell.emoji.get() or {}
      if st.last and shell.emoji.copy then shell.emoji.copy(st.last) end
    end,
  },
  panel = {
    title = "Emoji",
    width = 420,
    height = 480,
    max_height = 520,
    placement = "center",
    open = function(view, shell)
      local colors = require("colors")
      local COLS = 8
      local TILE = 40
      local GAP = 6
      local emoji = shell.emoji or {}
      local st = emoji.get and emoji.get() or {}
      local function pick(entry)
        if emoji.copy then emoji.copy(entry) end
        if shell.panel and shell.panel.close then shell.panel.close() end
      end
      if st.error then
        view:text(tostring(st.error), { role = "caption", color = colors.error })
      end
      if st.loading then
        view:text("Loading emoji...", { role = "caption", color = colors.fg_muted })
        return
      end
      view:searchable({ placeholder = "Search emoji...", value = "" }, function(results, query)
        local rows = {}
        if query ~= "" and emoji.search then
          rows = emoji.search(query) or {}
        else
          if emoji.recents then rows = emoji.recents() or {} end
          if #rows == 0 and emoji.all then rows = emoji.all() or {} end
        end
        if #rows == 0 then
          results:text("No matching emoji", { role = "caption", color = colors.fg_muted })
          return
        end
        results:scrollRows(math.ceil(#rows / COLS), {
          width = 388,
          height = 360,
          rowHeight = TILE,
          gap = GAP,
          nav = {
            cols = COLS,
            count = #rows,
            onActivate = function(index)
              local entry = rows[index]
              if entry then pick(entry) end
            end,
          },
        }, function(row, index)
          for i = (index - 1) * COLS + 1, math.min(index * COLS, #rows) do
            local entry = rows[i]
            local glyph = entry.e or entry.emoji or entry.char or entry[1] or "?"
            row:button(glyph, {
              variant = "default",
              alignLeft = false,
              width = TILE,
              height = TILE,
              navIndex = i,
              onClick = function() pick(entry) end,
            })
          end
        end)
      end)
    end,
  },
}
