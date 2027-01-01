-- Only for maps of test packages before the first release: a line could read another signal as its stock.
-- A new migration also makes the game call on_configuration_changed, which closes windows with the old layout.
for _, stop in pairs(storage.stops or {}) do
  for _, line in pairs(stop.lines) do line.signal = nil end
end
