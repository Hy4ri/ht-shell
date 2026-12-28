local COLS, TILE_W, TILE_H, GAP = 5, 212, 150, 8
local GRID_W = COLS * TILE_W + (COLS - 1) * GAP + 12

return {
  api = 1,
  id = "wallpaper",
  provides = { "wallpaper" },
  widget = {
    defaults = { tooltip = "Wallpaper picker" },
    setup = function(w)
      w:setContent(w:iconOrText(w.opts.label or w.shell.icons.picture, "Wallpaper"))
    end,
    on = {
      right_click = function(w) w:action("random") end,
      scroll_up = function(w) w:action("cycle", -1) end,
      scroll_down = function(w) w:action("cycle", 1) end,
    },
  },
  actions = {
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
    max_height = 600,
    placement = "center",
    open = function(view, shell)
      local colors = require("colors")
      local files = shell.wallpaper and shell.wallpaper.list and shell.wallpaper.list() or {}
      local function apply(path)
        if not (shell.wallpaper and shell.wallpaper.set and shell.wallpaper.set(path)) then return false end
        if shell.panel and shell.panel.close then shell.panel.close() end
        return true
      end
      view:searchable({ placeholder = "Search wallpapers or enter an image path" }, function(results, query)
        local path = query:match("^%s*(.-)%s*$")
        local terms = {}
        for term in path:lower():gmatch("%S+") do terms[#terms + 1] = term end
        local matches = files
        if #terms > 0 then
          matches = {}
          for _, item in ipairs(files) do
            local text = item.search or ((item.name or item.path) .. " " .. (item.label or "")):lower()
            local matched = true
            for _, term in ipairs(terms) do
              if not text:find(term, 1, true) then matched = false; break end
            end
            if matched then matches[#matches + 1] = item end
          end
        end
        if #matches == 0 then
          local message = results:text(#files == 0 and #terms == 0
            and "No images in the wallpaper folder" or "No matching wallpapers",
            { role = "caption", color = colors.fg_muted })
          if path:find("/", 1, true) or path:match("%.%w+$") then
            results:button("Apply image path", {
              height = 36,
              onClick = function()
                if not apply(path) then
                  if message.set then message:set("Couldn't apply that image path") end
                end
              end,
            })
          end
          return
        end
        results:scrollRows(math.ceil(#matches / COLS), {
          width = GRID_W,
          height = 3 * TILE_H + 2 * GAP + 4,
          rowHeight = TILE_H,
          gap = GAP,
          nav = {
            cols = COLS,
            count = #matches,
            onActivate = function(index)
              local item = matches[index]
              if item then apply(item.path) end
            end,
          },
        }, function(row, index)
          for i = (index - 1) * COLS + 1, math.min(index * COLS, #matches) do
            local item = matches[i]
            row:button(item.label or item.name or item.path, {
              width = TILE_W,
              height = TILE_H,
              preview = item.path,
              navIndex = i,
              onClick = function() apply(item.path) end,
            })
          end
        end)
      end)
    end,
  },
}
