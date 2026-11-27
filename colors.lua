-- Centralized color palette for ht-shell.
-- Do not hardcode hex colors or ht.color(...) literals in configs, libs, or widgets;
-- require("colors") and reference these semantic variables instead.
return {
  -- Base & backgrounds
  transparent    = "#00000000",
  black          = "#000000",
  bg             = "#121212",   -- main background (bar, wallpaper fallback)
  bg_deep        = "#111111",   -- recessed / image-well background
  bg_overlay     = "#141414f2", -- modal & floating panel background
  backdrop       = "#00000088", -- fullscreen dim backdrop behind modals
  lock_scrim     = "#00000044", -- subtle scrim over lock screen wallpaper

  -- Surfaces (buttons, cards, tiles)
  surface        = "#1f1f1f",
  surface_hover  = "#2d2d2d",
  surface_active = "#3a3a3a",
  tile           = "#1d1d1d",
  tile_hover     = "#2a2a2a",

  -- Font / text colors
  fg             = "#eeeeee",   -- primary text
  fg_strong      = "#ffffff",   -- headings & emphasized text
  fg_soft        = "#dddddd",   -- item labels
  fg_muted       = "#999999",   -- hints, counts, secondary text

  -- Accent & status
  accent         = "#990000",   -- primary accent (borders, active workspace)
  accent_bright  = "#cc2222",   -- bright accent (active selection ring)
  accent_alpha   = "#99000080", -- translucent accent (pressed state)
  danger_hover   = "#990000cc", -- close / destructive hover

  -- Bar emphasis and readable state tints
  bar_selected   = "#542125",
  status_active  = "#ff9f99",
  status_warning = "#f6b86e",

  -- Borders
  border         = "#ffffff24", -- default border
  border_subtle  = "#ffffff14", -- idle / subtle border
  border_hover   = "#ffffff44", -- hovered border

  -- Interactive state tints
  hover          = "#ffffff14", -- default hover tint
  hover_strong   = "#ffffff20", -- stronger hover tint
  active         = "#ffffff29", -- default pressed tint
}
