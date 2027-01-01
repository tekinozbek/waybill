-- The mishaps run: trips that end in the middle, a player who gets in the way, and settings that change at a bad moment.
local T = require("trips")
local GREEN, RED = defines.wire_connector_id.circuit_green, defines.wire_connector_id.circuit_red
local CARGO = defines.inventory.cargo_wagon

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function put(name, x, y, more)
    local data = { name = name, position = { x, y }, force = "player" }
    for key, value in pairs(more or {}) do data[key] = value end
    return assert(game.surfaces["trips"].create_entity(data), "no " .. name)
  end
  local function join(a, b, color) a.get_wire_connector(color, true).connect_to(b.get_wire_connector(color, true)) end
  local function says(stop, color, signal, count)
    local side = stop.direction == defines.direction.north and 1 or -1
    local box = put("constant-combinator", stop.position.x + 3 * side, stop.position.y + 2 * side)
    join(box, stop, color)
    signal.quality = "normal"
    box.get_or_create_control_behavior().get_section(1).set_slot(1, { value = signal, min = count })
    return box
  end
  local function trip(name) return t[name].train.valid and hook("trip", t[name].train) or nil end
  local function stage(name) return trip(name) and trip(name).stage end
  local function plates(what) return what.get_item_count("iron-plate") end
  local function iron(index, name, amount)
    local track = T.track(index)
    track.top_chest.insert({ name = "iron-plate", count = amount or 1000 })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    t[name] = track
    return track
  end
  local function wire_plate(stop)
    local plate = hook("stop", stop).points[2].entity
    join(plate, put("steel-chest", plate.position.x + 3.5, plate.position.y), GREEN)
    return plate
  end

  local function build()
    iron(0, "cleared").hold_unloading = true
    iron(1, "wagon").hold_unloading = true
    iron(2, "interrupt")
    iron(3, "manual")
    iron(4, "extra", 8000)
    iron(5, "refuel").hold_unloading = true
    T.halfway(t.refuel, "fuel", -40)
    iron(6, "dead")
    iron(7, "late")
    local track = iron(8, "back")
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = 100, smallest = 100 } })
    local slots = track.train.cargo_wagons[1].get_inventory(CARGO)
    slots.set_filter(3, "copper-plate")
    slots.set_filter(40, "iron-plate")
    slots.set_bar(41)
    t.fluid = T.track(9, true)
    T.lines(t.fluid, "top", { { way = "provide", item = "iron-plate" } })
    hook("points", t.fluid.top)
    -- What the wire asks for is up to another line.
    for index, name in pairs({ [10] = "both", [11] = "other" }) do
      t[name] = T.track(index, true)
      says(t[name].bottom, GREEN, { type = "item", name = "iron-plate" }, 500)
      T.lines(t[name], "bottom", {
        { way = "request", whole = true, wanted = { green = true }, stock = { red = true } },
        { way = name == "both" and "provide" or "request", item = "iron-plate", room = 500, stock = { red = true } },
      })
    end
    -- A depot with a train that somebody has loaded by hand.
    t.parked = T.track(12)
    t.depot = T.halfway(t.parked, "depot", -40)
    -- A wagon with a filter of a mod that will be gone.
    t.gone = T.track(13)
  end

  return function(tick)
    if tick == 1 then T.build_ground(true) return build() end
    if tick < 2 then return end
    for _, name in pairs({ "cleared", "wagon", "manual", "refuel", "back", "interrupt" }) do
      if t[name].train.valid and (name ~= "back" or seen.back) then T.work(t[name]) end
    end

    -- 1. A trip that ends with something on the train. It brings that where it is wanted.
    once("cleared", stage("cleared") == "unloading", function()
      t.cleared.train.get_schedule().clear_records()
      t.cleared.hold_unloading = nil
    end)
    once("cleared done", seen.cleared and plates(t.cleared.bottom_chest) == 1000 and not trip("cleared"), function()
      same("a train whose schedule was cleared still brings its load", { plates(t.cleared.train), t.cleared.train.manual_mode }, { 0, false })
    end)
    once("wagon", stage("wagon") == "unloading", function()
      local track = t.wagon
      for _, wagon in pairs(track.train.cargo_wagons) do
        if plates(wagon) == 0 then wagon.destroy() break end
      end
      track.train = game.surfaces["trips"].find_entities_filtered({ type = "cargo-wagon", area = { { track.x - 2, -70 }, { track.x + 2, 70 } } })[1].train
      track.train.manual_mode = false
      same("a train that lost a wagon keeps its cargo in mind", { plates(track.train), hook("record", track.train).away ~= nil }, { 1000, true })
      -- It has only one locomotive left, so it can only go north.
      track.halfway = T.halfway(track, "station", -20)
      join(put("steel-chest", track.x + 3.5, -20), track.halfway, RED)
      T.lines(track, "halfway", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    end)
    once("wagon done", seen.wagon and trip("wagon") and trip("wagon").to == t.wagon.halfway and trip("wagon").stage == "unloading")
    -- Another station of the player's own, on the way.
    once("interrupt", stage("interrupt") == "bring" and t.interrupt.train.speed ~= 0, function()
      put("train-stop", t.interrupt.x - 2, 25, { direction = defines.direction.south }).backer_name = "Detour"
      local schedule = t.interrupt.train.get_schedule()
      schedule.add_interrupt({ name = "Detour", conditions = {}, targets = { { station = "Detour", wait_conditions = { { type = "time", ticks = 60 } } } } })
      schedule.activate_interrupt(#schedule.get_interrupts())
    end)
    if later("interrupt", 70) then same("the interrupt goes first", { trip("interrupt"), hook("call", "trains", "not_free", hook("record", t.interrupt.train)) }, { nil, "elsewhere" }) end
    once("interrupt done", seen.interrupt and plates(t.interrupt.bottom_chest) == 1000, function() end)

    -- 2. The player switches to manual mode just after a trip.
    once("manual", tick > 200 and not trip("manual") and plates(t.manual.bottom_chest) == 1000)
    if later("manual", 2) then t.manual.train.manual_mode = true end
    if later("manual", 200) then same("manual mode stays on after a trip", t.manual.train.manual_mode, true) end

    -- 3. More on the train than was ordered.
    once("extra", stage("extra") == "loading", function() t.extra.train.insert({ name = "iron-plate", count = 1000 }) end)
    once("extra leaves", stage("extra") == "bring", function()
      t.extra.train.insert({ name = "iron-plate", count = 1500 })
      local stop = hook("stop", t.extra.bottom)
      same("a trip that goes well can be ended, too", hook("call", "train_panel", "may_send_away", hook("record", t.extra.train)), true)
      same("all of it counts as on the way", hook("call", "trips", "coming", stop, stop.lines[1], "iron-plate"), 2500)
    end)

    -- 4. A train that gets fuel isn't sent on before it's full.
    once("refuel", stage("refuel") == "unloading", function()
      T.fuel(t.refuel.train, 1)
      T.lines(t.refuel, "bottom", {})
      hook("call", "away", "send", t.refuel.train.id)
    end)
    once("refuel goes", seen.refuel and hook("errand", t.refuel.train), function()
      local other = put("train-stop", t.refuel.x - 2, 20, { direction = defines.direction.south })
      other.backer_name = "Other"
      hook("call", "stops", "set_kind", other, "station")
      hook("set", other, { size = "LCCL", lines = { { id = 1, way = "request", item = "iron-plate", room = 5000, hold = 0 } } })
      join(put("steel-chest", other.position.x - 1.5, 20), other, RED)
      t.refuel.other = other
    end)
    once("refuel done", seen["refuel goes"] and not hook("errand", t.refuel.train), function()
      local coal = t.refuel.train.locomotives.front_movers[1].burner.inventory.get_item_count("coal")
      same("it only goes on with fuel", coal > 50, true)
    end)
    once("refuel leaves", seen["refuel done"] and trip("refuel") and trip("refuel").to == t.refuel.other)

    -- 5. A wire point says nothing without its stop.
    once("dead", tick > 60 and stage("dead") == "loading", function() t.plate = wire_plate(t.dead.top) end)
    local function signal() return t.plate.get_signal({ type = "item", name = "iron-plate" }, GREEN) end
    if later("dead", 60) then
      same("a wire point asks while its train loads", signal(), 1000)
      t.dead.top.die()
    end
    if later("dead", 70) then same("and not when its stop is gone", { t.plate.valid, signal() }, { true, 0 }) end

    -- 6. A train that waited too long moves on.
    once("late", stage("late") == "loading")
    if seen.late and tick > seen.late + 1950 and stage("late") == "loading" and not t.late.filled then
      t.late.filled = trip("late").late
      t.late.train.insert({ name = "iron-plate", count = 1000 })
    end
    once("late leaves", stage("late") == "bring", function()
      same("it was late, and isn't any more", { t.late.filled, trip("late").late, hook("call", "trips", "describe", trip("late"))[1] }, { true, nil, "waybill.trip-bring" })
    end)

    -- 7. A slot at the back that only takes this item.
    once("back", stage("back") == "loading", function()
      local slots = t.back.train.cargo_wagons[1].get_inventory(CARGO)
      same("no other slot is open", { slots.can_insert("copper-plate"), slots.can_insert("coal"), slots.insert({ name = "iron-plate", count = 4000 }) }, { false, false, 100 })
    end)
    once("back done", seen.back and stage("back") == "bring", function()
      local slots = t.back.train.cargo_wagons[1].get_inventory(CARGO)
      local filters = {}
      for i = 1, 40 do local filter = slots.get_filter(i) if filter then filters[#filters + 1] = i .. " " .. filter.name end end
      same("the player's filters and bar come back", { filters, slots.get_bar() }, { { "3 copper-plate", "40 iron-plate" }, 41 })
    end)

    -- 8. A station changes from items to a fluid, and a wire point stays because of its wire.
    if tick == 20 then
      local f = t.fluid
      f.plate = wire_plate(f.top)
      f.train = T.train(f.x, 0, "fluid-wagon")
      T.join(f)
      for name, count in pairs({ top = 300000, bottom = 0 }) do
        hook("set", f[name], { size = "LFFL" })
        says(f[name], RED, { type = "fluid", name = "water" }, count)
      end
      T.lines(f, "top", { { way = "provide", item = "fluid/water" } })
      T.lines(f, "bottom", { { way = "request", item = "fluid/water", room = 400000 } })
    end
    once("fluid", t.fluid.train and stage("fluid") == "loading")
    if later("fluid", 60) then
      same("a wire point under a fluid wagon says what it needs", { t.fluid.plate.valid, t.fluid.plate.get_signal({ type = "fluid", name = "water" }, GREEN) }, { true, 50000 })
      for _, wagon in pairs(t.fluid.train.fluid_wagons) do wagon.insert_fluid({ name = "water", amount = 50000 }) end
    end
    once("fluid leaves", seen.fluid and stage("fluid") == "bring")

    -- 9. A wire that another line takes care of.
    if tick == 300 then
      same("a wire asks for what the stop provides", { say(t.both.bottom, 1), hook("status", t.both.bottom, 1).text[2][3][1] }, { "waiting waybill.for-item", "waybill.wire-both-ways" })
      same("a wire asks for what another line requests", say(t.other.bottom, 1), "fine waybill.wire-other-lines")
    end

    -- 10. What a depot says about a train that isn't ready.
    once("parked", t.parked.train.station == t.depot, function()
      same("a train may still be served at a depot", hook("call", "train_panel", "status", hook("record", t.parked.train))[1], "waybill.train-settling")
    end)
    if later("parked", 800) then
      same("then it waits there", hook("call", "train_panel", "status", hook("record", t.parked.train))[1], "waybill.errand-depot-there")
      t.parked.train.insert({ name = "coal", count = 5 })
      same("with cargo, it isn't ready", hook("call", "train_panel", "status", hook("record", t.parked.train))[1], "waybill.train-cargo")
    end

    -- 11. A quality that wagon filters used is gone.
    if tick == 50 then
      t.gone.top_chest.insert({ name = "iron-plate", count = 1000 })
      hook("record", t.gone.train).facts = nil
      hook("lose_quality", t.gone.train)
      same("what the wagons take is looked at again", hook("record", t.gone.train).facts, nil)
      T.lines(t.gone, "top", { { way = "provide", item = "iron-plate" } })
      T.lines(t.gone, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    end
    once("gone", trip("gone"))

    if tick == 6990 then
      for _, name in ipairs({ "cleared done", "wagon done", "interrupt done", "manual", "extra leaves", "refuel done", "refuel leaves", "dead", "late leaves", "back done", "fluid leaves", "parked", "gone" }) do
        same("in time: " .. name, seen[name] ~= nil, true)
      end
      test.finish("mishaps")
    end
  end
end
