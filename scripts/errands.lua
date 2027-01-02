-- Trains without a trip go to a fuel stop if they need fuel, to a cleanup stop if they have cargo that no station takes, or
-- else wait at a depot. If no depot is free, a train stays
-- where it is, and no other train is sent there.
--   storage.errands[train id] = { train, stop = the train stop, name = its name in the schedule, rail,
--     kind = "fuel", "cleanup" or "depot", manual = true if the player has switched the train to manual mode,
--     why = why it doesn't get there, see trains.trouble, or "dry" if it gets no fuel there or can't unload, seen and since = what that
--     looks like and since when, late = true if that is too long, alerted = the locomotive with the alert,
--     has = what was on the train and in its locomotives, changed = when that was new, settled = true if it has been the
--     same for a while, near = the unit number of the provider whose next trip it waits for, early = true if the train isn't low on fuel yet, and only refuels because it has nothing to do }.
--     A train at a depot gets no trips before it has settled, so the player can fuel or empty it there.
--   storage.fuel_wanted[unit number of a fuel stop] = the tick when a train that was low on fuel last waited for it
--   storage.kept_depots[train id] = the unit number of the depot where a train that refuels early goes after that
--   stop.used and stop.used_at = how much trains came to load at this stop lately, and when that was counted
--   storage.busiest = the stations where trains load most, as a list of { unit, force, surface, x, y, used }, made new in
--     each round
--   storage.at[unit number of a stop] = the id of the train that came there last
--   storage.places = { fuel = list, cleanup = list, depot = list } of { unit = unit number, force, surface, x, y, priority }, made new in
--     each round
-- In the record of a train (see trains.lua):
--   thirsty   true if it needs fuel. It gets no trips then.
--   filled    how full it was when it left a fuel stop, see errands.fuel
--   resting   true if it had nothing to do in the last round, so it can go to a depot
--   at        the unit number of the stop where it stood last
--   stuck     true if no depot is free for it
--   stuck_at  the unit number of the stop where it had to make room, but found no other place
--   blocks    the station where another train comes, while this one is stuck there
-- A train at a depot, or on its way there, still gets trips.
local kinds = require("scripts.kinds")
local networks = require("scripts.networks")
local trains = require("scripts.trains")
local alerts = require("scripts.alerts")
local goods = require("scripts.goods")
local history = require("scripts.history")

local errands = {}

local FOREVER = 4294967295 -- ticks. A train waits so long at a depot, until it gets a trip.

local SETTLED = 300 -- ticks without a change at a depot, 5 seconds
local LOW = 1 / 4 -- of the fuel that fits
errands.LOW = LOW
local EARLY = 1 / 2 -- below this, a train with nothing to do refuels
local USED = 1 / 8 -- that a train has to use before it refuels early again. A fuel stop may not fill it up.
local QUEUE = 600 -- ticks in which no train refuels early at a fuel stop after one that is low on fuel had to wait for it
local MOST_TRIES = 3 -- places that are checked for one train in one round. The last one is whichever had to wait longest
-- for that.

local HALF = 36000 -- ticks, 10 minutes. After that, a trip counts half as much for where trains wait.
local MOST_BUSY = 10 -- stations that trains wait near, for each team and surface
local RARE = 1 / 4 -- of a trip. A station with less than that isn't used any more.

function errands.init()
  storage.busiest = storage.busiest or {}
  storage.errands = storage.errands or {}
  storage.places = storage.places or { fuel = {}, depot = {} }
  storage.places.cleanup = storage.places.cleanup or {}
  storage.at = storage.at or {}
  storage.fuel_wanted = storage.fuel_wanted or {}
  storage.kept_depots = storage.kept_depots or {}
end

local function find_places()
  local places = { fuel = {}, cleanup = {}, depot = {} }
  for unit_number, stop in pairs(storage.stops) do
    local entity = stop.entity
    if places[stop.kind] and entity.valid and entity.connected_rail then
      local at = entity.position
      table.insert(places[stop.kind], { unit = unit_number, force = entity.force.index, surface = entity.surface.index, x = at.x, y = at.y, priority = entity.train_stop_priority })
    end
  end
  storage.places = places
end

local function used_now(stop) return (stop.used or 0) * 2 ^ ((stop.used_at or 0) / HALF - game.tick / HALF) end

-- A train gets a trip to load here.
function errands.count_use(entity)
  local stop = storage.stops[entity.unit_number]
  if stop then stop.used, stop.used_at = used_now(stop) + 1, game.tick end
end

local function find_busiest()
  local all, list, count = {}, {}, {}
  for unit, stop in pairs(storage.stops) do
    local entity, used = stop.entity, stop.used and used_now(stop) or 0
    if used >= RARE and kinds.has_lines(stop) and entity.valid and entity.connected_rail then
      local at = entity.position
      all[#all + 1] = { unit = unit, force = entity.force.index, surface = entity.surface.index, x = at.x, y = at.y, used = used }
    end
  end
  table.sort(all, function(a, b) return a.used > b.used or (a.used == b.used and a.unit < b.unit) end)
  for _, one in ipairs(all) do
    local key = one.force .. " " .. one.surface
    count[key] = (count[key] or 0) + 1
    if count[key] <= MOST_BUSY then list[#list + 1] = one end
  end
  storage.busiest = list
end

-- The station where an idle train is needed next: where trains load most often, compared with how many wait for that
-- already. Nil if nobody has used any station lately that this train could serve.
local function needed_at(record)
  local front, facts, ids = record.train.front_stock, trains.facts(record), trains.settings(record).networks
  local waiting, best, most = {}, nil, 0
  for id, errand in pairs(storage.errands) do
    if id ~= record.id and errand.kind == "depot" and errand.near then waiting[errand.near] = (waiting[errand.near] or 0) + 1 end
  end
  for _, one in ipairs(storage.busiest) do
    local stop = storage.stops[one.unit]
    local share = one.used / (1 + (waiting[one.unit] or 0))
    if share > most and stop and kinds.has_lines(stop) and one.force == front.force.index and one.surface == front.surface.index and trains.fits(facts, stop) then
      for _, line in ipairs(stop.lines) do
        if line.way == "provide" and networks.meet(ids, networks.of(stop, line)) then
          best, most = one, share
          break
        end
      end
    end
  end
  return best
end

-- If another train has a trip that still goes to this stop.
local function expected(entity, id)
  local unit = entity.unit_number
  for other, trip in pairs(storage.trips) do
    if other ~= id and (trip.to_unit == unit or (trip.from_unit == unit and (trip.stage == "pick-up" or trip.stage == "loading"))) and trip.train.valid then return true end
  end
  return false
end

function errands.arrive(entity, train)
  if not storage.stops[entity.unit_number] then return end
  storage.at[entity.unit_number] = train.id
  local record = storage.trains[train.id]
  if record then record.at = entity.unit_number end
end

-- The train that stands at a stop, as its record, or nil. The game doesn't count a train without a schedule.
local function anyone_at(entity)
  local record = storage.trains[storage.at[entity.unit_number] or 0]
  if record and record.train.valid and trains.is_at(record.train, entity) then return record end
end

-- The same, but only a train without a trip.
local function standing(entity)
  local record = anyone_at(entity)
  if record and not storage.trips[record.id] then return record end
end

-- Finds a train that the player drove to a stop by hand. The game doesn't say that it stands there.
local CARS = { "locomotive", "cargo-wagon", "fluid-wagon", "artillery-wagon" }
function errands.notice(entity)
  local rail = entity.connected_rail
  if not rail or anyone_at(entity) then return end
  local x, y = rail.position.x, rail.position.y
  for _, car in pairs(entity.surface.find_entities_filtered({ area = { { x - 3, y - 3 }, { x + 3, y + 3 } }, type = CARS })) do
    local train = car.train
    local record = storage.trains[train.id]
    local busy = storage.trips[train.id] or storage.errands[train.id]
    if record and not train.station and (train.manual_mode or not busy) and trains.is_at(train, entity) then
      storage.at[entity.unit_number] = train.id
      if busy then return end -- it goes on from here later
      -- It may also touch the rail of a stop at the other end of the platform.
      local other = record.at and storage.stops[record.at]
      if not (other and other.entity.valid and trains.is_at(train, other.entity)) then record.at = entity.unit_number end
      return
    end
  end
end

-- The player's own trains aren't sent away.
local NOT_OURS = { manual = true, ["own-stops"] = true, elsewhere = true, ["no-wagons"] = true, ["other-cars"] = true }

-- The train without a trip that stands at a station, as its record, or nil. Only trains that Waybill may send.
function errands.occupant(entity)
  local record = standing(entity)
  if record and not storage.errands[record.id] and not NOT_OURS[trains.not_free(record)] then return record end
end

-- If a train at a station should go, but can't.
local function cannot_leave(record, entity)
  local train = record.train
  local trip, errand = storage.trips[record.id], storage.errands[record.id]
  if train.manual_mode or train.station == entity and (trip or errand) then return false end
  if not (trip or errand) then return trains.is_out_of_fuel(train) and not NOT_OURS[trains.not_free(record)] end
  local to = errand and errand.stop or (trip.stage == "pick-up" or trip.stage == "loading") and trip.from or trip.to
  local why = trains.trouble(train, to)
  -- Every train stands still for a moment before it leaves.
  return why ~= nil and (why ~= "stopped" or (errand or trip).late == true)
end

local function part(errand, record)
  if not record.temporary or record.created_by_interrupt then return false end
  if record.rail then return record.rail == errand.rail end
  if trains.lost_rail(record) then return true end
  local wait = record.wait_conditions and record.wait_conditions[1]
  local named = record.station == errand.name or (errand.stop.valid and record.station == errand.stop.backer_name)
  return named and wait ~= nil and (wait.type == "fuel_full" or wait.type == "empty" or wait.type == "full" or (wait.type == "time" and wait.ticks == FOREVER))
end

local function remove_stops(train, errand)
  local schedule = train.get_schedule()
  for index = schedule.get_record_count() or 0, 1, -1 do
    if part(errand, schedule.get_record({ schedule_index = index })) then schedule.remove_record({ schedule_index = index }) end
  end
end

local function clear_alert(errand)
  if errand.alerted then alerts.clear(errand.alerted, alerts.TRAIN) end
  errand.alerted = nil
end

-- Finds trains that don't get to their depot, fuel stop or cleanup stop for too long, get no fuel or can't unload there.
local function watch(errand)
  local train = errand.train
  local why, seen, most = trains.trouble(train, errand.stop)
  if not why and errand.kind ~= "depot" and errand.has and not train.manual_mode then why, seen, most = "dry", errand.has, trains.LATE end
  if errand.seen ~= seen then errand.seen, errand.since = seen, game.tick end
  local late = seen ~= nil and game.tick - errand.since >= most or nil
  if late ~= errand.late then history.add(late and "train %d: waits too long on its way to or at the %s, %s" or "train %d: goes on to the %s", train.id, errand.kind, why or "") end
  errand.late = late
  errand.why = (why ~= "no-fuel" or game.tick > errand.since) and why or nil
  if errand.alerted ~= train.front_stock or not errand.late then clear_alert(errand) end
  if errand.late then
    errand.alerted = train.front_stock
    alerts.show(errand.alerted, alerts.TRAIN, errands.describe(train.id))
  end
end

-- Keeps in mind how much fuel a train got, when it leaves a fuel stop.
local function note_fuel(errand)
  local record = errand.train.valid and storage.trains[errand.train.id]
  if record and errand.kind == "fuel" and errand.has then record.filled = errands.fuel(errand.train) end
end

-- Ends an errand. The game switches a train without stops to manual mode, so that is undone.
function errands.drop(id)
  local errand = storage.errands[id]
  if not errand then return end
  storage.errands[id] = nil
  history.add("train %d: no longer goes to or waits at the %s", id, errand.kind)
  clear_alert(errand)
  trains.changed(id)
  if not errand.train.valid then return end
  note_fuel(errand)
  local manual = errand.train.manual_mode
  remove_stops(errand.train, errand)
  if not manual then trains.keep_automatic(errand.train) end
end

-- The train starts again in its next turn, without a wait.
local function start_again(id)
  errands.drop(id)
  if storage.trains[id] then storage.trains[id].resting = true end
end

-- A stop was upgraded, so another entity takes its place. "old" and "new" are their unit numbers.
function errands.replace_stop(old, new, entity)
  for id, errand in pairs(storage.errands) do
    if errand.unit == old then
      errand.stop, errand.unit = entity, new
      errands.follow(id)
    end
  end
  for id, unit in pairs(storage.kept_depots) do if unit == old then storage.kept_depots[id] = new end end
  storage.fuel_wanted[new], storage.fuel_wanted[old] = storage.fuel_wanted[old], nil
  storage.at[new], storage.at[old] = storage.at[old], nil
  for _, record in pairs(storage.trains) do
    if record.at == old then record.at = new end
    if record.stuck_at == old then record.stuck_at = new end
    if record.away and record.away.avoid == old then record.away.avoid = new end
  end
end

function errands.follow(id)
  local errand = storage.errands[id]
  if not errand then return end
  if not errand.train.valid then storage.errands[id] = nil return end
  errand.unit = errand.unit or errand.stop.valid and errand.stop.unit_number or nil
  if trains.is_replaced(errand.stop, errand.unit) then return end
  local settings = errand.stop.valid and storage.stops[errand.stop.unit_number]
  if not settings or settings.kind ~= errand.kind then return errands.drop(id) end
  local rail = errand.stop.connected_rail
  if errand.stop.backer_name ~= errand.name or not (errand.rail and errand.rail.valid and errand.rail == rail) then
    return start_again(id) -- the stop was renamed or has another rail
  end
  local schedule = errand.train.get_schedule()
  local records = schedule.get_records() or {}
  local now = records[1] and records[schedule.current]
  if now and part(errand, now) and trains.is_astray(errand.train, errand.stop) then return start_again(id) end
  for _, record in pairs(records) do
    if part(errand, record) then
      -- The game also switches to manual mode, but only when no stops are left.
      errand.manual = errand.train.manual_mode or nil
      trains.enter(errand.train, errand.stop)
      return
    end
  end
  storage.errands[id] = nil
  history.add("train %d: is done at the %s, or its stop was deleted", id, errand.kind)
  note_fuel(errand)
  clear_alert(errand)
  trains.changed(id)
  if not errand.manual then trains.keep_automatic(errand.train) end
end

-- A stop was renamed.
function errands.renamed(entity)
  for id, errand in pairs(storage.errands) do
    if errand.stop == entity then errands.follow(id) end
  end
end

-- The player copied the schedule of a train to another one. The errand must not come with it.
function errands.paste(from, train)
  local errand = storage.errands[from.id]
  if errand then remove_stops(train, errand) end
end

-- A wagon was added to or removed from a train.
function errands.changed(train, old_ids)
  for _, id in pairs(old_ids) do
    local errand = storage.errands[id]
    if errand then
      local manual = train.manual_mode
      clear_alert(errand)
      remove_stops(train, errand)
      if not manual then trains.keep_automatic(train) end
    end
  end
end

-- How full the locomotive with the least fuel is, from 0 to 1, or nil if none of them burns anything.
function errands.fuel(train)
  local least
  for _, movers in pairs(train.locomotives) do
    for _, locomotive in pairs(movers) do
      local inventory = locomotive.burner and locomotive.burner.inventory
      if inventory and #inventory > 0 then
        local filled = 0
        for i = 1, #inventory do
          local stack = inventory[i]
          if stack.valid_for_read then filled = filled + stack.count / stack.prototype.stack_size end
        end
        least = math.min(least or 1, filled / #inventory)
      end
    end
  end
  return least
end
local function low_on_fuel(train) return (errands.fuel(train) or 1) < LOW end

-- The stops of this kind that the train may use: the highest priority first, then the nearest. With "near", the depots next
-- to that station come first, but not at any distance: the way to the depot counts half.
local function places_for(record, kind, near)
  local list, front, facts = {}, record.train.front_stock, trains.facts(record)
  local force, surface, at = front.force.index, front.surface.index, front.position
  local ids, fit = trains.settings(record).networks, {}
  for _, place in ipairs(storage.places[kind]) do
    local stop = storage.stops[place.unit]
    if stop and stop.kind == kind and place.force == force and place.surface == surface and networks.meet(ids, stop.networks) then
      local size = kind == "depot" and trains.stop_length(stop) or stop.size
      if fit[size] == nil then fit[size] = trains.fits(facts, stop) end
      -- The list is from the start of the round, and the rail may be gone since then.
      if fit[size] and stop.entity.valid and stop.entity.connected_rail then
        local distance = math.abs(at.x - place.x) + math.abs(at.y - place.y)
        if near then distance = distance / 2 + math.abs(near.x - place.x) + math.abs(near.y - place.y) end
        list[#list + 1] = { stop = stop, distance = distance, unit = place.unit, priority = place.priority }
      end
    end
  end
  table.sort(list, function(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.distance < b.distance or (a.distance == b.distance and a.unit < b.unit)
  end)
  return list
end

-- The depot that this train keeps while it refuels, and until it goes there. Or else another train takes the last one, and
-- this one stays in the way at the fuel stop. It keeps it too if it gets low on fuel on its way there.
local function kept_depot(id)
  local unit, record, errand = storage.kept_depots[id], storage.trains[id], storage.errands[id]
  if unit and record and record.train.valid and not storage.trips[id] and (not errand or errand.kind == "fuel") then return unit end
  storage.kept_depots[id] = nil
end

-- One train for each stop. "claimed" has the unit numbers of stops that another train is going to.
local function claimed_by_others(train)
  local claimed = {}
  for id, errand in pairs(storage.errands) do
    if id ~= train.id and errand.stop.valid then claimed[errand.stop.unit_number] = true end
  end
  for id in pairs(storage.kept_depots) do
    local unit = id ~= train.id and kept_depot(id)
    if unit then claimed[unit] = true end
  end
  return claimed
end
local function taken(entity, train, claimed)
  if claimed[entity.unit_number] then return true end
  -- A limit of 0 closes the stop.
  if entity.trains_limit == 0 or trains.is_closed(entity) then return true end
  local waiting = standing(entity)
  if waiting and waiting.id ~= train.id then return true end
  -- Also trains that Waybill didn't send, such as those with an interrupt for fuel.
  local there = entity.get_stopped_train()
  if there and there.id ~= train.id then return true end
  if entity.trains_count == 0 then return false end
  for _, other in pairs(entity.get_train_stop_trains()) do
    if other.id ~= train.id and (other.station == entity or other.path_end_stop == entity) then return true end
  end
  return false
end

-- The places to try now: the best ones that aren't known to have no way, and the one that waited longest. The train
-- can't stay at "avoid". With "early", it leaves fuel stops alone that a train with less fuel waits for.
local function to_try(record, kind, avoid, near, early)
  local train, claimed, list, oldest, since = record.train, nil, {}, nil, nil
  local function is_free(entity)
    claimed = claimed or claimed_by_others(train)
    local wanted = early and storage.fuel_wanted[entity.unit_number]
    return entity ~= avoid and not (wanted and game.tick - wanted < QUEUE) and not taken(entity, train, claimed)
  end
  for _, place in ipairs(places_for(record, kind, near)) do
    local entity = place.stop.entity
    local no_way = trains.no_way_since(record, place.unit)
    if #list < MOST_TRIES - 1 and trains.is_new_way(no_way) then
      if is_free(entity) then list[#list + 1] = entity end
    elseif (not oldest or no_way < since) and is_free(entity) then
      oldest, since = entity, no_way
      if no_way == 0 then break end
    end
  end
  list[#list + 1] = oldest
  return list
end

local function find(record, kind, avoid, near, early)
  for _, entity in ipairs(to_try(record, kind, avoid, near, early)) do
    if trains.remember_way(record, entity.unit_number, trains.can_reach(record.train, { entity })) then return entity end
  end
end

local function send(record, entity, kind, early, near)
  local train = record.train
  errands.drop(train.id)
  history.add("train %d: goes to the %s%s %s", train.id, kind, early and " early" or "", history.stop(entity))
  storage.errands[train.id] = { train = train, stop = entity, unit = entity.unit_number, name = entity.backer_name, rail = entity.connected_rail, kind = kind, early = early, near = near and near.unit }
  -- At a depot it waits forever. Waiting for a full cargo ends at once if the player has blocked all slots.
  local index = (train.get_schedule().get_record_count() or 0) + 1
  local wait = kind == "fuel" and { type = "fuel_full" } or kind == "cleanup" and { type = "empty" } or { type = "time", ticks = FOREVER }
  trains.add_stop(train, entity, { wait }, index, index == 1)
  trains.go(train, entity, index)
  trains.changed(train.id)
end

local function go(record, kind, avoid, early)
  -- With cargo or without fuel, it gets no trip, so it doesn't matter where it waits.
  local near = kind == "depot" and not record.away and not record.thirsty and needed_at(record) or nil
  local entity = find(record, kind, avoid, near, early)
  if entity then send(record, entity, kind, early, near) end
  return entity ~= nil
end

-- It may be on its way to a place from an interrupt or the player.
local function goes_elsewhere(record) return not storage.errands[record.id] and (record.train.get_schedule().get_record_count() or 0) > 0 end

-- Sends a train with cargo to a cleanup stop. Gives true if it is on its way or there.
function errands.clean(record)
  local errand = storage.errands[record.id]
  if errand and errand.kind == "cleanup" then return true end
  if goes_elsewhere(record) then return false end
  return go(record, "cleanup")
end

-- The free depot that a train at this fuel stop could go on to, or nil.
local function leads_to_depot(record, entity)
  local facts, stop = trains.facts(record), storage.stops[entity.unit_number]
  for _, depot in ipairs(to_try(record, "depot")) do
    local key = trains.way_key(depot, facts)
    if trains.is_new_way(trains.no_way_since(stop, key)) and trains.remember_way(stop, key, trains.way_on(facts, entity, depot) ~= nil) then return depot end
  end
end

-- A train that is low on fuel finds no free fuel stop. Those that would do are in use or closed, and others must not take
-- them early when that changes.
local function wait_for_fuel(record)
  for _, place in ipairs(places_for(record, "fuel")) do
    if trains.no_way_since(record, place.unit) == 0 then storage.fuel_wanted[place.unit] = game.tick end
  end
end

-- If a train with nothing to do has used half of its fuel, it refuels now, and not when there is work. It needs a depot to
-- go to, or else it would stand in the way at the fuel stop.
local function refuel_early(record)
  local fuel = errands.fuel(record.train)
  if not fuel or fuel >= EARLY or (record.filled and fuel > record.filled - USED) then return false end
  local entity = find(record, "fuel", nil, nil, true)
  local depot = entity and leads_to_depot(record, entity)
  if not depot then return false end
  send(record, entity, "fuel", true)
  storage.kept_depots[record.id] = depot.unit_number
  return true
end

-- Another train gets a trip to this stop. If an idle one stands there, it leaves now. False if it has nowhere to go.
function errands.make_room(entity, id)
  local there = anyone_at(entity)
  if there and there.id ~= id and cannot_leave(there, entity) then return false end
  local idle = errands.occupant(entity)
  if not idle or idle.id == id then return true end
  if go(idle, "depot", entity) then
    idle.stuck_at = nil
    return true
  end
  idle.stuck_at = entity.unit_number
  return false
end

-- The id of the train that stands in the way at a stop, and the text that says why, or nil. It has nowhere else to go,
-- it can't leave, or it's in manual mode.
function errands.in_the_way(entity)
  local there = anyone_at(entity)
  if there and there.train.manual_mode then return there.id, "waybill.in-the-way-manual" end
  if there and cannot_leave(there, entity) then return there.id, "waybill.in-the-way-stopped" end
  local idle = errands.occupant(entity)
  if idle and idle.stuck_at == entity.unit_number then return idle.id, "waybill.in-the-way" end
end

-- A train at a depot may still get fuel, or lose its last cargo. One at a fuel stop has all it can get when nothing
-- changes any more. Its slots may never be full, because of a rest of another fuel.
local function settle(errand)
  local train = errand.train
  if train.station ~= errand.stop then
    errand.has, errand.settled = nil, nil
    return
  end
  local has = {}
  for _, car in ipairs(train.carriages) do
    for _, part in ipairs(goods.in_car(car)) do has[#has + 1] = part.item .. "=" .. part.amount end
    has[#has + 1] = "|"
  end
  has = table.concat(has, " ")
  if has ~= errand.has then errand.has, errand.changed = has, game.tick end
  local settled = game.tick - errand.changed >= SETTLED or nil
  if settled ~= errand.settled then
    errand.settled = settled
    trains.changed(train.id)
  end
end

-- Looks if a train needs fuel. Without a fuel stop, it can get some at a depot or from the player.
function errands.check_fuel(record)
  local thirsty = low_on_fuel(record.train) or nil
  if thirsty ~= record.thirsty then
    history.add(thirsty and "train %d: is low on fuel" or "train %d: has enough fuel", record.id)
    record.thirsty = thirsty
    trains.forget_free(record)
  end
end

-- Call this when a round begins.
function errands.start_round()
  find_places()
  find_busiest()
  for id, errand in pairs(storage.errands) do
    if not errand.train.valid then storage.errands[id] = nil end
  end
  for id in pairs(storage.kept_depots) do kept_depot(id) end
  for unit, tick in pairs(storage.fuel_wanted) do if game.tick - tick >= QUEUE then storage.fuel_wanted[unit] = nil end end
  for unit in pairs(storage.at) do if not storage.stops[unit] then storage.at[unit] = nil end end
end

-- A train with cargo that nobody ordered must not keep others from their fuel.
local function at_fuel_stop(record)
  local stop = record.at and storage.stops[record.at]
  return stop ~= nil and stop.kind == "fuel" and stop.entity.valid and trains.is_at(record.train, stop.entity)
end

local function look(record)
  local id = record.id
  errands.follow(id)
  local errand = storage.errands[id]
  record.stuck, record.blocks = nil, nil
  local at = record.train.station
  if at then errands.arrive(at, record.train) end
  if errand then
    settle(errand)
    watch(errand)
    -- Another place may have a way. The same one is found again when the train can go on.
    if errand.late and (errand.why == "no-path" or errand.why == "closed") and go(record, errand.kind, nil, errand.early) then
      -- The depot that it keeps may have no way from there. Refueling early can wait until there is one.
      if kept_depot(id) then
        local now = storage.errands[id]
        local depot = leads_to_depot(record, now.stop)
        storage.kept_depots[id] = depot and depot.unit_number
        if now.early and not depot then errands.drop(id) end
      end
      return
    end
    if errand.kind == "fuel" and errand.settled and not low_on_fuel(record.train) then
      errands.drop(id)
      errand = nil
    end
  end
  if not (errand and errand.kind == "fuel" and not errand.early) then errands.check_fuel(record) end
  local why = trains.not_free(record)
  if errand and why == "own-stops" then
    -- The player gave it a schedule of its own.
    errands.drop(id)
    errand = nil
  end
  if errand and errand.kind == "fuel" then
    if record.thirsty and errand.early then
      errand.early = nil
      trains.changed(id)
    end
    return
  end
  if errand and errand.kind == "cleanup" then return end
  if why and not errand then storage.kept_depots[id] = nil end
  -- The station where it stands without a trip, if another train may want to go there.
  local here = record.at and storage.stops[record.at] and storage.stops[record.at].entity
  if here and not (here.valid and kinds.has_lines(storage.stops[record.at]) and errands.occupant(here) == record) then here = nil end
  local wanted = here and expected(here, id)
  if record.stuck_at and not (here and here.unit_number == record.stuck_at and not find(record, "depot", here)) then record.stuck_at = nil end
  if why == "low-fuel" then
    -- If no fuel stop is free, it doesn't stand in the way at a station.
    if not go(record, "fuel") then
      wait_for_fuel(record)
      if not errand and not go(record, "depot", here) then record.stuck = true end
    end
  elseif (why == "cargo" or why == "away") and record.thirsty then
    -- At a cleanup stop or a depot, the player may refuel it.
    if not go(record, "fuel") then
      wait_for_fuel(record)
      if not errands.clean(record) and not errand and not (why == "cargo" and goes_elsewhere(record)) and not go(record, "depot", here) then record.stuck = true end
    end
  elseif why == "cargo" and errands.clean(record) then
    record.resting = nil
  elseif (why == "away" or (why == "cargo" and at_fuel_stop(record))) and not errand then
    if not go(record, "depot", here) then record.stuck = true end
  elseif errand and not why and errand.settled then
    refuel_early(record)
  elseif why or errand then
    record.resting = nil
  elseif record.resting or wanted or kept_depot(id) then
    -- It had a whole round to get a trip. After an early refuel, it goes to its depot at once, and can get one on the way.
    if not refuel_early(record) then
      if not go(record, "depot", here) then record.stuck = true end
      storage.kept_depots[id] = nil
    end
  else
    record.resting = true
  end
  if record.stuck and wanted then record.blocks = here end
end

-- Looks at one train, and sends it if it has nothing to do. Each train has one turn in a round.
function errands.look(record)
  local stuck = record.stuck
  look(record)
  if record.stuck ~= stuck then history.add(record.stuck and "train %d: finds no free depot" or "train %d: isn't stuck any more", record.id) end
end

-- What a train does, as text for the player, or nil if it has no errand.
function errands.describe(id)
  local errand = storage.errands[id]
  if not errand then return end
  local name = errand.stop.valid and errand.stop.backer_name or errand.name
  if errand.train.manual_mode then return { "waybill.errand-manual", id, name } end
  if trains.is_past(errand.train, errand.stop) then return { "waybill.past-stop", id, name } end
  if trains.has_no_path(errand.train) then return { "waybill.no-path-to-provider", id, name } end
  local trouble = trains.trouble_text(errand.why, errand.late, id, name)
  if trouble then return trouble end
  if errand.why == "dry" and errand.late then return { "waybill." .. errand.kind .. "-alert", id, name } end
  local there = errand.stop.valid and errand.train.station == errand.stop
  -- At a depot, it may not be ready for a trip.
  local why = there and errand.kind == "depot" and storage.trains[id] and trains.not_free(storage.trains[id])
  if why then return { trains.why_text(storage.trains[id], why), id } end
  return { "waybill.errand-" .. errand.kind .. (there and "-there" or errand.early and "-early" or ""), id, name }
end

-- What happens at a depot or a fuel stop, as text for the player.
function errands.at(entity)
  for id, errand in pairs(storage.errands) do
    if errand.stop == entity and errand.train.valid then return errands.describe(id) end
  end
  local record = standing(entity)
  local train = record and record.train or entity.get_stopped_train()
  if train then return { "waybill.parked", train.id } end
  return { "waybill.place-free" }
end

return errands
