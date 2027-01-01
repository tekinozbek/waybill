-- Real trains on real tracks. Each track is a straight line with a stop at both ends, and its train has
-- locomotives both ways: 1L 2C 1L. "Top" is at the north end and "Bottom" at the south end.
local T = {}

local HOOK = "waybill-test-hook"
local function hook(...) return remote.call(HOOK, ...) end
local RED = defines.wire_connector_id.circuit_red
local END = 60 -- half the length of a track

local function surface() return game.surfaces["trips"] end
local function put(name, x, y, direction, more)
  local data = { name = name, position = { x, y }, direction = direction, force = "player" }
  for key, value in pairs(more or {}) do data[key] = value end
  return assert(surface().create_entity(data), "can't build " .. name .. " at " .. x .. ", " .. y)
end

-- There is room for the tracks 0 to 10, or up to 18 on wide ground.
function T.build_ground(wide)
  local s = game.create_surface("trips", { width = 800, height = 200, default_enable_all_autoplace_controls = false })
  local tiles = {}
  for x = -20, wide and 385 or 219 do for y = -80, 79 do tiles[#tiles + 1] = { name = "landfill", position = { x, y } } end end
  s.request_to_generate_chunks({ wide and 180 or 100, 0 }, wide and 12 or 7)
  s.force_generate_chunk_requests()
  s.set_tiles(tiles)
  s.destroy_decoratives({})
  for _, entity in pairs(s.find_entities()) do entity.destroy() end
end

local function chest_at(stop)
  local chest = put("steel-chest", stop.position.x + 1.5 * (stop.direction == defines.direction.north and 1 or -1), stop.position.y)
  chest.get_wire_connector(RED, true).connect_to(stop.get_wire_connector(RED, true))
  return chest
end

function T.train(x, y, wagon, second)
  local cars = {}
  wagon = wagon or "cargo-wagon"
  local names = { "locomotive", wagon, second or wagon, "locomotive" }
  for i, name in ipairs(names) do
    cars[i] = put(name, x, y - 10.5 + (i - 1) * 7, i == 4 and defines.direction.south or defines.direction.north)
    if name == "locomotive" then cars[i].insert({ name = "rocket-fuel", count = 20 }) end
  end
  local train = cars[1].train
  assert(#train.carriages == 4, "the train isn't coupled")
  return train
end

-- A track with both stops, their chests, a network of its own and a train.
function T.track(index, no_train)
  local x = index * 20 + 1
  for y = -END - 3, END + 3, 2 do put("straight-rail", x, y, defines.direction.north) end
  local track = { x = x }
  track.top = put("train-stop", x + 2, -END + 1, defines.direction.north)
  track.bottom = put("train-stop", x - 2, END - 1, defines.direction.south)
  track.top.backer_name, track.bottom.backer_name = "Top " .. index, "Bottom " .. index
  track.top_chest, track.bottom_chest = chest_at(track.top), chest_at(track.bottom)
  track.network = hook("call", "networks", "make", game.forces.player, "Track " .. index).id
  for _, stop in pairs({ track.top, track.bottom }) do
    hook("call", "stops", "set_kind", stop, "station")
    hook("set", stop, { size = "LCCL" })
  end
  if not no_train then
    track.train = T.train(x, 0)
    T.join(track)
  end
  return track
end

-- A stop halfway, for trains that go north or south.
function T.halfway(track, kind, y, south)
  local stop = put("train-stop", track.x + (south and -2 or 2), y, south and defines.direction.south or defines.direction.north)
  stop.backer_name = "Halfway"
  hook("call", "stops", "set_kind", stop, kind)
  hook("set", stop, { size = "LCCL", length = 4 })
  if kind == "fuel" then
    put("electric-energy-interface", track.x + 5, y + 10)
    put("substation", track.x + 5, y + 6)
    put("substation", track.x + 5, y + 22)
    -- One inserter for each locomotive.
    for _, d in pairs({ 4, 25 }) do
      local x = track.x + 1.5
      put("bulk-inserter", x, y + d + 0.5, defines.direction.east)
      put("steel-chest", x + 1, y + d + 0.5).insert({ name = "coal", count = 1000 })
    end
  end
  return stop
end

function T.fuel(train, count)
  for _, movers in pairs(train.locomotives) do
    for _, locomotive in pairs(movers) do
      locomotive.burner.inventory.clear()
      locomotive.insert({ name = "coal", count = count })
    end
  end
end

function T.join(track)
  hook("join", track.train, { [track.network] = true })
  track.train.manual_mode = false
end

-- Most tests want less than a full train, so they get a smallest load. With "full", a line has none.
function T.lines(track, stop, lines)
  for id, line in ipairs(lines) do
    if line.way == "request" and line.item and not line.smallest and not line.full and (line.room or 0) < 4000 then line.smallest = math.max(1, line.room - line.room % 100) end
    line.full = nil
    line.id, line.hold, line.room = id, line.hold or 0, line.room or 0
    line.networks = line.networks or { [track.network] = true }
  end
  hook("set", track[stop], { lines = lines })
end

-- The mod writes better quality as "iron-plate/rare".
function T.item(key)
  local name, quality = key:match("^(.-)/(.+)$")
  return { name = name or key, quality = quality or "normal" }
end
local function some(key, count)
  local stack = T.item(key)
  stack.count = count
  return stack
end

-- Loads or unloads by hand: moves items between a chest and the train while it stands at the stop.
function T.work(track)
  local trip = hook("trip", track.train)
  if not trip then return end
  local at = track.train.station
  if at ~= track.top and at ~= track.bottom then return end
  local chest = at == track.top and track.top_chest or track.bottom_chest
  if trip.stage == "loading" and at == trip.from then
    for _, part in ipairs(trip.load) do
      local want = math.min(400, part.amount - track.train.get_item_count(T.item(part.item)), chest.get_item_count(T.item(part.item)))
      -- The wagons may not take it.
      local moved = want > 0 and track.train.insert(some(part.item, want)) or 0
      if moved > 0 then chest.remove_item(some(part.item, moved)) end
    end
  elseif trip.stage == "unloading" and at == trip.to and not track.hold_unloading then
    for _, part in ipairs(trip.load) do
      local have = math.min(400, track.train.get_item_count(T.item(part.item)))
      local moved = have > 0 and chest.insert(some(part.item, have)) or 0
      if moved > 0 then track.train.remove_item(some(part.item, moved)) end
    end
  end
end

return T
