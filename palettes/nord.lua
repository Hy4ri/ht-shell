return {
  name = "Nord",
  -- Backgrounds & surfaces
  bg_deep     = "#242933",   -- recessed wells (inputs)
  bg          = "#2e3440",   -- shell background (bar, panels, cards, modals, toasts, menus)
  surface     = "#3b4252",   -- raised controls (buttons, chips)

  -- Text & icons
  fg          = "#eceff4",   -- primary text and icons
  sec_fg      = "#e5e9f0",   -- secondary / metadata text
  muted       = "#c5ccd9",   -- muted / disabled / hint text

  -- Interactive states (stepped above surface so they work on bg and surface)
  hover       = "#434c5e",   -- hovered element
  pressed     = "#4c566a",   -- pressed element

  -- Accent & status
  accent      = "#466479",   -- primary accent (borders, active chrome, focus)
  accent_bg   = "#3f5365",   -- tinted accent fill (selected items, active chips)
  urgent_bg   = "#5a4437",   -- urgent workspace fill
  fullscreen_bg = "#37504f", -- inactive fullscreen workspace fill
  danger      = "#924b57",   -- destructive action fill
  warning     = "#ebcb8b",   -- warning text / state
  error       = "#f2a8af",   -- error / critical text
  active      = "#8fbcbb",   -- active status text

  -- Borders & overlays
  border      = "#d8dee940", -- borders and separators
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
