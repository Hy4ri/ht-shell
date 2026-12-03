-- One panel at a time. A plugin fills a host view. It does not open a window.
local Controls = require("lib.controls")
local util = require("lib.util")

local PREFER_FOCUSED = {
  volume = true, brightness = true, emoji = true, launcher = true,
  settings = true, power = true, control_center = true,
}

local Panel = {}
Panel.__index = Panel

function Panel.new(app)
  return setmetatable({ app = app, openId = nil, output = nil, legacyById = {}, windows = {} }, Panel)
end

function Panel:isOpen(id)
  if id == nil then return self.openId ~= nil end
  return self.openId == id or self.windows[id] ~= nil
end

function Panel:close(id)
  if id and self.windows[id] then
    local entry = self.windows[id]
    self.windows[id] = nil
    if entry.view and entry.view.destroy then pcall(function() entry.view:destroy() end) end
    entry.view = nil
    if entry.modal and entry.modal.close then pcall(function() entry.modal:close() end) end
    entry.modal = nil
    if self.onClose then self.onClose(id) end
    return
  end
  if id and self.openId ~= id then return end
  if not self.openId then return end
  local openId = self.openId
  self.openId = nil
  self.output = nil
  local legacy = self.legacyById[openId]
  if legacy and legacy.close then pcall(function() legacy:close() end) end
  if self.view and self.view.destroy then pcall(function() self.view:destroy() end) end
  self.view = nil
  if self.modal and self.modal.close then pcall(function() self.modal:close() end) end
  self.modal = nil
  if self.onClose then self.onClose(openId) end
end

