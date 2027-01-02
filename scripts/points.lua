-- Wire points: one connector for each place of a stop, in the middle of the track below the middle of the car. It says on
-- its wires what kind of car stands there, and what is in it, as numbers below zero. While a train loads, a wagon says
-- what it still needs instead, as numbers above zero. It never says both, because they would add up. It belongs to
-- the stop, so it stays with its wires when the train leaves.
--   stop.points[place] = { entity, side = its direction towards the stop, wired = true if it has wires, picture = what is
--     drawn below the wagon, sent = what it says now, as text, stop = the unit number of its stop }
--   stop.awaits = { places = list of { place }, till } places of a copied stop whose wires are still to come
--   stop.track = { key, rails } the track that the points were made for, if it was long enough
--   stop.visitor = the train that was there last
--   stop.cars = { train = its id, trip, stage, list = { [place] = { car, kind = its type, needs } } } while it stays there. The stage is
--     that of its trip, and "needs" is what it should pick up in all
--   storage.parked = { list = unit numbers of stops with a train, has = the same as a set, next = where to go on }
--   storage.own_points[unit number of a point] = the point in stop.points
--   storage.loose = list of { entity, till, side } points without a stop, from a blueprint or a destroyed stop. When a stop makes
--     its own point there, that one takes over the wires.
local goods = require("scripts.goods")
local trains = require("scripts.trains")

local points = {}

local NAME = "waybill-wire-point"
local CARGO = defines.inventory.cargo_wagon
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local WIRES = { ["red-wire"] = true, ["green-wire"] = true }
local WAGON, FIRST = 7, 3 -- tiles from one wagon to the next, and from the stop to the middle of the first
local EACH_TICK = 20 -- stops with a train. With more, each has its turn a little later.
local PATIENCE = 36000 -- ticks that a point waits for its stop, 10 minutes, and as long as something there isn't built yet
local SAME = 1.5 -- tiles between two points that are for the same place
local MOST_PLACES = 99 -- in what a player can write in a blueprint
local NEAR, LOOK = 30, 30 -- how far around a player with a wire in the hand points are looked at, in tiles, and how often

function points.init()
  storage.parked = storage.parked or { list = {}, has = {}, next = 1 }
  storage.own_points = storage.own_points or {}
  storage.loose = storage.loose or {}
end

local COLORS = { red = RED, green = GREEN }
local NAMES = { [defines.direction.north] = "north", [defines.direction.east] = "east", [defines.direction.south] = "south", [defines.direction.west] = "west" }
local AHEAD = { [defines.direction.north] = { 0, -1 }, [defines.direction.east] = { 1, 0 }, [defines.direction.south] = { 0, 1 }, [defines.direction.west] = { -1, 0 } }

local function has_wires(entity)
  for _, color in pairs(COLORS) do
    local connector = entity.get_wire_connector(color, false)
    if connector and connector.real_connection_count > 0 then return true end
  end
  return false
end

-- Looks at the wires of a point. It faces the side where most of them go. Its picture is below the wagon.
local function look_at_wires(point)
  local entity = point.entity
  local at, ahead, sum = entity.position, AHEAD[point.side] or AHEAD[entity.direction], 0
  point.wired = false
  for _, color in pairs(COLORS) do
    local connector = entity.get_wire_connector(color, false)
    for _, wire in pairs(connector and connector.real_connection_count > 0 and connector.real_connections or {}) do
      local to = wire.target.owner.position
      local side = (to.x - at.x) * ahead[1] + (to.y - at.y) * ahead[2]
      sum = sum + (side > 0 and 1 or side < 0 and -1 or 0)
      point.wired = true
    end
  end
  local direction = point.side or entity.direction
  if sum < 0 then direction = (direction + 8) % 16 end
  if entity.direction ~= direction then entity.direction = direction end
  local sprite = "waybill-wire-point-" .. NAMES[direction]
  if point.picture and point.picture.valid then
    if point.picture.sprite ~= sprite then point.picture.sprite = sprite end
  else
    point.picture = rendering.draw_sprite({ sprite = sprite, target = entity, surface = entity.surface, render_layer = "lower-object" })
  end
