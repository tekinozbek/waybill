-- Trains and the networks they joined. The trains of a train group share their networks.
--   storage.trains[train id] = { id, train = LuaTrain, group = its group or nil, networks }
--   storage.groups[team][group] = { networks }
-- "networks" is a set of ids, see networks.lua. A new train is on all networks. A train in a group uses those of the group.
-- Asking the game takes time, so two things are kept in the record until something changes:
--   facts   what the train is made of and what its wagons can take, see trains.facts
--   free    "free", or why it can't take a trip, see trains.not_free
--   home    its team and its surface, see trains.home
-- A record also has no_way, see trains.no_way_since, and away, see away.lua.
local goods = require("scripts.goods")

local trains = {}

local CARGO = defines.inventory.cargo_wagon
local LETTERS = { locomotive = "L", ["cargo-wagon"] = "C", ["fluid-wagon"] = "F" }

local function copy(settings)
  local ids = {}
  for id in pairs(settings.networks) do ids[id] = true end
  return { networks = ids }
end

local function force_of(train) return train.front_stock.force end

function trains.settings(record)
  if not record.group then return record end
  local groups = storage.groups[record.train.front_stock.force_index]
  return groups and groups[record.group] or record
end

-- Where a train counts: { force, surface }, as their indexes. It's read again in each round.
function trains.home(record)
  local home = record.home
  if not home then
    local front = record.train.front_stock
    home = { force = front.force_index, surface = front.surface_index }
    record.home = home
  end
  return home
end

-- Call this when trains may belong to another team now.
function trains.forget_homes()
  for _, record in pairs(storage.trains) do record.home = nil end
end

-- Drops the settings of a group that has no trains.
local function tidy(force, group)
  for _, record in pairs(storage.trains) do
    if record.group == group and record.train.valid and force_of(record.train) == force then return end
  end
  storage.groups[force.index][group] = nil
end

-- Gives the record of a train, and looks if it changed its group. A train that enters a group takes the
-- networks of the group. A new or renamed group takes those of its first train. A train that leaves
-- keeps a copy.
function trains.sync(train)
  local record = storage.trains[train.id]
  if not record then
    record = { id = train.id, train = train, networks = {} }
    storage.trains[train.id] = record
  end
  local group = train.group
  if group == "" then group = nil end
  if group == record.group then return record end
  local force, mine = force_of(train), copy(trains.settings(record))
  local groups = storage.groups[force.index] or {}
  storage.groups[force.index] = groups
  local old = record.group
  record.group, record.networks = group, mine.networks
  if group and not groups[group] then groups[group] = copy(mine) end
  if old then tidy(force, old) end
  return record
end

function trains.sync_all()
  local used = {}
  for id, record in pairs(storage.trains) do
    if record.train.valid then
      trains.sync(record.train)
      record.id = id
      if record.group then
        local team = force_of(record.train).index
        used[team] = used[team] or {}
        used[team][record.group] = true
      end
    else
      storage.trains[id] = nil
    end
  end
  -- The last train of a group may have been removed.
  for team, groups in pairs(storage.groups) do
    for group in pairs(groups) do
      if not (used[team] and used[team][group]) then groups[group] = nil end
    end
  end
end

function trains.init()
  storage.keep_automatic = storage.keep_automatic or {}
  storage.going_in = storage.going_in or {}
  storage.trains, storage.groups = storage.trains or {}, storage.groups or {}
  for _, train in pairs(game.train_manager.get_trains({})) do trains.sync(train) end
end

-- Adding or removing a wagon makes a new train. It keeps the networks of the old one.
function trains.created(train, old_ids)
  for _, id in pairs(old_ids) do
    local old = storage.trains[id]
    if old and not storage.trains[train.id] then
      storage.trains[train.id] = { id = train.id, train = train, group = old.group, networks = copy(old).networks }
    end
    if old and old.away then
      storage.trains[train.id].away = { avoid = old.away.avoid, till = old.away.till, buffer = old.away.buffer, alerted = old.away.alerted }
    end
  end
  trains.sync(train)
end

-- How many trains share these settings.
function trains.group_size(record)
  if not record.group then return 1 end
  return #game.train_manager.get_trains({ group = record.group, force = force_of(record.train) })
end

-- The train as letters from its front, like the size of a stop.
function trains.size(train)
  local letters = {}
  for i, carriage in ipairs(train.carriages) do letters[i] = LETTERS[carriage.type] or "?" end
  return table.concat(letters)
end

