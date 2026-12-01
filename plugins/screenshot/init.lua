-- Screenshot bar widget: click to freeze the screen, select a region, and annotate.
return {
  api = 1,
  defaults = { tooltip = "Take screenshot" },
  setup = function(w)
    w:setContent(w:icon(w.opts.label or w.shell.icons.camera))
  end,
  on = {
    left_click = function(w)
      w:action("capture")
    end,
  },
  actions = {
    capture = function(shell)
      shell.screenshot.capture()
    end,
    cancel = function(shell)
      shell.screenshot.cancel()
    end,
  },
}
