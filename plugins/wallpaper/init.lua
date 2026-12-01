local COLS, TILE_W, TILE_H, GAP = 5, 212, 150, 8
local GRID_W = COLS * TILE_W + (COLS - 1) * GAP + 12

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
    width = GRID_W + 28,
    height = 550,
    placement = "center",
    open = function(view, shell)
      local files = shell.wallpaper and shell.wallpaper.list and shell.wallpaper.list() or {}
      if #files == 0 then
        view:text("No images in the wallpaper folder", { role = "caption" })
      else
        view:scrollRows(math.ceil(#files / COLS), {
          width = GRID_W,
          height = 3 * TILE_H + 2 * GAP + 4,
          rowHeight = TILE_H,
          gap = GAP,
        }, function(row, index)
          for i = (index - 1) * COLS + 1, math.min(index * COLS, #files) do
            local item = files[i]
            row:button(item.label or item.name or item.path, {
              width = TILE_W,
              height = TILE_H,
              preview = item.path,
              onClick = function()
                if shell.wallpaper.set(item.path) and shell.panel and shell.panel.close then
                  shell.panel.close()
                end
              end,
            })
          end
        end)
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
