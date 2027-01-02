-- Tests Waybill in the real game. See tests/run.sh.
local HOOK, OUT = "waybill-test-hook", "waybill-test.txt"
local failures = 0
local RUN = require("run")
local T = require("trips")
local changes, speed, rules = require("changes"), require("speed"), require("rules")
local mishaps, twists, waiting, parked = require("mishaps"), require("twists"), require("waiting"), require("parked")
local swaps = require("swaps")
local exact, stalled, strays, rescue, fleet = require("exact"), require("stalled"), require("strays"), require("rescue"), require("fleet")
local choices, points, goods, alerted, copies, edges = require("choices"), require("points"), require("goods"), require("alerts"), require("copies"), require("edges")

local function write(text) helpers.write_file(OUT, text .. "\n", true) end
local function same(what, got, want)
  got, want = serpent.line(got), serpent.line(want)
  local ok = got == want
  if not ok then failures = failures + 1 end
  write((ok and "ok    " or "FAIL  ") .. what .. (ok and "" or ": got " .. got .. ", want " .. want))
end
local function finish(run) write((failures == 0 and "RESULT PASS " or "RESULT FAIL ") .. run) end
local function hook(...) return remote.call(HOOK, ...) end
-- The name of a text, without what is filled in.
local function key(text) return type(text) == "table" and text[1] or text end

local function build_stop(x)
  local surface = game.surfaces[1]
  surface.request_to_generate_chunks({ x, 0 }, 1)
  surface.force_generate_chunk_requests()
  for _, entity in pairs(surface.find_entities_filtered({ area = { { x - 4, -24 }, { x + 6, 10 } } })) do
    if entity.type ~= "character" then entity.destroy() end
  end
  local tiles = {}
  for tx = x - 4, x + 5 do for ty = -24, 9 do tiles[#tiles + 1] = { name = "landfill", position = { tx, ty } } end end
  surface.set_tiles(tiles)
  for y = -5, 5, 2 do
    surface.create_entity({ name = "straight-rail", position = { x, y }, direction = defines.direction.north, force = "player" })
  end
  return assert(surface.create_entity({ name = "train-stop", position = { x + 2, 0 }, direction = defines.direction.north, force = "player" }), "no train stop")
end

-- Wires ------------------------------------------------------------------------------------------------

local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local function join(a, b, color)
  assert(a.get_wire_connector(color or RED, true).connect_to(b.get_wire_connector(color or RED, true)), "no wire")
end
local function put(name, x, y)
  return assert(game.surfaces[1].create_entity({ name = name, position = { x, y }, force = "player", create_build_effect_smoke = false }), "no " .. name)
end
-- A chest that is wired to the stop over two poles. When a pole is gone, the game joins its neighbors if
-- the wire is long enough, so they are far apart.
local function wire_up(stop)
  local p = stop.position
  local w = { near = put("small-electric-pole", p.x + 1.5, p.y - 6.5), far = put("small-electric-pole", p.x + 1.5, p.y - 13.5), chest = put("steel-chest", p.x + 1.5, p.y - 20.5) }
  join(stop, w.near) join(w.near, w.far) join(w.far, w.chest)
  return w
end

-- The save run ------------------------------------------------------------------------------------------

local WANT_LINES = {
  { hold = 0, id = 1, item = "iron-plate", networks = { [1] = true }, room = 5000, way = "request" },
  { hold = 200, id = 2, room = 0, way = "provide", whole = true },
}

script.on_init(function()
  if RUN == "trips" or RUN == "depots" or RUN == "changes" then T.build_ground() return end
  if RUN ~= "save" then return end
  local a, b = build_stop(0), build_stop(20)
  storage.c = build_stop(40)
  storage.w = wire_up(storage.c)
  storage.w.chest.insert({ name = "iron-plate", count = 700 })
  storage.a, storage.b = a, b
  hook("call", "networks", "make", a.force, "Main")
  hook("call", "stops", "set_kind", a, "station")
  hook("call", "stops", "set_kind", b, "depot")
  hook("set", a, { size = "LCCCCL", lines = WANT_LINES, next_line = 3 })
end)

local trips_run

local function save_run(tick)
  if tick == 1 then
    local stop = hook("stop", storage.a)
    same("the kind is kept", stop.kind, "station")
    same("the lines are kept", stop.lines, WANT_LINES)
    same("the train size is kept", stop.size, "LCCCCL")
    same("the network is kept", hook("call", "networks", "find", storage.a.force, "Main").id, 1)
    same("the other stop is kept", hook("stop", storage.b).kind, "depot")
    same("size as text", hook("call", "stops", "size_text", "LCCCCL"), "1L 4C 1L")
    same("size as text, two engines", hook("call", "stops", "size_text", "LLCCCCF"), "2L 4C 1F")
    same("size as text, any wagon", hook("call", "stops", "size_text", "LL******"), "2L 6*")

    local force = storage.a.force
    same("a name is used once", hook("call", "networks", "make", force, " Main ").id, 1)
    same("an empty name makes nothing", hook("call", "networks", "make", force, "   "), nil)
    same("a new name makes a network", hook("call", "networks", "make", force, "Outposts").id, 2)
    same("other teams have their own", hook("call", "networks", "all", game.forces.enemy), {})

    -- Mistakes in the lines.
    local function mistakes(lines)
      for id, line in ipairs(lines) do
        line.id, line.room, line.hold = id, line.room or 0, 0
      end
      hook("set", storage.a, { lines = lines })
      local result = {}
      for id = 1, #lines do result[id] = key(hook("check", storage.a, id)) or "fine" end
      return result
    end
    local main, out, both = { [1] = true }, { [2] = true }, { [1] = true, [2] = true }
    same("no item", mistakes({ { way = "request" } }), { "waybill.pick-item" })
    same("no network means all", mistakes({ { way = "provide", item = "iron-plate" } }), { "fine" })
    same("no room", mistakes({ { way = "request", item = "iron-plate" } }), { "waybill.type-room" })
    same("smallest load that full stacks can't bring", mistakes({ { way = "request", item = "iron-plate", room = 150, smallest = 150 } }), { "waybill.smallest-in-stacks" })
    same("smallest load that they can", mistakes({ { way = "request", item = "iron-plate", room = 200, smallest = 150 } }), { "fine" })
    same("smallest load too big", mistakes({ { way = "request", item = "iron-plate", room = 2000, smallest = 4000 } }), { "waybill.smallest-too-big" })
    same("smallest load that fits", mistakes({ { way = "request", item = "iron-plate", room = 4000, smallest = 4000 } }), { "fine" })
    same("two requests for one item", mistakes({
      { way = "request", item = "iron-plate", networks = main, room = 10 }, { way = "request", item = "iron-plate", networks = out, room = 10 },
    }), { "fine", "waybill.same-request" })
    same("provide on two networks with two lines", mistakes({
      { way = "provide", item = "iron-plate", networks = main }, { way = "provide", item = "iron-plate", networks = out },
    }), { "fine", "fine" })
    same("provide twice on one network", mistakes({
      { way = "provide", item = "iron-plate", networks = main }, { way = "provide", item = "iron-plate", networks = both },
    }), { "fine", "waybill.same-provide" })
    same("both ways on one network", mistakes({
      { way = "request", item = "iron-plate", networks = main, room = 10 }, { way = "provide", item = "iron-plate" },
    }), { "waybill.both-ways", "waybill.both-ways" })
    same("both ways on two networks", mistakes({
      { way = "request", item = "iron-plate", networks = main, room = 10 }, { way = "provide", item = "iron-plate", networks = out },
    }), { "fine", "fine" })
    local red, green = { red = true }, { green = true }
    same("two requests by wire", mistakes({
      { way = "request", whole = true }, { way = "request", whole = true },
    }), { "fine", "waybill.only-one-request" })
    same("what is wanted isn't in stock", mistakes({
      { way = "request", whole = true }, { way = "provide", item = "iron-plate", stock = green },
    }), { "fine", "waybill.wire-wanted" })
    same("a request and a provide by wire", mistakes({
      { way = "request", whole = true }, { way = "provide", whole = true },
    }), { "fine", "fine" })
    same("two provides by wire, also on two networks", mistakes({
      { way = "provide", whole = true, networks = main }, { way = "provide", whole = true, networks = out },
    }), { "fine", "waybill.only-one-provide" })
    same("one wire for wanted and stock", mistakes({ { way = "request", whole = true, wanted = red, stock = red } }), { "waybill.wire-for-both" })
    same("no wire for the stock", mistakes({ { way = "provide", item = "iron-plate", stock = {} } }), { "waybill.pick-stock-wire" })
    same("no wire for what is wanted", mistakes({ { way = "request", whole = true, wanted = {} } }), { "waybill.pick-wanted-wire" })
    same("math that isn't math", mistakes({ { way = "request", item = "iron-plate", bad = { room = true } } }), { "waybill.bad-math" })

    -- Math in the number boxes. A stack of iron plates is 100.
    local iron = { item = "iron-plate" }
    for text, want in pairs({
      ["512 * 200"] = 102400, ["512*s"] = 51200, ["2 * S + 1"] = 201, ["10 / 4"] = 2, ["0.1 * 30"] = 3, ["-5"] = 0,
      [""] = 0, ["1e30"] = 2000000000,
    }) do same("math: " .. text, hook("typed", iron, "room", text), { want, false }) end
    for _, text in pairs({ "512 *", "banana", "1 / 0 * 0" }) do same("not math: " .. text, hook("typed", iron, "room", text), { 0, true }) end
    same("s needs an item", hook("typed", {}, "hold", "5 * s"), { 0, true })
    -- In a line by wire, s is the stack size of each item.
    local all = { whole = true, way = "request" }
    same("s in a line by wire", hook("typed", all, "smallest", "10 * s")[2], false)
    same("math that works only for stacks of 20", hook("typed", { whole = true }, "smallest", "10+(25-(s-20)^2)^0.5"), { 15, false })
    same("the other items say so", hook("each", "smallest", "10+(25-(s-20)^2)^0.5", { "rocket-fuel", "iron-plate" }), { 15, "mistake" })
    same("nonsense in a line by wire", hook("typed", { whole = true }, "smallest", "10 * x")[2], true)
    same("ten stacks of each item", hook("each", "smallest", "10 * s", { "iron-plate", "electronic-circuit", "steel-chest" }), { 1000, 2000, 500 })
    same("a plain number is the same for each", hook("each", "hold", "70", { "iron-plate", "electronic-circuit" }), { 70, 70 })
    same("an empty box is automatic", hook("each", "smallest", "", { "iron-plate" }), { "none" })
    same("no smallest load", hook("typed", iron, "smallest", " "), { "none", false })

    hook("set", storage.a, { lines = { { id = 1, way = "provide", item = "gone-with-its-mod", room = 0, hold = 0 } } })
    hook("forget")
    same("an item that is gone is forgotten", hook("stop", storage.a).lines[1].item, nil)
    storage.a.destroy()
  elseif tick == 5 then
    same("a removed stop is forgotten", hook("count"), 1)
    local c = storage.c
    hook("call", "stops", "set_kind", c, "station")
    same("a stop without lines has no trouble", hook("look", c), nil)
    hook("set", c, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    same("the wire works", hook("look", c), nil)
    same("the stock is read", hook("stock", c), 700)
    -- Both wires count. Other signals don't.
    local combinator = put("constant-combinator", c.position.x + 4, c.position.y - 3)
    combinator.get_or_create_control_behavior().get_section(1).set_slot(1, { value = { type = "virtual", name = "signal-A", quality = "normal" }, min = 55 })
    combinator.get_or_create_control_behavior().get_section(1).set_slot(2, { value = { type = "item", name = "iron-plate", quality = "normal" }, min = 20 })
    join(c, combinator, GREEN)
    storage.combinator = combinator
  elseif tick == 8 then
    local c = storage.c
    local function line(more)
      local new = { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 }
      for name, value in pairs(more) do new[name] = value end
      hook("set", c, { lines = { new } })
      return key(hook("look", c)) or hook("stock", c)
    end
    same("both wires are added up", line({}), 720)
    hook("set", c, { lines = {
      { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 }, { id = 2, way = "request", whole = true, room = 0, hold = 0 },
    } })
    hook("look", c)
    same("a wire for what is wanted isn't counted", hook("stock", c), 700)
    same("only the red wire", line({ stock = { red = true } }), 700)
    same("only the green wire", line({ stock = { green = true } }), 20)
    same("the stop shares its stock with itself", hook("connected", c, { red = true }, c, { red = true, green = true }), true)
    same("but not with the other one", hook("connected", c, { red = true }, storage.b, { red = true }), false)
    same("and the green wire is another one", hook("connected", c, { red = true }, c, { green = true }), false)
    line({})
    storage.combinator.destroy()
    same("one of two wires is unplugged", hook("look", c), { "waybill.wire-lost", { "waybill.green" }, { "waybill.stock" } })
    same("then nothing is counted, and there is an alert", { hook("stock", c) or "unknown", hook("stop", c).alerted }, { "unknown", true })
    hook("toggle", c, 1, "stock", "green")
    same("unless the player turns that wire off", { hook("look", c) or "fine", hook("stock", c), hook("stop", c).alerted or false }, { "fine", 700, false })
    line({})
    same("a wire that never worked is no problem", hook("look", c), nil)
    local behavior = c.get_or_create_control_behavior()
    behavior.read_from_train = true
    same("the train's load isn't stock", key(hook("look", c)), "waybill.reads-train")
    behavior.read_from_train = false
    storage.w.chest.clear_items_inside()
  elseif tick == 10 then
    local c, w = storage.c, storage.w
    same("an empty chest isn't a broken wire", hook("look", c), nil)
    same("then the stock is empty", hook("stock", c), 0)
    w.far.die()
    same("a pole is gone", hook("look", c), { "waybill.wire-poles", { "waybill.red" }, { "waybill.stock" } })
    same("then the stock is unknown", hook("stock", c), nil)
    w.far = put("small-electric-pole", c.position.x + 1.5, c.position.y - 13.5)
    join(w.near, w.far) join(w.far, w.chest)
    same("the pole is back", hook("look", c), nil)
    -- Another stop at the end of the wire doesn't give stock.
    w.chest.destroy()
    local other = build_stop(50)
    other.teleport({ w.far.position.x + 5, w.far.position.y })
    join(w.far, other)
    same("only another stop on the wire", key(hook("look", c)), "waybill.wire-broken")
    w.near.die()
    same("the wire is unplugged", key(hook("look", c)), "waybill.wire-lost")
    -- An earlier line that never had a wire, and an edit of that line, don't hide it.
    local lines = hook("stop", c).lines
    table.insert(lines, 1, { id = 2, way = "request", whole = true, room = 0, hold = 0 })
    hook("set", c, { lines = lines })
    same("the wire that worked is the one to tell", key(hook("look", c)), "waybill.wire-lost")
    hook("toggle", c, 2, "stock", "red")
    same("also after a change of another line", { key(hook("look", c)), hook("stop", c).alerted }, { "waybill.wire-lost", true })
    hook("call", "stops", "set_kind", c, nil)
    hook("call", "stops", "set_kind", c, "station")
    hook("set", c, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    same("a new stop has no wire yet", key(hook("look", c)), "waybill.no-wire")
    local pole = put("small-electric-pole", c.position.x + 1.5, c.position.y - 6.5)
    join(c, pole, GREEN)
    same("the green wire ends at a pole", key(hook("look", c)), "waybill.wire-poles")
    hook("set", c, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0, stock = { red = true } } } })
    same("the wire is the other color", key(hook("look", c)), "waybill.wrong-wire")
    finish("save")
  end
