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
  if not backend or not backend.getOutputs then return nil end
  local outputs = backend:getOutputs() or {}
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
    local modal = require("lib.modal").new(self.app.ctx, {
      title = plugin.panel.title or id,
      header = plugin.panel.header,
      width = plugin.panel.width or 420,
      height = plugin.panel.height or 360,
      padding = plugin.panel.padding,
      gap = plugin.panel.gap,
      output = output,
      namespace = "ht-" .. id,
      on_close = function()
        if self.openId ~= id then return end
        self.modal = nil
        self:close()
      end,
    })
    self.modal = modal
    parent = modal.body
    modal:open()
  end
  local view = Controls.view(self.app.ctx, parent, self.modal)
  if plugin.panel.open then
    local opened, err = pcall(plugin.panel.open, view, self.app.shell)
    if not opened then util.log("error", "%s.panel: %s", id, tostring(err)) end
  end
  self.view = view
  if self.onOpen then self.onOpen(id, output, view) end
end

return Panel
