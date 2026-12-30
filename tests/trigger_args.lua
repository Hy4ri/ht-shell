-- Tests for argument-bearing CLI triggers, action: inline args, and volume/brightness instant set.
local TriggerCli = require("lib.trigger_cli")
local Triggers = require("lib.triggers")
local Plugin = require("lib.plugin")
local Target = require("lib.target")
local Config = require("lib.config")
local util = require("lib.util")

local function eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "assert", tostring(expected), tostring(actual)), 2)
  end
end

local function tmpdir()
  local path = os.tmpname()
  os.remove(path)
  assert(os.execute("mkdir -p " .. util.shellQuote(path)) == 0 or os.execute("mkdir -p " .. util.shellQuote(path)) == true)
  return path
end

-- 1. TriggerCli.parseCli handles space-separated, dotted, legacy, and multi-arg forms.
do
  local t, a, args = TriggerCli.parseCli({ "volume", "set", "63" })
  eq(t, "volume", "space target")
  eq(a, "set", "space action")
  eq(#args, 1, "space arg count")
  eq(args[1], "63", "space arg 1")

  t, a, args = TriggerCli.parseCli({ "volume.set", "100", "mic" })
  eq(t, "volume.set", "dotted target")
  eq(a, nil, "dotted action stays nil")
  eq(#args, 2, "dotted arg count")
  eq(args[1], "100", "dotted arg 1")
  eq(args[2], "mic", "dotted arg 2")

  t, a, args = TriggerCli.parseCli({ "settings" })
  eq(t, "settings", "legacy target")
  eq(a, nil, "legacy action")
  eq(#args, 0, "legacy args empty")

  t, a, args = TriggerCli.parseCli({ "volume", "toggle_mute" })
  eq(t, "volume", "no-arg target")
  eq(a, "toggle_mute", "no-arg action")
  eq(#args, 0, "no-arg args empty")
end

-- 2. TriggerCli.trigger + Triggers.start pass payload args cleanly (polling and filewatch).
do
  local dir = tmpdir()
  local base = dir .. "/ht-bar-test"
  local env = { XDG_RUNTIME_DIR = dir, HYPRLAND_INSTANCE_SIGNATURE = "test" }
  local calls = {}
  local app = {
    shell = { marker = "ok" },
    plugins = {
      order = { "demo" },
      byId = {
        demo = {
          actions = {
            set = function(shell, output, v1, v2)
              calls[#calls + 1] = { shell = shell, output = output, v1 = v1, v2 = v2 }
            end,
            ping = function(shell, output, v1)
              calls[#calls + 1] = { ping = true, shell = shell, output = output, v1 = v1 }
            end,
          },
        },
      },
    },
  }

  local tick
  local pollBackend = { add_timer = function(_, _, fn) tick = fn end }
  Triggers.start(pollBackend, app, base)

  local path = assert(TriggerCli.trigger("demo", "set", {
    skipRunningCheck = true,
    env = env,
    args = { "63", "eDP-1" },
  }))
  eq(path, base .. ".demo.set", "trigger path")
  tick()
  eq(#calls, 1, "payload trigger fired once")
  eq(calls[1].shell.marker, "ok", "shell passed")
  eq(calls[1].output, nil, "output is nil for CLI triggers")
  eq(calls[1].v1, "63", "first payload arg")
  eq(calls[1].v2, "eDP-1", "second payload arg")

  -- Empty trigger still passes no extra arguments.
  assert(TriggerCli.trigger("demo", "ping", { skipRunningCheck = true, env = env }))
  tick()
  eq(#calls, 2, "empty trigger fired")
  eq(calls[2].ping, true, "ping action called")
  eq(calls[2].v1, nil, "empty trigger passes nil arg")

  -- Manual CRLF write is also parsed cleanly.
  local manual = assert(io.open(base .. ".demo.set", "wb"))
  manual:write("100%\r\n")
  manual:close()
  tick()
  eq(#calls, 3, "manual CRLF trigger fired")
  eq(calls[3].v1, "100%", "manual CRLF arg")
  eq(calls[3].v2, nil, "manual single arg")

  -- Verify filewatch path when available.
  local hasFw = pcall(require, "filewatch")
  if hasFw then
    local fdCb
    local fwBackend = {
      add_fd = function(_, _, cb) fdCb = cb end,
      remove_fd = function() end,
      add_idle = function(_, cb) cb() end,
      add_timer = function() end,
    }
    Triggers.start(fwBackend, app, base)
    assert(fdCb, "filewatch backend attached")
    assert(TriggerCli.trigger("demo.set", nil, {
      skipRunningCheck = true,
      env = env,
      args = { "42", "mic" },
    }))
    fdCb()
    eq(#calls, 4, "filewatch payload trigger fired")
    eq(calls[4].v1, "42", "filewatch arg 1")
    eq(calls[4].v2, "mic", "filewatch arg 2")
  end

  os.execute("rm -rf " .. util.shellQuote(dir))
end

-- 3. volume.actions.set and brightness.actions.set parse, clamp/delegate, and reject invalid input.
do
  local loaded = Plugin.load({ plugins = { "volume", "brightness" } }, { projectRoot = "." })
  local vol = assert(loaded.byId.volume, "volume plugin loaded")
  local bri = assert(loaded.byId.brightness, "brightness plugin loaded")

  local volCalls = {}
  local volShell = {
    audio = {
      setVolume = function(target, pct)
        volCalls[#volCalls + 1] = { target = target, pct = pct }
        return true
      end,
    },
  }
  assert(vol.actions.set(volShell, nil, "63") == true)
  eq(volCalls[1].target, "@DEFAULT_AUDIO_SINK@", "default sink target")
  eq(volCalls[1].pct, 63, "exact integer volume")

  assert(vol.actions.set(volShell, nil, " 100% ") == true)
  eq(volCalls[2].target, "@DEFAULT_AUDIO_SINK@", "percent suffix default sink")
  eq(volCalls[2].pct, 100, "100% volume")

  assert(vol.actions.set(volShell, nil, 0, "mic") == true)
  eq(volCalls[3].target, "@DEFAULT_AUDIO_SOURCE@", "mic alias target")
  eq(volCalls[3].pct, 0, "0 volume")

  assert(vol.actions.set(volShell, nil, "55", "48") == true)
  eq(volCalls[4].target, "48", "explicit numeric id target")
  eq(volCalls[4].pct, 55, "55 volume")

  assert(vol.actions.set(volShell, nil, nil) == false, "nil volume rejected")
  assert(vol.actions.set(volShell, nil, "") == false, "empty volume rejected")
  assert(vol.actions.set(volShell, nil, "loud") == false, "non-numeric volume rejected")
  assert(vol.actions.set(volShell, nil, 0 / 0) == false, "NaN volume rejected")
  eq(#volCalls, 4, "invalid volume inputs must not call setVolume")

  local briCalls = {}
  local edp = { id = "backlight:intel_backlight", connector = "eDP-1" }
  local briShell = {
    brightness = {
      applyPercent = function(pct, port)
        briCalls[#briCalls + 1] = { kind = "apply", pct = pct, port = port }
        return true
      end,
      forOutput = function(port)
        if port == "eDP-1" then return edp end
        return nil
      end,
      setPercent = function(display, pct)
        briCalls[#briCalls + 1] = { kind = "set", display = display, pct = pct }
        return true
      end,
    },
  }
  assert(bri.actions.set(briShell, nil, "63") == true)
  eq(briCalls[1].kind, "apply", "default brightness uses applyPercent")
  eq(briCalls[1].pct, 63, "exact integer brightness")
  eq(briCalls[1].port, nil, "nil output port from CLI")

  assert(bri.actions.set(briShell, { port = function() return "DP-1" end }, "100%") == true)
  eq(briCalls[2].kind, "apply", "widget output uses applyPercent")
  eq(briCalls[2].pct, 100, "100% brightness")
  eq(briCalls[2].port, "DP-1", "output port forwarded")

  assert(bri.actions.set(briShell, nil, "72", "eDP-1") == true)
  eq(briCalls[3].kind, "set", "explicit output targets display directly")
  eq(briCalls[3].display, edp, "matched display")
  eq(briCalls[3].pct, 72, "72 brightness")

  assert(bri.actions.set(briShell, nil, "72", "HDMI-9") == false, "unknown display fails")
  assert(bri.actions.set(briShell, nil, nil) == false, "nil brightness rejected")
  assert(bri.actions.set(briShell, nil, "bright") == false, "non-numeric brightness rejected")
  eq(#briCalls, 3, "invalid brightness inputs must not call setter")
end

-- 4. Target:runHandler splits inline args in "action:<name> <arg1> <arg2>".
do
  local seen = {}
  local target = setmetatable({
    name = "volume",
    ctx = {},
    action = function(_, name, a, b)
      seen[#seen + 1] = { name = name, a = a, b = b }
    end,
  }, { __index = Target })

  target:runHandler("action:set 63", {}, "middle_click")
  eq(#seen, 1, "inline action dispatched")
  eq(seen[1].name, "set", "inline action name")
  eq(seen[1].a, "63", "inline action arg 1")
  eq(seen[1].b, nil, "inline action arg 2")

  target:runHandler("action:volume.set 100 mic", {}, "right_click")
  eq(#seen, 2, "cross-plugin inline action dispatched")
  eq(seen[2].name, "volume.set", "cross-plugin action name")
  eq(seen[2].a, "100", "cross-plugin arg 1")
  eq(seen[2].b, "mic", "cross-plugin arg 2")
end

-- 5. Settings click-action dropdown hides parameterized `set` action.
do
  local cfgPath, prefsPath = os.tmpname(), os.tmpname()
  os.remove(prefsPath)
  local f = assert(io.open(cfgPath, "wb"))
  f:write("return { layout = { ['end'] = { 'volume', 'brightness' } } }\n")
  f:close()
  local _, prefs = Config.load(cfgPath, prefsPath)
  for _, widget in ipairs({ "volume", "brightness" }) do
    local field = assert(prefs.fieldById["widget." .. widget .. ".1.options.on.left_click"], widget .. " click field")
    for _, choice in ipairs(field.rule.choices) do
      assert(choice[1] ~= "action:set", widget .. " click choices must not include parameterless action:set")
    end
  end
  os.remove(cfgPath)
  os.remove(prefsPath)
end

print("trigger_args tests passed")
