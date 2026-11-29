# ht-bar

A Hyprland shell on [hyprtoolkit-lua](https://github.com/hyprwm/hyprtoolkit-lua), with a bar
and wallpaper per output plus shared panels for audio, media, notifications, and more.

```
./run.sh                       # build once, then run with config.lua
HT_BAR_TRACE=1 ./run.sh        # log every event
HT_BAR_CONFIG=./test-config.lua HT_BAR_TRACE=1 ./run.sh   # event playground
```

## Settings

Open **Apps → Settings** from the launcher, or run `./settings.sh` (you can bind it in Hyprland).
**Bar** opens on **Widget positions**: Start, Middle, and End columns. Add a widget to a
column, more than once if you want it twice. The bar uses that column order. The same
page still has geometry, monitors, and shared widget styling. **Widgets** edits each
copy's options. **Shell**
contains service preferences such as clock format, wallpaper, notifications, audio, and night light.
Pick a section in the sidebar, then scroll through its settings. Edit text directly or open a choice menu in its row. Save and Close stay in view.
Shell lists and pickers also scroll continuously, with search and controls pinned.

**Save & apply** updates the running shell and saves preferences for future launches. **Reset section** reverts the selected group
to its Lua configuration when saved. Settings are stored in
`${XDG_STATE_HOME:-$HOME/.local/state}/ht-shell/settings-*.tsv`, separately for each config path.
Set `HT_SHELL_SETTINGS` to use an explicit file path. The window never rewrites `config.lua`;
custom widgets, event handlers, and arbitrary Lua tables such as per-monitor wallpaper defaults
still belong there. The wallpaper picker and night light panel can change live state; remembered
live settings can override their startup defaults.

## Layout

`layout.start` / `center` / `end` are lists of widgets. The middle section stays centered
unless it would overlap a side. It then shifts into the available gap, or hides if it cannot fit.
`bar.position` is top, bottom, left or right (vertical bars stack along y). One bar per output,
created and removed on hotplug. `bar.outputs` or a widget's `outputs` filters them.

Per widget: `padding`, `width` (fixed length along the bar), `align` (content inside a fixed
width), `style = { bg, hover, active, selected, fg, rounding }`, `tooltip`.

The stock bar uses built-in vector icons, so it needs no icon theme or patched font.
It keeps values like volume, battery, time, and temperature next to their icons.
To show more detail in the bar, enable `show_ssid` (network), `show_name` and
`show_battery` (Bluetooth), or `show_count` (clipboard). Existing `label`,
`dnd_label`, and `icons` text overrides still work; leave the Settings override blank
to use the stock icon.

## Events

| event | when | ev fields |
|---|---|---|
| `hover_enter` / `hover_leave` | pointer enters / leaves the widget | x, y |
| `hover` | pointer motion | x, y |
| `press` / `release` | any button down / up | button, x, y |
| `left_click` `right_click` `middle_click`, then `click` | release inside after a press inside | button, x, y |
| `*_double_click`, then `double_click` | 2nd click within `events.double_click_ms` (single clicks still fire) | button |
| `scroll` | raw axis delta | dx, dy |
| `scroll_up` `scroll_down` `scroll_left` `scroll_right` | every `events.scroll_step` units (wheel notch = 15) | steps |

Every `ev` also has `name`, `widget`, `target`, `item`. A handler is `function(w, ev)` or a
shell command string. Config handlers (`on = {...}`) override the module's; call
`w:default(ev)` to chain to it. Handler errors are logged and the bar keeps running.

**Items**: `w:item{...}` creates a sub-target with its own hover/press/selected state (e.g. one
workspace). Events an item doesn't handle bubble to its widget with `ev.item` set. hyprtoolkit
only delivers to the deepest mouse-receiving element and never bubbles, so this is done in Lua.

Content rule: content inside a widget must not receive mouse input (no Buttons, no
`setTooltip`), or it swallows the widget's events. Use items for clickable parts.

## Widget modules

```lua
-- widgets/foo.lua
return {
  defaults = { interval = 1000 },
  style = { selected = "#990000" },          -- optional style defaults
  setup = function(w)
    local lbl = w:label("...")               -- text content + :set()
    w:every(w.opts.interval, function() lbl:set(os.date()) end, true)
    -- w:subscribe(require("lib.hypr"), function(w, state) end)
    -- w:item{ name, content, on, data, style }, w:box(gap), w:clearItems()
    -- w:after(ms, fn), w:spawn(cmd), w:setTooltip(s), w:relayout()
  end,
  on = { left_click = function(w, ev) end },
}
```

Timers and subscriptions are cancelled when the widget's output goes away.

## Shell internals

| Module | Owns |
|---|---|
| `main.lua` | Toolkit setup and the event loop |
| `lib/config.lua` | Defaults, config loading, and normalization |
| `lib/app.lua` | Shared services and panels, output selection, and surface mounting |
| `lib/widget_spec.lua` | Layout entries and widget module loading |
| `lib/triggers.lua` | File triggers used by `lock.sh`, `emoji.sh`, `launcher.sh`, and `volume.sh` |
| `lib/bar.lua`, `lib/widget.lua`, `lib/target.lua` | Per-output layout, widget lifetime, and pointer handling |

Run `lua tests/run.lua && lua tests/bar_widgets.lua` from the project root with Lua 5.4 or
newer. The tests use a fake backend, so no Wayland session is needed. On Hyprland, run
`./run.sh` and use `hyprctl layers` to check that the bar is present on each configured output.

## Known limits

Native Hyprland events write state to a runtime file. The bar wakes on file changes with the
`filewatch` helper built by `./run.sh`. `hypr.poll_ms` applies only if the watch is unavailable.
Native tooltips default to off because they can crash the toolkit, and pointer events do not
include modifiers. The process exits via `os.exit(0, false)` to avoid a teardown segfault.
