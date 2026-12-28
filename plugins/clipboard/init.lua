local colors = require("colors")

local PANEL_W = 780
local PANEL_H = 480
local INNER_W = 752
local PANE_GAP = 12
local LIST_W = 340
local PREVIEW_W = 386
local PANE_H = 384
local PREVIEW_META_H = 18
local PREVIEW_BODY_H = PANE_H - PREVIEW_META_H - 8
local TEXT_WRAP_W = PREVIEW_W - 14
local MAX_PREVIEW_BYTES = 32768
local MAX_PREVIEW_LINES = 400

local function presentation(w, st)
  local icons = w.shell.icons
  local opts = w.opts or {}
  local symbol = opts.label or icons.clipboard
  if not st.available then return symbol, nil, colors.fg_muted end
  local count = st.count or 0
  return symbol, opts.show_count ~= false and count > 0 and tostring(count) or nil
end

local function itemLabel(clip, item)
  local label = item.preview or item.text or ""
  if label == "" then label = item.kind == "image" and "Image" or "Clipboard item" end
  if clip.truncate then label = clip.truncate(label, 42) end
  return label
end

local function imageFormat(mime)
  if type(mime) ~= "string" then return "Image" end
  local sub = mime:match("^image/(.+)$")
  return sub and sub:upper() or "Image"
end

local function previewMeta(clip, item)
  local parts = {}
  if item.kind == "image" then
    parts[#parts + 1] = imageFormat(item.mime)
    if (item.width or 0) > 0 and (item.height or 0) > 0 then
      parts[#parts + 1] = string.format("%dx%d", item.width, item.height)
    end
  else
    parts[#parts + 1] = "Text"
  end
  if (item.bytes or 0) > 0 and clip.formatBytes then
    parts[#parts + 1] = clip.formatBytes(item.bytes)
  end
  if (item.timestamp or 0) > 0 and clip.formatAge then
    parts[#parts + 1] = clip.formatAge(item.timestamp)
  end
  return table.concat(parts, " · ")
end

local function renderPreview(pane, clip, item, clearFirst)
  if clearFirst and pane:clear() == false then return end
  if not item then
    pane:text("Hover an item to preview", { role = "caption", color = colors.fg_muted })
    return
  end

  local meta = previewMeta(clip, item)
  if meta ~= "" then
    pane:text(meta, { role = "caption", color = colors.fg_muted, clamp = PREVIEW_W, clampHeight = PREVIEW_META_H })
  end

  if item.kind == "image" then
    local path = (clip.previewImagePath and clip.previewImagePath(item))
      or (clip.thumbPath and clip.thumbPath(item))
      or (clip.itemPath and clip.itemPath(item))
      or item.path
    if path and path ~= "" then
      pane:image(path, { width = PREVIEW_W, height = PREVIEW_BODY_H, fit = "contain" })
    else
      pane:text("Image preview unavailable", { role = "caption", color = colors.fg_muted })
    end
    return
  end

  local fullText, truncated
  if clip.readText then
    fullText, truncated = clip.readText(item, MAX_PREVIEW_BYTES)
  else
    fullText, truncated = item.text or item.preview or "", false
  end

  local scroller = pane:scroll({ width = PREVIEW_W, height = PREVIEW_BODY_H, gap = 2, fixed = true })
  if fullText and fullText ~= "" then
    scroller:text(fullText, {
      wrap = true,
      width = TEXT_WRAP_W,
      maxLines = MAX_PREVIEW_LINES,
      role = "body",
      color = colors.fg,
    })
  else
    scroller:text("Empty text", { role = "caption", color = colors.fg_muted })
  end

  if truncated then
    local note = (item.bytes or 0) > 0 and clip.formatBytes
      and string.format("Showing first %s of %s", clip.formatBytes(MAX_PREVIEW_BYTES), clip.formatBytes(item.bytes))
      or "Preview truncated"
    scroller:text(note, { role = "caption", color = colors.fg_muted })
  end
end

return {
  api = 1,
  id = "clipboard",
  widget = {
    defaults = { show_icon = true, tooltip = "Clipboard history", show_count = true },
    setup = function(w)
      w:bindIconLabel(w.shell.clipboard, presentation)
    end,
    on = {
      right_click = function(w) w:action("copy_latest") end,
    },
  },
  actions = {
    copy_latest = function(shell)
      local st = shell.clipboard and shell.clipboard.get and shell.clipboard.get() or {}
      local top = st.items and st.items[1]
      if top and shell.clipboard.copy then shell.clipboard.copy(top.id) end
    end,
  },
  panel = {
    title = "Clipboard",
    width = PANEL_W,
    height = PANEL_H,
    max_height = PANEL_H + 80,
    placement = "center",
    open = function(view, shell)
      local clip = shell.clipboard or {}
      view:bind(clip, function(v, st)
        local items = st.items or {}
        local topBar = v:split(36, 8)
        topBar.left:button("Clear history", {
          width = 144,
          variant = "danger",
          enabled = st.available and #items > 0 or false,
          onClick = function() if clip.clear then clip.clear() end end,
        })
        if #items > 0 then
          local label = #items == 1 and "1 item" or string.format("%d items", #items)
          topBar.right:text(label, { role = "caption", color = colors.fg_muted })
        end
        if st.last_error then
          local errCard = v:card({ width = INNER_W, padding = 10, gap = 4, bg = colors.bg_deep, border = colors.border })
          errCard:text(tostring(st.last_error), { role = "caption", color = colors.error, clamp = INNER_W - 20 })
        end
        if st.loading then
          v:text("Loading clipboard history...", { role = "caption", color = colors.fg_muted })
          return
        end
        if #items == 0 then
          v:text(st.available and "No clips yet" or "Clipboard history unavailable", { role = "caption", color = colors.fg_muted })
          return
        end
        local mainRow = v:row({ gap = PANE_GAP, width = INNER_W, height = PANE_H })
        local previewPane
        local shown = items[1]
        local function showPreview(item)
          if item == shown then return end
          shown = item
          renderPreview(previewPane, clip, item, true)
        end
        local function copy(index)
          local item = items[index]
          showPreview(item)
          if clip.copy and item.id then clip.copy(item.id) end
          if shell.panel and shell.panel.close then shell.panel.close() end
        end
        mainRow:scrollRows(#items, {
          width = LIST_W, height = PANE_H, rowHeight = 36, gap = 6, fixed = true,
          nav = st.available == true and {
            verticalOnly = true, onActivate = copy,
            onNavigate = function(index) showPreview(items[index]) end,
          } or nil,
        }, function(row, index)
          local item = items[index]
          row:button(itemLabel(clip, item), {
            width = LIST_W - 12, navIndex = index, alignLeft = true,
            enabled = st.available == true,
            onHover = function(hovered)
              if hovered then showPreview(item) end
            end,
            onClick = function() copy(index) end,
          })
        end)
        mainRow:separator({ vertical = true, height = PANE_H })
        previewPane = mainRow:card({ width = PREVIEW_W, height = PANE_H, padding = 10, gap = 8, bg = colors.bg_deep, border = colors.border })
        renderPreview(previewPane, clip, shown, false)
      end)
    end,
  },
}
