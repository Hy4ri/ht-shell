local M = {
  key = "control_center.shortcuts",
  limit = 6,
  options = {
    { value = "wifi", label = "Wi-Fi" },
    { value = "bluetooth", label = "Bluetooth" },
    { value = "keep_awake", label = "Keep Awake" },
    { value = "night_light", label = "Night Light" },
    { value = "dnd", label = "Do Not Disturb" },
    { value = "sound", label = "Sound" },
    { value = "microphone", label = "Microphone" },
    { value = "dim_display", label = "Dim Display" },
    { value = "keyboard_backlight", label = "Keyboard Backlight" },
    { value = "power_profiles", label = "Power Profile" },
    { value = "media", label = "Media Controls" },
    { value = "clipboard", label = "Clipboard History" },
  },
}

local defaults = {"wifi", "bluetooth", "keep_awake", "night_light", "dnd", "sound"}
M.labels = {}
for _, option in ipairs(M.options) do M.labels[option.value] = option.label end

function M.encode(ids)
  return table.concat(ids, ",")
end

function M.decode(raw)
  if raw == nil then return {table.unpack(defaults)} end
  local ids, seen = {}, {}
  if raw == "" then return ids end
  if type(raw) ~= "string" then return nil end
  for id in (raw .. ","):gmatch("(.-),") do
    if not M.labels[id] or seen[id] or #ids == M.limit then return nil end
    ids[#ids + 1], seen[id] = id, true
  end
  return ids
end

return M
