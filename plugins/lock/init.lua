-- Lock screen bar widget: click to lock the session.
return {
  api = 1,
  provides = { "lock" },
  defaults = { tooltip = "Lock session" },
  setup = function(w)
    w:setContent(w:iconOrText(w.opts.label or w.shell.icons.lock, "Lock"))
  end,
  on = {
    left_click = function(w)
      w:action("lock")
    end,
  },
  actions = {
    edit_layout = function(shell, output)
      if shell.editLockScreen then shell.editLockScreen(output) end
    end,
    lock = function(shell)
      shell.lock()
    end,
  },
}
