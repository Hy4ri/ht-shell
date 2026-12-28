-- Transient, single-output layout editor. Preview geometry and mounted cards
-- share the same logical coordinate system; only Save changes the chosen layout.
local Appearance = require("lib.desktop_appearance")
local Icons = require("lib.bar_icons")
local colors = require("colors")
local Layout = require("lib.desktop_layout")
local Modal = require("lib.modal")
local theme = require("lib.theme")
local util = require("lib.util")

local Editor = {}
Editor.__index = Editor

local PAD, SIDEBAR, GRIP = 20, 204, 18
local function round(n) return math.floor(n + 0.5) end
local function box(x, y, w, h) return { x = x, y = y, w = w, h = h } end

function Editor.new(owner, output, monitor, area)
  local ctx = owner.app.ctx
  local draft = owner:rectangles(output:port(), false, area)
  local x, y = PAD * 2 + SIDEBAR, 104
  local w, h = monitor.w - x - PAD, monitor.h - y - PAD
  local scale = math.min(w / area.w, h / area.h)
  local cw, ch = round(area.w * scale), round(area.h * scale)
  return setmetatable({
    owner = owner, output = output, port = output:port(),
    ctx = ctx, ht = ctx.ht, area = area, monitor = monitor, draft = draft,
    rounding = theme.from(ctx),
    selected = draft[1] and draft[1].id, page = 1,
    scale = scale, canvas = box(x + round((w - cw) / 2), y + round((h - ch) / 2), cw, ch),
    conns = {}, mouse = { x = -1, y = -1 },
  }, Editor)
end

function Editor:size(w, h)
  local ht = self.ht
  return ht.dynamic_size(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, w, h)
end

function Editor:put(parent, el, x, y)
  local ht = self.ht
  el:set_position_mode(ht.HT_POSITION_ABSOLUTE)
  el:set_absolute_position(ht.vec2(x, y))
  parent:add_child(el)
  return el
end

function Editor:rect(parent, r, fill, border, rounding)
  local ht = self.ht
  local fg = util.hex(ht, fill)
  local bg = border and util.hex(ht, border)
  local builder = ht.RectangleBuilder.begin()
    :size(self:size(r.w, r.h)):color(function() return fg end)
    :border_thickness(bg and 1 or 0):rounding(rounding or 0)
  if bg then builder:border_color(function() return bg end) end
  return self:put(parent, builder:commence(), r.x, r.y)
end

function Editor:label(parent, str, x, y, w, role, color)
  return self:put(parent, Modal.text(self.ht, str, {
    role = role, color = color, fill = false,
    clamp = self.ht.vec2(math.max(24, w), 38),
  }), x, y)
end

function Editor:icon(parent, name, x, y, px, color)
  local icon = Icons[name]
  if not icon or not self.ht.ImageBuilder then return false end
  local el = self.ht.ImageBuilder.begin():data(Icons.svg(icon, color or colors.fg_secondary, px)):size(self:size(px, px)):commence()
  self:put(parent, el, x, y)
  return true
end

