-- System Tray bar widget: renders each StatusNotifierItem icon inline in the bar.
--   item left_click    Activate app (or open its dbusmenu if ItemIsMenu)
--   item right_click   Open app's dbusmenu (or ContextMenu if no dbusmenu)
--   item middle_click  SecondaryActivate app
local colors = require("colors")
local util = require("lib.util")
local tray = require("lib.tray")

local function makeBarIcon(w, it)
  local ht = w.ctx.ht
  local px = w.opts.icon_size or 16
  local sz = ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, px, px)
  local img = nil

  if it.iconDesc then
    local ok, el = pcall(function()
      return ht.ImageBuilder.begin()
        :icon(it.iconDesc)
        :fitMode(ht.IMAGE_FIT_MODE_CONTAIN)
        :size(sz)
        :commence()
    end)
    if ok and el then img = el end
  elseif it.iconPath then
    local ok, el = pcall(function()
      return ht.ImageBuilder.begin()
        :path(it.iconPath)
        :fitMode(ht.IMAGE_FIT_MODE_CONTAIN)
        :size(sz)
        :commence()
    end)
    if ok and el then img = el end
  elseif it.iconData then
    local ok, el = pcall(function()
      return ht.ImageBuilder.begin()
        :data(it.iconData)
        :fitMode(ht.IMAGE_FIT_MODE_CONTAIN)
        :size(sz)
        :commence()
    end)
    if ok and el then img = el end
  end

  if img then
    img:setPositionFlag(
      w.vertical and ht.HT_POSITION_FLAG_HCENTER or ht.HT_POSITION_FLAG_VCENTER,
      true
    )
    return img
  end

  -- Compact monogram badge fallback if an app supplies no icon
  local bg = util.hex(ht, colors.surface_hover)
  local fg = util.hex(ht, colors.fg_strong)
  local letter = ((it.title or it.id or "?"):match("%w") or "?"):upper()
  local box = ht.RectangleBuilder.begin()
    :color(function() return bg end)
    :borderThickness(0)
    :rounding(3)
    :size(sz)
    :commence()
  box:setPositionFlag(
    w.vertical and ht.HT_POSITION_FLAG_HCENTER or ht.HT_POSITION_FLAG_VCENTER,
    true
  )
  local txt = ht.TextBuilder.begin()
    :text(letter)
    :color(function() return fg end)
    :fontSize(ht.fontSize(ht.HT_FONT_SMALL))
    :commence()
  txt:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  txt:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  box:addChild(txt)
  return box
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
      content = makeBarIcon(w, it),
    })
    item:setSelected(it.status == "NeedsAttention")
    box:addChild(item.el)
  end
  w:setContent(box)
end

return {
  defaults = {
    icon_size = 16,
    gap = 2,
    item_padding = 5,
    padding = 0,
  },
  style = {
    selected = colors.bar_selected,
  },
  setup = function(w)
    w.data = {}
    w:subscribe(tray, render)
  end,
  on = {
    left_click = function(w, ev)
      local it = ev.item and ev.item.data
      if not it then return end
      local hasMenu = it.menu ~= nil and it.menu ~= ""
      if it.is_menu and hasMenu then
        w.bar.app.openTrayItemMenu(w.bar.output, it)
      else
        tray.activate(it)
      end
    end,
    right_click = function(w, ev)
      local it = ev.item and ev.item.data
      if not it then return end
      if it.menu ~= nil and it.menu ~= "" then
        w.bar.app.openTrayItemMenu(w.bar.output, it)
      else
        tray.contextMenu(it)
      end
    end,
    middle_click = function(_, ev)
      local it = ev.item and ev.item.data
      if it then tray.secondaryActivate(it) end
    end,
  },
}
