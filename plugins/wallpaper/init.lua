return {
  api = 1,
  id = "wallpaper",
  provides = { "wallpaper" },
  widget = {
    defaults = { tooltip = "Wallpaper picker" },
    setup = function(w)
      local icons = w.shell.icons
      local label = (w.opts and w.opts.label) or icons.picture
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
        local list = w.shell.wallpaper.list and w.shell.wallpaper.list() or {}
        if #list == 0 then return end
        w.shell.wallpaper.set(list[math.random(#list)].path)
      end,
      scroll_up = function(w) w:action("cycle", -1) end,
      scroll_down = function(w) w:action("cycle", 1) end,
    },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("wallpaper", output) end,
    random = function(shell)
      local list = shell.wallpaper and shell.wallpaper.list and shell.wallpaper.list() or {}
      if #list == 0 then return end
      shell.wallpaper.set(list[math.random(#list)].path)
    end,
    cycle = function(shell, output, delta)
      local list = shell.wallpaper.list and shell.wallpaper.list() or {}
      if #list == 0 then return end
      local cur = shell.wallpaper.current and shell.wallpaper.current(output)
      local idx = 1
      for i, item in ipairs(list) do
        if item.path == cur then idx = i break end
      end
      local step = delta or 1
      local nextIdx = ((idx - 1 + step) % #list) + 1
      local port = type(output) == "table" and output.port and output:port() or output
      shell.wallpaper.set(list[nextIdx].path, port and { output = port } or nil)
    end,
  },
  panel = {
    title = "Wallpaper",
    width = 420,
    height = 360,
    placement = "center",
    open = function(view, shell)
      local files = shell.wallpaper and shell.wallpaper.list and shell.wallpaper.list() or {}
      if #files == 0 then view:text("No images in the wallpaper folder", { role = "caption" }) end
      for i, item in ipairs(files) do
        if i > 40 then break end
        view:button(item.label or item.name or item.path, { onClick = function()
          if shell.wallpaper.set then shell.wallpaper.set(item.path) end
          if shell.panel and shell.panel.close then shell.panel.close() end
        end })
      end
      view:input({
        placeholder = "Image path",
        onSubmit = function(path)
          if shell.wallpaper and shell.wallpaper.set and path and path ~= "" then
            shell.wallpaper.set(path)
          end
        end,
      })
    end,
  },
}
