-- The alerts run: trains that wait too long, that are sent away, that lose their stop, or that are destroyed. This map
-- has no player, so the panel run checks what a player sees.
local T = require("trips")
local LATE, WAIT = 1800, 150

return function(test)
  local hook, same, say, schedule_of = test.hook, test.same, test.say, test.schedule_of
  local t, seen = {}, {}
  local function once(name, when, run)
    if not seen[name] and when then seen[name] = game.tick run() end
  end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function trip(name) return t[name].train.valid and hook("trip", t[name].train) or nil end
  local function stage(name) return trip(name) and trip(name).stage end
  local function iron(chest) return chest.get_item_count("iron-plate") end
  local function away(name) return hook("record", t[name].train).away ~= nil end
  local function send_away(name) hook("call", "away", "send", t[name].train.id) end

  local function track(index, name)
    local new = T.track(index)
    new.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(new, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(new, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    t[name] = new
    return new
  end
  -- Another station halfway, with room for this many plates.
  local function other_station(on, room, south)
    local stop = T.halfway(on, "station", 10, south)
    local chest = game.surfaces["trips"].create_entity({ name = "steel-chest", position = { stop.position.x + 1.5, stop.position.y }, force = "player" })
    chest.get_wire_connector(defines.wire_connector_id.circuit_red, true).connect_to(stop.get_wire_connector(defines.wire_connector_id.circuit_red, true))
    on.halfway, on.halfway_chest = stop, chest
    T.lines(on, "halfway", { { way = "request", item = "iron-plate", room = room, smallest = T.smallest(room) } })
  end
  local function unload_there(on)
    if on.train.valid and on.train.station == on.halfway then
      local moved = on.halfway_chest.insert({ name = "iron-plate", count = math.max(1, on.train.get_item_count("iron-plate")) })
      on.train.remove_item({ name = "iron-plate", count = moved })
    end
  end

  local function build()
    track(0, "loading")
    track(1, "manual")
    for index, name in pairs({ [2] = "away", [3] = "full", [4] = "gone", [5] = "early" }) do track(index, name).hold_unloading = true end
    track(6, "wagon")
    track(7, "empty")
    track(8, "rails").hold_unloading = true
  end

  return function(tick)
    if tick == 1 then T.build_ground() return build() end
    for _, name in pairs({ "away", "full", "gone", "wagon", "rails" }) do if t[name].train.valid then T.work(t[name]) end end

    -- Nobody loads the train.
    local l = t.loading
    once("loading", stage("loading") == "loading", function() end)
    if later("loading", LATE - 60) then same("no alert before 30 seconds", { trip("loading").late, say(l.bottom) }, { nil, "coming waybill.trip-loading" }) end
    if later("loading", LATE + WAIT) then
      same("an alert after 30 seconds", { trip("loading").late, say(l.bottom) }, { true, "waiting waybill.loading-alert" })
      same("no other train goes there", { hook("call", "trips", "held", l.top), hook("call", "trips", "held", l.bottom) }, { l.train.id })
      l.train.insert({ name = "iron-plate", count = 100 })
    end
    if later("loading", LATE + 2 * WAIT) then
      same("it goes on when something is loaded", { trip("loading").late or false, say(l.bottom) }, { false, "coming waybill.trip-loading" })
      same("but no other train comes until it leaves", hook("call", "trips", "held", l.top), l.train.id)
      send_away("loading")
      same("a train that is sent away has no trip", { trip("loading"), hook("call", "trips", "held", l.top), away("loading"), schedule_of(l.train), l.train.manual_mode }, { nil, nil, true, "", false })
      l.train.remove_item({ name = "iron-plate", count = 100 })
      T.lines(l, "bottom", {})
    end
    if later("loading", LATE + 4 * WAIT) then same("an empty train is free again", { away("loading"), hook("call", "trains", "not_free", hook("record", l.train)) }, { false }) end
    -- The same in manual mode.
    once("manual", stage("manual") == "loading", function() t.manual.train.manual_mode = true end)
    if later("manual", LATE + 2 * WAIT) then same("no alert in manual mode", { trip("manual").late, say(t.manual.bottom) }, { nil, "paused waybill.trip-manual" }) end

    -- Nobody unloads it, and the player sends it to another station.
    local a = t.away
    once("away", stage("away") == "unloading", function() end)
    if later("away", LATE + WAIT) then
      same("an alert when nobody unloads", { trip("away").late, say(a.bottom), hook("call", "trips", "held", a.bottom) }, { true, "waiting waybill.unloading-alert", a.train.id })
      other_station(a, 1000)
      send_away("away")
      same("it goes to the other station", { trip("away").to == a.halfway, trip("away").load[1].amount, schedule_of(a.train) }, { true, 1000, "rail* > Halfway*" })
    end
    if a.halfway then
      unload_there(a)
      once("away_done", iron(a.halfway_chest) == 1000 and not trip("away"), function()
        same("its cargo arrives there", { away("away"), a.train.manual_mode, a.train.get_item_count("iron-plate") }, { false, false, 0 })
      end)
    end

    -- No other station has room, so it waits at a depot until one has.
    local f = t.full
    once("full", stage("full") == "unloading", function()
      other_station(f, 900, true)
      f.depot = T.halfway(f, "depot", -30)
      send_away("full")
      same("no station has room for all of it", { trip("full"), away("full") }, { nil, true })
    end)
    once("full_parked", f.depot and f.train.station == f.depot, function() end)
    if later("full_parked", 4 * WAIT) then
      same("it stays at the depot with its cargo", { f.train.station == f.depot, away("full"), hook("call", "trains", "not_free", hook("record", f.train)) }, { true, true, "away" })
      T.lines(f, "halfway", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    end
    if f.halfway then
      unload_there(f)
      once("full_done", iron(f.halfway_chest) == 1000 and not trip("full"), function() same("then it goes there", away("full"), false) end)
    end

    -- Its stop is removed on the way.
    local g = t.gone
    once("gone", stage("gone") == "bring", function()
      other_station(g, 1000, true)
      g.bottom.destroy()
    end)
    if g.halfway then
      unload_there(g)
      once("gone_done", iron(g.halfway_chest) == 1000 and not trip("gone"), function() same("a train without its stop finds another one", away("gone"), false) end)
    end
    -- The stop where it loads is removed when there is something on the train.
    local e = t.early
    once("early", stage("early") == "loading", function()
      e.train.insert({ name = "iron-plate", count = 300 })
      e.top.destroy()
    end)
    if later("early", WAIT) then
      local new = trip("early")
      same("what was loaded goes to the station that asked for it later", { away("early"), new and new.to == e.bottom }, { true })
    end

    -- A wagon, or all of the train, is destroyed.
    local w = t.wagon
    once("wagon", stage("wagon") == "bring", function()
      w.id = w.train.id
      w.train.cargo_wagons[2].die()
      same("the trip ends", w.train.valid and hook("trip", w.train) or nil, nil)
    end)
    if later("wagon", WAIT) then
      same("nothing is on its way any more", { hook("lost"), hook("call", "trips", "coming", hook("stop", w.bottom), hook("stop", w.bottom).lines[1], "iron-plate") }, { 0, 0 })
    end
    once("empty", stage("empty") == "pick-up" and t.empty.train.speed ~= 0, function()
      for _, car in pairs(t.empty.train.carriages) do if car.valid then car.die() end end
    end)
    if later("empty", 2 * WAIT) then same("what it wanted is free again", { say(t.empty.bottom), hook("lost") }, { "waiting waybill.no-train", 0 }) end

    -- The rails are cut in the middle of the trip.
    local r = t.rails
    once("rails", stage("rails") == "bring", function()
      for _, rail in pairs(game.surfaces["trips"].find_entities_filtered({ name = "straight-rail", area = { { r.x - 1, 35 }, { r.x + 1, 39 } } })) do rail.destroy() end
    end)
    if tick == 3 * WAIT then
      local force = game.forces.player
      local going, problems = #hook("call", "overview", "trips", force), #hook("call", "overview", "problems", force)
      same("the overview has all trips", { going == hook("trips"), going > 3, problems > 0 }, { true, true, true })
    end
    if later("rails", LATE + 4 * WAIT) then same("an alert when there is no way", { trip("rails").late, say(r.bottom) }, { true, "waiting waybill.no-path-from-provider" }) end

    if tick == 5990 then
      for _, name in pairs({ "loading", "manual", "away", "away_done", "full", "full_parked", "full_done", "gone", "gone_done", "early", "wagon", "empty", "rails" }) do
        same("step " .. name .. " was reached", seen[name] ~= nil, true)
      end
      test.finish("alerts")
    end
  end
end
