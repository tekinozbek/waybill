-- The twists run: small loads that hide bigger ones, stops with the same stock, ways that are cut, and players who change
-- filters, waits, wires or cargo in the middle of a trip.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local CARGO = defines.inventory.cargo_wagon
local LATE, WAIT = 1800, 150

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function put(name, x, y, direction)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function join(a, b, color) a.get_wire_connector(color or RED, true).connect_to(b.get_wire_connector(color or RED, true)) end
  local function trip(name) return hook("trip", t[name].train) end
  local function stage(name) return trip(name) and trip(name).stage end
  local function errand(name) return hook("errand", t[name].train) end
  local function record(name) return hook("record", t[name].train) end
  local function inside(name, i) return t[name].train.cargo_wagons[i].get_inventory(CARGO) end
  local function key(text) return text and text[1] end
  local function iron(index, name, room)
    local track = T.track(index)
    track.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = room or 1000, smallest = T.smallest(room or 1000) } })
    t[name] = track
    return track
  end
  local function halfway(track, kind, y, south, name)
    local stop = T.halfway(track, kind, y, south)
    stop.backer_name = name
    hook("set", stop, { networks = { [track.network] = true } })
    return stop
  end
  -- Takes a rail away, and gives a function that puts it back.
  local function cut(track, y)
    local rails = game.surfaces["trips"].find_entities_filtered({ name = "straight-rail", position = { track.x, y }, radius = 0.5 })
    local at = rails[1].position
    assert(rails[1].destroy(), "the rail is still there")
    return function() put("straight-rail", at.x, at.y, defines.direction.north) end
  end

  local function build()
    game.forces.player.create_ghost_on_entity_death = true
    -- 1. Both stops read the same chest.
    local shared = iron(0, "shared")
    T.lines(shared, "bottom", { { way = "request", item = "iron-plate", room = 2000, smallest = 1000 } })
    local last = shared.top
    for y = -55, 55, 10 do
      local pole = put("big-electric-pole", shared.x + 6, y)
      join(last, pole)
      last = pole
    end
    join(last, shared.bottom)
    shared.bottom_chest.destroy()
    -- 2. A station whose wire breaks just before a train is sent there.
    local broken = iron(1, "broken")
    broken.halfway = halfway(broken, "station", 21, true, "Broken")
    broken.box = put("steel-chest", broken.x - 3.5, 21)
    join(broken.halfway, broken.box)
    T.lines(broken, "halfway", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    broken.halfway.trains_limit = 0
    -- 3. The way to a depot is cut. One train has no other depot, and the other one has.
    for index, name in pairs({ [2] = "cut", [3] = "other" }) do
      t[name] = T.track(index)
      t[name].depot = halfway(t[name], "depot", -45, false, "Depot " .. name)
    end
    t.other.second = halfway(t.other, "depot", 40, true, "Second depot")
    t.other.second.train_stop_priority = 10
    -- 4. The only fuel stop is closed.
    local closed = iron(4, "closed")
    closed.depot = halfway(closed, "depot", 15, true, "Depot closed")
    closed.fuel = halfway(closed, "fuel", 31, true, "Fuel closed")
    closed.fuel.trains_limit = 0
    -- 5. Something else is put on the train.
    local extra = iron(5, "extra")
    T.lines(extra, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 }, { way = "request", item = "copper-plate", room = 500, smallest = 500 } })
    -- 6. The player changes what the train waits for.
    iron(6, "waits")
    -- 7. A little iron must not keep the copper away.
    local small = T.track(7)
    t.small = small
    inside("small", 1).set_bar(3)
    inside("small", 2).set_bar(1)
    small.top_chest.insert({ name = "iron-plate", count = 100 })
    small.top_chest.insert({ name = "copper-plate", count = 200 })
    small.bottom_chest.insert({ name = "copper-plate", count = 200 })
    T.lines(small, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "copper-plate" } })
    T.lines(small, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 }, { way = "request", item = "copper-plate", room = 400, smallest = 200 } })
    -- 8. Two filters that both let in normal iron, but only one lets in rare iron.
    if script.active_mods.quality then
      local better = T.track(9)
      t.better = better
      inside("better", 1).set_filter(1, { name = "iron-plate", quality = "normal", comparator = "≥" })
      inside("better", 1).set_filter(2, { name = "iron-plate", quality = "normal", comparator = "≤" })
      inside("better", 1).set_bar(3)
      inside("better", 2).set_bar(1)
      for _, item in pairs({ "iron-plate", "iron-plate/rare" }) do
        local stack = T.item(item)
        stack.count = 100
        better.top_chest.insert(stack)
        stack.count = 300
        better.bottom_chest.insert(stack)
      end
      T.lines(better, "top", { { way = "provide", item = "iron-plate" }, { way = "provide", item = "iron-plate/rare" } })
      T.lines(better, "bottom", { { way = "request", item = "iron-plate", room = 1000 }, { way = "request", item = "iron-plate/rare", room = 1000 } })
    end
    -- 9. One of two wires is unplugged.
    local wires = T.track(10, true)
    t.wires = wires
    wires.top_chest.insert({ name = "iron-plate", count = 1000 })
    local box = put("constant-combinator", wires.top.position.x + 3, wires.top.position.y + 2)
    join(box, wires.top, GREEN)
    box.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "item", name = "iron-plate", quality = "normal" }, min = 20 })
    T.lines(wires, "top", { { way = "provide", item = "iron-plate", stock = { red = true, green = true } } })
    -- 10. The player gives a slot another filter while the train loads.
    iron(8, "filter")
  end

  local function wires_run(tick)
    local stop = t.wires.top
    local function trouble() return key(hook("look", stop)) or "fine" end
    if tick == 100 then
      same("both wires work", trouble(), "fine")
      t.wires.top_chest.destroy()
      same("one is unplugged", trouble(), "waybill.wire-lost")
      local data = hook("call", "copies", "pack", stop)
      same("a blueprint doesn't know which wires worked", data.lines[1].worked, nil)
      hook("call", "copies", "unpack", stop, data, true)
      same("the same settings again don't hide that", trouble(), "waybill.wire-lost")
      hook("call", "copies", "unpack", t.wires.bottom, data, true)
      same("another stop doesn't get it", trouble() and key(hook("look", t.wires.bottom)) or "fine", "fine")
      stop.die()
    elseif tick == 105 then
      local ghost = game.surfaces["trips"].find_entities_filtered({ ghost_name = "train-stop", position = { t.wires.x + 2, -59 }, radius = 2 })[1]
      local _, new = ghost.revive({ raise_revive = true })
      t.wires.top = new
      stop = new
      same("a stop that is built again still knows it", trouble(), "waybill.wire-lost")
      local data = hook("call", "copies", "pack", stop)
      data.lines[1].stock = { green = true }
      hook("call", "copies", "unpack", stop, data, true)
      same("the player can choose the other wire only", trouble(), "fine")
    end
  end

  return function(tick)
    if tick == 1 then T.build_ground(true) return build() end
    if tick < 2 then return end
    for _, name in pairs({ "extra", "small", "better" }) do if t[name] then T.work(t[name]) end end
    wires_run(tick)

    if tick == 4 * WAIT then
      same("a train can't add to a stock that it takes from", { trip("shared"), say(t.shared.bottom) }, { nil, "waiting waybill.same-stock" })
    end

    once("broken", stage("broken") == "loading", function()
      t.broken.train.insert({ name = "iron-plate", count = 300 })
      t.broken.halfway.trains_limit = 1
      t.broken.box.destroy()
      hook("call", "away", "send", t.broken.train.id)
      same("no train goes to a stop whose wire just broke", { trip("broken"), record("broken").away ~= nil }, { nil, true })
    end)

    for _, name in pairs({ "cut", "other" }) do
      once(name, errand(name) and t[name].train.speed ~= 0, function() t[name].mend = cut(t[name], -33) end)
    end
    if later("cut", LATE - 60) then same("no alert on the way to a depot before 30 seconds", errand("cut").late, nil) end
    if later("cut", LATE + 2 * WAIT) then
      same("an alert when there is no way to a depot", { errand("cut").late, key(hook("call", "train_panel", "status", record("cut"))) }, { true, "waybill.no-path-to-provider" })
      local found = false
      for _, row in pairs(hook("call", "overview", "problems", game.forces.player)) do found = found or row.train == t.cut.train.id end
      same("the overview has it, too", found, true)
      t.cut.mend()
    end
    once("cut done", seen.cut and t.cut.train.station == t.cut.depot)
    if later("cut done", WAIT) then same("then it is fine again", errand("cut").late, nil) end
    once("other done", seen.other and t.other.train.station == t.other.second, function() same("with another depot, it goes there", errand("other").stop == t.other.second, true) end)

    once("closed", stage("closed") == "loading", function()
      T.lines(t.closed, "bottom", {})
      t.closed.train.insert({ name = "iron-plate", count = 300 })
      T.fuel(t.closed.train, 3)
      hook("call", "away", "send", t.closed.train.id)
    end)
    once("closed parked", seen.closed and t.closed.train.station == t.closed.depot, function()
      same("without a free fuel stop, a train with cargo waits at a depot", { errand("closed").kind, record("closed").thirsty }, { "depot", true })
      t.closed.fuel.trains_limit = 1
    end)
    once("closed fuel", seen["closed parked"] and errand("closed") and errand("closed").kind == "fuel")

    once("extra", stage("extra") == "bring", function()
      t.extra.train.insert({ name = "copper-plate", count = 500 })
      local stop = hook("stop", t.extra.bottom)
      same("other cargo counts as on the way, too", { hook("call", "trips", "coming", stop, stop.lines[1], "iron-plate"), hook("call", "trips", "coming", stop, stop.lines[2], "copper-plate") }, { 1000, 500 })
    end)

    once("waits", stage("waits") == "loading", function()
      local schedule = t.waits.train.get_schedule()
      schedule.change_wait_condition({ schedule_index = schedule.current }, 1, { type = "time", ticks = 36000 })
    end)
    if later("waits", LATE + 2 * WAIT) then
      same("a train with another wait still loads", { stage("waits"), trip("waits").late, t.waits.train.station == t.waits.top }, { "loading", true, true })
      hook("call", "away", "send", t.waits.train.id)
      same("and it can be sent away", { trip("waits"), test.schedule_of(t.waits.train) }, { nil, "" })
      T.lines(t.waits, "bottom", {})
    end

    once("small", trip("small"), function()
      same("a little iron doesn't keep the copper away", { trip("small").load[1].item, trip("small").load[1].amount, #trip("small").load }, { "copper-plate", 200, 1 })
    end)
    if t.better and tick == 2 then
      local wagons = { tank = 0, { any = 0, only = { { kind = "iron-plate|≥normal", count = 1 }, { kind = "iron-plate|≤normal", count = 1 } } } }
      same("normal iron leaves the slot that rare iron needs", hook("call", "trains", "can_take", { wagons = wagons, tank = 0 }, { { item = "iron-plate", amount = 100 }, { item = "iron-plate/rare", amount = 100 } }), true)
    end
    once("better", t.better and stage("better") == "bring", function()
      same("both fit in", { t.better.train.get_item_count(T.item("iron-plate")), t.better.train.get_item_count(T.item("iron-plate/rare")) }, { 100, 100 })
    end)

    -- Late, because it stopped the game once.
    once("filter", tick > 5000 and stage("filter") == "loading", function()
      inside("filter", 1).set_filter(1, { quality = "normal", comparator = "=" })
      hook("call", "away", "send", t.filter.train.id)
      local filter = inside("filter", 1).get_filter(1)
      same("a filter without an item stays, and the others go", { filter ~= nil, filter and filter.name or "any", inside("filter", 1).get_filter(2) or "none" }, { true, "any", "none" })
    end)

    if tick == 5990 then
      for _, name in ipairs({ "broken", "cut done", "other done", "closed parked", "closed fuel", "extra", "waits", "small", "filter", t.better and "better" or "small" }) do
        same("step " .. name .. " was reached", seen[name] ~= nil, true)
      end
      test.finish("twists")
    end
  end
end
