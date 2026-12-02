return {
  api = 1,
  id = "emoji",
  widget = {
    defaults = { tooltip = "Emoji picker" },
    setup = function(w)
      local icons = w.shell.icons
      local label = (w.opts and w.opts.label) or icons.smile
      if w.icon then
        w:setContent(w:icon(label))
      else
        w.data = {}
        w.data.lbl = w:iconLabel()
        w.data.lbl:set(label)
      end
    end,
    on = {
      left_click = function(w) w:action("toggle") end,
      right_click = function(w)
        local st = w.shell.emoji.get() or {}
        if st.last then w.shell.emoji.copy(st.last) end
      end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("emoji", output) end,
    copy_last = function(shell)
      local st = shell.emoji and shell.emoji.get and shell.emoji.get() or {}
      if st.last and shell.emoji.copy then shell.emoji.copy(st.last) end
    end,
  },
  panel = {
    title = "Emoji",
    width = 420,
    height = 480,
    placement = "center",
    open = function(view, shell)
      local emoji = shell.emoji or {}
      local list
      local painting = false
      local function paint(query)
        if painting then return end
        painting = true
        list:clear()
        local rows = {}
        if query and query ~= "" and emoji.search then
          rows = emoji.search(query) or {}
        else
          if emoji.recents then rows = emoji.recents() or {} end
          if #rows == 0 and emoji.all then rows = emoji.all() or {} end
        end
        if #rows == 0 then
          list:text("No matching emoji", { role = "caption" })
        else
          for i, entry in ipairs(rows) do
            if i > 60 then break end
            local glyph = entry.e or entry.emoji or entry.char or entry[1] or "?"
            local name = entry.n or entry.name or ""
            local label = name ~= "" and (glyph .. "  " .. name) or glyph
            list:button(label, {
              alignLeft = true,
              onClick = function()
                if emoji.copy then emoji.copy(entry) end
                if shell.panel and shell.panel.close then shell.panel.close() end
              end,
            })
          end
        end
        list:relayout()
        painting = false
      end
      view:input({
        placeholder = "Search emoji...",
        value = "",
        autofocus = true,
        onChange = function(txt) paint(txt) end,
      })
      list = view:scroll({ width = 388, height = 360, gap = 4, nav = true })
      paint("")
    end,
  },
}
