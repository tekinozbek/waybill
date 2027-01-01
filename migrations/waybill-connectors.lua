-- Only for maps of test packages before the first release: wire points were plates between the rails. Now they are
-- connectors at the edge of the track. Their next check moves them there, with their wires.
for _, list in pairs({ storage.stops or {}, storage.unused or {} }) do
  for _, stop in pairs(list) do
    stop.track = nil
    for _, point in pairs(stop.points or {}) do
      for _, object in pairs(point.drawn or {}) do if object.valid then object.destroy() end end
      point.drawn = nil
    end
  end
end
for _, hand in pairs(storage.hands or {}) do
  for unit, seen in pairs(hand) do
    for _, object in pairs(seen.drawn or {}) do if object.valid then object.destroy() end end
    hand[unit] = nil
  end
end
