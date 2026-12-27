-- Observe existing services. Save scalar snapshots: some services mutate state in place.
local M = {}

function M.start(app, services, focusedPort)
  local function alert(title, body)
    if app.config.notifications.system_alerts ~= false then app:notify(title, body) end
  end

  local net
  services.network.subscribe(function(st)
    local previous = net
    if not st.backend or st.backend == "none" then net = nil; return end
    local sameBackend = previous and previous.backend == st.backend
    local connected
    if not st.connecting then connected = st.connected == true
    elseif sameBackend then connected = previous.connected end
    local wifi
    if st.backend == "nm" and st.has_wifi then wifi = st.wifi_enabled == true end
    net = { backend = st.backend, connected = connected, wifi = wifi }
    if not sameBackend then return end

    if net.wifi ~= nil and previous.wifi ~= nil and net.wifi ~= previous.wifi then
      alert(net.wifi and "Wi-Fi on" or "Wi-Fi off")
    elseif connected ~= nil and previous.connected ~= nil and connected ~= previous.connected then
      alert(connected and "Network connected" or "Network disconnected",
        connected and st.primary and st.primary.name or nil)
    end
  end)

  local adapter, powered
  services.bluetooth.subscribe(function(st)
    local nextAdapter = st.available and st.adapter and st.adapter.path or nil
    local previousAdapter, wasPowered = adapter, powered
    adapter, powered = nextAdapter, st.powered
    if adapter and adapter == previousAdapter and powered ~= wasPowered then
      alert(powered and "Bluetooth on" or "Bluetooth off")
    end
  end)

  local sinkId, volume, muted
  services.audio.subscribe(function(st)
    local sink = st.sink
    local oldId, oldVolume, wasMuted = sinkId, volume, muted
    sinkId, volume, muted = nil, nil, nil
    if not sink or type(sink.percent) ~= "number" then return end
    sinkId, volume, muted = sink.id, sink.percent, sink.muted == true
    if sinkId and oldId == sinkId and (oldVolume ~= volume or wasMuted ~= muted)
      and not app.isLocked() then
      app.levelOsd:show("Volume", volume, muted)
    end
  end)

  if services.audio.onFeedback then
    services.audio.onFeedback(function(sink)
      if sink and type(sink.percent) == "number" and not app.isLocked() then
        app.levelOsd:show("Volume", sink.percent, sink.muted == true)
      end
    end)
  end

  local levels = {}
  services.brightness.subscribe(function(st)
    local previous, changed = levels, nil
    levels = {}
    local focused = focusedPort()
    for _, display in ipairs(st.displays or {}) do
      if display.id and type(display.percent) == "number" then
        levels[display.id] = display.percent
        if previous[display.id] ~= nil and previous[display.id] ~= display.percent then
          if not changed or (focused and focused == display.connector) then changed = display end
        end
      end
    end
    if changed and not app.isLocked() then
      app.levelOsd:show("Brightness", changed.percent, false)
    end
  end)

  if services.brightness.onFeedback then
    services.brightness.onFeedback(function(display)
      if display and type(display.percent) == "number" and not app.isLocked() then
        app.levelOsd:show("Brightness", display.percent, false)
      end
    end)
  end
end

return M
