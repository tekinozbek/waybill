-- Only for maps of test packages before the first release: a load now knows its line and its wires.
for _, trip in pairs(storage.trips or {}) do
  local from = trip.from.valid and (storage.stops or {})[trip.from.unit_number]
  -- The game runs these files in the order of their names, so waybill-mixed-loads.lua comes after this one.
  if trip.item then
    trip.load = { { item = trip.item, amount = trip.amount } }
    trip.item, trip.amount = nil, nil
  end
  for _, part in ipairs(trip.load) do
    part.from_wires, part.to_wires = { red = true, green = true }, { red = true, green = true }
    for _, line in ipairs(from and from.lines or {}) do
      if line.way == "provide" and (line.item == part.item or (line.whole and not part.line)) then part.line = line.id end
    end
  end
end
