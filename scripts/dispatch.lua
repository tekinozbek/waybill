-- Decides for each stop if a train is sent, and says for each line why or why not. The same code does both, so
-- they always agree. The answer is kept in line.status = { kind = "fine", "coming", "paused" or "waiting", text, normal = true if it only waits for its turn }.
--   storage.providers        providers[item] = list of { stop = unit number, line = line id }, new in each round
--   storage.wire_providers   the same list for the lines that provide by wire
--   line.items               what a line that provides by wire has, as { [item] = amount }
--   storage.kept             what stations wait for in this round, as { [item] = list of { stop, colors, amount } }: how much of
--                            the stock on these wires of a provider. Buffers, which choose last, leave this alone
--   storage.buffers[index of a team] = true if it has any buffers
--   stop.patience            since when a load of this stop waits for a train that is nearly free and would be there earlier
--   stop.waiting             since when a request of this stop has waited for a train
--   stop.since               the same for each item that it wants, as { [item] = tick }. A train that is sent for it starts
--                            this again, so that all items of a stop get their turn
-- A need is one item that a stop still wants:
--   { line, item, space = how much is still to come, since, wire = true if a wire asks for it, nearly_out, smallest,
--     why = the reason why no train comes }
local kinds = require("scripts.kinds")
local networks = require("scripts.networks")
local check = require("scripts.check")
local wires = require("scripts.wires")
local trains = require("scripts.trains")
local trips = require("scripts.trips")
local errands = require("scripts.errands")
local amounts = require("scripts.amounts")
local goods = require("scripts.goods")
local util = require("util")

local dispatch = {}

local NEARLY_OUT = 1 / 4 -- of what is wanted
local ENOUGH = 1 / 2 -- of what any train could bring of an item now. With less, a load isn't this item's turn.
local MOST_TRIES = 3 -- trains whose way is checked for one stop in one round. The last one is whichever had to wait
-- longest for that, so that all of them get their turn.
local MOST_TRIPS = 3 -- for one stop in one round
local MANY = 10 -- needs. Looking at more takes long, so such a stop gets only one trip in one round.
local MOST_REASONS = 2 -- that a line by wire shows
-- A load that isn't urgent may wait for a train that is still unloading, if that gets to the provider earlier than a free
-- one. The player says how long at most, because nobody knows how long the unloading really takes.
local LONGEST_WAIT = "waybill-longest-wait" -- a setting, in seconds. With 0, nothing waits.
local WORTH_WAITING = 60 -- ticks that the nearly free train has to be earlier

function dispatch.init()
  storage.providers = storage.providers or {}
  storage.wire_providers = storage.wire_providers or {}
  storage.kept, storage.buffers = storage.kept or {}, storage.buffers or {}
end

