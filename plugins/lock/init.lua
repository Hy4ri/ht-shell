-- Lock screen bar widget: click to lock the session.
return {
  api = 1,
  provides = { "lock" },
  defaults = { tooltip = "Lock session" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or w.shell.icons.lock))
  end,
  on = {
    left_click = function(w)
      w:action("lock")
    end,
  },
  actions = {
    lock = function(shell)
      shell.lock()
    end,
  },
}