end

-- "list" is a list of { name, amount, virtual = true if it is a virtual signal }, and "text" the same as text.
local function say(point, list, text)
  if point.sent == text or not point.entity.valid then return end
  point.sent = text
  local filters = {}
  for i, part in ipairs(list) do
    local value = part.virtual and { type = "virtual", name = part.name } or goods.signal(part.name)
    value.quality, value.comparator = value.quality or "normal", "="
    filters[i] = { value = value, min = part.amount }
  end
  local behavior = point.entity.get_or_create_control_behavior()
  local section = behavior.get_section(1) or behavior.add_section()
  section.filters = filters
end

local function remove(stop, place)
  local point = stop.points[place]
  if point.entity.valid then
    storage.own_points[point.entity.unit_number] = nil
    point.entity.destroy()
  end
  stop.points[place] = nil
end

function points.remove_all(stop)
  for place in pairs(stop and stop.points or {}) do remove(stop, place) end
end

-- Points without a stop --------------------------------------------------------------------------------

function points.is_point(entity)
  return entity.name == NAME or (entity.name == "entity-ghost" and entity.ghost_name == NAME)
end

-- What a train needed at another stop, or before the stop was gone, says nothing here.
local function silence(entity)
  local behavior = entity.name == NAME and entity.get_control_behavior()
  for _, section in pairs(behavior and behavior.sections or {}) do section.filters = {} end
end

-- If something close by isn't built yet.
local function is_building(entity)
  return entity.surface.count_entities_filtered({ type = "entity-ghost", position = entity.position, radius = 30, limit = 1 }) > 0
end

