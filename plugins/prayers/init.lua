local colors = require("colors")

local function presentation(w, st)
  local icons = w.shell.icons
  local prayers = w.shell.prayers
  local opts = w.opts or {}
  local symbol = (icons.resolve and icons.resolve(opts.icon, icons.prayer)) or (opts.icon or icons.prayer)
  if not st.ready or not st.next_prayer then
    if st.error and not st.loading then
      return symbol, opts.error_text or "!", colors.warning
    end
    return symbol, opts.loading_text or "…", colors.fg_muted
  end
  local next_prayer = st.next_prayer
  local left = prayers.formatRemaining(next_prayer.remaining_sec)
  return symbol, opts.show_name and (next_prayer.name .. " " .. left) or left
end

return {
  api = 1,
  id = "prayers",
  widget = {
    defaults = { show_icon = true, show_name = false, tooltip = "Prayer times" },
    setup = function(w)
      w:bindIconLabel(w.shell.prayers, presentation)
    end,
    on = {
      right_click = function(w) w:action("refresh") end,
    },
  },
  actions = {
    refresh = function(shell)
      if shell.prayers and shell.prayers.refresh then shell.prayers.refresh(true) end
      if shell.notify then shell.notify("Prayers: refreshing...") end
    end,
  },
  desktop = {
    title = "Prayer Times",
    icon = "prayer",
    unframed = true,
    width = 260,
    height = 248,
    min_width = 220,
    min_height = 232,
    setup = function(view, shell, _, bounds)
      local prayers = shell.prayers or {}
      local width = bounds and bounds.content_width or 236
      view:bind(prayers, function(v, st)
        st = st or {}
        if st.ready and st.next_prayer then
          local left = prayers.formatRemaining and prayers.formatRemaining(st.next_prayer.remaining_sec) or ""
          v:text(tostring(st.next_prayer.name or "Next Prayer"), { font_pt = 27, clamp = width, clampHeight = 37, color = colors.accent })
          v:text(left ~= "" and ("in " .. left .. (st.next_prayer.tomorrow and "  ·  Tomorrow" or "")) or "", { color = colors.accent, clamp = width })
        elseif st.loading then
          v:heading("Prayer Times", { clamp = width })
          v:text("Loading prayer times...", { role = "caption", color = colors.fg_muted, clamp = width })
        elseif st.error then
          v:heading("Prayer Times", { clamp = width })
          v:text(tostring(st.error), { role = "caption", color = colors.warning, clamp = width })
        else
          v:heading("Prayer Times", { clamp = width })
          v:text("No prayer times available", { role = "caption", color = colors.fg_muted, clamp = width })
        end

        local list = st.prayers or {}
        if #list > 0 then
          local schedule = v:column({ gap = 3 })
          for _, entry in ipairs(list) do
            local formatted = (prayers.formatClock and entry.time)
              and prayers.formatClock(entry.time, st.format_24h)
              or tostring(entry.time or "--:--")
            local color = entry.is_next and colors.accent
              or (entry.passed and colors.fg_muted or colors.fg)
            local row = schedule:row(8)
            row:text(tostring(entry.name or entry.key or ""), { width = width // 2, role = "caption", color = color })
            row:text(formatted, { width = width - width // 2 - 8, role = "caption", color = color })
          end
        end
      end)
    end,
  },
  panel = {
    title = "Prayers",
    width = 360,
    max_height = 460,
    open = function(view, shell)
      local prayers = shell.prayers or {}
      view:bind(prayers, function(v, st)
        local contentW = 360 - 24
        local loc = st.city or "Prayers"
        if st.city and st.country and st.country ~= "" then
          loc = st.city .. ", " .. st.country
        end
        local header = v:split(36, 8)
        local hint = header.left:text(loc, { role = "title", clamp = contentW - 44 })
        header.right:button("", {
          icon = "svg:refresh", actionLabel = "Refresh prayer times", hint = hint,
          width = 36, height = 36, enabled = prayers.refresh ~= nil and not st.loading,
          onClick = function() prayers.refresh(true) end,
        })
        local dateLine = st.date_readable
        if st.hijri and st.hijri ~= "" then
          dateLine = dateLine and (dateLine .. "  ·  " .. st.hijri) or st.hijri
        end
        if dateLine and dateLine ~= "" then
          v:text(dateLine, { role = "caption", color = colors.fg_muted, clamp = contentW })
        end
        if st.next_prayer then
          local left = prayers.formatRemaining and prayers.formatRemaining(st.next_prayer.remaining_sec) or ""
          local summary = "Next: " .. tostring(st.next_prayer.name or "")
          if left ~= "" then summary = summary .. " in " .. left end
          v:text(summary, { color = colors.accent, clamp = contentW })
        end
        local list = st.prayers or {}
        if #list > 0 then
          local schedule = v:card({ padding = 10, gap = 4, bg = colors.bg_deep, border = colors.border })
          local innerW = contentW - 20
          local nameW, badgeW = 110, 56
          local timeW = innerW - nameW - badgeW - 16
          for _, entry in ipairs(list) do
            local formatted = (prayers.formatClock and entry.time)
              and prayers.formatClock(entry.time, st.format_24h)
              or tostring(entry.time or "--:--")
            local color = entry.is_next and colors.accent
              or (entry.passed and colors.fg_muted or colors.fg)
            local row = schedule:row({ gap = 8, height = 24 })
            row:text(tostring(entry.name or entry.key or ""), {
              width = nameW, height = 24, clamp = nameW, clampHeight = 24, color = color,
            })
            row:text(formatted, {
              width = timeW, height = 24, clamp = timeW, clampHeight = 24, align = "right", color = color,
            })
            row:text(entry.is_next and "Next" or "", {
              role = "caption", width = badgeW, height = 24, clamp = badgeW, clampHeight = 24,
              align = "right", color = colors.accent,
            })
          end
        elseif st.loading then
          v:text("Loading prayer times...", { role = "caption", color = colors.fg_muted })
        elseif st.error then
          v:text(tostring(st.error), { role = "caption", color = colors.warning })
        else
          v:text("No prayer times available", { role = "caption", color = colors.fg_muted })
        end
      end)
    end,
  },
}
