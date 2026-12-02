-- App launcher bar widget.
--   left_click    toggle launcher panel
--   right_click   rescan XDG desktop entries and notify count
--   middle_click  notify top most-used apps
local colors = require("colors")

local WIDTH, PADDING, GAP = 680, 16, 8
local SEARCH_HEIGHT, LIST_HEIGHT = 36, 480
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
    w:setContent(w:icon(w.opts.label or w.shell.icons.apps))
  end,
  on = {
    left_click = function(w)
      w:action("toggle")
    end,
    right_click = function(w)
      local list = w.shell.launcher.scan()
      w.shell.hypr.notify(string.format("Launcher rescanned: %d apps", #list))
    end,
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
    toggle = function(shell, output)
      shell.panel.toggle("launcher", output)
    end,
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
    padding = PADDING,
    gap = GAP,
    fixed_height = true,
    placement = "center",
    open = function(view, shell)
      local launcher = shell.launcher
      local results
      local function paint(query)
        local apps = launcher.search(query)
        -- Replace only the results. The textbox keeps its focus and the
        -- new viewport starts at the top of the filtered list.
        results:clear()
        if #apps == 0 then
          results:text(query:match("%S") and "No matching applications" or "No applications found",
            { role = "caption" })
        else
          local list = results:scroll({ width = LIST_WIDTH, height = LIST_HEIGHT, gap = 6, fixed = true, nav = true })
          for _, app in ipairs(apps) do
            local desc, path = launcher.resolveIcon(app)
            list:button(app.name or app.id or "App", {
              width = ROW_WIDTH,
              height = 44,
              bg = rowFill(colors.surface),
              hover = rowFill(colors.hover),
              active = rowFill(colors.pressed),
              icon_size = 28,
              icon_desc = desc,
              icon_path = path,
              icon = "svg:apps",
              onClick = function()
                if launcher.launch(app) then shell.panel.close() end
              end,
            })
          end
        end
        view:relayout()
      end
      view:input({
        placeholder = "Search apps",
        autofocus = true,
        height = SEARCH_HEIGHT,
        onChange = function(query) if results then paint(query) end end,
      })
      results = view:column({ width = LIST_WIDTH })
      paint("")
    end,
  },
}
