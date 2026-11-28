-- Power menu modal: 3x2 grid for Lock, Sleep, Hibernate, Log Out, Reboot, Shut Down.
local colors = require("colors")
local util = require("lib.util")
local icons = require("lib.bar_icons")
local Modal = require("lib.modal")
local power = require("lib.power")

local PowerPanel = {}
PowerPanel.__index = PowerPanel

local COLS = 3
local ROWS = 2
local TILE_W = 152
local TILE_H = 104
local TILE_GAP = 12
local PAD = 20
local GAP = 14
local HEADER_H = 32
local FOOTER_H = 36

local GRID_W = COLS * TILE_W + (COLS - 1) * TILE_GAP -- 480
local GRID_H = ROWS * TILE_H + (ROWS - 1) * TILE_GAP -- 220
local MODAL_W = GRID_W + PAD * 2                      -- 520
local MODAL_H = PAD * 2 + GAP * 2 + HEADER_H + GRID_H + FOOTER_H -- 356

local KEY_KP_ENTER = 0xff8d

function PowerPanel.new(app)
  return setmetatable({
    app = app,
    ctx = app.ctx,
    modal = nil,
    unsub = nil,
    output = nil,
    focusedIdx = 1,
    pending = nil,
    tiles = {},
  }, PowerPanel)
end

function PowerPanel:isOpen()
  return self.modal ~= nil and self.modal:isOpen()
end

function PowerPanel:toggle(output)
  if self:isOpen() then
    self:close()
  else
    self:show(output)
  end
end

function PowerPanel:cfg()
  return (self.app.config and self.app.config.power) or {}
end

function PowerPanel:refreshTiles()
  for i, tile in ipairs(self.tiles) do
    local avail = power.isAvailable(tile.action.id)
    tile.available = avail
    tile.focused = (i == self.focusedIdx)
    tile.pending = (self.pending ~= nil and self.pending.id == tile.action.id)
    pcall(function() tile.box:rebuild():commence() end)
    pcall(function()
      local hintText = avail and ("[" .. tile.action.hint .. "]") or "Unavailable"
      tile.hintTxt:rebuild():text(hintText):commence()
    end)
  end
end

function PowerPanel:renderFooter()
  if not self.footer then return end
  local ht = self.ctx.ht
  self.footer:clearChildren()

  if self.pending then
    local act = self.pending
    local row = Modal.splitRow(ht, FOOTER_H, 8)
    row.left:addChild(Modal.text(ht, act.prompt, {
      color = colors.status_warning,
      clamp = ht.vec2(GRID_W - 180, FOOTER_H),
    }))
    local cancelBtn = Modal.button(ht, "Cancel", {
      width = 76,
      height = 30,
      onClick = function()
        self.pending = nil
        self:refreshTiles()
        self:renderFooter()
      end,
    })
    local confirmBtn = Modal.button(ht, act.label, {
      width = 92,
      height = 30,
      bg = colors.accent,
      hover = colors.danger_hover,
      active = colors.accent_bright,
      fg = colors.fg_strong,
      border = colors.accent_bright,
      onClick = function()
        self:executeAction(act)
      end,
    })
    row.right:addChild(cancelBtn)
    row.right:addChild(confirmBtn)
    self.footer:addChild(row.el)
  else
    local hint = Modal.text(ht, "Arrows / Tab to move  ·  Enter to run  ·  L S H E R P  ·  Esc to close", {
      color = colors.fg_muted,
      clamp = ht.vec2(GRID_W, FOOTER_H),
    })
    self.footer:addChild(hint)
  end
end

function PowerPanel:executeAction(act)
  if not act or not power.isAvailable(act.id) then return end
  self:close()
  power.execute(act.id, self.app)
end

function PowerPanel:trigger(act)
  if not act or not power.isAvailable(act.id) then return end
  if self.pending and self.pending.id == act.id then
    self:executeAction(act)
    return
  end
  if power.needsConfirm(act, self:cfg()) then
    self.pending = act
    self:refreshTiles()
    self:renderFooter()
  else
    self:executeAction(act)
  end
