-- The changes run: things that change in the middle of a trip. Many other stops make a round long, as on a big
-- map, so something can also change between two looks at the same stop.
local T = require("trips")

local OTHERS = 150
local CARGO, RED = defines.inventory.cargo_wagon, defines.wire_connector_id.circuit_red
local WAIT = 400 -- ticks, more than two rounds

return function(test)
  local same, hook, say, schedule_of, bars = test.same, test.hook, test.say, test.schedule_of, test.bars
  local function surface() return game.surfaces["trips"] end

  -- A track with a trip for a full stack of plates, or more.
  local function track_with_trip(index, amount)
    local t = T.track(index)
    t.top_chest.insert({ name = "iron-plate", count = amount or 1000 })
    T.lines(t, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(t, "bottom", { { way = "request", item = "iron-plate", room = amount or 1000, smallest = T.smallest(amount or 1000) } })
    return t
  end
  local function other_stop(x, y, kind)
    local stop = assert(surface().create_entity({ name = "train-stop", position = { x, y }, force = "player" }), "no stop")
    hook("call", "stops", "set_kind", stop, kind)
    return stop
  end

  local function start()
    for i = 0, OTHERS - 1 do other_stop(-19 + (i % 6) * 2, -78 + 2 * math.floor(i / 6), "station") end
    local t = {}
    for i, name in ipairs({ "from_gone", "to_gone", "renamed", "rail", "cleared", "cut" }) do t[name] = track_with_trip(i - 1) end
    t.renamed.train.manual_mode, t.rail.train.manual_mode = false, false
    -- Another stop with the old name, which a train could go to by mistake.
    other_stop(-10, 0, "station").backer_name = t.renamed.top.backer_name
    t.lost = track_with_trip(6)
    -- The provider is at a dead end, and this train can't go back.
    t.one_way = T.track(7, true)
    t.one_way.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(t.one_way, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(t.one_way, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    local cars = {}
    for i, name in ipairs({ "locomotive", "cargo-wagon" }) do
      cars[i] = assert(surface().create_entity({ name = name, position = { t.one_way.x, -7 + i * 7 }, direction = defines.direction.north, force = "player" }))
    end
    cars[1].insert({ name = "rocket-fuel", count = 20 })
    t.one_way.train = cars[1].train
    T.join(t.one_way)
    -- A locomotive alone, with a depot in reach.
    t.alone = T.track(8, true)
    local alone = assert(surface().create_entity({ name = "locomotive", position = { t.alone.x, 40 }, direction = defines.direction.north, force = "player" }))
    alone.insert({ name = "rocket-fuel", count = 20 })
    t.alone.train = alone.train
    T.join(t.alone)
    T.halfway(t.alone, "depot", 10)
    -- A stop that sends its train count on a broken wire.
    t.count = T.track(9)
    T.lines(t.count, "bottom", { { way = "request", item = "iron-plate", room = 5000 } })
    local pole = surface().create_entity({ name = "small-electric-pole", position = { t.count.x - 4, 56 }, force = "player" })
    local wire = t.count.bottom.get_wire_connector(RED, true)
    wire.disconnect_all()
    wire.connect_to(pole.get_wire_connector(RED, true))
    local behavior = t.count.bottom.get_or_create_control_behavior()
    behavior.read_trains_count, behavior.trains_count_signal = true, { type = "virtual", name = "signal-C" }
    t.count.train.get_schedule().add_record({ station = "Bottom 9", wait_conditions = { { type = "time", ticks = 100000 } } })
    storage.changes = t
  end

  local seen = {}
  local function once(name, when, run)
    if not seen[name] and when then
      seen[name] = game.tick
      run()
    end
  end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end

  local function run(tick)
    if tick == 1 then
      storage.first = T.track(7, true)
      storage.first.top_chest.insert({ name = "iron-plate", count = 1000 })
      T.lines(storage.first, "top", { { way = "provide", item = "iron-plate" } })
      T.lines(storage.first, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
      return
    elseif tick == 100 then
      same("a map without trains", say(storage.first.bottom), "waiting waybill.no-trains-yet")
      for _, entity in pairs(surface().find_entities()) do entity.destroy() end
      return
    elseif tick == 101 then
      return start()
    elseif tick < 101 then
      return
    end
    local t = storage.changes
    for _, name in pairs({ "renamed", "rail", "cut", "lost" }) do T.work(t[name]) end
    local queue = hook("queue")
    local function trip(name) return t[name].train.valid and hook("trip", t[name].train) or nil end

    -- A stop is removed, and the game goes on. The other stops of this round haven't been looked at yet.
    for name, stop in pairs({ from_gone = "top", to_gone = "bottom" }) do
      once(name, trip(name) and queue > OTHERS / 2, function()
        t[name].train.manual_mode = true
        t[name][stop].destroy()
      end)
      if later(name, WAIT) then
        same("the trip of a removed stop ends: " .. stop, { trip(name), schedule_of(t[name].train), bars(t[name].train), t[name].train.manual_mode }, { nil, "", { 41, 41 }, true })
      end
    end

    -- Both stops get a new name: the provider before the train is there, and the requester after it has loaded.
    local r = t.renamed
    once("renamed", trip("renamed") and r.train.speed ~= 0, function()
      r.top.backer_name = "New top"
      same("the new name is in the schedule at once", schedule_of(r.train), "rail* > New top* > rail* > Bottom 2*")
      r.bottom.backer_name = "New bottom"
      same("also of the second stop", schedule_of(r.train), "rail* > New top* > rail* > New bottom*")
    end)
    once("renamed_loading", trip("renamed") and trip("renamed").stage == "loading", function()
      same("it stops at the renamed stop", r.train.station == r.top, true)
      r.top.backer_name = "Newer top"
    end)
    once("renamed_bring", trip("renamed") and trip("renamed").stage == "bring", function()
      r.bottom.backer_name = "Newer bottom"
      same("a loaded train knows the new name", schedule_of(r.train), "rail* > Newer bottom*")
      r.train.manual_mode = true
      r.bottom.backer_name = "Newest bottom"
      same("a new name doesn't end manual mode", { schedule_of(r.train), r.train.manual_mode }, { "rail* > Newest bottom*", true })
      r.train.manual_mode = false
    end)
    once("renamed_done", seen.renamed_bring and not trip("renamed"), function()
      same("the goods arrive at the renamed stop", { r.bottom_chest.get_item_count("iron-plate"), r.train.manual_mode }, { 1000, false })
      r.depot = T.halfway(r, "depot", 10)
    end)
    local errand = hook("errand", r.train)
    once("depot", errand and r.depot and r.train.station == r.depot, function() r.depot.backer_name = "New depot" end)
    if later("depot", WAIT) then
      same("a train stays at a renamed depot", { schedule_of(r.train), r.train.station == r.depot, r.train.manual_mode }, { "New depot*", true, false })
    end

    -- The rails at both stops are replaced while the train is on its way.
    local l = t.rail
    once("rail", trip("rail") and l.train.speed ~= 0, function()
      for _, stop in pairs({ l.top, l.bottom }) do
        local rail = stop.connected_rail
        stop.connected_rail.destroy()
        assert(not rail.valid)
      end
    end)
    if later("rail", WAIT) then
      same("a train without a way keeps its trip", trip("rail") ~= nil, true)
      for y = -63, 63, 2 do surface().create_entity({ name = "straight-rail", position = { l.x, y }, direction = defines.direction.north, force = "player" }) end
    end
    once("rail_done", later and seen.rail and game.tick > seen.rail + WAIT and not trip("rail"), function()
      same("with new rails the goods arrive", l.bottom_chest.get_item_count("iron-plate"), 1000)
    end)

    -- The player switches to manual mode and clears the schedule.
    once("cleared", trip("cleared") and t.cleared.train.speed ~= 0, function()
      t.cleared.train.manual_mode = true
      t.cleared.train.get_schedule().clear_records()
      T.lines(t.cleared, "bottom", {})
    end)
    if later("cleared", WAIT) then
      same("a train that the player stopped stays in manual mode", { trip("cleared"), t.cleared.train.manual_mode, bars(t.cleared.train) }, { nil, true, { 41, 41 } })
    end

    -- A train loses a locomotive and gets another trip before the next round.
    once("cut", trip("cut"), function()
      local c = t.cut
      same("slots are blocked for the first trip", bars(c.train), { 11, 1 })
      local wagon = c.train.cargo_wagons[1]
      c.train.carriages[4].destroy()
      c.train = wagon.train
      c.train.manual_mode = false
      hook("call", "trips", "start", c.train, c.top, c.bottom, { { item = "iron-plate", amount = 1000, line = 1, from_wires = {}, to_wires = {} } })
      c.train.get_schedule().clear_records()
      hook("call", "trips", "follow", c.train.id)
      same("then the wagons are as the player left them", bars(c.train), { 41, 41 })
      T.lines(c, "bottom", {})
    end)

    -- The mod that made the item is removed.
    once("lost", trip("lost"), function()
      T.lines(t.lost, "bottom", {})
      hook("lose_item", t.lost.train)
      same("a trip with an item that is gone ends", { trip("lost"), schedule_of(t.lost.train), bars(t.lost.train), t.lost.train.manual_mode }, { nil, "", { 41, 41 }, false })
    end)

    if tick == 101 + WAIT then
      same("no trip to a stop that the train can't leave again", { say(t.one_way.bottom), trip("one_way") }, { "waiting waybill.no-path-from-provider" })
    end
    if tick == 101 + 3 * WAIT then
      same("a broken wire is found although the stop sends a number", hook("look", t.count.bottom), { "waybill.wire-poles", { "waybill.red" }, { "waybill.stock" } })
      same("the stop did send a number", #(t.count.bottom.get_signals(RED) or {}), 1)
    end
    if tick == 101 + 3 * WAIT then
      same("a locomotive alone isn't sent to a depot", { hook("errand", t.alone.train), schedule_of(t.alone.train), hook("call", "trains", "not_free", hook("record", t.alone.train)) }, { nil, "", "no-wagons" })
    end
    if tick == 5990 then
      for _, name in pairs({ "from_gone", "to_gone", "renamed", "renamed_loading", "renamed_bring", "renamed_done", "depot", "rail", "rail_done", "cleared", "cut", "lost" }) do
        same("step " .. name .. " was reached", seen[name] ~= nil, true)
      end
      test.finish("changes")
    end
  end
  return run
end
