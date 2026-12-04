# ht-bar

A Hyprland shell on [hyprtoolkit-lua](https://github.com/hyprwm/hyprtoolkit-lua), with a bar
and wallpaper per output plus shared panels for audio, media, notifications, and more.

```
./run.sh                       # build once, then run with config.lua
HT_BAR_TRACE=1 ./run.sh        # log every event
HT_BAR_CONFIG=./test-config.lua HT_BAR_TRACE=1 ./run.sh   # event playground
```

## GitHub notifications

Place **GitHub notifications** under **Settings → Bar & Widgets → Widget positions**, or add
`"github"` to a section of `layout` in `config.lua`. If you maintain an explicit
`plugins` list, include `"github"` there too. Install the GitHub CLI and sign in with
`gh auth login --hostname github.com`. The widget uses the CLI's active credentials
and hides when there are no unread notifications.

Left-click the badge to open the inbox under the bar. Use the check icon to
mark one thread as read, or **Mark all read** to clear the unread inbox. Threads
stay visible until GitHub confirms the change. Reading the last unread thread
closes the panel. Right-click the badge to refresh (at most once a minute). The widget
checks every two minutes while placed on the bar, even when the badge is hidden,
or retries after five minutes if a request fails. `!` means the count is
unavailable, not zero. Hover over `99+` to see the full count.

## System feedback

- Speaker volume/mute and display brightness changes show a short-lived level indicator,
  not a notification. Set `osd = { enabled = false }` to turn it off, `osd.timeout_ms`
  to change how long it stays visible, or `osd.position` (and `notifications.toast_position`
  for pop-ups) to place them on any of the 9 screen positions (`top-left`, `top-center`,
  `top-right`, `center-left`, `center`, `center-right`, `bottom-left`, `bottom-center`,
  `bottom-right`; also editable under **Settings → Notifications & Panels**).
- Pick a **Monitor** under **Notifications** and **Level OSD** in Settings. Each can use
  the active monitor (default), all monitors, or one named monitor. In Lua, set
  `notifications.toast_output` or `osd.output` to `"active"`, `"all"`, or a connector
  such as `"DP-1"`. A named monitor that is disconnected shows nothing; notifications
  still go to history. The OSD setting changes where brightness feedback appears, not
  which display's brightness is adjusted.
- Network connection, Wi-Fi radio, and Bluetooth power changes use regular
  notifications, including history and Do Not Disturb. Set
  `notifications = { system_alerts = false }` to turn these alerts off.

## Display brightness

Choose **Settings → Display & Audio → Brightness → Apply to**. **Active monitor** adjusts
only the display where you use the bar or panel, or the focused display when
calling a brightness action without a panel. **Synced** sets the
same percentage on all controllable displays on the next adjustment. Changing
modes alone does not change any levels. The per-display controls in Control
Center still work independently.

For Hyprland keybinds, use `./ht-ctl.lua brightness brightness_up` and
`./ht-ctl.lua brightness brightness_down`. Commands that call `brightnessctl`
directly bypass this setting. The equivalent Lua option is
`brightness = { target = "active" }` or `brightness = { target = "synced" }`.

## Idle actions

In **Settings → Power & Lock → Idle actions**, edit up to **10** triggers. Each row has
its own delay in seconds, action, and On/Off switch. Choices are **Lock**, **Dim**,
**Sleep**, **Shut down**, or **Run shell command**. The starter schedule locks at
**5 minutes**, dims to **20%** at **10 minutes**, and sleeps at **30 minutes**.
Automation is off until you enable it. To lock and dim without sleeping, turn off
or remove the Sleep row. Enabling a Shut down trigger requires confirmation when saving.

The equivalent Lua configuration:

```lua
idle = {
  enabled = true,
  dim_percent = 20,
  triggers = {
    { after = 300, action = "lock" },
    { after = 600, action = "dim" },
    { after = 1800, action = "sleep", enabled = false },
    { after = 1200, action = "command", command = "notify-send 'Still idle'" },
  },
},
```

`after` is 1–86400 whole seconds. Triggers run once per uninterrupted idle period,
in time order, with list order breaking ties. Input resets the timers and restores
temporary brightness on supported displays without unlocking the session. Keep
Awake and compositor idle inhibitors block all triggers. Sleep only runs when
Hyprland has already confirmed the session is locked, so put Lock earlier. Logind
handles power permissions and inhibitors. The policy sends at most one power
request (Sleep or Shut down) in an idle period and stops that batch once it does.
Put commands before a power action scheduled for the same second. Commands run
as your user.
Disable any overlapping hypridle rules before enabling this policy.

## Settings

Run `./plugins/settings/settings.lua`, or bind it in Hyprland. The Settings window groups related pages in one sidebar. Use **Search settings** to
jump straight to a setting. In **Bar & Widgets → Widget positions**, select a widget and
choose **Edit widget** to edit that instance. Edit a field, then Save. A wrong value is not
written, and the window names that field. Plugin capabilities, actions, and declared settings
are available under **Advanced → Plugin inspector**. Closing the panel keeps the running shell up. Preferences still live in
`${XDG_STATE_HOME:-$HOME/.local/state}/ht-shell/settings-*.tsv`, separately for each config path.
Set `HT_SHELL_SETTINGS` to use an explicit file path. The window never rewrites `config.lua`.
Layout, event handlers, and per-monitor wallpaper defaults belong there.

In **Settings → Notifications & Panels → Panel placement**, choose **Next to bar widget** or
**Screen center** for each enabled panel. Bar panels open under the widget that
was clicked (inward on bottom or side bars), not under the pointer. The launcher,
power menu, Settings, and other pickers default to screen center. Keyboard
shortcuts and other opens without a bar click stay centered. To set Lua defaults,
use e.g. `panels = { volume = "center", weather = "bar" }`. The old global
`panel.position` option no longer applies.

In **Settings → Appearance → Colors**, pick a palette and **Save** to apply it immediately:
**Default** uses charcoal and muted blue; **Crimson** is the previous built-in look.
The bundled presets in [`palettes/`](palettes/) include Catppuccin (Latte, Frappé,
Macchiato, Mocha), Tokyo Night (Day, Moon, Night, Storm), Gruvbox and Everforest
(both light and dark in Hard, Medium, and Soft), Nord, Rosé Pine (main, Dawn,
Moon), Kanagawa (Dragon, Lotus, Wave), Dracula (classic and Alucard), One Dark
and One Light, and Solarized Dark and Light.

**Wallpaper** is listed but not available yet. Only **Custom** can be edited here.
Its first Save copies the active palette, plus any edits you made. Switching
away keeps your edits in `<settings-file>.palettes/custom.lua` for that profile.

To add a preset, copy [`palettes/crimson.lua`](palettes/crimson.lua) to
`${XDG_CONFIG_HOME:-$HOME/.config}/ht-shell/palettes/my-palette.lua`.
Use a lowercase filename with letters, digits, hyphens or underscores; the name
inside the file is the label, and the filename is the saved ID. Supply every
role with a quoted `#RRGGBB` or `#RRGGBBAA` value. These are data files, not
executable scripts. Bundled preset IDs take priority over duplicates. Reopen
Settings to see added or removed files. If a selected preset is gone or invalid,
ht-shell uses Default and shows a warning. Existing settings profiles keep
their previous look on upgrade; legacy color edits become Custom.

Explicit bar, widget, and wallpaper color overrides still take precedence.
Plugins should read semantic colors when building their UI, not cache individual
hex values when the plugin loads.

In **Settings → Appearance → Wallpaper**, set **Random rotation (seconds, 0 = off)**
and save. The equivalent Lua option is `wallpaper.rotation_seconds` (0–86400).
Each tick picks a different image from **Image folder** when possible, using
the same image on all wallpaper-enabled monitors and keeping their fit modes.
Manual picks last until the next tick and are still remembered if enabled.
Turning rotation off keeps the current image until you pick another or restart.
New or removed files are picked up on the next folder refresh (at most one scan
per minute while rotating).

## Control Center shortcuts

Open **Control Center → Main → Edit shortcuts**. Choose another action to
replace a shortcut, use **Remove** to clear a row, or choose **Add shortcut**
when there is room. You can keep anywhere from zero to six shortcuts.
**Save** applies the list immediately and keeps it across restarts; **Cancel**
discards the draft. **Power Profile** shows the active mode and cycles through
the available profiles on click. **Media Controls** and **Clipboard History**
open their panels.
The sidebar and sliders aren't affected.

## Clipboard history

`./run.sh` starts ht-shell's own clipboard daemon on-demand. It watches the regular
Wayland selection through `ext-data-control-v1`, holds restored selections across bar
restarts, and exits with the compositor. It does not need `wl-paste`, `wl-copy`, or
`cliphist` for history. Other features may still use `wl-copy`.

The daemon requires Python 3.11+ and a compositor exposing `ext-data-control-v1`
(such as Hyprland). `run.sh` builds its shim with a C compiler, libwayland-client
headers, and `wayland-scanner` (with a Nix fallback). ImageMagick is optional for
thumbnail generation. History stays in `${XDG_STATE_HOME:-$HOME/.local/state}/ht-shell/clipboard`;
existing ht-shell entries are kept. Separate Wayland test sessions should use a separate
`XDG_STATE_HOME` so they do not share a daemon or history.

The panel scrolls through all retained clips. Settings control the number of entries and
per-item size. Text, PNG, WebP, JPEG, GIF, and BMP are supported. Primary selection and
copies explicitly flagged with a password-manager hint are not stored. Unflagged copies
are stored locally on disk, so do not assume arbitrary secret copies are hidden.

## Layout

`layout.start` / `center` / `end` are lists of enabled plugin ids. Each id appears once.
A duplicate is logged and skipped. The middle section stays centered
unless it would overlap a side. It then shifts into the available gap, or hides if it cannot fit.
`bar.position` is top, bottom, left or right (vertical bars stack along y). One bar per output,
created and removed on hotplug. `bar.outputs` or an entry's `outputs` filters them.
An inline `{ setup = fn }` entry is ignored. A one-off UI is a plugin folder.

Per widget: `padding`, `width` (fixed length along the bar), `align` (content inside a fixed
width), `style = { bg, hover, active, selected, fg }`, `tooltip`.

For widgets with an icon next to a text label, turn off **Show icon** under
**Settings → Bar & Widgets → Widget settings**, or set `{ "clock", show_icon = false }` in `config.lua`.
The label and its actions stay available while there is text to show. States
that only show an icon may become blank. The setting does not affect icon-only
buttons, system tray icons, or media playback controls.

Click the clock to open the calendar without changing the bar time format. Switch
between Month, 3 Months, and Year in the footer, or use Week to set the first day
of the week. Click Today to jump back or click an overview month to open it.

To show the focused app's icon next to its title, enable **Show app icon** in
**Settings → Bar & Widgets → Widget settings → Window title**, or use `{ "title", show_app_icon = true }`
in your layout. If no app icon is found, the widget keeps its configured icon
(or the default window icon). The option is off by default and has no effect
when **Show icon** is off.

Set `rounding` once at the top of `config.lua` (or use the Corner radius field in Settings).
It is the single corner radius for the bar, widget targets, panels, toasts, menus and inputs.
Full-bleed surfaces (wallpaper, lock-screen backgrounds) stay square.

Set `font.family = "Fira Code"` in `config.lua`, or **Font family** in Settings, to change
the font used by the bar and panels. Settings lists the installed font families: click
**Browse**, type in **Search fonts** to filter the list, then pick one. Any Pango font
description works (for example, `"DejaVu Sans Mono"`); leave it blank for the toolkit
default, Sans Serif. Under **Shell → General**, **Font weight** can follow the font
description or override it from Thin to Black. In Lua, use `font = { weight = 600 }`
for Semibold, or omit `weight` to keep the description's weight. Supported values are
100 through 900 in steps of 100; Pango picks the closest available face.
The bar updates on Save. Reopen any already-open panel to pick up the new font.
The stock bar uses built-in vector icons, so it needs no icon theme or patched font.
It keeps values like volume, battery, time, and temperature next to their icons.
To show more detail in the bar, enable `show_ssid` (network), `show_name` and
`show_battery` (Bluetooth), or `show_count` (clipboard). Existing `label`,
`dnd_label`, and `icons` text overrides still work; leave the Settings override blank
to use the stock icon.

The Power Profiles widget sits next to Battery in the stock bar. Click it to see
and switch between the profiles supported by your system. Changes from other
apps update the bar automatically. It uses the Power Profiles D-Bus service
(provided by power-profiles-daemon or a compatible service). For the active
profile's name next to the icon, use `{ "power_profiles", show_label = true }` in
your bar layout.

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
native `setTooltip`), or it swallows the widget's events. Use items for clickable parts.
Plugins call `w:tip(text)` so the host draws the tooltip.

