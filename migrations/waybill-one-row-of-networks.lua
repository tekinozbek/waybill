-- Only for maps of test packages before the first release: networks used to be set for each line.
for _, stop in pairs(storage.stops or {}) do
  stop.networks = stop.networks or {}
  for _, line in pairs(stop.lines) do
    if line.all or not next(line.networks or {}) then line.networks = nil end
    line.all = nil
  end
end
local owners = { storage.trains or {} }
for _, groups in pairs(storage.groups or {}) do owners[#owners + 1] = groups end
for _, list in pairs(owners) do
  for _, owner in pairs(list) do
    if owner.all then owner.networks = {} end
    owner.all = nil
  end
end
