-- What the wires of a stop say, and if they are broken.
-- Each line says which wires it reads, as { red = true, green = true }. Two wires are added up, as the game does.
--   line.stock     the wires with what is here
--   line.wanted    the wires with what is wanted here. Only for requests by wire.
-- What was found last is kept too:
--   line.trouble   what is wrong with its wires, as text for the player, or nil
--   line.wired     the wires that have worked, as { stock = { red = true }, wanted = { green = true } }. If one of
--                  these is gone, it was unplugged. A wire that never worked gives no alert.
--   stop.trouble   the first trouble of its lines. One with an alert comes before the others.
--   stop.alerted   true while that is shown as an alert
--   stop.wires     { [color] = network id } of both wires
--   storage.by_network = { [network id] = { [unit number of a stop] = true } }, from stop.wires
local kinds = require("scripts.kinds")
local goods = require("scripts.goods")
local alerts = require("scripts.alerts")
local history = require("scripts.history")

local wires = {}

local CONNECTORS = { red = defines.wire_connector_id.circuit_red, green = defines.wire_connector_id.circuit_green }
-- These only pass a wire on, or read it. Stock can't come from them.
local SILENT = { ["electric-pole"] = true, ["train-stop"] = true, lamp = true, ["programmable-speaker"] = true, ["power-switch"] = true }

-- The wires that a line reads, for "stock" or "wanted". What is wanted isn't here yet, so until the player
-- chooses the wires for the stock, it is every wire that no line of the stop uses for "wanted".
function wires.colors(stop, line, use)
  if use == "wanted" then return line.wanted or { green = true } end
  if line.stock then return line.stock end
  local colors = { red = true, green = true }
  for _, other in pairs(stop.lines) do
    if other.whole and other.way == "request" then
      for color in pairs(wires.colors(stop, other, "wanted")) do colors[color] = nil end
    end
  end
  return colors
end

-- Call this when lines start to read other wires: a wire they no longer read wasn't unplugged.
function wires.start_again(stop)
  for _, line in pairs(stop.lines) do
    for use, worked in pairs(line.wired or {}) do
      local colors = wires.colors(stop, line, use)
      if use == "wanted" and not (line.whole and line.way == "request") then colors = {} end
      for color in pairs(CONNECTORS) do if not colors[color] then worked[color] = nil end end
    end
  end
  wires.check(stop)
end

function wires.toggle(stop, line, use, color)
  local colors = {}
  for name in pairs(wires.colors(stop, line, use)) do colors[name] = true end
  colors[color] = not colors[color] or nil
  line[use] = colors
  -- What the line would read by itself needs no setting. Then it still follows when another line changes.
  if use == "stock" then
    line.stock = nil
    local own = wires.colors(stop, line, use)
    if own.red ~= colors.red or own.green ~= colors.green then line.stock = colors end
  end
  wires.start_again(stop)
end

local function connector(stop, color) return stop.entity.get_wire_connector(CONNECTORS[color], false) end

