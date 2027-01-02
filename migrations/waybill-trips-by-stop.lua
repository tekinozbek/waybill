-- The storage also has the trips from and to each stop now, and the stops of each wire network. A test package has the same version
-- as the one before, so the mod itself may not notice that it changed. The networks are looked up again in the next round.
storage.by_network = {}
storage.trips_at = { from = {}, to = {} }
for _, trip in pairs(storage.trips or {}) do
  for _, way in pairs({ "from", "to" }) do
    local unit = trip[way .. "_unit"] or trip[way].valid and trip[way].unit_number or 0
    trip[way .. "_unit"] = unit
    local all = storage.trips_at[way]
    all[unit] = all[unit] or {}
    table.insert(all[unit], trip)
  end
end
