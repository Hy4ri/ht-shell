-- System tray: one item per StatusNotifierItem.
--   item left_click    Activate, or open the panel menu when ItemIsMenu
--   item right_click   Context menu, or the panel menu when a dbusmenu exists
--   item middle_click  SecondaryActivate
local colors = require("colors")

local function letterOf(it)
  return ((it.title or it.id or "?"):match("%w") or "?"):upper()
end

local function render(w, items)
  local sig = {}
  for _, it in ipairs(items) do
    sig[#sig + 1] = string.format("%s:%d:%s", it.key, it.rev or 0, it.status or "")
  end
  local key = table.concat(sig, "|")
  if key == w.data.key then return end
  w.data.key = key

  w:clearItems()
  if #items == 0 then
    w:setContent(w:box(0))
    return
  end

  local box = w:box(w.opts.gap)
  for _, it in ipairs(items) do
    local item = w:item({
      name = it.id ~= "" and it.id or it.service,
      data = it,
      padding = w.opts.item_padding,
      content = w.trayIcon and w:trayIcon(it) or w:text(letterOf(it), { color = colors.fg }),
    })
    item:setSelected(it.status == "NeedsAttention")
    box:add_child(item.el)
  end
  w:setContent(box)
end

return {
  api = 1,
  defaults = {
    icon_size = 16,
    gap = 2,
    item_padding = 5,
    padding = 0,
  },
  style = { selected = colors.accent_bg },
  setup = function(w)
    w.data = {}
    w:subscribe(w.shell.tray, render)
  end,
  on = {
    left_click = function(w, ev)
      local it = ev.item and ev.item.data
      if not it then return end
      local hasMenu = it.menu ~= nil and it.menu ~= ""
      if it.is_menu and hasMenu then
        if w.shell.openTrayMenu then w.shell.openTrayMenu(w.bar and w.bar.output, it)
        else w:action("toggle") end
      else
        w.shell.tray.activate(it)
      end
    end,
    right_click = function(w, ev)
      local it = ev.item and ev.item.data
      if not it then return end
      if it.menu ~= nil and it.menu ~= "" then
        if w.shell.openTrayMenu then w.shell.openTrayMenu(w.bar and w.bar.output, it)
        else w:action("toggle") end
      else
        w.shell.tray.contextMenu(it)
      end
    end,
    middle_click = function(w, ev)
      local it = ev.item and ev.item.data
      if it then w.shell.tray.secondaryActivate(it) end
    end,
  },
  actions = {
    toggle = function(shell, output)
      shell.panel.toggle("tray", output)
    end,
  },
  panel = {
    title = "Tray",
    width = 320,
    height = 360,
    placement = "bar",
    open = function(view, shell)
      local tray = shell.tray or {}
      view:bind(tray, function(v, st)
        local items = st.items or st or {}
        if type(items) ~= "table" or items.items then items = st.items or {} end
        local list = v:column({ nav = true })
        for _, it in ipairs(items) do
          if type(it) == "table" then
            list:button(it.title or it.id or "Item", { onClick = function()
              if shell.panel and shell.panel.close then shell.panel.close() end
              if it.menu and shell.openTrayMenu then shell.openTrayMenu(nil, it)
              elseif tray.activate then tray.activate(it) end
            end })
          end
        end
      end)
    end,
  },
}
