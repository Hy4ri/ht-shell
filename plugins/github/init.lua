local colors = require("colors")

local function presentation(w, st)
  local icon, value, color = w.shell.icons.github, "…", colors.muted
  local tip = "Refreshing GitHub notifications"
  if st.error then
    value, color, tip = "!", colors.warning, st.error
    if st.error == "Could not read GitHub notifications" then
      tip = tip .. ". Check gh auth status and your connection."
    end
  elseif st.count ~= nil then
    value = st.count > 99 and "99+" or tostring(st.count)
    color = st.count > 0 and colors.accent or colors.muted
    tip = ("%d unread GitHub notification%s"):format(st.count, st.count == 1 and "" or "s")
    if st.loading then tip = tip .. " (refreshing)" end
  end
  return icon, value, color, nil, tip .. "\nLeft-click: open inbox · Right-click: refresh"
end

return {
  api = 1,
  id = "github",
  actions = {
    open = function(shell) shell.github.open() end,
    refresh = function(shell) shell.github.refresh() end,
  },
  widget = {
    defaults = { show_icon = true },
    setup = function(w) w:bindIconLabel(w.shell.github, presentation) end,
    on = {
      left_click = function(w) w:action("open") end,
      right_click = function(w) w:action("refresh") end,
    },
  },
}