function Panel:closeAll()
  self:close()
  local ids = {}
  for id in pairs(self.windows) do ids[#ids + 1] = id end
  for _, id in ipairs(ids) do self:close(id) end
end

function Panel:refreshColors()
  self:close()
  for id, entry in pairs(self.windows) do
    if id ~= "settings" then
      self:close(id)
    elseif entry.modal and entry.modal.refreshColors then
      -- The Settings editor repaints its own contents after Save.
      entry.modal:refreshColors()
    end
  end
end

function Panel:outputRemoved(output)
  if self.output and output and self.output == output then self:close() end
end

local function resolve(app, output, preferFocused)
  if output and type(output) ~= "string" then return output end
  local backend = app.ctx and app.ctx.backend
  if not backend or not backend.get_outputs then return nil end
  local outputs = backend:get_outputs() or {}
  if output then
    for _, item in ipairs(outputs) do
      if item.port and item:port() == output then return item end
    end
  end
  if preferFocused then
    local ok, hypr = pcall(require, "lib.hypr")
    local focused = ok and hypr.state and hypr.state.focused
    if focused and focused ~= "" then
      for _, item in ipairs(outputs) do
        if item.port and item:port() == focused then return item end
      end
    end
  end
  return outputs[1]
end

local EDGE_PAD = 8
local BAR_GAP = 6
local POPOVER_PAD = 12

function Panel.computePosition(anchor, cardW, cardH)
  local x, y
  if anchor.side == "top" then
    x, y = anchor.along - cardW / 2, anchor.edge + BAR_GAP
  elseif anchor.side == "bottom" then
    x, y = anchor.along - cardW / 2, anchor.edge - BAR_GAP - cardH
  elseif anchor.side == "left" then
    x, y = anchor.edge + BAR_GAP, anchor.along - cardH / 2
  else
    x, y = anchor.edge - BAR_GAP - cardW, anchor.along - cardH / 2
  end
  local function clamp(value, span, size)
    return math.max(EDGE_PAD, math.min(math.floor(value), span - size - EDGE_PAD))
  end
  return { x = clamp(x, anchor.w, cardW), y = clamp(y, anchor.h, cardH) }
end

function Panel.availableHeight(anchor)
  if not anchor or not anchor.h then return nil end
  local avail
  if anchor.side == "top" then
    avail = anchor.h - anchor.edge - BAR_GAP - EDGE_PAD
  elseif anchor.side == "bottom" then
    avail = anchor.edge - BAR_GAP - EDGE_PAD
  else
    avail = anchor.h - EDGE_PAD * 2
  end
  if avail <= 0 then return nil end
  return math.max(120, math.floor(avail))
end

function Panel.modalOptions(id, spec, opts)
  opts = opts or {}
  local mode = opts.mode or spec.placement or "bar"
  local popover = mode == "bar"
  local header = spec.header
  if header == nil then header = not popover end
  local backdrop = spec.backdrop
  if backdrop == nil and popover then backdrop = false end
  local padding = spec.padding
  if padding == nil and popover then padding = POPOVER_PAD end
  local modalOpts = {
    title = spec.title or id,
    header = header,
    width = spec.width or 420,
    height = spec.height or 360,
    min_height = spec.min_height,
    max_height = spec.max_height,
    fixed_height = spec.fixed_height,
    padding = padding,
    gap = spec.gap,
    backdrop = backdrop,
    output = opts.output,
    namespace = "ht-" .. id,
    on_close = opts.on_close,
  }
  local anchor = popover and opts.anchor or nil
  if anchor then
    if not modalOpts.fixed_height then
      local cap = Panel.availableHeight(anchor)
      if cap then
        if modalOpts.height > cap then modalOpts.height = cap end
        modalOpts.max_height = math.min(modalOpts.max_height or modalOpts.height, cap)
      end
    end
    modalOpts.positioner = function(w, h)
      return Panel.computePosition(anchor, w, h)
    end
  end
  return modalOpts
end

function Panel:toggle(id, output)
  local plugin = self.app.plugins and self.app.plugins.byId[id]
  local canOpen = plugin and plugin.panel and plugin.panel.can_open
  if type(canOpen) == "function" and not self:isOpen(id) and not canOpen(self.app.shell) then return end
  if plugin and plugin.panel and plugin.panel.window then
    if self.windows[id] then
      self:close(id)
      return
    end
    -- Dismiss any open overlay panel so it does not sit over the new window.
    if self.openId then self:close() end
    local entry = {}
    self.windows[id] = entry
    local parent
    if self.app.ctx and self.app.ctx.ht and self.app.ctx.ht.WindowBuilder then
      local Modal = require("lib.modal")
      local modal = Modal.new(self.app.ctx, {
        window = true,
        title = plugin.panel.title or id,
        header = plugin.panel.header,
        width = plugin.panel.width or 720,
        height = plugin.panel.height or 520,
        min_width = plugin.panel.min_width,
        min_height = plugin.panel.min_height,
        max_width = plugin.panel.max_width,
        max_height = plugin.panel.max_height,
        resizable = plugin.panel.resizable,
        fixed_height = true,
        close_on_escape = plugin.panel.close_on_escape,
        padding = plugin.panel.padding,
        gap = plugin.panel.gap,
        namespace = "ht-" .. id,
        on_close = function()
          if self.windows[id] ~= entry then return end
          entry.modal = nil
          self:close(id)
        end,
      })
      entry.modal = modal
      parent = modal.body
    end
    local view = Controls.view(self.app.ctx, parent, entry.modal)
    entry.view = view
    if plugin.panel.open then
      local opened, err = pcall(plugin.panel.open, view, self.app.shell)
      if not opened then util.log("error", "%s.panel: %s", id, tostring(err)) end
    end
    if entry.modal then entry.modal:open() end
    if self.onOpen then self.onOpen(id, nil, view) end
    return
  end

  if self.openId == id then
    self:close()
    return
  end
  if self.openId then self:close() end
  local click = self.app.barClick
  output = resolve(self.app, output or (click and click.bar.output), PREFER_FOCUSED[id])
  if not plugin or not plugin.panel then
    util.log("error", "panel %s is not provided", tostring(id))
    return
  end
  self.openId = id
  self.output = output
  local parent
  if self.app.ctx and self.app.ctx.ht and self.app.ctx.ht.WindowBuilder then
    local Modal = require("lib.modal")
    local placements = self.app.config and self.app.config.panels
    local mode = placements and placements[id] or plugin.panel.placement or "bar"
    local anchor
    if mode == "bar" and click and output and output:port() == click.bar.port then
      anchor = click.bar:panelAnchor(click)
    end
    local modalOpts = Panel.modalOptions(id, plugin.panel, {
      mode = mode,
      output = output,
      anchor = anchor,
      on_close = function()
        if self.openId ~= id then return end
        self.modal = nil
        self:close()
      end,
    })
    if modalOpts.positioner then
      local cardW, cardH = Modal.cardSize(modalOpts)
      modalOpts.position = modalOpts.positioner(cardW, cardH)
    end
    local modal = Modal.new(self.app.ctx, modalOpts)
    self.modal = modal
    parent = modal.body
  end
  local view = Controls.view(self.app.ctx, parent, self.modal)
  if plugin.panel.open then
    local opened, err = pcall(plugin.panel.open, view, self.app.shell, output and output:port())
    if not opened then util.log("error", "%s.panel: %s", id, tostring(err)) end
  end
  if view.fit then pcall(function() view:fit() end) end
  if self.modal then self.modal:open() end
  self.view = view
  if self.onOpen then self.onOpen(id, output, view) end
end

return Panel
