-- Only for maps of test packages before the first release: wire points were at the edge of the track, and only for cargo
-- wagons. Their next check moves them to the middle, with their wires. There are no marks on top of wagons any more.
storage.own_points = {}
for _, list in pairs({ storage.stops or {}, storage.unused or {} }) do
  for _, stop in pairs(list) do
    stop.track = nil
    stop.length = stop.length or #stop.size -- the longest train for a depot
    for _, point in pairs(stop.points or {}) do
      point.number, point.sent = nil, "old"
      if point.entity.valid then storage.own_points[point.entity.unit_number] = point end
    end
  end
end
for _, hand in pairs(storage.hands or {}) do
  for _, seen in pairs(hand) do
    for _, object in pairs(seen.drawn or {}) do if object.valid then object.destroy() end end
  end
end
for _, trip in pairs(storage.trips or {}) do trip.at_points = nil end
storage.hands, storage.point_numbers, storage.loading = nil, nil, nil
storage.places = { fuel = {}, depot = {}, wait = {} }
