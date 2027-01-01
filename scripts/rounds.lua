-- Looks at all trains, trips and stops, again and again, with a few on each tick. No event says that a wire
-- was changed.
--   storage.round = { queue = unit numbers of the stops still to do, trains = ids of the trains still to do,
--     tick = when it started }
local wires = require("scripts.wires")
local stops = require("scripts.stops")
local trains = require("scripts.trains")
local trips = require("scripts.trips")
local errands = require("scripts.errands")
local dispatch = require("scripts.dispatch")
local points = require("scripts.points")
local away = require("scripts.away")
local copies = require("scripts.copies")

local rounds = {}

local EACH_TICK = 2 -- stops, and as many trains. Following a long wire takes about 0.1 ms.
local SHORTEST = 60 -- ticks. With only a few stops, there is no hurry.

function rounds.init()
  storage.round = storage.round or { queue = {}, tick = 0 }
  storage.round.trains = storage.round.trains or {}
end

local function start(round, tick)
  round.tick = tick
  trains.sync_all()
  trips.tidy()
  errands.start_round()
  dispatch.find_providers()
  for _, stop in pairs(storage.unused) do points.check(stop, true) end
  for id in pairs(storage.trains) do round.trains[#round.trains + 1] = id end
  -- The highest priority chooses its trains first, then the stop that has waited longest. Buffers are last. The queue is worked
  -- off from its end.
  local order = {}
  for unit_number, stop in pairs(storage.stops) do
    if stop.entity.valid then
      round.queue[#round.queue + 1] = unit_number
      order[unit_number] = { priority = stop.entity.train_stop_priority, waiting = stop.waiting or math.huge, buffer = stop.kind == "buffer" }
    end
  end
  table.sort(round.queue, function(a, b)
    local one, two = order[a], order[b]
    if one.buffer ~= two.buffer then return one.buffer end
    if one.priority ~= two.priority then return one.priority < two.priority end
    if one.waiting ~= two.waiting then return one.waiting > two.waiting end
    return a > b
  end)
end

local function look_at_train(id)
  local record = storage.trains[id]
  if not (record and record.train.valid) then return end
  trains.look_again(record)
  trips.follow(id)
  trips.watch(id)
  away.look(record)
  errands.look(record)
  trains.seems_not_free(record) -- keeps in mind since when it is free
end

local function work(event)
  local round = storage.round
  if #round.queue == 0 and #round.trains == 0 then
    if event.tick < round.tick + SHORTEST then return end
    start(round, event.tick)
  end
  trains.start_tick()
  wires.start_tick()
  trips.start_tick()
  for _ = 1, EACH_TICK do look_at_train(table.remove(round.trains) or 0) end
  for _ = 1, EACH_TICK do
    local stop = storage.stops[table.remove(round.queue) or 0]
    if stop and stop.entity.valid then
      stops.note_place(stop)
      wires.check(stop)
      points.check(stop)
      errands.notice(stop.entity)
      if dispatch.look(stop) then break end
    end
  end
  trains.end_tick()
  wires.end_tick()
  trips.end_tick()
end

-- A train has stopped, left or changed its mind.
function rounds.train_changed(train)
  local station = train.station
  if station then
    errands.arrive(station, train)
    points.arrive(station, train)
  end
  trains.changed(train.id)
  trips.follow(train.id)
  errands.follow(train.id)
end

function rounds.on_tick(event)
  copies.tick()
  trains.keep_all_automatic()
  for id, going in pairs(storage.going_in) do
    if not going.train.valid or going.train.station or event.tick >= going.till then storage.going_in[id] = nil end
    if going.train.valid and going.train.station then rounds.train_changed(going.train) end
  end
  work(event)
  points.update(event.tick)
end

return rounds
