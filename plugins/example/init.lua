-- Example ht-shell plugin (reference template for plugin authors).
--
-- This folder is ignored by the shell because it sets ignored = true below and
-- is not listed in lib/config.lua default plugins. It will not load or appear
-- in the bar, panels, triggers, or Settings.
--
-- How to build your own plugin from this template:
--   1. Copy this folder to ~/.config/ht-shell/plugins/<your_id>/
--      (or plugins/<your_id>/ next to config.lua or in this repo).
--      Search order: ~/.config/ht-shell/plugins/<id>/init.lua
--                 -> <configDir>/plugins/<id>/init.lua
--                 -> <repo>/plugins/<id>/init.lua
--   2. Change PLUGIN_ID below to match your folder name.
--   3. Remove ignored = true (or set it to false).
--   4. Add "<your_id>" to config.plugins and config.layout in config.lua:
--        plugins = { ..., "<your_id>" },
--        layout  = { ["end"] = { { "<your_id>", prefix = "Demo" }, ... } },
--   5. Restart ht-shell (./run.sh).
--
-- Rules enforced by the host:
--   - Always return a table with api = 1.
--   - Use colors from require("colors"); never hardcode hex color strings.
--   - Never require("hyprtoolkit") or require("lib.*"); use w.*, view.*, and
--     shell.* facades instead. Local files inside your plugin folder can be
--     loaded with require("./filename").

local colors = require("colors")
local state = require("./state")

-- Change this to match your plugin folder name when copying this template.
local PLUGIN_ID = "example"

-- Read a plugin-scoped setting with a safe numeric fallback.
local function getStep(shell)
  local step = shell and shell.config and shell.config(PLUGIN_ID, "step")
  if type(step) ~= "number" or step < 1 then return 1 end
  return math.floor(step)
end

-- Compute the icon, text, and optional accent color for the bar chip.
local function presentation(w, st)
  local icons = w.shell.icons
  local custom = w.opts and w.opts.icons
  local prefix = (w.opts and w.opts.prefix) or "Ex"

  local iconName = st.pinned and "star" or "bookmark"
  local symbol = icons.pick and icons.pick(custom, st.pinned and "pinned" or "default", iconName)
    or icons[iconName]

  local text = string.format("%s %d", prefix, st.count)
  if w.opts and w.opts.show_ticks then
    text = string.format("%s (%ds)", text, st.ticks)
  end

  local iconColor = st.pinned and colors.info or colors.fg_secondary
  return symbol, text, iconColor
end