-- What may go in a slot is a text: "iron-plate|=normal" for a filter with a name and a quality, "iron-plate|" for a
-- name only and "|≥rare" for a quality only.
local COMPARE = {
  ["="] = function(a, b) return a == b end, ["≠"] = function(a, b) return a ~= b end,
  ["<"] = function(a, b) return a < b end, ["≤"] = function(a, b) return a <= b end,
  [">"] = function(a, b) return a > b end, ["≥"] = function(a, b) return a >= b end,
}
local kinds = {} -- what a text means, which never changes
local function kind_of(filter)
  if type(filter) == "string" then filter = { name = filter, quality = "normal" } end
  local quality = filter.quality
  if quality and type(quality) ~= "string" then quality = quality.name end
  local name, compare = filter.name, quality and (filter.comparator or "=")
  local kind = (name or "") .. "|" .. (quality and compare .. quality or "")
  kinds[kind] = kinds[kind] or {
    name = name, quality = quality, compare = compare,
    exact = name ~= nil and compare == "=",
  }
  return kind
end

local function meaning(kind)
  if not kinds[kind] then
    local name, compare, quality = kind:match("^(.-)|([=≠<≤>≥]*)(.*)$")
    kind_of({ name = name ~= "" and name or nil, quality = quality ~= "" and quality or nil, comparator = compare ~= "" and compare or nil })
  end
  return kinds[kind]
end

local function lets_in(kind, item)
  local is, about = meaning(kind), goods.parts(item)
  if about.type ~= "item" or (is.name and is.name ~= about.name) then return false end
  return not is.quality or COMPARE[is.compare](prototypes.quality[about.quality].level, prototypes.quality[is.quality].level)
end

-- The filters that let in the least are used up first: one item, then one item in some qualities, then any item. Of two
-- alike, that is the one with fewer qualities.
local function rank_of(kind)
  local is = meaning(kind)
  if not is.rank then
    local count = 0
    for _, quality in pairs(prototypes.quality) do
      if not is.quality or COMPARE[is.compare](quality.level, prototypes.quality[is.quality].level) then count = count + 1 end
    end
    is.rank = (not is.name and 2000 or is.exact and 0 or 1000) + count
  end
  return is.rank
end

-- Adds the rank of a filter to a sorted list, if it lets in this item.
local function add_rank(ranks, kind, item)
  if not lets_in(kind, item) then return end
  local rank, place = rank_of(kind), #ranks + 1
  while place > 1 and ranks[place - 1] >= rank do
    if ranks[place - 1] == rank then return end
    place = place - 1
  end
  table.insert(ranks, place, rank)
end

