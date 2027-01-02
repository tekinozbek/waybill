-- The fleet run: how trains are used well. Which train gets a trip, when idle trains refuel, and where they wait.
local T = require("trips")
local NORTH, EAST, SOUTH, WEST = defines.direction.north, defines.direction.east, defines.direction.south, defines.direction.west
local RED = defines.wire_connector_id.circuit_red

-- The ground has no room for all tracks, so there are five runs. "stores" has the cleanup stops and the buffers, "fair" has
-- stops and trains that share something, and "waits" has stations that wait while a buffer or another train could go.
-- "shares" has items that fill a train together, and loads from buffers.
return function(test, part)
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
  local function next_track_index()
    tracks = tracks + 1
    return tracks - 1
  end
  local function next_track()
    return T.track(next_track_index(), true)
  end
  local function iron(track, amount, room, more)
    track.top_chest.insert({ name = "iron-plate", count = amount })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    local line = { way = "request", item = "iron-plate", room = room, smallest = T.smallest(room) }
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

  -- A depot or a fuel stop on a track, only for its own trains.
  local function halfway(track, kind, y, south)
    local stop = T.halfway(track, kind, y, south)
    stop.backer_name = kind .. " " .. track.x
    hook("set", stop, { networks = { [track.network] = true } })
    return stop
  end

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

  -- The track goes around a long bend. The train next to the provider on the map has the longer way.
  cases[#cases + 1] = function()
    local ids = network("Bend")
    local surface = game.surfaces["trips"]
    local x = 361
    local rail = nil
    for y = 77, -41, -2 do rail = put("straight-rail", x, y, NORTH) end
    -- Half a circle to the left, and back down.
    local head = rail.get_rail_end(defines.rail_direction.front)
    if head.location.position.y > rail.position.y then head.flip_direction() end
    local function go_on(pick)
      local best
      for _, option in pairs(head.get_rail_extensions("rail")) do if not best or pick(option.goal, best.goal) then best = option end end
      local new = assert(surface.create_entity({ name = best.name, position = best.position, direction = best.direction, force = "player" }), "no rail")
      for _, side in pairs({ defines.rail_direction.front, defines.rail_direction.back }) do
        local other = new.get_rail_end(side)
        local at = other.location.position
        if at.x == best.goal.position.x and at.y == best.goal.position.y then head = other end
      end
    end
    local function left(a, b) return (a.direction - head.location.direction + 8) % 16 < (b.direction - head.location.direction + 8) % 16 end
    local turns = 0
    while head.location.direction ~= SOUTH and turns < 20 do
      go_on(left)
      turns = turns + 1
    end
    assert(head.location.direction == SOUTH, "no bend")
    local function straight(a) return a.direction == SOUTH and a.position.x == head.location.position.x end
    while head.location.position.y < 70 do go_on(straight) end
    local west = head.location.position.x
    -- The provider is at the south end of the first leg, and the other stop is further north there.
    local from = stop_at("Bend from", "station", x - 2, 75, SOUTH, ids)
    local to = stop_at("Bend to", "station", x + 2, -38, NORTH, ids)
    chest_at(from, -1.5, 0).insert({ name = "iron-plate", count = 1000 })
    chest_at(to, 1.5, 0)
    hook("set", from, { lines = { { id = 1, way = "provide", item = "iron-plate", hold = 0, room = 0 } } })
    local near, far = train_of(LONG, west, 40, NORTH, ids), train_of(LONG, x, 0, NORTH, ids)
    return function(tick)
      if tick == 2 then
        local a, b = hook("call", "trains", "way_to", near, from), hook("call", "trains", "way_to", far, from)
        same("the way on the track is longer for the train that is closer on the map", a and b and a > b + 100, true)
      end
      if tick == 100 then near.manual_mode, far.manual_mode = false, false end
      if tick == 300 then hook("set", to, { lines = { { id = 1, way = "request", item = "iron-plate", room = 1000, smallest = 1000, hold = 0 } } }) end
      if tick == 600 then same("the train with the shorter way goes", { trip(near), trip(far) ~= nil }, { nil, true }) end
    end
  end

  -- An idle train with less than half of its fuel refuels, and then waits at its depot. 150 pieces of coal fit in.
  cases[#cases + 1] = function()
    local track = T.track(next_track_index())
    T.fuel(track.train, 60)
    local fuel, depot = halfway(track, "fuel", -35), halfway(track, "depot", 30, true)
    local seen = {}
    return function(tick)
      local now = errand(track.train)
      if now and now.kind == "fuel" and not seen.fuel then
        seen.fuel = true
        same("an idle train refuels early", { now.stop == fuel, now.early, hook("record", track.train).thirsty }, { true, true, nil })
        same("and it says why", hook("call", "errands", "describe", track.train.id)[1], "waybill.errand-fuel-early")
        same("it is still free on its way", hook("call", "trains", "not_free", hook("record", track.train)), nil)
      end
      if seen.fuel and not seen.there and track.train.station == fuel then
        seen.there = true
        same("but not while it gets fuel", hook("call", "trains", "not_free", hook("record", track.train)), "fuel")
      end
      if seen.there and now and now.kind == "depot" and not seen.depot then
        seen.depot = true
        same("then it is full", hook("call", "errands", "fuel", track.train) > 0.9, true)
      end
      if tick == 5900 then same("then it waits at the depot", { seen.depot, track.train.station == depot }, { true, true }) end
    end
  end
  -- More than half, or no depot to go to.
  cases[#cases + 1] = function()
    local more, alone = T.track(next_track_index()), T.track(next_track_index())
    T.fuel(more.train, 90)
    T.fuel(alone.train, 60)
    halfway(more, "fuel", -35)
    halfway(more, "depot", 30, true)
    halfway(alone, "fuel", -35)
    local wrong = {}
    return function(tick)
      for name, track in pairs({ more = more, alone = alone }) do
        local now = errand(track.train)
        if now and now.kind == "fuel" then wrong[name] = true end
      end
      if tick == 2000 then same("more than half is enough, and a train without a depot stays away", wrong, {}) end
    end
  end
  -- It gets a trip on its way to the fuel stop.
  cases[#cases + 1] = function()
    local track = T.track(next_track_index())
    T.fuel(track.train, 60)
    halfway(track, "fuel", -35)
    halfway(track, "depot", 30, true)
    local seen = false
    return function(tick)
      local now = errand(track.train)
      if now and now.early and not seen then
        seen = true
        iron(track, 1000, 1000)
        -- So slow that it can't get there before the stop has its turn.
        track.train.speed = 0
      end
      if seen and trip(track.train) and not track.done then
        track.done = true
        same("a train that refuels early takes a trip on its way", errand(track.train), nil)
      end
      if tick == 2000 then same("step early trip was reached", track.done, true) end
    end
  end
  -- A train that is low on fuel waits for the stop, so the other one must not take it, whichever has its turn first.
  for _, first in pairs({ true, false }) do
    cases[#cases + 1] = function()
      local track = next_track()
      local ids, all = { [track.network] = true }, {}
      for i, y in ipairs(first and { -25, 25 } or { 25, -25 }) do all[i] = train_of(LONG, track.x, y, NORTH, ids) end
      local low, half = all[1], all[2]
      T.fuel(low, 30)
      T.fuel(half, 60)
      local fuel = halfway(track, "fuel", -35)
      fuel.trains_limit = 0
      halfway(track, "depot", 20, true)
      halfway(track, "depot", 55, true)
      local early = false
      return function(tick)
        if tick == 100 then low.manual_mode, half.manual_mode = false, false end
        if tick == 800 then fuel.trains_limit = 1 end
        local one, two = errand(low), errand(half)
        early = early or (two and two.kind == "fuel" and not track.low)
        track.low = track.low or (one and one.kind == "fuel")
        if tick == 1400 then same("the one that is low on fuel refuels first", { track.low, early or false }, { true, false }) end
      end
    end
  end

  -- A long track from east to west. One train unloads next to the provider, and the only free one is far away.
  -- With "west", it unloads behind the provider, so nobody else needs the rails there.
  local function nearly_free(y, stock, left, run, start, west)
    local ids = network("Line " .. y)
    for x = -15, 319, 2 do put("straight-rail", x, y, EAST) end
    local line = {
      from = stop_at("Line from " .. y, "station", 101, y - 2, WEST, ids), to = stop_at("Line to " .. y, "station", west and 131 or 31, west and y + 2 or y - 2, west and EAST or WEST, ids),
      other = stop_at("Line other " .. y, "station", west and 71 or 151, y - 2, WEST, ids),
      near = train_of(SHORT, west and 90 or 175, y, WEST, ids), far = train_of(SHORT, 290, y, WEST, ids),
    }
    chest_at(line.from, 0, -1.5).insert({ name = "iron-plate", count = 4800 })
    chest_at(line.other, 0, -1.5)
    local chest = chest_at(line.to, 0, west and 1.5 or -1.5)
    if stock > 0 then chest.insert({ name = "iron-plate", count = stock }) end
    hook("set", line.from, { lines = { { id = 1, way = "provide", item = "iron-plate", hold = 0, room = 0 } } })
    hook("set", line.other, { lines = { { id = 1, way = "request", item = "coal", hold = 0, room = 2000 } } })
    line.near.insert({ name = "coal", count = 2000 })
    return function(tick)
      if tick == (start or 2) then
        line.near.manual_mode, line.far.manual_mode = false, false
        hook("call", "trips", "deliver", line.near, line.other, { { item = "coal", amount = 2000, from_wires = {}, to_wires = { red = true } } })
      end
      local here = trip(line.near) and trip(line.near).stage == "unloading"
      if here and not line.stops and tick % 10 == 0 then line.near.remove_item({ name = "coal", count = 50 }) end
      if here and not line.asked and line.near.get_item_count("coal") <= left then
        line.asked = tick
        hook("set", line.to, { lines = { { id = 1, way = "request", item = "iron-plate", room = 8000, hold = 0 } } })
      end
      if line.asked then run(line, tick - line.asked, tick) end
    end
  end
  cases[#cases + 1] = function()
    return nearly_free(-69, 2400, 300, function(line, since)
      if since == 70 then same("it waits for the train that is nearly free", { trip(line.far), say(line.to) }, { nil, "waiting waybill.train-near" }) end
      if since == 800 then same("the near train brings it", { trip(line.far), trip(line.near) and trip(line.near).from == line.from }, { nil, true }) end
    end)
  end
  cases[#cases + 1] = function()
    return nearly_free(-77, 2400, 300, function(line, since)
      if since >= 30 then line.stops = true end
      if since == 1100 then same("it doesn't wait forever", trip(line.far) and trip(line.far).from == line.from, true) end
    end)
  end
  cases[#cases + 1] = function()
    return nearly_free(69, 0, 300, function(line, since)
      if since == 130 then same("an urgent load doesn't wait", trip(line.far) and trip(line.far).from == line.from, true) end
    end)
  end

  -- Idle trains share the depots by how much their providers are used.
  cases[#cases + 1] = function()
    local y = 77
    local ids = network("Line " .. y)
    for x = -15, 319, 2 do put("straight-rail", x, y, EAST) end
    local provide = { lines = { { id = 1, way = "provide", item = "iron-plate", hold = 0, room = 0 } } }
    for x, count in pairs({ [31] = 3, [201] = 2 }) do
      local stop = stop_at("Busy " .. x, "station", x, y - 2, WEST, ids)
      chest_at(stop, 0, -1.5)
      hook("set", stop, provide)
      for _ = 1, count do hook("call", "errands", "count_use", stop) end
    end
    for _, x in pairs({ 81, 111, 241 }) do stop_at("Wait " .. x, "depot", x, y - 2, WEST, ids) end
    local one, two = train_of(SHORT, 265, y, WEST, ids), train_of(SHORT, 290, y, WEST, ids)
    local went = {}
    return function(tick)
      if tick == 100 then one.manual_mode, two.manual_mode = false, false end
      for _, train in pairs({ one, two }) do
        local now = errand(train)
        if now and not went[train.id] then
          went[train.id] = true
          went[now.stop.backer_name] = true
        end
      end
      if tick == 700 then same("one train for each busy provider", { went["Wait 81"], went["Wait 241"], went["Wait 111"] }, { true, true, nil }) end
    end
  end
  -- The priority comes first, and a station that wasn't used for long doesn't count.
  for name, case in pairs({ busy = { 0, 50, "far" }, priority = { 0, 90, "close" }, old = { 36000 * 8, 50, "close" } }) do
    cases[#cases + 1] = function()
      local track = next_track()
      T.lines(track, "bottom", { { way = "provide", item = "iron-plate" } })
      hook("set", track.bottom, { used = 10, used_at = -case[1] })
      local stops = { close = halfway(track, "depot", 11, true), far = halfway(track, "depot", 41, true) }
      stops.close.train_stop_priority = case[2]
      local train = train_of(SHORT, track.x, -30, NORTH, { [track.network] = true })
      train.manual_mode = false
      return function(tick)
        if tick == 500 then same("the depot for a provider: " .. name, errand(train) and errand(train).stop == stops[case[3]], true) end
      end
    end
  end

  local first_store = #cases + 1
  -- These need long tracks, too.
  cases[#cases + 1] = function()
    return nearly_free(-69, 2400, 1500, function(line, since)
      if since == 70 then same("the idle train goes if it would be there first", trip(line.far) and trip(line.far).from == line.from, true) end
      if since == 71 then hook("setting", "waybill-longest-wait", 0) end
    end)
  end
  cases[#cases + 1] = function()
    return nearly_free(-77, 2400, 300, function(line, since)
      if since == 70 then same("with 0, nothing waits", trip(line.far) and trip(line.far).from == line.from, true) end
      if since == 71 then line.done = true end
    end, 2500)
  end
  -- Cargo that no station takes goes to a cleanup stop.
  local function unload(train, stop)
    if train.station ~= stop then return end
    for _, item in pairs(train.get_contents()) do train.remove_item({ name = item.name, count = math.min(item.count, 50) }) end
  end
  cases[#cases + 1] = function()
    local track = T.track(next_track_index())
    local clean, depot = halfway(track, "cleanup", -35), halfway(track, "depot", 30, true)
    track.train.insert({ name = "wood", count = 1000 })
    local seen = {}
    return function(tick)
      local now = errand(track.train)
      if now and now.kind == "cleanup" and not seen.goes then
        seen.goes = true
        same("a train with cargo that nobody ordered goes to the cleanup stop", now.stop == clean, true)
        same("and gets no trips until then", hook("call", "trains", "not_free", hook("record", track.train)), "cleanup")
      end
      if tick == 100 then
        local pole = put("small-electric-pole", track.x + 3, -30)
        for _, point in pairs(hook("stop", clean).points) do assert(point.entity.get_wire_connector(RED, true).connect_to(pole.get_wire_connector(RED, true), false), "no wire") end
        track.pole = pole
      end
      if track.train.station == clean and not seen.at then seen.at = tick end
      if seen.at and tick == seen.at + 200 then
        local says = {}
        for _, signal in pairs(track.pole.get_signals(RED) or {}) do says[signal.signal.name] = signal.count end
        same("its wire points say what is in the wagons", says, { ["signal-L"] = 2, ["signal-C"] = 2, wood = -1000 })
      end
      if seen.at and tick == seen.at + 1900 then
        same("an alert if nothing moves there", { now and now.late, hook("call", "errands", "describe", track.train.id)[1] }, { true, "waybill.cleanup-alert" })
      end
      if seen.at and tick > seen.at + 1910 then unload(track.train, clean) end
      if now and now.kind == "depot" then seen.depot = #track.train.get_contents() == 0 end
      if tick == 5900 then same("then it is free again", { seen.goes, seen.depot, track.train.station == depot, hook("call", "trains", "not_free", hook("record", track.train)) }, { true, true, true, nil }) end
    end
  end
  -- A station that requests it comes first, then the cleanup stop.
  for _, wanted in pairs({ true, false }) do
    cases[#cases + 1] = function()
      local track = T.track(next_track_index())
      local clean = halfway(track, "cleanup", 41, true)
      iron(track, 2000, 2000)
      local sent
      return function(tick)
        T.work(track)
        local on = trip(track.train)
        if on and on.stage == "bring" and not sent and track.train.front_stock.position.y > -25 then
          sent = tick
          -- Without this line, the stop could take the cargo only after a minute.
          T.lines(track, "bottom", { { way = "request", item = "coal", room = 2000, smallest = 2000 } })
          T.lines(track, "top", { { way = "request", item = wanted and "iron-plate" or "stone", room = 8000 } })
          hook("call", "away", "send", track.train.id)
        end
        if sent and tick == sent + 130 then
          if wanted then
            same("a station that wants the cargo comes first", { trip(track.train) and trip(track.train).to == track.top, errand(track.train) }, { true, nil })
          else
            same("leftover cargo goes to the cleanup stop", { trip(track.train), errand(track.train) and errand(track.train).stop == clean }, { nil, true })
          end
        end
        if tick == 5000 then same("step cargo was reached, " .. tostring(wanted), sent ~= nil, true) end
      end
    end
  end
  -- A fluid goes to a stop with places for fluid wagons.
  cases[#cases + 1] = function()
    local track = next_track()
    local solid, fluid = halfway(track, "cleanup", -5), halfway(track, "cleanup", -35)
    hook("set", fluid, { size = "LFL" })
    local train = train_of({ "locomotive", "fluid-wagon", "locomotive" }, track.x, 20, NORTH, { [track.network] = true })
    train.fluid_wagons[1].insert_fluid({ name = "water", amount = 20000 })
    train.manual_mode = false
    return function(tick)
      if tick == 300 then same("a fluid goes to the stop for fluids", errand(train) and errand(train).stop == fluid, true) end
      if tick == 1500 then
        same("it waits there until it is empty", train.station == fluid, true)
        train.fluid_wagons[1].clear_fluid_inside()
      end
      if tick == 1700 then same("then it is free", { errand(train), hook("call", "trains", "not_free", hook("record", train)) }, {}) end
    end
  end
  -- Trains that aren't for Waybill stay, and so does one whose wagons have no place there.
  cases[#cases + 1] = function()
    local manual, fluid = T.track(next_track_index()), T.track(next_track_index())
    for _, track in pairs({ manual, fluid }) do
      halfway(track, "cleanup", -35)
      track.train.insert({ name = "wood", count = 100 })
    end
    manual.train.manual_mode = true
    for _, stop in pairs(game.surfaces["trips"].find_entities_filtered({ name = "train-stop", position = { fluid.x + 2, -35 }, radius = 2 })) do hook("set", stop, { size = "LFFL" }) end
    return function(tick)
      if tick == 1000 then same("trains that can't or mustn't go there stay", { errand(manual.train), errand(fluid.train) }, {}) end
    end
  end

  local function line_of(way, room, more)
    local line = { way = way, item = "iron-plate", room = room, smallest = way == "request" and T.smallest(room) or nil }
    for key, value in pairs(more or {}) do line[key] = value end
    return line
  end
  -- Buffers don't send anything to each other, but they do to other stations.
  cases[#cases + 1] = function()
    local track = T.track(next_track_index())
    track.top_chest.insert({ name = "iron-plate", count = 2000 })
    T.lines(track, "top", { line_of("provide"), line_of("request", 2000) })
    T.lines(track, "bottom", { line_of("request", 1000), line_of("provide") })
    return function(tick)
      if tick == 200 then
        same("at a station, both ways are a mistake", { hook("stop", track.top).lines[1].status, hook("stop", track.bottom).lines[1].status, trip(track.train) }, {})
        hook("call", "stops", "set_kind", track.top, "buffer")
        hook("call", "stops", "set_kind", track.bottom, "buffer")
      end
      if tick == 500 then
        same("buffers don't supply each other", { say(track.bottom), say(track.top, 2), trip(track.train) }, { "waiting waybill.only-buffers", "fine waybill.enough" })
        same("a blueprint keeps the mode", hook("call", "copies", "pack", track.bottom).kind, "buffer")
        hook("call", "stops", "set_kind", track.top, "depot")
        hook("call", "copies", "unpack", track.top, { kind = "station", buffer = true, size = "LCCL", networks = {}, lines = {} })
        same("also one from a test package, where it was a checkbox", hook("stop", track.top).kind, "buffer")
        T.lines(track, "top", { line_of("provide"), line_of("request", 2000) })
        T.lines(track, "bottom", { line_of("request", 1000) })
        hook("call", "stops", "set_kind", track.bottom, "station")
        hook("call", "copies", "unpack", track.bottom, { kind = "station", size = "LCCL", networks = {}, lines = { { way = "request", item = "iron-plate", typed = { room = "1000", smallest = "1000" }, stock = { red = true }, networks = { "Track " .. (track.x - 1) / 20 } } } })
      end
      if tick == 900 then same("but they do to a station", { hook("stop", track.bottom).kind, trip(track.train) and trip(track.train).from == track.top }, { "station", true }) end
    end
  end
  -- All stock of a buffer counts, also what it requests itself.
  cases[#cases + 1] = function()
    local track = next_track()
    track.top_chest.insert({ name = "iron-plate", count = 500 })
    hook("call", "stops", "set_kind", track.top, "buffer")
    T.lines(track, "top", { { way = "provide", whole = true }, line_of("request", 2000) })
    return function(tick)
      if tick == 300 then same("a buffer provides what it requests, also by wire", hook("stop", track.top).lines[1].items, { ["iron-plate"] = 500 }) end
    end
  end
  -- A buffer is filled last, although its priority is higher. The provider has enough for both, or for none of them.
  for _, enough in pairs({ true, false }) do
    cases[#cases + 1] = function()
      local track = next_track()
      local buffer = stop_at("Buffer " .. track.x, "buffer", track.x - 2, 21, SOUTH, { [track.network] = true })
      chest_at(buffer, -1.5, 0).insert({ name = "iron-plate", count = 2400 })
      buffer.train_stop_priority = 90
      hook("set", buffer, { lines = { { id = 1, way = "request", item = "iron-plate", room = 8000, hold = 0, smallest = 1000 } } })
      track.top_chest.insert({ name = "iron-plate", count = enough and 4800 or 2000 })
      track.bottom_chest.insert({ name = "iron-plate", count = 2400 })
      T.lines(track, "top", { line_of("provide") })
      T.lines(track, "bottom", { line_of("request", 8000) })
      local train = train_of(SHORT, track.x, 0, NORTH, { [track.network] = true })
      return function(tick)
        if tick == 200 then train.manual_mode = false end
        if enough and tick == 500 then same("another station gets the train before the buffer", trip(train) and trip(train).to == track.bottom, true) end
        if not enough and tick == 700 then
          same("a buffer leaves what another station waits for", { trip(train), say(buffer) }, { nil, "waiting waybill.kept-for-others" })
          track.top_chest.insert({ name = "iron-plate", count = 2400 })
        end
        if not enough and tick == 1000 then
          same("so it collects there", trip(train) and trip(train).to == track.bottom, true)
        end
      end
    end
  end
  -- The same provider, but the other station doesn't want it any more.
  cases[#cases + 1] = function()
    local track = next_track()
    track.top_chest.insert({ name = "iron-plate", count = 2000 })
    hook("call", "stops", "set_kind", track.bottom, "buffer")
    T.lines(track, "top", { line_of("provide") })
    T.lines(track, "bottom", { line_of("request", 8000, { smallest = 1000 }) })
    local train = train_of(SHORT, track.x, 0, NORTH, { [track.network] = true })
    train.manual_mode = false
    return function(tick)
      if tick == 500 then same("a buffer gets trains if nobody else waits", trip(train) and trip(train).to == track.bottom, true) end
    end
  end

  local first_fair = #cases + 1
  -- One train, and a stop that always wants more of two items. They take turns, although iron is the better load each time.
  local function turns(name, prepare)
    cases[#cases + 1] = function()
      local track = next_track()
      local ids, seen, last = { [track.network] = true }, {}, nil
      local other = stop_at("Copper " .. track.x, "station", track.x + 2, -5, NORTH, ids)
      local train, chests = prepare(track, other, ids)
      return function(tick)
        for _, one in ipairs(chests) do
          local have = one[1].get_item_count(one[2])
          if have < one[3] then one[1].insert({ name = one[2], count = one[3] - have }) end
        end
        local now = trip(train)
        if now and now.stage ~= "unloading" and (not last or last.stage == "unloading") then
          local most = now.load[1]
          for _, part in ipairs(now.load) do if part.amount > most.amount then most = part end end
          seen[#seen + 1] = most.item
        end
        last = now
        if now and now.stage == "loading" and train.station == now.from then
          for _, part in ipairs(now.load) do
            local missing = part.amount - train.get_item_count(part.item)
            if missing > 0 then train.insert({ name = part.item, count = missing }) end
          end
        elseif now and now.stage == "unloading" then
          for _, item in pairs(train.get_contents()) do train.remove_item({ name = item.name, count = item.count }) end
        end
        if tick == 5900 then same(name, { seen[1], seen[2], seen[3], seen[4] }, { "iron-plate", "copper-plate", "iron-plate", "copper-plate" }) end
      end
    end
  end
  local function two_providers(copper, more, second, names)
    return function(track, other, ids)
      T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
      hook("set", other, { lines = { { id = 1, way = "provide", item = "copper-plate", hold = 0, room = 0 } } })
      T.lines(track, "bottom", {
        { way = "request", item = "iron-plate", room = 20000, smallest = more and 4000 },
        second or { way = "request", item = "copper-plate", room = 20000, smallest = more and 1000 },
      })
      if second and second.whole then
        local asks = put("constant-combinator", track.bottom.position.x - 2.5, track.bottom.position.y + 2)
        local GREEN = defines.wire_connector_id.circuit_green
        asks.get_wire_connector(GREEN, true).connect_to(track.bottom.get_wire_connector(GREEN, true))
        asks.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "item", name = "copper-plate", quality = "normal" }, min = 8000 })
      end
      if more then track.top.train_stop_priority = 90 end
      local train = train_of(names or SHORT, track.x, 20, NORTH, ids)
      train.manual_mode = false
      return train, { { track.top_chest, "iron-plate", 4800 }, { chest_at(other, 1.5, 0), "copper-plate", copper } }
    end
  end
  turns("two items take turns, whatever the size and the priority", two_providers(1000, true))
  turns("they also do if both are nearly out", function(track, other, ids)
    track.top.train_stop_priority = 90
    return two_providers(4000)(track, other, ids)
  end)
  turns("with a smallest load too", two_providers(1000, false, { way = "request", item = "copper-plate", room = 20000, smallest = 1000 }))
  turns("and with a smallest load by wire", two_providers(1000, false, { way = "request", whole = true, smallest = 1000 }))
  turns("and if they come from the same station", function(track, _, ids)
    T.lines(track, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "copper-plate" } })
    T.lines(track, "bottom", {
      { way = "request", item = "iron-plate", room = 20000 }, { way = "request", item = "copper-plate", room = 20000 },
    })
    local more = put("steel-chest", track.top.position.x + 2.5, track.top.position.y)
    more.get_wire_connector(RED, true).connect_to(track.top_chest.get_wire_connector(RED, true))
    local train = train_of(SHORT, track.x, 20, NORTH, ids)
    train.manual_mode = false
    return train, { { track.top_chest, "iron-plate", 4000 }, { more, "copper-plate", 4000 } }
  end)

  -- The iron comes with a few copper plates. That isn't copper's turn, because another station has far more of it.
  turns("a few pieces on the way don't count as a turn", function(track, other, ids)
    local train, chests = two_providers(4800, false, nil, LONG)(track, other, ids)
    T.lines(track, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "copper-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "copper-plate", room = 20000 }, { way = "request", item = "iron-plate", room = 20000 } })
    track.top.train_stop_priority = 90
    local more = put("steel-chest", track.top.position.x + 2.5, track.top.position.y)
    more.get_wire_connector(RED, true).connect_to(track.top_chest.get_wire_connector(RED, true))
    chests[1][3] = 4700
    chests[3], chests[4] = { more, "iron-plate", 4700 }, { track.top_chest, "copper-plate", 100 }
    chests[5] = { chest_at(other, 1.5, 1), "copper-plate", 4800 }
    return train, chests
  end)

  -- One fuel stop and one depot. The train that refuels early keeps the depot, or else the other one takes it, and both wait
  -- for each other.
  cases[#cases + 1] = function()
    local track = next_track()
    local ids = { [track.network] = true }
    local early, low = train_of(LONG, track.x, 2, NORTH, ids), train_of(LONG, track.x, 33, NORTH, ids)
    T.fuel(early, 60)
    T.fuel(low, 20)
    local fuel, depot = halfway(track, "fuel", -5), halfway(track, "depot", -45)
    early.manual_mode = false
    return function(tick)
      if early.station == fuel and low.manual_mode then low.manual_mode = false end
      if tick == 5900 then
        same("a train that refuels early doesn't get stuck at the fuel stop", { errand(early) and errand(early).stop == depot, hook("record", early).stuck }, { true, nil })
        same("so the one that is low on fuel gets its turn", { low.manual_mode, hook("call", "errands", "fuel", low) > 0.5 }, { false, true })
      end
    end
  end

  -- A train that is low on fuel waits for a fuel stop that is closed. Others have a fuel stop of their own.
  cases[#cases + 1] = function()
    local one, two = T.track(next_track_index()), T.track(next_track_index())
    T.fuel(one.train, 20)
    T.fuel(two.train, 60)
    halfway(one, "fuel", -35).trains_limit = 0
    for _, track in pairs({ one, two }) do halfway(track, "depot", 30, true) end
    local fuel, early = halfway(two, "fuel", -35), false
    return function(tick)
      early = early or errand(two.train) and errand(two.train).stop == fuel
      if tick == 2000 then same("a train that waits for a closed fuel stop keeps nobody else away", { early, hook("record", one.train).thirsty }, { true, true }) end
    end
  end

  -- A buffer is nearly out, while another station waits for a train that is nearly free.
  cases[#cases + 1] = function()
    local buffer
    local waited, kept = false, false
    return nearly_free(-77, 2400, 150, function(line, since)
      if since == 0 then
        buffer = stop_at("Buffer -77", "buffer", 5, -79, WEST, hook("stop", line.to).networks, "LCL")
        chest_at(buffer, 0, -1.5)
        hook("set", buffer, { lines = { { id = 1, way = "request", item = "iron-plate", hold = 0, room = 8000 } } })
      end
      waited, kept = waited or say(line.to) == "waiting waybill.train-near", kept or say(buffer) == "waiting waybill.kept-for-others"
      if since == 800 then
        same("a buffer leaves what a station waits for", { waited, kept, trip(line.far) }, { true, true, nil })
        same("so that station gets it", trip(line.near) and trip(line.near).to == line.to, true)
      end
    end)
  end

  -- Cargo that nobody ordered, and little fuel, without a fuel stop.
  for _, clean in pairs({ true, false }) do
    cases[#cases + 1] = function()
      local track = T.track(next_track_index())
      local depot = halfway(track, "depot", 30, true)
      local cleanup = clean and halfway(track, "cleanup", -35)
      T.fuel(track.train, 20)
      track.train.insert({ name = "wood", count = 1000 })
      return function(tick)
        if tick == 300 then
          local now = errand(track.train)
          same("a train with little fuel brings its cargo to a cleanup stop or a depot, " .. tostring(clean), now and now.stop == (cleanup or depot), true)
        end
        if tick == 3000 and not clean then
          same("it says both", hook("call", "train_panel", "status", hook("record", track.train))[1], "waybill.train-cargo-low-fuel")
        end
      end
    end
  end

  local first_waits = #cases + 1
  -- A buffer leaves what a station waits for. "trains" are at these places. Each of them should go to a station or stay.
  local function leaves(name, amounts, more)
    cases[#cases + 1] = function()
      local track = next_track()
      local ids = { [track.network] = true }
      for i, one in ipairs(amounts) do
        local chest = i == 1 and track.top_chest or put("steel-chest", track.top.position.x + 0.5 + i, track.top.position.y)
        if i > 1 then chest.get_wire_connector(RED, true).connect_to(track.top_chest.get_wire_connector(RED, true)) end
        chest.insert(one)
      end
      local buffer = stop_at("Buffer " .. track.x, "buffer", track.x - 2, 21, SOUTH, ids, "LCL")
      chest_at(buffer, -1.5, 0)
      local asks = {}
      for i, item in ipairs(more.buffer or { "iron-plate" }) do asks[i] = { id = i, way = "request", item = item, room = more.room or 4000, hold = 0, smallest = 1000 } end
      hook("set", buffer, { lines = asks })
      T.lines(track, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "copper-plate" } })
      T.lines(track, "bottom", more.wants)
      if more.prepare then more.prepare(track, ids) end
      local list = {}
      for i, y in ipairs(more.trains) do list[i] = train_of(SHORT, track.x, y, NORTH, ids) end
      return function(tick)
        if tick == 200 then for _, train in pairs(list) do train.manual_mode = false end end
        if tick ~= 600 then return end
        local went = { station = 0, buffer = 0 }
        for _, train in pairs(list) do
          local now = trip(train)
          if now then
            local where = now.to == buffer and "buffer" or "station"
            went[where] = went[where] + 1
          end
        end
        same("a buffer leaves what a station waits for: " .. name, { went.station, went.buffer, more.says and say(buffer) }, { more.station, more.goes or 0, more.says })
      end
    end
  end
  local KEPT = "waiting waybill.kept-for-others"
  local function iron_of(count) return { name = "iron-plate", count = count } end
  local function wants(room, smallest) return { { way = "request", item = "iron-plate", room = room, smallest = smallest } } end
  leaves("more than three loads", { iron_of(4000), iron_of(4000), iron_of(4000), iron_of(4000) }, { wants = wants(16000), trains = { -50, -28, -6, 16, 38 }, station = 4, room = 8000 })
  local many = {}
  for i, item in ipairs({ "iron-plate", "copper-plate", "steel-plate", "coal", "stone", "wood", "iron-ore", "copper-ore", "sulfur", "plastic-bar", "stone-brick", "iron-gear-wheel" }) do
    many[i] = { way = "request", item = item, room = 4000 }
  end
  leaves("many items", { iron_of(4000), { name = "copper-plate", count = 4000 } }, { wants = many, trains = { -20, 30 }, station = 2, buffer = { "copper-plate", "iron-plate" } })
  -- Another stop provides the same iron.
  local function twin(track, ids)
    local stop = stop_at("Twin " .. track.x, "station", track.x + 2, -25, NORTH, ids, "LCL")
    stop.get_wire_connector(RED, true).connect_to(track.top_chest.get_wire_connector(RED, true), false, defines.wire_origin.script)
    hook("set", stop, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
  end
  -- A train without a trip that the player has parked at the station.
  local function park(track, ids) train_of(SHORT, track.x, 57, SOUTH, ids) end
  local function both(track, ids) twin(track, ids) park(track, ids) end
  leaves("a stock with two stops", { iron_of(4000), iron_of(4000) }, { wants = wants(8000), trains = { -5 }, prepare = twin, station = 1, says = KEPT })
  leaves("a train in the way", { iron_of(4000) }, { wants = wants(4000, 1000), trains = { 0 }, prepare = park, station = 0, says = KEPT })
  leaves("a train in the way and two stops", { iron_of(4000) }, { wants = wants(4000, 1000), trains = { 0 }, prepare = both, station = 0, says = KEPT })
  -- There is more than the station wants, and it only counts once.
  leaves("but it gets the rest", { iron_of(4000), iron_of(4000) }, { wants = wants(4000, 1000), trains = { 0 }, prepare = both, station = 0, goes = 1 })
  -- The first provider has too little for a train, so the station gets all of it from the other one.
  leaves("the provider that has enough", { iron_of(900) }, { wants = wants(4000), trains = { 0 }, station = 0, prepare = function(track, ids)
    park(track, ids)
    track.top.train_stop_priority = 90
    local stop = stop_at("Enough " .. track.x, "station", track.x + 2, -25, NORTH, ids, "LCL")
    chest_at(stop, 1.5, 0).insert({ name = "iron-plate", count = 4400 })
    hook("set", stop, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
  end })

  -- Without a smallest load, only full trains come, whatever the stop has. "more" is added to the provider later.
  for name, one in pairs({
    ["nothing left"] = { room = 16000, has = 4000, says = "waiting waybill.provider-low", more = 4000, brings = 8000 },
    ["with a smaller train"] = { room = 16000, has = 4000, small = true, goes = 4000 },
    ["less missing than a full train"] = { room = 16000, stock = 10000, has = 8000, says = "fine waybill.room-full" },
    ["less than a full train"] = { room = 7900, has = 8000, says = "waiting waybill.less-than-full" },
    ["less, but with a smallest load"] = { room = 7900, smallest = 1000, has = 8000, goes = 7900 },
    ["exactly one train"] = { room = 8000, has = 8000, goes = 8000 },
    ["exactly one train, and something left"] = { room = 8000, stock = 100, has = 8000, says = "fine waybill.room-full" },
  }) do
    cases[#cases + 1] = function()
      local track = next_track()
      for _, chest in pairs({ track.top_chest, track.bottom_chest }) do
        local more = put("steel-chest", chest.position.x, chest.position.y + 1)
        more.get_wire_connector(RED, true).connect_to(chest.get_wire_connector(RED, true))
        local count = chest == track.top_chest and one.has or one.stock or 0
        for _, each in pairs({ chest, more }) do
          local part = math.min(count, 4800)
          if part > 0 then count = count - each.insert({ name = "iron-plate", count = part }) end
        end
        if count > 0 then
          local last = put("steel-chest", chest.position.x, chest.position.y - 1)
          last.get_wire_connector(RED, true).connect_to(chest.get_wire_connector(RED, true))
          last.insert({ name = "iron-plate", count = count })
        end
      end
      T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
      T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = one.room, smallest = one.smallest } })
      local ids = { [track.network] = true }
      local list = { train_of(LONG, track.x, -10, NORTH, ids) }
      if one.small then list[2] = train_of(SHORT, track.x, 30, NORTH, ids) end
      local function loads()
        local amounts = {}
        for i, train in ipairs(list) do amounts[i] = trip(train) and trip(train).load[1].amount or 0 end
        return amounts
      end
      return function(tick)
        if tick == 200 then for _, train in pairs(list) do train.manual_mode = false end end
        if tick == 600 then
          same("a blank smallest load: " .. name, { loads(), one.says and say(track.bottom) }, { one.small and { 0, one.goes } or { one.goes or 0 }, one.says })
          if one.more then put("steel-chest", track.top_chest.position.x, track.top_chest.position.y - 1).get_wire_connector(RED, true).connect_to(track.top_chest.get_wire_connector(RED, true)) end
          if one.more then game.surfaces["trips"].find_entity("steel-chest", { track.top_chest.position.x, track.top_chest.position.y - 1 }).insert({ name = "iron-plate", count = one.more }) end
        end
        if tick == 900 and one.more then same("then there is enough: " .. name, loads(), { one.brings }) end
      end
    end
  end

  -- What is left on a train after its trip. Without fuel, and with no fuel stop.
  for _, clean in pairs({ true, false }) do
    cases[#cases + 1] = function()
      local track = T.track(next_track_index())
      iron(track, 1000, 1000)
      local depot = halfway(track, "depot", 10)
      local cleanup = clean and halfway(track, "cleanup", -35)
      local sent
      return function(tick)
        local now = trip(track.train)
        if now and now.stage == "loading" and track.train.station == track.top then
          track.top_chest.remove_item({ name = "iron-plate", count = track.train.insert({ name = "iron-plate", count = 1000 }) })
        end
        if not sent and now and now.stage == "unloading" then
          sent = tick
          T.fuel(track.train, 20)
          hook("call", "away", "send", track.train.id)
        end
        if sent and tick == sent + 300 then
          local goes = errand(track.train)
          same("a train with little fuel brings what is left to a cleanup stop or a depot, " .. tostring(clean), { goes and goes.stop == (cleanup or depot), track.train.get_item_count("iron-plate") }, { true, 1000 })
        end
        if tick == 5000 then same("step left over was reached " .. tostring(clean), sent ~= nil, true) end
      end
    end
  end

  -- The rail of a stop is gone while a train unloads there, and another load could wait for that train.
  cases[#cases + 1] = function()
    return nearly_free(-69, 2400, 300, function(line, since)
      if since == 0 then
        for _, rail in pairs(game.surfaces["trips"].find_entities_filtered({ type = "straight-rail", position = line.other.connected_rail.position, radius = 0.5 })) do rail.destroy() end
        same("step the rail is gone", { line.other.connected_rail, line.near.valid and trip(line.near).stage }, { nil, "unloading" })
      end
      if since == 200 then same("a stop without a rail stops nothing, and the other train goes", trip(line.far) and trip(line.far).from == line.from, true) end
    end, nil, true)
  end

  -- It always looks as if the train will be empty in 40 ticks. After 25 seconds, that is long enough.
  cases[#cases + 1] = function()
    local began, near, went
    return nearly_free(-77, 2400, 300, function(line, since, tick)
      if since == 0 then
        line.stops = true
        began = trip(line.near).unloads.since
      end
      local amount = math.max(1, math.ceil(2000 * 40 / (tick + storage.start - 1 - began + 40)))
      local more = line.near.get_item_count("coal") - amount
      if since <= 2000 and more > 0 then line.near.remove_item({ name = "coal", count = more }) end
      if say(line.to) == "waiting waybill.train-near" then near = near or since end
      if trip(line.far) then went = went or since end
      if since == 2000 then
        same("a load waits for 25 seconds at most", { near and near < 100, went and went > 1300 and went < 1700 or went or false }, { true, true })
      end
    end)
  end

  -- Many trains are nearly empty, and none of them has a way to the provider.
  cases[#cases + 1] = function()
    local others = {}
    for i = 1, 6 do
      local track = next_track()
      others[i] = { stop = track.bottom, train = train_of(SHORT, track.x, 47, SOUTH, network("Line 69")) }
      others[i].train.insert({ name = "coal", count = 2000 })
    end
    local most
    local work = nearly_free(69, 2400, 300, function(line, since)
      if since == 0 then
        line.near.manual_mode = true
        hook("calls", "trains", "way_on")
      end
      if since == 400 then
        most = hook("calls")
        same("only a few ways are looked for in one tick", { most > 1 and most <= 4 or most, trip(line.far) and trip(line.far).from == line.from }, { true, true })
      end
    end)
    return function(tick)
      for _, one in pairs(others) do
        if tick == 2 then
          one.train.manual_mode = false
          hook("call", "trips", "deliver", one.train, one.stop, { { item = "coal", amount = 2000, from_wires = {}, to_wires = { red = true } } })
        end
        if tick % 10 == 0 and trip(one.train) and trip(one.train).stage == "unloading" and one.train.get_item_count() > 300 then one.train.remove_item({ name = "coal", count = 50 }) end
      end
      work(tick)
    end
  end

  local first_shares = #cases + 1
  local function copper_of(count) return { name = "copper-plate", count = count } end
  local function full(item, room) return { way = "request", item = item, room = room } end
  -- One stack each of other items comes first in the train, and then the iron can't meet its smallest load. However many
  -- there are, the iron still gets its train.
  for _, count in pairs({ 4, 5, 9 }) do
    cases[#cases + 1] = function()
      local track = T.track(next_track_index())
      for _, wagon in pairs(track.train.cargo_wagons) do wagon.get_inventory(defines.inventory.cargo_wagon).set_bar(6) end
      local provides, requests = {}, {}
      for i, item in ipairs({ "coal", "stone", "iron-ore", "copper-ore", "wood", "copper-plate", "steel-plate", "stone-brick", "sulfur" }) do
        if i <= count then
          local stack = prototypes.item[item].stack_size
          track.top_chest.insert({ name = item, count = stack })
          provides[i], requests[i] = { way = "provide", item = item }, { way = "request", item = item, room = 10 * stack }
        end
      end
      track.top_chest.insert(iron_of(1000))
      track.bottom_chest.insert(iron_of(500))
      provides[count + 1] = { way = "provide", item = "iron-plate" }
      requests[count + 1] = { way = "request", item = "iron-plate", room = 1500, smallest = 1000 }
      T.lines(track, "top", provides)
      T.lines(track, "bottom", requests)
      return function(tick)
        if tick ~= 600 then return end
        local load = {}
        for _, one in ipairs(trip(track.train) and trip(track.train).load or {}) do load[one.item] = one.amount end
        same("a smallest load after " .. count .. " other items", load, { ["iron-plate"] = 1000 })
      end
    end
  end
  -- Iron fills all slots that it can use. Some copper, in slots that the player keeps for it, doesn't stop that load.
  for _, first in pairs({ "iron-plate", "copper-plate" }) do
    cases[#cases + 1] = function()
      local track = T.track(next_track_index())
      for _, wagon in pairs(track.train.cargo_wagons) do
        local inventory = wagon.get_inventory(defines.inventory.cargo_wagon)
        inventory.set_bar(11)
        for i = 1, 5 do inventory.set_filter(i, "copper-plate") end
      end
      track.top_chest.insert(iron_of(1000))
      track.top_chest.insert(copper_of(100))
      T.lines(track, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "copper-plate" } })
      T.lines(track, "bottom", { full(first, 4000), full(first == "iron-plate" and "copper-plate" or "iron-plate", 4000) })
      return function(tick)
        if tick ~= 600 then return end
        local load = {}
        for _, one in ipairs(trip(track.train) and trip(track.train).load or {}) do load[one.item] = one.amount end
        same("a full load with some copper in its own slots, first " .. first, load, { ["iron-plate"] = 1000, ["copper-plate"] = 100 })
      end
    end
  end
  -- Neither item fills a train alone, but both do. Then the parked train leaves, and one train brings both.
  for _, blocked in pairs({ true, false }) do
    local parked
    leaves("two items that fill a train together, " .. tostring(blocked), { iron_of(2000), copper_of(2000) }, {
      wants = { full("iron-plate", 2000), full("copper-plate", 2000) }, trains = { 0 }, station = blocked and 0 or 1, says = blocked and KEPT or nil,
      prepare = blocked and function(track, ids) parked = train_of(SHORT, track.x, 57, SOUTH, ids) storage.shares = { track = track, parked = parked } end or nil,
    })
  end
  cases[#cases + 1] = function()
    return function(tick)
      if tick == 700 then for _, car in pairs(storage.shares.parked.carriages) do car.destroy() end end
      if tick ~= 1000 then return end
      local load = {}
      for _, train in pairs(game.train_manager.get_trains({})) do
        local now = trip(train)
        if now and now.to == storage.shares.track.bottom then for _, one in ipairs(now.load) do load[one.item] = one.amount end end
      end
      same("then one train brings both", load, { ["iron-plate"] = 2000, ["copper-plate"] = 2000 })
    end
  end
  -- The provider has only one of them yet. What is there has to wait for the other.
  leaves("one of two items isn't there yet", { iron_of(2000) }, {
    wants = { full("iron-plate", 2000), full("copper-plate", 2000) }, trains = { 0 }, station = 0, says = KEPT,
  })
  -- Together they are still too little, so nothing is kept for them.
  leaves("two items that never fill a train", { iron_of(2000), copper_of(1000) }, {
    wants = { full("iron-plate", 2000), full("copper-plate", 1000) }, trains = { 0 }, station = 0, goes = 1,
  })
  local told = {}
  for _, one in pairs({ { 2000, 2000, 1000, "waiting waybill.provider-low-shared" }, { 2000, 1000, 1000, "waiting waybill.less-than-full" } }) do
    cases[#cases + 1] = function()
      local track = next_track()
      track.top_chest.insert(iron_of(2000))
      track.top_chest.insert(copper_of(one[3]))
      T.lines(track, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "copper-plate" } })
      T.lines(track, "bottom", { full("iron-plate", one[1]), full("copper-plate", one[2]) })
      local train = train_of(SHORT, track.x, 0, NORTH, { [track.network] = true })
      return function(tick)
        if tick == 200 then train.manual_mode = false end
        if tick == 600 then same("the line knows if the items fill a train, " .. one[2], { say(track.bottom), trip(train) }, { one[4] }) end
      end
    end
  end

  -- One provider has enough for a train, and another one only half.
  local function second_one(track, ids)
    park(track, ids)
    local stop = stop_at("Enough " .. track.x, "station", track.x + 2, -25, NORTH, ids, "LCL")
    chest_at(stop, 1.5, 0).insert(iron_of(4000))
    hook("set", stop, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
  end
  leaves("the second provider has too little for a train", { iron_of(2000) }, { wants = wants(8000), trains = { 0 }, station = 0, prepare = second_one, says = KEPT })
  leaves("but not more than the station wants", { iron_of(2000) }, { wants = wants(4000), trains = { 0 }, station = 0, goes = 1, prepare = second_one })

  -- A stop has a stock of its own on each wire. Only the red one is for the station.
  for _, colors in pairs({ { green = true }, { red = true, green = true } }) do
    leaves("one wire of two, " .. serpent.line(colors), { iron_of(4000) }, { wants = {}, trains = { 0 }, station = 0, goes = colors.red and 0 or 1, prepare = function(track, ids)
      park(track, ids)
      local other = network("Red only " .. track.x)
      local green = defines.wire_connector_id.circuit_green
      if not colors.red then
        local chest = put("steel-chest", track.top.position.x + 2.5, track.top.position.y)
        chest.get_wire_connector(green, true).connect_to(track.top.get_wire_connector(green, true))
        chest.insert(iron_of(4000))
      else
        put("constant-combinator", track.top.position.x + 2.5, track.top.position.y).get_wire_connector(green, true).connect_to(track.top.get_wire_connector(green, true))
      end
      T.lines(track, "top", { { way = "provide", item = "iron-plate", stock = { red = true }, networks = other }, { way = "provide", item = "iron-plate", stock = colors, networks = ids } })
      T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = 4000, networks = other } })
      for id in pairs(other) do ids[id] = true end
    end })
  end

  -- The player sends a train away that has loaded at a buffer. Another buffer doesn't get its cargo, but a station does.
  for _, kind in pairs({ "buffer", "station" }) do
    for _, cut in pairs({ false, true }) do
      cases[#cases + 1] = function()
        local track = T.track(next_track_index())
        iron(track, 2000, 2000)
        hook("call", "stops", "set_kind", track.top, "buffer")
        local other = stop_at("Other " .. track.x, kind, track.x - 2, 41, SOUTH, { [track.network] = true })
        chest_at(other, -1.5, 0)
        hook("set", other, { lines = { { id = 1, way = "request", item = "iron-plate", hold = 0, room = 8000, smallest = 8000 } } })
        local train, sent = track.train
        return function(tick)
          if not sent then
            T.work(track)
            local now = trip(train)
            if now and now.stage == "bring" and train.front_stock.position.y > -25 then
              sent = tick
              if cut then
                -- The player takes a locomotive away, so it is another train then.
                local wagon = train.cargo_wagons[1]
                train.carriages[1].destroy()
                train = wagon.train
                train.manual_mode = false -- the game turns that on
              else
                hook("call", "away", "send", train.id)
              end
            end
          end
          if sent and tick == sent + 200 then
            local now = trip(train)
            same("cargo from a buffer goes to a " .. kind .. ", cut " .. tostring(cut), now and now.to == other or false, kind == "station")
          end
          if tick == 5000 then same("step the train was sent away", sent ~= nil, true) end
        end
      end
    end
  end

  -- A provider with a high priority never has much, and another one has enough. The small loads are still iron's turn, or
  -- else the copper would never come.
  turns("small loads from the first provider are a turn too", function(track, other, ids)
    local train, chests = two_providers(4000)(track, other, ids)
    track.top.train_stop_priority = 90
    chests[1][3] = 1000
    T.lines(track, "bottom", {
      { way = "request", item = "iron-plate", room = 20000, smallest = 1000 }, { way = "request", item = "copper-plate", room = 20000, smallest = 1000 },
    })
    local far = stop_at("Much iron " .. track.x, "station", track.x + 2, 25, NORTH, ids, "LCL")
    hook("set", far, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    chests[#chests + 1] = { chest_at(far, 1.5, 0), "iron-plate", 4000 }
    return train, chests
  end)

  -- A train uses up fuel between its own turn and the turn of a stop that wants something.
  cases[#cases + 1] = function()
    local track = T.track(next_track_index())
    iron(track, 1000, 1000)
    track.train.manual_mode = true
    return function(tick)
      if tick ~= 300 then return end
      track.train.manual_mode = false
      hook("check_fuel", track.train)
      T.fuel(track.train, 20)
      hook("dispatch", track.bottom)
      same("a train that has just run low on fuel gets no trip", trip(track.train), nil)
      T.fuel(track.train, 60)
      hook("check_fuel", track.train)
      hook("dispatch", track.bottom)
      same("with enough fuel it does", trip(track.train) ~= nil, true)
    end
  end

  -- Waybill remembers which stops share their wires, and looks at each of them only once in a round. A wire that the player has
  -- connected since then must count before a train is sent. The trip on the first track takes or brings what the other one sees.
  local function at_once(run)
    for _, file in ipairs({ "wires", "trains", "trips" }) do hook("call", file, "start_tick") end
    run()
    for _, file in ipairs({ "trips", "trains", "wires" }) do hook("call", file, "end_tick") end
  end
  local function connect(a, b) a.get_wire_connector(RED, true).connect_to(b.get_wire_connector(RED, true), false) end
  for _, way in pairs({ "top", "bottom" }) do
    for _, turned in pairs({ false, true }) do
      cases[#cases + 1] = function()
        local a, b = T.track(next_track_index()), T.track(next_track_index())
        for _, track in pairs({ a, b }) do
          iron(track, 1000, 1000)
          track.train.manual_mode = true
        end
        local first
        return function(tick)
          if tick == 300 then
            a.train.manual_mode = false
            at_once(function() hook("dispatch", a.bottom) end)
            first = trip(a.train) ~= nil
            if way == "top" then b.top_chest.clear_items_inside() end
            if turned then connect(b[way .. "_chest"], a[way .. "_chest"]) else connect(a[way .. "_chest"], b[way .. "_chest"]) end
          end
          if tick ~= 301 then return end -- a tick later, the signals are right
          b.train.manual_mode = false
          at_once(function() hook("dispatch", b.bottom) end)
          same("a wire that was just connected counts, " .. way .. " " .. tostring(turned), { first, trip(b.train) }, { true })
          b.train.manual_mode = true
        end
      end
    end
  end

  -- A stop that is set to "Not used" still gets the train on its way, and another stop with the same chest knows that.
  cases[#cases + 1] = function()
    local a, b = T.track(next_track_index()), T.track(next_track_index())
    for _, track in pairs({ a, b }) do
      iron(track, 1000, 1000)
      track.train.manual_mode = true
    end
    connect(a.bottom_chest, b.bottom_chest)
    return function(tick)
      if tick == 300 then
        a.train.manual_mode, b.train.manual_mode = false, false
        at_once(function() hook("dispatch", a.bottom) end)
        hook("call", "stops", "set_kind", a.bottom, nil)
      end
      if tick == 350 then
        hook("migrate")
        same("an older save gets the lists of trips by stop", hook("lists"), nil)
      end
      if tick == 500 then same("a trip to a stop that isn't used counts at its wires", { trip(a.train) ~= nil, trip(b.train), say(b.bottom) }, { true, nil, "fine waybill.enough-shared" }) end
    end
  end

  -- Waybill remembers the team of a train.
  cases[#cases + 1] = function()
    local track = T.track(next_track_index())
    return function(tick)
      if tick == 300 then
        storage.old_team = game.create_force("old team")
        for _, car in pairs(track.train.carriages) do car.force = storage.old_team end
      end
      if tick == 600 then
        same("a train of another team", hook("home", track.train).force, storage.old_team.index)
        game.merge_forces(storage.old_team, game.forces.player)
      end
      if tick == 601 then same("when teams merge, its trains change at once", { track.train.front_stock.force_index, hook("home", track.train).force }, { game.forces.player.index, game.forces.player.index }) end
    end
  end

  -- What a player sends with a bug report, after all of that.
  local function check_debug_file()
    local text = hook("call", "debug_file", "text")
    local function has(what, start) return text:find(what, start, true) ~= nil end
    same("the file has all parts", { has("Waybill "), has("settings: {[\"waybill-longest-wait\"] = 25}"), has("\n== Stops ("), has("\n== Trains ("), has("\n== Trips ("), has("\n== Errands ("), has("\n== History (") }, { true, true, true, true, true, true, true })
    local missing = {}
    for _, stop in pairs(game.train_manager.get_train_stops({})) do
      if hook("stop", stop) and not has(stop.backer_name .. " #" .. stop.unit_number .. " train-stop [gps=") then missing[#missing + 1] = stop.backer_name end
    end
    for _, train in pairs(game.train_manager.get_trains({})) do if not has("\ntrain " .. train.id .. " ") then missing[#missing + 1] = train.id end end
    same("with all stops and trains", missing, {})
    local lately = text:find("\n== History (", 1, true)
    same("and what happened", { has(": trip from ", lately), has(": unloading", lately), has(": the trip ends", lately), has(": goes to the fuel early ", lately), has(": is low on fuel", lately), has(": finds no free depot", lately) }, { true, true, true, true, true, true })
    local before = -1
    for _, line in ipairs(hook("call", "history", "lines")) do
      local tick = tonumber(line:match("^%d+"))
      if tick < before then same("the history is in order", line, before) end
      before = tick
    end
    -- More than it keeps.
    for i = 1, 1005 do hook("call", "history", "add", "test %d", i) end
    local lines = hook("call", "history", "lines")
    same("the history keeps the last 1,000", { #lines, lines[1]:match("test.*"), lines[1000]:match("test.*") }, { 1000, "test 6", "test 1005" })
    same("there is a command", commands.commands["waybill-debug"] ~= nil, true)
    hook("call", "debug_file", "run", {})
  end

  local run = {}
  return function(tick)
    if tick == 1 then
      T.build_ground(true)
      for i, case in ipairs(cases) do
        if part == (i >= first_shares and "shares" or i >= first_waits and "waits" or i >= first_fair and "fair" or i >= first_store and "stores" or "fleet") then run[#run + 1] = case() end
      end
      return
    end
    for _, case in ipairs(run) do case(tick) end
    if tick == 6000 then
      if part == "fair" then check_debug_file() end
      test.finish(part)
    end
  end
end
