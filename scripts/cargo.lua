-- What is on a train, and what it should pick up or give away. The panels of locomotives and wagons show this.
local goods = require("scripts.goods")
local trips = require("scripts.trips")
local util = require("util")

local cargo = {}

-- A wagon's number, counted from the front of the train without its locomotives.
function cargo.wagons(train)
  local list = {}
  for _, carriage in ipairs(train.carriages) do
    if carriage.type == "cargo-wagon" or carriage.type == "fluid-wagon" then list[#list + 1] = carriage end
  end
  return list
end

-- What a wagon has, as a list of { item, here = how much is in it, load = how much it should pick up in all, give
-- = how much of it goes to the last stop }.
function cargo.of(wagon)
  local trip, list, by_item = storage.trips[wagon.train.id], {}, {}
  local function row(item)
    if not by_item[item] then
      by_item[item] = { item = item, here = 0 }
      list[#list + 1] = by_item[item]
    end
    return by_item[item]
  end
  local loading = trip and trips.is_loading(trip)
  if loading then
    for _, planned in ipairs(trip.wagons or {}) do
      if planned.wagon == wagon then
        for _, part in ipairs(planned.load) do row(part.item).load = part.amount end
      end
    end
  end
  for _, part in ipairs(goods.in_wagon(wagon)) do
    local one = row(part.item)
    one.here = one.here + part.amount
    if trip and not loading then one.give = one.here end
  end
  return list
end

local MOST = 6 -- kinds of items in one line

-- The same for one line of text.
function cargo.text(wagon)
  local texts, list = {}, cargo.of(wagon)
  for i = 1, math.min(#list, MOST) do
    local one = list[i]
    local amount = util.format_number(one.here)
    if one.load then amount = amount .. " / " .. util.format_number(one.load) end
    texts[i] = goods.icon(one.item) .. " " .. amount
  end
  if #texts == 0 then return { "waybill.wagon-empty" } end
  local text = table.concat(texts, "  ")
  return #list > MOST and { "waybill.and-more", text, #list - MOST } or text
end

return cargo
