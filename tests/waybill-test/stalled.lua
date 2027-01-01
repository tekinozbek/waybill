-- The stalled run: trains with little fuel, the wrong fuel or none, a fuel stop without fuel, a red signal, cargo that
-- nobody ordered, an artillery wagon, and items that are still in the hands of inserters.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local NORTH, SOUTH, EAST = defines.direction.north, defines.direction.south, defines.direction.east

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run) if not seen[name] and when then seen[name] = game.tick if run then run() end end end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function trip(name) return hook("trip", t[name].train) end
  local function errand(name) return hook("errand", t[name].train) end
  local function why(name) return hook("call", "trains", "not_free", hook("record", t[name].train)) end
  local function put(name, x, y, direction)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function join(a, b, color) a.get_wire_connector(color, true).connect_to(b.get_wire_connector(color, true)) end
  local function iron(name, index, no_train)
    local track = T.track(index, no_train)
    t[name] = track
    track.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(track, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(track, "bottom", { { way = "request", item = "iron-plate", room = 1000, smallest = 1000 } })
    return track
  end
  local function shown(name)
    for _, row in pairs(hook("call", "overview", "problems", game.forces.player)) do
      if row.train == t[name].train.id then return row.text[1]:find("%.is%-") and row.text[2][1] or row.text[1] end
    end
  end
  local function empty(name)
    for _, side in pairs(t[name].train.locomotives) do
      for _, locomotive in pairs(side) do locomotive.burner.inventory.clear() locomotive.burner.remaining_burning_fuel = 0 end
    end
  end
  local function fuel_stop(name, index, coal, fuel)
    local track = T.track(index)
    t[name] = track
    T.fuel(track.train, coal)
    track.fuel = T.halfway(track, "fuel", -40)
    hook("set", track.fuel, { networks = { [track.network] = true } })
    for _, chest in pairs(game.surfaces["trips"].find_entities_filtered({ name = "steel-chest", area = { { track.x + 1, -39 }, { track.x + 4, -10 } } })) do
      chest.clear_items_inside()
      if fuel then chest.insert({ name = fuel, count = 200 }) end
    end
  end

  -- A stop in the middle that asks for a full train of plates by wire and gets them with big inserters.
  local function hands()
    local h = T.track(12, true)
    t.hands = h
    for side, dx in pairs({ top = 1, bottom = -1 }) do
      local chest = h[side .. "_chest"]
      local more = put("steel-chest", chest.position.x + dx, chest.position.y)
      join(chest, more, RED)
      for _, one in pairs({ chest, more }) do one.insert({ name = "iron-plate", count = 4800 }) end
    end
    h.middle = T.halfway(h, "station", 10, true)
    for _, side in pairs({ "top", "bottom" }) do T.lines(h, side, { { way = "provide", item = "iron-plate" } }) end
    put("electric-energy-interface", h.x - 7, -20)
    put("substation", h.x - 5, -12)
    put("substation", h.x - 5, 4)
    game.forces.player.bulk_inserter_capacity_bonus = 11
    local last = h.middle
    for _, y in pairs({ 1.5, 0.5, -0.5, -1.5, -5.5, -6.5, -7.5, -8.5 }) do
      put("bulk-inserter", h.x - 1.5, y, EAST)
      local chest = put("steel-chest", h.x - 2.5, y)
      join(chest, last, RED)
      last = chest
    end
    local asks = put("constant-combinator", h.x - 4, 12)
    join(asks, h.middle, GREEN)
    asks.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "item", name = "iron-plate", quality = "normal" }, min = 8000 })
    h.trains, h.trips = { T.train(h.x, -30), T.train(h.x, 45) }, {}
    for _, train in pairs(h.trains) do
      hook("join", train, { [h.network] = true })
      train.manual_mode = false
    end
    T.lines(h, "middle", { { way = "request", whole = true, wanted = { green = true }, stock = { red = true } } })
  end

  local function build()
    T.build_ground(true)
    fuel_stop("rest", 0, 20, "rocket-fuel")
    fuel_stop("dry", 1, 2)
    iron("low", 2)
    T.fuel(t.low.train, 5)
    iron("empty", 3)
    iron("signal", 4)
    fuel_stop("cargo", 5, 100, "coal")
    -- One signal for each way.
    for _, side in pairs({ -1, 1 }) do
      local signal = put("rail-signal", t.signal.x + 1.5 * side, 10.5, side == 1 and SOUTH or NORTH)
      t.signal[side] = signal
    end
    join(t.signal[-1], t.signal[1], RED)
    local art = iron("art", 6, true)
    local cars = {}
    for i, name in ipairs({ "locomotive", "cargo-wagon", "artillery-wagon", "locomotive" }) do
      cars[i] = put(name, art.x, -10.5 + (i - 1) * 7, i == 4 and SOUTH or NORTH)
      if name == "locomotive" then cars[i].insert({ name = "coal", count = 100 }) end
    end
    cars[3].insert({ name = "artillery-shell", count = 5 })
    art.train = cars[1].train
    T.join(art)
    hands()
  end
  local function close(on)
    for _, side in pairs({ -1, 1 }) do
      local control = t.signal[side].get_or_create_control_behavior()
      control.close_signal = on
      control.circuit_condition = { first_signal = { type = "virtual", name = "signal-A" }, comparator = "=", constant = 0 }
    end
  end

  return function(tick)
    if tick == 1 then return build() end
    for _, name in ipairs({ "low", "empty", "signal" }) do T.work(t[name]) end

    local rest, dry = t.rest, t.dry
    once("rest", rest.train.station == rest.fuel)
    once("rest leaves", seen.rest and not errand("rest"), function()
      same("a train with a rest of other fuel leaves the fuel stop", { why("rest"), hook("call", "errands", "fuel", rest.train) > 0.6 }, { nil, true })
    end)
    once("dry", dry.train.station == dry.fuel)
    if later("dry", 1500) then same("no alert at a fuel stop yet", { errand("dry").late, errand("dry").alerted }, {}) end
    if later("dry", 2300) then
      same("an alert when a fuel stop gives no fuel", { errand("dry").late, errand("dry").alerted ~= nil, shown("dry") }, { true, true, "waybill.fuel-alert" })
      T.fuel(dry.train, 60)
    end
    if later("dry", 3100) then same("with fuel by hand, it goes on", { errand("dry"), why("dry") }, {}) end

    if tick == 900 then
      same("a train low on fuel gets no trip, also without a fuel stop", { trip("low"), why("low"), say(t.low.bottom), shown("low") }, { nil, "low-fuel", "waiting waybill.train-low-fuel", "waybill.train-low-fuel" })
      T.fuel(t.low.train, 100)
    end
    if tick == 1500 then same("it does with fuel", trip("low") ~= nil, true) end

    once("empty", trip("empty") and trip("empty").stage == "bring", function() empty("empty") end)
    if later("empty", 900) then
      same("a train without fuel on its way", { trip("empty").why, say(t.empty.bottom), shown("empty") }, { "no-fuel", "waiting waybill.way-no-fuel", "waybill.way-no-fuel" })
      T.fuel(t.empty.train, 50)
    end
    once("empty done", seen.empty and not trip("empty"))

    once("signal", trip("signal") and trip("signal").stage == "bring", function() close(true) end)
    if later("signal", 6600) then
      same("waiting at a signal is normal", { t.signal.train.state == defines.train_state.wait_signal, trip("signal").late, say(t.signal.bottom) }, { true, nil, "coming waybill.trip-bring" })
    end
    if later("signal", 8300) then
      same("but not for 2 minutes", { trip("signal").late, trip("signal").alerted ~= nil, shown("signal") }, { true, true, "waybill.way-stopped" })
      close(false)
    end
    once("signal done", seen.signal and not trip("signal"))

    if tick == 400 then t.cargo.train.insert({ name = "copper-plate", count = 100 }) end
    if tick == 900 then
      same("cargo that nobody ordered needs a look", { why("cargo"), shown("cargo") }, { "cargo", "waybill.train-cargo" })
      T.fuel(t.cargo.train, 2)
    end
    once("cargo", tick > 900 and t.cargo.train.station == t.cargo.fuel)

    if tick == 900 then same("an artillery wagon is the reason", { why("art"), say(t.art.bottom), trip("art") }, { "other-cars", "waiting waybill.train-other-cars" }) end

    for _, train in pairs(t.hands.trains) do
      local now, list = hook("trip", train), t.hands.trips
      if now and now.stage == "loading" then
        local more = now.load[1].amount - train.get_item_count("iron-plate")
        if more > 0 then train.insert({ name = "iron-plate", count = more }) end
      end
      if now then list[train.id .. " " .. now.load[1].amount] = now.load[1].amount end
    end

    if tick == 9900 then
      local amounts = {}
      for _, amount in pairs(t.hands.trips) do amounts[#amounts + 1] = amount end
      same("no train comes for what the inserters hold", amounts, { 8000 })
      local got = 0
      for _, chest in pairs(game.surfaces["trips"].find_entities_filtered({ name = "steel-chest", position = { t.hands.x - 2.5, -3 }, radius = 7 })) do got = got + chest.get_item_count("iron-plate") end
      same("and all of it arrives", got, 8000)
      for _, name in ipairs({ "rest", "rest leaves", "dry", "empty", "empty done", "signal", "signal done", "cargo" }) do same("step " .. name .. " was reached", seen[name] ~= nil, true) end
      test.finish("stalled")
    end
  end
end
