-- Trains that still have cargo after their trip has ended, because the player sent them away or their stop is gone.
-- Such a train brings its cargo to another station that has room for all of it, or else to a cleanup stop.
-- Without both, it waits at a depot and gets no trips.
--   record.away = { avoid = unit number of the stop it comes from, till = the tick when it may go there again,
--     buffer = true if the cargo comes from a buffer, so that no other buffer gets it,
--     alerted = the locomotive with the alert }
local kinds = require("scripts.kinds")
local networks = require("scripts.networks")
local trains = require("scripts.trains")
local trips = require("scripts.trips")
local wires = require("scripts.wires")
local dispatch = require("scripts.dispatch")
local alerts = require("scripts.alerts")
local errands = require("scripts.errands")
local goods = require("scripts.goods")

local away = {}

local MOST_TRIES = 3 -- stations whose way is checked in one turn

local function alert(record, on)
  local state = record.away
  local at = record.train.valid and record.train.front_stock
  if state.alerted and (not on or state.alerted ~= at) then
    alerts.clear(state.alerted, alerts.TRAIN)
    state.alerted = nil
  end
  if on and at then
    alerts.show(at, alerts.TRAIN, { "waybill.train-" .. (record.thirsty and "low-fuel" or "away"), record.train.id })
    state.alerted = at
  end
end

-- The stations that can take this load: the highest priority first, then the nearest. Buffers are last.
local function places_for(record, load)
  local list, front, facts = {}, record.train.front_stock, trains.facts(record)
  local ids, at = trains.settings(record).networks, front.position
  for unit, stop in pairs(storage.stops) do
    local entity = stop.entity
    if kinds.has_lines(stop) and not (record.away.buffer and stop.kind == "buffer") and entity.valid and entity.force == front.force and entity.surface == front.surface
      and not (unit == record.away.avoid and game.tick < record.away.till)
      and trains.is_new_way(trains.no_way_since(record, unit)) and entity.connected_rail and not trains.is_closed(entity) and trains.fits(facts, stop) then
      if not trips.held(entity) and (errands.in_the_way(entity) or record.id) == record.id and trips.free_places(entity) > 0 and dispatch.takes(stop, load, ids) then
        list[#list + 1] = {
          entity = entity, unit = unit, buffer = stop.kind == "buffer", priority = entity.train_stop_priority,
          distance = math.abs(at.x - entity.position.x) + math.abs(at.y - entity.position.y),
        }
      end
    end
  end
  table.sort(list, function(a, b)
    if a.buffer ~= b.buffer then return b.buffer end
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.distance < b.distance or (a.distance == b.distance and a.unit < b.unit)
  end)
  return list
end

-- Each train has one turn in a round.
function away.look(record)
  if not record.away then return end
  local load = goods.contents(record.train)
  if #load == 0 or storage.trips[record.id] then
    alert(record, false)
    record.away = nil
    trains.changed(record.id)
    return
  end
  errands.check_fuel(record)
  if trains.not_free(record) ~= "away" then return alert(record, false) end
  -- Fuel comes before the next trip. Its turn for that is right after this, see errands.look.
  if record.thirsty then return alert(record, record.stuck or storage.errands[record.id] ~= nil) end
  for i, place in ipairs(places_for(record, load)) do
    if i > MOST_TRIES then break end
    -- Its wires were looked at some ticks ago.
    local stop = storage.stops[place.unit]
    wires.check(stop)
    local parts = dispatch.takes(stop, load, trains.settings(record).networks)
    if parts and trains.remember_way(record, place.unit, trains.can_reach(record.train, { place.entity })) and errands.make_room(place.entity, record.id) then
      alert(record, false)
      local buffer = record.away.buffer
      record.away = nil
      trips.deliver(record.train, place.entity, parts, buffer)
      return
    end
  end
  alert(record, not errands.clean(record))
end

-- The player sends a train away from its trip. An empty one is free again.
function away.send(id)
  local record = storage.trains[id]
  if not (record and storage.trips[id]) then return end
  trips.cancel(id)
  away.look(record)
end

return away
