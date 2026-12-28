-- Quick-toggle tile definitions, tile grid, and shortcut editor for Control Center.
local colors = require("colors")
local Shortcuts = require("./shortcuts")
local Shared = require("./shared")

local truncate, safeGet, PANE_W = Shared.truncate, Shared.safeGet, Shared.PANE_W

local function onOff(on)
  return on and "On" or "Off"
end

local function toggleTile(method, subtitle, active, ...)
  local args = table.pack(...)
  return subtitle, active and "primary" or "secondary",
    method and function() method(table.unpack(args, 1, args.n)) end
end

local function audioTile(audio, device, target)
  if not device or not audio.toggleMute then return end
  return device.muted and "Muted" or "On", device.muted and "danger" or "secondary",
    function() audio.toggleMute(target) end
end

local TILES = {
  wifi = function(shell)
    local net = shell.network or {}
    local st = safeGet(net)
    if st.has_wifi == false then return end
    local on = st.wifi_enabled == true
    local ssid = on and st.connected and st.primary and st.primary.ssid
    return toggleTile(net.setWifiEnabled, ssid and truncate(ssid, 12) or onOff(on), on, not on)
  end,
  bluetooth = function(shell)
    local bt = shell.bluetooth or {}
    local st = safeGet(bt)
    if st.available == false then return end
    local on = st.powered == true
    local count = #(st.connected or {})
    return toggleTile(bt.setPowered, on and count > 0 and (count .. " linked") or onOff(on), on, not on)
  end,
  keep_awake = function(shell)
    local idle = shell.idle or {}
    local st = safeGet(idle)
    local on = st.enabled == true
    local remaining = on and idle.formatRemaining and st.remaining and idle.formatRemaining(st.remaining)
    return toggleTile(idle.toggle, remaining or (on and "Awake" or "Auto"), on)
  end,
  night_light = function(shell)
    local nl = shell.nightlight or {}
    local st = safeGet(nl)
    local on = st.enabled == true
    return toggleTile(nl.toggle, on and st.temp and (st.temp .. "K") or onOff(on), on)
  end,
  dnd = function(shell)
    local notes = shell.notifications or {}
    local on = safeGet(notes).dnd == true
    return toggleTile(notes.toggleDnd, onOff(on), on)
  end,
  sound = function(shell, _, audioState)
    return audioTile(shell.audio or {}, audioState.sink, "@DEFAULT_AUDIO_SINK@")
  end,
  microphone = function(shell, _, audioState)
    return audioTile(shell.audio or {}, audioState.source, "@DEFAULT_AUDIO_SOURCE@")
  end,
  dim_display = function(shell, port)
    local bri = shell.brightness or {}
    local display = bri.controlDisplay and bri.controlDisplay(port)
    if not display or not bri.applyToggleDim then return end
    local percent = math.floor((display.percent or 0) + 0.5)
    return toggleTile(bri.applyToggleDim, percent .. "%", false, 20, port)
  end,
  keyboard_backlight = function(shell)
    local bri = shell.brightness or {}
    local keyboard = safeGet(bri).keyboard
    if not keyboard or not bri.cycleKeyboard then return end
    return toggleTile(bri.cycleKeyboard, ("%d/%d"):format(keyboard.current, keyboard.max), keyboard.current > 0)
  end,
}

local TILE_ICONS = {
  wifi = "wifi", bluetooth = "bluetooth", keep_awake = "awake", night_light = "moon",
  dnd = "bell", sound = "volume_high", microphone = "mic",
  dim_display = "brightness_low", keyboard_backlight = "keyboard",
  power_profiles = "scales", media = "music", clipboard = "clipboard",
}

local PANEL_TILES = { media = true, clipboard = true }