end

function PowerPanel:moveFocus(delta)
  local count = #power.ACTIONS
  local nextIdx = ((self.focusedIdx - 1 + delta) % count) + 1
  self.focusedIdx = nextIdx
  if self.pending and self.pending.id ~= power.ACTIONS[nextIdx].id then
    self.pending = nil
    self:renderFooter()
  end
  self:refreshTiles()
end

function PowerPanel:handleKey(ev)
  local sym = ev.xkbKeysym
  if sym == Modal.KEY.ESCAPE then
    if self.pending then
      self.pending = nil
      self:refreshTiles()
      self:renderFooter()
    else
      self:close()
    end
    return
  end

  if sym == Modal.KEY.RETURN or sym == KEY_KP_ENTER then
    if self.pending then
      self:executeAction(self.pending)
    else
      self:trigger(power.ACTIONS[self.focusedIdx])
    end
    return
  end

  if sym == Modal.KEY.LEFT then
    self:moveFocus(-1)
    return
  elseif sym == Modal.KEY.RIGHT or sym == Modal.KEY.TAB then
    self:moveFocus(1)
    return
  elseif sym == Modal.KEY.UP then
    self:moveFocus(-COLS)
    return
  elseif sym == Modal.KEY.DOWN then
    self:moveFocus(COLS)
    return
  end

  -- Direct single-key shortcuts (case-insensitive ASCII letters)
  if type(sym) == "number" and ((sym >= 65 and sym <= 90) or (sym >= 97 and sym <= 122)) then
    local ch = string.lower(string.char(sym))
    for i, act in ipairs(power.ACTIONS) do
      if act.key == ch then
        self.focusedIdx = i
        self:refreshTiles()
        self:trigger(act)
        return
      end
    end
  end
end

function PowerPanel:buildTile(index, act)
  local ht = self.ctx.ht
  local tileBg = util.hex(ht, colors.tile)
  local tileHover = util.hex(ht, colors.tile_hover)
  local tileDangerHover = util.hex(ht, colors.danger_hover)
  local tileActive = util.hex(ht, colors.surface_active)
  local tilePending = util.hex(ht, colors.bar_selected)
  local borderIdle = util.hex(ht, colors.border_subtle)
  local borderHover = util.hex(ht, colors.border_hover)
  local borderFocus = util.hex(ht, colors.accent_bright)

  local state = {
    action = act,
    hovered = false,
    pressed = false,
    focused = (index == self.focusedIdx),
    pending = false,
    available = power.isAvailable(act.id),
  }

  local box = ht.RectangleBuilder.begin()
    :color(function()
      if not state.available then return tileBg end
      if state.pending then return tilePending end
      if state.pressed then return tileActive end
      if state.hovered then
        return act.danger and tileDangerHover or tileHover
      end
      return tileBg
    end)
    :borderColor(function()
      if state.pending or state.focused then return borderFocus end
      if state.hovered and state.available then return borderHover end
      return borderIdle
    end)
    :borderThickness(1)
    :rounding(8)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, TILE_W, TILE_H))
    :commence()
  pcall(function() box:animateColor(ht.Animation.Fast) end)

  local col = ht.ColumnLayoutBuilder.begin()
    :gap(6)
    :size(ht.dynamicSize(ht.HT_SIZE_AUTO, ht.HT_SIZE_AUTO, 0, 0))
    :commence()
  col:setPositionMode(ht.HT_POSITION_ABSOLUTE)
  col:setPositionFlag(ht.HT_POSITION_FLAG_CENTER, true)
  box:addChild(col)

  local iconDef = icons[act.icon]
  local iconColor = state.available and (act.danger and colors.status_active or colors.fg_strong) or colors.fg_muted
  local svg = iconDef and icons.svg(iconDef, iconColor, 26)
  if svg then
    local img = ht.ImageBuilder.begin()
      :data(svg)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, 26, 26))
      :commence()
    img:setPositionFlag(ht.HT_POSITION_FLAG_HCENTER, true)
    col:addChild(img)
  end

  local labelTxt = Modal.text(ht, act.label, {
    color = state.available and colors.fg_strong or colors.fg_muted,
    vcenter = false,
  })
  labelTxt:setPositionFlag(ht.HT_POSITION_FLAG_HCENTER, true)
  col:addChild(labelTxt)

  local hintTxt = Modal.text(ht, state.available and ("[" .. act.hint .. "]") or "Unavailable", {
    color = colors.fg_muted,
    vcenter = false,
  })
  hintTxt:setPositionFlag(ht.HT_POSITION_FLAG_HCENTER, true)
  col:addChild(hintTxt)

  box:setReceivesMouse(true)
  box:setMouseEnter(function()
    state.hovered = true
    box:rebuild():commence()
  end)
  box:setMouseLeave(function()
    state.hovered = false
    state.pressed = false
    box:rebuild():commence()
  end)
  box:setMouseButton(function(btn, down)
    if btn ~= 1 then return end
    state.pressed = down and true or false
    box:rebuild():commence()
    if down then
      self.focusedIdx = index
      self:refreshTiles()
      self:trigger(act)
    end
  end)

  state.box = box
  state.hintTxt = hintTxt
  return state
