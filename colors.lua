-- Color contract for ht-shell.
-- Hex lives only in the ramp below. Element roles point at those values.
-- A control fill must not equal the surface it sits on. Text roles are for
-- text; accent and accent_bright are chrome, not body copy.
-- Do not hardcode hex or ht.color(...) in configs, libs, or plugins.

local transparent     = "#00000000"
local black           = "#000000"

-- Fills, darkest to lightest. Steps are large enough to read as different objects.
local bg_deep         = "#080808"   -- recessed well (inputs)
local bg              = "#101010"   -- bar, page
local bg_overlay      = "#222222"   -- cards: modal, toast, menu
local card_hover      = "#2c2c2c"   -- card hover, still under a button
local tile_hover      = "#363636"   -- row hover, still under a button
local surface         = "#404040"   -- button, chip
local surface_hover   = "#4e4e4e"
local surface_active  = "#5c5c5c"
local tile            = bg_overlay  -- row rest is the card, not its own gray

local backdrop        = "#00000088"
local lock_scrim      = "#00000055"

-- Text. Each step is a different job, not a near-duplicate.
local fg_strong       = "#ffffff"   -- emphasis
local fg              = "#ececec"   -- primary
local fg_soft         = "#c8c8c8"   -- secondary / meta
local fg_muted        = "#a3a3a3"   -- off, loading, hints

local status_warning  = "#f2b56a"
local status_active   = "#ffb4ac"
local status_danger   = "#ff9d96"   -- error text. Passes on bar, card, button.

-- Chrome. accent fails as text and as a 1px border on these fills.
local accent          = "#990000"
local accent_bright   = "#e23c3c"
local accent_alpha    = "#99000080"
local danger          = "#8e1c1c"
local danger_hover    = "#b52626"

local bar_selected    = "#4a2226"   -- selected chip, red, not the button gray

local border          = "#ffffff24"
local border_subtle   = "#ffffff14"
local border_hover    = "#ffffff44"
local hover           = "#ffffff18"
local hover_strong    = "#ffffff28"
local active          = "#ffffff29"

local colors = {
  transparent    = transparent,
  black          = black,
  bg             = bg,
  bg_deep        = bg_deep,
  bg_overlay     = bg_overlay,
  card_hover     = card_hover,
  backdrop       = backdrop,
  lock_scrim     = lock_scrim,

  surface        = surface,
  surface_hover  = surface_hover,
  surface_active = surface_active,
  tile           = tile,
  tile_hover     = tile_hover,

  fg             = fg,
  fg_strong      = fg_strong,
  fg_soft        = fg_soft,
  fg_muted       = fg_muted,

  accent         = accent,
  accent_bright  = accent_bright,
  accent_alpha   = accent_alpha,
  danger         = danger,
  danger_hover   = danger_hover,

  bar_selected   = bar_selected,
  status_active  = status_active,
  status_warning = status_warning,
  status_danger  = status_danger,

  border         = border,
  border_subtle  = border_subtle,
  border_hover   = border_hover,
  hover          = hover,
  hover_strong   = hover_strong,
  active         = active,
}

-- What each element is allowed to paint. Prefer these over the ramp.
colors.text = {
  emphasis  = fg_strong,
  primary   = fg,
  secondary = fg_soft,
  muted     = fg_muted,
  warning   = status_warning,
  active    = status_active,
  danger    = status_danger,
}

colors.bar = {
  bg       = bg,
  fg       = fg,
  border   = accent_bright,
  hover    = hover,
  pressed  = accent_alpha,
  selected = bar_selected,
}

colors.chip = {
  bg   = surface,
  fg   = fg_strong,
  icon = fg_soft,
}

colors.button = {
  bg        = surface,
  hover     = surface_hover,
  pressed   = surface_active,
  fg        = fg,
  border    = border_subtle,
  danger    = danger_hover,
  danger_fg = fg_strong,
}

colors.card = {
  bg               = bg_overlay,
  hover            = card_hover,
  border           = border,
  border_hover     = border_hover,
  border_subtle    = border_subtle,
  border_critical  = accent_bright,
  backdrop         = backdrop,
  title            = fg_strong,
  body             = fg_soft,
  fg               = fg,
  muted            = fg_muted,
  critical         = status_danger,
}

colors.row = {
  bg        = transparent,
  hover     = tile_hover,
  pressed   = surface_active,
  fg        = fg,
  muted     = fg_muted,
  separator = border_subtle,
}

colors.input = {
  bg           = bg_deep,
  border       = border,
  border_error = accent_bright,
  fg           = fg,
  placeholder  = fg_muted,
}

colors.lock = {
  fallback = bg,
  scrim    = lock_scrim,
  clock    = fg_strong,
  date     = fg_soft,
  status   = fg_muted,
  error    = status_danger,
}

colors.wallpaper = {
  letterbox = black,
  fallback  = bg,
}

return colors
