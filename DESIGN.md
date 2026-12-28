# ht-shell Design Language

Practical rules for building bar widgets, panels, modals, desktop widgets, and
settings pages that match the rest of ht-shell. The goal is a calm, dense,
readable shell that works in every palette and at every corner radius.

Source of truth for code:

- `colors.lua` and `palettes/*.lua` for semantic color roles.
- `lib/theme.lua` and `config.lua` for the global corner radius.
- `lib/modal.lua` and `lib/controls.lua` for panels, text, buttons, cards, and
  range bars.
- `lib/bar_icons.lua` for built-in vector icons.

If a rule here conflicts with those files, fix the code or update this document.

## Principles

1. **Quiet surfaces, one accent.** Use `bg` for the shell surface, `bg_deep`
   for recessed groups and cards, and `surface` for raised controls or tiles.
   Reserve `accent` for active state, selection, focus, and primary actions.
2. **Hierarchy comes from spacing and tone, not from extra borders or boxes.**
   One card level inside a panel is enough. Do not stack cards inside cards.
3. **Use semantic color roles only.** Never hardcode hex colors in plugins,
   controls, or config. Every palette, including light palettes and wallpaper
   palettes, must work.
4. **One radius everywhere.** Read the configured radius from the theme. Do not
   invent per-widget radii.
5. **Icons are vector pictograms, never emoji.** Pair icon-only actions with an
   `actionLabel` and a hint. Use text labels for status.
6. **Show real state.** Loading, stale, error, and empty states are explicit.
   Never render fake controls or dead actions without a disabled state and a
   reason.
7. **Dense, but never clipped.** Compact rows are fine. Truncated numbers,
   hidden labels, or text touching a box edge are bugs, not density.

## Tokens

### Color roles

Defined in `palettes/default.lua` and overridden by the active palette.

| Role | Use |
| --- | --- |
| `bg_deep` | Recessed wells, grouped cards, inputs |
| `bg` | Shell background, panels, modals, toasts, menus |
| `surface` | Raised buttons, chips, metric tiles, slider tracks |
| `hover`, `pressed` | Pointer and active states stepped above `surface` |
| `fg` | Primary text and icons |
| `fg_secondary` | Secondary text and values that should stay readable |
| `fg_muted` | Captions, hints, labels, disabled text |
| `accent`, `accent_bg` | Focus, selection, active chrome, primary fill, data bars |
| `on_accent` | Text and icons on `accent` or `danger` fills |
| `danger` | Destructive actions |
| `success`, `warning`, `error`, `info` | Status text and semantic icon colors |
| `border` | Hairline borders, separators, card outlines |
| `scrim` | Modal backdrop |
| `transparent` | Spacing or explicit no-fill |

Rules:

- Use `info` for water and rain data, `warning` for sun and stale warnings,
  `error` for faults, `danger` for destructive buttons.
- Do not make every icon accent colored. Primary content uses `fg` or
  `fg_secondary`; status colors are for data that means something.
- In a card, `bg_deep` with a `border` hairline reads as a group. `surface`
  without a border reads as a raised tile. Do not combine both styles for the
  same level of content.

### Corner radius

`config.rounding` defaults to `8` and is read through `lib/theme.lua`. Cards,
tiles, buttons, inputs, sliders, and panels all use the same radius. Slider
tracks and range bars may use a pill radius (`height / 2`) because they are
filled bars, not surfaces.

### Typography

Text roles come from `lib/modal.lua`:

| Role | Toolkit role | Typical use |
| --- | --- | --- |
| `title` / `heading` | `HT_FONT_H3` | Panel title, location, section headline |
| `body` | `HT_FONT_TEXT` | Primary values, row labels |
| `caption` | `HT_FONT_SMALL` | Section labels, metadata, units, timestamps |

Size guidance:

- Hero metric: `font_pt = 34` with `clampHeight = 40`.
- Standard values and list rows: default body size, 20 to 21 px line height.
- Captions and labels: 10 to 11 pt, 16 to 18 px line height.
- Dense tile values: 11 pt fits three tiles in a 396 px panel; use 12 pt only
  when the content width is guaranteed.
- Fixed columns always set `width`, `height`, `clamp`, and `clampHeight` so
  adjacent rows share a baseline and truncation is deliberate.

### Spacing and sizing

Use an 8 px rhythm for structure and 2 to 6 px inside compact groups.

| Element | Value |
| --- | --- |
| Root section gap | `8` |
| Card padding, default | `10` |
| Card padding, hero | `14` |
| Compact strip padding | `8` |
| Stack gap inside a tile or hero column | `3` |
| Inline icon and label gap | `5` |
| Hourly column gap | `2` to `4` |
| Forecast row height | `24` |
| Button and control height | `36` |
| Popover panel padding | `12` |
| Modal padding | `14` |
| Title header height | `44` |
| Panel header row height | `36` |

