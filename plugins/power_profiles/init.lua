local colors = require("colors")

return {
  api = 1,
  id = "power_profiles",
  widget = {
    defaults = { show_icon = true, show_label = false, tooltip = "Power profiles" },
    setup = function(w)
      w:bindIconLabel(w.shell.power_profiles, function(widget, st)
        local label, icon = widget.shell.power_profiles.describe(st.active)
        local opts = widget.opts or {}
        local tip = st.active and ("Power profile: " .. label)
          or (st.loading and "Reading power profiles…" or "Power profiles are unavailable")
        local value = (opts.show_label or opts.show_icon == false) and (st.active and label or "Power profiles") or nil
        return widget.shell.icons.pick(opts.icons, st.active or "unavailable", icon),
          value, not st.active and colors.fg_muted or nil, nil, tip
      end)
    end,
  },
  panel = {
    title = "Power profiles",
    width = 360,
    max_height = 420,
    open = function(view, shell)
      local PANEL_WIDTH = 360
      local CONTENT_WIDTH = PANEL_WIDTH - 24
      local service = shell.power_profiles or {}
      view:bind(service, function(v, st)
        local header = v:row({ gap = 8, height = 28 })
        header:icon("gauge", { size = 18, color = colors.fg_secondary, box_w = 20, box_h = 28 })
        header:text("Power profiles", {
          role = "title",
          height = 28,
          clamp = CONTENT_WIDTH - 28,
          clampHeight = 28,
        })

        if st.pending then
          v:text("Switching to " .. service.describe(st.pending) .. "…", { role = "caption", color = colors.fg_muted })
        end
        if st.loading then
          local box = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          box:text("Reading power profiles…", { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 28 })
        end
        if st.error then
          local errCard = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 10, gap = 8, bg = colors.bg_deep, border = colors.border })
          errCard:icon("warning", { size = 16, color = colors.error, box_w = 18, box_h = 20 })
          errCard:text(tostring(st.error), {
            role = "caption",
            color = colors.error,
            clamp = CONTENT_WIDTH - 46,
          })
        end

        local profiles = st.profiles or {}
        if #profiles == 0 and not st.loading then
          local empty = v:card({ dir = "row", width = CONTENT_WIDTH, padding = 14, gap = 10, bg = colors.bg_deep, border = colors.border })
          empty:text("No power profiles available", { role = "caption", color = colors.fg_muted, clamp = CONTENT_WIDTH - 28 })
          return
        end

        if #profiles > 0 then
          local list = v:card({ width = CONTENT_WIDTH, padding = 10, gap = 6, bg = colors.bg_deep, border = colors.border })
          for _, id in ipairs(profiles) do
            local label, icon = service.describe(id)
            local active = st.active == id
            list:button(active and (label .. " (active)") or label, {
              alignLeft = true,
              height = 36,
              icon = icon,
              selected = active,
              enabled = not st.pending and not active,
              onClick = function() service.setProfile(id) end,
            })
          end
        end
      end)
    end,
  },
}