end

function PowerPanel:show(output)
  if self:isOpen() then self:close() end
  self.output = output
  self.focusedIdx = 1
  self.pending = nil
  self.tiles = {}

  power.refresh()

  local ht = self.ctx.ht
  local m = Modal.new(self.ctx, {
    output = output,
    title = "ht-power",
    namespace = "ht-power",
    width = MODAL_W,
    height = MODAL_H,
    padding = PAD,
    gap = GAP,
    close_on_escape = false,
    on_key = function(ev) self:handleKey(ev) end,
    on_close = function()
      if self.unsub then self.unsub(); self.unsub = nil end
      self.modal = nil
      self.footer = nil
      self.tiles = {}
      self.pending = nil
    end,
  })
  self.modal = m

  -- Header
  local hdr = Modal.splitRow(ht, HEADER_H, 10)
  hdr.left:addChild(Modal.text(ht, "Power", {
    color = colors.fg_strong,
    font_size = ht.HT_FONT_H3,
  }))
  local uptime = power.formatUptime()
  if uptime then
    hdr.right:addChild(Modal.text(ht, uptime, { color = colors.fg_muted }))
  end
  local closeBtn = Modal.button(ht, "Close", {
    width = 64,
    height = 28,
    hover = colors.danger_hover,
    onClick = function() self:close() end,
  })
  hdr.right:addChild(closeBtn)
  m.body:addChild(hdr.el)

  -- 3x2 action grid
  local grid = ht.ColumnLayoutBuilder.begin()
    :gap(TILE_GAP)
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, GRID_W, GRID_H))
    :commence()

  local idx = 1
  for _ = 1, ROWS do
    local row = ht.RowLayoutBuilder.begin()
      :gap(TILE_GAP)
      :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, GRID_W, TILE_H))
      :commence()
    for _ = 1, COLS do
      local act = power.ACTIONS[idx]
      if act then
        local tile = self:buildTile(idx, act)
        self.tiles[idx] = tile
        row:addChild(tile.box)
        idx = idx + 1
      end
    end
    grid:addChild(row)
  end
  m.body:addChild(grid)

  -- Footer (keyboard hints or inline confirmation bar)
  self.footer = ht.NullBuilder.begin()
    :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, GRID_W, FOOTER_H))
    :commence()
  m.body:addChild(self.footer)
  self:renderFooter()

  self.unsub = power.subscribe(function()
    if self:isOpen() then self:refreshTiles() end
  end)

  m:open()
end

function PowerPanel:close()
  if self.modal then self.modal:close() end
end

return PowerPanel