### Workspace chips

Workspace chips update as windows open, close, go fullscreen, or request attention.
Urgent chips are amber, the active workspace uses the accent, and inactive chips
are blue for fullscreen, gray for occupied, or clear for empty. Urgency takes
priority over selection and fullscreen.

In **Settings → Bar & Widgets → Widget settings → Workspaces**, set **Active extra padding per side** to `6` for a chip
that's 12 px longer along the bar. The default, `0`, keeps the same padding for
all chips. Or replace the `"workspaces"` layout entry in `config.lua`:

```lua
{ "workspaces", active_extra_padding = 6 },
```

## Plugins

A feature is a folder. The id is the folder name. Search order is
`~/.config/ht-shell/plugins/<id>/init.lua`, then `plugins/` beside the config file, then
in-tree `plugins/<id>/init.lua`. The first match wins. A folder does nothing until
`config.plugins` lists it, and any plugin returning `ignored = true` is skipped by the
host even if listed. The default list is the stock ids. Removing a bar button does
not unload the plugin.

See [`plugins/example/`](plugins/example/init.lua) for a full, commented reference plugin
covering settings, local `require("./...")` modules, startup hooks, actions, bar widgets,
panels, and trigger scripts. It sets `ignored = true` so the shell ignores it out of the box.

`config.slots` names one wallpaper plugin, one lock plugin, and one toast plugin. Anyone
else calls `shell.wallpaper.set`, `shell.lock`, and `shell.notify`. A second claim is
rejected. One panel is open at a time. Backdrop click and Escape close it.

