-- Only for maps of test packages before the first release: the mod drew the first piece of each wire itself. Now the game
-- draws all of it.
local function forget(point)
  for _, line in pairs(point.cables or {}) do if line.valid then line.destroy() end end
  point.cables, point.looks = nil, nil
end
for _, list in pairs({ storage.stops or {}, storage.unused or {} }) do
  for _, stop in pairs(list) do for _, point in pairs(stop.points or {}) do forget(point) end end
end
