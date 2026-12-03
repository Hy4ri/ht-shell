local colors = require("colors")

local modes = {
  ["power-saver"] = { "Power Saver", "leaf" },
  balanced = { "Balanced", "scales" },
  performance = { "Performance", "bolt" },
}

local function mode(id)
  return modes[id] or { id or "Power profiles", "compass" }
end

return {
  api = 1,
  id = "power_profiles",
  widget = {
    defaults = { show_icon = true, show_label = false, tooltip = "Power profiles" },
    setup = function(w)
      w:bindIconLabel(w.shell.power_profiles, function(widget, st)
        local label, icon = table.unpack(mode(st.active))
        local opts = widget.opts or {}
        local tip = st.active and ("Power profile: " .. label)
          or (st.loading and "Reading power profiles…" or "Power profiles are unavailable")
        local value = (opts.show_label or opts.show_icon == false) and (st.active and label or "Power profiles") or nil
        return widget.shell.icons.pick(opts.icons, st.active or "unavailable", icon),
          value, not st.active and colors.muted or nil, nil, tip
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
        if st.pending then v:text("Switching to " .. mode(st.pending)[1] .. "…", { role = "caption" }) end
        if st.loading then v:text("Reading power profiles…", { role = "caption" }) end
        if st.error then v:text(st.error, { role = "caption", color = st.active and colors.warning or colors.muted }) end
        for _, id in ipairs(st.profiles or {}) do
          local label, icon = table.unpack(mode(id))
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
