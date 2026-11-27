# ht-bar

A small status bar framework on [hyprtoolkit-lua](https://github.com/hyprwm/hyprtoolkit-lua).
The point is the frame (placement, per-output bars, pointer events), not the widgets. The
bundled widgets are tiny examples.

```
./run.sh                       # build once, then run with config.lua
HT_BAR_TRACE=1 ./run.sh        # log every event
HT_BAR_CONFIG=./test-config.lua HT_BAR_TRACE=1 ./run.sh   # event playground
```

## Layout

`layout.start` / `center` / `end` are lists of widgets. Center is truly centered (absolute),
independent of the side widths. `bar.position` is top, bottom, left or right (vertical bars stack
along y). One bar per output, created and removed on hotplug. `bar.outputs` or a widget's
`outputs` filters them.

Per widget: `padding`, `width` (fixed length along the bar), `align` (content inside a fixed
width), `style = { bg, hover, active, selected, fg, rounding }`, `tooltip`.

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

## Known limits

Native Hyprland events write snapshots to a runtime file. The bar wakes on file changes
with the `filewatch` helper built by `./run.sh`. `hypr.poll_ms` applies only if the watch
is unavailable. Run `lua tests/hypr_state.lua` with Lua 5.3+ to check the watcher and fallback.

See [UPSTREAM.md](UPSTREAM.md) for toolkit limits. Native tooltips are off (they can crash),
pointer events have no modifiers or side buttons, and the process exits via `os.exit(0, false)`
to avoid a teardown segfault.