```lua
-- plugins/foo/init.lua
return {
  api = 1,
  settings = {
    { key = "step", scope = "plugin", type = "number", min = 1, max = 100, default = 5, label = "Step" },
  },
  actions = {
    toggle = function(shell, output) shell.panel.toggle("foo", output) end,
  },
  widget = {
    defaults = { tooltip = "Foo" },
    setup = function(w)
      local lbl = w:label("...")
      w:subscribe(w.shell.hypr, function(_, st) lbl:set(st.title) end)
    end,
    on = { left_click = function(w) w:action("toggle") end },
  },
  panel = {
    title = "Foo",
    width = 420,
    height = 360,
    placement = "bar", -- or "center" (default)
    open = function(view, shell)
      view:text("Foo")
      view:button("Close", { onClick = function() shell.panel.close() end })
    end,
  },
}
```

Plugins may `require("colors")`. They may not `require("hyprtoolkit")` or `require("lib.*")`.
Services are `w.shell.audio`, `w.shell.hypr`, and the rest of the host facades. Icons are
`w.shell.icons`. A panel `view` has `text`, `heading`, `button`, `check`, `radio`, `toggle`,
`choice`, `slider`, `progress`, `select`, `spin`, `input`, `image`, `icon`, `row`, `column`,
`split`, `scroll`, `separator`, `spacer`, and `bind`. `row`, `column`, `scroll`, and `split`
(`.left` / `.right`) return another view. Nothing returned is a hyprtoolkit element.
`view:input({ placeholder, autofocus = true, onChange })` focuses the first marked input
when a panel opens. Keep a search input outside its results view so refreshing results
does not replace the input or reset its caret.
`slider` is a real slider. A drag does not let `bind` rebuild the panel out from under it.
`view:button(label, { icon_desc = desc, icon_path = path, icon = "svg:apps" })` can use artwork
resolved by `shell.launcher.resolveIcon(app)` with a standard icon as fallback.
For a panel icon button, use an empty label, a stock SVG, an `actionLabel`, and a
`hint` returned by `view:text()`. The hint shows on hover or Tab focus. Set an
`actionId` when the action's name changes with state so focus survives a repaint.
`view:date({ mode = "date"|"time"|"both", value, onChange })` paints a calendar, a clock, or both.
`view:color({ value, onChange })` paints a swatch you click, a chip row, a hex field, and an `R, G, B` field.
Use `w:tip(text)` for the host tooltip. Do not call `WindowBuilder`, `setReceivesMouse`,
`setTooltip`, or `noEllipsize`.

