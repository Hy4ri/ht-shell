-- Opt-in plugin cards above wallpaper and behind regular windows.
local Appearance = require("lib.desktop_appearance")
local Controls = require("lib.controls")
local Icons = require("lib.bar_icons")
local Layout = require("lib.desktop_layout")
local ScreenPosition = require("lib.screen_position")
local theme = require("lib.theme")
local util = require("lib.util")

local Desktop = {}
Desktop.__index = Desktop

local LAYER_BOTTOM, MARGIN, GAP, PAD = 1, 16, 10, 14
local CORNERS = {
  ["top-left"] = true, ["top-right"] = true,
  ["bottom-left"] = true, ["bottom-right"] = true,
}

local function describe(id, spec)
  return {
    id = id, title = spec.title or id, setup = spec.setup,
    width = spec.width or 248, height = spec.height or 120,
    min_width = spec.min_width, min_height = spec.min_height,
    toggle = spec.toggle, icon = Icons[spec.icon] and spec.icon or nil, unframed = spec.unframed,
  }
end

function Desktop.definitions(plugins)
  local byId = {}
  for id, mod in pairs(plugins.byId) do
    if mod.desktop then byId[id] = describe(id, mod.desktop) end
  end
  for id, mod in pairs(plugins.byId) do
    for name, spec in pairs(mod.desktops or {}) do
      local key = id .. "." .. name
      if not byId[key] then
        byId[key] = describe(key, spec)
      else
        util.log("warn", "desktop: card ID %q already exists", key)
      end
    end
  end
  return byId
end

