-- App launcher bar widget.
--   left_click    toggle launcher panel
--   right_click   rescan XDG desktop entries and notify count
--   middle_click  notify top most-used apps
local colors = require("colors")

local WIDTH, PADDING, GAP = 680, 14, 8
local SEARCH_HEIGHT, LIST_HEIGHT = 36, 480
local ROW_HEIGHT, ROW_GAP = 44, 6
local LIST_WIDTH = WIDTH - 2 * PADDING
local ROW_WIDTH = LIST_WIDTH - 12 -- leave room for the native scrollbar

local function rowFill(color)
  -- TODO(hyprtoolkit#195): https://github.com/hyprwm/hyprtoolkit/issues/195
  -- Keep row fills just below fully opaque so clipped rows are not advertised
  -- to Wayland as opaque and do not punch black bands into the backdrop.
  -- Remove once the pinned toolkit clips its opaque region to the viewport.
  if #color == 7 or color:sub(8):lower() == "ff" then return color:sub(1, 7) .. "fe" end
  return color
end

return {
  api = 1,
  defaults = { tooltip = "App launcher" },
  setup = function(w)
    w:setContent(w:iconOrText(w.opts.label or w.shell.icons.apps, "Apps"))
  end,
  on = {
    right_click = function(w) w:action("rescan") end,
    middle_click = function(w)
      local top = w.shell.launcher.topUsed(5)
      if #top == 0 then
        w.shell.hypr.notify("No app usage history yet")
        return
      end
      local parts = {}
      for _, it in ipairs(top) do
        parts[#parts + 1] = string.format("%s (%dx)", it.app.name, it.count)
      end
      w.shell.hypr.notify("Most used: " .. table.concat(parts, ", "))
    end,
  },
  actions = {
    rescan = function(shell)
      if not (shell.launcher and shell.launcher.scan) then return end
      local list = shell.launcher.scan()
      if shell.hypr and shell.hypr.notify then
        shell.hypr.notify(string.format("Launcher rescanned: %d apps", #list))
      end
    end,
  },
  panel = {
    title = "Launcher",
    width = WIDTH,
    height = PADDING * 2 + SEARCH_HEIGHT + GAP + LIST_HEIGHT,
    max_height = PADDING * 2 + SEARCH_HEIGHT + GAP + LIST_HEIGHT,
    padding = PADDING,
    gap = GAP,
    placement = "center",
    open = function(view, shell)
      local launcher = shell.launcher
      view:searchable({
        placeholder = "Search apps",
        height = SEARCH_HEIGHT,
        columnWidth = LIST_WIDTH,
        relayoutParent = true,
      }, function(results, query)
        local apps = launcher.search(query)
        if #apps == 0 then
          results:text(query:match("%S") and "No matching applications" or "No applications found",
            { role = "caption" })
          return
        end
        local function launch(index)
          if launcher.launch(apps[index]) then shell.panel.close() end
        end
        results:scrollRows(#apps, {
          width = LIST_WIDTH, height = LIST_HEIGHT, rowHeight = ROW_HEIGHT, gap = ROW_GAP, fixed = true,
          nav = { verticalOnly = true, onActivate = launch },
        }, function(row, index)
          local app = apps[index]
          local desc, path, known = launcher.cachedIcon(app)
          row:button(app.name or app.id or "App", {
            width = ROW_WIDTH,
            height = ROW_HEIGHT,
            navIndex = index,
            bg = rowFill(colors.surface),
            hover = rowFill(colors.hover),
            active = rowFill(colors.pressed),
            icon_size = 28,
            icon_desc = desc,
            icon_path = path,
            loadIcon = not known and function() return launcher.resolveIcon(app) end or nil,
            icon = "svg:apps",
            onClick = function() launch(index) end,
          })
        end)
      end)
    end,
  },
}
