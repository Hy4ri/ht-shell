-- Host controls. The table returned to a plugin never carries a hyprtoolkit element.
local Modal = require("lib.modal")

local M = {}

local function plain(kind, props)
  return { kind = kind, props = props or {} }
end

local function make(ctx, parent, root)
  local body = parent
  local view = { _items = {} }
  local function add(el)
    if body and el and body.addChild then body:addChild(el) end
  end
  local function remember(item)
    view._items[#view._items + 1] = item
    if root and root ~= view then root._items[#root._items + 1] = item end
    return item
  end

  function view:clear()
    view._items = {}
    if root and root ~= view then root._items = {} end
    if body and body.clearChildren then pcall(function() body:clearChildren() end) end
  end

  function view:text(str, opts)
    opts = opts or {}
    if ctx and ctx.ht then add(Modal.text(ctx.ht, tostring(str or ""), opts)) end
    return remember(plain("text", { text = str }))
  end

  function view:button(label, opts)
    opts = opts or {}
    if ctx and ctx.ht then
      add(Modal.button(ctx.ht, tostring(label or ""), {
        onClick = opts.onClick,
        width = opts.width or 360,
        height = opts.height or 32,
      }))
    end
    return remember(plain("button", { label = label, onClick = opts.onClick }))
  end

  function view:row(gap)
    return remember(plain("row", { gap = gap }))
  end

  function view:column(gap)
    if not (ctx and ctx.ht) then return make(ctx, nil, root or view) end
    local ht = ctx.ht
    local col = ht.ColumnLayoutBuilder.begin():gap(gap or 8)
      :size(ht.dynamicSize(ht.HT_SIZE_PERCENT, ht.HT_SIZE_AUTO, 1, 0)):commence()
    add(col)
    return make(ctx, col, root or view)
  end

  function view:split(height, gap)
    if ctx and ctx.ht then
      local row = Modal.splitRow(ctx.ht, height, gap)
      add(row.el)
    end
    return remember(plain("split", { height = height, gap = gap }))
  end

  function view:scroll(opts)
    opts = opts or {}
    if not (ctx and ctx.ht) then return make(ctx, nil, root or view) end
    local list = Modal.scrollList(ctx.ht, body, {
      width = opts.width or 380,
      height = opts.height or 220,
      gap = opts.gap or 6,
    })
    return make(ctx, list.column, root or view)
  end

  function view:input(opts)
    opts = opts or {}
    local ht = ctx and ctx.ht
    if ht and ht.TextboxBuilder then
      local box = ht.TextboxBuilder.begin()
        :placeholder(opts.placeholder or "")
        :defaultText(opts.value or "")
        :multiline(false)
        :onTextEdited(function(_, txt)
          if opts.onChange then opts.onChange(txt) end
          if opts.onSubmit then opts.onSubmit(txt) end
        end)
        :size(ht.dynamicSize(ht.HT_SIZE_ABSOLUTE, ht.HT_SIZE_ABSOLUTE, opts.width or 360, opts.height or 32))
        :commence()
      add(box)
    end
    return remember(plain("input", { value = opts.value, onSubmit = opts.onSubmit, onChange = opts.onChange }))
  end

  function view:slider(opts)
    opts = opts or {}
    local value = tonumber(opts.value) or 0
    local step = opts.step or 5
    local function set(nextValue)
      value = math.max(opts.min or 0, math.min(opts.max or 100, nextValue))
      if opts.onChange then opts.onChange(value) end
    end
    self:button("-", { width = 48, onClick = function() set(value - step) end })
    self:text(tostring(value))
    self:button("+", { width = 48, onClick = function() set(value + step) end })
    return remember(plain("slider", { value = value }))
  end

  function view:image(path, opts)
    return remember(plain("image", { path = path, opts = opts }))
  end

  function view:icon(name)
    return remember(plain("icon", { name = name }))
  end

  function view:bind(service, render)
    local function paint(st)
      self:clear()
      local ok, err = pcall(render, self, st or {})
      if not ok then
        self:text(tostring(err))
      end
    end
    if service and service.subscribe then
      service.subscribe(paint)
    else
      paint(service and service.get and service.get() or {})
    end
  end

  return view
end

function M.view(ctx, parent)
  return make(ctx, parent, nil)
end

return M
