return {
  name = "Catppuccin Mocha",
  -- Backgrounds & surfaces
  bg_deep     = "#181825",   -- recessed wells (inputs)
  bg          = "#1e1e2e",   -- shell background (bar, panels, cards, modals, toasts, menus)
  surface     = "#313244",   -- raised controls (buttons, chips)

  -- Text & icons
  fg          = "#cdd6f4",   -- primary text and icons
  sec_fg      = "#bac2de",   -- secondary / metadata text
  muted       = "#a6adc8",   -- muted / disabled / hint text

  -- Interactive states (stepped above surface so they work on bg and surface)
  hover       = "#45475a",   -- hovered element
  pressed     = "#585b70",   -- pressed element

  -- Accent & status
  accent      = "#5a65a0",   -- primary accent (borders, active chrome, focus)
  accent_bg   = "#394067",   -- tinted accent fill (selected items, active chips)
  urgent_bg   = "#583e35",   -- urgent workspace fill
  fullscreen_bg = "#24474d", -- inactive fullscreen workspace fill
  danger      = "#8b3e50",   -- destructive action fill
  warning     = "#f9e2af",   -- warning text / state
  error       = "#f38ba8",   -- error / critical text
  active      = "#b4befe",   -- active status text

  -- Borders & overlays
  border      = "#cdd6f43b", -- borders and separators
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
