-- Only for maps of test packages before the first release: a line now remembers which of its wires worked.
for _, list in pairs({ storage.stops or {}, storage.unused or {} }) do
  for _, stop in pairs(list) do
    for _, line in pairs(stop.lines) do line.wired = nil end
  end
end
