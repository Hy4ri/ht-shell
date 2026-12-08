-- Screenshot bar widget: click to freeze the screen, select a region, and annotate.
return {
  api = 1,
  defaults = { tooltip = "Take screenshot" },
  setup = function(w)
    w:setContent(w:iconOrText(w.opts.label or w.shell.icons.camera, "Screenshot"))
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
    capture_focused = function(shell)
      local path, err = shell.screenshot.capture_focused()
      if path then shell.notify("Screenshot saved", path) else shell.notify("Screenshot failed", tostring(err)) end
    end,
    capture_window = function(shell)
      local path, err = shell.screenshot.capture_window()
      if path then shell.notify("Screenshot saved", path) else shell.notify("Screenshot failed", tostring(err)) end
    end,
    cancel = function(shell)
      shell.screenshot.cancel()
    end,
  },
}
