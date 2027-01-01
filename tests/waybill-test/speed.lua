-- The speed run: 500 stops and 300 trains. run.sh reads the times from the log, because a script can't.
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
      test.finish("speed")
    end
  end
end
