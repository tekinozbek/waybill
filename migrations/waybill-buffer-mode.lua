-- Only for maps of test packages: a buffer was a station with a checkbox before, and is a mode of its own now.
for _, stops in pairs({ storage.stops or {}, storage.unused or {} }) do
  for _, stop in pairs(stops) do
    if stop.buffer and stop.kind == "station" then stop.kind = "buffer" end
    stop.buffer, stop.short = nil, nil
  end
end