function dispatch.find_providers()
  local providers, by_wire = {}, {}
  storage.kept, storage.buffers = {}, {}
  for unit_number, stop in pairs(storage.stops) do
    for where, tick in pairs(stop.no_way or {}) do
      if trains.is_new_way(tick) then stop.no_way[where] = nil end
    end
    if kinds.has_lines(stop) and stop.entity.valid then
      if stop.kind == "buffer" then storage.buffers[stop.entity.force.index] = true end
      for _, line in ipairs(stop.lines) do
        local entry = { stop = unit_number, line = line.id }
        if line.way == "provide" and line.whole then
          by_wire[#by_wire + 1] = entry
        elseif line.way == "provide" and line.item then
          providers[line.item] = providers[line.item] or {}
          table.insert(providers[line.item], entry)
        end
      end
    end
  end
  storage.providers, storage.wire_providers = providers, by_wire
end

local function number(amount) return util.format_number(amount) end
local function stacks(amount, item, facts) return goods.is_fluid(item) and facts.tank_stacks or math.ceil(amount / goods.stack(item)) end
-- How much of a fluid can go depends on the train, see trains.put.
local function full_stacks(amount, item)
  local stack = goods.stack(item)
  if not stack then return math.max(0, amount) end
  return math.max(0, math.floor(amount / stack) * stack)
end

local function line_of(stop, id)
  for _, line in ipairs(stop.lines) do if line.id == id then return line end end
end

-- The items that a line by wire leaves out, because another line of the stop is about them. Without this, a
-- stop could give away what it asks for. That is what a buffer is for, so there, only lines of the same way count. Gives { [item] = the way of the other line }.
local function left_out(stop, line)
  local items, mine = {}, networks.of(stop, line)
  for _, other in ipairs(stop.lines) do
    if other ~= line and not (stop.kind == "buffer" and other.way ~= line.way) and (networks.meet(mine, networks.of(stop, other)) or (line.way == "request" and other.way == "request")) then
      if other.item and not other.whole then
        items[other.item] = items[other.item] == "provide" and "provide" or other.way
      elseif line.way == "provide" and other.whole and other.way == "request" then
        for item in pairs(wires.read(stop, wires.colors(stop, other, "wanted"))) do items[item] = "request" end
      end
    end
  end
  return items
end

-- What a provide line can give of an item now. The second answer is true if its math doesn't work for this item.
local function to_give(stop, line, item)
  local stock, hold, mistake = wires.amount(stop, line, item), amounts.of(line, "hold", item)
  if mistake or not stock then return 0, mistake end
  return math.max(0, stock - hold - trips.promised(stop, line, item))
end

-- What the player reads when this is the reason. The reason with the highest step is shown, because that
-- provider is closest to sending a train.
local function reason(step, kind, ...) return { step = step, kind = kind, text = { ... } } end

-- The same, when it only has to wait for its turn. The player needn't do anything then.
local function wait_for_turn(...)
  local why = reason(6, "waiting", ...)
  why.normal = true
  return why
end

-- Without this, a train would come for the few items that an inserter holds. What has left the train may also be used up
-- already. So if a load has a smallest size, this only counts as much as the inserters at all wagons can hold.
local MOST_IN_HANDS = 400 -- for each wagon
local function is_in_hands(stop, item, space, smallest)
  if smallest and space > MOST_IN_HANDS * select(2, stop.size:gsub("[C*]", "")) then return false end
  return space <= trips.in_hands(stop, item)
end

-- What is still to come for a line where the player typed an amount. Gives a need, or the reason why there is
-- none.
local function need_of(stop, line)
  local item = line.item
  local stock, coming = wires.amount(stop, line), trips.coming(stop, line, item)
  local space = line.room - stock - coming
  if space <= 0 and stock < line.room then
    return nil, reason(0, "fine", "waybill.enough-shared", number(stock), number(line.room), number(coming))
  end
  if space <= 0 or is_in_hands(stop, item, space, true) then return nil, reason(0, "fine", "waybill.enough", number(stock), number(line.room)) end
  local stack = goods.stack(item) or 1
  if full_stacks(space, item) == 0 then return nil, reason(0, "fine", "waybill.under-a-stack", number(space), number(stack)) end
  return {
    line = line, item = item, space = full_stacks(space, item), wanted = line.room, nearly_out = stock + coming < line.room * NEARLY_OUT,
    smallest = line.smallest and math.ceil(line.smallest / stack) * stack,
  }
end

-- For an item of a line by wire where the math in a box doesn't work.
local function no_math(item, field)
  return { item = item, why = reason(8, "waiting", "waybill.math-item", { "waybill." .. field }) }
end

-- The same for a request by wire, for each item. Also gives the items that are wanted, and those that can't be
-- requested. The last answer is true if some are left to other lines.
local function needs_by_wire(stop, line)
  local needs, wanted, mistakes, skip, others = {}, {}, {}, left_out(stop, line), false
  for item, count in pairs(wires.read(stop, wires.colors(stop, line, "wanted"))) do
    local have = wires.amount(stop, line, item) + trips.coming(stop, line, item)
    local space = count - have
    if skip[item] then
      others = true
      if skip[item] == "provide" and space > 0 then
        mistakes[#mistakes + 1] = { item = item, why = reason(8, "waiting", "waybill.wire-both-ways") }
      end
    else
      wanted[item] = count
      local smallest, mistake = amounts.of(line, "smallest", item)
      if space > 0 and is_in_hands(stop, item, space, smallest) then space = 0 end
      if space > 0 and mistake then
        mistakes[#mistakes + 1] = no_math(item, "smallest")
      elseif space > 0 then
        needs[#needs + 1] = { line = line, item = item, space = space, wire = true, wanted = count, smallest = smallest,
          -- Without a smallest load, it goes at once anyway.
          nearly_out = smallest and have < count * NEARLY_OUT or nil }
      end
    end
  end
  return needs, wanted, mistakes, others
end

-- All needs of a stop, and what is known about its lines: { [line id] = { needs, wanted, mistakes, why,
-- others = true if other lines of the stop are about some of what the wire asks for } }.
local function look_at_requests(stop)
  local needs, lines = {}, {}
  for _, line in ipairs(stop.lines) do
    if line.way == "request" and not line.trouble and not check.line(stop, line) then
      local about = {}
      if line.whole then
        about.needs, about.wanted, about.mistakes, about.others = needs_by_wire(stop, line)
      else
        local need, why = need_of(stop, line)
        about.needs, about.why = { need }, why
      end
      for _, need in ipairs(about.needs) do needs[#needs + 1] = need end
      lines[line.id] = about
    end
  end
  local before, since = stop.since or {}, {}
  for _, need in ipairs(needs) do
    need.since = before[need.item] or game.tick
    since[need.item] = need.since
  end
  stop.since = since
  return needs, lines
end

-- If both read the same stock. One stop can have a stock of its own on each wire.
local function same_wires(a, colors, b, others)
  for color in pairs(a == b and colors or {}) do if others[color] then return true end end
  return wires.connected(a.entity, colors, b.entity, others)
end

-- How much of this stock stations wait for. Several stops may provide the same stock.
local function kept_from(from, line, item)
  local total, colors = 0, wires.colors(from, line, "stock")
  for _, kept in ipairs(storage.kept[item] or {}) do
    local stop = storage.stops[kept.stop]
    if stop and stop.entity.valid and same_wires(stop, kept.colors, from, colors) then total = total + kept.amount end
  end
  return total
end

-- The stations that have something for these needs: { stop, places = free places by its train limit,
-- gives = { [need] = list of { line, amount, networks, trouble, shared = true if the stop has the same stock,
-- kept = true if another station waits for it } } }. A buffer gets nothing from other buffers, or else trains could carry
-- the same goods in circles.
local function find_providers_for(stop, needs)
  local list, by_stop, trouble = {}, {}, {}
  local force, surface = stop.entity.force_index, stop.entity.surface_index
  local function add(need, entry)
    local from = storage.stops[entry.stop]
    if not from or from == stop or not kinds.has_lines(from) or not from.entity.valid then return end
    if from.entity.force_index ~= force or from.entity.surface_index ~= surface then return end
    local line = line_of(from, entry.line)
    if not line or line.way ~= "provide" then return end
    if line.whole and not (line.items and line.items[need.item]) or not line.whole and line.item ~= need.item then return end
    local theirs = networks.of(from, line)
    if not networks.meet(networks.of(stop, need.line), theirs) then return end
    if stop.kind == "buffer" and from.kind == "buffer" then
      need.buffer = from.entity.backer_name
      return
    end
    local provider = by_stop[entry.stop]
    if not provider then
      provider = { stop = from, places = trips.free_places(from.entity), held = trips.held(from.entity), idle = errands.occupant(from.entity), in_the_way = { errands.in_the_way(from.entity) }, gives = {} }
      by_stop[entry.stop], list[#list + 1] = provider, provider
    end
    provider.closed = provider.closed or trains.is_closed(from.entity)
    if trouble[line] == nil then
      trouble[line] = (line.trouble or check.line(from, line) or not from.entity.connected_rail) and true or false
    end
    provider.gives[need] = provider.gives[need] or {}
    local amount, mistake = 0, false
    local shared = wires.same_stock(from, line, stop, need.line, need.item)
    local kept = stop.kind == "buffer" and kept_from(from, line, need.item) or 0
    if not trouble[line] and not shared and not provider.closed then amount, mistake = to_give(from, line, need.item) end
    amount = math.max(0, amount - kept)
    table.insert(provider.gives[need], { line = line, networks = theirs, trouble = trouble[line] or mistake, shared = shared, kept = kept > 0, amount = amount })
  end
  for _, need in ipairs(needs) do
    for _, entry in ipairs(storage.providers[need.item] or {}) do add(need, entry) end
    for _, entry in ipairs(storage.wire_providers) do add(need, entry) end
  end
  return list
end

-- The free trains of each class, and why the others aren't free. Only trains that were free when this round
-- began count. So the stops choose in the right order, also when a train gets free in the middle of a round.
local function find_free(force)
  local free, any = trains.known_free(force.index)
  if free then return free, any end
  free, any = {}, false
  for _, class in ipairs(trains.classes()) do
    if class.force == force.index then
      any = true
      local about = { class = class, records = {} }
      for _, record in ipairs(class.records) do
        local not_free = trains.seems_not_free(record)
        if not not_free and record.since > storage.round.tick then not_free = "busy" end
        if not not_free then
          about.records[#about.records + 1] = record
        elseif not about.why or not_free == "busy" then
          about.why = { not_free, record.id }
        end
      end
      free[#free + 1] = about
    end
  end
  trains.know_free(force.index, free, any)
  return free, any
end

-- If a stop has room for all of a load that is on a train already, this gives the load for a trip there.
function dispatch.takes(stop, load, ids)
  local parts = {}
  for i, part in ipairs(load) do
    for _, line in ipairs(stop.lines) do
      if line.way == "request" and not line.trouble and (line.whole or line.item == part.item) and networks.meet(ids, networks.of(stop, line)) and not check.line(stop, line) then
        local colors = wires.colors(stop, line, "stock")
        local wanted = not line.whole and line.room or not left_out(stop, line)[part.item] and wires.read(stop, wires.colors(stop, line, "wanted"))[part.item] or 0
        if wanted - wires.amount(stop, line, part.item) - trips.coming(stop, line, part.item) >= part.amount then
          parts[i] = { item = part.item, amount = part.amount, from_wires = {}, to_wires = colors }
          break
        end
      end
    end
    if not parts[i] then return end
  end
  return parts
end

-- Why a provider can't fill one need, or nil if only a free train is missing. "shares" is "full" if this item and others fill a
-- train now, and "low" if they would when the provider has enough, see find_shares.
local function why_not(stop, need, provider, given, free, any_train, shares)
  local force, name, item = stop.entity.force, provider.stop.entity.backer_name, need.item
  if given.trouble then return reason(1, "waiting", "waybill.provider-trouble", name) end
  if provider.closed then
    local why = reason(1, "waiting", "waybill.provider-closed", name)
    why.normal = true
    return why
  end
  if given.shared then return reason(1, "waiting", "waybill.same-stock", name) end
  local function kept()
    local why = reason(5, "waiting", "waybill.kept-for-others", name)
    why.normal = true
    return why
  end
  if given.kept and given.amount == 0 then return kept() end
  if provider.held then return reason(1, "waiting", "waybill.stop-held", provider.held, name) end
  local mine, theirs = networks.of(stop, need.line), given.networks
  local serves, fits, other = false, false, nil
  local least, biggest, why = nil, 0, nil
  for _, about in ipairs(free) do
    local class = about.class
    if networks.meet(mine, theirs, class.networks) then
      serves = true
      if about.why and about.why[1] == "other-cars" then other = about.why[2] end
      if provider.fits[class] then
        local full = trains.class_capacity(class, item)
        if full > 0 then
          fits = true
          local amount = goods.is_fluid(item) and full or need.smallest or (need.wire and 1) or full
          least, biggest = math.min(least or amount, amount), math.max(biggest, full)
          if #about.records > 0 then why = "free" elseif why ~= "free" and (not why or about.why[1] == "busy") then why = about.why end
        end
      end
    end
  end
  if not any_train then return reason(2, "waiting", "waybill.no-trains-yet") end
  if not serves then return reason(2, "waiting", "waybill.no-train", networks.names(force, mine, theirs)) end
  if not fits and other then return reason(3, "waiting", "waybill.train-other-cars", other) end
  if not fits then return reason(3, "waiting", "waybill.no-fit", name) end
  if need.smallest and need.smallest > biggest then
    return reason(3, "waiting", "waybill.smallest-too-big-for-trains", number(need.smallest), number(biggest))
  end
  if need.space < least and shares ~= "full" then
    if goods.is_fluid(item) then
      if need.wanted < least then return reason(4, "waiting", "waybill.fluid-too-little", number(need.wanted), number(least)) end
      return reason(4, "fine", "waybill.fluid-room", number(need.space), number(least))
    end
    if need.wire and need.smallest > need.wanted then
      return reason(4, "waiting", "waybill.smallest-over-wanted", number(need.smallest), number(need.wanted))
    end
    if need.smallest then return reason(4, "fine", "waybill.room-smallest", number(need.space), number(need.smallest)) end
    if need.wanted < least and shares == "low" then return reason(5, "waiting", "waybill.provider-low-shared", name) end
    if need.wanted < least then
      local small = reason(4, "waiting", "waybill.less-than-full", number(need.wanted), number(least))
      -- Several items can fill a train together.
      for _, line in ipairs(stop.lines) do small.normal = small.normal or line ~= need.line and line.way == "request" end
      return small
    end
    return reason(4, "fine", "waybill.room-full", number(need.space), number(least), number(need.wanted - least))
  end
  local gives = need.wire and given.amount or full_stacks(given.amount, item)
  if gives < least and given.kept then return kept() end
  if gives < least and shares ~= "full" then return reason(5, "waiting", "waybill.provider-low", name, number(gives), number(least)) end
  if why == "free" then return end
  if why[1] == "busy" then return wait_for_turn("waybill.trains-busy") end
  if why[1] == "settling" then return wait_for_turn("waybill.train-settling", why[2]) end
  return reason(6, "waiting", trains.why_text(storage.trains[why[2]], why[1]), why[2])
end

-- What goes first in a train: small orders by wire, then what is nearly out, then the rest. While a small load
-- is on its way, the next order by wire only fills up what is left. Of each of these, what has waited longest goes first.
local function in_order(needs, small_coming)
  local groups = { {}, {}, {}, {} }
  for _, need in ipairs(needs) do
    local at_once = need.wire and not need.smallest
    table.insert(groups[at_once and (small_coming and 4 or 1) or need.nearly_out and 2 or 3], need)
  end
  -- If they are alike, what follows the player's own smallest load comes first, because it can't take less.
  local function before(a, b)
    if a.since ~= b.since then return a.since < b.since end
    if (a.smallest ~= nil) ~= (b.smallest ~= nil) then return a.smallest ~= nil end
    if (a.wire or false) ~= (b.wire or false) then return not a.wire end
    if a.line.id ~= b.line.id then return a.line.id < b.line.id end
    return a.item < b.item
  end
  local list = {}
  for _, group in ipairs(groups) do
    table.sort(group, before)
    for _, need in ipairs(group) do list[#list + 1] = need end
  end
  return list
end

-- The load that a train of this class would take from a provider, or nil if it isn't worth a trip. With "later", it is the one
-- that it could take when the provider has enough of everything.
local function make_load(stop, needs, provider, class, small_coming, later)
  local wagons, load = trains.empty_wagons(class.facts), {}
  local worth, urgent, small, used = false, false, false, 0
  for _, need in ipairs(needs) do
    local gives, given = 0, nil
    for _, one in ipairs(provider.gives[need] or {}) do
      local has = later and not one.trouble and not one.shared and need.space or one.amount
      if has > gives and networks.meet(networks.of(stop, need.line), one.networks, class.networks) then gives, given = has, one end
    end
    local amount = math.min(need.space, gives, given and trains.room(wagons, need.item) or 0)
    if not need.wire then amount = full_stacks(amount, need.item) end
    if amount > 0 and amount >= (need.smallest or 0) then
      amount = trains.put(wagons, need.item, amount)
    end
    if amount > 0 and amount >= (need.smallest or 0) then
      local part = { item = need.item, amount = amount, need = need, given = given }
      load[#load + 1] = part
      used = used + stacks(amount, need.item, class.facts)
      if need.smallest then
        worth, part.urgent = true, need.nearly_out
      elseif need.wire then
        small, part.urgent = small or not small_coming, not small_coming
      elseif need.nearly_out then
        -- A few pieces that only fill up a train aren't urgent.
        local _, wagon = trains.class_capacity(class, need.item)
        part.urgent = amount >= math.min(wagon, need.space)
      end
      urgent = urgent or part.urgent or false
      -- A few pieces that come along later, in slots that the player keeps for them, don't change that.
      worth = worth or trains.is_full(wagons, load)
      if trains.is_packed(wagons) then break end
    end
  end
  if #load == 0 then return end
  if not worth and not small then return end
  return { parts = load, urgent = urgent, small = small and not worth, used = used }
end

-- The same, but if that load isn't worth a trip, another one may be: what goes first can take the room that something
-- else needs for its smallest load. So each need that is worth a trip alone may go first. With a limit to how
-- many are tried, what comes after it could wait forever.
local function best_load(stop, needs, provider, class, small_coming)
  local load = make_load(stop, needs, provider, class, small_coming)
  if load or #needs == 1 then return load end
  for i, first in ipairs(needs) do
    local gives, full = 0, trains.class_capacity(class, first.item)
    for _, one in ipairs(provider.gives[first] or {}) do gives = math.max(gives, one.amount) end
    local least = first.smallest or full
    if i > 1 and full > 0 and full >= least and math.min(first.space, gives) >= least then
      local order = { first }
      for _, need in ipairs(needs) do if need ~= first then order[#order + 1] = need end end
      load = make_load(stop, order, provider, class, small_coming)
      if load then return load end
    end
  end
end

-- Several items can fill a train that none of them fills alone. Gives { [need] = "full" } for those that do that with what
-- this provider has now, and "low" for those that would if it had enough.
local function find_shares(stop, needs, provider, free, small_coming, loads)
  local shares = {}
  for _, about in ipairs(free) do
    if provider.fits[about.class] then
      local now = loads[about.class] or best_load(stop, needs, provider, about.class, small_coming)
      for _, part in ipairs(now and now.parts or {}) do shares[part.need] = "full" end
      local later = not now and make_load(stop, needs, provider, about.class, small_coming, true)
      for _, part in ipairs(later and not later.small and later.parts or {}) do shares[part.need] = shares[part.need] or "low" end
    end
  end
  return shares
end

-- Finds out whose turn a load is, and since when that waits. A few pieces of an item that only fill up a train aren't its
-- turn, or else it would never get more. "most" says how much of each need the best load brings. A load is always the turn of
-- at least one item. Or else a provider with a high priority and little stock could send small loads of one item forever,
-- and the others would never come.
local function find_turns(load, most)
  local best, highest = nil, 0
  load.since = math.huge
  for _, part in ipairs(load.parts) do
    local share = part.amount / most[part.need]
    part.turn = share >= ENOUGH
    if (part.urgent or not load.urgent) and share > highest then best, highest = part, share end
  end
  best.turn = true
  for _, part in ipairs(load.parts) do
    if part.turn and (part.urgent or not load.urgent) then load.since = math.min(load.since, part.need.since) end
  end
end

-- If a is the better choice: what is needed at once, then what has waited longest, then the priority of the provider, then
-- a train that is already at one of the stops, so that it needn't make room, then the bigger load, then the smaller train,
-- so that the big ones stay free for big loads. Gives nil if they are alike.
local function goes_first(a, b)
  if a.load.urgent ~= b.load.urgent then return a.load.urgent end
  if a.load.since ~= b.load.since then return a.load.since < b.load.since end
  if a.priority ~= b.priority then return a.priority > b.priority end
  if a.here ~= b.here then return a.here end
  if a.load.used ~= b.load.used then return a.load.used > b.load.used end
  if a.stacks ~= b.stacks then return a.stacks < b.stacks end
end

-- Of those, the shorter way wins. This is only the distance on the map, because a way on the track takes long to find.
local function better(a, b)
  local first = goes_first(a, b)
  if first ~= nil then return first end
  if a.distance ~= b.distance then return a.distance < b.distance end
  return a.record.id < b.record.id
end

local function waited_longer(a, b)
  if a.no_way ~= b.no_way then return a.no_way < b.no_way end
  return better(a, b)
end

-- How near a train has to be to get into a list. The trains of a class that aren't at one of the stops only differ in that, so
-- most of them don't need a closer look. Also gives since when the last choice has no way.
local function limit_of(choices, choice)
  local last = choices[MOST_TRIES]
  if not last then return math.huge, math.huge end
  choice.here = false
  local first = goes_first(choice, last)
  return first == nil and last.distance or first and math.huge or -1, last.no_way
end

-- Keeps the first few choices in this order.
local function offer(choices, choice, before)
  local place = #choices + 1
  while place > 1 and before(choice, choices[place - 1]) do place = place - 1 end
  if place > MOST_TRIES then return end
  -- Most trains aren't kept, so the caller uses the same table for all of them.
  local kept = {}
  for key, value in pairs(choice) do kept[key] = value end
  table.insert(choices, place, kept)
  choices[MOST_TRIES + 1] = nil
end

-- The choices to try now: the best ones that aren't known to have no way, and the one that waited longest.
local function to_try(best, oldest)
  local list, have = {}, {}
  for i = 1, math.min(#best, MOST_TRIES - 1) do list[i], have[best[i].record.id .. " " .. best[i].from.stop.entity.unit_number] = best[i], true end
  for _, choice in ipairs(oldest) do
    if not have[choice.record.id .. " " .. choice.from.stop.entity.unit_number] then
      list[#list + 1] = choice
      break
    end
  end
  return list
end

-- Finds the way of a train to the provider and on to the stop, once for each choice. Gives how long it is, or nil.
local function find_way(stop, choice)
  if choice.looked then return choice.way end
  choice.looked = true
  local record, provider = choice.record, choice.from
  local from, facts = provider.stop, trains.facts(record)
  local first = trains.way_to(record.train, from.entity)
  if not trains.remember_way(record, from.entity.unit_number, first ~= nil) then return end
  local key = trains.way_key(stop.entity, facts)
  provider.ways = provider.ways or {}
  if provider.ways[key] == nil then
    provider.ways[key] = trains.way_on(facts, from.entity, stop.entity) or false
    trains.remember_way(from, key, provider.ways[key] ~= false)
  end
  if not provider.ways[key] then return end
  choice.to_provider, choice.way = first, first + provider.ways[key]
  return choice.way
end

-- If the first few choices are alike, the one with the shortest way on the track goes first.
local function sort_by_way(stop, list)
  local alike = 1
  while list[alike + 1] and trains.is_new_way(list[alike + 1].no_way) and goes_first(list[1], list[alike + 1]) == nil do alike = alike + 1 end
  if alike == 1 then return end
  for i = 1, alike do find_way(stop, list[i]) end
  for i = 2, alike do
    local choice, place = list[i], i
    while place > 1 and (choice.way or math.huge) < (list[place - 1].way or math.huge) do
      list[place] = list[place - 1]
      place = place - 1
    end
    list[place] = choice
  end
end

-- If the provider still gives this part of a load. It had its own turn some ticks ago.
local function still_gives(from, part)
  local line = part.given.line
  if line.trouble or check.line(from, line) then return false end
  if line.whole and left_out(from, line)[part.item] then
    line.items[part.item] = nil
    return false
  end
  return to_give(from, line, part.item) >= part.amount
end

-- What is known about a train and a provider may be a little old, so look again before the train is sent.
local function still_good(stop, choice)
  if trains.is_closed(choice.from.stop.entity) then return false end
  local record = choice.record
  trains.look_again(record)
  errands.check_fuel(record) -- it may have used some since its own turn
  if trains.not_free(record) then return false end
  local facts, own = trains.facts(record), trains.settings(record).networks
  wires.check(choice.from.stop)
  for _, part in ipairs(choice.load.parts) do
    if not still_gives(choice.from.stop, part) then return false end
    if not networks.meet(networks.of(stop, part.need.line), part.given.networks, own) then return false end
  end
  return trains.can_take(facts, choice.load.parts) and trains.fits(facts, stop) and trains.fits(facts, choice.from.stop)
end

-- If nobody has connected a wire in the last seconds that changes what this load can be.
local function wires_are_known(stop, choice)
  local coming, from = {}, choice.from.stop
  for i, part in ipairs(choice.load.parts) do coming[i] = trips.coming(stop, part.need.line, part.item) end
  trips.count_exactly()
  for i, part in ipairs(choice.load.parts) do
    if trips.coming(stop, part.need.line, part.item) ~= coming[i] or to_give(from, part.given.line, part.item) < part.amount then return false end
  end
  return true
end

-- Finds a train that will be free within this many ticks, and would still be there earlier than the one that was chosen: it
-- unloads its last items, or it has just ended its trip and gets a new one from the next round on. Gives its id, or nil.
-- Looking for a way takes long, so this only tries the few that could be there first.
local function nearly_free(stop, choice, longest)
  local provider, train = choice.from, choice.record.train
  local most = choice.to_provider / trains.top_speed(train) - WORTH_WAITING
  if choice.load.urgent or most <= 0 then return end
  local home, goal = trains.home(choice.record), provider.stop.entity.position
  local function would_do(record)
    local own, facts = trains.settings(record).networks, trains.facts(record)
    if facts.stacks > trains.facts(choice.record).stacks or (errands.fuel(record.train) or 1) < errands.LOW then return false end
    if not (trains.fits(facts, stop) and trains.fits(facts, provider.stop) and trains.can_take(facts, choice.load.parts)) then return false end
    for _, part in ipairs(choice.load.parts) do
      if not networks.meet(networks.of(stop, part.need.line), part.given.networks, own) then return false end
    end
    local key = trains.way_key(provider.stop.entity, facts)
    local at = storage.stops[record.at]
    if not at or not at.entity.connected_rail or not trains.is_new_way(trains.no_way_since(at, key)) then return false end
    return true
  end
  local list = {}
  for id, record in pairs(storage.trains) do
    local trip, stop_at = storage.trips[id], storage.stops[record.at or 0]
    -- Most trains are on their way, or had nothing to do before.
    if stop_at and (trip and trip.stage == "unloading" or not trip and (not record.since or record.since > storage.round.tick)) and record.train.valid and stop_at.entity.valid
      and trains.home(record).force == home.force and trains.home(record).surface == home.surface then
      local left = trip and trip.to == stop_at.entity and trips.time_left(trip)
      if not trip and not trains.seems_not_free(record) and record.since > storage.round.tick and trains.is_at(record.train, storage.stops[record.at].entity) then left = 0 end
      if left and left <= longest then
        -- No track is shorter than the straight line.
        local at, speed = storage.stops[record.at], trains.top_speed(record.train)
        local x, y = at.entity.position.x - goal.x, at.entity.position.y - goal.y
        local soonest = left + math.sqrt(x * x + y * y) / speed
        if soonest < most and would_do(record) then list[#list + 1] = { id = id, at = at, left = left, speed = speed, soonest = soonest, facts = trains.facts(record) } end
      end
    end
  end
  table.sort(list, function(a, b)
    if a.soonest ~= b.soonest then return a.soonest < b.soonest end
    return a.id < b.id
  end)
  for i = 1, math.min(#list, MOST_TRIES) do
    local one = list[i]
    local way = one.at == provider.stop and 0 or trains.way_on(one.facts, one.at.entity, provider.stop.entity)
    if trains.remember_way(one.at, trains.way_key(provider.stop.entity, one.facts), way ~= nil) and one.left + way / one.speed < most then return one.id end
  end
end

-- If this load should wait a few seconds more.
local function wait_for(stop, choice)
  local longest, since = settings.global[LONGEST_WAIT].value * 60, stop.patience
  if longest == 0 then return end
  -- It waited before, but something else ended that.
  if since and game.tick > since + 2 * longest then since = nil end
  local left = (since or game.tick) + longest - game.tick
  if left <= 0 then return end
  local id = nearly_free(stop, choice, left)
  if id then stop.patience = since or game.tick end
  return id
end

-- If nobody on these networks provides the item, somebody on another network may.
local function nobody_provides(stop, need)
  if need.buffer then return reason(0, "waiting", "waybill.only-buffers", need.buffer, goods.name(need.item)) end
  local item, force = need.item, stop.entity.force
  local mine = networks.of(stop, need.line)
  if not next(mine) then return reason(0, "waiting", "waybill.nobody-provides", goods.name(item)) end
  for _, list in ipairs({ storage.providers[item] or {}, storage.wire_providers }) do
    for _, entry in ipairs(list) do
      local from = storage.stops[entry.stop]
      local line = from and from ~= stop and from.entity.valid and from.entity.force == force and from.entity.surface == stop.entity.surface and line_of(from, entry.line)
      if line and line.way == "provide" and ((not line.whole and line.item == item) or (line.whole and line.items and line.items[item])) then
        return reason(0, "waiting", "waybill.provided-elsewhere", networks.names(force, mine), goods.name(item), from.entity.backer_name, networks.names(force, networks.of(from, line)))
      end
    end
  end
  return reason(0, "waiting", "waybill.nobody-on-network", networks.names(force, mine), goods.name(item))
end

local function because(need, why)
  if why and (not need.why or why.step > need.why.step) then need.why = why end
end

-- Buffers leave as much as this need still wants, whatever it waits for. need.low and need.enough have what the providers
-- give: with too little for a train and with enough. The provider of a train that is nearly free comes first.
local function keep_for(need)
  local function keep(from, given, amount)
    if amount <= 0 then return end
    local list = storage.kept[need.item] or {}
    storage.kept[need.item] = list
    list[#list + 1] = { stop = from.entity.unit_number, colors = wires.colors(from, given.line, "stock"), amount = amount }
  end
  local rest, first = need.space, need.why and need.why.from
  for _, near in ipairs({ true, false }) do
    for _, one in ipairs(need.enough or {}) do
      if (one.provider == first) == near then
        local from, given = one.provider.stop, one.given
        local amount = math.min(rest, given.amount - kept_from(from, given.line, need.item))
        keep(from, given, amount)
        rest = rest - math.max(0, amount)
      end
    end
  end
  -- The others have too little for a train, so what is missing has to collect there. Any of them may be the first with enough.
  local seen = {}
  for _, one in ipairs(need.low or {}) do
    local from, colors, known = one.provider.stop, wires.colors(one.provider.stop, one.given.line, "stock"), false
    for _, other in ipairs(seen) do known = known or same_wires(other.from, other.colors, from, colors) end
    if not known then
      seen[#seen + 1] = { from = from, colors = colors }
      keep(from, one.given, rest)
    end
  end
end

-- Sends a train to this stop if it can, and says if it did. If not, each need knows why. With "only_keep", it sends none and
-- only makes sure that buffers leave what these needs still want.
local function send(stop, needs, only_keep)
  local entity = stop.entity
  local free, any_train = find_free(entity.force)
  local providers, best, oldest = find_providers_for(stop, needs), {}, {}
  local small_coming, places = trips.small_one_coming(stop), trips.free_places(entity)
  local order = in_order(needs, small_coming)
  -- The first part of the way has failed, or else the second.
  local function no_way(record, from, load)
    local first = trains.no_way_since(record, from.unit_number) > 0
    for _, part in ipairs(load.parts) do
      because(part.need, first and reason(7, "waiting", "waybill.no-path-to-provider", record.id, from.backer_name)
        or reason(7, "waiting", "waybill.no-path-from-provider", record.id, from.backer_name, entity.backer_name))
    end
  end
  -- An idle train that has nowhere else to go is in the way of all others.
  local idle = errands.occupant(entity)
  local function in_the_way(load, at, id, text)
    for _, part in ipairs(load.parts) do because(part.need, reason(8, "waiting", text, id, at.backer_name)) end
  end
  local here = { errands.in_the_way(entity) }
  local function blocked(record, from, load)
    for _, one in ipairs({ { entity, here }, { from.stop.entity, from.in_the_way } }) do
      local at, other = one[1], one[2]
      if other[1] and other[1] ~= record.id then
        in_the_way(load, at, other[1], other[2])
        return true
      end
    end
    return false
  end
  local held = trips.held(entity)
  local loads, most = {}, {}
  for _, provider in ipairs(providers) do
    provider.fits, loads[provider] = {}, {}
    for _, about in ipairs(free) do
      local class = about.class
      provider.fits[class] = class.surface == entity.surface.index and trains.class_fits(class, stop) and trains.class_fits(class, provider.stop)
      local load = provider.fits[class] and not provider.held and not held and not only_keep and #about.records > 0 and best_load(stop, order, provider, class, small_coming) or nil
      loads[provider][class] = load
      for _, part in ipairs(load and load.parts or {}) do most[part.need] = math.max(most[part.need] or 0, part.amount) end
    end
  end
  for _, by_class in pairs(loads) do for _, load in pairs(by_class) do find_turns(load, most) end end
  for _, provider in ipairs(providers) do
    local at, priority = provider.stop.entity.position, provider.stop.entity.train_stop_priority
    local rest = math.abs(at.x - entity.position.x) + math.abs(at.y - entity.position.y)
    local full_stop
    for _, about in ipairs(free) do
      local class = about.class
      local load = loads[provider][class]
      if load then
        local since, told = trains.no_way_since(provider.stop, trains.way_key(entity, class.facts)), false
        local choice, unit_number = { from = provider, load = load, priority = priority, stacks = class.facts.stacks }, provider.stop.entity.unit_number
        local may_block = here[1] or provider.in_the_way[1]
        local nearest = limit_of(best, choice)
        local near, latest = limit_of(oldest, choice)
        if places <= 0 then
          full_stop = entity
        elseif provider.places <= 0 then
          full_stop = full_stop or provider.stop.entity
        end
        -- With many idle trains, this runs more often than anything else.
        local x, y, heads, idle_there = at.x, at.y, class.at, provider.idle
        for _, record in ipairs(places > 0 and provider.places > 0 and about.records or {}) do
          if not (may_block and blocked(record, provider, load)) then
            local id, failed, ways = record.id, since, record.no_way
            local head = heads[id] or trains.position(class, record)
            local away_x, away_y = head.x - x, head.y - y
            local distance = (away_x < 0 and -away_x or away_x) + (away_y < 0 and -away_y or away_y) + rest
            local is_here = record == idle or record == idle_there
            if ways and ways[unit_number] and ways[unit_number] > failed then failed = ways[unit_number] end
            if is_here or failed < latest or failed == latest and distance <= near then
              choice.record, choice.distance, choice.here, choice.no_way = record, distance, is_here, failed
              offer(oldest, choice, waited_longer)
              near, latest = limit_of(oldest, choice)
            end
            if failed == 0 or trains.is_new_way(failed) then
              if is_here or distance <= nearest then
                choice.record, choice.distance, choice.here, choice.no_way = record, distance, is_here, failed
                offer(best, choice, better)
                nearest = limit_of(best, choice)
              end
            elseif not told then
              no_way(record, provider.stop.entity, load)
              told = true
            end
          end
        end
      end
    end
    local shares
    for _, need in ipairs(needs) do
      for _, given in ipairs(provider.gives[need] or {}) do
        local why = why_not(stop, need, provider, given, free, any_train)
        -- It can't fill a train alone, but maybe with others.
        if why and (why.step == 4 or why.step == 5) and #needs > 1 and not (need.smallest or need.wire or goods.is_fluid(need.item)) then
          shares = shares or find_shares(stop, order, provider, free, small_coming, loads[provider])
          if shares[need] then why = why_not(stop, need, provider, given, free, any_train, shares[need]) end
        end
        if not why then
          if full_stop then
            why = wait_for_turn("waybill.limit", full_stop.backer_name)
            why.quiet = true
          else
            why = wait_for_turn("waybill.trains-busy")
          end
        end
        -- It isn't its turn yet, whatever the trains do.
        if why.step == 6 and small_coming and need.wire and not need.smallest then why = reason(6, "fine", "waybill.small-coming") end
        because(need, why)
        local low = why.step == 5 or why.step == 4 and shares and shares[need]
        if low or why.step > 5 then
          local list = low and "low" or "enough"
          need[list] = need[list] or {}
          table.insert(need[list], { provider = provider, given = given })
        end
      end
    end
  end
  local function keep_all()
    if stop.kind == "buffer" or not storage.buffers[entity.force.index] then return end
    for _, need in ipairs(needs) do keep_for(need) end
  end
  if only_keep then return keep_all() end
  if held then
    for _, need in ipairs(needs) do
      because(need, reason(9, "waiting", "waybill.stop-held", held, entity.backer_name))
      need.why.quiet = true
    end
    keep_all()
    return false
  end

  local choices = to_try(best, oldest)
  sort_by_way(stop, choices)
  for _, choice in ipairs(choices) do
    local train, from = choice.record.train, choice.from.stop.entity
    if still_good(stop, choice) then
      local reached = find_way(stop, choice) ~= nil
      local near = reached and wait_for(stop, choice)
      if near then
        for _, part in ipairs(choice.load.parts) do
          local why = reason(7, "waiting", "waybill.train-near", near)
          why.normal, why.from = true, choice.from
          -- This is what it does now, whatever is wrong with other trains or providers.
          part.need.why = why
        end
        break
      end
      local ready = reached and wires_are_known(stop, choice)
      for _, at in ipairs(ready and { entity, from } or {}) do
        if ready and not errands.make_room(at, train.id) then
          ready = false
          in_the_way(choice.load, at, errands.in_the_way(at))
        end
      end
      if ready then
        local load = {}
        for i, part in ipairs(choice.load.parts) do
          load[i] = {
            item = part.item, amount = part.amount, line = part.given.line.id,
            from_wires = wires.colors(choice.from.stop, part.given.line, "stock"), to_wires = wires.colors(stop, part.need.line, "stock"),
          }
        end
        stop.patience = nil
        -- One tick later than now, so that it comes after what began to wait in this tick.
        for _, part in ipairs(choice.load.parts) do if part.turn then stop.since[part.item] = game.tick + 1 end end
        trips.start(train, from, entity, load, choice.load.small)
        return true
      end
      if not reached then no_way(choice.record, from, choice.load) end
    end
  end
  for _, need in ipairs(needs) do need.why = need.why or nobody_provides(stop, need) end
  keep_all()
  return false
end

local function describe(list)
  local text = { "" }
  for i = 1, math.min(#list, 3) do
    if i > 1 then text[#text + 1] = " " end
    text[#text + 1] = trips.describe(list[i])
  end
  return text
end

-- What the line says before the trips: "coming" if any of them goes on.
local function kind_of(list)
  for _, trip in ipairs(list) do if trips.state(trip) == "coming" then return "coming" end end
  return trips.state(list[1])
end

local function shown(why, list) return why and why.kind == "waiting" and not (why.quiet and #list > 0) end

-- After its last trip in a round, a stop looks at the rest in the next one. Then a need has no reason yet.
local function checking() return reason(0, "fine", "waybill.checking") end

-- For a line of a stop that gets no trains now. Those on their way still come.
local function shut_status(stop, line, shut)
  local list = trips.of(stop, line.way == "provide" and "from" or "to", function(part) return line.whole or part.item == line.item end)
  for i = #list, 1, -1 do
    if line.way == "provide" and not trips.is_loading(list[i]) then table.remove(list, i) end
  end
  if #list == 0 then return shut end
  local text = describe(list)
  text[#text + 1] = " "
  text[#text + 1] = shut.text
  return { kind = kind_of(list), text = text }
end

local function request_status(stop, line, about)
  local list = trips.of(stop, "to", function(part) return part.item == line.item end)
  local why = about.why or (about.needs[1] and about.needs[1].why)
  if #list == 0 then
    why = why or checking()
    return { kind = why.kind, text = why.text, normal = why.normal }
  end
  local text = describe(list)
  if shown(why, list) then text[#text + 1] = " " text[#text + 1] = why.text end
  return { kind = kind_of(list), text = text }
end

-- Adds the first of these reasons to a text.
local function add_reasons(text, waits)
  for i = 1, math.min(#waits, MOST_REASONS) do
    if #text > 1 then text[#text + 1] = " " end
    text[#text + 1] = { "waybill.for-item", goods.icon(waits[i].item), waits[i].why.text }
  end
  if #waits > MOST_REASONS then text[#text + 1] = { "waybill.more-waiting", #waits - MOST_REASONS } end
end

local function wire_request_status(stop, _, about)
  local list = trips.of(stop, "to", function(part) return about.wanted[part.item] ~= nil end)
  local waits, fine, unknown = {}, nil, false
  for _, mistake in ipairs(about.mistakes) do waits[#waits + 1] = mistake end
  for _, need in ipairs(about.needs) do
    unknown = unknown or not need.why
    if shown(need.why, list) then waits[#waits + 1] = need elseif need.why then fine = fine or need end
  end
  local text = #list > 0 and describe(list) or { "" }
  add_reasons(text, waits)
  if #list > 0 then return { kind = kind_of(list), text = text } end
  if #waits > 0 then
    local normal = true
    for _, wait in ipairs(waits) do normal = normal and wait.why.normal end
    return { kind = "waiting", text = text, normal = normal }
  end
  if unknown then return { kind = "fine", text = checking().text } end
  if fine then return { kind = "fine", text = { "waybill.for-item", goods.icon(fine.item), fine.why.text } } end
  local count = table_size(about.wanted)
  if count == 0 then return { kind = "fine", text = { about.others and "waybill.wire-other-lines" or "waybill.nothing-wanted" } } end
  return { kind = "fine", text = { "waybill.all-here", count } }
end

local function provide_status(stop, line)
  local list = trips.of(stop, "from", function(part) return part.line == line.id end)
  for i = #list, 1, -1 do
    if list[i].stage == "bring" or list[i].stage == "unloading" then table.remove(list, i) end
  end
  local ready, mistakes = nil, {}
  if line.whole then
    local kinds = 0
    for item in pairs(line.items) do
      local amount, mistake = to_give(stop, line, item)
      if mistake then mistakes[#mistakes + 1] = no_math(item, "hold") end
      if amount > 0 then kinds = kinds + 1 end
    end
    ready = { "waybill.ready-kinds", kinds }
  else
    ready = { "waybill.ready", number(to_give(stop, line, line.item)) }
  end
  if #list == 0 and #mistakes == 0 then return { kind = "fine", text = ready } end
  local text = describe(list)
  if #list > 0 then text[#text + 1] = " " end
  text[#text + 1] = ready
  add_reasons(text, mistakes)
  return { kind = #list > 0 and kind_of(list) or "waiting", text = text }
end

-- Looks at all lines of a stop. Gives true if that took long.
function dispatch.look(stop)
  local works = kinds.has_lines(stop)
  local has_rail = works and stop.entity.connected_rail ~= nil
  -- A circuit may turn a stop off on purpose, so that needn't be looked at.
  local shut = works and (not has_rail and { kind = "waiting", text = { "waybill.no-rail" } }
    or trains.is_closed(stop.entity) and { kind = "waiting", text = { "waybill.closed" }, normal = true }) or nil
  for _, line in ipairs(stop.lines) do
    line.status, line.items = nil, nil
    if works and line.way == "provide" and not line.trouble and not check.line(stop, line) then
      if line.whole then
        line.items = wires.read(stop, wires.colors(stop, line, "stock"))
        for item in pairs(left_out(stop, line)) do line.items[item] = nil end
      end
      line.status = shut and shut_status(stop, line, shut) or provide_status(stop, line)
    end
  end
  if not works then
    stop.waiting, stop.since = nil, nil
    return
  end

  local needs, lines = look_at_requests(stop)
  if not shut then
    local trips_left = #needs > MANY and 1 or MOST_TRIPS
    while #needs > 0 and trips_left > 0 and send(stop, needs) do
      stop.waiting, trips_left = nil, trips_left - 1
      needs, lines = look_at_requests(stop)
    end
    -- It may want even more. That has to wait for the next round, and the lines don't need a reason for that.
    if #needs > 0 and trips_left == 0 and stop.kind ~= "buffer" and storage.buffers[stop.entity.force.index] then
      send(stop, needs, true)
      for _, need in ipairs(needs) do need.why = nil end
    end
  end
  local waits = false
  for _, line in ipairs(stop.lines) do
    local about = lines[line.id]
    if about and shut then
      line.status = shut_status(stop, line, shut)
    elseif about then
      line.status = (line.whole and wire_request_status or request_status)(stop, line, about)
      for _, need in ipairs(about.needs) do waits = waits or not need.why or need.why.kind == "waiting" end
    end
  end
  stop.waiting = waits and (stop.waiting or game.tick) or nil
  return #needs > MANY
end

return dispatch