end

-- The trips run -----------------------------------------------------------------------------------------

local function say(entity, id)
  local status = hook("status", entity, id or 1)
  return status and status.kind .. " " .. key(status.text[1] == "" and status.text[2] or status.text) or "nothing"
end
local function schedule_of(train)
  local list = {}
  for _, record in pairs(train.get_schedule().get_records() or {}) do
    list[#list + 1] = (record.station or "rail") .. (record.temporary and "*" or "")
  end
  return table.concat(list, " > ")
end
local function bars(train)
  local list = {}
  for i, wagon in ipairs(train.cargo_wagons) do list[i] = wagon.get_inventory(defines.inventory.cargo_wagon).get_bar() end
  return list
end
local function request(item, room, more)
  local line = { way = "request", item = item, room = room, smallest = T.smallest(room) }
  for name, value in pairs(more or {}) do line[name] = value end
  return line
end
local function provide(item, more)
  local line = { way = "provide", item = item }
  for name, value in pairs(more or {}) do line[name] = value end
  return line
end

-- Steps that wait for something: each has a test that says when to go on, and what to do then.
local tracks = {}
local function start_trips()
  -- 1. A full trip, then one back from the stop where the train stands.
  local a = T.track(0)
  a.top_chest.insert({ name = "iron-plate", count = 4700 })
  a.top_chest.insert({ name = "iron-plate", count = 100 })
  local extra = game.surfaces["trips"].create_entity({ name = "steel-chest", position = { a.top_chest.position.x + 1, a.top_chest.position.y }, force = "player" })
  extra.insert({ name = "iron-plate", count = 4800 })
  extra.get_wire_connector(RED, true).connect_to(a.top_chest.get_wire_connector(RED, true))
  a.extra = extra
  T.lines(a, "top", { provide("iron-plate"), request("copper-plate", 1000) })
  T.lines(a, "bottom", { request("iron-plate", 16000), provide("copper-plate") })
  tracks.a = a
  -- 2. A nearly empty stop with little room. The player has a bar and a filter in the wagons.
  local b = T.track(1)
  b.top_chest.insert({ name = "iron-plate", count = 3000 })
  b.train.cargo_wagons[1].get_inventory(defines.inventory.cargo_wagon).set_filter(1, "coal")
  b.train.cargo_wagons[2].get_inventory(defines.inventory.cargo_wagon).set_bar(31)
  T.lines(b, "top", { provide("iron-plate", { hold = 500 }) })
  T.lines(b, "bottom", { request("iron-plate", 1050) })
  tracks.b = b
  -- 3. A stop goes away before loading, 4. and after it.
  for index, name in pairs({ [2] = "c", [3] = "d" }) do
    local t = T.track(index)
    t.top_chest.insert({ name = "iron-plate", count = 1000 })
    T.lines(t, "top", { provide("iron-plate") })
    T.lines(t, "bottom", { request("iron-plate", 1000) })
    tracks[name] = t
  end
  -- 5. Only the settings change here.
  local e = T.track(4)
  e.train.manual_mode = true
  T.lines(e, "top", {}) T.lines(e, "bottom", { request("steel-plate", 16000) })
  tracks.e = e
  storage.tracks = tracks
end

local seen = {}
local function once(name, when, run)
  if not seen[name] and when then seen[name] = true run() end
  return seen[name]
end

local reasons = {
  { "nobody on the network provides it", "waiting waybill.nobody-on-network", function() end },
  { "nobody provides it at all", "waiting waybill.nobody-provides", function(e)
    T.lines(e, "bottom", { request("steel-plate", 16000, { networks = {} }) })
  end },
  { "another network has it", "waiting waybill.provided-elsewhere", function(e)
    T.lines(e, "top", { provide("steel-plate", { networks = { [1] = true } }) })
    T.lines(e, "bottom", { request("steel-plate", 16000) })
  end },
  { "no train joined", "waiting waybill.no-train", function(e)
    T.lines(e, "top", { provide("steel-plate") })
    hook("join", e.train, { [1] = true })
  end },
  { "no train fits", "waiting waybill.no-fit", function(e)
    hook("join", e.train, { [e.network] = true })
    hook("set", e.top, { size = "LCF" })
  end },
  { "the provider has too little", "waiting waybill.provider-low", function(e)
    hook("set", e.top, { size = "LCCL" })
    e.top_chest.insert({ name = "steel-plate", count = 3900 })
  end },
  { "the train is in manual mode", "waiting waybill.train-manual", function(e)
    T.lines(e, "bottom", { request("steel-plate", 16000, { smallest = 1000 }) })
  end },
  { "the train has its own stops", "waiting waybill.train-own-stops", function(e)
    e.train.get_schedule().add_record({ station = "Bottom 4" })
    e.train.manual_mode = false
  end },
  { "the train has cargo", "waiting waybill.train-cargo", function(e)
    e.train.get_schedule().clear_records()
    e.train.insert({ name = "coal", count = 1 })
  end },
  { "the provider has a broken wire", "waiting waybill.provider-trouble", function(e)
    e.top.get_wire_connector(RED, true).disconnect_all()
  end },
  { "a smallest load that no train can carry", "waiting waybill.smallest-too-big-for-trains", function(e)
    e.top.get_wire_connector(RED, true).connect_to(e.top_chest.get_wire_connector(RED, true))
    T.lines(e, "bottom", { request("steel-plate", 16000, { smallest = 9000 }) })
  end },
  { "room for less than a full train", "fine waybill.room-full", function(e)
    e.bottom_chest.insert({ name = "steel-plate", count = 2000 })
    T.lines(e, "bottom", { request("steel-plate", 9000) })
  end },
  { "less than a full train", "waiting waybill.less-than-full", function(e) T.lines(e, "bottom", { request("steel-plate", 5000) }) end },
  { "the provider has no rail", "waiting waybill.provider-trouble", function(e)
    T.lines(e, "bottom", { request("steel-plate", 16000, { smallest = 1000 }) })
    e.top.connected_rail.destroy()
  end },
  { "a stop without a rail", "waiting waybill.no-rail", function(e) storage.say_top = true end },
  { "enough", "fine waybill.enough", function(e) T.lines(e, "bottom", { request("steel-plate", 2000) }) end },
  { "room for less than a stack", "fine waybill.under-a-stack", function(e) T.lines(e, "bottom", { request("steel-plate", 2050) }) end },
}

-- Networks, groups and trains.
local function check_groups()
  local force = game.forces.player
  for ry = -61, 61, 2 do game.surfaces["trips"].create_entity({ name = "straight-rail", position = { 181, ry }, force = "player" }) end
  local x, y, z = T.train(181, -40), T.train(181, 0), T.train(181, 40)
  local function nets(train) return hook("settings", train).networks end
  hook("join", x, { [1] = true })
  x.group = "Ore"
  same("a new group takes the networks of its first train", nets(x), { [1] = true })
  y.group = "Ore"
  same("a train that enters a group takes its networks", nets(y), { [1] = true })
  hook("join", y, { [1] = true, [2] = true })
  same("trains in a group share changes", nets(x), { [1] = true, [2] = true })
  same("how many trains it changes", hook("call", "trains", "group_size", hook("record", x)), 2)
  y.group = ""
  same("a train that leaves keeps a copy", nets(y), { [1] = true, [2] = true })
  hook("join", y, {})
  same("and doesn't change the group any more", nets(x), { [1] = true, [2] = true })
  z.group = "Coal"
  hook("record", z)
  x.group = "Coal"
  same("an old group keeps its own networks", nets(x), {})
  x.group = "" z.group = ""
  hook("join", x, { [2] = true }) hook("join", z, { [3] = true })

  same("how many use a network", hook("call", "networks", "users", force, 2), 6) -- four lines and two trains
  hook("call", "networks", "delete", force, 3)
  same("a deleted network is gone everywhere", nets(z), {})

  hook("join", x, { [1] = true })
  local id = x.id
  x.carriages[4].destroy()
  local rest = game.surfaces["trips"].find_entities_filtered({ type = "locomotive", position = { 181, -50 }, radius = 12 })[1].train
  same("a train without its last wagon is a new one", rest.id ~= id, true)
  same("it keeps its networks", nets(rest), { [1] = true })
  rest.group = "Last"
  hook("record", rest)
  same("a group has its networks", hook("groups")["Last"] ~= nil, true)
  for _, train in pairs({ rest, y, z }) do for _, car in pairs(train.carriages) do car.destroy() end end
  hook("call", "trains", "sync_all")
  same("a group without trains is forgotten", hook("groups")["Last"], nil)
end

-- One team becomes part of another.
local function check_merge()
  local function call(...) return hook("call", "networks", ...) end
  local mine, red = game.forces.player, game.create_force("red")
  local before = call("make", mine, "Shared").id
  call("make", red, "Secret")
  call("make", red, "Shared")
  local stop = game.surfaces["trips"].create_entity({ name = "train-stop", position = { -10, 0 }, force = red })
  hook("call", "stops", "set_kind", stop, "station")
  hook("set", stop, { networks = { [1] = true }, lines = { { id = 1, way = "request", room = 0, hold = 0, networks = { [2] = true } } } })
  local number = red.index
  game.merge_forces(red, mine)
  storage.merged = { stop = stop, before = before, number = number }
end
local function check_merged()
  local m, mine = storage.merged, game.forces.player
  local settings = hook("stop", m.stop)
  same("a stop keeps its network when teams merge", hook("call", "networks", "names", mine, settings.networks), "Secret")
  same("networks with the same name become one", settings.lines[1].networks, { [m.before] = true })
  local new = game.create_force("blue")
  same("a new team has no networks", { new.index == m.number, hook("call", "networks", "all", new) }, { true, {} })
  m.stop.destroy()
end

local EVERY = 150 -- ticks for the mod to see a change. A round takes at least 60, and some need two.

trips_run = function(tick)
  if tick == 1 then return start_trips() end
  tracks = storage.tracks
  for _, track in pairs(tracks) do if track.train and track.train.valid then T.work(track) end end
  local a, b, c, d, e = tracks.a, tracks.b, tracks.c, tracks.d, tracks.e
  local trip_a, trip_b = a.train.valid and hook("trip", a.train), hook("trip", b.train)

  -- 1.
  if a.extra.get_item_count("iron-plate") > 0 and a.top_chest.get_item_count("iron-plate") < 3000 then
    local moved = a.top_chest.insert({ name = "iron-plate", count = 1000 })
    if moved > 0 then a.extra.remove_item({ name = "iron-plate", count = moved }) end
  end
  once("a1", trip_a, function()
    same("a full train is sent", { trip_a.load[1].item, trip_a.load[1].amount, trip_a.stage }, { "iron-plate", 8000, "pick-up" })
    same("the schedule has only temporary stops", schedule_of(a.train), "rail* > Top 0* > rail* > Bottom 0*")
    local records = a.train.get_schedule().get_records()
    same("the train has to come from the right side", { records[1].rail_direction, records[3].rail_direction }, { a.top.connected_rail_direction, a.bottom.connected_rail_direction })
    seen.a_tick = tick
  end)
  if seen.a_tick and tick == seen.a_tick + EVERY then
    same("the request says that it is coming", say(a.bottom), "coming waybill.trip-pick-up")
    same("the provider keeps the goods for it", hook("status", a.top, 1).text[4], { "waybill.ready", "1,600" })
    a.train.manual_mode = true
  end
  if seen.a_tick and tick == seen.a_tick + 3 * EVERY then
    same("manual mode doesn't end the trip", { say(a.bottom), hook("trip", a.train).load[1].amount }, { "paused waybill.trip-manual", 8000 })
    a.train.manual_mode = false
  end
  once("a2", trip_a and trip_a.stage == "loading", function() same("it stops at the right stop", a.train.station == a.top, true) end)
  once("a3", trip_a and trip_a.stage == "bring", function()
    same("it leaves with its load", a.train.get_item_count("iron-plate"), 8000)
    same("nothing is blocked any more", bars(a.train), { 41, 41 })
    same("then only the drop-off is left", schedule_of(a.train), "rail* > Bottom 0*")
  end)
  -- The chest is too small, so the train has to wait.
  once("a_full", trip_a and trip_a.stage == "unloading" and a.bottom_chest.get_item_count("iron-plate") == 4800, function() seen.a_full_tick = tick end)
  if seen.a_full_tick and tick == seen.a_full_tick + 2000 then
    same("a train that can't unload waits", { say(a.bottom), a.train.station == a.bottom, a.train.get_item_count("iron-plate") }, { "waiting waybill.unloading-alert", true, 3200 })
    a.bottom_chest.remove_item({ name = "iron-plate", count = 4000 })
  end
  once("a4", seen.a3 and not trip_a, function()
    same("everything arrived", a.bottom_chest.get_item_count("iron-plate"), 8000 - 4000)
  end)

  -- 2.
  once("b1", trip_b, function()
    same("a small load has full stacks", trip_b.load[1].amount, 1000)
    same("slots that the load doesn't need are blocked", bars(b.train), { 12, 1 })
  end)
  once("b2", seen.b1 and not trip_b, function()
    same("the small load arrived", b.bottom_chest.get_item_count("iron-plate"), 1000)
    same("the player's own bar is back", bars(b.train), { 41, 31 })
    same("the schedule is empty again", schedule_of(b.train), "")
    same("the train is ready for another trip", b.train.manual_mode, false)
    seen.b_tick = tick
  end)
  if seen.b_tick and tick == seen.b_tick + EVERY * 2 then
    same("no second train for a full stop", { say(b.bottom), hook("trip", b.train) == nil }, { "fine waybill.under-a-stack", true })
    -- Now goods from the stop where the train stands.
    b.bottom_chest.insert({ name = "copper-plate", count = 1000 })
    T.lines(b, "bottom", { request("iron-plate", 1050), provide("copper-plate") })
    T.lines(b, "top", { provide("iron-plate", { hold = 500 }), request("copper-plate", 1000) })
  end
  once("b3", seen.b_tick and trip_b and trip_b.load[1].item == "copper-plate", function() seen.b_back = true end)
  once("b4", seen.b_back and not trip_b, function()
    same("a trip from the stop where the train stands", b.top_chest.get_item_count("copper-plate"), 1000)
  end)

  -- 3.
  local trip_c, trip_d = hook("trip", c.train), hook("trip", d.train)
  once("c1", trip_c and c.train.speed ~= 0, function() c.top.destroy() seen.c_tick = tick end)
  if seen.c_tick and tick == seen.c_tick + EVERY then
    same("a trip to a stop that is gone ends", { hook("trip", c.train) == nil, schedule_of(c.train), bars(c.train), c.train.manual_mode }, { true, "", { 41, 41 }, false })
    same("then no stop on its network provides it", say(c.bottom), "waiting waybill.provided-elsewhere")
  end
  -- 4.
  once("d1", trip_d and trip_d.stage == "bring", function() d.bottom.destroy() seen.d_tick = tick end)
  if seen.d_tick and tick == seen.d_tick + EVERY then
    same("a loaded train without its stop has no trip", { hook("trip", d.train) == nil, schedule_of(d.train), d.train.get_item_count("iron-plate") }, { true, "", 1000 })
    same("its goods are not promised any more", hook("call", "trains", "not_free", hook("record", d.train)), "away")
  end
  -- 5.
  local step = reasons[(tick - 2) / EVERY + 1]
  local before = tick > 2 and reasons[(tick - 2) / EVERY]
  if before then
    same("reason: " .. before[1], say(storage.say_top and e.top or e.bottom), before[2])
    storage.say_top = nil
  end
  if step then step[3](e) end
  if tick == EVERY * #reasons + 100 then check_groups() end
  if tick == EVERY * #reasons + 110 then check_merge() end
  if tick == EVERY * #reasons + 115 then check_merged() end

  if tick == 8990 then
    for _, name in pairs({ "a1", "a2", "a3", "a_full", "a4", "b1", "b2", "b3", "b4", "c1", "d1" }) do same("step " .. name .. " was reached", seen[name], true) end
    finish("trips")
  end
end

-- The depots run: one train, a depot and a fuel stop. Two stops are called "Halfway". ------------------

local function depots_run(tick)
  if tick == 1 then
    local f = T.track(5)
    f.top_chest.insert({ name = "iron-plate", count = 4000 })
    T.fuel(f.train, 100)
    T.lines(f, "top", { provide("iron-plate") })
    T.lines(f, "bottom", { request("iron-plate", 1000) })
    storage.f = f
    return
  end
  local f = storage.f
  T.work(f)
  local trip_f, errand = hook("trip", f.train), hook("errand", f.train)
  local function stands(stop) return f.train.station == stop end
  once("f1", trip_f and trip_f.stage == "loading", function() same("fuel isn't needed without a fuel stop", hook("record", f.train).thirsty, nil) end)
  once("f2", seen.f1 and not trip_f, function() seen.f_tick = tick end)
  if seen.f_tick and tick == seen.f_tick + 2 * EVERY then
    same("without a depot it stays, and says so", { f.train.speed, hook("record", f.train).stuck, errand == nil }, { 0, true, true })
    f.depot = T.halfway(f, "depot", 10)
    hook("set", f.depot, { networks = { [999] = true } })
  end
  if seen.f_tick and tick == seen.f_tick + 4 * EVERY then
    same("a depot of another network isn't for it", errand, nil)
    hook("set", f.depot, { networks = {} })
  end
  once("f3", errand and errand.kind == "depot" and stands(f.depot), function() seen.f_depot = tick end)
  if seen.f_depot and tick == seen.f_depot + 2 * EVERY then
    same("it waits at the depot", { stands(f.depot), f.train.manual_mode, schedule_of(f.train) }, { true, false, "Halfway*" })
    f.bottom_chest.remove_item({ name = "iron-plate", count = 1000 })
  end
  once("f4", seen.f3 and trip_f, function()
    same("it takes a trip from the depot", { errand, schedule_of(f.train) }, { nil, "rail* > Top 5* > rail* > Bottom 5*" })
    f.station = T.halfway(f, "fuel", -40)
  end)
  once("f5", seen.f4 and trip_f and trip_f.stage == "unloading", function()
    T.fuel(f.train, 20)
    f.request_again = true
  end)
  -- Another request is open when the train is done.
  if f.request_again then f.bottom_chest.remove_item({ name = "iron-plate", count = 1000 }) end
  once("f6", seen.f5 and errand and errand.kind == "fuel", function()
    f.request_again = nil
    same("fuel comes before the next trip", { trip_f, say(f.bottom) ~= "coming waybill.trip-pick-up" }, { nil, true })
  end)
  once("f7", seen.f6 and errand and errand.kind == "fuel" and stands(f.station), function() seen.f_fuel = tick end)
  once("f8", seen.f7 and not errand, function()
    local full = true
    for _, movers in pairs(f.train.locomotives) do
      for _, mover in pairs(movers) do full = full and mover.burner.inventory.get_item_count("coal") >= 145 end
    end
    same("inserters filled both locomotives", full, true)
  end)
  once("f9", seen.f8 and trip_f, function() same("then it takes the next trip", trip_f.load[1].amount, 1000) end)
  once("f10", seen.f9 and errand and errand.kind == "depot", function()
    hook("call", "stops", "set_kind", f.depot, "station")
    seen.f_gone = tick
  end)
  if seen.f_gone and tick == seen.f_gone + EVERY then
    same("a depot that is no depot any more loses its train", { errand, schedule_of(f.train), f.train.manual_mode }, { nil, "", false })
  end
  if tick == 7990 then
    for i = 1, 10 do same("step f" .. i .. " was reached", seen["f" .. i], true) end
    finish("depots")
  end
end

-- The panel run -----------------------------------------------------------------------------------------

local function frame() return game.players[1].gui.screen["waybill-stop"] end
local function right() return frame().window.body.right end
local function bar() return game.players[1].gui.relative["waybill-bar"] end

-- The part of the panel that does this. The test finds it by its tags, as the mod does.
local function find(action, line, value, within)
  for _, child in pairs((within or frame()).children) do
    local tag = child.tags
    if tag.waybill == action and tag.line == line and tag.value == value then return child end
    local deeper = find(action, line, value, child)
    if deeper then return deeper end
  end
end
local function send(event, element, button) hook("event", event, { element = element, player_index = 1, tick = game.tick, button = button or defines.mouse_button_type.left }) end
local function click(...) send("on_gui_click", assert(find(...), "no such button")) end
local function choose(index, ...)
  local box = assert(find(...), "no such list")
  box.selected_index = index
  send("on_gui_selection_state_changed", box)
end
local function write_in(text, ...)
  local box = assert(find(...), "no such box")
  box.text = text
  send("on_gui_text_changed", box)
end
local function tick_box(state, ...)
  local box = assert(find(...), "no such tick box")
  box.state = state
  send("on_gui_checked_state_changed", box)
end
local function pick(item, line)
  local box = assert(find("item", line), "no item button")
  box.elem_value = item and { type = "item", name = item } or nil
  send("on_gui_elem_changed", box)
end
local function message(line)
  local label = right().lines["line-" .. line].message
  return label.visible and key(label.caption[2]) or "fine"
end

-- Alerts that players see, in ticks without any help from the test.
local function alerts()
  local count = 0
  for _, types in pairs(game.players[1].get_alerts({})) do
    count = count + #(types[defines.alert_type.custom] or {})
  end
  return count
end
-- More rows than the overview shows at first.
local function many_rows_run()
  local player = game.players[1]
  local function networks() return player.gui.screen["waybill-overview"].list.networks end
  for i = 1, 130 do hook("call", "networks", "make", player.force, "Many " .. i) end
  hook("event", "on_lua_shortcut", { prototype_name = "waybill-overview", player_index = 1 })
  local all = #hook("call", "networks", "all", player.force)
  same("the overview shows 60 rows", { #networks().rows.children, networks().more.visible, networks().more.caption[2] }, { 60, true, "60" })
  send("on_gui_click", networks().more)
  same("a click shows more", { #networks().rows.children, networks().more.caption[2] }, { 120, tostring(all - 120) })
  send("on_gui_click", networks().more)
  same("until all are there", { #networks().rows.children, networks().more.visible }, { all, false })
  -- With a few hundred rows, writing them again has to stay fast.
  for i = 131, 300 do hook("call", "networks", "make", player.force, "Many " .. i) end
  hook("call", "overview", "refresh", player)
  while networks().more.visible do send("on_gui_click", networks().more) end
  for _ = 1, 30 do
    local profiler = helpers.create_profiler()
    hook("call", "overview", "refresh", player)
    profiler.stop()
    log({ "", "SPEED window ", profiler })
  end
end
local function alert_run(tick)
  if tick == 2 then
    local gone = build_stop(100)
    storage.gone = gone.unit_number
    hook("call", "stops", "set_kind", gone, "station")
    hook("call", "stops", "set_kind", gone, nil)
    same("an unused stop keeps its settings", hook("unused", storage.gone), true)
    gone.destroy()
    storage.d = build_stop(60)
    storage.w = wire_up(storage.d)
    storage.w.chest.insert({ name = "iron-plate", count = 1200 })
    storage.w.chest.insert({ name = "copper-plate", count = 300 })
    hook("call", "stops", "set_kind", storage.d, "station")
    hook("set", storage.d, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
    game.players[1].opened = storage.d
    send("on_gui_click", find("tab-waybill", nil, nil, bar()))
  elseif tick == 80 then
    same("until it is removed", hook("unused", storage.gone), false)
    same("the panel of a destroyed train is gone, and its list of networks", { game.players[1].gui.screen["waybill-train"], game.players[1].gui.screen["waybill-networks"] }, {})
    local box = right().lines["line-1"]
    same("the line shows its stock", box.stock.reads.caption, "1,200")
    choose(4, "way", 1)
    same("a line by wire shows all of it", right().lines["line-1"].stock.reads.caption, "[item=iron-plate] 1,200  [item=copper-plate] 300")
    same("no trouble", right().trouble.visible, false)
    hook("set", storage.d, { lines = { { id = 1, way = "provide", item = "iron-plate", room = 0, hold = 0 } } })
  elseif tick == 150 then
    local label = right().lines["line-1"].message
    same("the line says what is happening", { label.visible, label.caption[1], key(label.caption[2]) }, { true, "waybill.is-fine", "waybill.ready" })
    same("no alert", alerts(), 0)
    storage.w.near.die()
  elseif tick == 230 then
    same("the line says it", message(1), "waybill.wire-lost")
    same("one alert", alerts(), 1)
    game.players[1].opened = nil
  elseif tick == 330 then
    same("still one alert", alerts(), 1)
    local p = storage.d.position
    local pole = put("small-electric-pole", p.x + 1.5, p.y - 6.5)
    join(storage.d, pole) join(pole, storage.w.far)
    -- A stop that a player removes, by hand and with robots.
    game.players[1].set_controller({ type = defines.controllers.god })
    for i, x in ipairs({ 180, 200 }) do
      local stop = build_stop(x)
      hook("call", "stops", "set_kind", stop, "station")
      hook("set", stop, { size = "LCC", lines = { { id = 1, way = "request", item = "coal", room = 700, hold = 0 } } })
      if i == 1 then game.players[1].mine_entity(stop, true) else stop.order_deconstruction("player", game.players[1]) end
    end
  elseif tick == 335 then
    for _, stop in pairs(game.surfaces[1].find_entities_filtered({ type = "train-stop", area = { { 195, -5 }, { 210, 5 } } })) do stop.destroy() end
    local stack = game.players[1].undo_redo_stack
    stack.undo()
    stack.undo()
  elseif tick == 340 then
    for _, x in ipairs({ 180, 200 }) do
      local ghost = game.surfaces[1].find_entities_filtered({ ghost_type = "train-stop", area = { { x - 5, -5 }, { x + 10, 5 } } })[1]
      local _, stop
      if ghost then _, stop = ghost.silent_revive({ raise_revive = true }) end
      local is = stop and hook("stop", stop) or { lines = { {} } }
      same("undo brings back the settings of a stop", { is.kind, is.size, is.lines[1].item, is.lines[1].room }, { "station", "LCC", "coal", 700 })
    end
    -- Many stops in one big area, as with a deconstruction planner.
    local player, stops = game.players[1], {}
    local list = {}
    for i = 1, 20 do
      stops[i] = put("train-stop", 230 + i * 2, 30)
      hook("call", "stops", "set_kind", stops[i], "station")
      list[i] = stops[i]
    end
    for x = 230, 279 do for y = 40, 59 do list[#list + 1] = put("stone-wall", x, y) end end
    for i, entity in ipairs(list) do entity.order_deconstruction("player", player, i == 1 and 0 or 1) end
    local function tagged()
      local count = 0
      for _, action in pairs(player.undo_redo_stack.get_undo_item(1)) do if action.tags and action.tags.waybill then count = count + 1 end end
      return count
    end
    for _ = 1, 25 do
      for _, stop in pairs(stops) do hook("call", "copies", "removed", stop, 1) end
      local profiler = helpers.create_profiler()
      hook("call", "copies", "tick")
      profiler.stop()
      log({ "", "SPEED undo ", profiler })
    end
    same("all of them can come back", tagged(), 20)
    for _, entity in pairs(list) do entity.destroy() end
  elseif tick == 390 then
    same("the alert goes away with a new wire", alerts(), 0)
    many_rows_run()
    hook("call", "debug_file", "run", { player_index = 1 }) -- no errors. The game writes no file for a player in a benchmark.
    finish("panel")
  end
end

-- The panel of a train.
local function train_panel_run()
  local player = game.players[1]
  local stop = build_stop(80)
  local engine = put("locomotive", 80, 0)
  for y = -13, -7, 2 do put("straight-rail", 80, y) end
  local wagon = put("cargo-wagon", 80, -7)
  local train = wagon.train
  local function panel() return player.gui.screen["waybill-train"] end
  local function part(action, value) return assert(find(action, nil, value, panel()), "no " .. action) end
  player.opened = engine
  same("the train panel is there", panel() ~= nil, true)
  same("the stop panel isn't", frame(), nil)
  same("a new train serves every network", panel().body.nets.serves.caption[1], "waybill.serves-all")
  local id = hook("call", "networks", "find", player.force, "Main").id
  send("on_gui_click", part("network", id))
  same("one click limits the train", hook("settings", train).networks, { [id] = true })
  same("then it says why it gets no trips", key(panel().body.now.status.caption), "waybill.train-manual")
  send("on_gui_click", part("automatic"))
  same("the button switches it to automatic", train.manual_mode, false)
  same("then it is ready", { key(panel().body.now.status.caption), panel().body.now.automatic.visible }, { "waybill.train-free", false })

  local function manage() return player.gui.screen["waybill-networks"] end
  send("on_gui_click", part("manage"))
  same("the list of networks is open", player.opened == manage(), true)
  local function name(of) return manage().list.rows["network-" .. of].network end
  local function call(...) return hook("call", "networks", ...) end
  name(id).text = "North"
  send("on_gui_text_changed", name(id))
  same("typing doesn't rename it yet", call("get", player.force, id).name, "Main")
  player.opened = nil
  same("Escape forgets it", { call("get", player.force, id).name, manage() }, { "Main" })
  same("and the train is open again", { player.opened == engine, panel() ~= nil }, { true, true })
  send("on_gui_click", part("manage"))
  local other = call("find", player.force, "Outposts").id
  name(id).text = "Outposts"
  send("on_gui_click", find("manage-done", nil, nil, manage()))
  same("a name that is taken", { key(manage().list.problem.caption[2]), call("get", player.force, id).name }, { "waybill.name-twice", "Main" })
  name(other).text = "Main"
  send("on_gui_click", find("manage-done", nil, nil, manage()))
  same("two names can be swapped", { call("get", player.force, id).name, call("get", player.force, other).name, manage() }, { "Outposts", "Main" })

  -- Another player renames networks while the list is open.
  send("on_gui_click", part("manage"))
  call("change", player.force, { [other] = "Harbor" }, {})
  name(id).text = "Mine"
  send("on_gui_click", find("manage-done", nil, nil, manage()))
  same("only the names that changed here count", { call("get", player.force, id).name, call("get", player.force, other).name }, { "Mine", "Harbor" })
  send("on_gui_click", part("manage"))
  call("change", player.force, { [other] = "Port" }, {})
  name(other).text = "Bay"
  send("on_gui_click", find("manage-done", nil, nil, manage()))
  same("two new names for one network", { manage().list.problem.caption[2], call("get", player.force, other).name }, { { "waybill.name-changed", "Harbor", "Port" }, "Port" })
  send("on_gui_click", find("manage-done", nil, nil, manage()))
  same("the second Done is on purpose", { call("get", player.force, other).name, manage() }, { "Bay" })
  call("change", player.force, { [id] = "Outposts", [other] = "Main" }, {})

  -- The train changes its group, and then its wagons, while the panel is open.
  local function refresh() hook("call", "train_panel", "refresh", player) end
  send("on_gui_click", part("add-network", "train"))
  local draft = assert(find("new-network", nil, nil, panel()), "no box")
  draft.text = "Half a na"
  send("on_gui_text_changed", draft)
  train.group = "Ore"
  refresh()
  same("the panel shows the new group", panel().body.nets.group.caption, { "waybill.train-group", "1", "Ore" })
  same("and what the player was typing", find("new-network", nil, nil, panel()).text, "Half a na")
  hook("join", train, {})
  refresh()
  same("also networks that changed elsewhere", panel().body.nets.serves.caption[1], "waybill.serves-all")
  hook("join", train, { [id] = true })
  train.group = ""
  refresh()
  same("and that it left the group", panel().body.nets.group.caption, { "waybill.train-no-group" })
  send("on_gui_click", part("add-network", "train"))

  send("on_gui_click", part("manage"))
  send("on_gui_click", find("manage-delete", nil, id, manage()))
  same("nothing is deleted before Done", call("get", player.force, id) ~= nil, true)
  name(other).text = "South"
  send("on_gui_confirmed", name(other))
  same("Enter changes nothing", { call("get", player.force, id) ~= nil, call("get", player.force, other).name, manage() ~= nil }, { true, "Main", true })
  name(other).text = "Main"
  send("on_gui_click", find("manage-done", nil, nil, manage()))
  same("then the network is deleted", { call("get", player.force, id) == nil, hook("settings", train).networks }, { true, {} })
  player.opened = nil
  same("the train panel closes, and the list of networks too", { panel(), manage() }, {})

  -- A wagon says what it has, and what it should get or give.
  local function wagon_window() return player.gui.relative["waybill-wagon"] end
  local function cell(name) return wagon_window().body.load.rows[name].caption end
  player.opened = wagon
  same("an empty wagon", { wagon_window().body.load.nothing.visible, wagon_window().body.load.rows.visible }, { true, false })
  hook("call", "trips", "start", train, stop, stop, { { item = "iron-plate", amount = 1500, line = 1, from_wires = {}, to_wires = {} } })
  train.insert({ name = "iron-plate", count = 400 })
  local function refresh_wagon() hook("call", "wagon_panel", "refresh", player) end
  refresh_wagon()
  same("what is in a wagon and what is still to load", { cell("here1"), cell("load1"), cell("give1") }, { "400", "1,100", "–" })
  wagon_window().body["now-header"].title.caption = "another train"
  refresh_wagon()
  same("the title follows the train of the wagon", wagon_window().body["now-header"].title.caption, { "waybill.wagon", "1", tostring(train.id) })
  same("the same for one line of text", hook("call", "cargo", "text", wagon), "[item=iron-plate] 400 / 1,500")
  hook("call", "trips", "cancel", train.id)
  hook("call", "trips", "deliver", train, stop, { { item = "iron-plate", amount = 400, from_wires = {}, to_wires = {} } })
  refresh_wagon()
  same("what it gives away", { cell("here1"), cell("load1"), cell("give1") }, { "400", "–", "400" })
  player.opened = engine
  same("the wagon's panel closes", wagon_window(), nil)
  same("the train shows its step and its wagons", { panel().body.now.steps.caption[3][1], panel().body.load.rows["wagon-1"].caption }, { "waybill.step-unload", "[item=iron-plate] 400" })
  player.opened = nil

  -- The overview.
  local function overview() return player.gui.screen["waybill-overview"] end
  local function rows(name) return overview().list[name].rows.children end
  local function shortcut() hook("event", "on_lua_shortcut", { prototype_name = "waybill-overview", player_index = 1 }) end
  train.manual_mode = true
  shortcut()
  same("the shortcut opens the overview", { overview() ~= nil, player.opened == overview(), player.is_shortcut_toggled("waybill-overview") }, { true, true, true })
  local first = rows("problems")[1]
  same("a train that waits for the player needs a look", { first.says.caption[1], first.show.tags.train }, { "waybill.is-paused", train.id })
  same("the trips have it, too", { #rows("trips"), rows("trips")[1] and rows("trips")[1].says.caption[1], overview().list["trips-header"].title.caption[2] }, { 1, "waybill.is-paused", "1" })
  train.manual_mode = false
  hook("call", "overview", "refresh", player)
  same("then it can't find a way", { #rows("problems"), rows("problems")[1].says.caption[1] }, { 1, "waybill.is-waiting" })
  local text = rows("networks")[1].says.caption
  same("the networks say what uses them", { text[1], text[2], text[4] }, { "waybill.network-users", "Main", "1" })
  send("on_gui_click", rows("problems")[1].show)
  same("a click shows the train on the map", { overview() == nil, player.controller_type == defines.controllers.remote, player.position.x }, { true, true, engine.position.x })
  player.set_controller({ type = defines.controllers.god })
  -- A blueprint that the player makes.
  hook("call", "stops", "set_kind", stop, "station")
  local book = game.create_inventory(1)
  book[1].set_stack("blueprint")
  local map = book[1].create_blueprint({ surface = stop.surface, force = stop.force, area = { { stop.position.x - 1, stop.position.y - 1 }, { stop.position.x + 1, stop.position.y + 1 } } })
  hook("choose", book[1], map)
  local packed
  for index, entity in pairs(map) do if entity == stop then packed = book[1].get_blueprint_entity_tag(index, "waybill") end end
  same("a blueprint of the player has the settings", packed and packed.kind, hook("stop", stop).kind)
  book.destroy()

  shortcut()
  shortcut()
  same("the shortcut also closes it", { overview() == nil, player.is_shortcut_toggled("waybill-overview") }, { true, false })
  hook("call", "trips", "cancel", train.id)
  hook("call", "away", "look_at", train.id)
  train.remove_item({ name = "iron-plate", count = 400 })
  hook("call", "away", "look_at", train.id)

  -- A train that waits too long, and then goes on. Without fuel, that would come first when it is sent away.
  engine.insert({ name = "coal", count = 150 })
  local function trip_with(count)
    hook("call", "trips", "deliver", train, stop, { { item = "iron-plate", amount = count, from_wires = {}, to_wires = {} } })
    train.manual_mode = false
  end
  train.insert({ name = "iron-plate", count = 100 })
  trip_with(100)
  player.opened = engine
  same("a trip can be ended at any time", panel().body.now["send-away"].visible, true)
  player.opened = nil
  hook("stand", train)
  same("a player gets an alert", alerts(), 1)
  player.opened = engine
  same("the panel says why", panel().body.now.status.caption[1], "waybill.is-waiting")
  same("and has a button for it", panel().body.now["send-away"].visible, true)
  send("on_gui_click", part("send-away"))
  same("the button ends the trip", { hook("trip", train), hook("record", train).away ~= nil }, { nil, true })
  same("now the alert is about its cargo", { alerts(), key(panel().body.now.status.caption), panel().body.now["send-away"].visible }, { 1, "waybill.train-away", false })
  player.opened = nil
  hook("call", "away", "look_at", train.id)
  train.remove_item({ name = "iron-plate", count = 100 })
  hook("call", "away", "look_at", train.id)
  same("without cargo it goes away", alerts(), 0)
  trip_with(100)
  wagon.die()
  same("an alert for a train that was hit", alerts(), 1)
  player.remove_alert({})
  wagon = put("cargo-wagon", 80, -7)

  -- A train that is destroyed takes the panel with it.
  wagon.destroy()
  player.opened = engine
  send("on_gui_click", part("manage"))
  engine.destroy()
  stop.destroy()
end

-- A player with a wire in the hand sees nothing on top of the wagons.
local function points_marks_run()
  local player, stop = game.players[1], build_stop(140)
  for y = 7, 27, 2 do put("straight-rail", 140, y) end
  hook("call", "stops", "set_kind", stop, "station")
  hook("points", stop)
  local before = player.position
  local _, first = next(hook("stop", stop).points)
  local point = first.entity
  player.teleport({ point.position.x + 4, point.position.y })
  local pole = put("small-electric-pole", point.position.x + 3, point.position.y)
  point.get_wire_connector(GREEN, true).connect_to(pole.get_wire_connector(GREEN, true))
  player.cursor_stack.set_stack({ name = "green-wire" })
  hook("call", "points", "look_near", player)
  local _, now = next(hook("stop", stop).points)
  same("a new wire is noticed at once", now.wired, true)
  player.cursor_stack.clear()
  local wagon = player.surface.create_entity({ name = "cargo-wagon", position = point.position, direction = defines.direction.north, force = "player" })
  player.update_selected_entity(point.position)
  same("the player can click a point below a wagon", player.selected == point, true)
  player.opened = nil
  player.cursor_stack.set_stack({ name = "green-wire" })
  hook("event", "waybill-open", { player_index = 1 })
  same("with a wire in the hand, a click doesn't open the wagon", player.opened, nil)
  player.cursor_stack.clear()
  hook("event", "waybill-open", { player_index = 1 })
  same("with an empty hand, it does", player.opened == wagon, true)
  player.opened = nil
  player.opened = point
  same("a point has no window", player.opened, nil)
  pole.destroy()
  player.teleport(before)
end

local function panel_run(tick)
  if tick ~= 1 then return alert_run(tick) end
  local player, stop = game.players[1], build_stop(20)
  local function settings_of() return hook("stop", stop) end
  local function open() hook("event", "on_gui_opened", { player_index = 1, entity = stop, gui_type = defines.gui_type.entity }) end
  local function close() hook("event", "on_gui_closed", { player_index = 1, entity = stop, gui_type = defines.gui_type.entity }) end

  open()
  same("the tabs are there, not the window", { bar() ~= nil, frame() }, { true })
  send("on_gui_click", find("tab-waybill", nil, nil, bar()))
  same("the tab opens the window", { bar(), frame() ~= nil, player.opened == frame() }, { nil, true, true })
  same("a new stop isn't used", settings_of(), nil)
  same("and has no lines", right().lines, nil)
  choose(2, "kind")
  same("it is a station now", settings_of().kind, "station")

  click("add")
  same("a new line asks for an item", message(1), "waybill.pick-item")
  pick("iron-plate", 1)
  same("the item is set", settings_of().lines[1].item, "iron-plate")
  same("then it asks for the room", message(1), "waybill.type-room")
  write_in("6000", "amount", 1, "room")
  same("the room is set", settings_of().lines[1].room, 6000)
  same("then it asks for a wire", message(1), "waybill.no-wire")
  same("typing doesn't close the box", find("amount", 1, "room").text, "6000")

  write_in("60 * s", "amount", 1, "room")
  same("math works", { settings_of().lines[1].room, right().lines["line-1"].room.result.caption }, { 6000, "= 6,000" })
  pick("steel-plate", 1)
  write_in("60 * s", "amount", 1, "room")
  pick("electronic-circuit", 1)
  same("another item has another stack size", settings_of().lines[1].room, 12000)
  write_in("60 *", "amount", 1, "room")
  same("half of the math", message(1), "waybill.bad-math")
  choose(2, "way", 1)
  same("a mistake in a box that is gone doesn't count", message(1), "waybill.no-wire")
  choose(1, "way", 1)
  same("it is there again with the box", message(1), "waybill.bad-math")
  pick("iron-plate", 1)
  write_in("6000", "amount", 1, "room")

  same("both wires are on", { find("wire", 1, "stock.red").state, find("wire", 1, "stock.green").state }, { true, true })
  tick_box(false, "wire", 1, "stock.red")
  same("one wire is off", settings_of().lines[1].stock, { green = true })
  tick_box(true, "wire", 1, "stock.red")
  same("the wires are automatic again", settings_of().lines[1].stock, nil)
  hook("set", stop, { lines = { settings_of().lines[1], { id = 2, way = "provide", item = "coal", room = 0, hold = 0, stock = { green = true } } } })
  hook("look", stop)
  hook("call", "panel", "draw_all")
  same("what is wrong with all lines is said once", { key(right().trouble.caption[2]), right().trouble.visible, message(1), message(2) }, { "waybill.no-wire", true, "fine", "fine" })
  local near = put("steel-chest", stop.position.x + 1.5, stop.position.y - 3)
  join(stop, near, RED)
  hook("look", stop)
  hook("call", "panel", "draw_all")
  same("what is wrong with one line is said there", { right().trouble.visible, message(1), message(2) }, { false, "fine", "waybill.wrong-wire" })
  near.destroy()
  local only = settings_of().lines[1]
  only.wired = nil
  hook("set", stop, { lines = { only } })
  hook("look", stop)
  hook("call", "panel", "draw_all")
  same("the line asks for a wire", { message(1), right().trouble.visible }, { "waybill.no-wire", false })

  write_in("8000", "amount", 1, "smallest")
  same("a smallest load that never fits", message(1), "waybill.smallest-too-big")
  write_in("", "amount", 1, "smallest")
  same("empty is automatic", settings_of().lines[1].smallest, nil)

  -- Networks of the stop. All is on at first.
  local function on(line)
    local list = {}
    if find("all-networks", line).toggled then list[1] = "all" end
    for id = 1, 9 do
      local button = find("network", line, id)
      if button and button.toggled then list[#list + 1] = id end
    end
    return list
  end
  same("a stop is on all networks", on(), { "all" })
  click("add-network", nil, "stop")
  local box = find("new-network")
  box.text = "Main"
  send("on_gui_text_changed", box)
  same("typing doesn't make a network yet", #hook("call", "networks", "all", player.force), 0)
  -- As when another player changes this stop.
  hook("call", "panel", "draw_all")
  box = find("new-network")
  same("what is typed stays when the window is drawn again", box.text, "Main")
  box.text = string.rep("Ж", 41)
  send("on_gui_confirmed", box)
  box = find("new-network")
  local problem = frame().window.body.left.nets.networks.problem
  same("a name that is too long stays, and the window says why", { box.text == string.rep("Ж", 41), key(problem.caption[2]) }, { true, "waybill.name-long" })
  same("40 letters are fine in any language", hook("call", "networks", "length", string.rep("Ж", 40)), 40)
  box.text = "Main"
  send("on_gui_confirmed", box)
  same("Enter makes it and turns it on", { on(), settings_of().networks }, { { 1 }, { [1] = true } })
  hook("call", "networks", "make", player.force, "Outposts")
  click("network", nil, 1)
  same("without any network, it is all of them", on(), { "all" })
  click("network", nil, 1)
  click("network", nil, 2)
  same("two networks", on(), { 1, 2 })
  click("all-networks")
  same("all networks again", on(), { "all" })

  click("add")
  same("a line has no networks of its own", { settings_of().lines[2].networks, find("network", 2, 1), find("add-network", 2, 2) }, {})
  choose(2, "way", 2)
  pick("iron-plate", 2)
  same("both lines say what is wrong", { message(1), message(2) }, { "waybill.both-ways", "waybill.both-ways" })
  choose(3, "kind")
  same("a buffer may do both", { settings_of().kind, find("kind").selected_index, #settings_of().lines, message(1) ~= "waybill.both-ways", message(2) ~= "waybill.both-ways" }, { "buffer", 3, 2, true, true })
  choose(2, "kind")
  same("a station may not", { settings_of().kind, message(1) }, { "station", "waybill.both-ways" })
  choose(4, "way", 2)
  same("all stock has no item", { settings_of().lines[2].whole, settings_of().lines[2].item }, { true })
  same("the first line is fine again, only its wire is missing", { message(1), key(right().trouble.caption[2]) }, { "fine", "waybill.no-wire" })
  write_in("500", "amount", 2, "hold")
  same("what stays here is set", settings_of().lines[2].hold, 500)
  click("network", nil, 1)
  tick_box(true, "own-networks", 2)
  same("its own networks begin with those of the stop", on(2), { 1 })
  click("network", 2, 2)
  click("network", 2, 1)
  same("the line is on another network", { on(2), on() }, { { 2 }, { 1 } })
  same("a line has no buttons for new networks", { find("add-network", 2, 2), find("manage", 2) }, {})
  tick_box(false, "own-networks", 2)
  same("the line follows the stop again", settings_of().lines[2].networks, nil)

  -- One request and one provide by wire at most, and no wire can be turned on that gives a warning.
  local function options(line) return #find("way", line).items end
  local function open_boxes(line, use) return { find("wire", line, use .. ".red").enabled, find("wire", line, use .. ".green").enabled } end
  same("the other line can't provide by wire too", { options(1), options(2) }, { 3, 4 })
  choose(3, "way", 1)
  same("now it is a request by wire", { settings_of().lines[1].way, settings_of().lines[1].whole, options(2) }, { "request", true, 3 })
  same("what is wanted can't be stock", { open_boxes(1, "stock"), open_boxes(2, "stock") }, { { true, false }, { true, false } })
  same("the stock can't be what is wanted", open_boxes(1, "wanted"), { false, true })
  tick_box(true, "wire", 2, "stock.green")
  same("a click on such a box does nothing", settings_of().lines[2].stock, nil)
  tick_box(false, "wire", 1, "wanted.green")
  same("without a wanted wire, both are free", { open_boxes(1, "wanted"), open_boxes(2, "stock") }, { { true, true }, { true, true } })
  tick_box(true, "wire", 1, "wanted.red")
  same("then the stock is on the other wire", { find("wire", 2, "stock.red").state, find("wire", 2, "stock.green").state, message(2) }, { false, true, "waybill.no-wire" })
  choose(1, "way", 1)
  pick("iron-plate", 1)
  write_in("6000", "amount", 1, "room")
  same("all choices are back", { options(1), options(2) }, { 3, 4 })
  click("remove", 2)
  same("the line is gone", #settings_of().lines, 1)

  same("a new stop is built for 1L 2C", settings_of().size, "LCC")
  click("add-place")
  same("a new place is a wagon", settings_of().size, "LCCC")
  local turns = {}
  local pictures = {}
  for i = 1, 3 do
    click("place", nil, 4)
    turns[i], pictures[i] = settings_of().size, find("place", nil, 4).sprite
  end
  same("a place changes with each click", turns, { "LCCF", "LCC*", "LCCL" })
  same("each has its picture", { pictures, helpers.is_valid_sprite_path(pictures[2]) }, { { "item/fluid-wagon", "waybill-any-wagon", "item/locomotive" }, true })
  local function right_click(index) send("on_gui_click", find("place", nil, index), defines.mouse_button_type.right) end
  right_click(1)
  same("a right click removes a place", settings_of().size, "CCL")
  for _ = 1, 5 do right_click(1) end
  same("one place always stays", settings_of().size, "L")

  local function window()
    open()
    send("on_gui_click", find("tab-waybill", nil, nil, bar()))
  end
  player.opened = nil
  same("the window closes", { frame(), storage.nothing }, {})
  open()
  close()
  same("the bar goes with the game's window", bar(), nil)
  window()
  same("the panel shows the settings again", find("amount", 1, "room").text, "6000")
  choose(4, "kind")
  same("a depot shows no lines", right().lines, nil)
  local function left() return frame().window.body.left end
  same("a depot has only a length", { left().train.length.selected_index, left().train.places }, { 3, nil })
  choose(8, "length")
  same("the player can change it", { settings_of().length, left().train.length.selected_index, settings_of().size }, { 8, 8, "L" })
  choose(2, "kind")
  same("but keeps them", #settings_of().lines, 1)
  hook("set", stop, { lines = { { id = 1, way = "request", item = "iron-plate", room = 6000, hold = 0 } } })
  hook("look", stop)
  hook("call", "panel", "draw_all")
  local function plain(value) return serpent.line(value, { sortkeys = true, nocode = true }) end
  local function about() return frame().window.body.left.mode.about.caption[1] end
  tick_box(true, "own-networks", 1)
  click("network", nil, 2)
  click("network", 1, 2)
  local before = settings_of()
  same("the line and the stop are on Outposts", { before.networks[2], before.lines[1].networks[2] }, { true, true })
  choose(4, "kind")
  same("a depot says that it keeps them", right().here.kept.caption[1], "waybill.lines-kept")
  choose(1, "kind")
  same("Waybill leaves the stop alone again", { settings_of(), about() }, { nil, "waybill.about-none-kept" })
  choose(2, "kind")
  same("all settings are back", plain({ settings_of().size, settings_of().lines, settings_of().networks }), plain({ before.size, before.lines, before.networks }))
  -- A network that is deleted in the meantime is gone from them too.
  choose(1, "kind")
  hook("call", "networks", "delete", player.force, 2)
  choose(2, "kind")
  same("a deleted network doesn't come back", { settings_of().networks[2], settings_of().lines[1].networks[2] }, {})
  hook("call", "networks", "make", player.force, "Outposts")
  choose(1, "kind")
  local unit = stop.unit_number
  same("unused settings are kept", hook("unused", unit), true)
  choose(2, "kind")
  stop.destroy()
  send("on_gui_click", find("add"))
  same("the panel goes with its stop", frame(), nil)

  -- The game itself opens the window of a stop.
  local other = build_stop(40)
  player.opened = other
  send("on_gui_click", find("tab-waybill", nil, nil, bar()))
  same("to Waybill", { frame() ~= nil, bar() }, { true })
  choose(2, "kind")
  click("manage")
  player.opened = nil
  same("Escape in the networks leaves the window open", { frame() ~= nil, player.opened == frame() }, { true, true })
  click("tab-stop")
  same("and back to the game's window", { player.opened == other, frame(), bar() ~= nil }, { true, nil, true })
  same("the bar comes with the game's own window", { player.opened == other, bar() ~= nil }, { true, true })
  train_panel_run()
  points_marks_run()

  -- The stop goes while the list of networks is open. Then the next stop can open it again.
  local function networks_open() return player.gui.screen["waybill-networks"] ~= nil end
  local function window_of(entity)
    player.opened = entity
    send("on_gui_click", find("tab-waybill", nil, nil, bar()))
  end
  local short = build_stop(120)
  window_of(short)
  choose(2, "kind")
  click("manage")
  short.destroy()
  hook("call", "panel", "draw_all")
  same("the networks go with the stop", { networks_open(), frame() }, { false })
  window_of(other)
  click("manage")
  same("another stop can open them", networks_open(), true)
  player.opened = nil

  -- Somebody builds another stop with settings. The window isn't drawn again, or the list that is open there would close.
  window_of(other)
  local drawn, built = frame().window.body.left.children[1], build_stop(160)
  local function build_it(networks)
    hook("event", "on_built_entity", { entity = built, player_index = 1, tags = { waybill = { kind = "station", size = "LC", networks = networks, lines = {} } } })
  end
  build_it({})
  same("the new stop has settings", hook("stop", built).kind, "station")
  same("the window of another stop stays", drawn.valid, true)
  build_it({ "Never seen" })
  same("but it shows a new network", drawn.valid, false)

  -- The game doesn't say that the window closed when the player becomes a spectator, as after a death.
  local controller = player.controller_type
  player.set_controller({ type = defines.controllers.spectator })
  same("the game forgot the window", { player.opened, frame() ~= nil }, { nil, true })
  click("close")
  same("the X closes it anyway", frame(), nil)
  player.set_controller({ type = controller })
  window_of(other)
  same("and it opens again", frame() ~= nil, true)
end

local test = { same = same, hook = hook, say = say, schedule_of = schedule_of, bars = bars, finish = finish }
local RUNS = { save = save_run, trips = trips_run, depots = depots_run, panel = panel_run, changes = changes(test), speed = speed(test), rules = rules(test), choices = choices(test), points = points(test), goods = goods(test), alerts = alerted(test), copies = copies(test), edges = edges(test), mishaps = mishaps(test), twists = twists(test), waiting = waiting(test), parked = parked(test), exact = exact(test), stalled = stalled(test), strays = strays(test), rescue = rescue(test), fleet = fleet(test, "fleet"), stores = fleet(test, "stores"), fair = fleet(test, "fair"), waits = fleet(test, "waits"), shares = fleet(test, "shares"), swaps = swaps(test, "swaps"), upgrades = swaps(test, "upgrades") }

script.on_event(defines.events.on_tick, function(event)
  storage.start = storage.start or event.tick
  local tick = event.tick - storage.start + 1
  -- Only what is wrong is written, and only once.
  if tick % 50 == 0 and not storage.wrong_lists then
    storage.wrong_lists = hook("lists")
    if storage.wrong_lists then same("the lists of trips and networks are right, tick " .. tick, storage.wrong_lists, nil) end
  end
  RUNS[RUN](tick)
end)
