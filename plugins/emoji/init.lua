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
  },
  panel = {
    title = "Emoji",
    width = 420,
    height = 480,
    placement = "center",
    open = function(view, shell)
      local emoji = shell.emoji or {}
      local painting = false
      local function paint(query)
        if painting then return end
        painting = true
        view:clear()
        view:text("Emoji")
        view:input({ placeholder = "Search", value = query or "", onChange = function(txt) paint(txt) end })
        local rows = {}
        if query and query ~= "" and emoji.search then rows = emoji.search(query) or {}
        elseif emoji.recents then rows = emoji.recents() or {} end
        for i, entry in ipairs(rows) do
          if i > 40 then break end
          local glyph = entry.emoji or entry.char or entry[1] or "?"
          view:button(glyph .. " " .. (entry.name or ""), { onClick = function()
            if emoji.copy then emoji.copy(entry) end
            if shell.panel and shell.panel.close then shell.panel.close() end
          end })
        end
        painting = false
      end
      paint("")
    end,
  },
}
