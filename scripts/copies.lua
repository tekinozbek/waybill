-- Copies the settings of stops: in blueprints, with copy and paste, and when a destroyed stop is built again. The
-- settings are packed as a simple table. Networks go by their names, because another team or map has other ids.
--   storage.removed = list of { player, unit, x, y, surface, data }, stops that a player removed in this tick or the one before.
--     The game's own undo gets their settings.
--   storage.dead_stops[unit number] = the settings of a stop that was just destroyed
local kinds = require("scripts.kinds")
local networks = require("scripts.networks")
local stops = require("scripts.stops")
local trains = require("scripts.trains")
local wires = require("scripts.wires")
local amounts = require("scripts.amounts")
local points = require("scripts.points")
local goods = require("scripts.goods")
local trips = require("scripts.trips")
local errands = require("scripts.errands")

local copies = {}

local TAG = "waybill"
local FIELDS = { "room", "smallest", "hold" }

function copies.init()
  storage.dead_stops = storage.dead_stops or {}
  storage.removed = storage.removed or {}
end

local function names_of(force, ids)
  local names = {}
  for _, network in ipairs(networks.all(force)) do if ids[network.id] then names[#names + 1] = network.name end end
  return names
end
local function ids_of(force, names)
  local ids = {}
  for _, name in pairs(type(names) == "table" and names or {}) do
    local network = type(name) == "string" and networks.make(force, name)
    if network then ids[network.id] = true end
  end
  return ids
end

-- The settings of a stop, or nil if it never had any. A stop that is set to "Not used" has them, too.
function copies.pack(entity)
  if entity.type ~= "train-stop" then return end
  local stop, unused = stops.find(entity)
  if not stop then return end
  local lines = {}
  for i, line in ipairs(stop.lines) do
    local new = {
      way = line.way, whole = line.whole, item = line.item, typed = {}, stock = line.stock, wanted = line.wanted,
      networks = line.networks and names_of(entity.force, line.networks),
    }
    for _, field in ipairs(FIELDS) do
      -- What isn't math or a mistake is only in the line itself.
      new.typed[field] = line.typed and line.typed[field] or line[field] and line[field] > 0 and tostring(line[field]) or nil
    end
    lines[i] = new
  end
  return {
    kind = stop.kind, unused = unused or nil, size = stop.size, length = stop.length, networks = names_of(entity.force, stop.networks), lines = lines,
    wired = points.wired(stop),
  }
end

local function colors_of(value)
  if type(value) ~= "table" then return end
  return { red = value.red == true or nil, green = value.green == true or nil }
end

-- A player can write anything in a blueprint, so nothing in it is trusted. False if it isn't a setting for a stop.
-- "alone" is true if the wire points don't come with it. A line that stays the same still knows which of its wires have
-- worked, so new settings don't hide that one was unplugged.
local function find_worked(old, line)
  for i, other in ipairs(old) do
    if other.way == line.way and other.whole == line.whole and other.item == line.item then return table.remove(old, i).wired end
  end
end
function copies.unpack(entity, data, alone)
  if entity.type ~= "train-stop" or type(data) ~= "table" then return false end
  local known = false
  for _, kind in ipairs(kinds.ALL) do known = known or kind == data.kind end
  if not known then return false end
  -- In test packages, a buffer was a station with a checkbox.
  stops.set_kind(entity, data.kind == "station" and data.buffer == true and "buffer" or data.kind)
  local stop, force = stops.get(entity), entity.force
  if type(data.size) == "string" and data.size:find("^[LCF*]+$") and #data.size <= stops.MAX_SIZE then stop.size = data.size end
  local length = tonumber(data.length)
  stop.length = length and length % 1 == 0 and length >= 1 and length <= stops.MAX_SIZE and length or #stop.size
  local before = {}
  for i, line in ipairs(stop.lines) do before[i] = line end
  stop.networks, stop.lines, stop.next_line = ids_of(force, data.networks), {}, 1
  for _, old in ipairs(type(data.lines) == "table" and data.lines or {}) do
    if type(old) == "table" then
      local line = {
        id = stop.next_line, way = old.way == "provide" and "provide" or "request", whole = old.whole == true or nil,
        room = 0, hold = 0, stock = colors_of(old.stock), wanted = colors_of(old.wanted),
        networks = old.networks and ids_of(force, old.networks) or nil,
      }
      if not line.whole and type(old.item) == "string" and goods.exists(old.item) then line.item = old.item end
      for _, field in ipairs(FIELDS) do
        local text = type(old.typed) == "table" and old.typed[field]
        if type(text) == "string" then amounts.set(line, field, text) end
      end
      local worked = type(old.worked) == "table" and old.worked
      line.wired = find_worked(before, line) or worked and { stock = colors_of(worked.stock), wanted = colors_of(worked.wanted) } or nil
      stop.lines[#stop.lines + 1], stop.next_line = line, stop.next_line + 1
    end
  end
  if not alone then points.await(stop, data.wired) end
  if data.unused == true then stops.set_kind(entity, nil) else wires.start_again(stop) end
  return true
end

local function bars_of(wagon)
  local trip = wagon.train and storage.trips[wagon.train.id]
  return trip and trip.bars
end

-- While a train loads, the slots that Waybill blocked are in the blueprint too. The wagons get the player's own instead.
local function free_wagons(blueprint, wagons)
  if not next(wagons) then return end
  local entities = blueprint.get_blueprint_entities() or {}
  for _, entity in pairs(entities) do
    local own = wagons[entity.entity_number]
    if own then
      local filters = {}
      for i, filter in pairs(own.filters) do
        filters[#filters + 1] = { index = i, name = filter.name, quality = filter.quality, comparator = filter.comparator }
      end
      local inventory = entity.inventory or {}
      inventory.bar, inventory.filters = own.bar, #filters > 0 and filters or nil
      entity.inventory = next(inventory) and inventory or nil
    end
  end
  blueprint.set_blueprint_entities(entities)
end

-- Writes the settings into a new blueprint. "mapping" says which entity each number in the blueprint is.
function copies.mark(blueprint, mapping)
  local wagons = {}
  for index, entity in pairs(mapping) do
    if entity.valid and entity.type == "cargo-wagon" then
      local own, old = trains.own_slots(entity, bars_of(entity))
      if old then wagons[index] = own end
    end
  end
  free_wagons(blueprint, wagons)
  for index, entity in pairs(mapping) do
    if entity.valid then
      local data = entity.type == "entity-ghost" and entity.tags and entity.tags[TAG] or entity.type == "train-stop" and copies.pack(entity)
        or points.is_point(entity) and points.pack(entity)
      -- Only the stop that was destroyed had these wires.
      if type(data) ~= "table" then data = nil end -- a player can write anything there
      for _, line in pairs(data and type(data.lines) == "table" and data.lines or {}) do if type(line) == "table" then line.worked = nil end end
      if data then blueprint.set_blueprint_entity_tag(index, TAG, data) end
    end
  end
end

function copies.setup_blueprint(event)
  local player = game.get_player(event.player_index)
  local blueprint = event.stack or event.record or player.blueprint_to_setup
  if not (blueprint and (blueprint.object_name == "LuaRecord" or blueprint.valid_for_read)) then blueprint = player.cursor_stack end
  if not (blueprint and blueprint.valid) or (blueprint.object_name ~= "LuaRecord" and not (blueprint.valid_for_read and blueprint.is_blueprint)) then return end
  copies.mark(blueprint, event.mapping.get())
end

-- Something was built. True if the settings of a stop changed.
function copies.built(entity, tags)
  if not entity.valid then return false end
  if points.is_point(entity) then
    local all = entity.type == "entity-ghost" and entity.tags or tags or {}
    points.add_loose(entity, type(all[TAG]) == "table" and all[TAG].turned == true)
    return false
  end
  local old = entity.type == "train-stop" and stops.replace(entity)
  if old then
    trips.replace_stop(old, entity.unit_number, entity)
    errands.replace_stop(old, entity.unit_number, entity)
  end
  return tags ~= nil and copies.unpack(entity, tags[TAG]) or old ~= nil and old ~= false
end

-- A player is about to copy the settings of one entity to another. The game tells this and the end of it in the same tick.
local pasting = {}
function copies.before_paste(source, destination)
  pasting = {}
  if destination.type == "cargo-wagon" then pasting.slots = trains.slots_now(destination) end
  if source.type ~= "locomotive" or destination.type ~= "locomotive" or source.train == destination.train then return end
  local train = destination.train
  pasting.manual = train.manual_mode
  trips.before_paste(train)
  errands.drop(train.id) -- it gets a new one in its next turn
end

-- A player copied the settings of one entity to another. The trains of a group already share theirs.
function copies.pasted(source, destination, cloned)
  if source.type == "train-stop" and destination.type == "train-stop" then
    local data = copies.pack(source)
    return data ~= nil and copies.unpack(destination, data, not cloned)
  end
  if source.type == "cargo-wagon" and destination.type == "cargo-wagon" then
    local own, busy = trains.own_slots(source, bars_of(source))
    local _, old = trains.own_slots(destination, bars_of(destination))
    if (busy or old) and source ~= destination then trains.set_slots(destination, own, old, pasting.slots) end
    return false
  end
  if source.type ~= "locomotive" or destination.type ~= "locomotive" then return false end
  -- The game copies the schedule too, but the stops from Waybill are only for the other train.
  local from, train = source.train, destination.train
  if from == train then return false end
  trips.paste(from, train)
  errands.paste(from, train)
  if not pasting.manual then trains.keep_automatic(train) end
  if source.force ~= destination.force then return false end
  local ids = {}
  for id in pairs(trains.settings(trains.sync(source.train)).networks) do ids[id] = true end
  trains.settings(trains.sync(destination.train)).networks = ids
  return true
end

-- A stop was destroyed. If a ghost takes its place, that gets the settings, and the wire points wait for it.
function copies.died(entity)
  local data = copies.pack(entity)
  if not data then return end
  local stop = stops.find(entity)
  for i, line in ipairs(stop.lines) do data.lines[i].worked = line.wired end
  storage.dead_stops[entity.unit_number] = data
  points.release(stop)
end
function copies.left(unit_number, ghost)
  local data = storage.dead_stops[unit_number]
  storage.dead_stops[unit_number] = nil
  if not (data and ghost) then return end
  local tags = ghost.tags or {}
  tags[TAG] = data
  ghost.tags = tags
end

-- A player removes a stop, or marks it for robots. The game adds that to its list for undo a little later.
function copies.removed(entity, player_index)
  local data = player_index and copies.pack(entity)
  if not data then return end
  data.wired = nil -- the points go with the stop
  local at = entity.position
  table.insert(storage.removed, { player = player_index, x = at.x, y = at.y, surface = entity.surface.index, data = data })
end

local LOOK_BACK = 5 -- of the last things that a player did
local function place(surface, position) return surface .. " " .. math.floor(position.x * 10 + 0.5) .. " " .. math.floor(position.y * 10 + 0.5) end

-- The game copies a whole thing to undo each time it is asked for it, and that may be a big area. So all stops of a
-- player are looked for together.
local function add_to_undo(player, places)
  local stack = player.undo_redo_stack
  for i = 1, math.min(stack.get_undo_item_count(), LOOK_BACK) do
    if not next(places) then return end
    for k, action in pairs(stack.get_undo_item(i)) do
      if action.type == "removed-entity" and prototypes.entity[action.target.name].type == "train-stop" then
        local at = place(action.surface_index, action.target.position)
        if places[at] then
          stack.set_undo_tag(i, k, TAG, places[at])
          places[at] = nil
        end
      end
    end
  end
end
function copies.tick()
  if #storage.removed == 0 then return end
  local players = {}
  for _, one in ipairs(storage.removed) do
    players[one.player] = players[one.player] or {}
    players[one.player][place(one.surface, one)] = one.data
  end
  storage.removed = {}
  for index, places in pairs(players) do
    local player = game.get_player(index)
    if player then add_to_undo(player, places) end
  end
end

-- A player used undo. The ghost of the stop gets the settings, or the stop itself if it is there already.
function copies.undone(actions)
  local changed = {}
  for _, action in pairs(actions) do
    local data = action.type == "removed-entity" and action.tags and action.tags[TAG]
    local surface = data and game.get_surface(action.surface_index)
    if surface then
      for _, entity in pairs(surface.find_entities_filtered({ position = action.target.position, radius = 0.5 })) do
        if entity.type == "entity-ghost" and entity.ghost_type == "train-stop" then
          local tags = entity.tags or {}
          tags[TAG] = data
          entity.tags = tags
        elseif entity.type == "train-stop" and not stops.find(entity) and copies.unpack(entity, data) then
          changed[#changed + 1] = entity
        end
      end
    end
  end
  return changed
end

return copies