Panel widths:

- Compact popover panels: `360` to `396` px. The weather panel uses `396` so
  three metric tiles and six hourly columns fit without clipping.
- Settings and other full windows: follow the width in the plugin spec and let
  the modal chrome handle the rest.

Icon sizes:

- Inline labels and tiny metadata: `13` to `16`.
- Hourly and list icons: `18` to `20`.
- Hero condition icon: `48`.
- Panel header condition icon: `20`.
- Icon-only buttons: `36 x 36` with `icon = "svg:<name>"` and an
  `actionLabel`.

## Component patterns

### Panels

A panel reads top to bottom:

1. **Header.** Location or title on the left with a small semantic icon. The
   primary panel action, such as Refresh, sits on the right as an icon button.
   Do not repeat units toggles or settings in the panel; those belong in
   Settings.
2. **Hero card.** The answer someone opens the panel for, in one `bg_deep`
   card with a `border`. Large value and condition on the left, large icon and
   small metadata on the right. Keep secondary details short and on one line.
3. **Metric tiles.** Two to three `surface` tiles in one row with consistent
   widths. Each tile has an icon and caption label above the value. Do not
   cram a fourth tile into a compact popover; pick the three most useful.
4. **Compact metadata strip.** Optional one-row `surface` card for small facts
   such as sunrise, sunset, or UV. Keep it quiet.
5. **Section label.** A `caption` colored `fg_muted` between content groups.
   Use `v:separator()` between major sections when the gap alone is not enough.
6. **Lists.** Hourly columns and forecast rows use aligned columns with
   centered icons and right-aligned numbers. Avoid putting the list inside
   another bordered card when the panel already sits on `bg`.

States:

- **Loading:** one quiet row with a muted icon and `Loading ...`.
- **Error:** one card with a warning icon, the real error message, and a Retry
  button when refresh is available.
- **Stale data:** keep showing the cached data, mark the timestamp as
  `Cached`, and use `warning` for the stale text.
- **Empty:** short muted sentence. No disabled fake rows.

### Cards

Use `view:card(opts)` for grouped non-interactive content.

```lua
local hero = v:card({
  dir = "row",
  width = CONTENT_WIDTH, -- required when the card sits in a row or fills a measured panel
  height = 130,          -- explicit when combining auto-height rows with modal auto-fit
  padding = 14,
  gap = 12,
  bg = colors.bg_deep,
  border = colors.border,
})
```

Options:

| Option | Default | Notes |
| --- | --- | --- |
| `dir` | `"column"` | Use `"row"` for horizontal groups |
| `gap` | `8` | Inner child gap |
| `padding` | `10` | Margin on all sides of the inner layout |
| `width` | auto | Pass the exact content width in rows and popovers |
| `height` | auto | Pass an exact height when the card contains font-scaled text or must not shrink |
| `bg` | `colors.bg_deep` | Use `colors.surface` for raised tiles |
| `border` | nil | Pass `colors.border` for a hairline outline |
| `border_width` | `1` when bordered | Usually leave unset |
| `rounding` | theme radius | Only override for bar-like shapes |

Rules:

- The card's inner column already carries the padding margin. Size the card
  with its outer width. Never subtract `2 * padding` yourself.
- Do not nest a `bg_deep` bordered card inside another `bg_deep` bordered
  card. If content needs a subgroup, use spacing, a separator, or a `surface`
  tile.
- A card used inside a horizontal row needs an explicit `width`. Percentage
  width inside an auto-width row is not reliable in hyprtoolkit.
- Wide rows with mixed icon, text, and bar children need explicit heights so
  every row shares one baseline.

### Text columns and labels

Use fixed columns for tabular data:

```lua
row:text("Today", {
  color = colors.fg,
  width = 60,
  height = 24,
  clamp = 60,
  clampHeight = 24,
})
row:text("12°", {
  color = colors.fg_muted,
  width = 44,
  height = 24,
  clamp = 44,
  clampHeight = 24,
  align = "right",
})
```

- `align = "center"` for hourly times, icons, and temperatures.
- `align = "right"` for temperature numbers and precipitation percentages in
  forecast rows.
- Left align day names and labels.
- Measure real text widths with the shell font before choosing column widths.
  When in doubt, add at least 10 percent slack for font fallback and hinting.
- A caption label next to an icon must fit inside `content_width - icon_size -
  gap`. Do not let the row clip the label at the inner edge.

### Headers and split rows

`view:split(height, gap)` gives a left content area and a right action area.
Use it for panel headers and title bars. Keep the left icon, title, and gap
accounted for when clamping the title width:

