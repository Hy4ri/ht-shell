-- Host controls. The table returned to a plugin never carries a hyprtoolkit element.
local Modal = require("lib.modal")
local colors = require("colors")
local icons = require("lib.bar_icons")
local util = require("lib.util")
local theme = require("lib.theme")
local Thumbnails = require("lib.thumbnails")
local hasTextLayout, fitText = pcall(require, "text_layout")

local M = {}

local function escapeMarkup(text)
  return (tostring(text or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function normalizePlain(str)
  return (tostring(str or "")
    :gsub("\r\n", "\n")
    :gsub("\r", "\n")
    :gsub("\t", "  ")
    :gsub("[%z\1-\9\11-\31]", ""))
end

local function wrapPlain(str, maxChars, maxLines)
  local rows = {}
  local limit = math.max(8, maxChars or 48)
  local cap = math.max(1, maxLines or 400)
  local truncated = false
  local function pushLine(line)
    if #rows >= cap then
      truncated = true
      return false
    end
    rows[#rows + 1] = line
    return true
  end
  for part in (str .. "\n"):gmatch("([^\n]*)\n") do
    if part == "" then
      if not pushLine("") then break end
    else
      local rest = part
      while #rest > 0 do
        local ok, len = pcall(utf8.len, rest)
        if ok and len and len <= limit then
          if not pushLine(rest) then break end
          rest = ""
        elseif not ok and #rest <= limit then
          if not pushLine(rest) then break end
          rest = ""
        else
          local cut = (ok and utf8.offset(rest, limit + 1)) or (limit + 1)
          local chunk = rest:sub(1, cut - 1)
          local space = chunk:match("^(.*)%s+%S*$")
          if space and #space > 0 then
            chunk = space
            rest = rest:sub(#space + 1):gsub("^%s+", "")
          else
            rest = rest:sub(cut)
          end
          if not pushLine(chunk) then break end
        end
      end
      if truncated then break end
    end
  end
  if #rows > 1 and str:sub(-1) == "\n" and rows[#rows] == "" and not truncated then
    rows[#rows] = nil
  end
  if truncated and #rows > 0 then
    rows[#rows] = rows[#rows] .. "…"
  end
  return rows, truncated
end

local function plain(kind, props)
  return { kind = kind, props = props or {} }
end

local function entry(item, index)
  if type(item) == "table" then
    local label = item.label or item.text or item.name or tostring(item.value or index)
    local value = item.value
    if value == nil then value = item.label or item.text or item.name or item end
    return tostring(label), value
  end
  return tostring(item), item
end

local MONTHS = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}
local WEEKDAYS = { "S", "M", "T", "W", "T", "F", "S" }
local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function leap(year)
  return (year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0
end

local function daysIn(year, month)
  if month == 2 and leap(year) then return 29 end
  return MONTH_DAYS[month] or 30
end

local function weekday(year, month, day)
  local t = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }
  local y = year
  if month < 3 then y = y - 1 end
  return (y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + t[month] + day) % 7
end

local function dateMode(opts)
  local mode = opts.mode or opts.pick
  if mode == "datetime" then return "both" end
  if mode == "date" or mode == "time" or mode == "both" then return mode end
  if type(opts.date) == "boolean" or type(opts.time) == "boolean" then
    local wantDate = opts.date ~= false
    local wantTime = opts.time and true or false
    if wantDate and wantTime then return "both" end
    if wantTime then return "time" end
    return "date"
  end
  return "date"
end

local function nowParts()
  local t = os.date("*t")
  return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min }
end

local function clampParts(parts)
  parts.year = math.max(1, math.min(9999, tonumber(parts.year) or 1970))
  parts.month = math.max(1, math.min(12, tonumber(parts.month) or 1))
  parts.day = math.max(1, math.min(daysIn(parts.year, parts.month), tonumber(parts.day) or 1))
  parts.hour = math.max(0, math.min(23, tonumber(parts.hour) or 0))
  parts.minute = math.max(0, math.min(59, tonumber(parts.minute) or 0))
  return parts
end

local function parseWhen(value)
  local parts = nowParts()
  if type(value) == "table" then
    parts.year = value.year or parts.year
    parts.month = value.month or parts.month
    parts.day = value.day or parts.day
    parts.hour = value.hour or parts.hour
    parts.minute = value.minute or value.min or parts.minute
    return clampParts(parts)
  end
  if type(value) ~= "string" then return clampParts(parts) end
  local y, mo, d = value:match("(%d%d%d%d)%-(%d%d?)%-(%d%d?)")
  if y then
    parts.year, parts.month, parts.day = tonumber(y), tonumber(mo), tonumber(d)
  end
  local h, mi, ap = value:match("(%d%d?):(%d%d)%s*([AaPp][Mm])")
  if not h then h, mi = value:match("(%d%d?):(%d%d)") end
  if h then
    h, mi = tonumber(h), tonumber(mi)
    if ap then
      ap = ap:upper()
      if ap == "PM" and h < 12 then h = h + 12 end
      if ap == "AM" and h == 12 then h = 0 end
    end
    parts.hour, parts.minute = h, mi
  end
  return clampParts(parts)
end

local function formatWhen(parts, mode)
  local date = string.format("%04d-%02d-%02d", parts.year, parts.month, parts.day)
  local time = string.format("%02d:%02d", parts.hour, parts.minute)
  if mode == "time" then return time end
  if mode == "both" then return date .. " " .. time end
  return date
end

local function clampChannel(n)
  n = tonumber(n) or 0
  if n < 0 then return 0 end
  if n > 255 then return 255 end
  return math.floor(n + 0.5)
end

local function parseColor(value)
  if type(value) == "table" then
    local r = value.r or value[1]
    local g = value.g or value[2]
    local b = value.b or value[3]
    if r == nil or g == nil or b == nil then return nil end
    return { r = clampChannel(r), g = clampChannel(g), b = clampChannel(b) }
  end
  if type(value) ~= "string" then return nil end
  local hex = value:gsub("#", ""):gsub("%s", "")
  if hex:match("^%x%x%x$") then
    hex = hex:sub(1, 1):rep(2) .. hex:sub(2, 2):rep(2) .. hex:sub(3, 3):rep(2)
  elseif hex:match("^%x%x%x%x%x%x%x%x$") then
    hex = hex:sub(1, 6)
  end
  if hex:match("^%x%x%x%x%x%x$") then
    return {
      r = tonumber(hex:sub(1, 2), 16),
      g = tonumber(hex:sub(3, 4), 16),
      b = tonumber(hex:sub(5, 6), 16),
    }
  end
  local r, g, b = value:match("(%d+)%D+(%d+)%D+(%d+)")
  if not r then return nil end
  return { r = clampChannel(r), g = clampChannel(g), b = clampChannel(b) }
end

local function toHex(rgb)
  return string.format("#%02X%02X%02X", rgb.r, rgb.g, rgb.b)
end

local function hslHex(h, s, l)
  local function channel(n)
    local k = (n + h / 30) % 12
    local a = s * math.min(l, 1 - l)
    local c = l - a * math.max(-1, math.min(k - 3, 9 - k, 1))
    return clampChannel(c * 255)
  end
  return toHex({ r = channel(0), g = channel(8), b = channel(4) })
end

local function fraction(opts, value)
  if opts.fraction then
    return math.max(0, math.min(1, tonumber(value) or 0))
  end
  local min = opts.min or 0
  local max = opts.max or 100
  local n = tonumber(value)
  if n == nil then n = min end
  if max == min then return 0 end
  return math.max(0, math.min(1, (n - min) / (max - min)))
end

local function textHeight(str, opts)
  opts = opts or {}
  if opts.width and opts.height then return opts.height end
  local role = opts.role or "body"
  local lineH = role == "title" and 26 or (role == "caption" and 18 or 21)
  if opts.clamp then return lineH end
  local s = tostring(str or "")
  if s == "" then return lineH end
  local cols = role == "title" and 34 or (role == "caption" and 56 or 48)
  local lines = 0
  for part in (s .. "\n"):gmatch("([^\n]*)\n") do
    lines = lines + math.max(1, math.ceil(#part / cols))
  end
  return math.max(1, lines) * lineH
end

local function make(ctx, parent, root, extra)
  local body = parent
  extra = extra or {}
  local modal = extra.modal
  local scope = { parent = extra.scope }
  local resources = scope.parent and scope.parent.resources or {}
  scope.resources = resources
  local view = {
    _items = {},
    _nodes = {},
    _kind = extra.kind or "column",
    _gap = extra.gap ~= nil and extra.gap or ((modal and modal.gap) or 8),
    _fixedH = extra.fixedHeight,
  }
  local owner = root or view
  local onWheel = extra.onWheel
  local rowInputs = extra.rowInputs
  local inSplit = extra.inSplit
  local radius = theme.from(ctx)

  -- Named toolbar actions opt in to Tab traversal, without changing list/grid
  -- arrow navigation. Hints use a stable caption, not native Wayland tooltips.
  local function updateActionHint()
    local entry = owner._hoverAction or owner._focusedAction
    local previous = owner._hintAction
    if previous and previous.hint and (not entry or previous.hint ~= entry.hint) then
      previous.hint:set(previous.hintDefault)
    end
    if entry and entry.hint then entry.hint:set(entry.label) end
    owner._hintAction = entry
  end

  local function focusAction(entry)
    local previous = owner._focusedAction
    owner._focusedAction = entry
    owner._actionId = entry and entry.id
    if previous and previous.repaint then previous.repaint() end
    if entry and entry.repaint then entry.repaint() end
    updateActionHint()
  end

  function view:handleKey(ev)
    if not ev or not ev.down then return false end
    local keys, sym = Modal.KEY, ev.xkb_keysym
    local actions, focused = owner._actions, owner._focusedAction
    if actions and #actions > 0 and (sym == keys.TAB or sym == keys.SHIFT_TAB) then
      local shift = ctx and ctx.ht and ctx.ht.HT_MODIFIER_SHIFT or 0
      local reverse = sym == keys.SHIFT_TAB or (((ev.modmask or 0) & shift) ~= 0)
      local idx = reverse and #actions + 1 or 0
      for i, entry in ipairs(actions) do if entry == focused then idx = i; break end end
      local nextEntry = actions[idx + (reverse and -1 or 1)]
      owner._hoverAction = nil
      focusAction(nextEntry)
      return nextEntry ~= nil
    elseif focused and (sym == keys.RETURN or sym == keys.KP_ENTER or sym == keys.SPACE) then
      focused.click()
      return true
    end
    local nav = owner._nav
    if not nav or not nav.onKey then return false end
    return nav:onKey(sym) == true
  end

  -- Root binds clear their content on every update, including the first paint.
  -- Keep the keyboard listener for the lifetime of the view, not its contents.
  local unsubscribeKeys
  if view == owner and modal and modal.onKey then
    unsubscribeKeys = modal:onKey(function(ev) return view:handleKey(ev) end)
  end

  local function createListNav(scrollList, targetView)
    local nav = { items = {}, index = 0, scroll = scrollList, view = targetView }
    function nav:reset()
      self.items = {}
      self.index = 0
      if self.scroll and self.scroll.scroll then pcall(Modal.scrollTo, self.scroll, 0) end
    end
    function nav:add(item)
      local idx = #self.items + 1
      self.items[idx] = item
      if self.index == 0 then self.index = 1 end
      return idx
    end
    function nav:select(nextIdx)
      local count = #self.items
      if count == 0 then self.index = 0; return false end
      nextIdx = math.max(1, math.min(count, nextIdx))
      local oldIdx = self.index
      local newItem = self.items[nextIdx]
      if nextIdx ~= oldIdx then
        self.index = nextIdx
        local oldItem = self.items[oldIdx]
        if oldItem and oldItem.repaint then pcall(oldItem.repaint) end
        if newItem.repaint then pcall(newItem.repaint) end
      end
      if self.scroll and self.scroll.scroll then
        pcall(Modal.revealSpan, self.scroll, newItem.top, newItem.height)
      end
      if newItem.onNavigate then newItem.onNavigate() end
      return true
    end
    local horizontal = targetView._kind == "row"
    local nextKey = horizontal and Modal.KEY.RIGHT or Modal.KEY.DOWN
    local prevKey = horizontal and Modal.KEY.LEFT or Modal.KEY.UP
    function nav:onKey(sym)
      if #self.items == 0 then return false end
      if sym == nextKey then
        return self:select(self.index + 1)
      elseif sym == prevKey then
        return self:select(self.index - 1)
      elseif sym == Modal.KEY.PAGE_DOWN or sym == Modal.KEY.PAGE_UP then
        local cur = self.items[self.index]
        local itemH = (cur and cur.height or 36) + (self.view and self.view._gap or 4)
        local viewH = self.scroll and self.scroll.height or 240
        local step = math.max(1, math.floor(viewH / math.max(24, itemH)))
        return self:select(self.index + (sym == Modal.KEY.PAGE_DOWN and step or -step))
      elseif sym == Modal.KEY.RETURN or sym == Modal.KEY.KP_ENTER then
        local cur = self.items[self.index]
        if cur and cur.onClick then
          cur.onClick()
          return true
        end
        return false
      end
      return false
    end
    return nav
  end

  local function add(el)
    if body and el and body.add_child then body:add_child(el) end
  end
  local function addNode(node)
    view._nodes[#view._nodes + 1] = node
  end
  local function remember(item)
    view._items[#view._items + 1] = item
    if root and root ~= view then root._items[#root._items + 1] = item end
    return item
  end
  local function ht()
    return ctx and ctx.ht
  end
  local function absSize(w, h)
    local toolkit = ht()
    return toolkit.dynamic_size(toolkit.HT_SIZE_ABSOLUTE, toolkit.HT_SIZE_ABSOLUTE, w, h)
  end
  local function fillHeight(h)
    local toolkit = ht()
    return toolkit.dynamic_size(toolkit.HT_SIZE_PERCENT, toolkit.HT_SIZE_ABSOLUTE, 1, h)
  end

  local function stopDragWatch()
    if owner._dragTimer then
      pcall(function() owner._dragTimer:cancel() end)
      owner._dragTimer = nil
    end
  end

  local function isDragging()
    local sliderEl = owner._activeSlider
    if sliderEl and sliderEl.sliding then
      local ok, live = pcall(function() return sliderEl:sliding() end)
      if ok and live then return true end
      owner._activeSlider = nil
      owner._dragging = false
      stopDragWatch()
      return false
    end
    return owner._dragging == true
  end

  local function flushAfterDrag()
    local pending = owner._afterDrag
    owner._afterDrag = nil
    if type(pending) == "function" then
      pcall(pending)
    end
  end

  -- Drag-end detection polls sliding(): the toolkit fixed drag-cancel on
  -- mouseLeave (hyprtoolkit#181, Dec 2026), but the Lua bindings expose no
  -- slider release callback, only on_changed + sliding(). Verified live
  -- 2026-12-11 on hyprtoolkit 9733214: dragging past the panel edge and
  -- releasing outside still ends the drag and flushes deferred rebuilds.
  local function watchDragEnd()
    if owner._dragTimer then return end
    local backend = ctx and ctx.backend
    if not (backend and backend.add_timer) then return end
    local function poll()
      owner._dragTimer = nil
      if isDragging() then
        owner._dragTimer = backend:add_timer(35, poll)
      else
        flushAfterDrag()
      end
    end
    owner._dragTimer = backend:add_timer(35, poll)
  end

  -- Clearing a results subtree stops its workers without touching sibling
  -- controls. Clearing or destroying the root also stops all descendants.
  local function stopResources()
    for stop, registeredScope in pairs(resources) do
      local node = registeredScope
      while node and node ~= scope do node = node.parent end
      if node then
        resources[stop] = nil
        stop()
      end
    end
  end

  function view:clear(retryFn)
    if isDragging() then
      if type(retryFn) == "function" then owner._afterDrag = retryFn end
      return false
    end
    owner._afterDrag = nil
    stopResources()
    view._items = {}
    view._nodes = {}
    if view._nav and view._nav.reset then view._nav:reset() end
    if root and root ~= view then root._items = {} end
    if body and body.clear_children then pcall(function() body:clear_children() end) end
    return true
  end

  local function stopInteraction()
    stopResources()
    stopDragWatch()
    owner._activeSlider = nil
    owner._dragging = false
    owner._afterDrag = nil
  end

  function view:destroy()
    if unsubscribeKeys then
      unsubscribeKeys()
      unsubscribeKeys = nil
    end
    if self._unsubscribers then
      for _, unsubscribe in ipairs(self._unsubscribers) do pcall(unsubscribe) end
      self._unsubscribers = nil
    end
    stopInteraction()
  end

  -- A recurring callback scoped to this subtree, not to the process.
  function view:every(interval, fn, immediate)
    assert(type(fn) == "function" and math.tointeger(interval) and interval >= 1, "invalid view timer")
    local backend = ctx and ctx.backend
    local timer, active = nil, true
    local function stop()
      active = false
      if timer then timer:cancel(); timer = nil end
    end
    local function tick()
      timer = nil
      if not active then return end
      local ok, err = pcall(fn)
      if not ok then
        resources[stop] = nil
        stop()
        util.log("error", "view timer: %s", tostring(err))
      elseif active then
        timer = backend:add_timer(interval, tick)
      end
    end
    resources[stop] = scope
    if immediate then fn() end
    if active and backend then timer = backend:add_timer(interval, tick) end
  end

  function view:redraw()
    stopInteraction()
    view._items = {}
    view._nodes = {}
    if body and body.clear_children then pcall(function() body:clear_children() end) end
  end

  function view:measureContentHeight()
    local nodes = view._nodes
    if #nodes == 0 then return 0 end
    if view._kind == "row" then
      local maxH = 0
      for i = 1, #nodes do
        local n = nodes[i]
        local h = type(n) == "number" and n or (n.measureHeight and n:measureHeight() or 0)
        if h > maxH then maxH = h end
      end
      return maxH
    end
    local total = 0
    for i = 1, #nodes do
      local n = nodes[i]
      local h = type(n) == "number" and n or (n.measureHeight and n:measureHeight() or 0)
      total = total + h
    end
    return total + view._gap * (#nodes - 1)
  end

  function view:measureHeight()
    if view._kind == "scroll" then
      if view._fittedH ~= nil then return view._fittedH end
      if view._scrollFixed then return view._scrollMaxH end
      local inner = view:measureContentHeight()
      if #view._nodes > 0 then inner = inner + 4 end
      return math.max(view._scrollMinH or 0, math.min(view._scrollMaxH or 220, inner))
    end
    if view._fixedH then return view._fixedH end
    return view:measureContentHeight()
  end

  function view:fit(width)
    for i = 1, #view._nodes do
      local n = view._nodes[i]
      if type(n) == "table" and n.fit then n:fit() end
    end
    if view._kind == "scroll" then
      local inner = view:measureContentHeight()
      if #view._nodes > 0 then inner = inner + 4 end
      local targetH = view._scrollFixed and view._scrollMaxH
        or math.max(view._scrollMinH or 0, math.min(view._scrollMaxH or 220, inner))
      view._fittedH = targetH
      if view._scrollList then view._scrollList.height = targetH end
      local toolkit = ht()
      if view._scrollEl and toolkit and targetH ~= view._scrollH then
        view._scrollH = targetH
        pcall(function()
          view._scrollEl:rebuild()
            :size(toolkit.dynamic_size(toolkit.HT_SIZE_ABSOLUTE, toolkit.HT_SIZE_ABSOLUTE, view._scrollW, targetH))
            :commence()
        end)
      end
      return targetH
    end
    local inner = view:measureHeight()
    if view == owner and modal and modal.setContentHeight then
      local pad = modal.padding or Modal.THEME.pad or 14
      local height = inner + pad * 2 + 6
      if width and modal.setContentSize then
        pcall(function() modal:setContentSize(width, height) end)
      else
        pcall(function() modal:setContentHeight(height) end)
      end
    end
    return inner
  end

  function view:relayout(width)
    if owner and owner.fit then pcall(function() owner:fit(width) end) end
    if modal and modal.relayout then pcall(function() modal:relayout() end) end
  end

  function view:size()
    if modal and modal.size then return modal:size() end
    return nil, nil
  end

  function view:onResize(fn)
    if type(fn) ~= "function" or not modal or not modal.onResize then return function() end end
    local unsub = modal:onResize(fn)
    if unsub then
      owner._unsubscribers = owner._unsubscribers or {}
      owner._unsubscribers[#owner._unsubscribers + 1] = unsub
    end
    return unsub or function() end
  end

  function view:text(str, opts)
    opts = opts or {}
    local toolkit = ht()
    if opts.wrap then
      local role = opts.role or "body"
      local clean = normalizePlain(str)
      local wrapW = math.max(40, tonumber(opts.width) or 340)
      local maxLines = math.max(1, tonumber(opts.maxLines) or 400)
      local fontPt = opts.font_pt or (role == "caption" and 10 or (role == "title" and 14 or 12))
      local lineFallbackH = role == "title" and 26 or (role == "caption" and 18 or 20)
      local totalH = 0
      if toolkit and hasTextLayout and clean ~= "" then
        local family = opts.font_family
        if not family and ctx and ctx.palette and ctx.palette.var then
          local okFam, fam = pcall(function() return ctx.palette:var("font_family") end)
          if okFam and type(fam) == "string" and fam ~= "" then family = fam end
        end
        family = family or (ctx and ctx.defaultFont) or "Sans Serif"
        local colHex = opts.color or (role == "caption" and colors.fg_muted or colors.fg)
        local col = util.hex(toolkit, colHex)
        local rows, measuredH = fitText(clean, family, fontPt, wrapW, maxLines)
        totalH = measuredH or 0
        for _, row in ipairs(rows or {}) do
          local lineText, lineH = row[1], math.max(14, row[2] or lineFallbackH)
          local size = fillHeight(lineH)
          if lineText == "" then
            add(toolkit.NullBuilder.begin():size(size):commence())
          else
            add(toolkit.TextBuilder.begin()
              :text(escapeMarkup(lineText))
              :color(function() return col end)
              :font_family(family)
              :font_size(toolkit.font_size(toolkit.HT_FONT_ABSOLUTE, fontPt))
              :align(opts.align or toolkit.HT_FONT_ALIGN_LEFT)
              :size(size)
              :commence())
          end
        end
      else
        local rows = wrapPlain(clean, math.max(16, math.floor(wrapW / 7.5)), maxLines)
        totalH = math.max(1, #rows) * lineFallbackH
        if toolkit then
          for _, lineText in ipairs(rows) do
            if lineText == "" then
              add(toolkit.NullBuilder.begin():size(fillHeight(lineFallbackH)):commence())
            else
              add(Modal.text(toolkit, escapeMarkup(lineText), {
                role = role,
                color = opts.color,
                align = opts.align,
                vcenter = false,
              }))
            end
          end
        end
      end
      addNode(math.max(lineFallbackH, totalH))
      return remember(plain("text", { text = str, role = role, color = opts.color, wrap = true }))
    end
    local el, shadows
    local textW = owner._unframedWidth
    local lineH = textHeight(str, opts)
    if textW and not opts.height and opts.font_pt then
      lineH = math.max(lineH, opts.clampHeight or opts.font_pt + 6)
    end
    if toolkit then
      local renderOpts = opts
      if textW or opts.width or type(opts.clamp) == "number" or (inSplit and opts.fill == nil) then
        renderOpts = {}
        for k, v in pairs(opts) do renderOpts[k] = v end
        if type(opts.clamp) == "number" then
          renderOpts.clamp = toolkit.vec2(math.max(24, opts.clamp), opts.clampHeight or 28)
        end
        if textW then
          renderOpts.width = opts.width or textW
          renderOpts.shadow = true
          if not renderOpts.clamp then
            renderOpts.clamp = toolkit.vec2(renderOpts.width, lineH)
          end
          if not opts.color and (opts.role == "caption" or opts.role == "muted") then
            renderOpts.color = colors.fg_secondary
          end
        end
        if renderOpts.width then
          renderOpts.height = lineH
          renderOpts.rounding = radius
        end
        if inSplit and renderOpts.fill == nil then
          renderOpts.fill = false
          if renderOpts.vcenter == nil then renderOpts.vcenter = true end
        end
      end
      local element, label
      element, label, shadows = Modal.text(toolkit, tostring(str or ""), renderOpts)
      add(element)
      el = label or element
    end
    addNode(lineH)
    local item = remember(plain("text", { text = str, role = opts.role, color = opts.color }))
    function item:set(nextText)
      local s = tostring(nextText or "")
      if item.props.text == s then return end
      item.props.text = s
      if el and el.rebuild then
        pcall(function()
          el:rebuild():text(s):commence()
          for _, shadow in ipairs(shadows or {}) do shadow:rebuild():text(s):commence() end
        end)
      end
    end
    return item
  end

  function view:heading(str, opts)
    opts = opts or {}
    local toolkit = ht()
    return self:text(str, {
      role = "title",
      color = opts.color or colors.fg,
      font_size = opts.font_size or (toolkit and toolkit.HT_FONT_H3),
      vcenter = false,
    })
  end

  function view:button(label, opts)
    opts = opts or {}
    local click = nil
    if opts.enabled ~= false then click = opts.onClick end
    local navEntry, focusedFn
    local gridNav = opts.navIndex and (extra.gridNav or owner._nav)
    if opts.enabled ~= false then
      if gridNav and gridNav.repaints then
        focusedFn = function() return gridNav.index == opts.navIndex end
      elseif view._nav then
        local top = #view._nodes == 0 and 0 or (view:measureContentHeight() + view._gap)
        navEntry = { onClick = click, onNavigate = opts.onNavigate, top = top, height = opts.height or 36 }
        local idx = view._nav:add(navEntry)
        focusedFn = function() return view._nav.index == idx end
      end
    end
    local action, onHover = nil, opts.onHover
    if click and opts.actionLabel then
      local actions = owner._actions or {}
      owner._actions = actions
      action = {
        id = opts.actionId or opts.actionLabel, label = opts.actionLabel, click = click,
        hint = opts.hint, hintDefault = opts.hint and opts.hint.props and opts.hint.props.text,
      }
      actions[#actions + 1] = action
      if action.id == owner._actionId then owner._focusedAction = action end
      local listFocused = focusedFn
      focusedFn = function()
        return owner._focusedAction == action or (listFocused and listFocused())
      end
      onHover = function(hovered)
        if hovered then owner._hoverAction = action
        elseif owner._hoverAction == action then owner._hoverAction = nil end
        updateActionHint()
        if opts.onHover then opts.onHover(hovered) end
      end
      resources[function()
        for i, entry in ipairs(actions) do
          if entry == action then table.remove(actions, i); break end
        end
        if owner._hoverAction == action then owner._hoverAction = nil end
        if owner._focusedAction == action then owner._focusedAction = nil end
        if owner._hintAction == action then updateActionHint() end
      end] = scope
    end
    if ht() then
      local btn, _, setPreview, repaint, setArtwork = Modal.button(ht(), tostring(label or ""), {
        onClick = click,
        variant = opts.variant or "row",
        selected = opts.selected,
        focused = focusedFn,
        focus_bg = opts.focus_bg,
        focus_color = opts.focus_color,
        enabled = opts.enabled,
        align_left = opts.alignLeft,
        rounding = radius,
        fill = opts.width == nil,
        width = opts.width or 360,
        height = opts.height or 36,
        bg = opts.bg,
        hover = opts.hover,
        active = opts.active,
        border = opts.border,
        fg = opts.enabled == false and colors.fg_muted or (opts.fg or opts.color),
        icon = opts.icon,
        icon_desc = opts.icon_desc,
        icon_path = opts.icon_path,
        icon_size = opts.icon_size or (action and (label == nil or label == "") and 19 or nil),
        font_pt = opts.font_pt,
        text_shadow = owner._unframedWidth and opts.variant == "ghost",
        preview = opts.preview,
        onHover = onHover,
      })
      if action then action.repaint = repaint end
      if gridNav and gridNav.repaints then
        gridNav.repaints[opts.navIndex] = repaint
      elseif navEntry then
        navEntry.repaint = repaint
      end
      if onWheel and btn and btn.set_mouse_axis then btn:set_mouse_axis(onWheel) end
      add(btn)
      if extra.queueArtwork and opts.loadIcon then
        extra.queueArtwork(function() setArtwork(opts.loadIcon()) end)
      end
      if setPreview then
        if extra.preview then extra.preview(opts.preview, setPreview) else setPreview(opts.preview) end
      end
    end
    if action and owner._focusedAction == action then updateActionHint() end
    addNode(opts.height or 36)
    return remember(plain("button", {
      label = label,
      onClick = click,
      onHover = onHover,
      actionLabel = opts.actionLabel,
      variant = opts.variant,
      preview = opts.preview,
      icon = opts.icon,
      selected = opts.selected == true,
      enabled = opts.enabled ~= false,
    }))
  end

  local function layout(which, opts)
    local gap = type(opts) == "number" and opts or (type(opts) == "table" and opts.gap) or 8
    local w = type(opts) == "table" and opts.width or nil
    local h = type(opts) == "table" and opts.height or nil
    local toolkit = ht()
    local Builder = toolkit and (which == "row" and toolkit.RowLayoutBuilder or toolkit.ColumnLayoutBuilder)
    local child
    local childExtra = {
      scope = scope,
      modal = modal,
      onWheel = onWheel,
      rowInputs = rowInputs,
      gap = gap,
      kind = which,
      fixedHeight = h,
    }
    if not Builder then
      child = make(ctx, nil, owner, childExtra)
    else
      local size
      if w and h then
        size = toolkit.dynamic_size(toolkit.HT_SIZE_ABSOLUTE, toolkit.HT_SIZE_ABSOLUTE, w, h)
      elseif w then
        size = toolkit.dynamic_size(toolkit.HT_SIZE_ABSOLUTE, toolkit.HT_SIZE_AUTO, w, 0)
      elseif h then
        size = toolkit.dynamic_size(toolkit.HT_SIZE_PERCENT, toolkit.HT_SIZE_ABSOLUTE, 1, h)
      else
        size = toolkit.dynamic_size(toolkit.HT_SIZE_PERCENT, toolkit.HT_SIZE_AUTO, 1, 0)
      end
      local box = Builder.begin():gap(gap):size(size):commence()
      add(box)
      child = make(ctx, box, owner, childExtra)
    end
    child.kind = which
    child.props = { gap = gap }
    if type(opts) == "table" and opts.nav then
      local nav = createListNav(nil, child)
      child._nav = nav
      owner._nav = nav
      resources[function()
        if owner._nav == nav then owner._nav = nil end
      end] = scope
    end
    addNode(child)
    return child
  end

  function view:row(opts)
    return layout("row", opts)
  end

  function view:column(opts)
    return layout("column", opts)
  end

  function view:split(height, gap)
    local item = plain("split", { height = height, gap = gap })
    local toolkit = ht()
    local splitExtra = { scope = scope, modal = modal, onWheel = onWheel, rowInputs = rowInputs, inSplit = true }
    if toolkit then
      local ok, row = pcall(Modal.splitRow, toolkit, height, gap)
      if ok and row and row.el then
        add(row.el)
        item.left = make(ctx, row.left, owner, splitExtra)
        item.right = make(ctx, row.right, owner, splitExtra)
      end
    end
    if not item.left then
      item.left = make(ctx, nil, owner, splitExtra)
      item.right = make(ctx, nil, owner, splitExtra)
    end
    item.left.kind = "row"
    item.right.kind = "row"
    addNode(height or 34)
    return remember(item)
  end

  function view:scroll(opts)
    opts = opts or {}
    local width = opts.width or 380
    local maxH = opts.height or 220
    local gap = opts.gap or 8
    local childExtra = {
      scope = scope, modal = modal, onWheel = onWheel, rowInputs = rowInputs, gap = gap, kind = "scroll",
    }
    local list = ht() and Modal.scrollList(ht(), body, {
      width = width,
      height = maxH,
      gap = gap,
    }) or nil
    local child = make(ctx, list and list.column or nil, owner, childExtra)
    child.kind = "scroll"
    child._scrollW = width
    child._scrollMaxH = maxH
    child._scrollMinH = opts.minHeight or 0
    child._scrollFixed = opts.fixed == true
    child._scrollH = maxH
    child._scrollEl = list and list.scroll or nil
    child._scrollList = list
    if opts.nav then
      local nav = createListNav(list, child)
      child._nav = nav
      owner._nav = nav
      resources[function()
        if owner._nav == nav then owner._nav = nil end
      end] = scope
    end
    addNode(child)
    return child
  end

  -- Keep the native scrollbar and full logical extent while materializing
  -- only the visible rows plus overscan.
  function view:scrollRows(count, opts, render)
    if count < 1 then return end
    local toolkit = ht()
    local width, gap = opts.width, opts.gap or 0
    local rowGap = opts.rowGap or gap
    local rowH = opts.rowHeight
    local stride = rowH + gap
    local contentH = count * stride - gap
    local height = opts.fixed and opts.height or math.min(opts.height, contentH + 4)
    addNode(height)
    local list, paint
    local nav
    if opts.nav then
      local navOpts = type(opts.nav) == "table" and opts.nav or {}
      local cols = math.max(1, tonumber(navOpts.cols) or 1)
      local total = math.max(0, tonumber(navOpts.count) or (count * cols))
      nav = {
        cols = cols,
        count = total,
        index = total > 0 and navOpts.initialFocus ~= false and 1 or 0,
        repaints = {},
        onActivate = navOpts.onActivate,
      }
      function nav:select(nextIdx)
        if self.count == 0 then self.index = 0; return false end
        nextIdx = math.max(1, math.min(self.count, nextIdx))
        local oldIdx = self.index
        if nextIdx == oldIdx then return true end
        self.index = nextIdx
        local rowIdx = math.ceil(nextIdx / self.cols)
        if list and list.scroll and rowIdx <= count then
          pcall(Modal.revealRow, list, rowIdx, rowH, gap)
          if paint then
            local okY, pos = pcall(function() return list.scroll:get_current_scroll() end)
            if okY and pos and pos.y then paint(pos.y) end
          end
        end
        if self.repaints[oldIdx] then pcall(self.repaints[oldIdx]) end
        if self.repaints[nextIdx] then pcall(self.repaints[nextIdx]) end
        if navOpts.onNavigate then navOpts.onNavigate(nextIdx) end
        return true
      end
      function nav:onKey(sym)
        if self.count == 0 then return false end
        if sym == Modal.KEY.LEFT and not navOpts.verticalOnly then
          return self:select(self.index - 1)
        elseif sym == Modal.KEY.RIGHT and not navOpts.verticalOnly then
          return self:select(self.index + 1)
        elseif sym == Modal.KEY.UP then
          if self.index == 0 then return self:select(1) end
          if self.index <= self.cols then return true end
          return self:select(self.index - self.cols)
        elseif sym == Modal.KEY.DOWN then
          local curRow = math.ceil(self.index / self.cols)
          local totalRows = math.ceil(self.count / self.cols)
          if curRow >= totalRows then return true end
          return self:select(math.min(self.count, self.index + self.cols))
        elseif sym == Modal.KEY.PAGE_DOWN or sym == Modal.KEY.PAGE_UP then
          local pageRows = math.max(1, math.floor(height / math.max(1, stride)))
          local delta = pageRows * self.cols * (sym == Modal.KEY.PAGE_DOWN and 1 or -1)
          return self:select(self.index + delta)
        elseif sym == Modal.KEY.RETURN or sym == Modal.KEY.KP_ENTER then
          if self.onActivate and self.index >= 1 then
            self.onActivate(self.index)
            return true
          end
          return false
        end
        return false
      end
      owner._nav = nav
      resources[function()
        if owner._nav == nav then owner._nav = nil end
      end] = scope
    end
    if not toolkit or not body then
      local visible = math.min(count, math.ceil(height / math.max(1, stride)) + 1)
      for i = 1, visible do
        render(make(ctx, nil, owner, { kind = "row", gap = rowGap, gridNav = nav }), i)
      end
      return
    end
    local contentW = width - 12
    list = Modal.scrollList(toolkit, body, {
      width = width, content_width = contentW, height = height, content_height = contentH,
    })
    local backend = ctx.backend
    local first, last = 1, 0
    local mounted = {}
    local thumbs = Thumbnails.new(backend)
    local artworkTimer, stop
    local active = true
    -- TODO(hyprtoolkit#205): cold icon name resolution still blocks the UI
    -- thread. Let the panel paint first and resolve at most one icon per tick.
    local function loadArtwork()
      artworkTimer = nil
      if not active then return end
      for i = first, last do
        local job = table.remove(mounted[i].artwork, 1)
        if job then
          local ok, err = pcall(job)
          if not ok then util.log("error", "panel icon: %s", tostring(err)) end
          if active then artworkTimer = backend:add_timer(16, loadArtwork) end
          return
        end
      end
    end
    paint = function(y)
      local start = math.max(1, math.floor(y / stride))
      local finish = math.min(count, math.ceil((y + height) / stride) + 1)
      for i = first, last do
        if i < start or i > finish then
          local entry = mounted[i]
          mounted[i] = nil
          if nav then
            for idx = (i - 1) * nav.cols + 1, math.min(i * nav.cols, nav.count) do
              nav.repaints[idx] = nil
            end
          end
          entry.view:destroy()
          list.column:remove_child(entry.el)
        end
      end
      for i = start, finish do
        if not mounted[i] then
          local inset = opts.rowBg and (opts.rowInset or 0) or 0
          local row = toolkit.RowLayoutBuilder.begin():gap(rowGap):size(absSize(contentW - 2 * inset, rowH)):commence()
          local el = row
          if opts.rowBg then
            local ink = util.hex(toolkit, opts.rowBg)
            el = toolkit.RectangleBuilder.begin()
              :size(absSize(contentW, rowH)):color(function() return ink end)
              :border_thickness(0):rounding(radius):commence()
            row:set_position_mode(toolkit.HT_POSITION_ABSOLUTE)
            row:set_position_flag(toolkit.HT_POSITION_FLAG_CENTER, true)
            el:add_child(row)
          end
          el:set_position_mode(toolkit.HT_POSITION_ABSOLUTE)
          el:set_position_flag(toolkit.HT_POSITION_FLAG_LEFT | toolkit.HT_POSITION_FLAG_TOP, true)
          el:set_absolute_position(toolkit.vec2(0, (i - 1) * stride))
          local entry = { el = el, artwork = {} }
          mounted[i] = entry
          local function preview(path, attach)
            thumbs:request(path, function() return mounted[i] == entry end, attach)
          end
          local function queueArtwork(job)
            entry.artwork[#entry.artwork + 1] = job
            if not artworkTimer then artworkTimer = backend:add_timer(40, loadArtwork) end
          end
          -- Native rows own their controls, so the root does not retain every
          -- button that has ever scrolled through the viewport.
          entry.view = make(ctx, row, not backend and owner or nil, {
            kind = "row", gap = rowGap, preview = backend and preview, gridNav = nav,
            queueArtwork = backend and queueArtwork,
          })
          render(entry.view, i)
          list.column:add_child(el)
        end
      end
      first, last = start, finish
    end
    resources[function()
      active = false
      if stop then stop() end
      if artworkTimer then artworkTimer:cancel() end
      thumbs:close()
      for _, entry in pairs(mounted) do entry.view:destroy() end
      mounted = {}
    end] = scope
    paint(0)
    if backend and contentH > height then stop = Modal.watchScroll(backend, list, paint) end
  end

  function view:spacer(px)
    px = tonumber(px) or 8
    local toolkit = ht()
    if toolkit and toolkit.NullBuilder then
      local ok, el = pcall(function()
        return toolkit.NullBuilder.begin():size(fillHeight(px)):commence()
      end)
      if ok then add(el) end
    end
    addNode(px)
    return remember(plain("spacer", { size = px }))
  end

  function view:separator(opts)
    opts = opts or {}
    local toolkit = ht()
    if opts.vertical then
      if toolkit and toolkit.RectangleBuilder then
        local ok, el = pcall(function()
          return toolkit.RectangleBuilder.begin()
            :color(function() return util.hex(toolkit, opts.color or colors.border) end)
            :border_thickness(0)
            :size(absSize(1, opts.height or 200))
            :commence()
        end)
        if ok then add(el) end
      end
      addNode(opts.height or 200)
      return remember(plain("separator", { vertical = true }))
    end
    if toolkit and toolkit.RectangleBuilder then
      local ok, el = pcall(function()
        return toolkit.RectangleBuilder.begin()
          :color(function() return util.hex(toolkit, opts.color or colors.border) end)
          :border_thickness(0)
          :size(fillHeight(1))
          :commence()
      end)
      if ok then add(el) end
    elseif toolkit and toolkit.LineBuilder then
      local ok, el = pcall(function()
        return toolkit.LineBuilder.begin()
          :color(function() return util.hex(toolkit, colors.border) end)
          :thick(1)
          :points({ toolkit.vec2(0, 0.5), toolkit.vec2(1, 0.5) })
          :size(fillHeight(8))
          :commence()
      end)
      if ok then add(el) end
    end
    addNode(1)
    return remember(plain("separator"))
  end

  -- Clipped virtualized row container for forms and sidebar lists.
  -- Hyprtoolkit's ScrollArea does not clip TextboxBuilder backgrounds, so only
  -- rows completely inside the viewport are mounted.
  function view:form(opts)
    opts = opts or {}
    local width = opts.width or 680
    local height = opts.height or 400
    local rowH = opts.rowHeight or 46
    local scrollGap = opts.scrollGap or 12
    local contentW = math.max(120, width - scrollGap)
    local shown = math.max(1, math.floor(height / rowH))
    local toolkit = ht()
    addNode(height)

    if not toolkit then
      local stub = { width = contentW, height = height, rowHeight = rowH }
      function stub:row()
        return {
          left = make(ctx, nil, owner, { scope = scope, modal = modal, inSplit = true }),
          right = make(ctx, nil, owner, { scope = scope, modal = modal, inSplit = true }),
        }
      end
      function stub:finish() end
      function stub:getOffset() return 1 end
      function stub:reveal() end
      return stub
    end

    local frame = toolkit.NullBuilder.begin()
      :size(absSize(width, height))
      :commence()
    frame:set_receives_mouse(true)
    add(frame)

    local rows = {}
    local first, last, wheel = 1, 0, 0
    local thumb, thumbH

    local function scrollToRow(targetStart)
      local limit = math.max(1, #rows - shown + 1)
      local start = math.max(1, math.min(limit, math.floor(targetStart or 1)))
      local finish = math.min(#rows, start + shown - 1)
      if start == first and finish == last then return end
      for i = first, last do
        if i < start or i > finish then
          local r = rows[i]
          for _, inp in ipairs(r.inputs) do pcall(function() inp:focus(false) end) end
          pcall(function() frame:remove_child(r.el) end)
        end
      end
      for i = start, finish do
        local row = rows[i]
        local el = row.el
        el:set_absolute_position(toolkit.vec2(row.inset, (i - start) * rowH))
        if i < first or i > last then frame:add_child(el) end
      end
      first, last = start, finish
      if not thumb and limit > 1 then
        local col = util.hex(toolkit, colors.fg_muted)
        thumbH = math.max(24, math.floor(height * shown / #rows))
        thumb = toolkit.RectangleBuilder.begin()
          :color(function() return col end)
          :rounding(radius)
          :border_thickness(0)
          :size(absSize(5, thumbH))
          :commence()
        thumb:set_position_mode(toolkit.HT_POSITION_ABSOLUTE)
        thumb:set_position_flag(toolkit.HT_POSITION_FLAG_LEFT | toolkit.HT_POSITION_FLAG_TOP, true)
        frame:add_child(thumb)
      end
      if thumb and limit > 1 then
        thumb:set_absolute_position(toolkit.vec2(width - 6,
          math.floor((start - 1) * (height - thumbH) / (limit - 1))))
      end
      frame:force_reposition()
    end

    local function handleWheel(axis, delta)
      if axis == toolkit.AXIS_AXIS_HORIZONTAL or delta == 0 then return end
      if wheel * delta < 0 then wheel = 0 end
      wheel = wheel + delta
      local steps = math.modf(wheel / 15)
      if steps == 0 then return end
      wheel = wheel - steps * 15
      scrollToRow(first + steps)
    end
    frame:set_mouse_axis(handleWheel)

    local form = { width = contentW, height = height, rowHeight = rowH }
    function form:row(opts)
      local inset = math.max(0, math.min(contentW - 1, opts and opts.inset or 0))
      local split = Modal.splitRow(toolkit, rowH, 8)
      split.el:rebuild():size(absSize(contentW - inset, rowH)):commence()
      split.el:set_position_mode(toolkit.HT_POSITION_ABSOLUTE)
      split.el:set_position_flag(toolkit.HT_POSITION_FLAG_LEFT | toolkit.HT_POSITION_FLAG_TOP, true)
      local inputs = {}
      rows[#rows + 1] = { el = split.el, inputs = inputs, inset = inset }
      local rowExtra = { scope = scope, modal = modal, onWheel = handleWheel, rowInputs = inputs, inSplit = true }
      return {
        left = make(ctx, split.left, owner, rowExtra),
        right = make(ctx, split.right, owner, rowExtra),
      }
    end
    function form:finish(startRow)
      first, last = 1, 0
      scrollToRow(startRow or 1)
    end
    function form:getOffset()
      return first
    end
    function form:reveal(rowIndex)
      if not rowIndex then return end
      if rowIndex < first then scrollToRow(rowIndex)
      elseif rowIndex > last then scrollToRow(rowIndex - shown + 1) end
    end
    return form
  end

  function view:input(opts)
    opts = opts or {}
    local toolkit = ht()
    if toolkit then
      local well, box = Modal.input(toolkit, util.merge(opts, { rounding = radius }))
      if onWheel and well and well.set_mouse_axis then well:set_mouse_axis(onWheel) end
      if onWheel and box and box.set_mouse_axis then box:set_mouse_axis(onWheel) end
      if rowInputs and box then rowInputs[#rowInputs + 1] = box end
      add(well)
      if opts.autofocus and box and modal and modal.focusOnOpen then
        local cancel = modal:focusOnOpen(box)
        if cancel then resources[cancel] = scope end
      end
    end
    addNode(opts.height or Modal.THEME.control_h)
    return remember(plain("input", {
      value = opts.value,
      password = opts.password and true or false,
      autofocus = opts.autofocus == true,
      onSubmit = opts.onSubmit,
      onChange = opts.onChange,
    }))
  end

  function view:image(path, opts)
    opts = opts or {}
    local toolkit = ht()
    local w, h = opts.width or 64, opts.height or 64
    if toolkit and toolkit.ImageBuilder and path and path ~= "" then
      local ok, el = pcall(function()
        local builder = toolkit.ImageBuilder.begin():path(tostring(path)):size(absSize(w, h))
        local mode = opts.fit and toolkit["IMAGE_FIT_MODE_" .. string.upper(tostring(opts.fit))]
        if mode and builder.fit_mode then builder:fit_mode(mode) end
        return builder:commence()
      end)
      if ok then add(el) end
    end
    addNode(h)
    return remember(plain("image", { path = path, width = w, height = h }))
  end

  function view:icon(name, opts)
    opts = opts or {}
    local toolkit = ht()
    local px = opts.size or 16
    local icon = (type(name) == "string" and icons[name]) or icons.resolve(name)
    local painted = false
    if toolkit and toolkit.ImageBuilder and type(icon) == "table" then
      local svg = icon.path and icons.svg(icon, opts.color or colors.fg, px)
        or (icon.is_svg and icons.svgFile(icon.file, opts.color or colors.fg))
      if svg then
        local ok, el = pcall(function()
          return toolkit.ImageBuilder.begin():data(svg):size(absSize(px, px)):commence()
        end)
        if ok and el then add(el); painted = true end
      elseif icon.file and not icon.is_svg then
        local f = io.open(icon.file, "rb")
        if f then
          f:close()
          local ok, el = pcall(function()
            return toolkit.ImageBuilder.begin():path(icon.file):size(absSize(px, px)):commence()
          end)
          if ok and el then add(el); painted = true end
        end
      end
    end
    if painted then
      addNode(px)
    elseif type(icon) == "string" and icon ~= "" then
      self:text(icon, { color = opts.color })
    elseif type(name) == "string" and name ~= "" then
      self:text(name, { color = opts.color })
    end
    return remember(plain("icon", { name = name, size = px }))
  end

  local function boolControl(kind, label, opts)
    opts = opts or {}
    local checked = opts.value and true or false
    local item = plain(kind, { label = label, value = checked })
    local el
    local quiet = false
    function item:set(on)
      checked = on and true or false
      item.props.value = checked
      if el and el.set_state then
        quiet = true
        pcall(function() el:set_state(checked) end)
        quiet = false
      end
    end
    local toolkit = ht()
    if toolkit and toolkit.CheckboxBuilder and toolkit.RowLayoutBuilder then
      local row = toolkit.RowLayoutBuilder.begin():gap(8)
        :size(toolkit.dynamic_size(toolkit.HT_SIZE_PERCENT, toolkit.HT_SIZE_AUTO, 1, 0)):commence()
      add(row)
      local ok, box = pcall(function()
        local builder = toolkit.CheckboxBuilder.begin()
          :toggled(checked)
          :size(absSize(opts.size or 22, opts.size or 22))
        if kind == "radio" and toolkit.HT_CHECKBOX_STYLE_RADIO then
          builder:style(toolkit.HT_CHECKBOX_STYLE_RADIO)
        end
        builder:on_toggled(function(_, on)
          if quiet then return end
          checked = on and true or false
          item.props.value = checked
          if opts.onChange then opts.onChange(checked) end
        end)
        return builder:commence()
      end)
      if ok and box then
        el = box
        row:add_child(box)
        row:add_child(Modal.text(toolkit, tostring(label or ""), { color = opts.color }))
      end
      addNode(math.max(opts.size or 22, 24))
    else
      view:button(tostring(label or (checked and "On" or "Off")), {
        width = opts.width or 360,
        onClick = function()
          item:set(not checked)
          if opts.onChange then opts.onChange(checked) end
        end,
      })
    end
    return remember(item)
  end

  function view:check(label, opts)
    return boolControl("check", label, opts)
  end

  function view:radio(label, opts)
    return boolControl("radio", label, opts)
  end

  function view:toggle(label, opts)
    return boolControl("toggle", label, opts)
  end

  function view:choice(items, opts)
    opts = opts or {}
    local selected = opts.value
    local nodes = {}
    for index, item in ipairs(items or {}) do
      local label, value = entry(item, index)
      local node
      node = self:radio(label, {
        value = value == selected,
        onChange = function(on)
          if not on then
            if selected == value then node:set(true) end
            return
          end
          selected = value
          for _, other in ipairs(nodes) do
            if other ~= node then other:set(false) end
          end
          if opts.onChange then opts.onChange(value, index, label) end
        end,
      })
      node.value = value
      nodes[#nodes + 1] = node
    end
    local handle = remember(plain("choice", { value = selected, items = items }))
    function handle:set(value)
      selected = value
      handle.props.value = value
      for _, node in ipairs(nodes) do node:set(node.value == value) end
    end
    return handle
  end

  function view:slider(opts)
    opts = opts or {}
    local min = opts.min or 0
    local max = opts.max or 100
    local value = Modal.snap(opts.value, min, max, opts.step)
    local initialLabel = opts.label
    if (not initialLabel or initialLabel == "") and type(opts.formatLabel) == "function" then
      local okLbl, formatted = pcall(opts.formatLabel, value)
      if okLbl and formatted then initialLabel = tostring(formatted) end
    end
    local item = plain("slider", { value = value, min = min, max = max, label = initialLabel })
    local toolkit = ht()
    local labelItem = nil
    local lastEmitted = value
    local function clamp(nextValue)
      value = math.max(min, math.min(max, tonumber(nextValue) or value))
      item.props.value = value
      return value
    end
    local function updateLabel(v)
      if labelItem and type(opts.formatLabel) == "function" then
        local okLbl, formatted = pcall(opts.formatLabel, v)
        if okLbl and formatted then
          item.props.label = tostring(formatted)
          labelItem:set(formatted)
        end
      end
    end
    local function emit(nextValue)
      local nextClamped = clamp(nextValue)
      if nextClamped == lastEmitted then return end
      lastEmitted = nextClamped
      updateLabel(nextClamped)
      if opts.onChange then opts.onChange(nextClamped) end
    end
    function item:set(nextValue)
      local nextClamped = clamp(nextValue)
      lastEmitted = nextClamped
      updateLabel(nextClamped)
    end
    if initialLabel and initialLabel ~= "" then
      labelItem = self:text(initialLabel, { role = "caption" })
    end
    if toolkit and toolkit.SliderBuilder then
      local ok, el = pcall(function()
        local builder = toolkit.SliderBuilder.begin()
          :min(min)
          :max(max)
          :val(value)
          :snap_int(opts.snap ~= false and (opts.step or 1) == math.floor(opts.step or 1))
          :size(fillHeight(opts.height or 28))
        builder:on_changed(function(sliderEl, nextValue)
          local dragging = false
          if sliderEl and sliderEl.sliding then
            local slid, live = pcall(function() return sliderEl:sliding() end)
            dragging = slid and live and true or false
          end
          owner._dragging = dragging
          owner._activeSlider = dragging and sliderEl or nil
          emit(nextValue)
          if dragging then
            watchDragEnd()
          else
            stopDragWatch()
            flushAfterDrag()
          end
        end)
        return builder:commence()
      end)
      if ok and el then
        add(el)
        addNode(opts.height or 28)
        item.props.engine = "native"
        return remember(item)
      end
    end
    if toolkit then
      add(Modal.slider(toolkit, {
        value = value,
        min = min,
        max = max,
        step = opts.step,
        label = opts.label,
        width = opts.width,
        rounding = radius,
        onChange = emit,
      }, ctx.backend))
      addNode(58)
      item.props.engine = "modal"
      return remember(item)
    end
    local step = opts.step or 5
    self:button("-", { width = 48, onClick = function() emit(value - step) end })
    self:text(tostring(value))
    self:button("+", { width = 48, onClick = function() emit(value + step) end })
    item.props.engine = "steps"
    return remember(item)
  end

  function view:progress(opts)
    opts = opts or {}
    local value = tonumber(opts.value) or 0
    local item = plain("progress", { value = value, indeterminate = opts.indeterminate and true or false })
    local el
    local toolkit = ht()
    local function paint(nextValue, indeterminate)
      value = tonumber(nextValue) or 0
      item.props.value = value
      item.props.indeterminate = indeterminate and true or false
      if el and el.set_value and not indeterminate then
        pcall(function() el:set_value(fraction(opts, value)) end)
      end
    end
    function item:set(nextValue)
      paint(nextValue, item.props.indeterminate)
    end
    if toolkit and toolkit.ProgressBarBuilder then
      local ok, bar = pcall(function()
        local builder = toolkit.ProgressBarBuilder.begin()
          :value(fraction(opts, value))
          :size(fillHeight(opts.height or 8))
        if opts.indeterminate and builder.indeterminate then builder:indeterminate(true) end
        return builder:commence()
      end)
      if ok and bar then el = bar; add(bar) end
    end
    addNode(opts.height or 8)
    return remember(item)
  end

  -- Right-aligned history bars. Pass false at missing sample positions.
  function view:sparkline(opts)
    opts = opts or {}
    local width = math.max(2, math.floor(opts.width or 180))
    local height = math.max(4, math.floor(opts.height or 40))
    local count = math.max(1, math.min(60, width // 2, math.floor(opts.count or 60)))
    local item = plain("sparkline", { values = {} })
    local toolkit = ht()
    local bars = {}
    if toolkit then
      local backdrop = util.hex(toolkit, opts.background == false and colors.transparent or colors.bg_deep)
      local ink = util.hex(toolkit, opts.color or colors.accent)
      local clear = util.hex(toolkit, colors.transparent)
      local graph = toolkit.RectangleBuilder.begin():size(absSize(width, height))
        :color(function() return backdrop end):border_thickness(0):rounding(math.min(radius, 4)):commence()
      add(graph)
      for i = 1, count do
        local x = ((i - 1) * width) // count
        local w = math.max(1, (i * width) // count - x - 1)
        local bar = { x = x, w = w, h = 1, visible = false }
        bar.el = toolkit.RectangleBuilder.begin():size(absSize(w, 1))
          :color(function() return bar.visible and ink or clear end):border_thickness(0):commence()
        bar.el:set_position_mode(toolkit.HT_POSITION_ABSOLUTE)
        bar.el:set_absolute_position(toolkit.vec2(x, height - 1))
        graph:add_child(bar.el)
        bars[i] = bar
      end
    end
    addNode(height)
    function item:set(values)
      values = values or {}
      item.props.values = values
      local offset = #values - count
      for i, bar in ipairs(bars) do
        local sample = values[i + offset]
        local visible = type(sample) == "number" and sample == sample
        local h = visible and math.max(1, math.floor(height * math.max(0, math.min(1, sample / 100)) + 0.5)) or 1
        if bar.h ~= h or bar.visible ~= visible then
          bar.visible, bar.h = visible, h
          bar.el:rebuild():size(absSize(bar.w, h)):commence()
          bar.el:set_absolute_position(toolkit.vec2(bar.x, height - h))
        end
      end
    end
    return remember(item)
  end

  local function indexed(kind, items, opts, mount)
    opts = opts or {}
    local labels, values = {}, {}
    local index = 1
    for i, item in ipairs(items or {}) do
      labels[i], values[i] = entry(item, i)
      if opts.value == values[i] or opts.value == labels[i] or opts.index == i then index = i end
    end
    local handle = plain(kind, { value = values[index], index = index, items = items })
    function handle:set(value)
      for i, candidate in ipairs(values) do
        if candidate == value or labels[i] == value then
          handle.props.value = values[i]
          handle.props.index = i
          if mount then mount(i, true) end
          return
        end
      end
    end
    if #labels > 0 then mount(index, false, labels, values, handle) end
    return remember(handle)
  end

  function view:select(items, opts)
    opts = opts or {}
    local toolkit = ht()
    local current
    return indexed("select", items, opts, function(index, fromSet, labels, values, handle)
      if fromSet then
        if current and current.set_current then pcall(function() current:set_current(index) end) end
        return
      end
      if toolkit and toolkit.ComboboxBuilder then
        local props = handle.props
        local ok, box = pcall(function()
          local builder = toolkit.ComboboxBuilder.begin()
            :items(labels)
            :current_item(index)
            :size(absSize(opts.width or 360, opts.height or 32))
          builder:on_changed(function(_, picked)
            if type(picked) ~= "number" or not labels[picked] then return end
            if type(items[picked]) == "table" and items[picked].disabled then
              if current and current.set_current then current:set_current(props.index) end
              return
            end
            props.value, props.index = values[picked], picked
            if opts.onChange then opts.onChange(values[picked], picked, labels[picked]) end
          end)
          return builder:commence()
        end)
        if ok and box then
          current = box
          add(box)
          addNode(opts.height or 32)
          return
        end
      end
      -- If native popups aren't available, keep the value readable without
      -- turning the option list into extra rows in the parent layout.
      self:button(labels[index], {
        width = opts.width or 360, height = opts.height or 32,
        enabled = false, alignLeft = true,
      })
    end)
  end

  function view:spin(items, opts)
    opts = opts or {}
    local toolkit = ht()
    local current
    return indexed("spin", items, opts, function(index, fromSet, labels, values)
      if fromSet then
        if current and current.set_current then pcall(function() current:set_current(index) end) end
        return
      end
      if toolkit and toolkit.SpinboxBuilder then
        local ok, box = pcall(function()
          local builder = toolkit.SpinboxBuilder.begin()
            :label(tostring(opts.label or ""))
            :items(labels)
            :current_item(index)
            :size(absSize(opts.width or 360, opts.height or 32))
          builder:on_changed(function(_, picked)
            if type(picked) ~= "number" or not labels[picked] then return end
            if opts.onChange then opts.onChange(values[picked], picked, labels[picked]) end
          end)
          return builder:commence()
        end)
        if ok and box then
          current = box
          add(box)
          addNode(opts.height or 32)
          return
        end
      end
      local function pick(at)
        at = ((at - 1) % #labels) + 1
        if opts.onChange then opts.onChange(values[at], at, labels[at]) end
      end
      local row = self:row(8)
      row:button("<", { width = 48, onClick = function() pick(index - 1) end })
      row:text(labels[index] or "")
      row:button(">", { width = 48, onClick = function() pick(index + 1) end })
    end)
  end

  function view:swatch(value, opts)
    opts = opts or {}
    local function swatchHex(raw)
      local hex = util.colorHex(raw)
      if hex then return hex:upper() end
      local rgb = not opts.hex_only and parseColor(raw)
      return rgb and toHex(rgb) or nil
    end
    local item = plain("swatch", { value = swatchHex(value) or colors.accent })
    local toolkit = ht()
    local w, h = opts.width or 36, opts.height or 36
    if toolkit and toolkit.RectangleBuilder then
      local ok, el = pcall(function()
        local box = toolkit.RectangleBuilder.begin()
          :color(function() return util.hex(toolkit, item.props.value) end)
          :border_color(function() return util.hex(toolkit, opts.border or colors.border) end)
          :border_thickness(opts.border_width or 1)
          :rounding(radius)
          :size(absSize(w, h))
          :commence()
        if opts.onClick then
          box:set_receives_mouse(true)
          box:set_mouse_button(function(btn, down)
            if btn == 1 and down then opts.onClick(item.props.value) end
          end)
        end
        return box
      end)
      if ok and el then
        add(el)
        function item:set(nextValue)
          local hex = swatchHex(nextValue)
          if not hex then return end
          item.props.value = hex
          if el.rebuild then pcall(function() el:rebuild():commence() end) end
        end
      end
    end
    if not item.set then
      function item:set(nextValue)
        local hex = swatchHex(nextValue)
        if hex then item.props.value = hex end
      end
    end
    addNode(h)
    return remember(item)
  end

  function view:date(opts)
    opts = opts or {}
    local mode = dateMode(opts)
    local parts = parseWhen(opts.value)
    local item = plain("date", { mode = mode, value = formatWhen(parts, mode) })
    local function snapshot()
      return {
        year = parts.year, month = parts.month, day = parts.day,
        hour = parts.hour, minute = parts.minute,
      }
    end
    local function emit()
      item.props.value = formatWhen(parts, mode)
      item.props.mode = mode
      if opts.onChange then opts.onChange(item.props.value, snapshot()) end
    end
    local calendar = mode ~= "time" and self:column(4) or nil
    local clock = mode ~= "date" and self:column(4) or nil
    local paintCalendar, paintClock
    local function step(field, delta)
      parts[field] = parts[field] + delta
      if field == "hour" then parts.hour = (parts.hour % 24 + 24) % 24 end
      if field == "minute" then parts.minute = (parts.minute % 60 + 60) % 60 end
      emit()
      paintClock()
    end
    paintCalendar = function()
      if not calendar then return end
      calendar:redraw()
      local title = calendar:row(6)
      title:button("<", { width = 36, height = 28, onClick = function()
        parts.month = parts.month - 1
        if parts.month < 1 then parts.month, parts.year = 12, parts.year - 1 end
        parts = clampParts(parts)
        emit()
        paintCalendar()
      end })
      title:text(MONTHS[parts.month] .. " " .. parts.year, { color = colors.fg })
      title:button(">", { width = 36, height = 28, onClick = function()
        parts.month = parts.month + 1
        if parts.month > 12 then parts.month, parts.year = 1, parts.year + 1 end
        parts = clampParts(parts)
        emit()
        paintCalendar()
      end })
      local names = calendar:row(4)
      for _, name in ipairs(WEEKDAYS) do
        names:button(name, { width = 40, height = 22, enabled = false })
      end
      local today = os.date("*t")
      local cells = {}
      for _ = 1, weekday(parts.year, parts.month, 1) do cells[#cells + 1] = false end
      for day = 1, daysIn(parts.year, parts.month) do cells[#cells + 1] = day end
      while #cells % 7 ~= 0 do cells[#cells + 1] = false end
      for start = 1, #cells, 7 do
        local week = calendar:row(4)
        for offset = 0, 6 do
          local day = cells[start + offset]
          if not day then
            week:button(" ", { width = 40, height = 28, enabled = false })
          else
            local selected = day == parts.day
            local isToday = today.year == parts.year and today.month == parts.month and today.day == day
            week:button(tostring(day), {
              width = 40,
              height = 28,
              bg = selected and colors.accent or colors.surface,
              fg = selected and colors.on_accent or colors.fg,
              border = isToday and colors.accent or colors.border,
              onClick = function()
                parts.day = day
                emit()
                paintCalendar()
              end,
            })
          end
        end
      end
    end
    paintClock = function()
      if not clock then return end
      clock:redraw()
      local shown = util.formatClock(string.format("%02d:%02d", parts.hour, parts.minute), opts.use24h)
      clock:text(shown, { color = colors.fg })
      local hours = clock:row(6)
      hours:text("Hour")
      hours:button("-", { width = 36, onClick = function() step("hour", -1) end })
      hours:button("+", { width = 36, onClick = function() step("hour", 1) end })
      if not opts.use24h then
        hours:button(parts.hour >= 12 and "PM" or "AM", { width = 56, onClick = function()
          parts.hour = (parts.hour + 12) % 24
          emit()
          paintClock()
        end })
      end
      local mins = clock:row(6)
      mins:text("Min")
      mins:button("-", { width = 36, onClick = function() step("minute", -(opts.minuteStep or 1)) end })
      mins:button("+", { width = 36, onClick = function() step("minute", opts.minuteStep or 1) end })
    end
    function item:set(value)
      local nextParts = parseWhen(value)
      if type(value) == "string" then
        if not value:match("%d%d%d%d%-%d") then
          nextParts.year, nextParts.month, nextParts.day = parts.year, parts.month, parts.day
        end
        if not value:match("%d%d?:%d%d") then
          nextParts.hour, nextParts.minute = parts.hour, parts.minute
        end
      end
      parts = nextParts
      item.props.value = formatWhen(parts, mode)
      paintCalendar()
      paintClock()
    end
    paintCalendar()
    paintClock()
    return remember(item)
  end

  function view:color(opts)
    opts = opts or {}
    local rgb = parseColor(opts.value) or parseColor(colors.accent)
    local item = plain("color", { value = toHex(rgb), rgb = { r = rgb.r, g = rgb.g, b = rgb.b } })
    local function commit(nextValue, notify)
      local parsed = parseColor(nextValue)
      if not parsed then return false end
      rgb = parsed
      item.props.value = toHex(rgb)
      item.props.rgb = { r = rgb.r, g = rgb.g, b = rgb.b }
      if notify and opts.onChange then opts.onChange(item.props.value, item.props.rgb) end
      return true
    end
    local well = self:column(8)
    local function paintWell()
      well:redraw()
      local row = well:row(8)
      row:swatch(item.props.value, {
        width = opts.swatch or 48,
        height = opts.swatch or 48,
        onClick = function()
          if opts.onChange then opts.onChange(item.props.value, item.props.rgb) end
        end,
      })
      row:text(item.props.value, { color = colors.fg })
      local chips = well:row(6)
      local palette = {
        colors.bg, colors.surface, colors.fg, colors.accent,
        colors.success, colors.warning, colors.info,
      }
      for hue = 0, 300, 30 do palette[#palette + 1] = hslHex(hue, 0.72, 0.48) end
      for _, hex in ipairs(palette) do
        chips:swatch(hex, {
          width = 22,
          height = 22,
          border = hex == item.props.value and colors.fg or colors.border,
          onClick = function()
            commit(hex, true)
            paintWell()
          end,
        })
      end
    end
    self:input({
      placeholder = "#RRGGBB",
      value = item.props.value,
      onChange = function(txt)
        if commit(txt, true) then paintWell() end
      end,
    })
    self:input({
      placeholder = "R, G, B",
      value = string.format("%d, %d, %d", rgb.r, rgb.g, rgb.b),
      onChange = function(txt)
        if commit(txt, true) then paintWell() end
      end,
    })
    function item:set(value)
      if commit(value, false) then paintWell() end
    end
    paintWell()
    return remember(item)
  end

  -- A live data callback without rebuilding existing controls.
  function view:subscribe(service, render)
    if service and service.subscribe then
      local unsubscribe
      local active = true
      local function stop()
        active = false
        if type(unsubscribe) == "function" then unsubscribe() end
      end
      resources[stop] = scope
      unsubscribe = service.subscribe(function(st)
        if active then render(st or {}) end
      end)
      if not active and type(unsubscribe) == "function" then unsubscribe() end
    else
      render(service and service.get and service.get() or {})
    end
  end

  function view:bind(service, render)
    local function paint(st)
      if self:clear(function() paint(service and service.get and service.get() or {}) end) == false then return end
      local ok, err = pcall(render, self, st or {})
      if not ok then self:text(tostring(err)) end
      if owner and owner.fit then pcall(function() owner:fit() end) end
    end
    if service and service.subscribe then
      local unsubscribe = service.subscribe(paint)
      if type(unsubscribe) == "function" then
        owner._unsubscribers = owner._unsubscribers or {}
        table.insert(owner._unsubscribers, unsubscribe)
      end
    else
      paint(service and service.get and service.get() or {})
    end
  end

  function view:searchable(opts, render)
    if type(opts) == "function" then opts, render = {}, opts end
    opts = opts or {}
    local results
    local painting = false
    local lastQuery = opts.value or ""
    local function paint(query)
      if painting then return end
      if not results or results:clear() == false then return end
      painting = true
      lastQuery = tostring(query or "")
      local ok, err = pcall(render, results, lastQuery, paint)
      if not ok then results:text(tostring(err)) end
      if opts.relayoutParent then
        self:relayout()
      else
        results:relayout()
      end
      painting = false
    end
    local input = self:input({
      placeholder = opts.placeholder,
      value = opts.value,
      autofocus = opts.autofocus ~= false,
      height = opts.height,
      onSubmit = opts.onSubmit,
      onChange = function(txt) paint(txt) end,
    })
    local colOpts = {}
    if opts.columnWidth then colOpts.width = opts.columnWidth end
    if opts.gap then colOpts.gap = opts.gap end
    results = self:column(next(colOpts) and colOpts or nil)
    paint(lastQuery)
    return {
      input = input,
      results = results,
      refresh = function(q) paint(q ~= nil and q or lastQuery) end,
    }
  end

  return view
end

function M.view(ctx, parent, modal, unframedWidth)
  local view = make(ctx, parent, nil, { modal = modal })
  view._unframedWidth = unframedWidth
  return view
end

return M