Existing trigger files stay aliases: `.lock`, `.emoji`, `.launcher`, `.audio`,
`.brightness`, `.settings`, `.power`. A new plugin is `ht-bar-$SIG.<id>.<action>`.
A click and a bind call the same action. `w:default(ev)` still chains to the plugin handler
when config `on` overrides it.

Timers and subscriptions are cancelled when the widget's output goes away.

## Lock screen layout

Open **Settings → Power & Lock → Lock screen → Edit lock screen** while unlocked,
or run `./ht-ctl.lua lock edit_layout` on the monitor you want to edit. Add or
remove Clock, Date, Battery, Weather, and Next prayer from the preview. Drag a
widget to move it and drag its highlighted corner to resize it. Tab selects a
widget, arrows move it, and Shift + arrows resize it.

The password field can move but cannot be removed or resized in the editor.
Its size still comes from the lock screen settings. **Save** applies to the
next lock on this monitor. **Cancel** or Escape discards edits. **Reset to
defaults** restores the centered layout from your lock settings when saved.
The editor never accepts a password and its layout is separate from desktop
widgets and `config.lua`.

## Desktop widgets

Open **Control Center → Edit desktop** on the monitor you want to change, or run
`./ht-ctl.lua bar edit_desktop` to edit the focused monitor. In the preview, drag a
card to move it and drag the highlighted bottom-right corner to resize it. Select a
card to remove it, or pick an available widget from the add list. **Save**
applies the changes immediately; **Cancel** or Escape leaves the layout unchanged.
Select a **CPU** or **RAM** card to turn its **Graph** on or off. Each graph shows
up to 60 seconds of recent samples; the setting is saved per card and monitor.

