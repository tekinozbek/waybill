-- The rules run: which train is sent with what. Requests and provides by wire, mixed loads, priority and
-- train limits. Each case has a track of its own.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local tracks, seen = {}, {}

  local function once(name, when, run)
    if not seen[name] and when then seen[name] = true run() end
  end
  local function put(name, x, y, more)
    local data = { name = name, position = { x, y }, force = "player" }
    for key, value in pairs(more or {}) do data[key] = value end
    return assert(game.surfaces["trips"].create_entity(data), "no " .. name)
  end
  local function load_of(track)
    local trip, list = hook("trip", track.train), {}
    for _, part in ipairs(trip and trip.load or {}) do list[part.item] = part.amount end
    return trip and list
  end
  local function bars(train)
    local list = {}
    for i, wagon in ipairs(train.cargo_wagons) do list[i] = wagon.get_inventory(defines.inventory.cargo_wagon).get_bar() end
    return list
  end
  local function request(item, room, more)
    local line = { way = "request", item = item, room = room, smallest = T.smallest(room) }
    for key, value in pairs(more or {}) do line[key] = value end
    return line
  end
  local function provide(item, more)
    local line = { way = "provide", item = item }
    for key, value in pairs(more or {}) do line[key] = value end
    return line
  end
  -- A combinator on the green wire that says what is wanted.
  local function want(track, items)
    if not track.asks then
      track.asks = put("constant-combinator", track.bottom.position.x - 2.5, track.bottom.position.y + 2)
      track.asks.get_wire_connector(GREEN, true).connect_to(track.bottom.get_wire_connector(GREEN, true))
    end
    local section, slot = track.asks.get_or_create_control_behavior().get_section(1), 0
    section.filters = {}
    for item, count in pairs(items) do
      slot = slot + 1
      section.set_slot(slot, { value = { type = "item", name = item, quality = "normal" }, min = count })
    end
  end
  -- A station halfway with its own chest, for trains that go south, as those that come from the top.
  local function station_halfway(track, y)
    local stop = put("train-stop", track.x - 2, y, { direction = defines.direction.south })
    stop.backer_name = "Halfway " .. track.x
    hook("call", "stops", "set_kind", stop, "station")
    hook("set", stop, { size = "LCCL" })
    local chest = put("steel-chest", stop.position.x - 1.5, stop.position.y)
    chest.get_wire_connector(RED, true).connect_to(stop.get_wire_connector(RED, true))
    track.halfway = stop
    return chest
  end

  local function build()
    -- 1. A wire asks for a small order, and the provider offers all it has.
    local w = T.track(0)
    for item, count in pairs({ ["small-electric-pole"] = 500, ["electronic-circuit"] = 1000, ["iron-plate"] = 1000 }) do w.top_chest.insert({ name = item, count = count }) end
    T.lines(w, "top", { { way = "provide", whole = true } })
    T.lines(w, "bottom", { { way = "request", whole = true } })
    want(w, { ["small-electric-pole"] = 50, ["electronic-circuit"] = 100 })
    tracks.w = w
    -- 2. Two bulk requests that fill a train only together.
    local m = T.track(1)
    m.top_chest.insert({ name = "iron-plate", count = 2400 })
    m.top_chest.insert({ name = "copper-plate", count = 2400 })
    for _, item in pairs({ "iron-plate", "copper-plate" }) do
      local more = put("steel-chest", m.top_chest.position.x + 1, m.top_chest.position.y + (item == "iron-plate" and 0 or 1))
      more.insert({ name = item, count = 2400 })
      more.get_wire_connector(RED, true).connect_to(m.top_chest.get_wire_connector(RED, true))
      m.bottom_chest.insert({ name = item, count = 2000 })
    end
    T.lines(m, "top", { provide("iron-plate"), provide("copper-plate") })
    T.lines(m, "bottom", { request("iron-plate", 6000) })
    tracks.m = m
    -- 3. A stop that asks for something never offers it, and a line of its own comes before the wire.
    local l = T.track(2)
    l.train.manual_mode = true
    for _, item in pairs({ "iron-plate", "coal", "stone" }) do l.bottom_chest.insert({ name = item, count = 100 }) end
    T.lines(l, "bottom", { { way = "provide", whole = true }, { way = "request", whole = true }, request("coal", 1000) })
    want(l, { ["iron-plate"] = 200, coal = 300 })
    tracks.l = l
    -- 4. Train limits.
    local c = T.track(3)
    c.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(c, "top", { provide("iron-plate") })
    T.lines(c, "bottom", { request("iron-plate", 1000) })
    c.top.trains_limit = 0
    tracks.c = c
    -- 5. and 6. Two stops want the same train. The priority says who gets it, wherever it is.
    for index, high in pairs({ [4] = "halfway", [5] = "bottom" }) do
      local p = T.track(index)
      p.train.manual_mode = true
      p.top_chest.insert({ name = "iron-plate", count = 2000 })
      station_halfway(p, 30)
      T.lines(p, "top", { provide("iron-plate") })
      T.lines(p, "bottom", { request("iron-plate", 1000) })
      T.lines(p, "halfway", { request("iron-plate", 1000) })
      p[high].train_stop_priority = 90
      p.high, p.low = p[high], p[high == "bottom" and "halfway" or "bottom"]
      tracks["p" .. index] = p
    end
    -- 7. Two providers: the one with the higher priority gives, although the other is closer.
    local q = T.track(6)
    q.train.manual_mode = true
    q.top_chest.insert({ name = "iron-plate", count = 1000 })
    station_halfway(q, 25).insert({ name = "iron-plate", count = 1000 })
    T.lines(q, "top", { provide("iron-plate") })
    T.lines(q, "halfway", { provide("iron-plate") })
    T.lines(q, "bottom", { request("iron-plate", 1000) })
    q.top.train_stop_priority = 90
    tracks.q = q
    -- 8. A smallest load for a request by wire.
    local s = T.track(7)
    s.top_chest.insert({ name = "small-electric-pole", count = 500 })
    T.lines(s, "top", { { way = "provide", whole = true, hold = 460, typed = { hold = "460" } } })
    T.lines(s, "bottom", { { way = "request", whole = true, smallest = 100, typed = { smallest = "2 * s" } } })
    want(s, { ["small-electric-pole"] = 60 })
    tracks.s = s
    -- 9. All slots are kept for iron, so the train isn't full before they are.
    local f = T.track(8)
    for _, wagon in pairs(f.train.cargo_wagons) do
      local inventory = wagon.get_inventory(defines.inventory.cargo_wagon)
      for i = 1, #inventory do inventory.set_filter(i, "iron-plate") end
    end
    f.top_chest.insert({ name = "iron-plate", count = 4800 })
    f.bottom_chest.insert({ name = "iron-plate", count = 2600 })
    T.lines(f, "top", { provide("iron-plate") })
    T.lines(f, "bottom", { request("iron-plate", 10000) })
    tracks.f = f
    -- 10. This train could serve the first track, but can't get there.
    local x = T.track(9)
    hook("join", x.train, { [w.network] = true })
    -- 11. So many items are missing that the stop can't look at all of them after it got a train.
    local k = T.track(10)
    k.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(k, "top", { provide("iron-plate") })
    T.lines(k, "bottom", { request("iron-plate", 1000), { way = "request", whole = true }, request("coal", 1000) })
    want(k, { stone = 1, wood = 1, pipe = 1, lab = 1, radar = 1, beacon = 1, boiler = 1, pump = 1, inserter = 1, sulfur = 1, battery = 1, ["stone-brick"] = 1 })
    tracks.k = k
  end

  return function(tick)
    if tick == 1 then
      T.build_ground()
      build()
      storage.rules = tracks
      return
    end
    for _, track in pairs(tracks) do T.work(track) end
    local w, m, c, s, q = tracks.w, tracks.m, tracks.c, tracks.s, tracks.q

    -- 1.
    once("w1", hook("trip", w.train), function()
      same("a wire gets exactly what it asks for, at once", load_of(w), { ["small-electric-pole"] = 50, ["electronic-circuit"] = 100 })
      same("the other slots are blocked", bars(w.train), { 3, 1 })
      local waits = 0
      for _, record in pairs(w.train.get_schedule().get_records()) do waits = math.max(waits, #(record.wait_conditions or {})) end
      same("the train waits for both items", waits, 2)
      want(w, { ["small-electric-pole"] = 70, ["electronic-circuit"] = 100 })
    end)
    once("w2", seen.w1 and hook("trip", w.train) and hook("trip", w.train).stage == "bring", function()
      same("only one small load is on its way", hook("trips_to", w.bottom), 1)
      w.look_at = tick + 130
      same("both items are on board", { w.train.get_item_count("small-electric-pole"), w.train.get_item_count("electronic-circuit") }, { 50, 100 })
    end)
    once("w2b", tick == w.look_at, function()
      -- With a reason to wait, there would be more text after the trip.
      same("the next one isn't tried yet", { hook("trips_to", w.bottom), #hook("status", w.bottom, 1).text }, { 1, 2 })
    end)
    once("w3", seen.w2 and load_of(w) and load_of(w)["electronic-circuit"] == nil, function()
      same("what was asked for meanwhile comes next", load_of(w), { ["small-electric-pole"] = 20 })
    end)
    once("w4", seen.w3 and not hook("trip", w.train) and w.bottom_chest.get_item_count("small-electric-pole") == 70, function()
      w.done_at = tick
    end)
    once("w5", w.done_at and tick > w.done_at + 130, function()
      same("then all is here", { say(w.bottom), hook("trip", w.train) }, { "fine waybill.all-here" })
      same("the provider still offers three kinds", hook("status", w.top, 1).text, { "waybill.ready-kinds", 3 })
      want(w, {})
      w.none_at = tick
    end)
    once("w6", w.none_at and tick > w.none_at + 130, function()
      same("a wire that asks for nothing", say(w.bottom), "fine waybill.nothing-wanted")
    end)

    -- 11.
    local k = tracks.k
    once("k1", hook("trip", k.train), function()
      k.look_at = tick + 130
      same("not all is looked at yet", { say(k.bottom, 1), say(k.bottom, 2), say(k.bottom, 3) }, { "coming waybill.trip-pick-up", "fine waybill.checking", "fine waybill.checking" })
    end)
    once("k2", tick == k.look_at, function()
      same("then each line has its reason", { say(k.bottom, 2), say(k.bottom, 3) }, { "waiting waybill.for-item", "waiting waybill.nobody-on-network" })
    end)

    -- 9.
    once("f1", tick == 200, function()
      same("slots with a filter have to be full too", { say(tracks.f.bottom), hook("trip", tracks.f.train) }, { "fine waybill.room-full" })
    end)

    -- 2.
    once("m1", tick == 200, function()
      same("one of them alone doesn't fill the train", { say(m.bottom), hook("trip", m.train), hook("stop", m.bottom).lines[1].status.normal or false }, { "waiting waybill.less-than-full", nil, false })
      T.lines(m, "bottom", { request("iron-plate", 6000), request("copper-plate", 6000) })
    end)
    once("m2", seen.m1 and hook("trip", m.train), function()
      same("together they do", load_of(m), { ["iron-plate"] = 4000, ["copper-plate"] = 4000 })
      same("each has a wagon", bars(m.train), { 41, 41 })
    end)
    if hook("trip", m.train) and hook("trip", m.train).stage == "loading" then
      for _, item in pairs({ "iron-plate", "copper-plate" }) do m.top_chest.insert({ name = item, count = 400 }) end
    end
    -- The chest is too small for all of it, so it is emptied all the time.
    if seen.m2 and not seen.m3 and (not hook("trip", m.train) or hook("trip", m.train).stage == "unloading") then
      m.got = m.got or {}
      for _, item in pairs({ "iron-plate", "copper-plate" }) do m.got[item] = (m.got[item] or 0) + m.bottom_chest.get_item_count(item) end
      m.bottom_chest.clear_items_inside()
      once("m3", #m.train.get_contents() == 0, function() same("both arrive", m.got, { ["iron-plate"] = 6000, ["copper-plate"] = 6000 }) end)
    end

    -- 3.
    once("l1", tick == 200, function()
      local l = tracks.l
      same("what a stop asks for isn't offered", hook("stop", l.bottom).lines[1].items, { stone = 100 })
      same("a line with its own amount comes before the wire", { say(l.bottom, 2), hook("status", l.bottom, 2).text[3] }, { "waiting waybill.for-item" })
      same("the wire asks only for the iron", hook("status", l.bottom, 2).text[2][2], "[item=iron-plate]")
    end)

    -- 4.
    once("c1", tick == 200, function()
      same("a stop with limit 0 is closed", { say(c.bottom), hook("status", c.bottom, 1).text[2], hook("trip", c.train) }, { "waiting waybill.limit", "Top 3" })
      c.top.trains_limit = 1
      c.bottom.trains_limit = 1
    end)
    once("c2", seen.c1 and hook("trip", c.train), function()
      same("the trip has a place at both stops from its beginning", { hook("call", "trips", "free_places", c.top), hook("call", "trips", "free_places", c.bottom) }, { 0, 0 })
    end)
    once("c3", seen.c2 and hook("trip", c.train) and hook("trip", c.train).stage == "loading", function()
      same("and isn't counted twice while it is there", { hook("call", "trips", "free_places", c.top), hook("call", "trips", "free_places", c.bottom) }, { 0, 0 })
    end)
    once("c4", seen.c3 and hook("trip", c.train) and hook("trip", c.train).stage == "unloading", function()
      same("the place at the provider is free again", { hook("call", "trips", "free_places", c.top), hook("call", "trips", "free_places", c.bottom) }, { 1, 0 })
    end)
    once("c5", seen.c4 and not hook("trip", c.train), function()
      c.bottom_chest.clear_items_inside()
      c.top_chest.insert({ name = "iron-plate", count = 1000 })
      c.again = true
    end)
    once("c6", c.again and hook("trip", c.train), function()
      same("a train that stands at a full stop can still go for more", load_of(c), { ["iron-plate"] = 1000 })
    end)

    -- 5. and 6. The train gets free just after the stop with the high priority was looked at.
    for name, p in pairs({ p4 = tracks.p4, p5 = tracks.p5 }) do
      once(name .. "a", tick > 200 and not hook("queued", p.high) and hook("queued", p.low), function() p.train.manual_mode = false end)
      once(name .. "b", seen[name .. "a"] and hook("trip", p.train), function()
        same("the higher priority gets the train, " .. name, hook("trip", p.train).to == p.high, true)
      end)
    end

    -- 7.
    once("q0", tick == 200, function() q.train.manual_mode = false end)
    once("q1", seen.q0 and hook("trip", q.train), function() same("the provider with the higher priority gives", hook("trip", q.train).from == q.top, true) end)

    -- 8.
    once("s1", tick == 200, function()
      same("a smallest load over what is wanted", { say(s.bottom), hook("status", s.bottom, 1).text[2][3][1] }, { "waiting waybill.for-item", "waybill.smallest-over-wanted" })
      want(s, { ["small-electric-pole"] = 200 })
    end)
    once("s2", tick == 400, function()
      same("the provider keeps its part", { hook("status", s.bottom, 1).text[2][3][1], hook("status", s.bottom, 1).text[2][3][3], hook("trip", s.train) }, { "waybill.provider-low", "40" })
      T.lines(s, "top", { { way = "provide", whole = true } })
    end)
    once("s3", seen.s2 and hook("trip", s.train), function() same("then all of it comes", load_of(s), { ["small-electric-pole"] = 200 }) end)

    if tick == 5000 then
      for _, name in ipairs({ "w2b", "f1", "w6", "m3", "l1", "c6", "p4b", "p5b", "q1", "s3", "k2" }) do same("step " .. name .. " was reached", seen[name] or false, true) end
      test.finish("rules")
    end
  end
end
