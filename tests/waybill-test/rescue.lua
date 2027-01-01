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
  local function ask(track, room, smallest) T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = room, smallest = smallest } }) end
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
