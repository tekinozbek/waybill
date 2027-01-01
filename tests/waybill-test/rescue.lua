-- The rescue run: what can go wrong at a bad moment. Each case has its own tracks, and is a function that builds them and
-- gives the function for each tick.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local CARGO = defines.inventory.cargo_wagon
local NORTH, EAST = defines.direction.north, defines.direction.east

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local cases, seen, tracks = {}, {}, 0
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function trip(train) return hook("trip", train) end
  local function stage(train) return trip(train) and trip(train).stage end
  local function errand(train) return hook("errand", train) end
  local function at(train, stop) return hook("call", "trains", "is_at", train, stop) end
  local function put(name, x, y, direction)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function join(a, b, color) a.get_wire_connector(color or RED, true).connect_to(b.get_wire_connector(color or RED, true)) end
  local function next_track()
    tracks = tracks + 1
    return T.track(tracks - 1)
  end
  local function halfway(track, kind, y)
    local stop = T.halfway(track, kind, y)
    stop.backer_name = kind .. " " .. stop.unit_number -- the game shares the train limit of stops with the same name
    hook("set", stop, { networks = { [track.network] = true } })
    return stop
  end
  local function ask(track, room, smallest) T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = room, smallest = smallest or T.smallest(room) } }) end
  local function iron(amount, room)
    local track = next_track()
    track.top_chest.insert({ name = "iron-plate", count = amount })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    ask(track, room)
    return track
  end
  local function second(track, y)
    track.second = T.train(track.x, y)
    hook("join", track.second, { [track.network] = true })
    track.second.manual_mode = false
  end
  local function empty(train)
    for _, side in pairs(train.locomotives) do
      for _, locomotive in pairs(side) do locomotive.burner.inventory.clear() locomotive.burner.remaining_burning_fuel = 0 end
    end
  end

  -- The rail at a depot is destroyed after a round has made its list of depots.
  cases[#cases + 1] = function()
    local track = next_track()
    local depot = halfway(track, "depot", -20)
    track.train.manual_mode = true
    return function(tick)
      if tick ~= 100 then return end
      track.train.manual_mode = false
      hook("call", "errands", "start_round")
      depot.connected_rail.destroy()
      local record = hook("record", track.train)
      record.resting = true
      local works = pcall(hook, "call", "errands", "look", record)
      same("a depot that has just lost its rail stops nothing", { works, depot.connected_rail == nil }, { true, true })
      same("and no train is sent there", errand(track.train), nil)
      put("straight-rail", track.x, -19, NORTH)
      hook("call", "errands", "look", record)
      same("with a rail again, a depot gets the train", errand(track.train) and errand(track.train).kind, "depot")
    end
  end

  -- A train is sent to another stop with the same name, while the stop that it brings its load to has no rail.
  cases[#cases + 1] = function()
    local track = iron(1000, 1000)
    local twin = put("train-stop", track.x + 2, -30, NORTH)
    twin.backer_name, twin.train_stop_priority = track.top.backer_name, 200
    local rail
    return function(tick)
      T.work(track)
      once("lost", tick > 70 and trip(track.train), function()
        rail = track.bottom.connected_rail.position
        track.bottom.connected_rail.destroy()
        track.train.get_schedule().go_to_station(2)
        track.train.recalculate_path(true)
      end)
      once("lost there", track.train.station == twin)
      if later("lost there", 300) then
        same("a lost train keeps its trip while the next stop has no rail", { stage(track.train), track.bottom.connected_rail == nil }, { "pick-up", true })
        put("straight-rail", rail.x, rail.y, NORTH)
      end
      if tick == 6000 then
        same("with the rail back, its load arrives", { seen["lost there"] ~= nil, trip(track.train), track.bottom_chest.get_item_count("iron-plate") }, { true, nil, 1000 })
      end
    end
  end

  -- A train has no fuel left at a station, after it has unloaded or loaded there. Another one is free.
  cases[#cases + 1] = function()
    local track, loaded = iron(4000, 1000), iron(4000, 1000)
    halfway(track, "depot", -35)
    return function()
      T.work(track) T.work(loaded)
      once("tank", stage(track.train) == "unloading", function() empty(track.train) end)
      if later("tank", 300) then
        same("a train without fuel can't go to its depot", { errand(track.train).kind, at(track.train, track.bottom) }, { "depot", true })
        second(track, -10)
        track.bottom_chest.clear_items_inside()
      end
      if later("tank", 800) then
        same("no train is sent to the station where it stands", { trip(track.second), say(track.bottom) }, { nil, "waiting waybill.in-the-way-stopped" })
        T.fuel(track.train, 50)
      end
      if later("tank", 1200) then same("with fuel, it goes on", trip(track.train) ~= nil or trip(track.second) ~= nil, true) end

      once("loaded", stage(loaded.train) == "loading", function() empty(loaded.train) end)
      if later("loaded", 200) then
        same("a loaded train without fuel doesn't leave", { stage(loaded.train), at(loaded.train, loaded.top) }, { "bring", true })
        second(loaded, 34)
        ask(loaded, 2000, 1000)
      end
      if later("loaded", 700) then
        -- The line says first what the train on its way does, and then why no other one comes.
        local text = hook("status", loaded.bottom, 1).text
        same("no train is sent to the provider where it stands", { trip(loaded.second), text[2][1], text[4] and text[4][1] }, { nil, "waybill.way-no-fuel", "waybill.in-the-way-stopped" })
      end
    end
  end

  -- The player switches a train to manual mode while it loads. In one case it has waited there for too long before.
  cases[#cases + 1] = function()
    local late, manual = iron(4000, 1000), iron(4000, 1000)
    local function held() return hook("call", "trips", "held", late.top) end
    return function()
      once("late", stage(late.train) == "loading", function() second(late, 34) end)
      if later("late", 2000) then ask(late, 2000, 1000) end
      if later("late", 2300) then
        same("a train that waits too long keeps others away", { held(), trip(late.second) }, { late.train.id, nil })
        late.train.manual_mode = true
      end
      if later("late", 2700) then
        same("also in manual mode", { at(late.train, late.top), held(), trip(late.second) }, { true, late.train.id, nil })
        late.train.manual_mode = false
      end
      if later("late", 3000) then
        same("and in automatic mode again", { stage(late.train), held(), trip(late.second) }, { "loading", late.train.id, nil })
        late.train.insert({ name = "iron-plate", count = 1000 })
      end
      if later("late", 3200) then same("until it leaves", { stage(late.train), held() }, { "bring" }) end

      once("by hand", stage(manual.train) == "loading", function()
        second(manual, 34)
        manual.train.manual_mode = true
        ask(manual, 2000, 1000)
      end)
      if later("by hand", 500) then
        same("no train is sent to a station where one on a trip stands in manual mode", { at(manual.train, manual.top), trip(manual.second) }, { true, nil })
        manual.train.manual_mode = false
      end
      if later("by hand", 1000) then same("in automatic mode, another one can come", trip(manual.second) ~= nil, true) end
    end
  end

  -- The player sends a train away that has cargo and little fuel. Another station has room for its cargo.
  cases[#cases + 1] = function()
    local track = iron(1000, 1000)
    track.hold_unloading = true
    track.fuel = halfway(track, "fuel", 10)
    track.half = halfway(track, "station", -40)
    track.half.trains_limit = 0
    join(put("steel-chest", track.x + 3.5, -40), track.half)
    T.lines(track, "half", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    return function()
      T.work(track)
      once("away", stage(track.train) == "unloading", function()
        T.fuel(track.train, 5)
        track.half.trains_limit = nil
        hook("call", "away", "send", track.train.id)
        same("a train low on fuel doesn't bring its cargo somewhere else first", trip(track.train), nil)
      end)
      if later("away", 200) then same("it gets fuel", errand(track.train) and errand(track.train).kind, "fuel") end
      if later("away", 600) then T.fuel(track.train, 150) end
      once("away later", seen.away and trip(track.train), function()
        same("and then it goes to the other station", { trip(track.train).to == track.half, hook("call", "errands", "fuel", track.train) > 0.25 }, { true, true })
      end)
      if game.tick == 6000 then same("step away later was reached", seen["away later"] ~= nil, true) end
    end
  end

  -- The player upgrades a wagon while it loads. Only Space Age has better wagons.
  cases[#cases + 1] = function()
    if not script.active_mods.quality then return function() end end
    local track, barred = iron(1000, 100), iron(1000, 100)
    barred.train.cargo_wagons[1].get_inventory(CARGO).set_bar(11)
    barred.train.cargo_wagons[1].get_inventory(CARGO).set_filter(2, "iron-plate")
    local function upgrade(one)
      local old = one.train.cargo_wagons[1]
      one.before = old.get_inventory(CARGO).get_bar()
      one.wagon = game.surfaces["trips"].create_entity({ name = "cargo-wagon", position = old.position, direction = old.direction, quality = "rare", force = "player", fast_replace = true, spill = false })
      one.train = one.wagon.train
    end
    local function look(one)
      local inventory, filters = one.wagon.get_inventory(CARGO), {}
      for i = 1, #inventory do if inventory.get_filter(i) then filters[#filters + 1] = i end end
      return { one.before < 11, #inventory, inventory.get_bar(), filters }
    end
    return function(tick)
      for name, one in pairs({ upgrade = track, ["upgrade barred"] = barred }) do once(name, stage(one.train) == "loading", function() upgrade(one) end) end
      if tick == 2000 then
        same("an upgraded wagon has all its slots", look(track), { true, 60, 61, {} })
        same("or what the player had blocked", look(barred), { true, 60, 11, { 2 } })
      end
    end
  end

  -- A stop wants 10 artillery shells, which don't stack, and a slow inserter unloads them. One track has a typed request, and
  -- one has a request by wire.
  cases[#cases + 1] = function()
    local list = {}
    for i = 1, 2 do
      local track = next_track()
      list[i] = track
      track.top_chest.insert({ name = "artillery-shell", count = 40 })
      T.lines(track, "top", { { way = "provide", item = "artillery-shell" } })
      track.bottom_chest.destroy()
      local y = track.bottom.position.y - 10
      put("electric-energy-interface", track.x - 8, y - 6)
      put("substation", track.x - 6, y - 2)
      track.chests = {}
      for j, dy in ipairs({ 0.5, -6.5 }) do
        put("inserter", track.x - 1.5, y + dy, EAST)
        track.chests[j] = put("steel-chest", track.x - 2.5, y + dy)
      end
      join(track.chests[1], track.bottom)
      join(track.chests[1], track.chests[2])
      if i == 1 then
        T.lines(track, "bottom", { { way = "request", item = "artillery-shell", room = 10, smallest = 1 } })
      else
        hook("set", track.bottom, { size = "L**L" }) -- cargo wagons can stand there too
        local asks = put("constant-combinator", track.x - 4, 50)
        join(asks, track.bottom, GREEN)
        asks.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "item", name = "artillery-shell", quality = "normal" }, min = 10 })
        T.lines(track, "bottom", { { way = "request", whole = true, wanted = { green = true }, stock = { red = true }, smallest = 1 } })
      end
      track.loads = {}
    end
    return function(tick)
      for i, track in ipairs(list) do
        once("shells " .. i, stage(track.train) == "unloading", function() second(track, -10) end)
        for _, train in pairs({ track.train, track.second }) do
          local now = trip(train)
          if now then track.loads[train.id .. " " .. now.load[1].amount] = now.load[1].amount end
          local more = now and now.stage == "loading" and train.station == track.top and now.load[1].amount - train.get_item_count("artillery-shell") or 0
          if more > 0 then track.top_chest.remove_item({ name = "artillery-shell", count = train.insert({ name = "artillery-shell", count = more }) }) end
        end
        if tick == 6000 then
          local amounts, got = {}, 0
          for _, amount in pairs(track.loads) do amounts[#amounts + 1] = amount end
          for _, chest in pairs(track.chests) do got = got + chest.get_item_count("artillery-shell") end
          same("no train comes for a shell in an inserter, request " .. i, { amounts, got }, { { 10 }, 10 })
        end
      end
    end
  end

  -- The player has blocked all slots of a train that waits at a depot.
  cases[#cases + 1] = function()
    local track = next_track()
    for _, wagon in pairs(track.train.cargo_wagons) do wagon.get_inventory(CARGO).set_bar(1) end
    track.depot = halfway(track, "depot", -30)
    local had, changes = false, 0
    return function(tick)
      local has = errand(track.train) ~= nil
      if has ~= had then had, changes = has, changes + 1 end
      if tick == 4000 then same("a train with blocked slots stays at its depot", { changes, track.train.station == track.depot }, { 1, true }) end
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
    if tick == 6000 then test.finish("rescue") end
  end
end
