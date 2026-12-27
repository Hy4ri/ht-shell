-- Shared constants and pure helper functions for the Settings plugin.
local M = {}

M.SECTIONS = {
  { "Bar & Widgets", "Bar" },
  { "Appearance", "Shell", "General", "Colors", "Wallpaper" },
  { "Display & Audio", "Shell", "Brightness", "Night light", "Audio", "Level OSD" },
  { "Notifications & Panels", "Shell", "Notifications", "Panel placement" },
  { "Power & Lock", "Shell", "Idle actions", "Power menu", "Lock screen" },
  { "Tools & Regional", "Shell", "Weather", "Prayer times", "App launcher", "Clipboard", "Emoji", "Screenshot" },
  { "Advanced", "Shell", "Input & timing" },
}
M.SECTION_ICONS = {
  ["Bar & Widgets"] = "svg:layers",
  ["Appearance"] = "svg:palette",
  ["Display & Audio"] = "svg:sun",
  ["Notifications & Panels"] = "svg:bell",
  ["Power & Lock"] = "svg:lock",
  ["Tools & Regional"] = "svg:compass",
  ["Advanced"] = "svg:sliders",
}
M.BAR_SECTION = M.SECTIONS[1][1]
M.ADVANCED = M.SECTIONS[#M.SECTIONS][1]
M.WIDGET_LIST = "@widgets"
M.PLUGINS = "@plugins"
M.SEARCH = "Search settings…"

local SECTIONS, ADVANCED, WIDGET_LIST, PLUGINS = M.SECTIONS, M.ADVANCED, M.WIDGET_LIST, M.PLUGINS

local function groupKey(group)
  return group.entry and group.entry.sectionId or group.title
end

local function navigation(prefs)
  local pages, routeByGroup = {}, {}
  local groups = prefs and prefs.groups or {}
  for _, section in ipairs(SECTIONS) do
    local title, category = section[1], section[2]
    local list = {}
    pages[title] = list
    local function add(group)
      list[#list + 1] = { key = groupKey(group), title = group.title, group = group }
      routeByGroup[group] = title
    end
    if category == "Bar" then
      for _, group in ipairs(groups.Bar or {}) do add(group) end
      list[#list + 1] = { key = WIDGET_LIST, title = "Widget settings" }
      for _, group in ipairs(groups.Widgets or {}) do routeByGroup[group] = title end
    else
      for i = 3, #section do
        for _, group in ipairs(groups.Shell or {}) do
          if group.title == section[i] then add(group); break end
        end
      end
      if title == ADVANCED then list[#list + 1] = { key = PLUGINS, title = "Plugin inspector" } end
    end
  end
  return pages, routeByGroup
end

-- Map legacy group.action names to plugin panel ids for "Open <panel>" buttons.
local ACTION_PANEL = {
  toggleBattery = "battery",
  toggleBluetooth = "bluetooth",
  toggleBrightness = "brightness",
  toggleClipboard = "clipboard",
  toggleControlCenter = "control_center",
  toggleEmoji = "emoji",
  toggleIdle = "idle",
  toggleMedia = "media",
  toggleNetwork = "network",
  toggleNightLight = "nightlight",
  toggleNotifications = "notifications",
  togglePower = "power",
  togglePrayers = "prayers",
  toggleAudio = "volume",
  togglePicker = "wallpaper",
  toggleWeather = "weather",
}

local function placement(id)
  return type(id) == "string" and (id:match("%.section$") or id:match("%.order$"))
end

local function shown(field, problems)
  if not placement(field.id) then return true end
  for _, problem in ipairs(problems or {}) do
    if problem.id == field.id then return true end
  end
end

local function copyMap(tbl)
  local out = {}
  for k, v in pairs(tbl or {}) do out[k] = v end
  return out
end

local function hasChanges(draft, saved)
  saved = saved or {}
  for k, v in pairs(draft or {}) do
    if saved[k] ~= v then return true end
  end
  for k, v in pairs(saved) do
    if (draft or {})[k] ~= v then return true end
  end
  return false
end

local function sectionHasOverrides(group, draft, prefs)
  draft = draft or {}
  if not group then return false end
  if group.layoutEditor and prefs and prefs.entries then
    for _, e in ipairs(prefs.entries) do
      if e.placeable and (draft[e.sectionId] ~= nil or draft[e.orderId] ~= nil) then
        return true
      end
    end
    return false
  end
  for _, f in ipairs(group.fields or {}) do
    if draft[f.id] ~= nil then return true end
  end
  return false
end

local function fieldOptions(f)
  if type(f.rule) ~= "table" or not f.rule.choices then return nil end
  local items = {}
  for _, item in ipairs(f.rule.choices) do
    if type(item) == "string" then
      items[#items + 1] = { item, item:gsub("^%l", string.upper) }
    else
      items[#items + 1] = item
    end
  end
  if f.rule.special == "text?" then
    table.insert(items, 1, { "", "Default" })
  end
  return items
end

local function shortSegmented(items)
  if #items < 2 or #items > 3 then return false end
  for _, item in ipairs(items) do
    if #(item[2] or "") > 13 then return false end
  end
  return true
end

local function pluginSummary(mod)
  local parts = {}
  if mod.widget then parts[#parts + 1] = "Widget" end
  if mod.panel then parts[#parts + 1] = "Panel" end
  if mod.provides and #mod.provides > 0 then
    parts[#parts + 1] = "Seat: " .. table.concat(mod.provides, ", ")
  end
  if #parts == 0 then parts[1] = "Background" end
  return table.concat(parts, " · ")
end

local function sortedKeys(tbl)
  local out = {}
  for k in pairs(tbl or {}) do out[#out + 1] = k end
  table.sort(out)
  return out
end


M.ACTION_PANEL = ACTION_PANEL
M.groupKey = groupKey
M.navigation = navigation
M.placement = placement
M.shown = shown
M.copyMap = copyMap
M.hasChanges = hasChanges
M.sectionHasOverrides = sectionHasOverrides
M.fieldOptions = fieldOptions
M.shortSegmented = shortSegmented
M.pluginSummary = pluginSummary
M.sortedKeys = sortedKeys

return M
