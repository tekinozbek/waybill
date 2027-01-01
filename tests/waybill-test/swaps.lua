-- The swaps and upgrades runs: settings that go from one thing to another, and things that are replaced. Copied trains and wagons, upgraded
-- stops, stops that are set to "Not used", and trains that get a schedule of their own. The ground has no room for all tracks,
-- so there are two runs. Each case has its own tracks, and is a
-- function that builds them and gives the function for each tick.
local T = require("trips")
local GREEN = defines.wire_connector_id.circuit_green
local CARGO = defines.inventory.cargo_wagon
local NORTH, EAST, SOUTH = defines.direction.north, defines.direction.east, defines.direction.south

return function(test, part)
  local hook, same = test.hook, test.same
  local cases, tracks = {}, 0
  local function trip(train) return hook("trip", train) end
  local function stage(train) return trip(train) and trip(train).stage end
  local function errand(train) return hook("errand", train) end
  local function surface() return game.surfaces["trips"] end
  local function put(name, x, y, direction, more)
    local data = { name = name, position = { x, y }, direction = direction, force = "player" }
    for key, value in pairs(more or {}) do data[key] = value end
    return assert(surface().create_entity(data), "no " .. name)
  end
  local function next_track()
    tracks = tracks + 1
    return T.track(tracks - 1)
  end
  local function halfway(track, kind, y, south)
    local stop = T.halfway(track, kind, y, south)
    stop.backer_name = kind .. " " .. stop.unit_number
    hook("set", stop, { networks = { [track.network] = true } })
    return stop
  end
  local function iron(amount, smallest)
    local track = next_track()
    track.top_chest.insert({ name = "iron-plate", count = amount })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = amount, smallest = smallest or amount } })
    return track
  end
  local function records(train)
    local list = {}
    for i, one in ipairs(train.get_schedule().get_records() or {}) do list[i] = (one.station or "rail") .. (one.temporary and "*" or "") end
    return list
  end
  -- As the game does it when a player copies settings.
  local function paste(from, to)
    hook("event", "on_pre_entity_settings_pasted", { source = from, destination = to })
    to.copy_settings(from)
    hook("event", "on_entity_settings_pasted", { source = from, destination = to })
  end

  -- Copied locomotives ---------------------------------------------------------------------------------

  -- From a train on a trip, and from one at a depot. The other train gets the networks, and the player's own stop.
  for _, from in pairs({ "trip", "depot", "own stop" }) do
    cases[#cases + 1] = function()
      local track = from == "trip" and iron(1000) or next_track()
      if from == "depot" then halfway(track, "depot", -20) end
      local second = T.train(track.x, 36)
      if from == "own stop" then
        track.train.manual_mode = true
        track.train.get_schedule().add_record({ station = track.bottom.backer_name, wait_conditions = { { type = "time", ticks = 60 } } })
      end
      local done
      return function(tick)
        local ready = from == "trip" and stage(track.train) == "pick-up" or from == "depot" and errand(track.train) or from == "own stop" and tick == 100
        if ready and not done then
          done = true
          second.manual_mode = false
          local before = #records(track.train)
          paste(track.train.carriages[1], second.carriages[1])
          same("step the first train has stops, " .. from, before > 0, true)
          same("a copied train gets no stops from Waybill, " .. from, records(second), from == "own stop" and { track.bottom.backer_name } or {})
          same("but it gets the networks, " .. from, { hook("settings", second).networks, second.manual_mode }, { { [track.network] = true }, false })
          same("and the first one goes on, " .. from, #records(track.train), before)
        end
        if tick == 5900 then same("step the train was copied, " .. from, done, true) end
      end
    end
  end

  -- The train that gets the settings is on a trip, or at a depot. It goes on with that.
  for _, when in pairs({ "pick-up", "loading", "bring", "unloading" }) do
    cases[#cases + 1] = function()
      local source, track = iron(1000), iron(1000)
      source.top_chest.clear_items_inside()
      halfway(source, "depot", -20)
      local done
      return function(tick)
        T.work(track)
        if not done and stage(track.train) == when and errand(source.train) then
          done = true
          paste(source.train.carriages[1], track.train.carriages[1])
          same("a train on a trip keeps it when settings are copied to it, " .. when, { trip(track.train) ~= nil, track.train.manual_mode }, { true, false })
          hook("join", track.train, { [track.network] = true })
        end
        if tick == 5900 then
          same("and it ends that trip, " .. when, { done, track.bottom_chest.get_item_count("iron-plate"), trip(track.train), records(track.train) }, { true, 1000, nil, {} })
        end
      end
    end
  end

  -- Copied wagons --------------------------------------------------------------------------------------

  local function slots(wagon)
    local inventory, filters = wagon.get_inventory(CARGO), {}
    for i = 1, #inventory do
      local filter = inventory.get_filter(i)
      if filter then filters[#filters + 1] = i .. " " .. (filter.name or "?") end
    end
    return { inventory.get_bar(), filters }
  end
  local function own(wagon, bar, slot, item)
    local inventory = wagon.get_inventory(CARGO)
    inventory.set_bar(bar)
    if slot then inventory.set_filter(slot, item) end
  end
  cases[#cases + 1] = function()
    local source, idle, busy = iron(1000), next_track(), iron(600)
    for _, wagon in pairs(source.train.cargo_wagons) do own(wagon, 31, 3, "coal") end
    local done, marked
    return function(tick)
      if stage(source.train) == "loading" and stage(busy.train) == "loading" and not done then
        done = true
        same("step the wagon is blocked", slots(source.train.cargo_wagons[1])[1] < 31, true)
        local before = slots(busy.train.cargo_wagons[1])
        paste(source.train.cargo_wagons[1], idle.train.cargo_wagons[1])
        paste(source.train.cargo_wagons[1], busy.train.cargo_wagons[1])
        same("a copied wagon gets what the player has set", slots(idle.train.cargo_wagons[1]), { 31, { "3 coal" } })
        same("a wagon that loads keeps what Waybill has blocked", slots(busy.train.cargo_wagons[1]), before)
        -- The other way around.
        own(idle.train.cargo_wagons[2], 21, 5, "wood")
        paste(idle.train.cargo_wagons[2], busy.train.cargo_wagons[2])

        local inventory = game.create_inventory(1)
        inventory[1].set_stack("blueprint")
        local p = source.train.front_stock.position
        local map = inventory[1].create_blueprint({ surface = surface(), force = "player", area = { { p.x - 5, p.y - 30 }, { p.x + 5, p.y + 30 } }, include_trains = true, include_station_names = true })
        marked = { records = 0, wagons = {} }
        local cars = #source.train.carriages
        hook("call", "copies", "mark", inventory[1], map)
        local found = 0
        for _, one in pairs(inventory[1].get_blueprint_entities()) do
          if one.name == "cargo-wagon" then
            local filters = {}
            for _, filter in pairs(one.inventory and one.inventory.filters or {}) do filters[#filters + 1] = filter.index .. " " .. filter.name end
            marked.wagons[#marked.wagons + 1] = { one.inventory and one.inventory.bar, filters }
          end
          if one.name == "cargo-wagon" or one.name == "locomotive" then found = found + 1 end
          if one.name == "train-stop" then marked.stop = one.tags and one.tags.waybill and one.tags.waybill.kind end
        end
        same("a blueprint has what the player has set", { marked.wagons, found, marked.stop }, { { { 31, { "3 coal" } }, { 31, { "3 coal" } } }, cars, "station" })
        inventory.destroy()
      end
      if done then T.work(source) T.work(busy) end
      if tick == 5900 then
        same("step both trains have loaded", { done, source.bottom_chest.get_item_count("iron-plate"), busy.bottom_chest.get_item_count("iron-plate") }, { true, 1000, 600 })
        same("after the trip, the wagon has the copied settings", { slots(busy.train.cargo_wagons[1]), slots(busy.train.cargo_wagons[2]) }, { { 31, { "3 coal" } }, { 21, { "5 wood" } } })
        same("and the first one its own", slots(source.train.cargo_wagons[1]), { 31, { "3 coal" } })
      end
    end
  end

  local first_upgrade = #cases + 1
  -- Upgraded stops -------------------------------------------------------------------------------------

  -- Without quality there is nothing to upgrade to, so a script does what the game would do.
  local function upgrade(stop)
    local data = { name = "train-stop", position = stop.position, direction = stop.direction, force = "player", create_build_effect_smoke = false }
    local name, wires = stop.backer_name, {}
    if prototypes.quality.rare then
      stop.order_upgrade({ target = { name = "train-stop", quality = "rare" }, force = "player" })
      stop.apply_upgrade()
      local new = surface().find_entities_filtered({ type = "train-stop", position = data.position, radius = 0.5 })[1]
      return assert(new and new ~= stop and new, "no upgrade")
    end
    for _, id in pairs({ defines.wire_connector_id.circuit_red, GREEN }) do
      for _, wire in pairs(stop.get_wire_connector(id, true).real_connections) do wires[#wires + 1] = { id, wire.target } end
    end
    stop.destroy()
    local new = surface().create_entity(data)
    new.backer_name = name
    for _, wire in pairs(wires) do new.get_wire_connector(wire[1], true).connect_to(wire[2]) end
    hook("event", "script_raised_built", { entity = new })
    return new
  end
  for _, one in pairs({ { "top", "pick-up" }, { "top", "loading" }, { "bottom", "pick-up" }, { "bottom", "bring" }, { "bottom", "unloading" } }) do
    cases[#cases + 1] = function()
      local name = table.concat(one, " ")
      local track = iron(1000)
      hook("points", track[one[1]])
      local lamp = put("small-lamp", track.x + (one[1] == "top" and 4 or -4), track[one[1]].position.y + (one[1] == "top" and 10 or -10))
      hook("stop", track[one[1]]).points[2].entity.get_wire_connector(GREEN, true).connect_to(lamp.get_wire_connector(GREEN, true))
      local done
      return function(tick)
        T.work(track)
        if not done and stage(track.train) == one[2] and (one[2] ~= "pick-up" or track.train.speed ~= 0) then
          done = true
          local new = upgrade(track[one[1]])
          local stop = hook("stop", new)
          same("an upgraded stop keeps its settings, " .. name, stop and { stop.kind, stop.size, #stop.lines }, { "station", "LCCL", 1 })
          same("and its wires, " .. name, { lamp.get_wire_connector(GREEN, true).real_connection_count, stop and stop.points[2].entity.valid }, { 1, true })
          track[one[1]] = new
        end
        if tick == 3000 then same("its settings stay, " .. name, { done, hook("stop", track[one[1]]) ~= nil }, { true, true }) end
        if tick == 5900 then
          same("the trip goes on, " .. name, { track.bottom_chest.get_item_count("iron-plate"), trip(track.train), records(track.train), track.train.manual_mode }, { 1000, nil, {}, false })
        end
      end
    end
  end
  -- A depot with a train, and a stop that isn't used.
  cases[#cases + 1] = function()
    local track = next_track()
    local depot = halfway(track, "depot", -20)
    hook("call", "stops", "set_kind", track.bottom)
    return function(tick)
      if tick == 2000 then
        same("step the train is at the depot", track.train.station == depot, true)
        depot = upgrade(depot)
        track.bottom = upgrade(track.bottom)
        same("a stop that isn't used keeps its settings too", hook("unused", track.bottom.unit_number), true)
      end
      if tick == 2100 then same("the train stays at an upgraded depot", { errand(track.train) and errand(track.train).stop == depot, track.train.manual_mode }, { true, false }) end
      if tick == 5000 then same("also later", { errand(track.train) and errand(track.train).stop == depot, track.train.station == depot }, { true, true }) end
    end
  end

  -- Stops that are set to "Not used" -------------------------------------------------------------------

  for _, when in pairs({ "pick-up", "loading" }) do
    cases[#cases + 1] = function()
      local track = iron(100)
      hook("points", track.top)
      put("electric-energy-interface", track.x + 8, track.top.position.y + 13)
      put("substation", track.x + 6, track.top.position.y + 13)
      for place = 2, 3 do
        local point = hook("stop", track.top).points[place].entity
        local y = math.floor(point.position.y) + 0.5
        local inserter = put("bulk-inserter", track.x + 1.5, y, EAST)
        put("steel-chest", track.x + 2.5, y).insert({ name = "iron-plate", count = 2000 })
        point.get_wire_connector(GREEN, true).connect_to(inserter.get_wire_connector(GREEN, true))
        inserter.get_or_create_control_behavior().circuit_set_filters = true
      end
      hook("points", track.top)
      local since, got
      return function(tick)
        if not since and stage(track.train) == when then
          since = tick
          hook("call", "stops", "set_kind", track.top)
        end
        if stage(track.train) == "bring" then got = got or track.train.get_item_count("iron-plate") end
        if stage(track.train) == "unloading" then T.work(track) end
        if tick == 5900 then
          same("a stop that is set to \"Not used\" still loads its train, " .. when, { since ~= nil, got ~= nil and got >= 100, hook("unused", track.top.unit_number) }, { true, true, true })
          local says = 0
          for _, filter in pairs(track.top.surface.find_entities_filtered({ name = "waybill-wire-point", position = track.top.position, radius = 30 })) do
            says = says + #(filter.get_control_behavior().get_section(1) and filter.get_control_behavior().get_section(1).filters or {})
          end
          same("after that, its wire points say nothing, " .. when, says, 0)
        end
      end
    end
  end

  -- A blueprint with nonsense --------------------------------------------------------------------------

  cases[#cases + 1] = function()
    return function(tick)
      if tick ~= 50 then return end
      for i, nonsense in ipairs({ 5, "x", true }) do
        local inventory = game.create_inventory(1)
        inventory[1].set_stack("blueprint")
        local ghost = put("entity-ghost", 381, -60 + i * 6, NORTH, { inner_name = "train-stop" })
        ghost.tags = { waybill = nonsense }
        local map = inventory[1].create_blueprint({ surface = surface(), force = "player", area = { { 376, -63 + i * 6 }, { 385, -57 + i * 6 } } })
        same("nonsense in a blueprint stops nothing " .. i, { pcall(hook, "call", "copies", "mark", inventory[1], map) }, { true })
        inventory.destroy()
      end
    end
  end

  -- Trains that get a schedule of their own ------------------------------------------------------------

  for _, kind in pairs({ "cleanup", "fuel", "depot" }) do
    cases[#cases + 1] = function()
      local track = next_track()
      local stop = halfway(track, kind, 15, true)
      if kind == "fuel" then
        for _, inserter in pairs(surface().find_entities_filtered({ name = "bulk-inserter", position = stop.position, radius = 40, force = "player" })) do
          if math.abs(inserter.position.x - track.x) < 4 then inserter.destroy() end
        end
        T.fuel(track.train, 20)
      end
      if kind == "cleanup" then track.train.insert({ name = "wood", count = 100 }) end
      local since
      return function(tick)
        if track.train.station == stop and not since and tick > 500 then
          since = tick
          track.train.get_schedule().add_record({ station = track.top.backer_name, wait_conditions = { { type = "time", ticks = 60000 } } })
        end
        if since and tick == since + 300 then same("a schedule of its own ends the errand, " .. kind, errand(track.train), nil) end
        if tick == 5900 then
          same("and the train goes where the player wants, " .. kind, { since ~= nil, track.train.station == track.top, records(track.train), track.train.manual_mode }, { true, true, { track.top.backer_name }, false })
        end
      end
    end
  end

  -- A train refuels early, and is low on fuel before it gets there. It keeps its depot.
  cases[#cases + 1] = function()
    local track = next_track()
    halfway(track, "fuel", -35)
    local depot = halfway(track, "depot", 30, true)
    T.fuel(track.train, 60)
    local since
    return function(tick)
      if not since and errand(track.train) and errand(track.train).early and track.train.speed ~= 0 then
        since = tick
        T.fuel(track.train, 20)
      end
      if since and tick == since + 120 then
        same("a train that gets low on its way to fuel keeps its depot", { errand(track.train) and errand(track.train).early, hook("record", track.train).thirsty, hook("kept", track.train) == depot.unit_number }, { nil, true, true })
      end
      if tick == 5900 then same("and goes there", { since ~= nil, errand(track.train) and errand(track.train).stop == depot }, { true, true }) end
    end
  end

  local run = {}
  return function(tick)
    if tick == 1 then
      T.build_ground(true)
      for i, case in ipairs(cases) do
        if part == (i >= first_upgrade and "upgrades" or "swaps") then run[#run + 1] = case() end
      end
      return
    end
    for _, case in ipairs(run) do case(tick) end
    if tick == 6000 then test.finish(part) end
  end
end
