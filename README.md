# ht-shell

A native Wayland desktop shell and status bar for Hyprland (0.57+ Lua), built on [hyprtoolkit-lua](https://github.com/hyprwm/hyprtoolkit-lua).

![ht-shell desktop with bar, wallpaper, and desktop widgets](docs/screenshots/desktop.png)

## Features

- **Per-output bars & wallpapers**: Top, bottom, left, or right bars with output hotplug support, built-in vector icons (no patched fonts needed), and a wallpaper picker with optional automatic rotation.
- **Desktop & lock screen widgets**: Drag-and-resize desktop cards (Clock, Calendar, Weather, Battery, Prayer Times, Network, CPU/RAM sparklines, Media) with per-card palette backgrounds and opacity, plus an interactive lock screen layout editor.
- **Unified panels**: Control Center with editable shortcuts, searchable Settings window, App Launcher, Audio/Volume mixer, Brightness, Bluetooth, Wi-Fi, Calendar, Clipboard history, Emoji picker, Notifications, GitHub notifications, and Power menu.
- **Palettes & theming**: 30+ bundled color palettes in [`palettes/`](palettes/) (Catppuccin, Tokyo Night, Gruvbox, Everforest, Nord, Rosé Pine, Kanagawa, Dracula, One Dark/Light, Solarized, Default, Crimson), custom user palettes, font family/weight picker, and a single global corner radius (`rounding`).
- **Native Wayland & event-driven**: Zero-polling Hyprland state hooks via `hl.on(...)` and `filewatch`, native `zwlr_screencopy_manager_v1` screenshots, built-in `ext-data-control-v1` clipboard daemon, level OSD, and configurable idle actions.
- **Sandboxed plugin system**: Every feature is a plugin folder under `plugins/` with safe panel/desktop view builders and Lua event bubbling. See [`plugins/example/init.lua`](plugins/example/init.lua).

## Screenshots

| Control Center | Settings |
| :---: | :---: |
| ![Control Center](docs/screenshots/control-center.png) | ![Settings](docs/screenshots/settings.png) |

| App Launcher | Wallpaper Picker |
| :---: | :---: |
| ![App Launcher](docs/screenshots/launcher.png) | ![Wallpaper Picker](docs/screenshots/wallpaper-picker.png) |

## Quick Start

### Requirements

- Hyprland 0.57+ with Lua support
- Nix (used by `run.sh` to build `hyprtoolkit-lua` once into `~/.cache/ht-bar/`)
- C compiler, `libwayland-client` headers, and `wayland-scanner` (with Nix fallback)
- Python 3.11+ (for the built-in clipboard history daemon)

### Run

```bash
./run.sh                       # build once into ~/.cache/ht-bar/, then start ht-shell
./run.sh --rebuild             # force rebuild after updating pins or C helpers
HT_BAR_TRACE=1 ./run.sh        # trace pointer, click, and scroll events
HT_BAR_CONFIG=./test-config.lua HT_BAR_TRACE=1 ./run.sh   # event playground
```

### Hide a bar widget’s icon

In **Settings → Widgets**, select a widget and switch off **Show icon**. In Lua,
use a layout entry like `{ "launcher", show_icon = false }`. Icon-only buttons
switch to text and stay clickable. Icons inside opened panels are unchanged.

For custom bar plugins, use `w:iconOrText(icon, label)` for icon-only buttons,
or `w:iconLabel()` / `w:badge(icon, value)` for icon-and-text content.

### Import an SVG icon

In **Settings → Widgets**, open the icon picker and use **File** to enter a path
such as `~/icons/custom.svg`. Imported SVG icons use the widget's **Text color**
even when the file has its own fills or strokes. Transparent areas stay
transparent, and the source file is unchanged. PNGs and app artwork keep their
original colors.

## Keybinds & CLI Control

Trigger any plugin action from Hyprland keybinds or the terminal using `./ht-ctl.lua`:

```bash
./ht-ctl.lua launcher                  # toggle app launcher
./ht-ctl.lua control_center            # toggle Control Center
./ht-ctl.lua settings                  # open unified Settings
./ht-ctl.lua wallpaper                 # open wallpaper picker
./ht-ctl.lua volume set 63             # set output volume directly to 63% (or `volume set 63 mic`)
./ht-ctl.lua brightness set 100        # set brightness directly to 100% (or `brightness set 63 eDP-1`)
./ht-ctl.lua brightness brightness_up  # step brightness (respects active/synced mode + OSD)
./ht-ctl.lua bar edit_desktop          # open desktop widget layout editor
./ht-ctl.lua lock edit_layout          # open lock screen layout editor
```

For headless screenshots (no `grim` or `slurp` needed):

```bash
./plugins/screenshot/screenshot.lua    # interactive overlay
HT_SCREENSHOT_MODE=focused HT_SCREENSHOT_COPY=1 ./plugins/screenshot/screenshot.lua
```

## Clock formats

Settings shows the active format in each clock’s editable field. Edit bar clocks individually under **Bar & Widgets → Widget settings**, the desktop and Control Center clocks under **Bar & Widgets → Other clocks**, and the lock clock under **Power & Lock → Lock screen**. Use `%H:%M:%S` for 24-hour time with seconds or `%-I:%M %p` for 12-hour time without a leading zero. Clear a field and save to use its 12- or 24-hour default again.

## Documentation

Detailed configuration, feature guides, and plugin authoring docs live in the **[ht-shell Wiki](https://github.com/Hy4ri/ht-shell/wiki)**:

| Topic | Wiki Page |
| --- | --- |
| Bar layout, widget options, workspace chips, fonts, rounding, panel placement | [Configuration & Layout](https://github.com/Hy4ri/ht-shell/wiki/Configuration-and-Layout) |
| Settings window, state storage, 30+ color palettes, custom palettes, wallpaper rotation | [Settings, Palettes & Wallpaper](https://github.com/Hy4ri/ht-shell/wiki/Settings-and-Palettes) |
| Desktop card editor, stock cards, per-card backgrounds/opacity, lock screen layout | [Desktop & Lock Screen Widgets](https://github.com/Hy4ri/ht-shell/wiki/Desktop-and-Lock-Screen-Widgets) |
| Control Center shortcuts, Calendar, Power Profiles, GitHub notifications, Clipboard, Screenshots | [Built-in Plugins & Panels](https://github.com/Hy4ri/ht-shell/wiki/Built-in-Plugins-and-Panels) |
| Level OSD, notification routing, display brightness targets, idle action schedules | [System Feedback & Idle](https://github.com/Hy4ri/ht-shell/wiki/System-Feedback-and-Idle) |
| Plugin API, sandbox rules, panel/desktop controls, Lua event bubbling, trigger files | [Plugin Development](https://github.com/Hy4ri/ht-shell/wiki/Plugin-Development) |
| Module map, test commands, live verification, and known toolkit limits | [Architecture & Known Limits](https://github.com/Hy4ri/ht-shell/wiki/Architecture-and-Known-Limits) |

## Wallpaper colors

In **Settings → Appearance → Colors**, select **Wallpaper** and save. ht-shell
samples the wallpaper on the first output with an image (sorted by connector
name), then updates its dark palette when that image changes. Pick Tonal, Vibrant,
Neutral, Muted, or M3 under the dropdown. M3 is Material 3 Tonal Spot and
requires Node.js plus one setup command from the repo root:
`npm ci --prefix lib/material`. The other variants do not need Node.js.
The sample runs
off the UI loop and uses ImageMagick 7 (`magick` on PATH). If sampling fails,
the shell keeps the last good wallpaper palette, or Default if none has loaded.
Grayscale images use Default. The selection is saved; the colors are regenerated
on startup. No separate wallpaper palette app is needed.

## Testing

Unit tests run against a fake backend with no Wayland session required (Lua 5.4+ via the cached `hyprtoolkit-lua` binary):

```bash
LUA_CPATH="$HOME/.cache/ht-bar/?.so;${LUA_CPATH:-}"
for f in tests/*.lua; do ~/.cache/ht-bar/result/bin/hyprtoolkit-lua "$f"; done
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest tests/clipboardd.py
```
