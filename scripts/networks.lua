-- Networks. Each team has its own list. A network has a number that never changes, and a name.
-- Stops, lines and trains keep "networks", a set of these numbers: { [id] = true }. An empty set means all
-- networks, also ones that are made later.
local networks = {}

networks.MAX_NAME = 40 -- letters

function networks.init()
  storage.networks = storage.networks or {}
end

-- How many letters a name has. A letter that isn't in the English alphabet takes more than one byte.
function networks.length(name) return select(2, name:gsub("[^\128-\191]", "")) end

local function team(force)
  local list = storage.networks[force.index]
  if not list then
    list = { next = 1, by_id = {} }
    storage.networks[force.index] = list
  end
  return list
end

-- All networks of a team, oldest first.
function networks.all(force)
  local list, result = team(force), {}
  for id = 1, list.next - 1 do result[#result + 1] = list.by_id[id] end
  return result
end

function networks.get(force, id) return team(force).by_id[id] end

function networks.find(force, name)
  for _, network in pairs(networks.all(force)) do
    if network.name == name then return network end
  end
end

-- Gives the network with this name, and makes it if the team doesn't have it yet. If the name can't be used,
-- it gives nil and says why.
function networks.make(force, name)
  name = name:match("^%s*(.-)%s*$")
  if name == "" then return nil, { "waybill.name-empty" } end
  if networks.length(name) > networks.MAX_NAME then return nil, { "waybill.name-long", networks.MAX_NAME } end
  local network = networks.find(force, name)
  if network then return network end
  local list = team(force)
  network = { id = list.next, name = name }
  list.by_id[network.id] = network
  list.next = list.next + 1
  return network
end

-- Renames and deletes networks in one go. "names" has the new names and "gone" the networks to delete, both by
-- id. If a name can't be used, nothing changes, and the answer says why.
function networks.change(force, names, gone)
  local taken, clean = {}, {}
  for _, network in pairs(networks.all(force)) do
    if not gone[network.id] then
      local name = (names[network.id] or network.name):match("^%s*(.-)%s*$")
      if name == "" then return { "waybill.name-empty" } end
      if networks.length(name) > networks.MAX_NAME then return { "waybill.name-long", networks.MAX_NAME } end
      if taken[name] then return { "waybill.name-twice", name } end
      taken[name], clean[network.id] = true, name
    end
  end
  for id, name in pairs(clean) do networks.get(force, id).name = name end
  for id in pairs(gone) do networks.delete(force, id) end
end

-- Runs a function on everything of a team that can use networks: stops, lines, trains and train groups.
local function each_owner(force, run)
  for _, list in pairs({ storage.stops, storage.unused }) do
    for _, stop in pairs(list) do
      if stop.entity.valid and stop.entity.force == force then
        run(stop)
        for _, line in pairs(stop.lines) do
          if line.networks then run(line) end
        end
      end
    end
  end
  for _, record in pairs(storage.trains) do
    if record.train.valid and not record.group and record.train.carriages[1].force == force then run(record) end
  end
  for _, group in pairs(storage.groups[force.index] or {}) do run(group) end
end

-- How many stops, lines, trains and groups use this network by name.
function networks.users(force, id)
  local count = 0
  each_owner(force, function(owner) if owner.networks[id] then count = count + 1 end end)
  return count
end

-- Whatever had only this network is on all networks then.
function networks.delete(force, id)
  each_owner(force, function(owner) owner.networks[id] = nil end)
  team(force).by_id[id] = nil
end

-- One team becomes part of another. Its networks go to the other team, and get new ids there. Networks with
-- the same name become one.
function networks.merge(source, destination)
  local new_id = {}
  for _, network in pairs(networks.all(source)) do new_id[network.id] = networks.make(destination, network.name).id end
  each_owner(source, function(owner)
    local ids = {}
    for id in pairs(owner.networks) do
      if new_id[id] then ids[new_id[id]] = true end
    end
    owner.networks = ids
  end)
  local groups = storage.groups[destination.index] or {}
  storage.groups[destination.index] = groups
  for name, group in pairs(storage.groups[source.index] or {}) do groups[name] = groups[name] or group end
  storage.groups[source.index], storage.networks[source.index] = nil, nil
end

-- The networks of a line. It follows its stop, unless it has its own.
function networks.of(stop, line) return line.networks or stop.networks end

-- If these sets have a network in common. An empty set has all of them. The third set may be left out.
function networks.meet(a, b, c)
  c = c or {}
  if not next(a) then a, c = c, a end
  if not next(b) then b, c = c, b end
  if not next(a) then a, b = b, a end
  if not next(a) then return true end
  local no_b, no_c = not next(b), not next(c)
  for id in pairs(a) do
    if (no_b or b[id]) and (no_c or c[id]) then return true end
  end
  return false
end

-- The networks of a set as text, or of two sets only what they have in common.
function networks.names(force, ids, other)
  local names = {}
  if not next(ids) then ids, other = other or ids, nil end
  if not next(ids) then return { "waybill.all-networks" } end
  for _, network in pairs(networks.all(force)) do
    if ids[network.id] and (not other or not next(other) or other[network.id]) then names[#names + 1] = network.name end
  end
  return table.concat(names, " + ")
end

return networks