return {
  -- Required API version. The host rejects any value other than 1.
  api = 1,

  -- Must match the plugin folder name (plugins/example -> "example").
  id = PLUGIN_ID,

  -- Keeps the shell from loading or showing this learning template even if it
  -- is listed in config.plugins or config.layout. Delete this line in your own
  -- plugin copy.
  ignored = true,

  -- Optional single-owner seat claims (do not uncomment unless you intend to
  -- replace the stock owner and point config.slots.<seat> at your plugin id):
  --   provides = { "wallpaper" }  -- or "lock", or "toast"

  -- Optional typed settings schema inspected by Settings -> Plugins and read
  -- via shell.config(id, key).
  --   scope: "plugin" (one value for the plugin) or "instance" (per bar widget)
  --   type:  "boolean" | "text" | "name" | "color" | "time" | "number" | "choice"
  settings = {
    {
      key = "step",
      scope = "plugin",
      type = "number",
      min = 1,
      max = 25,
      default = 1,
      label = "Counter step",
    },
    {
      key = "notify_on_reset",
      scope = "plugin",
      type = "boolean",
      default = true,
      label = "Send a toast when reset",
    },
    {
      key = "prefix",
      scope = "instance",
      type = "text",
      default = "Ex",
      label = "Bar label prefix",
    },
    {
      key = "mode",
      scope = "plugin",
      type = "choice",
      choices = { "compact", "detailed" },
      default = "compact",
      label = "Panel display mode",
    },
  },

  -- Optional one-time startup hook, called once when the shell loads plugins.
  start = function(shell)
    if shell.log then
      shell.log("example plugin started (step=%d)", getStep(shell))
    end
  end,

  -- Named actions. Can be invoked from:
  --   - widget handlers: w:action("toggle") or w:action("other_plugin.action")
  --   - config.lua on overrides: left_click = "action:increment"
  --   - trigger files: $XDG_RUNTIME_DIR/ht-bar-$HYPRLAND_INSTANCE_SIGNATURE.<id>.<action>
  --     (see plugins/example/example.lua for a keybind-ready trigger script)
  actions = {
    toggle = function(shell, output)
      if shell.panel and shell.panel.toggle then
        shell.panel.toggle(PLUGIN_ID, output)
      end
    end,

    increment = function(shell)
      state.bump(getStep(shell))
    end,

    decrement = function(shell)
      state.bump(-getStep(shell))
    end,

    reset = function(shell)
      state.reset()
      local shouldNotify = shell.config and shell.config(PLUGIN_ID, "notify_on_reset")
      if shouldNotify ~= false and shell.notify then
        shell.notify("Example plugin", "Counter reset to 0")
      end
    end,
  },

  -- Bar widget definition. A plugin without a bar presence can omit this table
  -- (see plugins/bar/init.lua for an actions-only plugin).
  widget = {
    -- Instance defaults, overridable in config.lua:
    --   { "example", prefix = "Demo", show_ticks = true }
    defaults = {
      prefix = "Ex",
      show_ticks = false,
      tick_ms = 1000,
      tooltip = "Example plugin (left: panel, right: +step, scroll: +/-)",
    },

    -- Visual overrides using color variable names from colors.lua
    style = {
      fg = "fg",
      selected = "accent_bg",
    },

    -- Runs once per bar/output where this widget is mounted.
    -- Timers (w:every, w:after) and subscriptions (w:subscribe) are cleaned up
    -- automatically when the bar is rebuilt or the output disconnects.
    setup = function(w)
      w.data = {
        activeTitle = nil,
      }
      w.data.lbl = w:iconLabel({
        color = colors.fg_secondary,
        text_color = w.style.fg,
      })

      local function refreshTip(st)
        if not w.tip then return end
        local lines = {
          string.format("Count: %d (%s)", st.count, st.pinned and "pinned" or "unpinned"),
        }
        if st.note and st.note ~= "" then
          lines[#lines + 1] = "Note: " .. st.note
        end
        if w.data.activeTitle and w.data.activeTitle ~= "" then
          lines[#lines + 1] = "Focused: " .. w.data.activeTitle
        end
        w:tip(table.concat(lines, "\n"))
      end

      -- 1. Subscribe to this plugin reactive state store.
      w:subscribe(state, function(_, st)
        w.data.lbl:set(presentation(w, st))
        if w.setSelected then w:setSelected(st.pinned == true) end
        refreshTip(st)
      end)

      -- 2. Subscribe to a built-in host service (shell.hypr, shell.audio,
      --    shell.battery, shell.network, shell.media, shell.idle, etc.).
      if w.shell and w.shell.hypr and w.shell.hypr.subscribe then
        w:subscribe(w.shell.hypr, function(_, hyprState)
          w.data.activeTitle = hyprState and hyprState.title or nil
          refreshTip(state.get())
        end)
      end

      -- 3. Optional repeating timer. Only run when the user enables show_ticks.
      if w.opts and w.opts.show_ticks then
        w:every(w.opts.tick_ms or 1000, function()
          state.tick()
        end)
      end
    end,

    -- Default pointer handlers. Users can override any of these in config.lua
    -- and still chain back here via w:default(ev).
    -- Supported event names:
    --   hover_enter, hover_leave, press, release,
    --   left_click, right_click, middle_click, click,
    --   left_double_click, right_double_click, middle_double_click, double_click,
    --   scroll_up, scroll_down, scroll_left, scroll_right
    on = {
      left_click = function(w)
        w:action("toggle")
      end,
      right_click = function(w)
        w:action("increment")
      end,
      middle_click = function(w)
        w:action("reset")
      end,
      scroll_up = function(w, ev)
        local steps = math.max(1, ev and ev.steps or 1)
        state.bump(getStep(w.shell) * steps)
      end,
      scroll_down = function(w, ev)
        local steps = math.max(1, ev and ev.steps or 1)
        state.bump(-getStep(w.shell) * steps)
      end,
    },

    -- Optional cleanup hook for resources created outside w:every/w:subscribe.
    destroy = function(w)
      w.data = nil
    end,
  },

  -- Popup panel definition. Only one panel can be open across the shell at a
  -- time; clicking the backdrop or pressing Escape closes it automatically.
  panel = {
    title = "Example Plugin",
    width = 400,
    height = 360,
    placement = "center",

    -- Build the panel UI using host controls on view.
    -- Available builders: text, heading, button, check, radio, toggle, choice,
    -- slider, progress, select, spin, input, image, icon, swatch, date, color,
    -- row, column, split, scroll, scrollRows, form, separator, spacer, bind.
    open = function(view, shell)
      local step = getStep(shell)

      -- Keep live-updating readouts inside a child column bound to state so
      -- editing the text input below does not rebuild and unfocus the input.
      local live = view:column(8)
      live:bind(state, function(v, st)
        v:heading(string.format("Count: %d", st.count))
        v:text(st.note ~= "" and st.note or "No note set", { role = "caption" })

        local controls = v:row(8)
        controls:button(string.format("-%d", step), {
          width = 76,
          variant = "secondary",
          onClick = function() state.bump(-step) end,
        })
        controls:button(string.format("+%d", step), {
          width = 76,
          variant = "primary",
          onClick = function() state.bump(step) end,
        })
        controls:button("Reset", {
          width = 88,
          variant = "danger",
          enabled = st.count ~= 0 or st.pinned,
          onClick = function()
            state.reset()
            if shell.notify then
              shell.notify("Example plugin", "Counter reset to 0")
            end
          end,
        })

        v:slider({
          min = 0,
          max = 100,
          step = step,
          value = math.max(0, math.min(100, st.count)),
          formatLabel = function(val)
            return string.format("Quick set: %d / 100", val)
          end,
          onChange = function(val)
            state.setCount(val)
          end,
        })

        v:toggle("Highlight bar chip (pinned)", {
          value = st.pinned,
          onChange = function(on)
            state.setPinned(on)
          end,
        })
      end)

      view:separator()

      -- Static input section outside live:bind so typing stays focused.
      view:text("Note shown in panel & tooltip (press Enter to apply)", { role = "caption" })
      view:input({
        value = state.get().note,
        placeholder = "Write a note...",
        onSubmit = function(txt)
          state.setNote(txt)
        end,
      })

      view:separator()
      view:button("Close", {
        variant = "secondary",
        onClick = function()
          if shell.panel and shell.panel.close then shell.panel.close() end
        end,
      })
    end,
  },
}