Select any card and open **Background…** to pick a palette color and adjust its
opacity. At **0%**, only the background disappears; text, icons, and controls
stay visible. **Default** restores the card’s configured appearance without
moving it. Background settings are saved per card and monitor.

| Card | Config ID |
| --- | --- |
| Clock | `clock` |
| Calendar | `clock.calendar` |
| Weather | `weather` |
| Battery | `battery` |
| Prayer Times | `prayers` |
| Network | `network` |
| CPU | `control_center` |
| RAM | `control_center.ram` |
| Media | `media` |

The former **CPU and RAM** card keeps its saved position and now shows CPU only.
Add **RAM** separately. To default to graph mode in Lua, use
`{ "control_center", options = { graph = true } }` (or the RAM ID).

Each monitor saves its layout independently, including an empty layout. **Reset to
config** restores the Lua defaults for that monitor when you save. Cards are off
by default on untouched monitors. To set the initial layout in Lua, add:

```lua
desktop = {
  widgets = {
    "clock",
    "control_center", -- CPU usage
    "media",         -- track info and MPRIS transport
  },
},
```

This puts all three cards in a bottom-right stack on every output. Use
`{ "clock", position = "top-left", outputs = { "eDP-1" }, options = { format = "%H:%M" } }`
to move and customize an individual card. Positions are `top-left`, `top-right`, `bottom-left`,

