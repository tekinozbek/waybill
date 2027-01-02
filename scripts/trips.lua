-- Trips: one train brings one or more items from one stop to another.
--   storage.trips_at = { from = { [unit number of a stop] = list of trips }, to = the same }
--   storage.trips[train id] = {
--     train, from, to   the train and the two train stops
--     from_unit, to_unit  the unit numbers of both stops, also when they are gone
--     from_name, to_name  their names when the trip began, as they are in the schedule
--     load              list of { item, amount, line = the id of the line that provides it, from_wires and to_wires
--                       = the wires with the stock of this item at both stops, as { red = true } }
--     small             true if it is a small load for a request by wire
--     stage             "pick-up", "loading", "bring" or "unloading"
--     from_rail, to_rail  the rails at the stops, as they are in the schedule
--     seen, since       what is on the train and since when that is the same, while it stands at a stop
--     held              the stop where it waited too long, until it leaves. No other train goes there.
--     why               why it doesn't get to the next stop, see trains.trouble
--     late              true if that is so for too long, or the train has no way for too long
--     alerted           the locomotive with the alert about it
--     manual            true if the player has switched the train to manual mode
--     unloads           { since, stacks }: when it was seen to unload first, and how much was on it then
--     bars              what the wagons had blocked before, until the load is complete
--     buffer            true if the load comes from a buffer
--     wagons            what each wagon should carry: a list of { wagon, load }
-- A trip is made of temporary stops in the schedule, so the other trains of a group keep theirs. The
-- schedule also says how far the trip is: the game removes each stop when the train leaves it.
local trains = require("scripts.trains")
local errands = require("scripts.errands")
local wires = require("scripts.wires")
local points = require("scripts.points")
local goods = require("scripts.goods")
local alerts = require("scripts.alerts")
local history = require("scripts.history")
local util = require("util")

local trips = {}

local known -- see count_at
-- Call this when a trip begins or ends. What is on the trains is still the same.
local function forget_counts() known = known and { cargo = known.cargo, left = known.left, exact = known.exact } end
local SWING = 120 -- ticks in which an inserter puts down what it holds, also a slow one
local NO_LIMIT = 4294967295 -- what the game says for a stop without a train limit

-- The trips from and to each stop, oldest first. Looking through all trips for each stop would take long.
local NONE = {} -- never changed
local function trips_at(way, unit) return storage.trips_at[way][unit] or NONE end

local function add_trip(id, trip)
  storage.trips[id] = trip
  for way, unit in pairs({ from = trip.from_unit, to = trip.to_unit }) do
    local all = storage.trips_at[way]
    all[unit] = all[unit] or {}
    table.insert(all[unit], trip)
  end
end

local function remove_trip(id, trip)
  storage.trips[id] = nil
  for way, unit in pairs({ from = trip.from_unit, to = trip.to_unit }) do
    local all = storage.trips_at[way]
    for i, other in ipairs(all[unit]) do
      if other == trip then
        table.remove(all[unit], i)
        break
      end
    end
    if #all[unit] == 0 then all[unit] = nil end
  end
end

function trips.init()
  storage.trips = storage.trips or {}
  storage.trips_at = storage.trips_at or { from = {}, to = {} }
  storage.lost = storage.lost or {} -- [unit number of a destroyed wagon] = { force, to, text }, see trips.died
end

-- If the train still has to get something, so it is before the second part of the trip.
function trips.is_loading(trip) return trip.stage == "pick-up" or trip.stage == "loading" end

local function number(amount) return util.format_number(amount) end

-- A list of items as text. "text" gives the text for one of them.
local MOST_ITEMS = 5
local function list_text(load, text)
  local list = {}
  for i = 1, math.min(#load, MOST_ITEMS) do list[i] = text(load[i]) .. " " .. goods.icon(load[i].item) end
  if #list == 0 then return "0" end
  list = table.concat(list, ", ")
  return #load > MOST_ITEMS and { "waybill.and-more", list, #load - MOST_ITEMS } or list
end
local function load_text(load) return list_text(load, function(part) return number(part.amount) end) end

-- If this is the name of the stop, or was when it was put in the schedule.
local function is_name(name, stop, old) return name == old or (stop.valid and name == stop.backer_name) end

-- Which part of a trip a stop in the schedule is, or nil if it isn't from the trip or the player changed it.
local function part(trip, record)
  if not record.temporary or record.created_by_interrupt then return end
  if record.rail then return (record.rail == trip.from_rail or record.rail == trip.to_rail) and "rail" or nil end
  if trains.lost_rail(record) then return "rail" end
  local wait = record.wait_conditions and record.wait_conditions[1]
  if wait and (wait.type == "item_count" or wait.type == "fluid_count") and is_name(record.station, trip.from, trip.from_name) then return "load" end
  if wait and wait.type == "empty" and is_name(record.station, trip.to, trip.to_name) then return "unload" end
end

-- All stops of a trip in the schedule, as { [index] = part }. The player may have changed what the train waits for. Then a
-- temporary stop with the right name is still the one of the trip.
local function parts_of(train, trip)
  local found, others, has = {}, {}, {}
  for index, record in ipairs(train.get_schedule().get_records() or {}) do
    local is = part(trip, record)
    if is then
      found[index], has[is] = is, true
    elseif record.temporary and not record.created_by_interrupt and not record.rail then
      others[#others + 1] = { index = index, name = record.station }
    end
  end
  local function look_for(is, stop, old)
    for i, other in ipairs(others) do
      if not has[is] and is_name(other.name, stop, old) then
        found[other.index], has[is] = is, true
        table.remove(others, i)
        return
      end
    end
  end
  if trips.is_loading(trip) then look_for("load", trip.from, trip.from_name) end
  look_for("unload", trip.to, trip.to_name)
  return found
end

-- Gives the index of the first one, and if the train was going to one of them.
local function remove_stops(train, trip)
  local schedule, first, going = train.get_schedule(), nil, false
  local current, found = schedule.current, parts_of(train, trip)
  for index = schedule.get_record_count() or 0, 1, -1 do
    if found[index] then
      first, going = index, going or index == current
      schedule.remove_record({ schedule_index = index })
    end
  end
  return first, going
end

-- Adds the stops of a trip that are still to come. "going" is true if the train goes there now.
local function add_stops(train, trip, index, going, load)
  if load then
    local waits = {}
    for i, part in ipairs(trip.load) do
      waits[i] = { type = goods.is_fluid(part.item) and "fluid_count" or "item_count", condition = { first_signal = goods.signal(part.item), comparator = ">=", constant = part.amount } }
    end
    index = trains.add_stop(train, trip.from, waits, index, going)
  end
  trains.add_stop(train, trip.to, { { type = "empty" } }, index, going and not load)
end

-- If a stop was renamed or has another rail than before, or the train is lost. Without a rail at each stop that is still
-- to come, there is nothing to put in the schedule.
local function needs_repair(trip, load, lost)
  local changed = lost
  for _, way in pairs(load and { "from", "to" } or { "to" }) do
    local rail, old = trip[way].connected_rail, trip[way .. "_rail"]
    if not rail then return false end
    changed = changed or trip[way].backer_name ~= trip[way .. "_name"] or not (old and old.valid and old == rail)
  end
  return changed
end

-- A load as text for the history.
local function plain(load)
  local list = {}
  for i, part in ipairs(load) do list[i] = part.amount .. " " .. part.item end
  return #list > 0 and table.concat(list, ", ") or "nothing"
end

-- "again" is true if they aren't there any more, and the train should go on with its trip.
local function repair(train, trip, load, again)
  history.add("train %d: the stops of its trip are put in again", train.id)
  local manual = train.manual_mode
  trip.busy = true -- the events of these changes must not end the trip
  local first, going = remove_stops(train, trip)
  if again and not first then first, going = (train.get_schedule().get_record_count() or 0) + 1, true end
  trip.from_name, trip.to_name = trip.from.valid and trip.from.backer_name or trip.from_name, trip.to.backer_name
  trip.from_rail, trip.to_rail = trip.from.valid and trip.from.connected_rail or nil, trip.to.connected_rail
  add_stops(train, trip, first, going, load)
  if going then trains.go(train, load and trip.from or trip.to, first) end
  if train.manual_mode ~= manual then train.manual_mode = manual end
  trip.busy = nil
end

local function is_buffer(entity)
  local stop = storage.stops[entity.unit_number]
  return stop ~= nil and stop.kind == "buffer" or nil
end

function trips.start(train, from, to, load, small)
  errands.drop(train.id) -- first, because it empties the schedule
  local bars, wagons = trains.block_slots(train, load)
  local trip = {
    train = train, from = from, to = to, from_name = from.backer_name, to_name = to.backer_name,
    from_unit = from.unit_number, to_unit = to.unit_number,
    from_rail = from.connected_rail, to_rail = to.connected_rail, load = load, small = small, stage = "pick-up",
    bars = bars, wagons = wagons, buffer = is_buffer(from),
  }
  add_trip(train.id, trip)
  forget_counts()
  history.add("train %d: trip from %s to %s with %s", train.id, history.stop(from), history.stop(to), plain(load))
  errands.count_use(from)
  trains.changed(train.id)
  local index = (train.get_schedule().get_record_count() or 0) + 1
  add_stops(train, trip, index, index == 1, true)
  trains.go(train, from, index)
  return trip
end

-- Brings what is on a train to a stop, without a first stop. "load" is as in trips.start. "buffer" is true if it comes from one.
function trips.deliver(train, to, load, buffer)
  errands.drop(train.id)
  local trip = {
    train = train, from = to, to = to, from_name = to.backer_name, to_name = to.backer_name,
    from_unit = to.unit_number, to_unit = to.unit_number,
    from_rail = to.connected_rail, to_rail = to.connected_rail, load = load, stage = "bring", buffer = buffer,
  }
  history.add("train %d: brings %s to %s", train.id, plain(load), history.stop(to))
  add_trip(train.id, trip)
  forget_counts()
  trains.changed(train.id)
  local index = (train.get_schedule().get_record_count() or 0) + 1
  add_stops(train, trip, index, index == 1)
  trains.go(train, to, index)
  return trip
end

local function clear_alert(trip)
  if trip.alerted then alerts.clear(trip.alerted, alerts.TRAIN) end
  trip.alerted = nil
end

-- However a trip ends, a train with cargo looks for another station, see away.lua.
local function keep_cargo(train, trip, avoid)
  local record = train.valid and storage.trains[train.id]
  if not record or #goods.contents(train) == 0 then return end
  record.away = { avoid = avoid, till = avoid and game.tick + trains.RETRY or nil, buffer = trip.buffer }
  trains.forget_free(record)
end

-- The game switches a train to manual mode when its schedule gets empty. "manual" is true if the player had
-- done that before, so it stays.
-- What is still on the train has to go somewhere else, but not back to "avoid" at once.
local function finish(id, trip, manual, avoid)
  history.add("train %d: the trip ends in the stage %s, with %s", id, trip.stage, trip.train.valid and plain(goods.contents(trip.train)) or "the train gone")
  clear_alert(trip)
  remove_trip(id, trip)
  forget_counts()
  trains.changed(id)
  if trip.train.valid and not manual then trains.keep_automatic(trip.train) end
  if trip.bars then trains.free_slots(trip.bars) end
  keep_cargo(trip.train, trip, avoid)
end

-- Ends a trip that can't go on.
function trips.cancel(id)
  local trip = storage.trips[id]
  history.add("train %d: the trip can't go on or the player ended it", id)
  local manual = trip.train.valid and trip.train.manual_mode
  if trip.train.valid then
    trip.busy = true
    remove_stops(trip.train, trip)
  end
  finish(id, trip, manual, trip.to.valid and trip.to.unit_number or nil)
end

-- Looks how far a trip is.
function trips.follow(id)
  local trip = storage.trips[id]
  if not trip or trip.busy then return end
  local train = trip.train
  if not train.valid then return finish(id, trip) end
  local left, parts = {}, parts_of(train, trip)
  for _, is in pairs(parts) do left[is] = true end
  if trains.is_replaced(trip.to, trip.to_unit) or (left.load and trains.is_replaced(trip.from, trip.from_unit)) then return end
  if not trip.to.valid or (left.load and not trip.from.valid) then
    local gone, locomotive = trip.to.valid and trip.from_name or trip.to_name, train.front_stock
    trips.cancel(id)
    if #goods.contents(train) > 0 then alerts.show(locomotive, alerts.TRAIN, { "waybill.stop-gone-alert", id, gone }) end
    return
  end
  if left.load or left.unload then
    -- The game also switches to manual mode, but only when no stops are left.
    if (trip.manual or false) ~= train.manual_mode then history.add("train %d: manual mode %s", id, train.manual_mode and "on" or "off") end
    trip.manual = train.manual_mode or nil
    local target, now = left.load and trip.from or trip.to, parts[train.get_schedule().current]
    -- It may be at another stop with the same name, if the player sent it there.
    local lost = train.station and train.station ~= target and now == (left.load and "load" or "unload")
    lost = lost or (now and trains.is_astray(train, target))
    if needs_repair(trip, left.load, lost) then
      repair(train, trip, left.load)
    else
      trip.busy = true
      trains.enter(train, target)
      trip.busy = nil
    end
  end
  local before, was_loading = trip.stage, trips.is_loading(trip)
  if left.load then
    trip.stage = train.station == trip.from and "loading" or "pick-up"
    if trip.stage == "loading" then points.arrive(trip.from, train) end
  elseif left.unload then
    trip.stage = train.station == trip.to and "unloading" or "bring"
    if trip.bars then
      trains.free_slots(trip.bars)
      trip.bars = nil
    end
  else
    -- The last items may still be in the hands of the inserters.
    local to = storage.stops[trip.to.unit_number]
    if to then
      to.in_hands = { till = game.tick + SWING }
      for _, part in ipairs(trip.load) do to.in_hands[part.item] = part.amount end
    end
    -- If the player deleted a stop, the rail before it is still there, and the train would wait at it forever.
    trip.busy = true
    remove_stops(train, trip)
    finish(id, trip, trip.manual)
    -- Fuel comes before the next trip.
    if storage.trains[id] then errands.check_fuel(storage.trains[id]) end
    return
  end
  if trip.stage ~= before then history.add("train %d: %s", id, trip.stage) end
  -- It moves on, so it isn't late any more. In manual mode the game says that it isn't at the stop, but it still is.
  if trip.stage ~= before and (trip.late or trip.held) then
    local stays = trip.held and trip.held.valid and was_loading == trips.is_loading(trip) and trains.is_at(train, trip.held)
    trip.late, trip.held, trip.seen, trip.since, trip.why = nil, stays and trip.held or nil, nil, nil, nil
    if known then known.held = nil end
    clear_alert(trip)
  end
end

local function stacks_on(train)
  local total = 0
  for _, part in ipairs(goods.contents(train)) do total = total + part.amount / (goods.stack(part.item) or 1000) end
  return total
end

-- Finds trains that wait too long. A train in manual mode waits for the player, so it never counts.
function trips.watch(id)
  local trip = storage.trips[id]
  if not trip then return end
  local train = trip.train
  local why, seen, most = trains.trouble(train, trips.is_loading(trip) and trip.from or trip.to)
  if not why and not train.manual_mode and (trip.stage == "loading" or trip.stage == "unloading") then
    local total = 0
    for _, part in ipairs(goods.contents(train)) do total = total + part.amount end
    seen = trip.stage .. total
  end
  if trip.seen ~= seen then trip.seen, trip.since = seen, game.tick end
  if trip.stage == "unloading" then trip.unloads = trip.unloads or { since = game.tick, stacks = stacks_on(train) } else trip.unloads = nil end
  local late = seen ~= nil and game.tick - trip.since >= (most or trains.LATE) or nil
  -- A train that just starts looks like one without fuel for a moment.
  trip.why = (why ~= "no-fuel" or game.tick > trip.since) and why or nil
  -- What moves then ends the alert, but the train is still in the way until it leaves.
  local held = late and train.station or trip.held
  if held and not (held.valid and (train.station == held or trains.is_at(train, held))) then held = nil end
  if late ~= trip.late then history.add(late and "train %d: waits too long in the stage %s, %s" or "train %d: goes on in the stage %s", id, trip.stage, why or "nothing moves") end
  if late ~= trip.late or held ~= trip.held then
    trip.late, trip.held = late, held
    if known then known.held = nil end
  end
  if late then
    if trip.alerted and trip.alerted ~= train.front_stock then clear_alert(trip) end
    trip.alerted = train.front_stock
    alerts.show(trip.alerted, alerts.TRAIN, trips.describe(trip))
  else
    clear_alert(trip)
  end
end

-- About how many ticks a train still needs to unload, or nil if nobody can say that.
function trips.time_left(trip)
  local unloads = trip.stage == "unloading" and not trip.late and not trip.held and not trip.train.manual_mode and trip.unloads
  if not unloads then return end
  local left = stacks_on(trip.train)
  if left == 0 then return 0 end
  local done = unloads.stacks - left
  return done > 0 and left * (game.tick - unloads.since) / done or nil
end

-- The train that waited too long at this stop, or nil. No more trains go there until it leaves.
function trips.held(entity)
  local held = known and known.held
  if not held then
    held = {}
    for id, trip in pairs(storage.trips) do
      if trip.held and trip.held.valid and trip.train.valid then held[trip.held.unit_number] = id end
    end
    if known then known.held = held end
  end
  return held[entity.unit_number]
end

-- A locomotive or a wagon was destroyed. The alert needs something that stays there, so it comes a moment later.
function trips.died(entity)
  local train = entity.train
  local trip = train and storage.trips[train.id]
  if not trip or trip.lost then return end
  trip.lost = true
  local load = goods.contents(train)
  history.add("train %d: a part of it was destroyed, with %s on the train", train.id, plain(load))
  local to = trip.to.valid and trip.to.backer_name or trip.to_name
  storage.lost[entity.unit_number] = {
    force = entity.force, to = trip.to,
    text = #load > 0 and { "waybill.lost-alert", train.id, load_text(load), to } or { "waybill.lost-alert-empty", train.id, to },
  }
end
function trips.left(unit_number, corpse)
  local lost = storage.lost[unit_number]
  storage.lost[unit_number] = nil
  local at = lost and (corpse or lost.to)
  if at and at.valid and lost.force.valid then alerts.show(at, alerts.TRAIN, lost.text, lost.force) end
end

-- Trips of trains that are gone.
function trips.tidy()
  for id, trip in pairs(storage.trips) do
    if not trip.train.valid then finish(id, trip) end
  end
end

-- A stop was renamed.
function trips.renamed(entity)
  for id, trip in pairs(storage.trips) do
    if trip.from == entity or trip.to == entity then trips.follow(id) end
  end
end

-- A stop was upgraded, so another entity takes its place. "old" and "new" are their unit numbers.
function trips.replace_stop(old, new, entity)
  for _, all in pairs(storage.trips_at) do all[old], all[new] = nil, all[old] end
  for id, trip in pairs(storage.trips) do
    local is = false
    for _, way in pairs({ "from", "to" }) do
      if trip[way .. "_unit"] == old then trip[way], trip[way .. "_unit"], is = entity, new, true end
    end
    if is then
      trip.held = nil
      known = known and {}
      trips.follow(id)
    end
  end
end

-- A stop is gone. Its trips end.
function trips.stop_gone()
  for id, trip in pairs(storage.trips) do
    if not (trip.from.valid and trip.to.valid) then trips.follow(id) end
  end
end

-- The player copies the schedule of a train to this one. Its own trip must not end because of that, see trips.paste.
function trips.before_paste(train)
  local trip = storage.trips[train.id]
  if trip then trip.busy = true end
end

-- Then the trip of the other train must not come with it, and the one that it has goes on.
function trips.paste(from, train)
  local other, trip = storage.trips[from.id], storage.trips[train.id]
  if other then remove_stops(train, other) end
  if not trip then return end
  trip.busy = nil
  local load = trips.is_loading(trip)
  if not (trip.to.valid and trip.to.connected_rail) or load and not (trip.from.valid and trip.from.connected_rail) then return trips.cancel(train.id) end
  repair(train, trip, load, true)
  trips.follow(train.id)
end

-- A mod that made an item may be gone.
function trips.forget_missing_items()
  for id, trip in pairs(storage.trips) do
    for _, part in ipairs(trip.load) do
      if not goods.exists(part.item) then
        trips.cancel(id)
        break
      end
    end
  end
end

-- The wagons whose slots were freed in this tick. When the player upgrades a wagon, the game cuts it out of its train, and
-- then the new one comes with a copy of the blocked slots. All of that happens in one tick.
local freed = { tick = -1 }
local function remember_wagons(bars)
  if freed.tick ~= game.tick then freed = { tick = game.tick } end
  for _, old in pairs(bars) do
    if old.wagon.valid then freed[#freed + 1] = { old = old, surface = old.wagon.surface, at = old.wagon.position } end
  end
end

-- A new train was made. If it's only the new wagon from an upgrade, it gets back what the player had blocked.
function trips.upgraded(train)
  local wagon = train.cargo_wagons[1]
  if freed.tick ~= game.tick or not wagon or #train.carriages > 1 then return end
  for _, one in ipairs(freed) do
    local x, y = one.at.x - wagon.position.x, one.at.y - wagon.position.y
    if one.surface == wagon.surface and x * x + y * y < 1 then
      return trains.free_slots({ { wagon = wagon, bar = one.old.bar, size = one.old.size, reserved = one.old.reserved } })
    end
  end
end

-- A wagon was added to or removed from a train on a trip, so the trip can't go on. A train that is cut in two
-- gives two new trains, and both have the stops. So the trip itself is only forgotten in the next round.
function trips.changed(train, old_ids)
  for _, id in pairs(old_ids) do
    local trip = storage.trips[id]
    if trip then
      history.add("train %d: it was changed on its trip and is now train %d", id, train.id)
      local manual = train.manual_mode
      remove_stops(train, trip)
      if not manual then trains.keep_automatic(train) end
      clear_alert(trip)
      -- The new train may get a trip at once, and that one has to know what the player had blocked.
      if trip.bars then
        remember_wagons(trip.bars)
        trains.free_slots(trip.bars)
        trip.bars = nil
      end
      keep_cargo(train, trip)
    end
  end
end

-- The wires that count an item at the end of a trip, also for something that nobody ordered.
local function wires_for(trip, item)
  for _, part in ipairs(trip.load) do if part.item == item then return part.to_wires end end
  local to = storage.stops[trip.to.unit_number]
  for _, line in ipairs(to and to.lines or {}) do
    if line.way == "request" and (line.whole or line.item == item) then return wires.colors(to, line, "stock") end
  end
  return {}
end

-- What is on a train now. Within one tick, the game is asked only once.
local function on_board(train)
  if not known then return goods.contents(train) end
  known.cargo = known.cargo or {}
  known.cargo[train.id] = known.cargo[train.id] or goods.contents(train)
  return known.cargo[train.id]
end

-- What trips still take from the stock of a line or bring to it, as { [item] = amount }. Within one tick, the same
-- stock is counted only once. A new trip or the end of one changes it. Another stop can have the same stock. An item
-- is only shared if the wires for this item are connected, whatever the stops do with other wires.
function trips.start_tick() known = {} end
function trips.end_tick() known = nil end

-- How much of a part of a load isn't on the train yet.
local function still_to_load(trip, part)
  local left = known and known.left
  if left and left[part] then return left[part] end
  local amount = math.max(0, part.amount - goods.on_train(trip.train, part.item))
  if known then
    known.left = left or {}
    known.left[part] = amount
  end
  return amount
end

-- Adds what the trips from or to one stop take from or bring to this stock. "own" is true if it is the same stop. Another one has to
-- be connected by the wires for this item.
local function count_trips(total, way, unit, own, stop, mine, colors)
  local entity = stop.entity
  for _, trip in ipairs(trips_at(way, unit)) do
    local loading = trips.is_loading(trip)
    if (loading or way == "to") and trip.train.valid and trip[way].valid then
      for _, part in ipairs(loading and trip.load or on_board(trip.train)) do
        local counts = own and way == "to"
        if not counts then
          local theirs = way == "from" and part.from_wires or loading and part.to_wires or wires_for(trip, part.item)
          if own then
            counts = theirs.red and colors.red or theirs.green and colors.green
          else
            counts = wires.connected(trip[way], theirs, entity, colors, unit, mine)
          end
        end
        if counts then total[part.item] = (total[part.item] or 0) + (way == "from" and still_to_load(trip, part) or part.amount) end
      end
    end
  end
end

-- Call this before a train is sent, so that what trips take and bring is counted with the wires as they are now. Until then,
-- storage.by_network is good enough: a wire that was connected a moment ago may not be in it yet. Asking the game for the
-- networks of all these stops takes long.
function trips.count_exactly()
  if not known or known.exact then return end
  for _, all in pairs(storage.trips_at) do for unit in pairs(all) do wires.note(unit) end end
  forget_counts()
  known.exact = true
end

local function count_at(stop, line, way)
  local colors, mine = wires.colors(stop, line, "stock"), stop.entity.unit_number
  local which = (colors.red and 1 or 0) + (colors.green and 2 or 0)
  local counted = known and known[way]
  local totals = counted and counted[mine]
  if totals and totals[which] then return totals[which] end
  local total, seen = {}, { [mine] = true }
  count_trips(total, way, mine, true, stop, mine, colors)
  for color in pairs(colors) do
    local id = wires.network_id(stop.entity, color, mine)
    for unit in pairs(storage.by_network[id] or NONE) do
      if not seen[unit] then
        seen[unit] = true
        count_trips(total, way, unit, false, stop, mine, colors)
      end
    end
  end
  if known then
    known[way] = counted or {}
    known[way][mine] = totals or {}
    known[way][mine][which] = total
  end
  return total
end

-- How much of this item is promised to trains that still have to load it from the stock of this line.
function trips.promised(stop, line, item) return count_at(stop, line, "from")[item] or 0 end
-- How much of this item is on the way to it.
function trips.coming(stop, line, item) return count_at(stop, line, "to")[item] or 0 end

-- The trips from or to this stop. "way" is "from" or "to". With "wanted", only those with a part of the load
-- that it is true for.
function trips.of(stop, way, wanted)
  local list = {}
  for _, trip in ipairs(trips_at(way, stop.entity.unit_number)) do
    if trip.train.valid then
      for _, part in ipairs(trip.load) do
        if not wanted or wanted(part) then
          list[#list + 1] = trip
          break
        end
      end
    end
  end
  return list
end

-- How much of an item may be in the hands of the inserters that unload a train here. It isn't on the train any more, but no
-- wire counts it yet.
function trips.in_hands(stop, item)
  local hands = stop.in_hands
  if hands and game.tick >= hands.till then stop.in_hands, hands = nil, nil end
  local most = hands and hands[item] or 0
  for _, trip in ipairs(trips_at("to", stop.entity.unit_number)) do
    if trip.stage == "unloading" and trip.train.valid then
      for _, part in ipairs(trip.load) do
        if part.item == item then most = math.max(most, part.amount - goods.on_train(trip.train, item)) end
      end
    end
  end
  return most
end

-- If a small load is on its way to this stop.
function trips.small_one_coming(stop)
  for _, trip in ipairs(trips_at("to", stop.entity.unit_number)) do
    if trip.small and trip.train.valid then return true end
  end
  return false
end

-- How many more trips the train limit of a stop allows. The game counts a train only when it is on its last way
-- to the stop, and this counts a trip from its beginning.
function trips.free_places(entity)
  local limit = entity.trains_limit
  if limit >= NO_LIMIT then return NO_LIMIT end
  local count = entity.trains_count
  -- An idle train leaves when another one comes, see errands.make_room. The game may still count it after its last stop
  -- is gone from its schedule, so only the others are counted here.
  local idle = errands.occupant(entity)
  if idle then
    count = 0
    for _, train in pairs(entity.get_train_stop_trains()) do
      if train.id ~= idle.id and (train.station == entity or train.path_end_stop == entity) then count = count + 1 end
    end
  end
  local unit = entity.unit_number
  for _, way in ipairs({ "to", "from" }) do
    for _, trip in ipairs(trips_at(way, unit)) do
      local train = trip.train
      if train.valid and (way == "to" or (trip.to_unit ~= unit and trips.is_loading(trip))) then
        -- The game has counted these already.
        if train.station ~= entity and train.path_end_stop ~= entity then count = count + 1 end
      end
    end
  end
  return limit - count
end

-- "paused" in manual mode, "waiting" if it can't go on, or else "coming".
function trips.state(trip)
  if trip.train.manual_mode then return "paused" end
  return (trip.late or trip.why == "no-fuel" or trains.has_no_path(trip.train)) and "waiting" or "coming"
end

-- The steps of a trip, as a list of { text, state = "done", "now" or "next" }.
function trips.steps(trip)
  local from, to = trip.from.valid and trip.from.backer_name or trip.from_name, trip.to.valid and trip.to.backer_name or trip.to_name
  local loading, steps = trips.is_loading(trip), {}
  if trip.from ~= trip.to then
    steps[1] = { text = { "waybill.step-load", from, load_text(trip.load) }, state = loading and "now" or "done" }
  end
  steps[#steps + 1] = { text = { "waybill.step-unload", to }, state = loading and "next" or "now" }
  return steps
end

-- What the train of a trip is doing, as text for the player.
function trips.describe(trip)
  local train = trip.train
  local id, load = train.id, load_text(trip.load)
  local from = trip.from.valid and trip.from.backer_name or trip.from_name
  local to = trip.to.valid and trip.to.backer_name or trip.to_name
  if train.manual_mode then return { "waybill.trip-manual", id, load, to } end
  local loading = trips.is_loading(trip)
  if trains.has_no_path(train) then
    if trains.is_past(train, loading and trip.from or trip.to) then return { "waybill.past-stop", id, loading and from or to } end
    if loading or trip.from == trip.to then return { "waybill.no-path-to-provider", id, loading and from or to } end
    return { "waybill.no-path-from-provider", id, from, to }
  end
  local trouble = trains.trouble_text(trip.why, trip.late, id, loading and from or to)
  if trouble then return trouble end
  if trip.late and (trip.stage == "loading" or trip.stage == "unloading") then return { "waybill." .. trip.stage .. "-alert", id, loading and from or to } end
  if trip.stage == "pick-up" then return { "waybill.trip-pick-up", id, load, from, to } end
  if trip.stage == "loading" then
    local progress = list_text(trip.load, function(part) return number(goods.on_train(train, part.item)) .. " / " .. number(part.amount) end)
    return { "waybill.trip-loading", id, progress, from }
  end
  if trip.stage == "bring" then return { "waybill.trip-bring", id, load, to } end
  -- All of it has to go, also what wasn't ordered.
  return { "waybill.trip-unloading", id, load_text(goods.contents(train)), to }
end

return trips