function Desktop.resolve(config, plugins, warn, definitions)
  warn = warn or function(message) util.log("warn", "desktop: %s", message) end
  local cards, seen = {}, {}
  local entries = config and config.widgets
  if entries == nil then return cards end
  if type(entries) ~= "table" then
    warn("widgets must be a list")
    return cards
  end
  definitions = definitions or Desktop.definitions(plugins)
  for index, raw in ipairs(entries) do
    local entry = type(raw) == "string" and { raw } or raw
    local id = type(entry) == "table" and entry[1]
    local def = type(id) == "string" and definitions[id]
    if not def then
      warn(("widgets[%d] needs an enabled plugin with a desktop card"):format(index))
    elseif seen[id] then
      warn(("duplicate card %q"):format(id))
    else
      local position, valid = ScreenPosition.normalize(entry.position, "bottom-right")
      local outputs = entry.outputs
      if (entry.position ~= nil and not valid)
          or not CORNERS[position] then
        warn(("%q needs a corner position"):format(id))
      elseif outputs ~= nil and type(outputs) ~= "table" then
        warn(("%q outputs must be a list"):format(id))
      elseif entry.options ~= nil and type(entry.options) ~= "table" then
        warn(("%q options must be a table"):format(id))
      else
        seen[id] = true
        local ports
        if outputs then
          ports = {}
          for _, port in ipairs(outputs) do
            if type(port) == "string" then ports[port] = true end
          end
        end
        local card = util.merge(def)
        card.outputs, card.position, card.options = ports, position, entry.options
        if Appearance.validBackground(entry.background) then
          card.background = entry.background
        elseif entry.background ~= nil then
          warn(("%q background must be bg, surface, or accent_bg"):format(id))
        end
        if Appearance.validOpacity(entry.opacity) then
          card.opacity = entry.opacity
        elseif entry.opacity ~= nil then
          warn(("%q opacity must be a whole number from 0 to 100"):format(id))
        end
        cards[#cards + 1] = card
      end
    end
  end
  return cards
end

function Desktop.plan(cards, port)
  local result, offsets = {}, {}
  for _, card in ipairs(cards) do
    if not card.outputs or card.outputs[port] then
      local offset = offsets[card.position] or MARGIN
      local resolved = util.merge(card)
      resolved.pos = ScreenPosition.layout(card.position, MARGIN, offset)
      result[#result + 1] = resolved
      offsets[card.position] = offset + card.height + GAP
    end
  end
  return result
end

local function closeCard(card)
  if card.closed then return end
  card.closed = true
  if card.connection then card.connection:disconnect() end
  if card.view then card.view:destroy() end
  if card.win then card.win:close() end
  card.connection, card.view, card.win = nil, nil, nil
end

local function openCard(app, output, spec)
  local ht, pos = app.ctx.ht, spec.pos
  local name = "ht-desktop-" .. spec.id
  local card = {}
  local ok, err = pcall(function()
    card.win = assert(ht.WindowBuilder.begin()
      :type(ht.HT_WINDOW_LAYER)
      :app_title(name)
      :app_class(name)
      :preferred_output(output)
      :preferred_size(ht.vec2(spec.width, spec.height))
      :layer(LAYER_BOTTOM)
      :anchor(pos.anchor)
      :exclusive_zone(0)
      :margin_top_left(ht.vec2(pos.left, pos.top))
      :margin_bottom_right(ht.vec2(pos.right, pos.bottom))
      :kb_interactive(0)
      :commence())
    local root = card.win:root()
    local parent = root
    local fill, outline, opacity = Appearance.resolve(spec, spec.background, spec.opacity)
    if opacity > 0 then
      local bg, border = util.hex(ht, fill), outline and util.hex(ht, outline)
      parent = ht.RectangleBuilder.begin()
        :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
        :color(function() return bg end)
        :border_thickness(border and 1 or 0)
        :rounding(theme.from(app.ctx))
      if border then parent:border_color(function() return border end) end
      parent = parent:commence()
      root:add_child(parent)
    end
    local body = ht.ColumnLayoutBuilder.begin()
      :size(ht.dynamic_size(ht.HT_SIZE_PERCENT, ht.HT_SIZE_PERCENT, 1, 1))
      :gap(8)
      :commence()
    body:set_margin(PAD)
    parent:add_child(body)

    local textWidth = math.max(1, spec.width - 2 * PAD)
    card.view = Controls.view(app.ctx, body, nil, spec.unframed and textWidth or nil)
    local options = util.merge(spec.options or {})
    if spec.id == "clock" and app.config.desktop.clock_format ~= nil then
      options.format = app.config.desktop.clock_format
    end
    if options.format_24h == nil then options.format_24h = app.ctx.format24h end
    if spec.toggle and options[spec.toggle.key] == nil then
      options[spec.toggle.key] = spec.toggle.default == true
    end
    spec.setup(card.view, app.shell, options, {
      width = spec.width, height = spec.height, content_width = textWidth,
    })
    card.connection = card.win:on_layer_closed(function() closeCard(card) end)
    card.win:open()
  end)
  if not ok then
    closeCard(card)
    util.log("error", "%s on %s: %s", name, output:port(), tostring(err))
    return nil
  end
  return card
end

function Desktop.new(app)
  local definitions = Desktop.definitions(app.plugins)

  local path = app.preferences and app.preferences.path
  path = path and path .. ".desktop"
  local saved, err
  if path then
    saved, err = Layout.read(path)
    if not saved then util.log("warn", "desktop layouts: %s", tostring(err)) end
  end
  local self = setmetatable({
    app = app, definitions = definitions, path = path, saved = saved or {},
    outputs = {}, areas = {}, monitors = {},
  }, Desktop)
  self:readConfig()
  return self
end

function Desktop:readConfig()
  self.cards = Desktop.resolve(self.app.config.desktop, self.app.plugins, nil, self.definitions)
  self.configured = {}
  for _, card in ipairs(self.cards) do self.configured[card.id] = card end
end

function Desktop:rectangles(port, useConfig)
  local area = self.areas[port]
  local rects = {}
  if not area then return rects end
  if not useConfig and self.saved[port] then
    for _, rect in ipairs(self.saved[port]) do
      local def = self.definitions[rect.id]
      if def then rects[#rects + 1] = Layout.fit(def, area, rect) end
    end
  else
    for _, spec in ipairs(Desktop.plan(self.cards, port)) do
      rects[#rects + 1] = Layout.seed(spec, area)
    end
  end
  return rects
end

function Desktop:toggleValue(rect)
  local def = self.definitions[rect.id]
  if not (def and def.toggle) then return false end
  if rect.toggle ~= nil then return rect.toggle end
  local card = self.configured[rect.id]
  local opts = card and card.options
  local value = opts and opts[def.toggle.key]
  if value == nil then value = def.toggle.default end
  return value == true
end

function Desktop:style(rect)
  local card = self.configured[rect.id] or {}
  return rect.background or card.background, rect.opacity or card.opacity
end

function Desktop:appearance(rect)
  return Appearance.resolve(self.definitions[rect.id], self:style(rect))
end

function Desktop:planOutput(port)
  if not self.saved[port] then return Desktop.plan(self.cards, port) end
  local plan = {}
  for _, rect in ipairs(self:rectangles(port)) do
    local spec = util.merge(self.definitions[rect.id])
    local card = self.configured[rect.id]
    spec.options = util.merge(card and card.options)
    spec.background, spec.opacity = self:style(rect)
    if spec.toggle then spec.options[spec.toggle.key] = self:toggleValue(rect) end
    spec.width, spec.height = rect.w, rect.h
    spec.pos = { anchor = 1 | 4, left = rect.x, top = rect.y, right = 0, bottom = 0 }
    plan[#plan + 1] = spec
  end
  return plan
end

function Desktop:observe(hypr)
  self.hypr = hypr
  self.unsubscribe = hypr.subscribe(function(st)
    local previous, areas = self.areas, {}
    self.monitors = st.output_sizes or {}
    for port, monitor in pairs(self.monitors) do areas[port] = Layout.area(monitor) end
    self.areas = areas
    local function changed(port)
      local a, b = previous[port], areas[port]
      if not a or not b then return a ~= b end
      return a.w ~= b.w or a.h ~= b.h
    end
    if self.editor and changed(self.editor.port) then self:cancelEdit() end
    for _, output in ipairs(self.app.ctx.backend:get_outputs()) do
      local port = output:port()
      if self.saved[port] and changed(port) then
        self:detach(port)
        self:attach(output)
      end
    end
  end)
end

function Desktop:save(output, rects)
  if not self.path then return nil, "Desktop settings path is unavailable." end
  local port = output:port()
  local written, err = Layout.write(self.path, port, rects)
  if not written then return nil, err end
  self.saved[port] = rects
  self:detach(port)
  self:attach(output)
  return true
end

function Desktop:cancelEdit()
  local editor = self.editor
  self.editor = nil
  if editor then editor:close() end
end

function Desktop:toggleEdit(explicit)
  require("lib.layout_editor").toggle(self, self.app.lockScreen, explicit, self.hypr, Layout.area)
end

function Desktop:attach(output)
  local port = output:port()
  if self.outputs[port] then return end
  local plan = self:planOutput(port)
  if #plan == 0 then return end
  local mounted = { cards = {} }
  self.outputs[port] = mounted
  mounted.connection = output:on_removed(function() self:detach(port) end)
  for _, spec in ipairs(plan) do
    local card = openCard(self.app, output, spec)
    if card then mounted.cards[#mounted.cards + 1] = card end
  end
end

function Desktop:detach(port)
  local mounted = self.outputs[port]
  if not mounted then return end
  self.outputs[port] = nil
  mounted.connection:disconnect()
  for _, card in ipairs(mounted.cards) do closeCard(card) end
end

function Desktop:reconfigure()
  self:cancelEdit()
  for port in pairs(self.outputs) do self:detach(port) end
  self:readConfig()
end

return Desktop
