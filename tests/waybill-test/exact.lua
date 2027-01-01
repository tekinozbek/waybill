-- The exact run: two stops with the same name, where the wrong one looks better to the game. Also stops whose train
-- limit drops to 0, or that a circuit turns off, before a trip and in the middle of one.
local T = require("trips")
local NORTH, SOUTH = defines.direction.north, defines.direction.south

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function trip(name) return hook("trip", t[name].train) end

  local function iron(name, index)
    local track = T.track(index)
    t[name] = track
    track.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    return track
  end
  local function twin(name, of, y, south)
    local track = t[name]
    track.twin = game.surfaces["trips"].create_entity({ name = "train-stop", position = { track.x + (south and -2 or 2), y }, direction = south and SOUTH or NORTH, force = "player" })
    track.twin.backer_name = track[of].backer_name
  end
  local function turn(stop, on)
    local control = stop.get_or_create_control_behavior()
    control.circuit_enable_disable = true
    control.circuit_condition = { first_signal = { type = "virtual", name = "signal-A" }, comparator = on and "=" or ">", constant = 0 }
  end
  local function here(name) return t[name].bottom_chest.get_item_count("iron-plate") end
  local function is_shown(name)
    for _, row in pairs(hook("call", "overview", "problems", game.forces.player)) do if row.train == t[name].train.id then return row.text[2][1] end end
  end
  local ALL = { "prio", "load", "limit", "alone", "closed", "off_top", "off_bottom", "depot" }

  local function build()
    T.build_ground(true)
    iron("prio", 0) twin("prio", "bottom", 10, true)
    t.prio.twin.train_stop_priority = 200
    iron("load", 1) twin("load", "top", 0)
    t.load.twin.train_stop_priority = 200
    iron("limit", 2) twin("limit", "bottom", 10, true)
    t.limit.bottom.train_stop_priority = 60
    iron("alone", 3)
    iron("closed", 4) twin("closed", "bottom", 10, true)
    iron("off_top", 5) turn(t.off_top.top, false)
    iron("off_bottom", 6) turn(t.off_bottom.bottom, false)
    -- Two depots with the same name. The better one is on another network.
    local depot = T.track(7)
    t.depot = depot
    hook("call", "stops", "set_kind", depot.top, "depot")
    hook("set", depot.top, { length = 4 })
    depot.twin = T.halfway(depot, "depot", 30, true)
    hook("set", depot.twin, { networks = { [999] = true } })
    depot.top.backer_name, depot.twin.backer_name = "Depot", "Depot"
    depot.twin.train_stop_priority = 200
  end

  return function(tick)
    if tick == 1 then return build() end
    for _, name in ipairs(ALL) do
      local track = t[name]
      T.work(track)
      once(name .. " wrong", track.twin and track.train.station == track.twin)
      once(name .. " trip", trip(name))
      once(name .. " bring", trip(name) and trip(name).stage == "bring")
      once(name .. " done", here(name) == 1000)
    end
    once("limit 0", seen["limit bring"], function() t.limit.bottom.trains_limit = 0 end)
    once("alone 0", seen["alone bring"], function() t.alone.bottom.trains_limit = 0 end)
    once("close", seen["closed bring"], function() turn(t.closed.bottom, false) end)
    if later("close", 1500) then
      same("a train waits outside a stop that was turned off, and the line says so", { trip("closed").stage, trip("closed").late, say(t.closed.bottom) }, { "bring", nil, "coming waybill.way-closed" })
    end
    if later("close", 3300) then
      same("after 30 seconds, there is an alert", { trip("closed").late, trip("closed").alerted ~= nil, is_shown("closed") }, { true, true, "waybill.way-closed" })
      turn(t.closed.bottom, true)
    end
    if tick == 1000 then
      same("no train is sent to a stop that is turned off", { say(t.off_bottom.bottom), trip("off_bottom") }, { "waiting waybill.closed" })
      same("nor to a provider", { say(t.off_top.bottom), say(t.off_top.top), trip("off_top") }, { "waiting waybill.provider-closed", "waiting waybill.closed" })
      turn(t.off_bottom.bottom, true)
      turn(t.off_top.top, true)
    end

    if tick == 6000 then
      for _, name in ipairs(ALL) do same(name .. ": no train went to the other stop with that name", seen[name .. " wrong"], nil) end
      for _, name in ipairs({ "prio", "load", "limit", "alone", "closed", "off_top", "off_bottom" }) do same(name .. ": the iron arrived", here(name), 1000) end
      same("the depot is the right one", t.depot.train.station == t.depot.top, true)
      same("the player's limits and priorities stay", {
        t.limit.bottom.trains_limit, t.limit.bottom.train_stop_priority, t.alone.bottom.trains_limit, t.prio.twin.train_stop_priority, t.prio.bottom.trains_limit > 1000,
      }, { 0, 60, 0, 200, true })
      same("nothing is left in the schedule", test.schedule_of(t.prio.train), "")
      test.finish("exact")
    end
  end
end
