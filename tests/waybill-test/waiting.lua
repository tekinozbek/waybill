-- The waiting run: idle trains that wait at a station and make room for others, trains that are served at a depot, what
-- fits where, and what the wire points say then.
local T = require("trips")
local GREEN = defines.wire_connector_id.circuit_green
local NORTH, SOUTH = defines.direction.north, defines.direction.south
local WAIT = 200

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function put(name, x, y, direction)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function join(a, b) a.get_wire_connector(GREEN, true).connect_to(b.get_wire_connector(GREEN, true)) end
  local function trip(train) return train and hook("trip", train) end
  local function errand(train) return hook("errand", train) end
  local function record(train) return hook("record", train) end

  -- What a point says, as text.
  local function says(stop, place)
    local list = {}
    for _, signal in pairs(hook("stop", stop).points[place].entity.get_signals(GREEN) or {}) do list[#list + 1] = signal.signal.name .. "=" .. signal.count end
    table.sort(list)
    return table.concat(list, " ")
  end
  local function wire_all(stop, x)
    hook("points", stop)
    for place, point in pairs(hook("stop", stop).points) do join(point.entity, put("small-electric-pole", x, point.entity.position.y + 0.5)) end
    hook("points", stop)
  end

  -- A station in the middle, where an idle train stands. The other train is south of it, next to the provider.
  local function two(index, name)
    local track = T.track(index, true)
    track.other = hook("call", "networks", "make", game.forces.player, "Other " .. index).id
    track.bottom_chest.insert({ name = "iron-plate", count = 4000 })
    hook("set", track.bottom, { networks = { [track.other] = true }, lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    hook("call", "stops", "set_kind", track.top, "depot")
    hook("set", track.top, { length = 4, networks = { [track.network] = true } })
    track.top.trains_limit = 0
    track.middle = T.halfway(track, "station", -25)
    track.middle.backer_name = "Middle " .. index
    track.middle.trains_limit = 1
    hook("set", track.middle, { networks = { [track.network] = true, [track.other] = true } })
    local chest = put("steel-chest", track.middle.position.x + 1.5, -25)
    chest.get_wire_connector(defines.wire_connector_id.circuit_red, true).connect_to(track.middle.get_wire_connector(defines.wire_connector_id.circuit_red, true))
    track.idle = T.train(track.x, 4)
    track.idle.get_schedule().add_record({ station = track.middle.backer_name, wait_conditions = { { type = "time", ticks = 60000 } } })
    hook("join", track.idle, { [track.network] = true })
    track.idle.manual_mode = false
    t[name] = track
    return track
  end
  local function ask(track, ids, at)
    track.train = T.train(track.x, at)
    hook("join", track.train, { [track.other] = true })
    track.train.manual_mode = false
    hook("set", track.middle, { lines = { { id = 1, way = "request", item = "iron-plate", room = 1000, smallest = 1000, hold = 0, networks = ids } } })
  end

  local function fits()
    local function at(size, stop, back) return hook("call", "trains", "fits", { size = size, front = true, back = back or false }, stop) end
    local depot, fuel = { kind = "depot", size = "LC", length = 8 }, { kind = "fuel", size = "LLCC" }
    same("a depot takes any train up to its length", { at("LLCCCCCC", depot), at("LFFFFCCL", depot, true), at("LC", depot), at("LCCCCCCCC", depot) }, { true, true, true, false })
    same("at a fuel stop, wagons can stand anywhere", { at("LC", fuel), at("LFFF", fuel), at("LLC", fuel) }, { true, true, true })
    same("but not locomotives", { at("LLL", fuel), at("LCL", fuel), at("LCCL", { kind = "fuel", size = "LCCL" }, true), at("LCCCC", fuel) }, { false, false, true, false })
    same("at a station, wagons need their own place", { at("LC", { kind = "station", size = "LLC" }), at("LLC", { kind = "station", size = "LLC" }) }, { false, true })
  end

  local function build()
    fits()
    -- 1. Without a free depot, a train stays where it unloaded, and takes its next trip from there.
    local stay = T.track(0)
    t.stay = stay
    stay.hold_unloading = true
    stay.top_chest.insert({ name = "iron-plate", count = 4000 })
    T.lines(stay, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(stay, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    stay.depot = T.halfway(stay, "depot", 10)
    stay.depot.trains_limit = 0
    wire_all(stay.bottom, stay.x - 3.5)
    -- 2. and 3. Two trains.
    two(2, "room")
    two(4, "first")
    two(6, "queue")
    -- 4. A train is served at a depot.
    local depot = T.track(8)
    t.depot = depot
    depot.top_chest.insert({ name = "iron-plate", count = 4000 })
    T.lines(depot, "top", { { way = "provide", item = "iron-plate" } })
    depot.stop = T.halfway(depot, "depot", -25)
    depot.stop.trains_limit = nil -- a stop gets the limit of others with its name
    wire_all(depot.stop, depot.x + 3.5)
    -- 5. A requester chest takes only the items from a point.
    local chest = T.track(10)
    t.chest = chest
    chest.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(chest, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(chest, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    hook("points", chest.top)
    local point = hook("stop", chest.top).points[2].entity
    chest.box = put("requester-chest", chest.x + 3.5, point.position.y)
    join(point, chest.box)
    local control = chest.box.get_or_create_control_behavior()
    control.read_contents, control.set_requests = false, true
    hook("points", chest.top)
  end

  return function(tick)
    if tick == 1 then T.build_ground(true) return build() end
    if tick < 2 then return end
    T.work(t.stay)

    local stay = t.stay
    once("unloading", trip(stay.train) and trip(stay.train).stage == "unloading")
    if later("unloading", 40) then
      same("while a train unloads, the points say what is in it", { says(stay.bottom, 1), says(stay.bottom, 3) }, { "signal-L=1", "iron-plate=-1000 signal-C=1" })
      stay.hold_unloading = nil
    end
    once("stay", seen.unloading and not trip(stay.train))
    if later("stay", 3 * WAIT) then
      same("without a free depot, a train stays where it unloaded", { errand(stay.train), record(stay.train).stuck, hook("call", "trains", "is_at", stay.train, stay.bottom), says(stay.bottom, 3) }, { nil, true, true, "signal-C=1" })
      stay.bottom_chest.clear_items_inside()
    end
    once("stay again", seen.stay and tick > seen.stay + 3 * WAIT and trip(stay.train), function()
      stay.bottom_chest.insert({ name = "iron-plate", count = 1000 })
      stay.depot.trains_limit = nil
    end)
    once("stay leaves", seen["stay again"] and errand(stay.train) and errand(stay.train).kind == "depot")

    local room = t.room
    for _, name in pairs({ "room", "first", "queue" }) do
      local track = t[name]
      once(name .. " comes", track.idle.station == track.middle and track.idle.speed == 0, function()
        -- It has nothing to do any more.
        hook("call", "errands", "arrive", track.middle, track.idle)
        track.idle.get_schedule().clear_records()
        track.idle.manual_mode = false
      end)
      once(name, later(name .. " comes", 3 * WAIT), function()
        same(name .. ": it stays, because no depot is free", { errand(track.idle), record(track.idle).stuck, track.idle.manual_mode }, { nil, true, false })
        ask(track, name == "first" and { [track.network] = true } or { [track.other] = true }, name == "first" and 20 or 45) -- not at the provider for "first"
        if name == "first" then
          hook("join", track.train, { [track.network] = true })
          hook("set", track.bottom, { networks = {} })
        end
      end)
    end
    if later("room", 3 * WAIT) then
      same("no train comes if the idle one has nowhere to go", { trip(room.train), trip(room.idle), say(room.middle) }, { nil, nil, "waiting waybill.in-the-way" })
      room.top.trains_limit = nil
    end
    once("room made", seen.room and trip(room.train), function()
      same("it leaves for a depot when another train gets the trip", { errand(room.idle).kind, errand(room.idle).stop == room.top, room.middle.trains_limit }, { "depot", true, 1 })
    end)
    once("room gone", seen["room made"] and room.idle.station == room.top)
    once("room loads", trip(room.train) and trip(room.train).stage == "loading", function() room.train.insert({ name = "iron-plate", count = 1000 }) end)
    once("room arrives", trip(room.train) and trip(room.train).stage == "unloading")

    once("first goes", trip(t.first.idle) or trip(t.first.train), function()
      same("the train that stands there goes first", { trip(t.first.idle) ~= nil, trip(t.first.train) }, { true, nil })
    end)

    -- A second train was on its way before the first was idle.
    if later("queue", WAIT) then
      local load = { { item = "iron-plate", amount = 1000, line = 1, from_wires = {}, to_wires = {} } }
      hook("call", "trips", "start", t.queue.train, t.queue.bottom, t.queue.middle, load)
    end
    if later("queue", 3 * WAIT) then
      local found
      for _, row in pairs(hook("call", "overview", "problems", game.forces.player)) do if row.train == t.queue.idle.id then found = row.text[1] end end
      same("the overview shows a train that is in the way", { record(t.queue.idle).stuck, found }, { true, "waybill.in-the-way" })
    end

    local depot = t.depot
    once("depot", depot.train.station == depot.stop, function()
      T.lines(depot, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
      T.fuel(depot.train, 60)
    end)
    if seen.depot and tick < seen.depot + 1000 and tick % 100 == 0 then for _, mover in pairs(depot.train.locomotives.front_movers) do mover.insert({ name = "coal", count = 1 }) end end
    if later("depot", 990) then
      same("no trip while it gets fuel", { trip(depot.train), hook("call", "trains", "not_free", record(depot.train)), says(depot.stop, 2) }, { nil, "settling", "signal-C=1" })
      same("the point says how much", says(depot.stop, 1), "coal=-" .. depot.train.carriages[1].burner.inventory.get_item_count("coal") .. " signal-L=1")
    end
    once("depot trip", trip(depot.train), function() same("5 seconds after that, it goes", { tick >= seen.depot + 1200, tick <= seen.depot + 1500 }, { true, true }) end)

    local chest = t.chest
    once("chest", trip(chest.train) and trip(chest.train).stage == "loading")
    if later("chest", 60) then
      local wants = {}
      for _, filter in pairs(chest.box.get_requester_point().filters or {}) do wants[#wants + 1] = filter.name .. "=" .. filter.count end
      same("a requester chest asks for what the wagon needs, and nothing else", wants, { "iron-plate=1000" })
    end

    if tick == 4990 then
      for _, name in ipairs({ "unloading", "stay", "stay again", "stay leaves", "room", "room made", "room gone", "room arrives", "first goes", "queue", "depot", "depot trip", "chest" }) do
        same("step " .. name .. " was reached", seen[name] ~= nil, true)
      end
      test.finish("waiting")
    end
  end
end
