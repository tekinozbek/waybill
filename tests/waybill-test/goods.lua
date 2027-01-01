-- The goods run: fluids with real pumps, and items of better quality.
local T = require("trips")
local RED = defines.wire_connector_id.circuit_red
local CARGO = defines.inventory.cargo_wagon
local WAIT = 150 -- ticks for the mod to see a change
local WATER = "fluid/water"

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local quality = script.active_mods.quality ~= nil
  local t, seen = {}, {}
  local function once(name, when, run)
    if not seen[name] and when then seen[name] = game.tick run() end
  end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function put(name, x, y, direction)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function line(way, item, more)
    local new = { way = way, item = item }
    for key, value in pairs(more or {}) do new[key] = value end
    return new
  end
  local function trip(name) return hook("trip", t[name].train) end

  -- What the wire of a stop says, without a tank.
  local function says(stop, amount)
    local asks = put("constant-combinator", stop.position.x + 2.5 * (stop.direction == defines.direction.north and 1 or -1), stop.position.y + 2)
    asks.get_wire_connector(RED, true).connect_to(stop.get_wire_connector(RED, true))
    asks.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "fluid", name = "water", quality = "normal" }, min = amount })
    return asks
  end

  local function fluid_track(index)
    local track = T.track(index, true)
    for _, stop in pairs({ track.top, track.bottom }) do hook("set", stop, { size = "LFFL" }) end
    track.train = T.train(track.x, 0, "fluid-wagon")
    T.join(track)
    return track
  end

  -- One track where all trains stand at the same places. Inserters are on one side of it and pumps on the other.
  local function any_track(index)
    local a = T.track(index, true)
    for name, side in pairs({ top = 1, bottom = -1 }) do
      local stop = a[name]
      local x, y = a.x + 2 * side, stop.position.y
      hook("set", stop, { size = "L**L" })
      put("electric-energy-interface", x + 7 * side, y + 14 * side)
      for _, d in pairs({ 6, 20 }) do put("substation", x + 4 * side, y + d * side) end
      for _, d in pairs({ 10, 17 }) do
        put("pump", x, y + d * side, defines.direction.west)
        if name == "top" then
          put("infinity-pipe", x + 1.5, y + d).set_infinity_pipe_filter({ name = "water", percentage = 1 })
        else
          a.drains = a.drains or {}
          a.drains[#a.drains + 1] = put("storage-tank", x - 2.5, y - d - 1)
        end
        for near = -2, 2 do
          put("fast-inserter", a.x - 1.5 * side, y + d * side + near, defines.direction.west)
          local chest = put("steel-chest", a.x - 2.5 * side, y + d * side + near)
          if name == "top" then chest.insert({ name = "iron-plate", count = 1000 }) end
        end
      end
    end
    -- Oil at the same wagons. The wire points say which pump works.
    hook("points", a.top)
    for i, d in ipairs({ 10, 17 }) do
      local x, y, point = a.x + 2, a.top.position.y + d, hook("stop", a.top).points[i + 1].entity
      put("infinity-pipe", x + 1.5, y - 2).set_infinity_pipe_filter({ name = "crude-oil", percentage = 1 })
      for fluid, pump in pairs({ water = game.surfaces["trips"].find_entity("pump", { x, y }), ["crude-oil"] = put("pump", x, y - 2, defines.direction.west) }) do
        point.get_wire_connector(RED, true).connect_to(pump.get_wire_connector(RED, true))
        local control = pump.get_or_create_control_behavior()
        control.circuit_enable_disable = true
        control.circuit_condition = { first_signal = { type = "fluid", name = fluid }, comparator = ">", constant = 0 }
      end
    end
    local has = says(a.top, 300000).get_or_create_control_behavior().get_section(1)
    has.set_slot(2, { value = { type = "item", name = "iron-plate", quality = "normal" }, min = 10000 })
    T.lines(a, "top", { line("provide", WATER), line("provide", "iron-plate") })
    return a
  end
  -- Another train on the same track, with these wagons. What it should get is the only thing that the other stop wants.
  local function next_train(track, wagons, item)
    if track.train then for _, car in pairs(track.train.carriages) do car.destroy() end end
    track.train = T.train(track.x, 0, wagons[1], wagons[2])
    T.fuel(track.train, 50)
    T.join(track)
    T.lines(track, "bottom", { line("request", item, { room = item == WATER and 100000 or 100, smallest = item ~= WATER and 100 or nil }) })
  end

  local function build()
    t.any = any_track(6)
    next_train(t.any, { "cargo-wagon", "fluid-wagon" }, "iron-plate")

    local f = fluid_track(0)
    for name, side in pairs({ top = 1, bottom = -1 }) do
      local stop = f[name]
      local x, y = f.x + 2 * side, stop.position.y
      put("electric-energy-interface", x + 7 * side, y + 14 * side)
      for _, d in pairs({ 6, 20 }) do put("substation", x + 4 * side, y + d * side) end
      for _, d in pairs({ 10, 17 }) do
        -- A pump moves things the way it points.
        put("pump", x, y + d * side, defines.direction.west)
        if name == "top" then
          put("infinity-pipe", x + 1.5, y + d).set_infinity_pipe_filter({ name = "water", percentage = 1 })
        else
          f.drains = f.drains or {}
          f.drains[#f.drains + 1] = put("storage-tank", x - 2.5, y - d - 1)
        end
      end
    end
    says(f.top, 150000)
    f.here = says(f.bottom, 1000)
    T.lines(f, "top", { line("provide", WATER) })
    T.lines(f, "bottom", { line("request", WATER, { room = 60000 }) })
    t.fluid = f
    -- A wire that asks for a fluid.
    local w = fluid_track(2)
    says(w.top, 300000)
    says(w.bottom, 120000)
    T.lines(w, "top", { { way = "provide", whole = true } })
    T.lines(w, "bottom", { { way = "request", whole = true, wanted = { red = true }, stock = { green = true } } })
    local tank = put("storage-tank", w.bottom.position.x - 4, w.bottom.position.y)
    tank.get_wire_connector(defines.wire_connector_id.circuit_green, true).connect_to(w.bottom.get_wire_connector(defines.wire_connector_id.circuit_green, true))
    t.wire = w
    -- A train for items can't carry a fluid.
    local c = T.track(3)
    says(c.top, 300000)
    says(c.bottom, 0)
    T.lines(c, "top", { line("provide", WATER) })
    T.lines(c, "bottom", { line("request", WATER, { room = 200000 }) })
    t.cargo = c

    if not quality then return end
    -- Rare iron, next to normal iron that must stay.
    local q = T.track(4)
    q.top_chest.insert({ name = "iron-plate", count = 1500 })
    q.top_chest.insert({ name = "iron-plate", count = 1500, quality = "rare" })
    local first = q.train.cargo_wagons[1].get_inventory(CARGO)
    first.set_filter(1, { quality = "rare", comparator = "=" })
    first.set_filter(2, { name = "iron-plate", quality = "uncommon", comparator = "≥" })
    first.set_filter(3, { name = "iron-plate", quality = "normal", comparator = "=" })
    T.lines(q, "top", { { way = "provide", whole = true } })
    T.lines(q, "bottom", { line("request", "iron-plate/rare", { room = 1000, smallest = 1000 }) })
    t.rare = q
    -- Only slots for normal iron are left.
    local n = T.track(5)
    n.top_chest.insert({ name = "iron-plate", count = 1500, quality = "rare" })
    for _, wagon in pairs(n.train.cargo_wagons) do for i = 1, 40 do wagon.get_inventory(CARGO).set_filter(i, "iron-plate") end end
    T.lines(n, "top", { line("provide", "iron-plate/rare") })
    T.lines(n, "bottom", { line("request", "iron-plate/rare", { room = 1000, smallest = 1000 }) })
    t.normal = n
  end

  return function(tick)
    if tick == 1 then T.build_ground() return build() end
    local f = t.fluid
    for _, track in pairs({ f, t.any }) do for _, tank in pairs(track.drains) do tank.clear_fluid_inside() end end
    if tick == 2 * WAIT then
      same("a train with both kinds of wagons doesn't fit", { say(t.any.bottom), trip("any") }, { "waiting waybill.no-fit" })
      next_train(t.any, { "cargo-wagon", "cargo-wagon" }, "iron-plate")
      same("less than a train brings", { say(f.bottom), hook("status", f.bottom, 1).text[2] }, { "waiting waybill.fluid-too-little", "60,000" })
      T.lines(f, "bottom", { line("request", WATER, { room = 100500 }) })
      same("a wagon for items doesn't fit a fluid", say(t.cargo.bottom), "waiting waybill.no-fit")
      local w = trip("wire")
      same("a wire asks for a fluid", { w and w.load[1].item, w and w.load[1].amount, w and w.small }, { WATER, 100000, false })
      same("the rest waits for room", hook("call", "trips", "coming", hook("stop", t.wire.bottom), hook("stop", t.wire.bottom).lines[1], WATER), 100000)
      if quality then
        local q = trip("rare")
        same("rare iron is sent", q and q.load[1].item, "iron-plate/rare")
        same("no slot takes rare iron", say(t.normal.bottom), "waiting waybill.no-fit")
        local first = t.rare.train.cargo_wagons[1].get_inventory(CARGO)
        same("rare slots are used first", { first.get_filter(1).name, first.get_filter(2).quality, first.get_filter(3).quality, first.get_filter(4).quality }, { "iron-plate", "rare", "normal", "rare" })
      end
    end
    if tick == 4 * WAIT then
      same("room for less than a load", say(f.bottom), "fine waybill.fluid-room")
      T.lines(f, "bottom", { line("request", WATER, { room = 150000 }) })
    end
    once("sent", tick > 4 * WAIT and trip("fluid"), function()
      same("a fluid fills all fluid wagons", { trip("fluid").load[1].item, trip("fluid").load[1].amount, #trip("fluid").wagons }, { WATER, 100000, 2 })
    end)
    once("bring", seen.sent and trip("fluid") and trip("fluid").stage == "bring", function()
      same("pumps filled the train", f.train.get_fluid_count("water"), 100000)
      T.lines(f, "bottom", { line("request", WATER, { room = 5000 }) })
    end)
    once("done", seen.bring and not trip("fluid"), function()
      same("and emptied it", { f.train.get_fluid_count("water"), f.train.manual_mode }, { 0, false })
    end)
    once("items", tick > 2 * WAIT and trip("any") and trip("any").stage == "bring", function()
      local train = t.any.train
      same("a train for items comes, and the pumps do nothing", { train.get_item_count("iron-plate") >= 100, train.get_fluid_count("water") }, { true, 0 })
    end)
    once("items done", seen.items and not trip("any"), function()
      same("the inserters emptied it", t.any.train.get_item_count("iron-plate"), 0)
      next_train(t.any, { "fluid-wagon", "fluid-wagon" }, WATER)
    end)
    once("water", seen["items done"] and trip("any") and trip("any").stage == "bring", function()
      same("then a train for a fluid comes to the same stops", { t.any.train.get_fluid_count("water"), t.any.train.get_fluid_count("crude-oil"), t.any.train.get_item_count("iron-plate") }, { 100000, 0, 0 })
    end)
    once("water done", seen.water and not trip("any"), function() same("the pumps emptied it", t.any.train.get_fluid_count("water"), 0) end)
    if quality then
      T.work(t.rare)
      once("rare", tick > 2 * WAIT and not trip("rare"), function()
        local chest, first = t.rare.bottom_chest, t.rare.train.cargo_wagons[1].get_inventory(CARGO)
        same("rare iron arrives", { chest.get_item_count({ name = "iron-plate", quality = "rare" }), chest.get_item_count({ name = "iron-plate", quality = "normal" }) }, { 1000, 0 })
        same("the player's filters are back", { first.get_filter(1).name or "none", first.get_filter(2).comparator, first.get_filter(4) }, { "none", "≥" })
      end)
    end
    if tick == 7990 then
      for _, name in pairs({ "sent", "bring", "done", "items", "items done", "water", "water done", quality and "rare" or nil }) do same("step " .. name .. " was reached", seen[name] ~= nil, true) end
      same("a fluid is a full load, also when a cargo wagon is empty", hook("call", "trains", "is_full", { { any = 40, only = {} } }, { { item = "fluid/water", amount = 1 } }), true)
      local function fits(size, stop) return hook("call", "trains", "fits", { front = true, size = size }, { kind = "station", size = stop }) end
      local function both(size, stop) return hook("call", "trains", "fits", { front = true, back = true, size = size }, { kind = "station", size = stop }) end
      same("any wagon, but all of the same kind", { fits("LLCCC", "LL***"), fits("LLFF", "LL***"), fits("LLCF", "LL***"), fits("LLL", "L**"), fits("LACC", "L***"), fits("L?CC", "L***") }, { true, true, false, true, false, false })
      same("the other places don't count", { fits("LCFF", "LC**"), fits("LCFC", "LC**"), fits("LFFF", "LC**") }, { true, false, false })
      same("with locomotives at both ends", { both("LCCL", "L**L"), both("LCCL", "L**C"), both("LFFL", "LF*L"), both("LFCL", "LF*L") }, { true, true, true, false })
      test.finish("goods")
    end
  end
end
