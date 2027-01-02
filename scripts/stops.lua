-- The Waybill settings of train stops. A stop that Waybill doesn't use has no entry in storage.stops. If it had
-- settings before, they wait in storage.unused.
--   at:    where it stands, as { surface, x, y }, to find the new one when it is upgraded
--   kind:  "station", "buffer", "depot", "fuel" or "cleanup", see kinds.lua. A buffer is a station that stores items for
--     others. It may request and provide the same item, it chooses its trains last, and no other buffer sends anything to it.
--   size:  the train it is built for, counted from the stop: L locomotive, C cargo wagon, F fluid wagon,
--          * any of these wagons, see trains.fits
--   length: how many cars the longest train for a depot can have
--   networks: the ids of its networks, see networks.lua
--   lines: what a station or buffer requests and provides, in order. Each line has:
--     id        a number that never changes
--     way       "request" or "provide"
--     whole     true for all stock (provide), or for what a wire asks for (request)
--     item      what it is about, see goods.lua, if the line isn't for the whole stop
--     networks  the ids of its networks, or nil if it follows its stop
--     room      how much fits here (request)
--     smallest  the smallest load, or nil for automatic (request)
--     status    what the line does now, see dispatch.lua
--     stock, wanted, trouble, wired    see wires.lua
--     typed, bad    see amounts.lua
--     hold      how much always stays here (provide)
--   points, track, visitor    its wire points, see points.lua
local wires = require("scripts.wires")
local amounts = require("scripts.amounts")
local points = require("scripts.points")
local goods = require("scripts.goods")
local history = require("scripts.history")

local stops = {}

stops.MAX_SIZE = 30
local NEXT_PLACE = { L = "C", C = "F", F = "*", ["*"] = "L" }

-- A script can move a stop.
function stops.note_place(stop)
  local at, position = stop.at or {}, stop.entity.position
  at.surface, at.x, at.y = stop.entity.surface_index, position.x, position.y
  stop.at = at
end

function stops.init()
  storage.stops = storage.stops or {}
  storage.unused = storage.unused or {}
  for _, list in pairs({ storage.stops, storage.unused }) do
    for _, stop in pairs(list) do if stop.entity.valid then stops.note_place(stop) end end
  end
  wires.init()
end

-- An upgrade destroys the old stop and makes a new one in its place, in the same tick. The new one gets the settings and the
-- wire points. Gives the unit number of the old one, or nil if this isn't an upgrade.
function stops.replace(entity)
  local surface, position, new = entity.surface_index, entity.position, entity.unit_number
  for _, list in pairs({ storage.stops, storage.unused }) do
    for old, stop in pairs(list) do
      local at = not stop.entity.valid and stop.at
      if at and at.surface == surface and math.abs(at.x - position.x) + math.abs(at.y - position.y) < 0.1 and not stops.find(entity) then
        history.add("stop %s: was upgraded", history.stop(entity))
        script.register_on_object_destroyed(entity)
        list[old], list[new] = nil, stop
        stop.entity, stop.visitor, stop.track, stop.cars = entity, nil, nil, nil
        wires.replace_stop(stop, old)
        for _, point in pairs(stop.points or {}) do point.stop = new end
        return old
      end
    end
  end
end

function stops.get(entity) return storage.stops[entity.unit_number] end

-- The same for a stop that is set to "Not used". The second answer is true for that.
function stops.find(entity)
  local unit_number = entity.unit_number
  if storage.stops[unit_number] then return storage.stops[unit_number], false end
  return storage.unused[unit_number], true
end

-- If Waybill has settings for a stop that it doesn't use.
function stops.has_unused(entity) return storage.unused[entity.unit_number] ~= nil end

-- Without a kind, Waybill leaves the stop alone. All settings are kept, also the lines of a depot, so that
-- the player can change the kind and go back.
function stops.set_kind(entity, kind)
  local stop = stops.get(entity)
  history.add("stop %s: the mode is now %s", history.stop(entity), kind or "not used")
  if not kind then
    if stop then
      wires.forget(stop)
      points.check(stop, true)
      stops.note_place(stop)
      storage.stops[entity.unit_number], storage.unused[entity.unit_number] = nil, stop
    end
  elseif stop then
    stop.kind = kind
    if kind == "depot" then stop.length = stop.length or #stop.size end
    wires.check(stop)
  elseif storage.unused[entity.unit_number] then
    storage.stops[entity.unit_number], storage.unused[entity.unit_number] = storage.unused[entity.unit_number], nil
    stops.set_kind(entity, kind)
  else
    script.register_on_object_destroyed(entity)
    local new = { entity = entity, kind = kind, size = "LCC", length = 3, networks = {}, lines = {}, next_line = 1 }
    stops.note_place(new)
    storage.stops[entity.unit_number] = new
  end
end

function stops.remove(unit_number)
  local stop = storage.stops[unit_number] or storage.unused[unit_number]
  points.remove_all(stop)
  if stop then wires.remove(stop, unit_number) end
  storage.stops[unit_number], storage.unused[unit_number] = nil, nil
end

function stops.add_line(stop)
  local line = { id = stop.next_line, way = "request", room = 0, hold = 0 }
  stop.lines[#stop.lines + 1] = line
  stop.next_line = stop.next_line + 1
  wires.check(stop)
  return line
end

function stops.line(stop, id)
  for index, line in ipairs(stop.lines) do
    if line.id == id then return line, index end
  end
end

function stops.remove_line(stop, id)
  local _, index = stops.line(stop, id)
  if index then table.remove(stop.lines, index) end
  wires.check(stop)
end

-- The next kind of place: locomotive, cargo wagon, fluid wagon, any wagon, and around again.
function stops.turn_place(stop, index)
  local place = stop.size:sub(index, index)
  if place ~= "" then stop.size = stop.size:sub(1, index - 1) .. NEXT_PLACE[place] .. stop.size:sub(index + 1) end
end

-- A new place is a wagon like the last one.
function stops.add_place(stop)
  if #stop.size < stops.MAX_SIZE then stop.size = stop.size .. (stop.size:match("[F*]$") or "C") end
end

-- One place always stays.
function stops.remove_place(stop, index)
  if #stop.size > 1 then stop.size = stop.size:sub(1, index - 1) .. stop.size:sub(index + 1) end
end

-- "LCCCCL" is "1L 4C 1L", and "L**" is "1L 2*"
function stops.size_text(size)
  local parts, i = {}, 1
  while i <= #size do
    local place = size:sub(i, i)
    local last = size:match("^[" .. place .. "]+()", i)
    parts[#parts + 1] = (last - i) .. place
    i = last
  end
  return table.concat(parts, " ")
end

-- A mod that made an item may be gone.
function stops.forget_missing_items()
  for _, list in pairs({ storage.stops, storage.unused }) do
    for _, stop in pairs(list) do
      for _, line in pairs(stop.lines) do
        if line.item and not goods.exists(line.item) then line.item = nil end
        amounts.refresh(line)
      end
    end
  end
end

return stops
