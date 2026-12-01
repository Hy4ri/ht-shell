-- Single source of truth for all colors in ht-shell.
-- One variable per semantic role. Do not hardcode hex or ht.color(...)
-- anywhere in config, lib, or plugins.

return {
  -- Backgrounds & surfaces
  bg_deep     = "#080808",   -- recessed wells (inputs)
  bg          = "#101010",   -- primary background (bar, base)
  sec_bg      = "#222222",   -- secondary background (cards, modals, toasts, menus)
  surface     = "#333333",   -- raised controls (buttons, chips)

  -- Text & icons
  fg          = "#ececec",   -- primary text and icons
  sec_fg      = "#c8c8c8",   -- secondary / metadata text
  muted       = "#a3a3a3",   -- muted / disabled / hint text

  -- Interactive states (stepped above surface so they work on bg, sec_bg, and surface)
  hover       = "#444444",   -- hovered element
  pressed     = "#555555",   -- pressed element

  -- Accent & status
  accent      = "#e23c3c",   -- primary accent (borders, active chrome, focus)
  accent_bg   = "#4a2226",   -- tinted accent fill (selected items, active chips)
  urgent_bg   = "#69401d",   -- urgent workspace fill
  fullscreen_bg = "#25475d", -- inactive fullscreen workspace fill
  danger      = "#b52626",   -- destructive action fill
  warning     = "#f2b56a",   -- warning text / state
  error       = "#ff9d96",   -- error / critical text
  active      = "#ffb4ac",   -- active status text

  -- Borders & overlays
  border      = "#ffffff24", -- borders and separators
  scrim       = "#00000088", -- modal / lockscreen backdrop
  transparent = "#00000000",

  -- Screenshot annotation ink palette
  annotation_red    = "#e23c3c",
  annotation_yellow = "#f2c94c",
  annotation_green  = "#4cd964",
  annotation_blue   = "#4da3ff",
  annotation_white  = "#f5f5f5",
  annotation_black  = "#141414",
}