local function powerProfileTile(service)
  local st = safeGet(service)
  if not st.active then return st.loading and "Loading…" or "N/A" end
  local label, icon = service.describe(st.active)
  local profiles = st.profiles or {}
  if not st.pending and service.setProfile and #profiles > 1 then
    for i, id in ipairs(profiles) do
      if id == st.active then
        local nextProfile = profiles[i % #profiles + 1]
        return label, icon, function() service.setProfile(nextProfile) end
      end
    end
  end
  return label, icon
end

local function paintTiles(pane, shell, port, ids, audioState, openShortcutPanel, hint)
  if #ids == 0 then
    pane:text("No shortcuts added.", { role = "caption", color = colors.fg_muted })
    return
  end
  local width = math.floor((PANE_W - 10) / 2)
  local row
  for i, id in ipairs(ids) do
    if i % 2 == 1 then row = pane:row({ gap = 10, width = PANE_W, height = 36 }) end
    local label = Shortcuts.labels[id]
    local subtitle, variant, invoke
    local icon = TILE_ICONS[id]
    if id == "power_profiles" then
      label = "Profile"
      subtitle, icon, invoke = powerProfileTile(shell.power_profiles)
      icon = icon or TILE_ICONS[id]
    elseif PANEL_TILES[id] then
      invoke = openShortcutPanel(id)
    else
      subtitle, variant, invoke = TILES[id](shell, port, audioState)
    end
    local suffix = (invoke or id == "power_profiles") and subtitle or (not invoke and "N/A")
    local actionLabel = suffix and (label .. " · " .. suffix) or label
    if id == "wifi" and subtitle == "Off" then icon = "wifi_off"
    elseif id == "bluetooth" and subtitle == "Off" then icon = "bluetooth_off"
    elseif id == "night_light" and subtitle == "Off" then icon = "moon_off"
    elseif id == "dnd" and subtitle == "On" then icon = "bell_off"
    elseif id == "sound" and subtitle == "Muted" then icon = "volume_off"
    elseif id == "microphone" and subtitle == "Muted" then icon = "mic_off" end
    row:button(invoke and (subtitle or label) or actionLabel, {
      width = width, height = 36, variant = invoke and variant or "secondary",
      icon = "svg:" .. icon, actionLabel = actionLabel, actionId = id, hint = hint,
      alignLeft = true, enabled = invoke ~= nil, onClick = invoke,
    })
  end
end


local function paintShortcutEditor(pane, draft, base, saveError, update, cancel, save)
  pane:text(("%d of %d shortcuts"):format(#draft, Shortcuts.limit), {
    role = "caption", color = colors.fg_secondary,
  })
  local selected = {}
  for _, id in ipairs(draft) do selected[id] = true end
  local function optionsFor(current)
    local options = {}
    if not current then options[1] = { value = "", label = "Add shortcut…" } end
    for _, option in ipairs(Shortcuts.options) do
      if option.value == current or not selected[option.value] then
        options[#options + 1] = option
      end
    end
    return options
  end

  -- Add uses the first free row, so the editor never needs more than six rows.
  for i, id in ipairs(draft) do
    local row = pane:split(36, 8)
    row.left:select(optionsFor(id), {
      value = id, width = PANE_W - 110, height = 36,
      onChange = function(value) update(i, value) end,
    })
    row.right:button("Remove", {
      width = 94, height = 36, variant = "secondary",
      onClick = function() update(i) end,
    })
  end
  if #draft < Shortcuts.limit then
    local row = pane:row({ width = PANE_W, height = 36 })
    row:select(optionsFor(), {
      value = "", width = PANE_W - 110, height = 36,
      onChange = function(value) if value ~= "" then update(#draft + 1, value) end end,
    })
  end

  pane:separator()
  local actions = pane:split(36, 8)
  actions.right:button("Cancel", { width = 110, height = 36, onClick = cancel })
  actions.right:button("Save", {
    width = 88, height = 36, variant = "primary",
    enabled = Shortcuts.encode(draft) ~= base, onClick = save,
  })
  if saveError then pane:text(saveError, { role = "caption", color = colors.error, clamp = PANE_W }) end
end

local function savedShortcuts(shell)
  local prefs = shell.preferences and shell.preferences()
  return prefs and prefs.saved and prefs.saved[Shortcuts.key]
end

local function decodeShortcuts(raw)
  return Shortcuts.decode(raw) or Shortcuts.decode()
end

local currentController = nil

return {
  paintTiles = paintTiles,
  paintShortcutEditor = paintShortcutEditor,
  savedShortcuts = savedShortcuts,
  decodeShortcuts = decodeShortcuts,
}
