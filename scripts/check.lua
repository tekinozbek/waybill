-- Finds mistakes in the lines of a station that keep it from working, whatever the trains do.
local networks = require("scripts.networks")
local wires = require("scripts.wires")
local amounts = require("scripts.amounts")
local goods = require("scripts.goods")

local check = {}

local function shared(a, b)
  for color in pairs(a) do if b[color] then return color end end
end

-- The first mistake in this line as text for the player, or nil if it is fine.
function check.line(stop, line)
  if not line.whole and not line.item then return { "waybill.pick-item" } end
  local earlier, mine = true, networks.of(stop, line)
  for _, other in ipairs(stop.lines) do
    if other == line then
      earlier = false
    elseif earlier and line.whole and other.whole and line.way == other.way then
      return { "waybill.only-one-" .. line.way }
    elseif line.item and line.item == other.item and not line.whole and not other.whole then
      local theirs = networks.of(stop, other)
      local function names() return networks.names(stop.entity.force, mine, theirs) end
      if other.way ~= line.way then
        if stop.kind ~= "buffer" and networks.meet(mine, theirs) then return { "waybill.both-ways", goods.name(line.item), names() } end
      elseif earlier and line.way == "request" then
        return { "waybill.same-request", goods.name(line.item) }
      elseif earlier and networks.meet(mine, theirs) then
        return { "waybill.same-provide", goods.name(line.item), names() }
      end
    end
  end
  local by_wire = line.way == "request" and line.whole
  local stock, wanted = wires.colors(stop, line, "stock"), by_wire and wires.colors(stop, line, "wanted")
  if not next(stock) then return { "waybill.pick-stock-wire" } end
  if by_wire and not next(wanted) then return { "waybill.pick-wanted-wire" } end
  local both = by_wire and shared(stock, wanted)
  if both then return { "waybill.wire-for-both", { "waybill." .. both } } end
  -- What another line wants isn't in stock.
  for _, other in ipairs(stop.lines) do
    local color = other ~= line and other.whole and other.way == "request" and shared(stock, wires.colors(stop, other, "wanted"))
    if color then return { "waybill.wire-wanted", { "waybill." .. color } } end
  end
  if amounts.has_mistake(line) then return { "waybill.bad-math" } end
  if line.way == "request" and not line.whole then
    if line.room == 0 then return { "waybill.type-room" } end
    if line.smallest and line.smallest > line.room then
      return { "waybill.smallest-too-big", line.smallest, line.room }
    end
    -- Trains bring only full stacks.
    local stack = line.smallest and goods.stack(line.item) or 1
    local load = stack > 1 and math.ceil(line.smallest / stack) * stack
    if load and load > line.room then return { "waybill.smallest-in-stacks", line.smallest, load, line.room, stack } end
  end
end

return check
