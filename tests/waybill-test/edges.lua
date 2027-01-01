-- The edges run: a player's own interrupts and trains, turns between stops, and unusual numbers on wires.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}

  local function once(name, when, run)
    if not seen[name] and when then seen[name] = game.tick if run then run() end end
  end
  local function put(name, x, y, more)
    local data = { name = name, position = { x, y }, force = "player" }
    for key, value in pairs(more or {}) do data[key] = value end
    return assert(game.surfaces["trips"].create_entity(data), "no " .. name)
  end
  local function trip(name) return hook("trip", t[name].train) end
  local function iron(index, amount)
    local track = T.track(index)
    track.top_chest.insert({ name = "iron-plate", count = amount })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = amount, smallest = T.smallest(amount) } })
    return track
  end
  -- A combinator with these numbers, on this color of a stop.
  local function send(stop, color, x, items)
    local box = put("constant-combinator", x, stop.position.y + 2)
    box.get_wire_connector(color, true).connect_to(stop.get_wire_connector(color, true))
    local section = box.get_or_create_control_behavior().get_section(1)
    for i, item in ipairs(items) do section.set_slot(i, { value = { type = "item", name = item[1], quality = "normal" }, min = item[2] }) end
    return box
  end
  local function detour(train, station)
    local schedule = train.get_schedule()
    schedule.add_interrupt({ name = "Detour", conditions = {}, targets = { { station = station, wait_conditions = { { type = "time", ticks = 60 } } } } })
    schedule.activate_interrupt(#schedule.get_interrupts())
  end
  local function plain_stop(track, y, name)
    local stop = put("train-stop", track.x + 2, y, { direction = defines.direction.north })
    stop.backer_name = name
    return stop
  end

  local function build()
    -- 1. The player's interrupt sends a train away while it is on its way to load. The game then removes the stops of the
    -- trip, so the trip ends, and a new one starts.
    t.interrupt = iron(0, 1000)
    plain_stop(t.interrupt, -30, "Detour 0")
    -- 2. The same on the way to a depot.
    t.errand = T.track(1)
    t.errand_stop = T.halfway(t.errand, "depot", -40)
    hook("set", t.errand_stop, { networks = {} })
    plain_stop(t.errand, -20, "Detour 1")
    -- 3. A stop is switched off while a train brings something.
    t.off = iron(2, 1000)
    -- 4. A train that Waybill doesn't send is on its way to the only fuel stop.
    t.fuel = T.track(3)
    T.fuel(t.fuel.train, 2)
    t.fuel_stop = T.halfway(t.fuel, "fuel", -40)
    -- 5. Two stops that want the same take turns.
    t.turns = T.track(4)
    t.turns.top_chest.insert({ name = "iron-plate", count = 400 })
    local other = put("train-stop", t.turns.x - 2, 20, { direction = defines.direction.south })
    other.backer_name = "Other"
    hook("call", "stops", "set_kind", other, "station")
    hook("set", other, { size = "LCCL" })
    local chest = put("steel-chest", other.position.x - 1.5, 20)
    chest.get_wire_connector(RED, true).connect_to(other.get_wire_connector(RED, true))
    t.turns.other, t.other_chest = other, chest
    T.lines(t.turns, "top", { { way = "provide", item = "iron-plate" } })
    for _, name in pairs({ "bottom", "other" }) do T.lines(t.turns, name, { { way = "request", item = "iron-plate", room = 100000, smallest = 200 } }) end
    t.order = {}
    -- 6. Numbers on wires.
    t.numbers = T.track(5, true)
    local top, bottom = t.numbers.top, t.numbers.bottom
    send(top, GREEN, t.numbers.x + 6, { { "iron-plate", -300 }, { "coal", -5 }, { "stone", 0 }, { "copper-plate", 100 } })
    t.numbers.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(t.numbers, "top", { { way = "provide", whole = true, stock = { red = true, green = true } } })
    -- 7. More items than a stop looks at in one round.
    t.many = T.track(6)
    local items, asks = {}, {}
    for name, prototype in pairs(prototypes.item) do
      if #items < 14 and prototype.stack_size >= 50 and not prototype.hidden and prototype.type == "item" then items[#items + 1] = name end
    end
    for i, name in ipairs(items) do asks[i] = { name, 10 } end
    t.items = items
    for _, name in ipairs(items) do t.many.top_chest.insert({ name = name, count = 10 }) end
    send(t.many.bottom, GREEN, t.many.x - 6, asks)
    T.lines(t.many, "top", { { way = "provide", whole = true } })
    T.lines(t.many, "bottom", { { way = "request", whole = true, wanted = { green = true }, stock = { red = true } } })
    -- 8. A full train has 8,000, so it only comes at 1,000 or less.
    t.full = T.track(7)
    for dy = 0, 1 do
      local chest = dy == 0 and t.full.top_chest or game.surfaces["trips"].create_entity({ name = "steel-chest", position = { t.full.top_chest.position.x, t.full.top_chest.position.y + 1 }, force = "player" })
      chest.insert({ name = "iron-plate", count = 4000 })
      chest.get_wire_connector(defines.wire_connector_id.circuit_red, true).connect_to(t.full.top.get_wire_connector(defines.wire_connector_id.circuit_red, true))
    end
    t.full.bottom_chest.insert({ name = "iron-plate", count = 1001 })
    T.lines(t.full, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(t.full, "bottom", { { way = "request", item = "iron-plate", room = 9000 } })
    -- 9. Two lines with their own smallest load: one is big enough, the other isn't.
    t.mixed = T.track(8)
    t.mixed.top_chest.insert({ name = "iron-plate", count = 500 })
    t.mixed.top_chest.insert({ name = "copper-plate", count = 300 })
    T.lines(t.mixed, "top", { { way = "provide", whole = true } })
    T.lines(t.mixed, "bottom", { { way = "request", item = "iron-plate", room = 5000, smallest = 500 }, { way = "request", item = "copper-plate", room = 5000, smallest = 400 } })
  end

  return function(tick)
    if tick == 1 then
      T.build_ground(true)
      return build()
    end
    if tick < 2 then return end
    for _, name in pairs({ "interrupt", "off", "turns", "many" }) do T.work(t[name]) end

    once("interrupt", trip("interrupt") and t.interrupt.train.speed ~= 0, function() detour(t.interrupt.train, "Detour 0") end)
    once("interrupt back", seen.interrupt and t.interrupt.bottom_chest.get_item_count("iron-plate") == 1000 and not trip("interrupt"), function()
      same("a player's interrupt leaves no slot blocked, and everything still arrives", test.bars(t.interrupt.train), { 41, 41 })
    end)

    once("errand", hook("errand", t.errand.train), function() detour(t.errand.train, "Detour 1") end)
    once("errand back", seen.errand and tick > seen.errand + 400 and t.errand.train.station == t.errand_stop, function()
      same("a train goes to its depot after a player's interrupt", hook("errand", t.errand.train) ~= nil, true)
    end)

    once("off", trip("off") and trip("off").stage == "bring", function() hook("call", "stops", "set_kind", t.off.bottom) end)
    once("off done", seen.off and not trip("off"), function()
      same("a trip to a stop that is switched off still ends there", { t.off.bottom_chest.get_item_count("iron-plate"), #t.off.train.get_contents() }, { 1000, 0 })
    end)

    if tick == 5 then
      -- It has no path yet, so it only says where it wants to go.
      local cars = T.train(t.fuel.x, 45)
      cars.get_schedule().add_record({ station = t.fuel_stop.backer_name, wait_conditions = { { type = "time", ticks = 100000 } } })
      cars.manual_mode = false
      t.outside = cars
    end
    if tick > 60 and tick < 1500 and hook("errand", t.fuel.train) and t.fuel_stop.trains_count > 1 then t.two = true end
    if tick == 1500 then same("no train goes to a fuel stop that another one is on its way to", t.two or false, false) end

    local now = trip("turns")
    if now and now.to ~= t.last then
      t.order[#t.order + 1] = now.to == t.turns.other and "other" or "bottom"
      t.last = now.to
    elseif not now then
      t.last = nil
      if t.turns.top_chest.get_item_count() == 0 then t.turns.top_chest.insert({ name = "iron-plate", count = 400 }) end
    end
    if now and t.turns.train.station == t.turns.other and now.stage == "unloading" then
      local moved = t.turns.train.remove_item({ name = "iron-plate", count = 400 })
      if moved > 0 then t.other_chest.insert({ name = "iron-plate", count = moved }) end
    end
    -- Both began to wait in the same round, so the first turn says nothing.
    once("turns", #t.order >= 5, function()
      same("two stops take turns", { t.order[2] ~= t.order[3], t.order[3] ~= t.order[4], t.order[4] ~= t.order[5] }, { true, true, true })
    end)

    if tick == 400 then
      local got = {}
      local stop = hook("stop", t.numbers.top)
      for name, count in pairs(hook("call", "wires", "read", stop, { red = true, green = true })) do got[name] = count end
      same("both wires count together, and nothing below zero is there", got, { ["iron-plate"] = 700, ["copper-plate"] = 100 })
      same("no train comes before there is room for a full one", { trip("full"), say(t.full.bottom), hook("status", t.full.bottom, 1).text[4] }, { nil, "fine waybill.room-full", "1,000" })
      t.full.bottom_chest.remove_item({ name = "iron-plate", count = 1 })
      local load = {}
      for _, part in ipairs(trip("mixed") and trip("mixed").load or {}) do load[part.item] = part.amount end
      same("each line keeps its own smallest load", load, { ["iron-plate"] = 500 })
    end
    if tick == 800 then
      same("then it does", trip("full") and trip("full").load[1].amount, 8000)
    end
    once("many", tick > 100 and (function()
      for _, name in ipairs(t.items) do if t.many.bottom_chest.get_item_count(name) < 10 then return false end end
      return true
    end)(), function() same("a wire with many items gets them all", #t.items, 14) end)

    if tick == 8990 then
      for _, name in ipairs({ "interrupt back", "errand back", "off done", "turns", "many" }) do
        if not seen[name] then same("done in time: " .. name, false, true) end
      end
      test.finish("edges")
    end
  end
end
