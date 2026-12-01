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
  return setmetatable({ app = app, openId = nil, output = nil, legacyById = {} }, Panel)
end

function Panel:close()
  if not self.openId then return end
  local id = self.openId
  self.openId = nil
  self.output = nil
  local legacy = self.legacyById[id]
  if legacy and legacy.close then pcall(function() legacy:close() end) end
  if self.view and self.view.destroy then pcall(function() self.view:destroy() end) end
  self.view = nil
  if self.modal and self.modal.close then pcall(function() self.modal:close() end) end
  self.modal = nil
  if self.onClose then self.onClose(id) end
end

function Panel:outputRemoved(output)
  if self.output and output and self.output == output then self:close() end
end

local function resolve(app, output, preferFocused)
  if output then return output end
  local backend = app.ctx and app.ctx.backend
  if not backend or not backend.get_outputs then return nil end
  local outputs = backend:get_outputs() or {}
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

-- Query logical cursor and monitor geometry from Hyprland for click-anchored placement.
local function queryAnchor()
  local out = util.capture(
    "hyprctl repl 'local c=hl.get_cursor_pos(); local m=hl.get_monitor_at_cursor(); "
    .. "return string.format(\"%d %d %d %d %d %d %.4f %d %s\", math.floor(c.x), math.floor(c.y), "
    .. "math.floor(m.x), math.floor(m.y), math.floor(m.width), math.floor(m.height), m.scale or 1, "
    .. "math.floor(m.transform or 0), tostring(m.name or \"\"))' 2>/dev/null"
  )
  local cx, cy, mx, my, mw, mh, scale, transform, name =
    out:match("(-?%d+)%s+(-?%d+)%s+(-?%d+)%s+(-?%d+)%s+(%d+)%s+(%d+)%s+([%d%.]+)%s+(%d+)%s*(%S*)")
  if not cx then return nil end
  scale = tonumber(scale) or 1
  if scale <= 0 then scale = 1 end
  local w, h = math.floor(tonumber(mw) / scale), math.floor(tonumber(mh) / scale)
  if (tonumber(transform) or 0) % 2 == 1 then w, h = h, w end
  return {
    x = tonumber(cx) - tonumber(mx),
    y = tonumber(cy) - tonumber(my),
    w = w,
    h = h,
    output = name ~= "" and name or nil,
  }
end

function Panel.computePosition(anchor, cardW, cardH, barCfg)
  if not anchor or not anchor.w or not anchor.h or anchor.w <= 0 or anchor.h <= 0 then return nil end
  barCfg = barCfg or {}
  local pos = barCfg.position or "top"
  local barSize = barCfg.size or 32
  local m = barCfg.margin or {}

  local minX, maxX = EDGE_PAD, math.max(EDGE_PAD, anchor.w - cardW - EDGE_PAD)
  local minY, maxY = EDGE_PAD, math.max(EDGE_PAD, anchor.h - cardH - EDGE_PAD)
  local x, y

  if pos == "top" then
    local barEdge = barSize + (m.top or 0) + (m.bottom or 0)
    minY = math.max(EDGE_PAD, barEdge + BAR_GAP)
    maxY = math.max(minY, anchor.h - cardH - EDGE_PAD)
    x = math.floor(anchor.x - cardW / 2)
    y = (anchor.y <= barEdge + BAR_GAP) and minY or math.floor(anchor.y - cardH / 2)
  elseif pos == "bottom" then
    local barEdge = barSize + (m.bottom or 0) + (m.top or 0)
    maxY = math.max(minY, anchor.h - barEdge - cardH - BAR_GAP)
    x = math.floor(anchor.x - cardW / 2)
    y = (anchor.y >= anchor.h - barEdge - BAR_GAP) and maxY or math.floor(anchor.y - cardH / 2)
  elseif pos == "left" then
    local barEdge = barSize + (m.left or 0) + (m.right or 0)
    minX = math.max(EDGE_PAD, barEdge + BAR_GAP)
    maxX = math.max(minX, anchor.w - cardW - EDGE_PAD)
    x = (anchor.x <= barEdge + BAR_GAP) and minX or math.floor(anchor.x - cardW / 2)
    y = math.floor(anchor.y - cardH / 2)
  else
    local barEdge = barSize + (m.right or 0) + (m.left or 0)
    maxX = math.max(minX, anchor.w - barEdge - cardW - BAR_GAP)
    x = (anchor.x >= anchor.w - barEdge - BAR_GAP) and maxX or math.floor(anchor.x - cardW / 2)
    y = math.floor(anchor.y - cardH / 2)
  end

  x = math.max(minX, math.min(maxX, x))
  y = math.max(minY, math.min(maxY, y))
  return { x = x, y = y }
end

function Panel:toggle(id, output)
  if self.openId == id then
    self:close()
    return
  end
  if self.openId then self:close() end
  output = resolve(self.app, output, PREFER_FOCUSED[id])
  local plugin = self.app.plugins and self.app.plugins.byId[id]
  if not plugin or not plugin.panel then
    util.log("error", "panel %s is not provided", tostring(id))
    return
  end
  self.openId = id
  self.output = output
  local parent
  if self.app.ctx and self.app.ctx.ht and self.app.ctx.ht.WindowBuilder then
    local Modal = require("lib.modal")
    local modalOpts = {
      title = plugin.panel.title or id,
      header = plugin.panel.header,
      width = plugin.panel.width or 420,
      height = plugin.panel.height or 360,
      min_height = plugin.panel.min_height,
      fixed_height = plugin.panel.fixed_height,
      padding = plugin.panel.padding,
      gap = plugin.panel.gap,
      output = output,
      namespace = "ht-" .. id,
      on_close = function()
        if self.openId ~= id then return end
        self.modal = nil
        self:close()
      end,
    }
    local mode = self.app.config and self.app.config.panel and self.app.config.panel.position or "center"
    if mode == "click" then
      local anchor = (self.queryAnchor or queryAnchor)()
      local port = output and output.port and output:port() or nil
      if anchor and (not port or not anchor.output or anchor.output == port) then
        local barCfg = self.app.config and self.app.config.bar
        modalOpts.positioner = function(w, h)
          return Panel.computePosition(anchor, w, h, barCfg)
        end
        local cardW, cardH = Modal.cardSize(modalOpts)
        modalOpts.position = modalOpts.positioner(cardW, cardH)
      end
    end
    local modal = Modal.new(self.app.ctx, modalOpts)
    self.modal = modal
    parent = modal.body
  end
  local view = Controls.view(self.app.ctx, parent, self.modal)
  if plugin.panel.open then
    local opened, err = pcall(plugin.panel.open, view, self.app.shell)
    if not opened then util.log("error", "%s.panel: %s", id, tostring(err)) end
  end
  if view.fit then pcall(function() view:fit() end) end
  if self.modal then self.modal:open() end
  self.view = view
  if self.onOpen then self.onOpen(id, output, view) end
end

return Panel