-- What a wire ends at: "fine", or if nothing there has items, "poles" or "broken" when there is something else.
local function what_it_reaches(start)
  local seen, queue, first, only = { [start.owner.unit_number] = true }, { start }, 1, "poles"
  while queue[first] do
    for _, wire in pairs(queue[first].real_connections) do
      local owner = wire.target.owner
      if not SILENT[owner.type] then return "fine" end
      if not seen[owner.unit_number] then
        seen[owner.unit_number] = true
        if owner.type ~= "electric-pole" then only = "broken" end
        queue[#queue + 1] = wire.target
      end
    end
    first = first + 1
  end
  return only
end

-- What is on these wires, as { [item] = amount }, see goods.lua. A number below zero counts as zero.
function wires.read(stop, colors)
  local items = {}
  for color in pairs(colors) do
    for _, signal in pairs(stop.entity.get_signals(CONNECTORS[color]) or {}) do
      local key = goods.key(signal.signal)
      if key then items[key] = (items[key] or 0) + signal.count end
    end
  end
  for name, count in pairs(items) do if count <= 0 then items[name] = nil end end
  return items
end

-- The number of the network that a wire of a stop is in, or 0. Within one tick, the game is asked only once for each wire.
local known
function wires.start_tick() known = { red = {}, green = {} } end
function wires.end_tick() known = nil end

-- Give the unit number too, if it's known.
function wires.network_id(entity, color, unit_number)
  unit_number = unit_number or entity.unit_number
  local id = known and known[color][unit_number]
  if not id then
    local wire = entity.get_wire_connector(CONNECTORS[color], false)
    id = wire and wire.network_id or 0
    if known then known[color][unit_number] = id end
  end
  return id
end
local network_id = wires.network_id

-- How much of its item a line has here, or nil if that isn't known. A line by wire has many items, so say which.
function wires.amount(stop, line, item)
  item = item or line.item
  if line.trouble or not item then return end
  local total, signal, entity = 0, goods.same_signal(item), stop.entity
  local unit_number = entity.unit_number
  for color in pairs(wires.colors(stop, line, "stock")) do
    if network_id(entity, color, unit_number) ~= 0 then total = total + entity.get_signal(signal, CONNECTORS[color]) end
  end
  return math.max(0, total)
end

local function forget_networks(stop, unit_number)
  for _, id in pairs(stop.wires or {}) do
    local units = storage.by_network[id]
    if units then
      units[unit_number] = nil
      if not next(units) then storage.by_network[id] = nil end
    end
  end
  stop.wires = nil
end

local function note_networks(stop)
  local unit_number = stop.entity.unit_number
  local red, green = network_id(stop.entity, "red", unit_number), network_id(stop.entity, "green", unit_number)
  if stop.wires and stop.wires.red == red and stop.wires.green == green then return end
  forget_networks(stop, unit_number)
  stop.wires = { red = red, green = green }
  for _, id in pairs(stop.wires) do
    if id ~= 0 then
      storage.by_network[id] = storage.by_network[id] or {}
      storage.by_network[id][unit_number] = true
    end
  end
end

-- Looks at the networks of this stop again, also if it is set to "Not used".
function wires.note(unit_number)
  local stop = storage.stops[unit_number] or storage.unused[unit_number]
  if stop and stop.entity.valid then note_networks(stop) end
end

function wires.init() storage.by_network = storage.by_network or {} end

-- If these wires of two stops are connected, so that both read the same stock.
function wires.connected(entity, colors, other, other_colors, unit_number, other_number)
  for color in pairs(colors) do
    local id = network_id(entity, color, unit_number)
    if id ~= 0 then
      for other_color in pairs(other_colors) do if network_id(other, other_color, other_number) == id then return true end end
    end
  end
  return false
end

-- If all that a line of one stop has of an item is also counted by a line of another stop. Bringing it there would
-- change nothing.
function wires.same_stock(from, line, to, other, item)
  local theirs, mine, signal = wires.colors(from, line, "stock"), wires.colors(to, other, "stock"), nil
  -- Most stops share nothing, and that is known sooner than what is on their wires.
  if not wires.connected(from.entity, theirs, to.entity, mine) then return false end
  for color in pairs(theirs) do
    signal = signal or goods.same_signal(item)
    if not wires.connected(from.entity, { [color] = true }, to.entity, mine) and from.entity.get_signal(signal, CONNECTORS[color]) > 0 then return false end
  end
  return true
end

-- "none" without a wire, or what it reaches.
local function state(stop, color)
  local wire = connector(stop, color)
  if not wire or wire.real_connection_count == 0 then return "none" end
  -- A number on the wire proves nothing: the stop itself may send one, such as its train count.
  return what_it_reaches(wire)
end

local MESSAGES = { none = "waybill.wire-lost", poles = "waybill.wire-poles", broken = "waybill.wire-broken" }

-- Gives what is wrong, and if it worked before. "found" keeps the state of both wires, because looking takes
-- time.
local function find_trouble(stop, line, found)
  local function look(color)
    found[color] = found[color] or state(stop, color)
    return found[color]
  end
  local first, lost
  line.wired = line.wired or {}
  for _, use in ipairs(line.way == "request" and line.whole and { "wanted", "stock" } or { "stock" }) do
    local colors, works = wires.colors(stop, line, use), false
    local worked = line.wired[use] or {}
    line.wired[use] = worked
    for _, color in ipairs({ "red", "green" }) do
      local is = colors[color] and look(color)
      if is == "fine" then
        works, worked[color] = true, true
      elseif is and (is ~= "none" or worked[color]) then
        local trouble = { MESSAGES[is], { "waybill." .. color }, { "waybill." .. use } }
        first = first or trouble
        if worked[color] then lost = lost or trouble end
      end
    end
    -- Without any wire turned on, check.lua says so.
    if next(colors) and not works and not first then
      for color in pairs(CONNECTORS) do
        if not colors[color] and use == "stock" and not line.whole and look(color) ~= "none" then first = { "waybill.wrong-wire", { "waybill." .. color } } end
      end
      first = first or { use == "wanted" and "waybill.no-wanted-wire" or "waybill.no-wire" }
    end
  end
  if first then return lost or first, lost ~= nil end
  local behavior = stop.entity.get_control_behavior()
  if behavior and behavior.read_from_train then return { "waybill.reads-train" }, next(line.wired.stock) ~= nil end
end

-- Why the player can't turn on this wire for a line, or nil. It would only give a warning.
function wires.blocked(stop, line, use, color)
  if wires.colors(stop, line, use)[color] then return end
  for _, other in pairs(stop.lines) do
    if use == "stock" then
      if other.whole and other.way == "request" and wires.colors(stop, other, "wanted")[color] then return { "waybill.blocked-wanted" } end
    else
      -- Lines that choose for themselves give up this wire, but they need another one.
      local stock = wires.colors(stop, other, "stock")
      if stock[color] and (other.stock or not next(stock, next(stock))) then return { "waybill.blocked-stock" } end
    end
  end
  local is = not line.trouble and state(stop, color)
  if is == "poles" or is == "broken" then return { "waybill.blocked-" .. is } end
end

local function alert(stop, on)
  if on then
    alerts.show(stop.entity, alerts.STOP, { "waybill.alert", stop.entity.backer_name, stop.trouble })
  elseif stop.alerted then
    alerts.clear(stop.entity, alerts.STOP)
  end
  stop.alerted = on or nil
end

-- Looks at the wires of a stop again.
function wires.check(stop)
  note_networks(stop)
  local found, first, lost = {}, nil, nil
  for _, line in ipairs(stop.lines) do
    local worked
    line.trouble = nil
    if kinds.has_lines(stop) then line.trouble, worked = find_trouble(stop, line, found) end
    first = first or line.trouble
    if worked then lost = lost or line.trouble end
  end
  if (lost ~= nil) ~= (stop.alerted ~= nil) then history.add(lost and "stop %s: a wire is unplugged or broken" or "stop %s: the wire is back", history.stop(stop.entity)) end
  stop.trouble = lost or first
  -- Only for wires that worked before.
  alert(stop, lost ~= nil)
end

-- An upgraded stop has another unit number.
function wires.replace_stop(stop, old)
  forget_networks(stop, old)
  note_networks(stop)
end

-- Call this when a stop is gone.
function wires.remove(stop, unit_number) forget_networks(stop, unit_number) end

-- Call this before the settings of a stop are forgotten. It stays in its networks, because trains on their way finish their trip.
function wires.forget(stop)
  if stop.entity.valid then alert(stop, false) end
end

return wires
