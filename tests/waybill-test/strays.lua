-- The strays run: trains that aren't where their trip or errand says. A player deletes a stop from the schedule or clicks
-- another one, drives a train to a stop by hand or past it, or leaves one with cargo at a fuel stop.
local T = require("trips")

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function trip(name) return hook("trip", t[name].train) end
  local function errand(train) return hook("errand", train) end
  local function iron(name, index, no_train)
    local track = T.track(index, no_train)
    t[name] = track
    track.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    return track
  end
  local function here(name) return t[name].bottom_chest.get_item_count("iron-plate") end
  local function turn(stop, on)
    local control = stop.get_or_create_control_behavior()
    control.circuit_enable_disable = true
    control.circuit_condition = { first_signal = { type = "virtual", name = "signal-A" }, comparator = on and "=" or ">", constant = 0 }
  end
  local function delete(name, index) t[name].train.get_schedule().remove_record({ schedule_index = index }) end
  local function click(name, index) t[name].train.get_schedule().go_to_station(index) end
  -- Drives a train by hand until its front or back end is this far south.
  local function drive(name, train, y)
    if seen[name .. " there"] then return end
    local at = math.max(train.front_stock.position.y, train.back_stock.position.y)
    train.manual_mode = true
    local way = train.front_stock.position.y > train.back_stock.position.y and 1 or -1
    if at < y - 0.4 then train.speed = 0.3 * way return end
    train.speed = 0
    seen[name .. " there"] = game.tick
  end

  -- The schedule of a trip is: rail, Top, rail, Bottom. After loading, it is: rail, Bottom.
  local MOVED = { "no_top", "no_bottom", "no_end", "click_top", "click_bottom", "twin", "click_off" }

  local function build()
    T.build_ground(true)
    for i, name in ipairs(MOVED) do iron(name, i == 7 and 12 or i - 1) end
    t.click_depot = T.track(13)
    t.click_depot.stop = T.halfway(t.click_depot, "depot", -40)
    -- After a click, this train goes to the other stop with that name first.
    local twin = t.twin
    twin.other = game.surfaces["trips"].create_entity({ name = "train-stop", position = { twin.x - 2, 10 }, direction = defines.direction.south, force = "player" })
    twin.other.backer_name = twin.bottom.backer_name
    twin.other.train_stop_priority = 200
    -- One train was driven to the stop, and another one is free.
    for i, name in ipairs({ "parked", "depot" }) do
      local track = T.track(5 + i, true)
      t[name] = track
      track.parked = T.train(track.x, 30)
      hook("join", track.parked, { [track.network] = true })
      track.train = T.train(track.x, -20)
      hook("join", track.train, { [track.network] = true })
    end
    hook("call", "stops", "set_kind", t.depot.bottom, "depot")
    hook("set", t.depot.bottom, { length = 4 })
    iron("past", 8)
    -- A train with cargo that nobody ordered needs fuel.
    local fuel = T.track(9)
    t.fuel = fuel
    T.fuel(fuel.train, 5)
    for _, wagon in pairs(fuel.train.cargo_wagons) do wagon.insert({ name = "iron-ore", count = 2000 }) end
    fuel.stop = T.halfway(fuel, "fuel", -40)
    fuel.depot = T.halfway(fuel, "depot", 30, true)
    iron("off", 10)
    -- A train that is a bit past the provider.
    t.beyond = T.track(11)
    t.beyond.bottom_chest.insert({ name = "iron-plate", count = 1000 })
  end

  return function(tick)
    if tick == 1 then return build() end
    for _, name in ipairs(MOVED) do T.work(t[name]) end
    T.work(t.parked) T.work(t.past) T.work(t.off)

    for name, index in pairs({ no_top = 2, no_end = 4 }) do once(name, tick > 70 and trip(name), function() delete(name, index) end) end
    once("click_top", tick > 70 and trip("click_top"), function() click("click_top", 2) end)
    for _, name in pairs({ "no_bottom", "click_bottom", "twin" }) do
      once(name, trip(name) and trip(name).stage == "bring", function()
        if name == "no_bottom" then delete(name, 2) else click(name, 2) end
        if name == "twin" then t.twin.train.recalculate_path(true) end
      end)
    end

    -- A click while the train waits at a stop that is turned off.
    once("click_off", trip("click_off") and trip("click_off").stage == "bring", function() turn(t.click_off.bottom, false) end)
    if seen.click_off and tick == seen.click_off + 900 then click("click_off", 2) end
    if seen.click_off and tick == seen.click_off + 1300 then
      same("a train at a stop that is turned off still waits there after a click", { trip("click_off").stage, say(t.click_off.bottom) }, { "bring", "coming waybill.way-closed" })
      turn(t.click_off.bottom, true)
    end
    once("click_depot", tick > 70 and errand(t.click_depot.train), function() click("click_depot", 2) end)

    drive("parked", t.parked.parked, 56)
    drive("depot", t.depot.parked, 56)
    if tick == 400 then
      local parked = t.parked
      parked.top_chest.insert({ name = "iron-plate", count = 1000 })
      T.lines(parked, "top", { { way = "provide", item = "iron-plate" } })
      T.lines(parked, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
      parked.train.manual_mode, t.depot.train.manual_mode = false, false
    end
    if tick == 1200 then
      same("no train is sent to a station where the player parked one", { trip("parked"), say(t.parked.bottom) }, { nil, "waiting waybill.in-the-way-manual" })
      same("nor to a depot", { errand(t.depot.train), hook("call", "errands", "at", t.depot.bottom)[1] }, { nil, "waybill.parked" })
      for _, name in pairs({ "parked", "depot" }) do for _, car in pairs(t[name].parked.carriages) do car.destroy() end end
    end

    once("past", trip("past") and trip("past").stage == "bring" and math.max(t.past.train.front_stock.position.y, t.past.train.back_stock.position.y) > 30)
    if seen.past and not seen["past there"] then
      drive("past", t.past.train, 57.2)
      if seen["past there"] then t.past.train.manual_mode = false end
    end
    if seen["past there"] and tick == seen["past there"] + 200 then
      same("a train that was driven too far says so", say(t.past.bottom), "waiting waybill.past-stop")
      seen["past there"] = nil
      t.past.back = true
    end
    if t.past.back and not seen["past back"] then
      -- Back a little, and it goes on.
      local train = t.past.train
      train.manual_mode = true
      local at = math.max(train.front_stock.position.y, train.back_stock.position.y)
      seen["past there"] = 0
      if at > 55.5 then
        train.speed = 0.1 * (train.front_stock.position.y > train.back_stock.position.y and -1 or 1)
      else
        train.speed, seen["past back"] = 0, tick
        train.manual_mode = false
      end
    end
    drive("beyond", t.beyond.train, 57.2)
    if tick == 500 then
      t.beyond.train.manual_mode = false
      T.lines(t.beyond, "bottom", { { way = "provide", item = "iron-plate" } })
      T.lines(t.beyond, "top", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    end
    if tick == 1300 then same("a train past the provider gets no trip that it can't start", trip("beyond"), nil) end

    local fuel = t.fuel
    once("refueled", fuel.train.station == fuel.stop)
    if seen.refueled then once("fuel to depot", fuel.train.station == fuel.depot) end

    -- The player sends a train away while its only other station is turned off.
    once("off", trip("off") and trip("off").stage == "bring", function()
      turn(t.off.bottom, false)
      hook("call", "away", "send", t.off.train.id)
      hook("record", t.off.train)
    end)
    if seen.off and tick == seen.off + 100 then
      -- It may not go back to the station it was sent away from at once, so this asks about that again.
      same("no trip to a stop that is turned off", trip("off"), nil)
      hook("call", "away", "forget", t.off.train.id)
    end
    if seen.off and tick == seen.off + 600 then
      same("also when it may go there again", trip("off"), nil)
      turn(t.off.bottom, true)
    end

    if tick == 6000 then
      for _, name in ipairs(MOVED) do
        same(name .. ": the iron arrives, and nothing is left in the schedule", { here(name), test.schedule_of(t[name].train), trip(name) }, { 1000, "" })
      end
      same("a click doesn't keep a train from its depot", t.click_depot.train.station == t.click_depot.stop, true)
      same("without the parked train, the iron arrives", here("parked"), 1000)
      same("and the depot is used", t.depot.train.station == t.depot.bottom, true)
      same("a train that is driven back goes on", here("past"), 1000)
      same("a train with cargo leaves the fuel stop for a depot", { seen["fuel to depot"] ~= nil, errand(fuel.train) and errand(fuel.train).kind }, { true, "depot" })
      same("and arrives when it's on", here("off"), 1000)
      test.finish("strays")
    end
  end
end
