-- The fleet run: how trains are used well. Which train gets a trip, when idle trains refuel, and where they wait.
local T = require("trips")
local NORTH, EAST, SOUTH, WEST = defines.direction.north, defines.direction.east, defines.direction.south, defines.direction.west
local RED = defines.wire_connector_id.circuit_red

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local cases, tracks = {}, 0
  local function trip(train) return hook("trip", train) end
  local function errand(train) return hook("errand", train) end
  local function put(name, x, y, direction)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  -- A train with locomotives at both ends. "way" is the direction of its front.
  local function train_of(names, x, y, way, networks)
    local dx, dy = way == EAST and 1 or way == WEST and -1 or 0, way == SOUTH and 1 or way == NORTH and -1 or 0
    local cars = {}
    for i, name in ipairs(names) do
      local away = -(i - 1) * 7
      cars[i] = put(name, x + dx * away, y + dy * away, i == #names and (way + 8) % 16 or way)
      if name == "locomotive" then cars[i].insert({ name = "rocket-fuel", count = 30 }) end
    end
    local train = cars[1].train
    assert(#train.carriages == #names, "the train isn't coupled")
    hook("join", train, networks)
    return train
  end
  local SHORT, LONG = { "locomotive", "cargo-wagon", "locomotive" }, { "locomotive", "cargo-wagon", "cargo-wagon", "locomotive" }
  local function next_track()
    tracks = tracks + 1
    return T.track(tracks - 1, true)
  end
  local function iron(track, amount, room, more)
    track.top_chest.insert({ name = "iron-plate", count = amount })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    local line = { way = "request", item = "iron-plate", room = room }
    for key, value in pairs(more or {}) do line[key] = value end
    T.lines(track, "bottom", { line })
  end
  -- A stop with a chest, on any track. "side" is the direction that its trains go.
  local function stop_at(name, kind, x, y, side, networks, size)
    local stop = put("train-stop", x, y, side)
    stop.backer_name = name
    hook("call", "stops", "set_kind", stop, kind)
    hook("set", stop, { size = size or "LCCL", length = 4, networks = networks })
    return stop
  end
  local function chest_at(stop, dx, dy)
    local chest = put("steel-chest", stop.position.x + dx, stop.position.y + dy)
    chest.get_wire_connector(RED, true).connect_to(stop.get_wire_connector(RED, true))
    return chest
  end
  local function network(name) return { [hook("call", "networks", "make", game.forces.player, name).id] = true } end

  -- Two trains can carry the same load. The smaller one goes, although the bigger one is closer.
  cases[#cases + 1] = function()
    local track = next_track()
    iron(track, 1000, 1000)
    local ids = { [track.network] = true }
    local long, short = train_of(LONG, track.x, -20, NORTH, ids), train_of(SHORT, track.x, 20, NORTH, ids)
    return function(tick)
      if tick == 100 then long.manual_mode, short.manual_mode = false, false end
      if tick == 400 then same("the smallest train that can carry the load goes", { trip(long), trip(short) ~= nil }, { nil, true }) end
    end
  end
  cases[#cases + 1] = function()
    local track = next_track()
    iron(track, 4800, 20000)
    local more = put("steel-chest", track.top.position.x + 2.5, track.top.position.y)
    more.insert({ name = "iron-plate", count = 4800 })
    more.get_wire_connector(RED, true).connect_to(track.top_chest.get_wire_connector(RED, true))
    local ids = { [track.network] = true }
    local short, long = train_of(SHORT, track.x, -20, NORTH, ids), train_of(LONG, track.x, 20, NORTH, ids)
    return function(tick)
      if tick == 100 then long.manual_mode, short.manual_mode = false, false end
      -- The stock is enough for only one of them.
      if tick == 400 then same("a bigger load still comes first", { trip(short), trip(long) and trip(long).load[1].amount }, { nil, 8000 }) end
    end
  end

  local run = {}
  return function(tick)
    if tick == 1 then
      T.build_ground(true)
      for i, case in ipairs(cases) do run[i] = case() end
      return
    end
    for _, case in ipairs(run) do case(tick) end
    if tick == 6000 then test.finish("fleet") end
  end
end
