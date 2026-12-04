local Config = require("lib.config")
local Settings = require("lib.settings")
local Shell = require("lib.shell")
local PowerProfiles = require("lib.power_profiles")

local path = os.tmpname()
os.remove(path)
local ok, err = xpcall(function()
  local key = "control_center.shortcuts"
  assert(Settings.save(path, {format_24h = "true"}, false))
  local config, prefs = Config.load("config.lua", path)
  local app = {config = config, plugins = prefs.plugins, preferences = prefs, ctx = {}}
  function app.applySettings(c, p) app.config, app.preferences = c, p end
  local muted
  local shell = Shell.bind({audio = {
    get = function() return {sink = {percent = 40}, source = {muted = false}} end,
    toggleMute = function(target) muted = target end,
  }, nightlight = {toggle = function() end}}, app)
  local profile = {active = "balanced", profiles = {"power-saver", "balanced", "performance"}}
  local profileUpdate
  shell.power_profiles = {
    describe = PowerProfiles.describe,
    get = function() return profile end,
    setProfile = function(id)
      assert(not profile.pending)
      profile.pending = id
      profileUpdate()
    end,
    subscribe = function(fn)
      profileUpdate = fn
      fn()
      return function() profileUpdate = nil end
    end,
  }
  local opened, target
  shell.panel = {
    openId = function() return "control_center" end,
    toggle = function(id, output) opened, target = id, output end,
  }
  local buttons, selects, texts
  local view = {}
  function view:clear() buttons, selects, texts = {}, {}, {} end
  function view:row() return self end
  function view:column() return self end
  function view:split() return {left = self, right = self} end
  function view:separator() end
  function view:spacer() end
  function view:heading() end
  function view:text(s) texts[s] = true end
  function view:slider() end
  function view:button(label, opts)
    local name = opts.actionLabel or label
    buttons[name] = buttons[name] or {}
    table.insert(buttons[name], opts)
  end
  function view:select(items, opts) selects[#selects + 1] = {items = items, opts = opts} end

  local function reopen()
    app.config, app.preferences = Config.load("config.lua", path)
    app.plugins = app.preferences.plugins
    app.plugins.byId.control_center.panel.open(view, shell, "DP-1")
  end
  local function click(label, index)
    local opts = assert((buttons[label] or {})[index or 1], label)
    assert(opts.enabled ~= false, label .. " disabled")
    opts.onClick()
  end
  local function choose(index, value)
    local picker = assert(selects[index], index)
    for _, item in ipairs(picker.items) do
      if item.value == value then picker.opts.onChange(value); return end
    end
    error("Missing option: " .. value)
  end

  reopen()
  assert(buttons["Sound · On"] and buttons["Night Light · Off"])
  click("Edit shortcuts")
  assert(#selects == 6 and buttons.Save[1].enabled == false)
  for _, item in ipairs(selects[1].items) do assert(item.value ~= "bluetooth") end
  choose(1, "microphone")
  click("Remove", 2)
  assert(#selects == 6 and selects[6].opts.value == "")
  choose(6, "dim_display")
  click("Cancel")
  assert(not app.preferences.saved[key] and buttons["Sound · On"])

  click("Edit shortcuts")
  choose(1, "microphone")
  local save = shell.saveSettings
  shell.saveSettings = function() return nil, "Disk full." end
  click("Save")
  assert(texts["Disk full."] and selects[1].opts.value == "microphone")
  shell.saveSettings = save

  local base = app.preferences.saved
  assert(save({format_24h = "true", rounding = "16"}, {base = base}))
  click("Save")
  local saved = assert(Settings.read(path))
  assert(saved[key] == "microphone,bluetooth,keep_awake,night_light,dnd,sound")
  assert(saved.format_24h == "true" and saved.rounding == "16")
  assert(buttons["Microphone · On"])
  click("Microphone · On")
  assert(muted == "@DEFAULT_AUDIO_SOURCE@")
  assert(save({format_24h = "false"}, {base = base}))
  saved = assert(Settings.read(path))
  assert(saved[key] and saved.rounding == "16" and saved.format_24h == "false")
  local conflict = save({[key] = "sound"}, {base = base})
  assert(not conflict and assert(Settings.read(path))[key] == saved[key])

  reopen()
  assert(buttons["Microphone · On"])
  click("Edit shortcuts")
  for _ = 1, 6 do click("Remove") end
  click("Save")
  assert(assert(Settings.read(path))[key] == "")
  reopen()
  assert(texts["No shortcuts added."] and not buttons["Sound · On"])
  click("Edit shortcuts")
  choose(1, "dim_display")
  click("Save")
  assert(assert(Settings.read(path))[key] == "dim_display")
  assert(buttons["Dim Display · N/A"][1].enabled == false)

  for _, raw in ipairs({"wifi,wifi", "unknown", "wifi,", ",wifi", "wifi,,sound",
      "wifi,bluetooth,keep_awake,night_light,dnd,sound,microphone"}) do
    local written, _, id = save({[key] = raw}, {base = app.preferences.saved})
    assert(not written and id == key, raw)
  end
  local current, revision = Settings.read(path)
  current[key] = "unknown"
  assert(Settings.save(path, current, revision))
  reopen()
  assert(buttons["Night Light · Off"] and buttons["Sound · On"])
  click("Edit shortcuts")
  click("Save")
  assert(assert(Settings.read(path))[key] == "wifi,bluetooth,keep_awake,night_light,dnd,sound")

  click("Edit shortcuts")
  choose(1, "power_profiles")
  choose(2, "media")
  choose(3, "clipboard")
  click("Save")
  reopen()
  assert(buttons["Profile · Balanced"] and buttons["Media Controls"] and buttons["Clipboard History"])
  local function cycle(from, icon, nextId)
    local label = "Profile · " .. from
    assert(buttons[label][1].icon == "svg:" .. icon)
    click(label)
    assert(not opened and profile.pending == nextId)
    assert(buttons[label][1].enabled == false)
    profile.active, profile.pending = nextId, nil
    assert(profileUpdate)()
    assert(not buttons[label])
  end
  cycle("Balanced", "scales", "performance")
  cycle("Performance", "bolt", "power-saver")
  cycle("Power Saver", "leaf", "balanced")

  profile.profiles = {"balanced", "power-saver"}
  profileUpdate()
  cycle("Balanced", "scales", "power-saver")
  profile.profiles = {"power-saver"}
  profileUpdate()
  assert(buttons["Profile · Power Saver"][1].enabled == false)
  profile = {loading = true}
  profileUpdate()
  assert(buttons["Profile · Loading…"][1].enabled == false)
  profile = {}
  profileUpdate()
  assert(buttons["Profile · N/A"][1].enabled == false)

  click("Media Controls")
  assert(opened == "media" and target == "DP-1")
  reopen()
  click("Clipboard History")
  assert(opened == "clipboard" and target == "DP-1")
end, debug.traceback)
os.remove(path)
assert(ok, err)
print("control center shortcuts: ok")
