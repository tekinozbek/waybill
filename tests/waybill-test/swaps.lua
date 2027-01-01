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

  local first_upgrade = #cases + 1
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
