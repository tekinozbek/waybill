-- The parked run: two trains with one depot, and trains that belong to the player: in manual mode, with a
-- schedule of their own, or without wagons. Also a platform with a stop at each end in a blueprint, and a stop that is
-- set to "Not used" with a train on it.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local NORTH, SOUTH = defines.direction.north, defines.direction.south

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function put(name, x, y, direction, surface)
    return assert(game.surfaces[surface or "trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function join(a, b, color) a.get_wire_connector(color, true).connect_to(b.get_wire_connector(color, true)) end
  local function trip(train) return hook("trip", train) end
  local function errand(train) return hook("errand", train) end
  local function record(train) return hook("record", train) end

  -- A station in the middle where a train stands, a depot north of it, and a provider south of it.
  local function middle(index, name)
    local track = T.track(index, true)
    t[name] = track
    track.other = hook("call", "networks", "make", game.forces.player, "Other " .. index).id
    track.bottom_chest.insert({ name = "iron-plate", count = 4000 })
    hook("set", track.bottom, { networks = { [track.other] = true }, lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    hook("call", "stops", "set_kind", track.top, "depot")
    hook("set", track.top, { length = 4, networks = { [track.network] = true } })
    track.top.trains_limit = 0
    track.middle = T.halfway(track, "station", -25)
    track.middle.backer_name = "Middle " .. index
    hook("set", track.middle, { networks = { [track.network] = true, [track.other] = true } })
    join(put("steel-chest", track.middle.position.x + 1.5, -25), track.middle, RED)
    return track
  end
  local function idle(track)
    track.idle = T.train(track.x, 4)
    track.idle.get_schedule().add_record({ station = track.middle.backer_name, wait_conditions = { { type = "time", ticks = 60000 } } })
    hook("join", track.idle, { [track.network] = true })
    track.idle.manual_mode = false
  end
  local function lone(track)
    local locomotive = put("locomotive", track.x, 4, NORTH)
    locomotive.insert({ name = "rocket-fuel", count = 20 })
    track.idle = locomotive.train
    for _, station in pairs({ track.middle.backer_name, track.bottom.backer_name }) do
      track.idle.get_schedule().add_record({ station = station, wait_conditions = { { type = "time", ticks = 60000 } } })
    end
    hook("join", track.idle, { [track.network] = true })
    track.idle.manual_mode = false
  end
  -- Now another train could go to the middle, and the first one could go to the depot.
  local function ask(track)
    track.top.trains_limit = nil
    track.train = T.train(track.x, 45)
    hook("join", track.train, { [track.other] = true })
    track.train.manual_mode = false
    hook("set", track.middle, { lines = { { id = 1, way = "request", item = "iron-plate", room = 1000, smallest = 1000, hold = 0 } } })
  end

  -- What the points of a stop have on their wires.
  local function wires(stop)
    local list = {}
    for place = 1, 4 do
      for name, color in pairs({ red = RED, green = GREEN }) do
        for _, wire in pairs(hook("stop", stop).points[place].entity.get_wire_connector(color, true).real_connections) do list[#list + 1] = place .. name .. " " .. wire.target.owner.name end
      end
    end
    table.sort(list)
    return table.concat(list, ", ")
  end
  local function stops_near(x)
    local list = {}
    for _, stop in pairs(game.surfaces["platform"].find_entities_filtered({ type = "train-stop", area = { { x - 20, -60 }, { x + 20, 60 } } })) do list[stop.direction == NORTH and 1 or 2] = stop end
    return list
  end
  local function revive(direction)
    for _, ghost in pairs(game.surfaces["platform"].find_entities_filtered({ type = "entity-ghost", direction = direction })) do if ghost.valid then ghost.silent_revive({ raise_revive = true }) end end
  end
  local WIRES = { "2green small-electric-pole", "3red medium-electric-pole" }

  local function platform()
    local s = game.create_surface("platform", { width = 400, height = 200, default_enable_all_autoplace_controls = false })
    s.request_to_generate_chunks({ 0, 0 }, 7)
    s.force_generate_chunk_requests()
    local tiles = {}
    for x = -60, 150 do for y = -60, 60 do tiles[#tiles + 1] = { name = "landfill", position = { x, y } } end end
    s.set_tiles(tiles)
    for _, entity in pairs(s.find_entities()) do entity.destroy() end
    for y = -5, 39, 2 do put("straight-rail", 1, y, NORTH, "platform") end
    t.ends = { put("train-stop", 3, 1, NORTH, "platform"), (put("train-stop", -1, 27, SOUTH, "platform")) }
    for _, stop in pairs(t.ends) do
      hook("call", "stops", "set_kind", stop, "station")
      hook("set", stop, { size = "LCCL" })
      hook("points", stop)
    end
    -- Both wires go away from their stops, so these two points face the other way.
    local points = { hook("stop", t.ends[1]).points[2].entity, hook("stop", t.ends[2]).points[3].entity }
    join(points[1], put("small-electric-pole", -3.5, points[1].position.y, NORTH, "platform"), GREEN)
    join(points[2], put("medium-electric-pole", 5.5, points[2].position.y, NORTH, "platform"), RED)
    for _, stop in pairs(t.ends) do hook("points", stop) end
    same("both stops have a wire", { wires(t.ends[1]), wires(t.ends[2]) }, WIRES)
    t.inventory = game.create_inventory(1)
    t.inventory[1].set_stack("blueprint")
    local map = t.inventory[1].create_blueprint({ surface = s, force = "player", area = { { -10, -10 }, { 10, 45 } } })
    hook("call", "copies", "mark", t.inventory[1], map)
    t.inventory[1].build_blueprint({ surface = s, force = "player", position = { 80, 0 }, direction = NORTH, raise_built = true })
  end

  local function build()
    -- 1. A depot, and a train that the player switches to manual mode there.
    local two = T.track(0)
    t.two = two
    two.depot = T.halfway(two, "depot", -25)
    -- 2. The player gives a train at a depot stops of its own, or switches one to manual mode at a station.
    t.own = T.track(4)
    t.own.depot = T.halfway(t.own, "depot", -25)
    idle(middle(2, "manual"))
    -- 3. Locomotives without wagons.
    lone(middle(6, "lone"))
    lone(middle(8, "lone_manual"))
    platform()
    -- 4. A stop isn't used any more.
    local unused = T.track(10)
    t.unused = unused
    unused.stop = T.halfway(unused, "depot", -25)
    hook("points", unused.stop)
    unused.point = hook("stop", unused.stop).points[1].entity
    join(unused.point, put("small-electric-pole", unused.x + 3.5, unused.point.position.y), GREEN)
    hook("points", unused.stop)
  end

  return function(tick)
    if tick == 1 then T.build_ground(true) return build() end
    if tick < 2 then return end

    local two = t.two
    once("two", two.train.station == two.depot and two.train.speed == 0, function()
      two.train.manual_mode = true
      two.train.get_schedule().clear_records()
      two.second = T.train(two.x, 45)
      hook("join", two.second, { [two.network] = true })
      two.second.manual_mode = false
    end)
    if later("two", 600) then
      same("a second train doesn't come to a depot that is taken", { errand(two.second), record(two.second).stuck, two.second.speed }, { nil, true, 0 })
      same("and the first one stays", { errand(two.train), two.train.manual_mode, hook("call", "trains", "is_at", two.train, two.depot) }, { nil, true, true })
    end
    local own = t.own
    once("own", own.train.station == own.depot and own.train.speed == 0, function()
      own.train.get_schedule().add_record({ station = own.bottom.backer_name, wait_conditions = { { type = "time", ticks = 60000 } } })
    end)
    if later("own", 900) then
      same("a train follows the schedule that the player gave it", { errand(own.train), own.train.station == own.bottom, #own.train.get_schedule().get_records() }, { nil, true, 1 })
    end

    for _, name in pairs({ "manual", "lone", "lone_manual" }) do
      local track = t[name]
      once(name, track.idle.station == track.middle and track.idle.speed == 0, function()
        if name ~= "lone" then track.idle.manual_mode = true end
        if name == "manual" then track.idle.get_schedule().clear_records() end
        ask(track)
      end)
    end
    if later("manual", 500) then
      local track = t.manual
      same("a train in manual mode stays", { track.idle.manual_mode, hook("call", "trains", "is_at", track.idle, track.middle) }, { true, true })
      same("no other train comes, and the line says why", { trip(track.train), say(track.middle) }, { nil, "waiting waybill.in-the-way-manual" })
      track.idle.manual_mode = false
    end
    once("manual goes on", later("manual", 1100), function()
      same("in automatic mode it makes room", { errand(t.manual.idle).kind, trip(t.manual.train) ~= nil }, { "depot", true })
    end)
    for name, manual in pairs({ lone = false, lone_manual = true }) do
      if later(name, 900) then
        local track = t[name]
        same(name .. ": a locomotive without wagons stays", { track.idle.manual_mode, errand(track.idle), hook("call", "trains", "is_at", track.idle, track.middle), #track.idle.get_schedule().get_records() }, { manual, nil, true, 2 })
      end
    end

    if tick == 20 or tick == 100 then revive() end
    if tick == 700 then
      local copy = stops_near(80)
      same("each stop of a platform gets its own wires from a blueprint", { wires(copy[1]), wires(copy[2]) }, WIRES)
      game.forces.player.create_ghost_on_entity_death = true
      copy[1].die()
      copy[2].die()
    end
    -- One stop is there before the other.
    if tick == 760 then revive(SOUTH) end
    if tick == 1000 then revive() end
    if tick == 1300 then
      local copy = stops_near(80)
      same("and when they are built again", { wires(copy[1]), wires(copy[2]) }, WIRES)
    end

    local unused = t.unused
    local function signal() return unused.point.get_signal({ type = "virtual", name = "signal-L" }, GREEN) end
    once("parked", unused.train.station == unused.stop)
    if later("parked", 100) then
      same("a wire point says what stands there", signal(), 1)
      hook("call", "stops", "set_kind", unused.stop)
    end
    if later("parked", 200) then same("but not at a stop that isn't used", { unused.point.valid, signal() }, { true, 0 }) end

    if tick == 2990 then
      for _, name in ipairs({ "two", "manual goes on", "own", "lone", "lone_manual", "parked" }) do same("step " .. name .. " was reached", seen[name] ~= nil, true) end
      test.finish("parked")
    end
  end
end
