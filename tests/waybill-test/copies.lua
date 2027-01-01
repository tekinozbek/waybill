-- The copies run: blueprints in all four directions, copy and paste, and a stop that is destroyed and built again. Also
-- two planets, and two teams.
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local NORTH, EAST, SOUTH, WEST = defines.direction.north, defines.direction.east, defines.direction.south, defines.direction.west
local POINT = "waybill-wire-point"
local APART = 120 -- tiles between two copies

return function(test)
  local hook, same, say = test.hook, test.same, test.say
  local t = {}
  local function force() return game.forces.player end
  local function surface() return game.surfaces["copies"] end
  local function put(name, x, y, direction, more)
    local data = { name = name, position = { x, y }, direction = direction, force = "player" }
    for key, value in pairs(more or {}) do data[key] = value end
    return assert((more and more.surface or surface()).create_entity(data), "can't build " .. name .. " at " .. x .. ", " .. y)
  end
  local function network(name) return hook("call", "networks", "make", force(), name).id end

  -- What a point has on its wires: which color, what, and how far away.
  local function wires_of(points)
    local list = {}
    for place = 1, 3 do
      local point = points and points[place]
      if point then
        for _, color in pairs({ RED, GREEN }) do
          for _, wire in pairs(point.entity.get_wire_connector(color, true).real_connections) do
            local at, from = wire.target.owner.position, point.entity.position
            list[#list + 1] = place .. (color == RED and "red " or "green ") .. wire.target.owner.name .. " " .. math.floor(math.abs(at.x - from.x) + math.abs(at.y - from.y) + 0.5)
          end
        end
      end
    end
    return table.concat(list, ", ")
  end
  local WIRES = "2green bulk-inserter 3, 3red bulk-inserter 3"

  local function settings(entity)
    local stop = hook("stop", entity)
    if not stop then return end
    local lines = {}
    for i, line in ipairs(stop.lines) do
      lines[i] = { line.way, line.whole or false, line.item or "", line.typed and line.typed.smallest or "", line.smallest or 0, line.hold, line.networks and hook("call", "networks", "names", force(), line.networks) or "", line.stock or "" }
    end
    return { stop.kind, stop.size, hook("call", "networks", "names", force(), stop.networks), lines, stop.length }
  end
  local function stop_near(x, y) return surface().find_entities_filtered({ type = "train-stop", position = { x, y }, radius = APART / 2 - 5 })[1] end
  local function revive(x, y, only)
    for _, ghost in pairs(surface().find_entities_filtered({ type = "entity-ghost", position = { x, y }, radius = APART / 2 - 5 })) do
      if ghost.valid and (not only or ghost.ghost_type == only) then ghost.silent_revive({ raise_revive = true }) end
    end
  end

  local function build()
    local s = game.create_surface("copies", { width = 1000, height = 400, default_enable_all_autoplace_controls = false })
    s.request_to_generate_chunks({ 200, 0 }, 14)
    s.force_generate_chunk_requests()
    local tiles = {}
    for x = -60, 520 do for y = -80, 180 do tiles[#tiles + 1] = { name = "landfill", position = { x, y } } end end
    s.set_tiles(tiles)
    for _, entity in pairs(s.find_entities()) do entity.destroy() end

    for y = -3, 31, 2 do put("straight-rail", 1, y, NORTH) end
    t.stop = put("train-stop", 3, 1, NORTH)
    t.stop.backer_name = "Original"
    hook("call", "stops", "set_kind", t.stop, "station")
    local line = hook("call", "copies", "unpack", t.stop, {
      kind = "station", size = "LCC", networks = { "Ore", "Main" },
      lines = {
        { way = "provide", item = "iron-plate", typed = { hold = "2 * s" }, networks = { "Ore" }, stock = { red = true } },
        { way = "request", whole = true, typed = { smallest = "10 * s" }, networks = {}, wanted = { red = true }, stock = { green = true } },
      },
    })
    same("a stop takes settings", line, true)
    hook("set", t.stop, { length = 7 })
    hook("points", t.stop)
    t.settings = settings(t.stop)
    same("all of them", t.settings, { "station", "LCC", "Ore + Main", {
      { "provide", false, "iron-plate", "", 0, 200, "Ore", { red = true } }, { "request", true, "", "10 * s", 500, 0, { "waybill.all-networks" }, { green = true } } }, 7 })
    local points = hook("stop", t.stop).points
    local a, b = put("bulk-inserter", 3.5, points[2].entity.position.y, EAST), put("bulk-inserter", 3.5, points[3].entity.position.y, EAST)
    points[2].entity.get_wire_connector(GREEN, true).connect_to(a.get_wire_connector(GREEN, true))
    points[3].entity.get_wire_connector(RED, true).connect_to(b.get_wire_connector(RED, true))
    same("the wires of the points", wires_of(points), WIRES)

    -- The game tells the mod which entity is which only when a player makes the blueprint, so the test does that.
    t.inventory = game.create_inventory(1)
    t.inventory[1].set_stack("blueprint")
    local blueprint = t.inventory[1]
    local mapping = blueprint.create_blueprint({ surface = s, force = "player", area = { { -5, -10 }, { 10, 40 } } })
    hook("call", "copies", "mark", blueprint, mapping)
    local found = 0
    for _, entity in pairs(blueprint.get_blueprint_entities()) do if entity.name == POINT then found = found + 1 end end
    same("the points are in the blueprint", found, 3)
    for i, direction in ipairs({ NORTH, EAST, SOUTH, WEST }) do
      blueprint.build_blueprint({ surface = s, force = "player", position = { i * APART, 0 }, direction = direction, raise_built = true })
    end
  end

  return function(tick)
    if tick == 1 then return build() end
    -- Two of them get their stop before the rails, and two after them.
    if tick == 40 then
      for i = 1, 4 do revive(i * APART, 0, i < 3 and "train-stop" or "straight-rail") end
    end
    if tick == 200 then for i = 1, 4 do revive(i * APART, 0) end end
    if tick == 500 then
      for i = 1, 4 do
        local copy = assert(stop_near(i * APART, 0), "no stop " .. i)
        same("settings from a blueprint, turned " .. i - 1 .. " times", settings(copy), t.settings)
        same("wires from a blueprint, turned " .. i - 1 .. " times", wires_of(hook("stop", copy).points), WIRES)
        same("no plate is left over", surface().count_entities_filtered({ name = POINT, position = { i * APART, 0 }, radius = APART / 2 - 5 }), 3)
      end
      -- The same blueprint on top of a stop that is there already.
      local copy = stop_near(APART, 0)
      hook("set", copy, { size = "L" })
      hook("event", "on_blueprint_settings_pasted", { entity = copy, tags = { waybill = hook("call", "copies", "pack", t.stop) } })
      same("a blueprint on top changes the settings", settings(copy), t.settings)

      -- Copy and paste.
      local other = put("train-stop", 40, 100, NORTH)
      local function paste(from, to) hook("event", "on_entity_settings_pasted", { source = from, destination = to }) end
      paste(other, t.stop)
      same("nothing is pasted from a stop without Waybill", settings(t.stop), t.settings)
      paste(t.stop, other)
      same("copy and paste", settings(other), t.settings)
      hook("set", other, { size = "LF" })
      same("then each has its own", hook("stop", t.stop).size, "LCC")
      local engines = {}
      for i = 1, 2 do
        for x = 0, 6, 2 do put("straight-rail", 61 + x + i * 20, 101, EAST) end
        engines[i] = put("locomotive", 64 + i * 20, 101, EAST)
      end
      hook("join", engines[1].train, { [network("Ore")] = true })
      paste(engines[1], engines[2])
      same("trains copy their networks", hook("settings", engines[2].train).networks, { [network("Ore")] = true })
      same("and don't share them", hook("share", engines[1].train, engines[2].train), false)

      -- What a player could write in a blueprint.
      local odd = put("train-stop", 40, 120, NORTH)
      local function try(data) return hook("call", "copies", "unpack", odd, data) end
      same("nonsense is refused", { try("x"), try({}), try({ kind = "castle" }), settings(odd) }, { false, false, false })
      same("or left out", try({ kind = "station", size = "LXL", networks = { 5, "", "Good" }, lines = { 7, { way = "steal", item = "no-such-item", typed = { room = {} }, stock = "red", networks = 3 } } }), true)
      same("so the stop still works", settings(odd), { "station", "LCC", "Good", { { "request", false, "", "", 0, 0, { "waybill.all-networks" }, "" } }, 3 })
      try({ kind = "station", size = "L*C*" })
      same("any wagon is a place too", hook("stop", odd).size, "L*C*")
      odd.destroy()
      local odd_one = put("train-stop", 40, 120, NORTH)

      -- Another team has networks of its own.
      local red = game.create_force("red")
      local theirs = put("train-stop", 40, 140, NORTH, { force = red })
      hook("call", "copies", "unpack", theirs, hook("call", "copies", "pack", t.stop))
      same("another team gets networks with the same names", hook("call", "networks", "names", red, hook("stop", theirs).networks), "Ore + Main")

      -- Another planet can't provide anything here.
      local moon = game.create_surface("moon", { width = 64, height = 64, default_enable_all_autoplace_controls = false })
      moon.request_to_generate_chunks({ 0, 0 }, 1)
      moon.force_generate_chunk_requests()
      for _, entity in pairs(moon.find_entities()) do entity.destroy() end
      local tiles = {}
      for x = -20, 20 do for y = -20, 20 do tiles[#tiles + 1] = { name = "landfill", position = { x, y } } end end
      moon.set_tiles(tiles)
      put("straight-rail", 1, 1, NORTH, { surface = moon })
      local far = put("train-stop", 3, 1, NORTH, { surface = moon })
      local chest = put("steel-chest", 5, 1, nil, { surface = moon })
      chest.insert({ name = "coal", count = 2400 })
      chest.get_wire_connector(RED, true).connect_to(far.get_wire_connector(RED, true))
      hook("call", "copies", "unpack", far, { kind = "station", size = "LCC", lines = { { way = "provide", item = "coal" } } })
      hook("call", "copies", "unpack", other, { kind = "station", size = "LCC", lines = { { way = "request", item = "coal", typed = { room = "2000" } } } })
      put("straight-rail", 39, 101, NORTH)
      local here = put("steel-chest", 42, 100)
      here.get_wire_connector(RED, true).connect_to(other.get_wire_connector(RED, true))
      t.other = other

      -- Many lines, and a stop that isn't used now.
      local many, lines = put("train-stop", 40, 160, NORTH), {}
      for i = 1, 130 do lines[i] = { way = "request", item = "iron-plate", typed = { room = tostring(i) } } end
      hook("call", "copies", "unpack", many, { kind = "station", size = "LCC", lines = lines })
      hook("call", "stops", "set_kind", many)
      paste(many, odd_one)
      same("a stop that isn't used gives its settings, too", { hook("stop", odd_one), hook("unused", odd_one.unit_number) }, { nil, true })
      hook("call", "stops", "set_kind", odd_one, "station")
      same("with all its lines", { #hook("stop", odd_one).lines, hook("stop", odd_one).lines[130].room }, { 130, 130 })

      -- Two stops are destroyed that don't need their points now. One isn't used, and the other has another configuration.
      force().create_ghost_on_entity_death = true
      hook("call", "stops", "set_kind", stop_near(3 * APART, 0))
      stop_near(3 * APART, 0).die()
      hook("set", stop_near(4 * APART, 0), { size = "L" })
      stop_near(4 * APART, 0).die()

      -- A stop is destroyed, and a ghost takes its place.
      force().create_ghost_on_entity_death = true
      stop_near(2 * APART, 0).die()
    end
    if tick == 700 then
      same("a stop on another planet provides nothing here", say(t.other), "waiting waybill.nobody-provides")
      same("the points of a destroyed stop wait", surface().count_entities_filtered({ name = POINT, position = { 2 * APART, 0 }, radius = APART / 2 - 5 }), 2)
      for i = 2, 4 do revive(i * APART, 0) end
    end
    if tick == 900 then
      local copy = stop_near(2 * APART, 0)
      same("a stop that is built again has its settings", copy and settings(copy), t.settings)
      same("and its wires", copy and wires_of(hook("stop", copy).points), WIRES)
      local off, short = stop_near(3 * APART, 0), stop_near(4 * APART, 0)
      same("a stop that isn't used is built again like that", { hook("stop", off), hook("unused", off.unit_number) }, { nil, true })
      hook("call", "stops", "set_kind", off, "station")
      same("with its settings and wires", { settings(off), wires_of(hook("stop", off).points) }, { t.settings, WIRES })
      same("no wire is lost with another configuration", { hook("stop", short).size, wires_of(hook("stop", short).points) }, { "L", WIRES })
      -- A stop that a player removes takes its points with it.
      copy.destroy()
    end
    if tick == 1000 then
      same("points without a stop", surface().count_entities_filtered({ name = POINT, position = { 2 * APART, 0 }, radius = APART / 2 - 5 }), 0)
      same("no point is waiting", hook("loose"), 0)
      test.finish("copies")
    end
  end
end
