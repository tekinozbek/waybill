-- Only for maps of test packages before the first release: each wire of a stop used to have one job.
for _, stop in pairs(storage.stops or {}) do
  local jobs = stop.jobs or {}
  for _, line in pairs(stop.lines) do
    line.stock = { red = jobs.red == "stock" or nil, green = jobs.green == "stock" or nil }
    if not next(line.stock) then line.stock = nil end
    if line.whole and line.way == "request" then
      line.wanted = { red = jobs.red == "requests" or nil, green = jobs.green == "requests" or nil }
      if not next(line.wanted) then line.wanted = nil end
    end
    line.wired = stop.wired
  end
  stop.jobs, stop.wired = nil, nil
end
