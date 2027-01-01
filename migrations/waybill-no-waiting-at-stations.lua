-- Only for maps of test packages before the first release: idle trains could wait at stations. A station isn't a depot, so
-- their errands end at the next look, and the trains go to a real depot.
storage.waits = nil
storage.places = { fuel = {}, depot = {} }
for _, list in pairs({ storage.stops or {}, storage.unused or {} }) do
  for _, stop in pairs(list) do
    stop.idle = nil
    -- The wires below the train have a new picture.
    for _, point in pairs(stop.points or {}) do point.looks = nil end
  end
end
for _, errand in pairs(storage.errands or {}) do
  if errand.kind == "wait" then errand.kind = "depot" end
end
