return {
  -- Backgrounds & surfaces
  bg_deep     = "#121417",   -- recessed wells (inputs)
  bg          = "#191c20",   -- shell background (bar, panels, cards, modals, toasts, menus)
  surface     = "#2c3138",   -- raised controls (buttons, chips)

  -- Text & icons
  fg          = "#f0f2f5",   -- primary text and icons
  sec_fg      = "#c6cbd2",   -- secondary / metadata text
  muted       = "#a7afb9",   -- muted / disabled / hint text

  -- Interactive states (stepped above surface so they work on bg and surface)
  hover       = "#373f49",   -- hovered element
  pressed     = "#464f5b",   -- pressed element

  -- Accent & status
  accent      = "#4a6fa5",   -- primary accent (borders, active chrome, focus)
  accent_bg   = "#293d57",   -- tinted accent fill (selected items, active chips)
  urgent_bg   = "#5a4029",   -- urgent workspace fill
  fullscreen_bg = "#334b50", -- inactive fullscreen workspace fill
  danger      = "#a7313c",   -- destructive action fill
  warning     = "#e9bc7d",   -- warning text / state
  error       = "#f8a5ab",   -- error / critical text
  active      = "#a8c8f2",   -- active status text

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