and `bottom-right`. Set `background = "bg"`, `"surface"`, or `"accent_bg"` and
`opacity = 60` (a whole percent from 0 to 100) on a card entry to set its Lua
defaults. The list runs from the chosen screen edge inward. List each card from an enabled
plugin at most once; it can also stay in the bar and keep its panel. Cards appear above the
wallpaper, behind app windows, and do not reserve workspace space. Restart the shell
after editing the list.

A plugin adds a card with an optional `desktop` field next to `widget` and `panel`:

```lua
desktop = {
  height = 100, -- optional; default outer size is 248 × 120 logical pixels
  setup = function(view, shell, opts)
    local label = view:text("")
    view:every(1000, function()
      label:set(shell.text.formatClock(os.date("%H:%M"), opts.format_24h))
    end, true) -- run once immediately
  end,
},
```

For additional cards, add a `desktops` map of variant names to card specs.
For example, `desktops.calendar` on the clock plugin is registered as `clock.calendar`.
A card can declare one editor setting with `toggle = { key = "graph", title = "Graph", default = false }`;
the host passes the chosen value as `opts.graph`.
Stock cards use unframed text. For a custom card, set `unframed = true` to drop
the frame, and `icon = "clock"` (or another stock icon name) to show an icon in
the editor only.

The host owns the layer, frame, theme, and padding. Size your content to the fixed
card dimensions. `width` and `height` can each be set from 48 to 2048. Set
`title` to name the card in the editor and `min_width` / `min_height` to support shrinking.
Without minima, an existing card may grow but not shrink below its default. A
fourth `setup(view, shell, opts, bounds)` argument supplies `width`, `height`, and
`content_width` in logical pixels. The same view builders work here as in panels. Cards don't take keyboard focus; use text, graphics,
or pointer controls rather than focused inputs. `opts` comes from the config entry's
`options` table, and `format_24h` defaults to the shell preference. The stock clock
also accepts `format` and `date_format` as Lua `os.date` formats.

Use `view:subscribe(service, fn)` to update existing controls in place, or
`view:bind(service, render)` to rebuild a view on updates. Timers and subscriptions
are released on card teardown. `shell.system` exposes shared CPU and RAM readings:
`cpu_percent`, `memory_percent`, `memory_used_kib`, and `memory_total_kib`.
A missing reading means no valid sample yet. RAM usage is total minus available memory.
`cpu_history` and `memory_history` contain up to 60 one-second samples as percentages,
oldest to newest, with `false` for gaps. Render them with
`view:sparkline({ width = bounds.content_width, height = 36 }):set(samples)`.

## Shell internals

| Module | Owns |
|---|---|
| `main.lua` | Toolkit setup and the event loop |
| `lib/config.lua` | Defaults, including `plugins` and `slots` |
| `lib/app.lua` | Host services, lock, toasts, tray menus, and output mounting |
| `lib/plugin.lua` | Enabled-folder loading and the narrowed `require` |
| `lib/shell.lua` | Service facades plugins are allowed to call |
| `lib/desktop.lua` | Per-output desktop cards and their lifecycle |
| `lib/panel.lua`, `lib/controls.lua` | One panel, and the controls a plugin fills it with |
| `lib/widget_spec.lua` | Layout entries and plugin widget loading |
| `lib/triggers.lua` | Alias files and `<id>.<action>` files |
| `lib/bar.lua`, `lib/widget.lua`, `lib/target.lua` | Per-output layout, widget lifetime, and pointer handling |
| `plugins/<id>/init.lua` | Stock and third-party feature UI |

Run `lua tests/run.lua && lua tests/bar_widgets.lua && lua tests/plugins.lua && lua tests/wallpaper.lua` from the
project root with Lua 5.4 or newer. The tests use a fake backend, so no Wayland session is
needed. On Hyprland, run `./run.sh` and use `hyprctl layers` to check that the bar is
present on each configured output.

## Known limits

Native Hyprland events write state to a runtime file. The bar wakes on file changes with the
`filewatch` helper built by `./run.sh`. `hypr.poll_ms` applies only if the watch is unavailable.
Native tooltips default to off because they can crash the toolkit, and pointer events do not
include modifiers. The process exits via `os.exit(0, false)` to avoid a teardown segfault.
