-- The choices run: what must not get in the way of a trip. Wagons with filters, trains and depots without a way,
-- stops that share wires, math that doesn't work for one item, and a provider that changes its mind.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local CARGO = defines.inventory.cargo_wagon
local WAIT = 150 -- ticks for the mod to see a change

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t, seen = {}, {}
  local function once(name, when, run)
    if not seen[name] and when then seen[name] = game.tick run() end
  end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function put(name, x, y)
    return assert(game.surfaces["trips"].create_entity({ name = name, position = { x, y }, force = "player" }), "no " .. name)
  end
  local function join(a, b, color) a.get_wire_connector(color, true).connect_to(b.get_wire_connector(color, true)) end
  local function line(way, item, more)
    local new = { way = way, item = item }
    for key, value in pairs(more or {}) do new[key] = value end
    return new
  end
  local function inside(track, i) return track.train.cargo_wagons[i].get_inventory(CARGO) end
  local function bars(track) return { inside(track, 1).get_bar(), inside(track, 2).get_bar() } end
  local function trip(name) return hook("trip", t[name].train) end
  local function reason(entity, id) return hook("status", entity, id or 1).text[1] end
  local function want(stop, items)
    local asks = put("constant-combinator", stop.position.x + 2.5 * (stop.direction == defines.direction.north and 1 or -1), stop.position.y + 2)
    join(asks, stop, GREEN)
    local section, slot = asks.get_or_create_control_behavior().get_section(1), 0
    for item, count in pairs(items) do
      slot = slot + 1
      section.set_slot(slot, { value = { type = "item", name = item, quality = "normal" }, min = count })
    end
    return asks
  end
  -- Two stops with the same wire.
  local function share(a, b, color)
    local last = a
    for x = a.position.x + 5, b.position.x - 1, 6 do
      local pole = put("small-electric-pole", x, 66)
      join(last, pole, color)
      last = pole
    end
    join(last, b, color)
  end

  local function build()
    -- One wagon has two open slots, and the other one two slots for iron. Both orders of wagons and of lines.
    for number, index in ipairs({ 0, 1, 17, 18 }) do
      local track, name = T.track(index), "slots" .. number
      track.plain, track.iron_first = number % 2 == 1 and 1 or 2, number > 2
      local plain, iron = inside(track, track.plain), inside(track, 3 - track.plain)
      for i = 1, 40 do iron.set_filter(i, "iron-plate") end
      plain.set_bar(3)
      iron.set_bar(3)
      for _, item in pairs({ "iron-plate", "copper-plate" }) do track.top_chest.insert({ name = item, count = 1000 }) end
      T.lines(track, "top", { line("provide", "iron-plate"), line("provide", "copper-plate") })
      local lines = { line("request", "copper-plate", { room = 100, smallest = 100 }), line("request", "iron-plate", { room = 200, smallest = 200 }) }
      if track.iron_first then lines[1], lines[2] = lines[2], lines[1] end
      T.lines(track, "bottom", lines)
      t[name] = track
    end
    -- Slots for rare iron only.
    local q = T.track(2)
    if script.active_mods.quality then
      for i = 1, 40 do inside(q, 1).set_filter(i, { name = "iron-plate", quality = "rare", comparator = "=" }) end
      inside(q, 2).set_bar(1)
      q.top_chest.insert({ name = "iron-plate", count = 1000 })
      T.lines(q, "top", { line("provide", "iron-plate") })
      T.lines(q, "bottom", { line("request", "iron-plate", { room = 1000, smallest = 1000 }) })
      t.quality = q
    end
    -- Four trains without a way are better choices than the one that can go, because they carry more.
    local w = T.track(3)
    inside(w, 2).set_bar(1)
    w.top_chest.insert({ name = "iron-plate", count = 4800 })
    T.lines(w, "top", { line("provide", "iron-plate") })
    T.lines(w, "bottom", { line("request", "iron-plate", { room = 8000 }) })
    t.way = w
    -- And four depots without a way are better than the one that has one.
    local d = T.track(4)
    t.depot = d
    for index = 5, 8 do
      local other = T.track(index)
      hook("join", other.train, { [w.network] = true })
      local depot = T.halfway(other, "depot", 10)
      depot.train_stop_priority = 90
      hook("set", depot, { networks = { [d.network] = true } })
    end
    d.stop = T.halfway(d, "depot", -30) -- north of the train, because it comes from the south
    -- A way that is there only later.
    local g = T.track(9)
    g.gap = {}
    for _, rail in pairs(game.surfaces["trips"].find_entities_filtered({ name = "straight-rail", area = { { g.x - 1, -45 }, { g.x + 1, -41 } } })) do
      g.gap[#g.gap + 1] = rail.position
      rail.destroy()
    end
    g.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(g, "top", { line("provide", "iron-plate") })
    T.lines(g, "bottom", { line("request", "iron-plate", { room = 1000, smallest = 1000 }) })
    t.gap = g
    -- Two stops with their own iron and the same coal, and two with the same iron.
    for index, name in pairs({ [10] = "coal1", [11] = "coal2", [12] = "iron1", [13] = "iron2" }) do
      local track = T.track(index)
      track.train.manual_mode = name:find("2") ~= nil
      track.top_chest.insert({ name = "iron-plate", count = 1000 })
      T.lines(track, "top", { line("provide", "iron-plate") })
      T.lines(track, "bottom", name:find("coal") and {
        line("request", "iron-plate", { room = 1000, smallest = 1000, stock = { red = true } }), line("request", "coal", { room = 1000, smallest = 1000, stock = { green = true } }),
      } or { line("request", "iron-plate", { room = 1000, smallest = 1000 }) })
      t[name] = track
    end
    join(put("steel-chest", t.coal1.bottom.position.x + 0.5, 66), t.coal1.bottom, GREEN)
    share(t.coal1.bottom, t.coal2.bottom, GREEN)
    share(t.iron1.bottom, t.iron2.bottom, RED)
    -- Math that can't be worked out for iron, because its stack size is 100. Coal has 50.
    local m = T.track(14)
    m.top_chest.insert({ name = "iron-plate", count = 2000 })
    m.top_chest.insert({ name = "coal", count = 1500 })
    local math_text = "1000 + (s - 100) / (s - 100)"
    T.lines(m, "top", { { way = "provide", whole = true, hold = 1001, typed = { hold = math_text } } })
    T.lines(m, "bottom", { line("request", "iron-plate", { room = 1000, smallest = 1000 }), { way = "request", whole = true, smallest = 50, typed = { smallest = "s / (s - 100)" } } })
    want(m.bottom, { coal = 10, ["copper-plate"] = 10 })
    t.math = m
    -- A provider by wire that is empty before the train has loaded all.
    local e = T.track(15)
    e.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(e, "top", { { way = "provide", whole = true } })
    T.lines(e, "bottom", { line("request", "iron-plate", { room = 1000, smallest = 1000 }) })
    t.empty = e
    -- A provider that has its turn first, and asks for the same item before the requester has its turn.
    local c = T.track(16)
    c.top_chest.insert({ name = "iron-plate", count = 1000 })
    c.bottom_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(c, "top", { { way = "provide", whole = true }, { way = "request", whole = true } })
    T.lines(c, "bottom", { line("request", "iron-plate", { room = 1000, smallest = 1000 }) })
    c.asks = want(c.top, { coal = 1 })
    c.top.train_stop_priority, c.bottom.train_stop_priority = 90, 10
    t.change = c
  end

  return function(tick)
    if tick == 1 then
      T.build_ground(true)
      return build()
    end
    for name, track in pairs(t) do if name ~= "empty" and not name:find("slots") then T.work(track) end end

    -- Each item goes in the slots that are kept for it.
    for number = 1, 4 do
      local name = "slots" .. number
      local track = t[name]
      local mixed = { copper = inside(track, track.plain), iron = inside(track, 3 - track.plain) }
      once(name, trip(name), function()
        same("a load with filters gets all its slots, " .. name, bars(track), track.plain == 1 and { 2, 3 } or { 3, 2 })
      end)
      once(name .. "load", trip(name) and trip(name).stage == "loading", function()
        for kind, inventory in pairs(mixed) do inventory.insert({ name = kind .. "-plate", count = kind == "iron" and 200 or 100 }) end
      end)
      once(name .. "gone", trip(name) and trip(name).stage == "bring", function()
        same("the train leaves with both items, " .. name, { track.train.get_item_count("copper-plate"), track.train.get_item_count("iron-plate") }, { 100, 200 })
        same("and the player's bars are back, " .. name, bars(track), { 3, 3 })
      end)
    end

    if t.quality then
      once("q1", tick == WAIT, function()
        same("slots for rare iron don't take normal iron", { reason(t.quality.bottom), trip("quality") }, { "waybill.no-fit" })
        for i = 1, 40 do inside(t.quality, 1).set_filter(i, { name = "iron-plate", quality = "normal", comparator = i < 20 and ">=" or "=" }) end
      end)
      once("q2", seen.q1 and trip("quality") and trip("quality").stage == "bring", function()
        same("slots for normal iron, or normal and better, do", t.quality.train.get_item_count("iron-plate"), 1000)
      end)
    end

    once("way", trip("way"), function() same("trains without a way don't hide the one that has one", tick < 6 * WAIT, true) end)
    once("depot", hook("errand", t.depot.train), function()
      same("depots without a way don't hide the one that has one", hook("errand", t.depot.train).stop == t.depot.stop, true)
    end)

    once("gap", tick == 4 * WAIT, function()
      same("a way with a gap", { reason(t.gap.bottom), trip("gap") }, { "waybill.no-path-to-provider" })
      for _, position in pairs(t.gap.gap) do put("straight-rail", position.x, position.y) end
    end)
    once("gap2", seen.gap and trip("gap"), function() same("a new rail is noticed soon", tick < 6 * WAIT, true) end)

    once("coal", trip("coal1"), function() end)
    if later("coal", WAIT) then
      same("the same coal doesn't make it the same iron", { reason(t.coal2.bottom), hook("status", t.coal2.bottom, 1).kind }, { "waybill.train-manual", "waiting" })
      t.coal2.train.manual_mode = false
    end
    once("coal2", trip("coal2"), function() end)
    once("iron", trip("iron1"), function() end)
    if later("iron", WAIT) then
      same("iron on its way to the same stock counts", hook("status", t.iron2.bottom, 1).text, { "waybill.enough-shared", "0", "1,000", "1,000" })
    end

    once("math", tick == 3 * WAIT, function()
      same("the item without a result isn't given", reason(t.math.bottom), "waybill.provider-trouble")
      local text = hook("status", t.math.top, 1).text
      same("the provider says why", { text[2], text[4] }, { { "waybill.ready-kinds", 1 }, { "waybill.for-item", "[item=iron-plate]", { "waybill.math-item", { "waybill.hold" } } } })
      text = hook("status", t.math.bottom, 2).text
      local told = {}
      for i = 2, #text do if type(text[i]) == "table" and text[i][3][1] == "waybill.math-item" then told[#told + 1] = text[i][2] end end
      same("and so does the requester", told, { "[item=copper-plate]" })
      same("a result of zero is fine", hook("each", "hold", "100 - s", { "coal", "iron-plate" }), { 50, 0 })
      same("a division by zero is not", hook("each", "hold", "10 / (s - 100)", { "coal", "iron-plate" }), { 0, "mistake" })
      same("math may work for only some items", hook("typed", { whole = true }, "hold", "s / (s - 50)"), { 2, false })
      same("but not for none", hook("typed", { whole = true }, "hold", "s / 0"), { 0, true })
    end)

    once("empty", trip("empty") and trip("empty").stage == "loading", function() t.empty.top_chest.clear_items_inside() end)
    if later("empty", WAIT) then
      same("an empty provider still shows its train", say(t.empty.top), "coming waybill.trip-loading")
    end

    local c = t.change
    once("change", tick > 2 * WAIT and not hook("queued", c.top) and hook("queued", c.bottom), function()
      c.bottom_chest.clear_items_inside()
      c.asks.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "item", name = "iron-plate", quality = "normal" }, min = 5000 })
    end)
    if later("change", WAIT) then
      same("a provider that now asks for the item keeps it", { trip("change"), hook("status", c.bottom, 1).kind, c.train.manual_mode }, { nil, "waiting", false })
    end

    if tick == 4000 then
      for _, name in ipairs({ "slots1gone", "slots2gone", "slots3gone", "slots4gone", "way", "depot", "gap2", "coal2", "iron", "math", "empty", "change", t.quality and "q2" or "way" }) do
        same("step " .. name .. " was reached", seen[name] ~= nil, true)
      end
      test.finish("choices")
    end
  end
end