```lua
local header = v:split(36, 8)
header.left:icon(condition, { size = 20, color = accent })
header.left:text(location, {
  role = "title",
  clamp = CONTENT_WIDTH - 20 - 36 - 16,
})
header.right:button("", {
  icon = "svg:refresh",
  actionLabel = "Refresh weather",
  width = 36,
  height = 36,
  enabled = canRefresh,
  onClick = refresh,
})
```

### Range bars

Use `view:rangeBar` for a value that lives inside a known span, such as a
day's low and high within the week's range.

```lua
row:rangeBar({
  width = barW,
  height = 6,
  row_height = 24, -- centers the bar vertically in the row
  min = weekMin,
  max = weekMax,
  low = day.temp_min_c,
  high = day.temp_max_c,
  track = colors.surface,
  color = colors.accent,
})
```

- Compute the bar width from what is left after all fixed columns, with a
  minimum of 60 px.
- Reclaim optional columns, such as precipitation, when no row has a value.
  Do not leave a permanently empty column.
- Use pill rounding (`height / 2`) via the default.

### Icons

Use built-in pictograms from `lib/bar_icons.lua` through `w.shell.icons` in
plugins and `icons` in controls. Weather names include `sun`, `moon`,
`partly_cloudy`, `cloud`, `fog`, `drizzle`, `rain`, `snow`, `storm`, plus
`droplet`, `wind`, `sunrise`, `sunset`, and `gauge`.

- Icon-only button: `icon = "svg:refresh"` plus `actionLabel`.
- Centered icon in a fixed column: pass `box_w` and `box_h` to
  `view:icon`, for example `size = 18, box_w = 20, box_h = 24`.
- Do not put emoji characters in UI labels or buttons.
- Do not put hyprtoolkit buttons or native tooltips inside bar widget content.
  They steal pointer events from the bar widget.

### Lists and scrolling

- Prefer one aligned list over a stack of paragraphs.
- For six or fewer compact rows, render them directly and let the panel grow.
  Use `scroll` only when content can genuinely exceed the available height.
- If a panel can exceed the screen height, cap it with `max_height` and use a
  scroll container; otherwise let the measured content fit.
- Section captions live above the list, not inside every row.

### Buttons and actions

- Primary action: `accent` fill with `on_accent` text.
- Default secondary action: `surface` fill with `border` hairline.
- Ghost action: transparent until hover, muted text.
- Destructive action: `danger` fill with `on_accent` text.
- Disabled actions stay visible, use muted colors, and set `enabled = false`.
  The same action must be reachable elsewhere if disabling is conditional.

## Implementation pitfalls

These are real failures found while building panels on hyprtoolkit:

1. **Do not double count card padding.** `view:card` applies padding as a
   margin on its inner layout. Pass the full outer width as `width`.
2. **Measure before clamping.** Text with a hard clamp must fit inside the
   remaining space after icons, gaps, and padding, or it silently truncates
   with an ellipsis. Keep at least one character of slack over the measured
   width.
3. **Use explicit heights for mixed row content.** Rows that combine icons,
   different font sizes, and shapes need `height` on the row and `box_h` on
   icons so bars and labels share a centerline.
4. **Watch modal auto-fit with custom cards.** A card containing font-scaled
   text may render a few pixels taller than its measured height. Give hero
   cards an explicit `height` when the panel uses modal auto-fit, and verify
   the last list row is not clipped.
5. **Fixed panel heights are not needed for normal panels.** Let `view:fit`
   size popovers to their measured content. Use `max_height` only as the
   overflow guard.
6. **No hardcoded colors.** Require `colors` and use semantic roles. Add a new
   role in `palettes/default.lua` and every bundled palette if one is truly
   missing; do not use a literal hex string.
7. **No `no_ellipsize(true)` on bar text.** It enables wrapping and makes
   labels taller than the bar.
8. **Keep tooltips native-disabled.** Index-based tooltips can trigger a
   hyprtoolkit use-after-free crash.
9. **Verify with the real shell, not only unit tests.** Run the plugin tests,
   start the bar, open the panel on an output, check the log for `error` or
   `warn` lines, and take a screenshot. Check both long values, such as
   `17 km/h SW` or `1016 hPa`, and narrow popover widths.

## Checklist for new UI

- [ ] Uses only semantic color roles, no hex literals.
- [ ] Uses the global corner radius.
- [ ] Has clear hierarchy: header, hero or primary value, secondary tiles or
      metadata, then lists.
- [ ] No nested cards or unnecessary borders.
- [ ] Every fixed column has width, height, clamp, and alignment.
- [ ] Labels, values, and icons fit at the real font size in the target panel
      width.
- [ ] Loading, stale, error, and empty states are handled.
- [ ] Icons are vector pictograms; icon-only buttons have `actionLabel`.
- [ ] All five daily rows or all list items render without clipping.
- [ ] Plugin tests and desktop/panel rendering pass with no errors in the log.