-- The slots of a wagon, up to the player's own bar: the kind of filter, or false for any item.
local USED = "used"
local function slots_in(inventory)
  local last = math.min(inventory.supports_bar() and inventory.get_bar() - 1 or #inventory, #inventory)
  local filtered, slots = inventory.supports_filters() and inventory.is_filtered(), {}
  for i = 1, last do
    local filter = filtered and inventory.get_filter(i)
    slots[i] = filter and kind_of(filter) or false
  end
  return slots
end

-- What a wagon can take: "any" is the number of slots for any item, and "only" those with a filter, as a list of
-- { kind, count }.
local function slots_of(inventory)
  local slots, places = { any = 0, only = {} }, {}
  for _, slot in ipairs(slots_in(inventory)) do
    if not slot then
      slots.any = slots.any + 1
    elseif places[slot] then
      slots.only[places[slot]].count = slots.only[places[slot]].count + 1
    else
      places[slot] = #slots.only + 1
      slots.only[places[slot]] = { kind = slot, count = 1 }
    end
  end
  return slots
end

-- { size, front and back = if it has locomotives that way, wagons = see slots_of, tank = how much all its fluid
-- wagons hold together, key = all of this as text, stacks = how much it can carry in all, in stacks, tank_stacks =
-- the same for its fluid wagons. Each of them counts like a cargo wagon, 40 stacks. }
function trains.facts(record)
  if record.facts then return record.facts end
  local train = record.train
  local movers = train.locomotives
  local facts = { size = trains.size(train), front = #movers.front_movers > 0, back = #movers.back_movers > 0, wagons = {}, tank = 0 }
  for _, wagon in ipairs(train.fluid_wagons) do facts.tank = facts.tank + math.floor(wagon.prototype.get_fluid_capacity(wagon.quality)) end
  local key = { facts.size, facts.front and "f" or "", facts.back and "b" or "", facts.tank }
  for i, wagon in ipairs(train.cargo_wagons) do
    local slots = slots_of(wagon.get_inventory(CARGO))
    facts.wagons[i] = slots
    key[#key + 1] = slots.any
    for _, only in ipairs(slots.only) do key[#key + 1] = only.kind .. "*" .. only.count end
  end
  facts.key = table.concat(key, " ")
  facts.tank_stacks = #train.fluid_wagons * 40
  facts.stacks = facts.tank_stacks
  for _, slots in ipairs(facts.wagons) do
    facts.stacks = facts.stacks + slots.any
    for _, only in ipairs(slots.only) do facts.stacks = facts.stacks + only.count end
  end
  record.facts = facts
  return facts
end

-- Call this when a train may be free or not free now.
local classes -- see trains.classes
function trains.forget_free(record)
  record.free = nil
  if classes then classes.free = nil end
end

-- Call this now and then, because no event says that the player changed a wagon. While a trip blocks slots,
-- the wagons don't say what they can take.
function trains.look_again(record)
  local trip = storage.trips[record.id]
  trains.forget_free(record)
  record.home = nil
  if not (trip and trip.bars) then record.facts = nil end
end

-- Call this when the mods have changed, because a quality, an item or the size of a wagon may be different now.
function trains.forget_facts()
  for _, record in pairs(storage.trains) do record.facts, record.free, record.home = nil, nil, nil end
end

-- Call this when a train may have become free, or not free any more.
function trains.changed(id)
  local record = storage.trains[id]
  if not record then return end
  trains.forget_free(record)
  record.no_way = nil
end

-- A place with a * takes cargo and fluid wagons, but all wagons on such places must be the same. Or else a train for items
-- could get a fluid too, because a pump fills any wagon that it reaches.
local function stands(size, stop_size)
  if #size > #stop_size then return false end
  local any
  for i = 1, #size do
    local letter, place = size:sub(i, i), stop_size:sub(i, i)
    if place == "*" and (letter == "C" or letter == "F") then
      if any and letter ~= any then return false end
      any = letter
    elseif letter ~= "L" and letter ~= place then
      return false
    end
  end
  return true
end

-- At a fuel stop, only the locomotives need a place of their own type.
local function can_refuel(size, stop_size)
  if #size > #stop_size then return false end
  for i = 1, #size do if size:sub(i, i) == "L" and stop_size:sub(i, i) ~= "L" then return false end end
  return true
end

-- How many cars a stop has places for. A depot has only this number.
function trains.stop_length(stop) return stop.kind == "depot" and stop.length or #stop.size end

-- At a station, every wagon has to stand on a place of its own type or a *. A train with locomotives both ways may arrive with
-- either end first. At a depot, only the length counts.
function trains.fits(facts, stop)
  if not (facts.front or facts.back) then return false end
  if stop.kind == "depot" then return #facts.size <= trains.stop_length(stop) end
  local fit = stop.kind == "fuel" and can_refuel or stands
  return (not facts.front or fit(facts.size, stop.size)) and (not facts.back or fit(facts.size:reverse(), stop.size))
end

-- A load is a list of { item, amount }. To see if one fits, take a copy of the wagons in the facts, and put
-- each item in. A fluid always fills all fluid wagons, because a pump doesn't stop before a wagon is full. So a
-- train carries one fluid at most.
function trains.empty_wagons(facts)
  local wagons = { tank = facts.tank }
  for i, slots in ipairs(facts.wagons) do
    local only = {}
    for j, one in ipairs(slots.only) do only[j] = { kind = one.kind, count = one.count } end
    wagons[i] = { any = slots.any, only = only }
  end
  return wagons
end

-- Puts as much of this item in as there is room for, and gives that amount. Two items never share a slot. Slots
-- with a filter come first in all wagons, because fewer other things can use them.
function trains.put(wagons, item, amount)
  if goods.is_fluid(item) then
    local tank = wagons.tank
    if tank == 0 or amount < tank then return 0 end
    wagons.tank = 0
    return tank
  end
  local stack = goods.stack(item)
  local needed = math.ceil(amount / stack)
  local rest, ranks = needed, {}
  for _, slots in ipairs(wagons) do
    for _, one in ipairs(slots.only) do add_rank(ranks, one.kind, item) end
  end
  for _, rank in ipairs(ranks) do
    for _, slots in ipairs(wagons) do
      for _, one in ipairs(slots.only) do
        if rank_of(one.kind) == rank and lets_in(one.kind, item) then
          local own = math.min(rest, one.count)
          one.count, rest = one.count - own, rest - own
        end
      end
    end
  end
  for _, slots in ipairs(wagons) do
    local other = math.min(rest, slots.any)
    slots.any, rest = slots.any - other, rest - other
  end
  return math.min(amount, (needed - rest) * stack)
end

local function slots_for(slots, item)
  local count = slots.any
  for _, one in ipairs(slots.only) do if lets_in(one.kind, item) then count = count + one.count end end
  return count
end

-- How much of this item still fits in.
function trains.room(wagons, item)
  if goods.is_fluid(item) then return wagons.tank end
  local slots = 0
  for _, wagon in ipairs(wagons) do slots = slots + slots_for(wagon, item) end
  return slots * goods.stack(item)
end

-- How much of this item an empty train can carry, and its first wagon that takes it. For a fluid, both are all of it.
function trains.capacity(facts, item)
  if goods.is_fluid(item) then return facts.tank, facts.tank end
  local total, first = 0, 0
  for _, slots in ipairs(facts.wagons) do
    local count = slots_for(slots, item)
    if first == 0 then first = count end
    total = total + count
  end
  local stack = goods.stack(item)
  return total * stack, first * stack
end

-- If nothing at all fits in any more.
function trains.is_packed(wagons)
  if wagons.tank > 0 then return false end
  for _, slots in ipairs(wagons) do
    if slots.any > 0 then return false end
    for _, one in ipairs(slots.only) do if one.count > 0 then return false end end
  end
  return true
end

-- If no more of the items in this load fits in, and nothing else either. Slots that the player keeps for other
-- items don't count. A fluid is always a full load.
function trains.is_full(wagons, load)
  for _, part in ipairs(load) do if goods.is_fluid(part.item) then return true end end
  for _, slots in ipairs(wagons) do
    if slots.any > 0 then return false end
    for _, part in ipairs(load) do if slots_for(slots, part.item) > 0 then return false end end
  end
  return true
end

function trains.can_take(facts, load)
  local wagons = trains.empty_wagons(facts)
  for _, part in ipairs(load) do
    if trains.put(wagons, part.item, part.amount) < part.amount then return false end
  end
  return true
end

-- With many trains, looking at each of them for each line takes too long. Most trains are like many others, so
-- they are put together: { force and surface = their indexes, networks, names = the ids of these as text, facts, records, at = where
-- the front of each train is, by its id, see trains.position, fit }. It is made at most once in a tick.
function trains.start_tick() classes = {} end
function trains.end_tick() classes = nil end

function trains.classes()
  if classes and classes.list then return classes.list end
  local list, by_key = {}, {}
  for _, record in pairs(storage.trains) do
    if record.train.valid then
      local home, facts = trains.home(record), trains.facts(record)
      local group = record.group and storage.groups[home.force]
      local networks, names = (group and group[record.group] or record).networks, ""
      if next(networks) then
        local ids = {}
        for id in pairs(networks) do ids[#ids + 1] = id end
        names = table.concat(ids, "|")
      end
      local alike, class = by_key[facts.key], nil
      if not alike then
        alike = {}
        by_key[facts.key] = alike
      end
      for _, one in ipairs(alike) do
        if one.force == home.force and one.surface == home.surface and one.names == names then
          class = one
          break
        end
      end
      if not class then
        class = { force = home.force, surface = home.surface, networks = networks, names = names, facts = facts, records = {}, at = {}, fit = {}, capacity = {} }
        alike[#alike + 1], list[#list + 1] = class, class
      end
      class.records[#class.records + 1] = record
    end
  end
  if classes then classes.list = list end
  return list
end

-- Where the front of this train is. Most trains of a class aren't free, so nobody asks for that.
function trains.position(class, record)
  local at = class.at[record.id]
  if not at then
    at = record.train.front_stock.position
    class.at[record.id] = at
  end
  return at
end

-- The same as trains.capacity for a train of this class.
function trains.class_capacity(class, item)
  local one = class.capacity[item]
  if not one then
    one = { trains.capacity(class.facts, item) }
    class.capacity[item] = one
  end
  return one[1], one[2]
end

-- Which trains are free, see find_free in dispatch.lua. It stays the same in a tick until something happens to a train.
function trains.known_free(force)
  local one = classes and classes.free and classes.free[force]
  if one then return one.free, one.any end
end
function trains.know_free(force, free, any)
  if not classes then return end
  classes.free = classes.free or {}
  classes.free[force] = { free = free, any = any }
end

function trains.class_fits(class, stop)
  local fit = class.fit[stop.size]
  if fit == nil then
    fit = trains.fits(class.facts, stop)
    class.fit[stop.size] = fit
  end
  return fit
end

local NOTHING = "waybill-blocked" -- a hidden item

-- Takes slots of a wagon for a part of a load: those with a filter of this rank, or without a rank those for any item.
local function take_slots(wagon, part, rank)
  for i, slot in ipairs(wagon.slots) do
    if part.count == 0 then return end
    local fits = not slot and not rank or slot and slot ~= USED and rank == rank_of(slot) and lets_in(slot, part.item)
    if fits then
      wagon.slots[i], wagon.last, part.count = USED, math.max(wagon.last, i), part.count - 1
      wagon.taken[part.item] = (wagon.taken[part.item] or 0) + 1
      if not slot then wagon.open, wagon.begun = wagon.open - 1, true end
      if not (slot and meaning(slot).exact) then wagon.reserved[#wagon.reserved + 1] = { slot = i, item = part.item } end
    end
  end
end

-- Blocks the slots that this load doesn't need, and reserves the others for their items with a filter. Otherwise a
-- few items too many of one kind could take the last slot of another, and the train would wait forever. Slots with
-- a filter are used first, as in trains.put, so what fits there fits here too. Then whole wagons of one item come
-- first, from the front. What is left of an item goes in the first wagon that has room for all of it, or else in
-- several. A bar can't block a slot in front of one that the load needs. Such a slot gets a filter for something that
-- nobody has. Gives a list to undo it, and what each wagon should carry: a list of { wagon, load }.
function trains.block_slots(train, load)
  local wagons, undo, plan = {}, {}, {}
  for i, entity in ipairs(train.cargo_wagons) do
    local inventory = entity.get_inventory(CARGO)
    local wagon = { inventory = inventory, slots = slots_in(inventory), open = 0, last = 0, taken = {}, reserved = {}, bar = inventory.supports_bar() and inventory.get_bar() or nil }
    for _, slot in ipairs(wagon.slots) do if not slot then wagon.open = wagon.open + 1 end end
    wagons[i] = wagon
    undo[i] = { wagon = entity, bar = wagon.bar, size = #inventory, reserved = wagon.reserved }
  end

  local rest, left = {}, {}
  for i, part in ipairs(load) do
    if goods.is_fluid(part.item) then
      for _, entity in ipairs(train.fluid_wagons) do
        plan[#plan + 1] = { wagon = entity, load = { { item = part.item, amount = math.floor(entity.prototype.get_fluid_capacity(entity.quality)) } } }
      end
    else
      local mine = { item = part.item, count = math.ceil(part.amount / goods.stack(part.item)), order = i }
      rest[#rest + 1], left[part.item] = mine, part.amount
      local ranks = {}
      for _, wagon in ipairs(wagons) do
        for _, slot in ipairs(wagon.slots) do if slot and slot ~= USED then add_rank(ranks, slot, part.item) end end
      end
      for _, rank in ipairs(ranks) do
        for _, wagon in ipairs(wagons) do take_slots(wagon, mine, rank) end
      end
    end
  end
  table.sort(rest, function(a, b) return a.count > b.count or (a.count == b.count and a.order < b.order) end)
  for _, part in ipairs(rest) do
    for _, wagon in ipairs(wagons) do
      if not wagon.begun and part.count >= wagon.open then take_slots(wagon, part) end
    end
  end
  for _, part in ipairs(rest) do
    for _, wagon in ipairs(wagons) do if wagon.open >= part.count then take_slots(wagon, part) end end
    for _, wagon in ipairs(wagons) do take_slots(wagon, part) end
  end
  for _, wagon in ipairs(wagons) do
    if wagon.bar then wagon.inventory.set_bar(wagon.last + 1) end
    for i = 1, wagon.last do
      if wagon.slots[i] ~= USED then wagon.reserved[#wagon.reserved + 1] = { slot = i, item = NOTHING } end
    end
    if not wagon.inventory.supports_filters() then wagon.reserved = {} end
    for _, slot in ipairs(wagon.reserved) do
      slot.old = wagon.inventory.get_filter(slot.slot) -- the player's own
      wagon.inventory.set_filter(slot.slot, goods.filter(slot.item))
    end
  end

  for i, entity in ipairs(train.cargo_wagons) do
    local mine = {}
    for _, part in ipairs(load) do
      local amount = left[part.item] and math.min(left[part.item], (wagons[i].taken[part.item] or 0) * goods.stack(part.item)) or 0
      if amount > 0 then mine[#mine + 1], left[part.item] = { item = part.item, amount = amount }, left[part.item] - amount end
    end
    plan[#plan + 1] = { wagon = entity, load = mine }
  end
  return undo, plan
end

-- The mod that made it may be gone.
local function still_exists(filter)
  local name, quality = filter.name, filter.quality
  return (not name or prototypes.item[name] ~= nil) and (not quality or prototypes.quality[quality] ~= nil)
end

-- If this filter is still the one from Waybill. The player may have changed it in the meantime.
local function is_ours(filter, slot)
  return filter ~= nil and filter.name ~= nil and goods.key(filter) == slot.item and (filter.comparator or "=") == "="
end

-- What is set in a wagon now: { bar = nil if nothing is blocked, filters = { [slot] = filter } }.
function trains.slots_now(wagon)
  local inventory, filters = wagon.get_inventory(CARGO), {}
  for i = 1, inventory.supports_filters() and #inventory or 0 do filters[i] = inventory.get_filter(i) end
  local bar = inventory.supports_bar() and inventory.get_bar() or nil
  return { bar = bar and bar <= #inventory and bar or nil, filters = filters }
end

-- The same, but as the player has set it. "bars" is from the trip of the train, or nil.
function trains.own_slots(wagon, bars)
  local now = trains.slots_now(wagon)
  for _, old in pairs(bars or {}) do
    if old.wagon == wagon then
      now.bar = old.bar and old.bar <= old.size and old.bar or nil
      for _, slot in ipairs(old.reserved) do
        if is_ours(now.filters[slot.slot], slot) then now.filters[slot.slot] = slot.old and still_exists(slot.old) and slot.old or nil end
      end
      return now, old
    end
  end
  return now
end

-- The player copied these settings to a wagon. While a trip blocks its slots, it gets them at the end of that. "before" is
-- what was set in it just before.
function trains.set_slots(wagon, want, old, before)
  local inventory = wagon.get_inventory(CARGO)
  local size, ours = #inventory, {}
  local function set_bar(bar) if not inventory.supports_bar() then return elseif bar and bar <= size then inventory.set_bar(bar) else inventory.set_bar() end end
  set_bar((old and before or want).bar)
  if old then
    old.bar, old.size = inventory.supports_bar() and (want.bar or size + 1) or nil, size
    for _, slot in ipairs(old.reserved) do ours[slot.slot] = slot end
  end
  for i = 1, inventory.supports_filters() and size or 0 do
    local now, new = old and before.filters[i], want.filters[i]
    inventory.set_filter(i, now or new)
    if now and ours[i] then
      ours[i].old = new
    elseif now and now.name then
      old.reserved[#old.reserved + 1] = { slot = i, item = goods.key(now), old = new }
    end
  end
end

function trains.free_slots(undo)
  for _, old in pairs(undo) do
    if old.wagon.valid then
      local inventory = old.wagon.get_inventory(CARGO)
      if old.bar then
        -- Without a bar, it was behind the last slot. An upgraded wagon may have more slots.
        if old.bar > math.min(old.size or #inventory, #inventory) then inventory.set_bar() else inventory.set_bar(old.bar) end
      end
      for _, slot in ipairs(old.reserved or {}) do
        -- If the player changed the filter in the meantime, it stays.
        -- A filter may have no item, and another mod may have made the wagon smaller.
        local filter = inventory.supports_filters() and slot.slot <= #inventory and inventory.get_filter(slot.slot)
        if filter and is_ours(filter, slot) then
          inventory.set_filter(slot.slot, slot.old and still_exists(slot.old) and slot.old or nil)
        end
      end
    end
  end
end

-- Why this train can't take a trip now, as the end of a locale key, or nil if it can.
function trains.not_free(record)
  local train = record.train
  if storage.trips[train.id] then return "busy" end
  if #train.cargo_wagons == 0 and #train.fluid_wagons == 0 then return "no-wagons" end
  if trains.facts(record).size:find("?", 1, true) then return "other-cars" end
  if train.manual_mode then return "manual" end
  local records = train.get_schedule().get_records() or {}
  for _, stop in pairs(records) do
    if not stop.temporary then return "own-stops" end
  end
  local errand = storage.errands[train.id]
  -- A train that refuels early still gets trips until it is there.
  if errand and errand.kind == "fuel" and not (errand.early and train.station ~= errand.stop) then return "fuel" end
  if errand and errand.kind == "cleanup" then return "cleanup" end
  if errand and errand.kind == "depot" and not errand.settled and train.station == errand.stop then return "settling" end
  if #train.get_contents() > 0 or next(train.get_fluid_contents()) then
    if not record.away then return "cargo" end
    return #records > 0 and not errand and "elsewhere" or "away" -- an interrupt goes first
  end
  if record.thirsty then return "low-fuel" end
  if errand then return end -- waiting at a depot or a station, or on its way there
  if #records > 0 then return "elsewhere" end -- on its way to a place from an interrupt or the player
end

-- The locale key for that. With cargo, a train may be low on fuel too.
function trains.why_text(record, why)
  if record.thirsty and why == "away" then why = "low-fuel" end
  if record.thirsty and why == "cargo" then why = "cargo-low-fuel" end
  return "waybill.train-" .. why
end

-- The same, but it may be a little old. Ask trains.not_free before a train is sent.
function trains.seems_not_free(record)
  if storage.trips[record.id] then
    record.since = nil
    return "busy"
  end
  record.free = record.free or trains.not_free(record) or "free"
  record.since = record.free == "free" and (record.since or game.tick) or nil -- since when it is free
  return record.free ~= "free" and record.free or nil
end

-- The game switches a train without stops to manual mode. Sometimes it does that a moment after its event, so this
-- looks again in the next tick, but not later. After that, it was the player.
function trains.keep_automatic(train)
  if train.manual_mode then train.manual_mode = false end
  storage.keep_automatic[train.id] = train
end

function trains.keep_all_automatic()
  for _, train in pairs(storage.keep_automatic) do
    if train.valid and train.manual_mode and (train.get_schedule().get_record_count() or 0) == 0 then train.manual_mode = false end
  end
  storage.keep_automatic = {}
end

-- If the train stands at this stop now.
-- A train that stops there may still be on the rail before the one of the stop.
local function ends_at(rail_end, rail)
  if rail_end.rail == rail then return true end
  for _, way in pairs(defines.rail_connection_direction) do
    if way ~= defines.rail_connection_direction.none then
      local next_end = rail_end.make_copy()
      if next_end.move_forward(way) and next_end.rail == rail then return true end
    end
  end
  return false
end
function trains.is_at(train, entity)
  if train.speed ~= 0 then return false end
  local rail = entity.connected_rail
  return rail ~= nil and (ends_at(train.front_end, rail) or ends_at(train.back_end, rail))
end

-- If the player drove the train a bit too far. The game finds no way back to the stop then.
function trains.is_past(train, entity) return entity.valid and trains.has_no_path(train) and trains.is_at(train, entity) end

function trains.has_no_path(train) return not train.manual_mode and train.state == defines.train_state.no_path end
trains.LATE = 1800 -- ticks, 30 seconds. After that, a train that can't go on gives an alert.
local STANDS = 7200 -- ticks, 2 minutes. Waiting at a signal is normal, so that takes longer.

local function is_empty(locomotive)
  local burner = locomotive.burner
  return burner ~= nil and burner.remaining_burning_fuel <= 0 and burner.inventory.is_empty()
end
-- Only the locomotives that face the way the train goes push it, so one empty side is enough to stop it.
function trains.is_out_of_fuel(train)
  for _, side in pairs(train.locomotives) do
    local empty = #side > 0
    for _, locomotive in pairs(side) do empty = empty and is_empty(locomotive) end
    if empty then return true end
  end
  return false
end
local function has_no_fuel(train)
  return train.speed == 0 and train.state == defines.train_state.on_the_path and trains.is_out_of_fuel(train)
end

local WAITS = {
  [defines.train_state.on_the_path] = true, [defines.train_state.wait_signal] = true,
  [defines.train_state.arrive_signal] = true, [defines.train_state.destination_full] = true,
}
-- Why a train doesn't get to this stop: "no-fuel", "no-path", "closed" or "stopped", or nil. Also gives a text that stays
-- the same for as long as that is so, and after how many ticks it is too long.
function trains.trouble(train, entity)
  if train.manual_mode then return end
  if has_no_fuel(train) then return "no-fuel", "no-fuel", trains.LATE end
  if trains.has_no_path(train) then return "no-path", "no-path", trains.LATE end
  if entity.valid and (train.state == defines.train_state.destination_full or trains.is_before(train, entity)) and trains.is_closed(entity) then return "closed", "closed", trains.LATE end
  if train.speed == 0 and WAITS[train.state] then
    local at = train.front_stock.position
    return "stopped", "stopped " .. at.x .. " " .. at.y, STANDS
  end
end

-- What the player reads about that, or nil if the train may still go on.
function trains.trouble_text(why, late, id, name)
  if why == "no-fuel" or why == "closed" or (why == "stopped" and late) then return { "waybill.way-" .. why, id, name } end
end

-- If the train can get to all of these stops from where it is.
function trains.can_reach(train, entities)
  local goals = {}
  for _, entity in pairs(entities) do
    if train.station ~= entity then goals[#goals + 1] = entity end
  end
  if #goals == 0 then return true end
  local result = game.train_manager.request_train_path({ train = train, goals = goals, type = "all-goals-accessible" })
  return result.amount_accessible == #goals
end

-- How long the way of a train to a stop is, in tiles of track, or nil if there is none.
function trains.way_to(train, entity)
  if train.station == entity then return 0 end
  local result = game.train_manager.request_train_path({ train = train, goals = { entity }, type = "path" })
  return result.found_path and result.total_length or nil
end

-- In tiles for each tick, with the fuel that it has.
local SLOWEST = 0.1 -- never zero, because others divide by it
function trains.top_speed(train) return math.max(train.max_forward_speed, train.max_backward_speed, SLOWEST) end

-- The way from one stop to another is the same for all trains, but only some can go back the way they came. It is remembered
-- with this key at the first stop.
function trains.way_key(to, facts) return to.unit_number .. (facts.front and facts.back and " both" or "") end

-- The same for a train that stands at one stop and goes on to the other. Only a train with locomotives both ways can go
-- back the way it came.
function trains.way_on(facts, from, to)
  local rail, direction = from.connected_rail, from.connected_rail_direction
  local starts = { { rail = rail, direction = direction, is_front = true } }
  if facts.front and facts.back then
    local back = direction == defines.rail_direction.front and defines.rail_direction.back or defines.rail_direction.front
    starts[2] = { rail = rail, direction = back }
  end
  local result = game.train_manager.request_train_path({ starts = starts, goals = { to }, type = "path" })
  return result.found_path and result.total_length or nil
end

-- Looking for a way takes long, so only a few are checked in a round. What is remembered here lets the others
-- have their turn: no_way = { [where to] = the tick when there was no way }, for a train or for the settings of
-- a stop.
trains.RETRY = 3600 -- ticks until a way without success counts like a new one again

function trains.no_way_since(owner, key) return owner.no_way and owner.no_way[key] or 0 end
function trains.is_new_way(since) return since == 0 or game.tick - since >= trains.RETRY end
function trains.remember_way(owner, key, works)
  owner.no_way = owner.no_way or {}
  owner.no_way[key] = not works and game.tick or nil
  return works
end

-- If a stop is gone, but Waybill hasn't heard yet why. When it was upgraded, a new one comes in the same tick, see
-- stops.replace. Until then, what goes there must not end.
function trains.is_replaced(entity, unit)
  return not entity.valid and unit ~= nil and (storage.stops[unit] or storage.unused[unit]) ~= nil
end

-- If a circuit or a script has turned a stop off.
local CLOSED = {
  [defines.entity_status.disabled] = true, [defines.entity_status.disabled_by_control_behavior] = true,
  [defines.entity_status.disabled_by_script] = true,
}
function trains.is_closed(entity) return CLOSED[entity.status] or false end

-- The schedule has only the name of a stop, and others may have the same one. The game sends a train to the stop with the
-- highest priority that has a free place. So a train first goes to the rail at the right stop, from the right side, and
-- waits there. Then, only for the moment when the game chooses, the right stop has the highest priority and no limit.
-- The place of a train is reserved from the start of its trip, so a limit that was lowered later doesn't stop it.
local HIGHEST = 255
local FOREVER = 4294967295
local function go_in(train, entity, index)
  local priority, limit = entity.train_stop_priority, entity.trains_limit
  entity.train_stop_priority, entity.trains_limit = HIGHEST, nil
  train.get_schedule().go_to_station(index)
  entity.train_stop_priority = priority
  if limit < FOREVER then entity.trains_limit = limit end
  -- The game has no event for a train that was there already.
  storage.going_in[train.id] = { train = train, till = game.tick + 10 }
end

-- Sends a train to what is at this index in its schedule: the stop, or the rail before it.
function trains.go(train, entity, index)
  local schedule = train.get_schedule()
  if schedule.get_record({ schedule_index = index }).rail then schedule.go_to_station(index) else go_in(train, entity, index) end
end

-- If the train waits at the rail before this stop.
function trains.is_before(train, entity)
  if train.state ~= defines.train_state.wait_station or train.station then return false end
  local schedule = train.get_schedule()
  local record = schedule.get_record({ schedule_index = schedule.current })
  return record ~= nil and record.rail ~= nil and record.rail == entity.connected_rail
end

-- If the train waits somewhere on its way, but neither at a stop nor at the rail before this one. That happens when the
-- player clicks a stop in its schedule or deletes one.
function trains.is_astray(train, entity)
  return train.state == defines.train_state.wait_station and not train.station and not storage.going_in[train.id] and not trains.is_before(train, entity)
end

-- Lets a train in that waits there, unless the stop is turned off.
function trains.enter(train, entity)
  if not trains.is_before(train, entity) or trains.is_closed(entity) then return end
  local schedule = train.get_schedule()
  local index = schedule.current
  go_in(train, entity, index + 1)
  schedule.remove_record({ schedule_index = index })
end

-- Adds a temporary stop to the schedule, at this index, and the rail before it. "first" is true if the train goes there
-- now. Then it doesn't need the rail if it is there already. Gives the index after the stop.
function trains.add_stop(train, entity, waits, index, first)
  local schedule = train.get_schedule()
  if not (first and trains.is_at(train, entity)) then
    schedule.add_record({ index = { schedule_index = index }, rail = entity.connected_rail, rail_direction = entity.connected_rail_direction, temporary = true,
      wait_conditions = { { type = "time", ticks = FOREVER } } })
    index = index + 1
  end
  schedule.add_record({ index = { schedule_index = index }, station = entity.backer_name, temporary = true, wait_conditions = waits })
  return index + 1
end

-- If a stop in the schedule has lost its rail. The game keeps such a stop, and the train can't go there.
function trains.lost_rail(record) return not record.rail and (record.station or "") == "" end

return trains
