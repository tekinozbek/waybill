-- The points run: the wire points of a stop. Where they are, what they say while a train loads, and what happens to
-- their wires. Here, inserters load the trains, and the filters come from the points.
local T = require("trips")
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local CARGO = defines.inventory.cargo_wagon
local POINT = "waybill-wire-point"

return function(test)
  local hook, same = test.hook, test.same
  local t, seen = {}, {}
  local function once(name, when, run)
    if not seen[name] and when then seen[name] = game.tick run() end
  end
  local function later(name, after) return seen[name] and game.tick == seen[name] + after end
  local function ground() return game.surfaces["trips"] end
  local function put(name, x, y, direction)
    return assert(ground().create_entity({ name = name, position = { x, y }, direction = direction, force = "player" }), "no " .. name)
  end
  local function join(a, b, color) assert(a.get_wire_connector(color, true).connect_to(b.get_wire_connector(color, true)), "no wire") end
  local function points(stop)
    local list = {}
    for place, point in pairs((hook("stop", stop) or {}).points or {}) do list[place] = point.entity end
    return list
  end
  local function places(stop)
    local list = {}
    for place in pairs(points(stop)) do list[#list + 1] = place end
    table.sort(list)
    return list
  end
  local function count(x) return #ground().find_entities_filtered({ name = POINT, area = { { x - 9, -80 }, { x + 9, 79 } } }) end
  -- What a point says to whatever is connected to it.
  local function says(point)
    local list = {}
    for _, signal in pairs(point.get_signals(GREEN) or {}) do if signal.signal.type ~= "virtual" then list[signal.signal.name] = signal.count end end
    return list
  end
  -- The kind of car that it says.
  local function kind(point)
    local text = ""
    for _, signal in pairs(point.get_signals(GREEN) or {}) do if signal.signal.type == "virtual" then text = text .. signal.signal.name .. "=" .. signal.count end end
    return text
  end
  local function check(stop) hook("points", stop) end
  local function trip(name) return hook("trip", t[name].train) end
  local function set(stop, values) hook("set", stop, values) check(stop) end

  local function lines(track, from, to, load)
    local provide, stop = {}, track[to]
    local asks = put("constant-combinator", stop.position.x + 2.5 * (stop.direction == defines.direction.north and 1 or -1), stop.position.y + 2)
    join(asks, stop, GREEN)
    local section = asks.get_or_create_control_behavior().get_section(1)
    for i, part in ipairs(load) do
      provide[i] = { way = "provide", item = part[1] }
      section.set_slot(i, { value = { type = "item", name = part[1], quality = "normal" }, min = part[2] })
    end
    T.lines(track, from, provide)
    T.lines(track, to, { { way = "request", whole = true } })
  end

  -- One chest and one inserter for each item, at each wagon. The inserters only take what the point asks for.
  local function loaders(track, stop, load)
    local side = stop.direction == defines.direction.north and 1 or -1
    local east = side == 1
    put("electric-energy-interface", track.x + side * 7, stop.position.y + side * 13)
    put("substation", track.x + side * 5, stop.position.y + side * 13)
    -- The wire from the stop to the first chest is too long without a pole.
    local last = put("small-electric-pole", track.x + side * 3.5, stop.position.y + side * 5)
    join(last, stop, RED)
    for _, place in ipairs(places(stop)) do
      local point = points(stop)[place]
      for i, part in ipairs(load) do
        local y = math.floor(point.position.y) + i - 2 + 0.5
        local inserter = put("bulk-inserter", track.x + side * 1.5, y, east and defines.direction.east or defines.direction.west)
        local chest = put("steel-chest", track.x + side * 2.5, y)
        chest.insert({ name = part[1], count = 4000 })
        join(chest, last, RED)
        last = chest
        join(point, inserter, GREEN)
        inserter.get_or_create_control_behavior().circuit_set_filters = true
        inserter.inserter_stack_size_override = track.hand
      end
    end
  end

  -- One train is loaded one item at a time, so it gets exact amounts. The inserters of the other one have full
  -- hands: they bring 504 iron plates instead of 500, and these must not take a slot of the copper.
  local LOADS = {
    top = { { "iron-plate", 250 }, { "copper-plate", 80 }, { "small-electric-pole", 30 } },
    bottom = { { "copper-plate", 2000 }, { "iron-plate", 500 }, { "small-electric-pole", 50 }, { "electronic-circuit", 200 } },
  }
  local BARS = { top = { 4, 3 }, bottom = { 6, 23 } }
  local function filters(track)
    local list = {}
    for i, wagon in ipairs(track.train.cargo_wagons) do
      local inventory = wagon.get_inventory(CARGO)
      for slot = 1, #inventory do
        local filter = inventory.get_filter(slot)
        if filter then list[#list + 1] = { i, slot, filter.name or "any", filter.quality } end
      end
    end
    return list
  end

  local function build()
    game.forces.player.bulk_inserter_capacity_bonus = 11
    for index, name in pairs({ [0] = "top", [2] = "bottom" }) do
      local track = T.track(index)
      local from, to = name, name == "top" and "bottom" or "top"
      local load = LOADS[name]
      track.load, track.hand = load, name == "top" and 1 or 12
      lines(track, from, to, load)
      -- The player's own bars and filters.
      for i, bar in ipairs(BARS[name]) do track.train.cargo_wagons[i].get_inventory(CARGO).set_bar(bar) end
      if name == "bottom" then
        local inventory = track.train.cargo_wagons[2].get_inventory(CARGO)
        inventory.set_filter(2, "iron-plate")
        inventory.set_filter(3, { quality = "normal", comparator = "=" })
        inventory.set_filter(30, "coal")
      end
      track.filters = filters(track)
      check(track[from])
      loaders(track, track[from], load)
      track.from, track.to = track[from], track[to]
      t[name] = track
    end
    -- No train comes to these.
    t.still = T.track(4, true)
    T.lines(t.still, "top", { { way = "provide", item = "iron-plate" } })
    check(t.still.top)
    t.gone = T.track(6, true)
    T.lines(t.gone, "top", { { way = "provide", item = "iron-plate" } })
    check(t.gone.top)
    -- A buffer with one stop: its inserters load and unload trains at the same place. The wire points say which of them work.
    local b = T.track(14)
    b.top_chest.insert({ name = "iron-plate", count = 600 })
    hook("call", "stops", "set_kind", b.bottom, "buffer")
    T.lines(b, "top", { { way = "provide", item = "iron-plate" } })
    T.lines(b, "bottom", { { way = "request", item = "iron-plate", room = 600, smallest = 600 }, { way = "provide", item = "iron-plate" } })
    b.halfway = T.halfway(b, "station", -5)
    b.halfway.backer_name = "Buffer out"
    local goal = put("steel-chest", b.halfway.position.x + 1.5, b.halfway.position.y)
    join(goal, b.halfway, RED)
    check(b.bottom)
    put("electric-energy-interface", b.x - 8, 46)
    put("substation", b.x - 5, 46)
    b.chests, b.unloads, b.loads = {}, {}, {}
    local last = put("small-electric-pole", b.x - 3.5, b.bottom.position.y - 5)
    join(last, b.bottom, RED)
    for _, place in pairs({ 2, 3 }) do
      local point = points(b.bottom)[place]
      local y = math.floor(point.position.y) - 1 + 0.5
      local into, out = put("steel-chest", b.x - 2.5, y), put("steel-chest", b.x - 2.5, y + 2)
      put("bulk-inserter", b.x - 2.5, y + 1, defines.direction.north)
      for _, chest in pairs({ into, out }) do
        join(chest, last, RED)
        last = chest
        b.chests[#b.chests + 1] = chest
      end
      local unload, load = put("bulk-inserter", b.x - 1.5, y, defines.direction.east), put("bulk-inserter", b.x - 1.5, y + 2, defines.direction.west)
      join(point, unload, GREEN)
      join(point, load, GREEN)
      local behavior = unload.get_or_create_control_behavior()
      behavior.circuit_enable_disable = true
      behavior.circuit_condition = { first_signal = { type = "virtual", name = "signal-anything" }, comparator = "<", constant = 0 }
      load.get_or_create_control_behavior().circuit_set_filters = true
      b.unloads[#b.unloads + 1], b.loads[#b.loads + 1] = unload, load
    end
    -- A requester chest on the wire of the place where the next load goes, which is only in the first wagon.
    b.box = put("requester-chest", b.x + 3.5, points(b.bottom)[3].position.y)
    join(points(b.bottom)[3], b.box, GREEN)
    local control = b.box.get_or_create_control_behavior()
    control.read_contents, control.set_requests = false, true
    check(b.bottom)
    t.buffer = b
    -- A track with a bend: north, then to the left and to the west, where the stop is.
    local head = put("straight-rail", 201, 41, defines.direction.north).get_rail_end(defines.rail_direction.front)
    if head.location.direction ~= defines.direction.north then head.flip_direction() end
    local function go(left)
      local want = (head.location.direction + (left and 15 or 0)) % 16
      for _, rail in pairs(head.get_rail_extensions("rail")) do
        if rail.goal.direction == want and (left or rail.name == "straight-rail") then
          put(rail.name, rail.position.x or rail.position[1], rail.position.y or rail.position[2], rail.direction)
          return assert(head.move_forward(left and defines.rail_connection_direction.left or defines.rail_connection_direction.straight))
        end
      end
      error("no rail fits")
    end
    for _ = 1, 21 do go() end
    while head.location.direction ~= defines.direction.west do go(true) end
    for _ = 1, 4 do go() end
    local rail = head.rail.position
    local stop = put("train-stop", rail.x, rail.y - 2, defines.direction.west)
    stop.backer_name = "Bend"
    hook("call", "stops", "set_kind", stop, "station")
    hook("set", stop, { size = "LCCCCL", lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    check(stop)
    local cars = {}
    for i = 1, 5 do cars[i] = put(i == 1 and "locomotive" or "cargo-wagon", 201, 1 + 7 * i, defines.direction.north) end
    cars[1].insert({ name = "rocket-fuel", count = 20 })
    t.bend = { stop = stop, cars = cars }
    local schedule = cars[1].train.get_schedule()
    schedule.add_record({ station = "Bend", wait_conditions = { { type = "time", ticks = 60000 } } })
    cars[1].train.manual_mode = false
  end

  local function far(point, wagon)
    return math.sqrt((point.position.x - wagon.position.x) ^ 2 + (point.position.y - wagon.position.y) ^ 2)
  end

  local function look_at_loading(name)
    local track = t[name]
    local points_here = points(track.from)
    once(name, trip(name) and trip(name).stage == "loading", function()
      same(name .. ": one point for each place", places(track.from), { 1, 2, 3, 4 })
    end)
    if later(name, 1) then
      local total, wrong = {}, {}
      for _, planned in ipairs(trip(name).wagons) do
        local nearest, slots = nil, 0
        for _, point in pairs(points_here) do if far(point, planned.wagon) < 1.2 then nearest = point end end
        local want = {}
        for _, part in ipairs(planned.load) do
          want[part.item] = part.amount - planned.wagon.get_inventory(CARGO).get_item_count(part.item)
          total[part.item] = (total[part.item] or 0) + part.amount
          slots = slots + math.ceil(part.amount / prototypes.item[part.item].stack_size)
        end
        same(name .. ": the point under the wagon says what this wagon needs", nearest and says(nearest), want)
        same(name .. ": and what kind of car it is", nearest and kind(nearest), "signal-C=1")
        same(name .. ": and the wagon has room for just that", planned.wagon.get_inventory(CARGO).get_bar(), slots + 1)
        same(name .. ": and for nothing else", planned.wagon.get_inventory(CARGO).can_insert("stone"), false)
      end
      for _, part in ipairs(track.load) do if total[part[1]] ~= part[2] then wrong[#wrong + 1] = part[1] end end
      same(name .. ": together that is the whole load", wrong, {})
    end
    once(name .. " away", seen[name] and trip(name) and trip(name).stage == "bring", function()
      local missing = {}
      for _, part in ipairs(track.load) do
        local count = track.train.get_item_count(part[1])
        if count ~= part[2] then missing[part[1]] = count end
      end
      same(name .. ": inserters loaded exactly that", missing, {})
    end)
    if later(name .. " away", 60) then
      local more = {}
      for _, part in ipairs(track.load) do
        local count = track.train.get_item_count(part[1])
        if count ~= part[2] then more[part[1]] = count end
      end
      same(name .. ": nothing is added while it leaves", more, {})
    end
    if later(name .. " away", 2) then
      local quiet = {}
      for _, point in pairs(points_here) do quiet[#quiet + 1] = { says(point), kind(point) } end
      same(name .. ": without a train the points say nothing", quiet, { { {}, "" }, { {}, "" }, { {}, "" }, { {}, "" } })
      same(name .. ": and they keep their wires", points_here[2].get_wire_connector(GREEN, true).real_connection_count, #track.load)
      same(name .. ": the player's own bars and filters are back", { test.bars(track.train), filters(track) }, { BARS[name], track.filters })
    end
  end

  local function still_run()
    local stop, x = t.still.top, t.still.x
    check(t.still.bottom)
    same("a stop that only requests has them too", places(t.still.bottom), { 1, 2, 3, 4 })
    local spots = {}
    for i = 2, 3 do
      local point = points(stop)[i]
      spots[i - 1] = { math.floor((point.position.x - x) * 10) / 10, point.position.y, point.direction }
    end
    same("the points are in the middle of the track, and face the stop", spots, { { 0, -49, defines.direction.east }, { 0, -42, defines.direction.east } })
    set(stop, { size = "LCCCCL" })
    same("a longer train gets more points", { places(stop), count(x) }, { { 1, 2, 3, 4, 5, 6 }, 10 })
    local pole = put("small-electric-pole", x + 2.5, -46.5)
    join(points(stop)[2], pole, GREEN)
    join(points(stop)[3], pole, RED)
    set(stop, { size = "LFC" })
    same("a point with a wire stays, and the others go", { places(stop), count(x) }, { { 1, 2, 3 }, 7 })
    local function looks(place)
      local point = hook("stop", stop).points[place]
      return { point.picture.sprite, point.picture.render_layer, point.entity.direction }
    end
    local function faces(way) return { "waybill-wire-point-" .. way, "lower-object", defines.direction[way] } end
    same("each has one picture, below the wagon", { looks(1), looks(2), looks(3) }, { faces("east"), faces("east"), faces("east") })
    local west = {}
    for i, dy in pairs({ 0, 2 }) do
      west[i] = put("small-electric-pole", x - 2.5, -46.5 + dy)
      join(points(stop)[2], west[i], RED)
    end
    check(stop)
    same("it faces the side where most wires go", looks(2), faces("west"))
    for _, one in pairs(west) do one.destroy() end
    check(stop)
    same("and turns back", looks(2), faces("east"))
    set(stop, { size = "L" })
    same("a shorter train leaves only what has a wire", places(stop), { 1, 2, 3 })
    hook("call", "stops", "set_kind", stop, "depot")
    set(stop, { length = 5 })
    same("a depot has one for each place", places(stop), { 1, 2, 3, 4, 5 })
    hook("call", "stops", "set_kind", stop, nil)
    same("only those with a wire stay when the stop isn't used", { hook("unused", stop.unit_number), count(x) }, { true, 6 })
    pole.destroy()
  end

  local function gone_run()
    local stop, x = t.gone.top, t.gone.x
    join(points(stop)[2], put("small-electric-pole", x + 2.5, -46.5), GREEN)
    for _, rail in pairs(ground().find_entities_filtered({ name = "straight-rail", area = { { x - 1, -46 }, { x + 1, -36 } } })) do rail.destroy() end
    check(stop)
    same("no point where the track is gone", places(stop), { 1, 2 })
    for y = -47, -35, 2 do
      if not ground().find_entity("straight-rail", { x, y }) then put("straight-rail", x, y, defines.direction.north) end
    end
    check(stop)
    same("it comes back with the track", places(stop), { 1, 2, 3, 4 })
    local rail = stop.connected_rail
    local at = rail.position
    rail.destroy()
    check(stop)
    same("a stop without a rail keeps the point with the wire", places(stop), { 2 })
    put("straight-rail", at.x, at.y, defines.direction.north)
    check(stop)
    same("and has all again after that", { places(stop), points(stop)[2].get_wire_connector(GREEN, true).real_connection_count }, { { 1, 2, 3, 4 }, 1 })
    local book = game.create_inventory(1)
    book.insert({ name = "blueprint" })
    book[1].create_blueprint({ surface = ground(), force = "player", area = { { x - 5, -62 }, { x + 5, -30 } } })
    local copied = 0
    for _, entity in pairs(book[1].get_blueprint_entities() or {}) do if entity.name == POINT then copied = copied + 1 end end
    same("a blueprint has them too", copied, 4)
    book.destroy()
    stop.destroy()
  end

  local function holds(inserters)
    for _, inserter in pairs(inserters) do if inserter.held_stack.valid_for_read then return true end end
    return false
  end
  local function buffer_run()
    local b = t.buffer
    local now, station = hook("trip", b.train), b.train.station
    if now and now.stage == "loading" and station == b.top then
      b.top_chest.remove_item({ name = "iron-plate", count = b.train.insert({ name = "iron-plate", count = 600 }) })
    end
    if station == b.bottom and now then
      if now.stage == "unloading" and holds(b.loads) then b.wrong = "loads while it unloads" end
      if now.stage == "loading" and holds(b.unloads) then b.wrong = "unloads while it loads" end
      once("box " .. now.stage, true, function() end)
      if later("box " .. now.stage, 30) then
        local wants = 0
        for _, filter in pairs(b.box.get_requester_point().filters or {}) do wants = wants + filter.count end
        same("a requester chest orders something only while a train loads: " .. now.stage, wants > 0, now.stage == "loading")
      end
    end
    once("buffer full", now == nil and b.top_chest.get_item_count() == 0, function()
      same("a buffer: the inserters empty the train", b.train.get_item_count(), 0)
      T.lines(b, "bottom", { { way = "request", item = "iron-plate", room = 100, smallest = 100 }, { way = "provide", item = "iron-plate" } })
      hook("set", b.halfway, { lines = { { id = 1, way = "request", item = "iron-plate", room = 400, smallest = 400, hold = 0, networks = { [b.network] = true } } } })
    end)
    once("buffer out", seen["buffer full"] and now and now.to == b.halfway and now.stage == "bring", function()
      local total = b.train.get_item_count()
      for _, chest in pairs(b.chests) do total = total + chest.get_item_count() end
      same("and the same stop loads the next one", { now.from == b.bottom, b.train.get_item_count() >= 400, total <= 600 and total > 500 }, { true, true, true })
      same("only the right inserters work", b.wrong, nil)
    end)
  end

  return function(tick)
    if tick > 1 then buffer_run() end
    if tick == 1 then
      T.build_ground(true)
      return build()
    end
    look_at_loading("top")
    look_at_loading("bottom")
    if tick == 5 then still_run() gone_run() end
    if tick == 200 then
      same("a point of an unused stop goes with its wires", count(t.still.x), 4)
      same("all go with the stop", count(t.gone.x), 4)
    end
    local bend = t.bend
    once("bend", bend.cars[1].train.station == bend.stop, function()
      local list, off = points(bend.stop), {}
      for place = 2, 5 do
        if not list[place] or far(list[place], bend.cars[place]) > 1.5 then off[#off + 1] = { place, list[place] and far(list[place], bend.cars[place]) } end
      end
      same("the points follow a bend", off, {})
      same("the train does stand in the bend", bend.cars[5].orientation ~= bend.cars[1].orientation, true)
    end)
    if tick == 6500 then
      for _, name in ipairs({ "top", "bottom", "top away", "bottom away", "bend", "buffer full", "buffer out", "box loading", "box unloading" }) do same("step " .. name .. " was reached", seen[name] ~= nil, true) end
      test.finish("points")
    end
  end
end