-- The places that have a wire, for a copy of this stop.
function points.wired(stop)
  local list = {}
  for place, point in pairs(stop.points or {}) do
    if point.entity.valid and has_wires(point.entity) then list[#list + 1] = { place = place } end
  end
  return #list > 0 and list or nil
end

-- A copied stop makes a point at each of these places, even if it doesn't need one, so that no wire is lost.
function points.await(stop, list)
  local places = {}
  for _, one in ipairs(type(list) == "table" and list or {}) do
    local place = type(one) == "table" and tonumber(one.place)
    if place and place % 1 == 0 and place >= 1 and place <= MOST_PLACES then places[#places + 1] = { place = place } end
  end
  stop.awaits, stop.track = #places > 0 and { places = places, till = game.tick + PATIENCE } or nil, nil
end

-- "turned" is true if it doesn't face its stop.
function points.add_loose(entity, turned)
  silence(entity)
  storage.loose[#storage.loose + 1] = { entity = entity, till = game.tick + PATIENCE, side = (entity.direction + (turned and 8 or 0)) % 16 }
end

-- What a copy of a point has to know, or nil.
function points.pack(entity)
  local point = storage.own_points[entity.unit_number]
  return point and point.side and point.side ~= entity.direction and { turned = true } or nil
end

-- If both belong to stops on the same side of the track. A platform can have a stop at each end.
local function same_side(loose, point)
  if not (loose.side and point.side) then return true end
  local between = math.abs(loose.side - point.side) % 16
  return math.min(between, 16 - between) < 4
end

-- The stop was destroyed. Points with wires wait for a new one.
function points.release(stop)
  for place, point in pairs(stop.points or {}) do
    if point.entity.valid and has_wires(point.entity) then
      storage.own_points[point.entity.unit_number] = nil
      points.add_loose(point.entity, point.side ~= nil and point.side ~= point.entity.direction)
      stop.points[place] = nil
    end
  end
end

-- Gives the wires of one point to another. It works with what isn't built yet, too.
local function move_wires(from, to)
  for _, color in pairs({ RED, GREEN }) do
    local old, new = from.get_wire_connector(color, false), to.get_wire_connector(color, true)
    for _, wire in pairs(old and old.real_connections or {}) do
      if wire.target.owner ~= to then new.connect_to(wire.target, false, wire.origin) end
    end
  end
end

local function look_at_loose()
  local list = storage.loose
  for i = #list, 1, -1 do
    local loose = list[i]
    local entity, done = loose.entity, false
    if entity.valid and entity.name == "entity-ghost" then
      -- Nobody has to build it.
      local _, new = entity.silent_revive()
      if new then
        new.destructible, new.operable, new.minable_flag = false, false, false
        silence(new)
        loose.entity, entity = new, new
      end
    end
    if not entity.valid then
      done = true
    elseif entity.name == NAME then
      local nearest, least
      for _, other in pairs(entity.surface.find_entities_filtered({ name = NAME, position = entity.position, radius = SAME, force = entity.force })) do
        local point = storage.own_points[other.unit_number]
        local away = (other.position.x - entity.position.x) ^ 2 + (other.position.y - entity.position.y) ^ 2
        if point and same_side(loose, point) and (not least or away < least) then nearest, least = other, away end
      end
      if nearest then
        move_wires(entity, nearest)
        done = true
      end
    end
    if not done and game.tick > loose.till then
      done = not is_building(entity)
      loose.till = game.tick + PATIENCE
    end
    if done then
      if entity.valid then entity.destroy() end
      table.remove(list, i)
    end
  end
end

-- Follows the track from the stop, against the way the trains come. Gives where the middle of each place is, as
-- far as there is a track, with the direction to the side of the stop, and the rails.
local function follow_track(entity, count)
  local rail, spots, rails = entity.connected_rail, {}, {}
  if not rail then return spots, rails end
  local way = defines.rail_direction
  local head = rail.get_rail_end(entity.connected_rail_direction == way.front and way.back or way.front)
  local front = head.make_copy()
  front.flip_direction()
  local from, to = front.location.position, head.location.position
  local length = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
  -- The stop is next to its rail. This is how far it is from the front of the rail.
  local position = entity.position
  local walked = -((position.x - from.x) * (to.x - from.x) + (position.y - from.y) * (to.y - from.y)) / length
  local place = 1
  while true do
    rails[#rails + 1] = head.rail
    while place <= count do
      local rest = FIRST + (place - 1) * WAGON - walked
      if rest > length then break end
      -- Trains come the other way, and the stop is on their right.
      local x, y = (to.y - from.y) / length, -(to.x - from.x) / length
      spots[place] = {
        x = from.x + (to.x - from.x) * rest / length, y = from.y + (to.y - from.y) * rest / length,
        direction = math.abs(x) > math.abs(y) and (x > 0 and defines.direction.east or defines.direction.west)
          or (y > 0 and defines.direction.south or defines.direction.north),
      }
      place = place + 1
    end
    walked = walked + length
    if place > count or not head.move_natural() then return spots, rails end
    from, to = to, head.location.position
    length = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
  end
end

local function same_track(stop, key)
  local track = stop.track
  if not track or track.key ~= key then return false end
  for _, rail in pairs(track.rails) do if not rail.valid then return false end end
  return true
end

-- The game doesn't say that a train in manual mode stands there.
local function find_visitor(stop)
  local train = stop.entity.get_stopped_train() or stop.visitor
  if train and train.valid then points.arrive(stop.entity, train) end
end

-- Adds, moves and removes the points of a stop. A point with a wire stays where it is when it isn't needed any
-- more, so that a wrong click doesn't cost the player any wires. It goes when its wires are gone.
function points.check(stop, unused)
  local entity = stop.entity
  if not entity.valid then return end
  local wanted = not unused
  stop.points = stop.points or {}
  if not wanted and not next(stop.points) and not stop.awaits then return end

  local needed, longest = {}, wanted and trains.stop_length(stop) or 0
  for place = 1, longest do needed[place] = true end
  local awaits = stop.awaits
  if awaits then
    local over = game.tick > awaits.till and not is_building(entity)
    if game.tick > awaits.till then awaits.till = game.tick + PATIENCE end
    for i = #awaits.places, 1, -1 do
      local one = awaits.places[i]
      local point = stop.points[one.place]
      if over or (point and point.entity.valid and has_wires(point.entity)) then
        table.remove(awaits.places, i)
        stop.track = nil
      else
        needed[one.place] = true
        longest = math.max(longest, one.place)
      end
    end
    if #awaits.places == 0 then stop.awaits = nil end
  end
  for place, point in pairs(stop.points) do
    if not point.entity.valid then
      stop.points[place] = nil
      stop.track = nil
    elseif not needed[place] and not has_wires(point.entity) then
      remove(stop, place)
    else
      point.stop = entity.unit_number
      look_at_wires(point)
      if point.sent and not storage.parked.has[entity.unit_number] then say(point, {}, nil) end
    end
  end

  if next(stop.points) then
    find_visitor(stop)
  end

  local rail = entity.connected_rail
  local key = longest > 0 and rail and rail.unit_number .. " " .. entity.connected_rail_direction .. " " .. longest or ""
  if same_track(stop, key) then return end
  local spots, rails = follow_track(entity, longest)
  for place in pairs(needed) do
    local point, spot = stop.points[place], spots[place]
    if point and not spot then
      if not has_wires(point.entity) then remove(stop, place) end
    elseif spot then
      if point then
        local at = point.entity.position
        point.side = spot.direction
        if math.abs(at.x - spot.x) + math.abs(at.y - spot.y) > 0.1 and not point.entity.teleport(spot) then
          remove(stop, place)
          point = nil
        end
      end
      if not point then
        local new = entity.surface.create_entity({ name = NAME, position = spot, direction = spot.direction, force = entity.force })
        if new then
          new.destructible, new.operable, new.minable_flag = false, false, false
          point = { entity = new, side = spot.direction, stop = entity.unit_number }
          stop.points[place], storage.own_points[new.unit_number] = point, point
        end
      end
      if point then look_at_wires(point) end
    end
  end
  -- A track that is too short may get longer.
  stop.track = (longest == 0 or #spots == longest) and { key = key, rails = rails } or nil
end

-- What a point says -------------------------------------------------------------------------------------

-- Without a wire, nobody can read a point. points.check looks for new wires in each round.
local function says_anything(stop)
  for _, point in pairs(stop.points or {}) do if point.wired or point.sent then return true end end
  return false
end

-- Call this when a train stands at a stop.
function points.arrive(entity, train)
  local unit, parked = entity.unit_number, storage.parked
  local stop = storage.stops[unit] or storage.unused[unit]
  if not stop then return end
  stop.visitor = train
  if parked.has[unit] or not says_anything(stop) then return end
  parked.has[unit] = true
  parked.list[#parked.list + 1] = unit
end

-- Which car stands on each place. The front of the train may be at the stop, or its back.
local function cars_at(train, entity)
  local cars, carriages, at = {}, train.carriages, entity.position
  local function distance(stock) return (stock.position.x - at.x) ^ 2 + (stock.position.y - at.y) ^ 2 end
  local backwards = distance(train.back_stock) < distance(train.front_stock)
  for i, carriage in ipairs(carriages) do cars[backwards and #carriages + 1 - i or i] = carriage end
  return cars
end

-- Above zero, the car wants an item, and below zero it has it, at every kind of stop. Filters and requests ignore numbers
-- below zero, so what loads a train doesn't work while one unloads at the same place.
-- The kind of car is a virtual signal, so an inserter or a requester chest never takes it for an item.
local KINDS = { locomotive = "signal-L", ["cargo-wagon"] = "signal-C", ["fluid-wagon"] = "signal-F" }
local function about(car, type_, needs, contents)
  local list, text = {}, {}
  local function add(name, amount, virtual)
    list[#list + 1] = { name = name, amount = amount, virtual = virtual }
    text[#text + 1] = name .. "=" .. amount
  end
  local kind = KINDS[type_]
  if kind then add(kind, 1, true) end
  if needs then
    local has = {}
    for _, part in ipairs(goods.in_wagon(car)) do has[part.item] = (has[part.item] or 0) + part.amount end
    for _, part in ipairs(needs) do
      local amount = part.amount - (has[part.item] or 0)
      if amount > 0 then add(part.item, amount) end
    end
  elseif contents then
    for _, part in ipairs(goods.in_car(car)) do add(part.item, -part.amount) end
  end
  return list, table.concat(text, " ")
end

-- Gives false when no train is there any more.
local function update(unit)
  -- At a stop that is set to "Not used", the trips that had begun before still go on.
  local unused = not storage.stops[unit]
  local stop = storage.stops[unit] or storage.unused[unit]
  if not stop or not stop.entity.valid then return false end
  local entity, train = stop.entity, stop.visitor
  local here = train and train.valid and (train.station == entity or trains.is_at(train, entity))
  if not here then
    train = entity.get_stopped_train()
    stop.visitor, here = train, train ~= nil
  end
  if not here or not says_anything(stop) then
    for _, point in pairs(stop.points or {}) do if point.sent then say(point, {}, nil) end end
    stop.cars = nil
    return false
  end
  local id = train.id
  local trip, cars = storage.trips[id], stop.cars
  local loads = trip and trip.stage == "loading" and trip.from == entity
  local unloads = trip and trip.stage == "unloading" and trip.to == entity
  -- At a station, the contents could make the player's inserters load more of the same, so they are only for unloading.
  -- Fuel isn't cargo, so it only counts where trains can be refueled.
  local fuels = not unused and (stop.kind == "depot" or stop.kind == "fuel")
  unloads = unloads or not unused and stop.kind == "cleanup"
  local leaves = (trip or unused) and not loads and not unloads
  if not (cars and cars.train == id and cars.trip == trip and cars.stage == (trip and trip.stage)) then
    cars = { train = id, trip = trip, stage = trip and trip.stage, list = {} }
    stop.cars = cars
    local needs = {}
    for _, planned in ipairs(loads and trip.wagons or {}) do
      if planned.wagon.valid then needs[planned.wagon.unit_number] = planned.load end
    end
    for place, car in pairs(cars_at(train, entity)) do cars.list[place] = { car = car, kind = car.type, needs = needs[car.unit_number] } end
  end
  for place, point in pairs(stop.points or {}) do
    if point.wired and not leaves then
      local one = cars.list[place]
      if one then say(point, about(one.car, one.kind, one.needs, fuels or unloads and one.kind ~= "locomotive")) else say(point, {}, nil) end
    elseif point.sent then
      say(point, {}, nil)
    end
  end
  return true
end

-- A point below a train would catch the click. Without anything in the hand, the player wants to open the train.
local CARS = { "locomotive", "cargo-wagon" } -- the game has no window for fluid wagons
function points.open(player)
  local point = player.selected
  if not (point and point.name == NAME and player.is_cursor_empty()) then return end
  local car = point.surface.find_entities_filtered({ type = CARS, position = point.position, limit = 1 })[1]
  if car and (player.can_reach_entity(car) or player.controller_type == defines.controllers.remote) then player.opened = car end
end

-- A player who connects a wire sees at once what it does.
function points.look_near(player)
  local stack = player.cursor_stack
  if not (stack and stack.valid_for_read and WIRES[stack.name]) then return end
  for _, entity in pairs(player.surface.find_entities_filtered({ name = NAME, position = player.position, radius = NEAR, force = player.force })) do
    local point = storage.own_points[entity.unit_number]
    if point then
      look_at_wires(point)
      local stop = point.wired and (storage.stops[point.stop or 0] or storage.unused[point.stop or 0])
      if stop and stop.entity.valid then find_visitor(stop) end
    end
  end
end

function points.update(tick)
  local parked = storage.parked
  local list = parked.list
  for _ = 1, math.min(EACH_TICK, #list) do
    if parked.next > #list then parked.next = 1 end
    local unit = list[parked.next]
    if not unit then break end
    if update(unit) then
      parked.next = parked.next + 1
    else
      parked.has[unit] = nil
      list[parked.next] = list[#list]
      list[#list] = nil
    end
  end
  if tick % LOOK == 0 then
    look_at_loose()
    for _, player in pairs(game.connected_players) do points.look_near(player) end
  end
end

return points