function Editor:button(r, label, onClick, variant, role, iconName)
  local active = onClick ~= nil
  local fill = active and (variant == "primary" and colors.accent_bg or colors.surface) or colors.bg_deep
  self:rect(self.graphics, r, fill, variant == "primary" and active and colors.accent or colors.border, self.rounding)
  local offset = self:icon(self.graphics, iconName, r.x + 10, r.y + 9, 16) and 34 or 10
  self:label(self.graphics, label, r.x + offset, r.y + 7, r.w - offset - 10, role or "body", active and colors.fg or colors.fg_muted)
  if active then self.buttons[#self.buttons + 1] = { bounds = r, click = onClick } end
end

function Editor:pageAction(r, delta, enabled)
  local hint = delta < 0 and "Previous page" or "Next page"
  local focused = enabled and self.pageFocus == delta
  self:rect(self.graphics, r, focused and colors.hover or (enabled and colors.surface or colors.bg_deep),
    focused and colors.accent or colors.border, self.rounding)
  local icon = delta < 0 and "chevron_left" or "chevron_right"
  if not self:icon(self.graphics, icon, r.x + (r.w - 16) // 2, r.y + (r.h - 16) // 2, 16,
      enabled and colors.fg or colors.fg_muted) then
    self:label(self.graphics, delta < 0 and "Prev" or "Next", r.x + 6, r.y + 7, r.w - 12, "caption")
  end
  if enabled then
    local entry = {bounds = r, hint = hint, actionLabel = hint, delta = delta, click = function()
      self.page = self.page + delta
      self.pageFocus = delta
      self:paint()
    end}
    self.pageActions[#self.pageActions + 1] = entry
    self.buttons[#self.buttons + 1] = entry
  end
end

function Editor:updatePageHint()
  if not self.pageHint then return end
  local focused, hovered
  for _, entry in ipairs(self.pageActions) do
    if self.pageFocus == entry.delta then focused = entry.hint end
    if Layout.hit(entry.bounds, self.mouse.x, self.mouse.y) then hovered = entry.hint end
  end
  local text = hovered or focused or ""
  if self.pageHintText ~= text then
    self.pageHintText = text
    self.pageHint:set_text(text)
  end
end

function Editor:selection()
  for i, r in ipairs(self.draft) do
    if r.id == self.selected then return r, i end
  end
end

function Editor:markChanged()
  self.dirty, self.reset, self.error = true, false, nil
end

function Editor:add(def)
  local area = self.area
  local offset = #self.draft * 20
  local x = (area.w - def.width) / 2 + offset
  local y = (area.h - def.height) / 2 + offset
  local r = Layout.fit(def, area, { id = def.id, x = x, y = y, w = def.width, h = def.height })
  self.draft[#self.draft + 1] = r
  self.selected = r.id
  self:markChanged()
  self:paint()
end

function Editor:remove()
  local rect, index = self:selection()
  if not rect or self.owner.definitions[rect.id].required then return end
  table.remove(self.draft, index)
  local nextRect = self.draft[math.min(index, #self.draft)]
  self.selected, self.editingStyle = nextRect and nextRect.id, nil
  self:markChanged()
  self:paint()
end

function Editor:resetConfig()
  self.draft = self.owner:rectangles(self.port, true, self.area)
  self.selected, self.editingStyle = self.draft[1] and self.draft[1].id, nil
  self.dirty, self.reset, self.error = true, true, nil
  self:paint()
end

function Editor:finish(save)
  if self.pending then return end
  self.pending = true
  self.ctx.backend:add_idle(function()
    if self.owner.editor ~= self then return end
    self.pending = nil
    if save then
      local draft = self.draft
      if self.reset then draft = nil end
      local ok, err = self.owner:save(self.output, draft)
      if not ok then
        self.error = "Not saved. See shell log."
        util.log("error", "%s save: %s", self.owner.layoutTitle or "Desktop layout", tostring(err))
        self:paint()
        return
      end
    end
    self.owner:cancelEdit()
  end)
end

function Editor:screenBox(r)
  local c, scale = self.canvas, self.scale
  local x, y = round(r.x * scale), round(r.y * scale)
  return box(c.x + x, c.y + y,
    math.max(1, round((r.x + r.w) * scale) - x), math.max(1, round((r.y + r.h) * scale) - y))
end

function Editor:grip(r)
  local w, h = math.min(GRIP, r.w), math.min(GRIP, r.h)
  return box(r.x + r.w - w, r.y + r.h - h, w, h)
end

function Editor:drawCard(r)
  local rect = self:screenBox(r)
  local selected = r.id == self.selected
  local def = self.owner.definitions[r.id]
  local preview = self.owner.drawPreview
  local fill, outline
  if self.owner.appearance then fill, outline = self.owner:appearance(r) end
  local bg = self:rect(self.graphics, rect, fill or colors.transparent,
    selected and colors.accent or outline or colors.border, self.rounding)
  local caption
  if preview then
    bg:set_grouped(true)
    preview(self.owner, bg, r, rect, self.scale)
  else
    local offset = rect.w >= 62 and self:icon(bg, def.icon, 8, 8, 16) and 30 or 9
    caption = self:label(bg, def.title, offset, 6, rect.w - offset - 9, "body")
  end
  local grip
  if selected and not def.fixed_size then
    local g = self:grip(rect)
    grip = self:rect(self.graphics, g, colors.accent, nil, 4)
  end
  self.nodes[r.id] = { bg = bg, caption = caption, grip = grip }
end

local function geometry(r)
  return ("%d, %d  ·  %d × %d"):format(r.x, r.y, r.w, r.h)
end

function Editor:stylePanel(rect)
  local g, x = self.graphics, PAD
  local role = self.owner:style(rect)
  local _, _, opacity = self.owner:appearance(rect)
  self:button(box(x, 150, SIDEBAR, 32), "Back to widgets", function()
    self.editingStyle = nil
    self:paint()
  end)
  self:label(g, "Background color", x, 188, SIDEBAR, "caption")
  local choices = {{ false, "Default" }, table.unpack(Appearance.choices)}
  for i, choice in ipairs(choices) do
    local value, label = choice[1], choice[2]
    local active = value == (role or false)
    self:button(box(x + ((i - 1) % 2) * 104, 208 + ((i - 1) // 2) * 32, 100, 28), label, function()
      if value then
        if rect.background == value then return end
        rect.background = value
      else
        if rect.background == nil and rect.opacity == nil then return end
        rect.background, rect.opacity = nil, nil
      end
      self:markChanged()
      self:paint()
    end, active and "primary" or nil, "caption")
  end
  local function setOpacity(value)
    rect.opacity = value
    self:markChanged()
    self:paint()
  end
  self:label(g, ("Opacity %d%%"):format(opacity), x, 280, 120, "caption")
  self:button(box(x + 120, 273, 38, 30), "−", opacity > 0 and function()
    setOpacity(math.max(0, opacity - 10))
  end or nil)
  self:button(box(x + 166, 273, 38, 30), "+", opacity < 100 and function()
    setOpacity(math.min(100, opacity + 10))
  end or nil)
end

function Editor:widgetList(selected)
  local g, x, sidebar, h = self.graphics, PAD, SIDEBAR, self.monitor.h
  local def = selected and self.owner.definitions[selected.id]
  local toggle = def and def.toggle
  if def and def.required then
    self:button(box(x, 150, sidebar, 34), "Required field")
  elseif toggle then
    local on = self.owner:toggleValue(selected)
    self:button(box(x, 150, 86, 34), "Remove", function() self:remove() end, nil, "caption")
    self:button(box(x + 94, 150, sidebar - 94, 34), toggle.title .. (on and " on" or " off"), function()
      selected.toggle = not on
      self:markChanged()
      self:paint()
    end, on and "primary" or nil)
  else
    self:button(box(x, 150, sidebar, 34), "Remove widget", selected and function() self:remove() end)
  end
  local startY, pitch, height = 234, 39, 34
  if self.owner.appearance then
    self:button(box(x, 190, sidebar, 30), "Background…", selected and function()
      self.editingStyle = true
      self:paint()
    end)
    startY, pitch, height = 244, 33, 30
  end
  self:label(g, "Add widget", x, startY - 25, sidebar, "title")

  local present = {}
  for _, r in ipairs(self.draft) do present[r.id] = true end
  local available = {}
  for id, def in pairs(self.owner.definitions) do
    if not present[id] then available[#available + 1] = def end
  end
  table.sort(available, function(a, b)
    if a.title == b.title then return a.id < b.id end
    return a.title < b.title
  end)
  local space = h - 92 - startY
  local rows = math.max(1, space // pitch)
  if #available > rows then rows = math.max(1, (space - 54) // pitch) end
  local pages = math.max(1, math.ceil(#available / rows))
  self.page = math.min(self.page, pages)
  for i = 1, rows do
    local def = available[(self.page - 1) * rows + i]
    if not def then break end
    self:button(box(x, startY + (i - 1) * pitch, sidebar, height), def.icon and def.title or "+  " .. def.title,
      function() self:add(def) end, nil, nil, def.icon)
  end
  if #available == 0 then
    local status = next(self.owner.definitions) and "All widgets added" or "No widgets enabled"
    self:label(g, status, x, startY, sidebar, "caption")
  elseif pages > 1 then
    local y = startY + rows * pitch
    self:pageAction(box(x, y, 44, 32), -1, self.page > 1)
    self:label(g, ("%d/%d"):format(self.page, pages), x + 82, y + 7, 50, "caption")
    self:pageAction(box(x + sidebar - 44, y, 44, 32), 1, self.page < pages)
    self.pageHint = self:label(g, "", x, y + 34, sidebar, "caption")
    self:updatePageHint()
  end
end

function Editor:paint()
  self.graphics:clear_children()
  self.buttons, self.nodes, self.pageActions = {}, {}, {}
  self.pageHint, self.pageHintText = nil, nil
  local w, h, c = self.monitor.w, self.monitor.h, self.canvas
  local x, sidebar = PAD, SIDEBAR
  local g = self.graphics

  self:label(g, self.owner.editTitle or "Edit desktop", x, 18, sidebar, "title")
  self:label(g, self.port, x, 50, sidebar, "caption")
  local selected = self:selection()
  self:label(g, selected and self.owner.definitions[selected.id].title or "No widget selected", x, 96, sidebar, "body")
  self.detail = self:label(g, selected and geometry(selected) or "Select one in the preview", x, 124, sidebar, "caption")
  if selected and self.editingStyle then self:stylePanel(selected) else self:widgetList(selected) end

  if self.pageFocus then
    local hasFocus = false
    for _, entry in ipairs(self.pageActions) do if entry.delta == self.pageFocus then hasFocus = true end end
    if not hasFocus then self.pageFocus = nil end
  end

  local y = h - 92
  self:button(box(x, y, sidebar, 34), self.owner.resetLabel or "Reset to config", function() self:resetConfig() end)
  self:button(box(x, y + 38, 82, 34), "Cancel", function() self:finish(false) end)
  self:button(box(x + 90, y + 38, sidebar - 90, 34), "Save",
    self.dirty and function() self:finish(true) end or nil, "primary")
  if self.error then
    self:label(g, self.error, x, 71, sidebar, "caption", colors.warning)
  end

  local baseX = PAD * 2 + SIDEBAR
  self:label(g, ("%d × %d %s"):format(self.area.w, self.area.h, self.owner.areaLabel or "usable desktop"), baseX, 22, w - baseX - PAD, "title")
  self:label(g, "Drag to move. Drag the highlighted corner to resize.", baseX, 55, w - baseX - PAD, "caption")
  self:label(g, "Tab selects · Arrows move · Shift + arrows resize", baseX, 76, w - baseX - PAD, "caption")
  local canvas = self:rect(g, c, colors.bg_deep, colors.border, self.rounding)
  if self.owner.drawBackdrop then self.owner:drawBackdrop(canvas, self.port) end
  if #self.draft == 0 then
    self:label(g, "Add a widget to start", c.x + 16, c.y + 16, c.w - 32, "caption")
  end
  for _, r in ipairs(self.draft) do if r ~= selected then self:drawCard(r) end end
  if selected then self:drawCard(selected) end
end

function Editor:adjust(index, origin, dx, dy, resize)
  local def = self.owner.definitions[origin.id]
  local r
  if resize and def.fixed_size then return end
  if resize then
    r = Layout.resize(def, self.area, origin, origin.w + dx, origin.h + dy)
  else
    r = Layout.fit(def, self.area, util.merge(origin, { x = origin.x + dx, y = origin.y + dy }))
  end
  local prev = self.draft[index]
  if r.x == prev.x and r.y == prev.y and r.w == prev.w and r.h == prev.h then return end
  self.draft[index] = r
  self:markChanged()
  local node, rect = self.nodes[r.id], self:screenBox(r)
  local ht = self.ht
  if resize then
    node.bg:rebuild():size(self:size(rect.w, rect.h)):commence()
    if node.caption then
      node.caption:rebuild():clamp_size(ht.vec2(math.max(24, rect.w - 18), 38)):commence()
    end
  end
  node.bg:set_absolute_position(ht.vec2(rect.x, rect.y))
  if node.grip then
    local grip = self:grip(rect)
    node.grip:set_absolute_position(ht.vec2(grip.x, grip.y))
  end
  self.detail:set_text(geometry(r))
end

function Editor:pointerMove(p)
  self.mouse = { x = p.x, y = p.y }
  local drag = self.drag
  if not drag then self:updatePageHint() end
  if drag then
    self:adjust(drag.index, drag.from, (p.x - drag.x) / self.scale, (p.y - drag.y) / self.scale, drag.resize)
  end
end

function Editor:pointerButton(button, down)
  if button ~= 1 or self.pending then return end
  local p = self.mouse
  if not down then
    local release = self.pressed
    self.pressed = nil
    if self.drag then self.drag = nil; self:paint() end
    if release and Layout.hit(release.bounds, p.x, p.y) then release.click() end
    return
  end
  for _, b in ipairs(self.buttons) do
    if Layout.hit(b.bounds, p.x, p.y) then self.pressed = b; return end
  end
  self.pageFocus = nil
  local r, i = self:selection()
  if not r or not Layout.hit(self:screenBox(r), p.x, p.y) then
    r, i = nil, nil
    for n = #self.draft, 1, -1 do
      local item = self.draft[n]
      if Layout.hit(self:screenBox(item), p.x, p.y) then r, i = item, n; break end
    end
  end
  if not r then return end
  local grip = self:grip(self:screenBox(r))
  local resize = r.id == self.selected and not self.owner.definitions[r.id].fixed_size and Layout.hit(grip, p.x, p.y)
  if r.id ~= self.selected then self.selected, self.editingStyle = r.id, nil; self:paint() end
  self.drag = { index = i, from = r, x = p.x, y = p.y, resize = resize }
end

function Editor:key(ev)
  if not ev.down or self.pending then return end
  local sym, keys = ev.xkb_keysym, Modal.KEY
  if sym == keys.ESCAPE then self:finish(false); return end
  if self.drag or self.pressed then return end
  local r, index = self:selection()
  local pageActions = self.pageActions or {}
  if sym == keys.TAB or sym == keys.SHIFT_TAB then
    local shift = (sym == keys.SHIFT_TAB) or (((ev.modmask or 0) & (self.ht.HT_MODIFIER_SHIFT or 0)) ~= 0)
    local count = #self.draft + #pageActions
    if count == 0 then return end
    local at = index or (shift and 1 or 0)
    for i, entry in ipairs(pageActions) do if entry.delta == self.pageFocus then at = #self.draft + i end end
    local nextIdx = (at - 1 + (shift and -1 or 1)) % count + 1
    local nextPage = pageActions[nextIdx - #self.draft]
    self.pageFocus = nextPage and nextPage.delta or nil
    if self.draft[nextIdx] then self.selected, self.editingStyle = self.draft[nextIdx].id, nil end
    self:paint()
    return
  end
  if self.pageFocus then
    if sym == keys.RETURN or sym == keys.KP_ENTER or sym == keys.SPACE then
      for _, entry in ipairs(pageActions) do
        if entry.delta == self.pageFocus then entry.click(); break end
      end
    end
    return
  end
  if sym == keys.RETURN and self.dirty then self:finish(true); return end
  if sym == 0xffff then self:remove(); return end -- Delete
  if r then
    local dx = sym == keys.LEFT and -8 or (sym == keys.RIGHT and 8 or 0)
    local dy = sym == keys.UP and -8 or (sym == keys.DOWN and 8 or 0)
    if dx == 0 and dy == 0 then return end
    local shift = ((ev.modmask or 0) & (self.ht.HT_MODIFIER_SHIFT or 0)) ~= 0
    self:adjust(index, r, dx, dy, shift)
    self:paint()
  end
end

function Editor:open()
  local ht = self.ht
  self.win = assert(ht.WindowBuilder.begin():type(ht.HT_WINDOW_LAYER)
    :app_title(self.owner.layoutTitle or "Desktop layout"):app_class(self.owner.editorClass or "ht-desktop-editor")
    :preferred_output(self.output):preferred_size(ht.vec2(0, 0))
    :layer(3):anchor(15):exclusive_zone(-1):kb_interactive(1):commence())
  local root = self.win:root()
  local backdrop = util.hex(ht, colors.bg)
  local full = ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1)
  self.graphics = ht.RectangleBuilder.begin():size(full)
    :color(function() return backdrop end):border_thickness(0):commence()
  root:add_child(self.graphics)
  local hit = ht.NullBuilder.begin():size(full):commence()
  hit:set_receives_mouse(true)
  root:add_child(hit)
  hit:set_mouse_enter(function(p) if p then self:pointerMove(p) end end)
  hit:set_mouse_move(function(p) self:pointerMove(p) end)
  hit:set_mouse_button(function(button, down) self:pointerButton(button, down) end)
  hit:set_mouse_leave(function()
    self.pressed = nil
    if self.drag then self.drag = nil; self:paint() end
  end)
  self.conns[#self.conns + 1] = self.win:on_keyboard_key(function(ev) self:key(ev) end)
  local function close() self.owner:cancelEdit() end
  self.conns[#self.conns + 1] = self.win:on_layer_closed(close)
  self.conns[#self.conns + 1] = self.output:on_removed(close)
  self:paint()
  self.win:open()
end

function Editor:close()
  for _, c in ipairs(self.conns) do pcall(function() c:disconnect() end) end
  self.conns = {}
  if self.win then self.win:close(); self.win = nil end
end

-- Both editors are ordinary, unlocked previews. Only one owns the keyboard.
function Editor.toggle(owner, other, explicit, hypr, areaFor)
  local app, backend = owner.app, owner.app.ctx.backend
  backend:add_idle(function()
    if owner.editor then owner:cancelEdit(); return end
    if app:isLocked() or (app.screenshot and app.screenshot:isActive()) then return end
    local output, state = nil, hypr.state or {}
    for _, candidate in ipairs(backend:get_outputs()) do
      if candidate == explicit or candidate:port() == (explicit or state.focused) then
        output = candidate
        break
      end
      if not explicit and not output then output = candidate end
    end
    local port = output and output:port()
    local monitor = port and (state.output_sizes or {})[port]
    local area = areaFor(monitor)
    if not area or monitor.w < 540 or monitor.h < 400 then
      hypr.notify(("%s needs an available output of at least 540 × 400."):format(owner.layoutTitle or "Desktop layout"))
      return
    end
    if other then other:cancelEdit() end
    if app.panel then app.panel:closeAll() end
    local editor = Editor.new(owner, output, monitor, area)
    owner.editor = editor
    local ok, err = pcall(editor.open, editor)
    if not ok then
      owner:cancelEdit()
      util.log("error", "%s editor: %s", owner.layoutTitle or "Desktop layout", tostring(err))
    end
  end)
end

return Editor
