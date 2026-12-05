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
    width = 260,
    height = 240,
    open = function(view, shell)
      local service = shell.power_profiles
      view:heading("Power profiles")
      view:column({ gap = 8 }):bind(service, function(v, st)
        if st.pending then v:text("Switching to " .. service.describe(st.pending) .. "…", { role = "caption" }) end
        if st.loading then v:text("Reading power profiles…", { role = "caption" }) end
        if st.error then v:text(st.error, { role = "caption", color = st.active and colors.warning or colors.fg_muted }) end
        for _, id in ipairs(st.profiles or {}) do
          local label, icon = service.describe(id)
          local active = st.active == id
          v:button(active and (label .. " (active)") or label, {
            alignLeft = true,
            icon = icon,
            enabled = not st.pending and not active,
            onClick = function() service.setProfile(id) end,
          })
        end
      end)
    end,
  },
}
