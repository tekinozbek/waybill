-- The speed run: 500 stops and 300 trains. Then also 4 long tracks where 88 trains unload, and a load on each track could
-- wait for any of them. run.sh reads the times from the log, because a script can't.
local ITEMS = { "iron-plate", "copper-plate", "steel-plate", "coal", "stone", "iron-ore", "copper-ore", "plastic-bar", "sulfur", "stone-brick" }
local RED = defines.wire_connector_id.circuit_red
local NORTH = defines.direction.north
local STOPS, TRAINS, DEPOTS = 500, 300, 200
local ROUND = 300 -- ticks, a little more than one round

return function(test)
  local hook, same = test.hook, test.same

  local function build()
    local s = game.create_surface("speed", { width = 800, height = 500, default_enable_all_autoplace_controls = false })
    s.request_to_generate_chunks({ 0, 0 }, 13)
    s.force_generate_chunk_requests()
    local tiles = {}
    for x = -390, 389 do for y = -200, 239 do tiles[#tiles + 1] = { name = "landfill", position = { x, y } } end end
    s.set_tiles(tiles)
    for _, entity in pairs(s.find_entities()) do entity.destroy() end
    local function put(name, x, y) return assert(s.create_entity({ name = name, position = { x, y }, direction = NORTH, force = "player" }), "no " .. name) end

    storage.trains, storage.stops = {}, {}
    for i = 0, TRAINS - 1 do
      local x, y = -379 + (i % 75) * 10, -170 + math.floor(i / 75) * 60
      for dy = -20, 20, 2 do put("straight-rail", x, y + dy + 1) end
      local first = put("locomotive", x, y - 10)
      put("cargo-wagon", x, y - 3)
      put("cargo-wagon", x, y + 4)
      first.insert({ name = "rocket-fuel", count = 20 })
      storage.trains[i + 1] = first.train
    end
    for i = 0, STOPS - 1 do
      local stop = put("train-stop", -379 + (i % 90) * 8, 101 + math.floor(i / 90) * 10)
      put("straight-rail", stop.position.x - 2, stop.position.y)
      local chest = put("steel-chest", stop.position.x + 2, stop.position.y)
      chest.get_wire_connector(RED, true).connect_to(stop.get_wire_connector(RED, true))
      hook("call", "stops", "set_kind", stop, "station")
      local item, provides = ITEMS[i % 10 + 1], i % 20 < 10
      if provides then chest.insert({ name = item, count = 48 * prototypes.item[item].stack_size }) end
      hook("set", stop, { lines = { { id = 1, way = provides and "provide" or "request", item = item, room = 16000, hold = 0, smallest = not provides and 1000 or nil } } })
      -- Some offer or ask for 40 items by wire.
      if i % 25 < 2 then
        local kinds, control = {}, nil
        for name, prototype in pairs(prototypes.item) do
          if #kinds < 40 and prototype.stack_size > 1 and not prototype.hidden then kinds[#kinds + 1] = name end
        end
        if i % 25 == 0 then
          chest.clear_items_inside()
        else
          local asks = put("constant-combinator", stop.position.x + 2, stop.position.y + 2)
          asks.get_wire_connector(defines.wire_connector_id.circuit_green, true).connect_to(stop.get_wire_connector(defines.wire_connector_id.circuit_green, true))
          control = asks.get_or_create_control_behavior().get_section(1)
        end
        for slot, name in ipairs(kinds) do
          if control then control.set_slot(slot, { value = { type = "item", name = name, quality = "normal" }, min = 5000 }) else chest.insert({ name = name, count = 10 }) end
        end
        hook("set", stop, { lines = { { id = 1, way = control and "request" or "provide", whole = true, room = 0, hold = 0 } } })
      end
      storage.stops[i + 1] = stop
    end
    same("all stops have a rail", storage.stops[STOPS].connected_rail ~= nil, true)
  end

  -- Long tracks from east to west. On each, a stop wants iron, an idle train is at the other end, and 22 trains unload.
  local LINES, UNLOADING = 4, 22
  local lines = { trains = {} }
  local function build_lines()
    local s, WEST, EAST = game.surfaces["speed"], defines.direction.west, defines.direction.east
    local function put(name, x, y, way) return assert(s.create_entity({ name = name, position = { x, y }, direction = way, force = "player" }), "no " .. name) end
    local function stop_at(x, y, line)
      local stop, chest = put("train-stop", x, y - 2, WEST), put("steel-chest", x, y - 3)
      chest.get_wire_connector(RED, true).connect_to(stop.get_wire_connector(RED, true))
      hook("call", "stops", "set_kind", stop, "station")
      line.id, line.room, line.hold = 1, line.room or 0, 0
      hook("set", stop, { size = "LCL", networks = lines.ids, lines = { line } })
      return stop, chest
    end
    local function train_at(x, y, ids)
      local front = put("locomotive", x, y, WEST)
      put("cargo-wagon", x + 7, y, WEST)
      for _, one in pairs({ front, (put("locomotive", x + 14, y, EAST)) }) do one.insert({ name = "rocket-fuel", count = 30 }) end
      hook("join", front.train, ids)
      return front.train
    end
    local function network(name) return hook("call", "networks", "make", game.forces.player, name).id end
    local all = network("Lines")
    for i = 0, LINES - 1 do
      -- The idle train is only for its own track. The others are for all tracks, but can't get to them.
      local y, own = 165 + i * 10, network("Line " .. i)
      lines.ids = { [all] = true, [own] = true }
      for x = -389, 387, 2 do put("straight-rail", x, y, WEST) end
      local _, full = stop_at(-320, y, { way = "provide", item = "iron-plate" })
      full.insert({ name = "iron-plate", count = 4800 })
      local _, some = stop_at(-360, y, { way = "request", item = "iron-plate", room = 8000 })
      some.insert({ name = "iron-plate", count = 2400 }) -- so it isn't urgent
      for n = 0, UNLOADING - 1 do
        local x = -290 + n * 28
        local stop, train = stop_at(x, y, { way = "request", item = "coal", room = 2000 }), train_at(x + 6, y, { [all] = true })
        train.insert({ name = "coal", count = 2000 })
        train.manual_mode = false
        hook("call", "trips", "deliver", train, stop, { { item = "coal", amount = 2000, from_wires = {}, to_wires = {} } })
        lines.trains[#lines.trains + 1] = train
      end
      train_at(360, y, { [own] = true }).manual_mode = false
    end
  end
  -- They always look as if they needed 3 more seconds.
  local function unload_slowly()
    local count = 0
    for _, train in pairs(lines.trains) do
      local trip = hook("trip", train)
      if trip and trip.stage == "unloading" and trip.unloads then
        count = count + 1
        local more = train.get_item_count("coal") - math.ceil(2000 * 180 / (game.tick - trip.unloads.since + 180))
        if more > 0 then train.remove_item({ name = "coal", count = more }) end
      end
    end
    return count
  end

  -- The mod's own work in one tick. The game also does its own look at the same time, which isn't counted.
  local function measure(name)
    local profiler = helpers.create_profiler()
    hook("round_tick")
    profiler.stop()
    log({ "", "SPEED ", name, " ", profiler })
  end

  return function(tick)
    if tick == 1 then return build() end
    if tick > 1 + ROUND and tick <= 1 + 2 * ROUND then measure("manual") end
    if tick == 2 * ROUND + 2 then
      for _, train in pairs(storage.trains) do train.manual_mode = false end
      -- Every train looks for a depot, and none can get to one.
      for i = STOPS, STOPS - DEPOTS + 1, -1 do hook("call", "stops", "set_kind", storage.stops[i], "depot") end
    end
    if tick > 3 * ROUND and tick <= 4 * ROUND then measure("idle") end
    if tick == 4 * ROUND + 1 then
      same("no train could go", hook("trips"), 0)
      -- Now every train is on a trip, and half of them have a stop of their own to load at.
      for i, train in ipairs(storage.trains) do
        local from, to = storage.stops[(i - 1) % (STOPS - DEPOTS) + 1], storage.stops[i % (STOPS - DEPOTS) + 1]
        local load = {}
        for n = 1, 4 do load[n] = { item = ITEMS[(i + n) % 10 + 1], amount = 400, line = 1, from_wires = {}, to_wires = {} } end
        hook("call", "trips", "start", train, from, to, load)
        train.manual_mode = i % 2 == 0
      end
    end
    if tick > 4 * ROUND + 1 and tick <= 5 * ROUND then
      measure("busy")
      -- As if a player had the overview open.
      if tick % 10 == 0 then
        local profiler = helpers.create_profiler()
        for _, part in pairs({ "problems", "trips", "networks" }) do hook("call", "overview", part, game.forces.player, 60) end
        profiler.stop()
        log({ "", "SPEED overview ", profiler })
      end
    end
    if tick == 5 * ROUND + 1 then
      same("all trains are on a trip", hook("trips"), TRAINS)
      local rows, count = hook("call", "overview", "trips", game.forces.player, 60)
      same("the overview makes only the rows that it shows, and counts all", { #rows, count }, { 60, TRAINS })
      rows, count = hook("call", "overview", "problems", game.forces.player, 60)
      same("also of what needs a look", { #rows, count }, { 60, #hook("call", "overview", "problems", game.forces.player) })
      build_lines()
    end
    if tick > 5 * ROUND + 1 then
      local count = unload_slowly()
      if tick > 7 * ROUND and tick <= 9 * ROUND then measure("unload") end
      if tick == 8 * ROUND then
        same("all trains on the long tracks unload", count, LINES * UNLOADING)
        local near = 0
        for _, stop in pairs(game.train_manager.get_train_stops({ surface = "speed" })) do
          local line = hook("stop", stop) and hook("stop", stop).lines[1]
          if line and line.status and line.status.text[1] == "waybill.train-near" then near = near + 1 end
        end
        same("loads wait for them", near > 0, true)
      end
      if tick == 9 * ROUND + 1 then test.finish("speed") end
    end
  end
end
