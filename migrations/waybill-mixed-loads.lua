-- Only for maps of test packages before the first release: a trip can carry several items now.
for _, trip in pairs(storage.trips or {}) do
  if trip.item then
    trip.load = { { item = trip.item, amount = trip.amount } }
    trip.item, trip.amount = nil, nil
  end
end
