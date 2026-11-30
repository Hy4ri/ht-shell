-- Bar visibility actions. No widget: the bar itself is the UI, and hiding it
-- must still leave its trigger file watched so it can be shown again.
return {
  api = 1,
  id = "bar",
  actions = {
    toggle = function(shell)
      if shell.bar then shell.bar.toggle() end
    end,
    hide = function(shell)
      if shell.bar then shell.bar.hide() end
    end,
    show = function(shell)
      if shell.bar then shell.bar.show() end
    end,
  },
}
