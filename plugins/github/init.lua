local colors = require("colors")

local WIDTH, PAD = 396, 14
local LIST_WIDTH = WIDTH - 2 * PAD - 2
local ICON_SIZE, BUTTON_WIDTH, GAP, INSET = 16, 36, 10, 10
local TEXT_WIDTH = LIST_WIDTH - 12 - ICON_SIZE - BUTTON_WIDTH - 2 * (GAP + INSET)

local kinds = {
  PullRequest = { "Pull request", "git_pull_request" },
  Issue = { "Issue", "git_issue" },
  Discussion = { "Discussion", "chat" },
  Commit = { "Commit", "code" },
  Release = { "Release", "tag" },
  CheckSuite = { "Checks", "bolt" },
  RepositoryVulnerabilityAlert = { "Security alert", "shield" },
}

local function presentation(w, st)
  local count = st.items and #st.items or 0
  if count == 0 then
    if not st.error then return nil, "" end
    return w.shell.icons.github, "!", colors.warning, false, st.error .. "\nRight-click: refresh"
  end
  local tip = ("%d unread GitHub notification%s"):format(count, count == 1 and "" or "s")
  if st.error then tip = tip .. " (last synced)" end
  return w.shell.icons.github, count > 99 and "99+" or tostring(count),
    st.error and colors.warning or colors.accent, nil, tip .. "\nLeft-click: open notifications · Right-click: refresh"
end

local function canOpen(shell)
  local items = shell.github.get().items
  return items ~= nil and #items > 0
end

local function plain(text)
  return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

return {
  api = 1,
  id = "github",
  actions = {
    open = function(shell) shell.github.open() end, -- optional browser shortcut
    refresh = function(shell) shell.github.refresh() end,
  },
  widget = {
    defaults = { show_icon = true },
    setup = function(w) w:bindIconLabel(w.shell.github, presentation) end,
    on = { right_click = function(w) w:action("refresh") end },
  },
  panel = {
    title = "GitHub notifications",
    placement = "bar",
    header = false,
    backdrop = false,
    width = WIDTH,
    padding = PAD,
    max_height = 480,
    can_open = canOpen,
    open = function(view, shell)
      local svc = shell.github
      view:bind(svc, function(v, st)
        local items = st.items or {}
        if #items == 0 then
          local box = v:card({ dir = "row", padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:icon("github", { size = 18, color = colors.fg_muted })
          box:text(st.error and tostring(st.error) or "No unread notifications", {
            role = "caption", color = st.error and colors.warning or colors.fg_muted,
            clamp = LIST_WIDTH - 56,
          })
          return
        end
        if st.error then v:text("Could not refresh. Showing last synced notifications.", { role = "caption", color = colors.warning }) end
        if st.markError then
          local message = st.markError == "all" and "Could not mark all as read. Try again." or "Could not mark as read. Try again."
          v:text(message, { role = "caption", color = colors.warning })
        end
        local busy = st.loading or st.marking or st.markingAll or st.bulkPending
        local bulkIndex = #items + 1
        local hint
        local status = st.bulkPending and "Waiting for GitHub…" or ("%d unread"):format(#items)
        local function mark(i)
          if busy then return end
          if i == bulkIndex then svc.markAllRead() else svc.markRead(items[i].id) end
        end
        v:scrollRows(#items, {
          width = LIST_WIDTH, height = 296, rowHeight = 62, gap = 6, rowGap = GAP,
          rowBg = colors.surface, rowInset = INSET,
          nav = { count = bulkIndex, initialFocus = false, onActivate = mark },
        }, function(row, i)
          local item = items[i]
          local kind = kinds[item.kind]
          local meta = item.repo ~= "" and item.repo or "GitHub"
          if kind then meta = meta .. "  ·  " .. kind[1] end
          local glyph = row:column({ width = ICON_SIZE, gap = 0 })
          glyph:spacer(3)
          glyph:icon(kind and kind[2] or "bell", { size = ICON_SIZE, color = colors.fg_muted })
          local text = row:column({ width = TEXT_WIDTH, gap = 2 })
          text:text(item.title ~= "" and item.title or "Untitled notification", {
            wrap = true, width = TEXT_WIDTH, maxLines = 2, font_pt = 12,
          })
          text:text(plain(meta), { role = "caption", font_pt = 9, color = colors.fg_muted, clamp = TEXT_WIDTH })
          local marking = st.marking == item.id
          row:button("", {
            variant = "ghost", fg = colors.fg, icon = marking and "svg:clock" or "svg:check",
            actionLabel = marking and "Marking notification as read" or "Mark as read",
            width = BUTTON_WIDTH, height = 36, icon_size = ICON_SIZE, navIndex = i,
            enabled = not busy, onClick = function() mark(i) end,
            onHover = function(hovered)
              if hint then hint:set(hovered and "Mark as read" or status) end
            end,
          })
        end)
        local footer = v:split(36, 10)
        hint = footer.left:text(status, { role = "caption", font_pt = 10, width = 212, clamp = 212 })
        footer.right:button(st.markingAll and "Marking…" or "Mark all read", {
          variant = "secondary", width = 120, height = 36, font_pt = 10,
          navIndex = bulkIndex, enabled = not busy, onClick = function() mark(bulkIndex) end,
        })
      end)
    end,
  },
}
