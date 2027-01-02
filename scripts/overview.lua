-- The overview: everything that needs a look, all trips, and the networks of the team. The button in the shortcut bar
-- opens it. storage.panels[player index] = { overview = true, most = { [part] = how many rows it shows } }
local kinds = require("scripts.kinds")
local networks = require("scripts.networks")
local check = require("scripts.check")
local parts = require("scripts.parts")
local trains = require("scripts.trains")
local trips = require("scripts.trips")
local errands = require("scripts.errands")

local overview = {}

overview.NAME = "waybill-overview"
overview.SHORTCUT = "waybill-overview"
overview.REFRESH = 120 -- ticks
local WIDTH, HEIGHT = 640, 640
local MOST = 60 -- rows of each part, until the player asks for more

local function stop_row(unit, text) return { stop = unit, text = text } end
local function train_row(id, text) return { train = id, text = text } end

-- The first thing that is wrong with a station, or nil. A request that only waits for the next free train is fine.
local function trouble_of(stop)
  if stop.trouble then return stop.trouble end
  for _, line in ipairs(stop.lines) do
    local mistake = check.line(stop, line)
    if mistake then return mistake end
  end
  for _, line in ipairs(stop.lines) do
    if line.status and line.status.kind == "waiting" and not line.status.normal then return line.status.text end
  end
end

-- What a trip is doing, and if it is paused or waits.
local function about(trip, state)
  return state == "coming" and trips.describe(trip) or { "waybill.is-" .. state, trips.describe(trip) }
end

-- Trains come first, because they stand in the way of others. Rows take the most time, so with "most", it makes only that
-- many. The second answer is how many there are in all.
function overview.problems(force, most)
  local rows, count, team = {}, 0, force.index
  -- If there is another row to make.
  local function more()
    count = count + 1
    return count <= (most or math.huge)
  end
  for id, record in pairs(storage.trains) do
    if record.train.valid and trains.home(record).force == team then
      local trip, errand = storage.trips[id], storage.errands[id]
      local state = trip and trips.state(trip)
      local text
      if trip then
        if state ~= "coming" and more() then text = about(trip, state) end
      elseif errand and (errand.late or errand.why == "no-fuel") then
        text = more() and { "waybill.is-waiting", errands.describe(id) }
      elseif record.blocks and record.blocks.valid then
        text = more() and { "waybill.in-the-way", id, record.blocks.backer_name }
      elseif record.away and not record.thirsty and not (errand and errand.kind == "cleanup") then
        text = more() and { "waybill.train-away", id }
      elseif record.free == "cargo" and (not errand or record.thirsty and errand.kind == "depot") then
        text = more() and { trains.why_text(record, "cargo"), id }
      elseif record.thirsty and not (errand and errand.kind == "fuel") then
        text = more() and { "waybill.train-low-fuel", id }
      end
      if text then rows[#rows + 1] = train_row(id, text) end
    end
  end
  for unit, stop in pairs(storage.stops) do
    if kinds.has_lines(stop) and stop.entity.valid and stop.entity.force_index == team then
      local text = trouble_of(stop)
      if text and more() then rows[#rows + 1] = stop_row(unit, { "waybill.alert", stop.entity.backer_name, text }) end
    end
  end
  return rows, count
end

function overview.trips(force, most)
  local rows, count, team = {}, 0, force.index
  for id, trip in pairs(storage.trips) do
    local record = storage.trains[id]
    if trip.train.valid and (record and trains.home(record).force or trip.train.front_stock.force_index) == team then
      count = count + 1
      if count <= (most or math.huge) then rows[#rows + 1] = train_row(id, about(trip, trips.state(trip))) end
    end
  end
  return rows, count
end

-- How many stops and trains are on each network. What is on all networks counts for each.
function overview.networks(force)
  local rows, about, team = {}, {}, force.index
  local on_all = { stops = 0, trains = 0, free = 0 }
  for _, network in ipairs(networks.all(force)) do about[network.id] = { stops = 0, trains = 0, free = 0 } end
  local function count(ids, field)
    if not next(ids) then on_all[field] = on_all[field] + 1 return end
    for id in pairs(ids) do
      local one = about[id]
      if one then one[field] = one[field] + 1 end
    end
  end
  for _, stop in pairs(storage.stops) do
    if kinds.has_lines(stop) and stop.entity.valid and stop.entity.force_index == team then
      local ids, all = {}, #stop.lines == 0 and not next(stop.networks)
      for _, line in ipairs(stop.lines) do
        local mine = networks.of(stop, line)
        all = all or not next(mine)
        for id in pairs(mine) do ids[id] = true end
      end
      if all then ids = {} elseif not next(ids) then ids = stop.networks end
      count(ids, "stops")
    end
  end
  for _, record in pairs(storage.trains) do
    if record.train.valid and trains.home(record).force == team then
      local ids = trains.settings(record).networks
      count(ids, "trains")
      if record.free == "free" then count(ids, "free") end
    end
  end
  for _, network in ipairs(networks.all(force)) do
    local one = about[network.id]
    rows[#rows + 1] = { text = { "waybill.network-users", network.name, one.stops + on_all.stops, one.trains + on_all.trains, one.free + on_all.free } }
  end
  return rows
end

-- Writes the rows into the old ones, so that the list doesn't jump while the player reads it.
local function fill(content, rows, count, most, nothing)
  content.nothing.visible = #rows == 0
  content.nothing.caption = nothing
  local list, shown = content.rows, math.min(#rows, most)
  local old = list.children -- the game makes a new list each time it is asked
  for i = 1, shown do
    local row, about = old[i], rows[i]
    if not row then
      row = list.add({ type = "flow" })
      row.style.vertical_align = "center"
      row.add({ type = "sprite-button", name = "show", style = "tool_button", sprite = "utility/search_icon", tooltip = { "waybill.show-tip" } }).style.size = 24
      parts.text(row, "says", WIDTH - 60)
    end
    row.show.visible = about.stop ~= nil or about.train ~= nil
    row.show.tags = { waybill = "show", stop = about.stop, train = about.train }
    row.says.caption = about.text
  end
  for i = #old, shown + 1, -1 do old[i].destroy() end
  content.more.visible = count > most
  content.more.caption = { "waybill.more-rows", math.min(MOST, count - most) }
end

function overview.refresh(player)
  local frame = player.gui.screen[overview.NAME]
  if not frame then return end
  local list, force, most = frame.list, player.force, storage.panels[player.index].most or {}
  local problems, problem_count = overview.problems(force, most.problems or MOST)
  local going, trip_count = overview.trips(force, most.trips or MOST)
  local all = overview.networks(force)
  list["problems-header"].title.caption = { "waybill.needs-a-look", problem_count }
  list["trips-header"].title.caption = { "waybill.trips-now", trip_count }
  fill(list.problems, problems, problem_count, most.problems or MOST, { "waybill.no-problems" })
  fill(list.trips, going, trip_count, most.trips or MOST, { "waybill.no-trips" })
  fill(list.networks, all, #all, most.networks or MOST, { "waybill.no-networks" })
end

function overview.close(player)
  local frame = player.gui.screen[overview.NAME]
  if frame then frame.destroy() end
  player.set_shortcut_toggled(overview.SHORTCUT, false)
end

function overview.draw(player)
  local open = storage.panels[player.index]
  if not (open and open.overview) then return overview.close(player) end
  if player.gui.screen[overview.NAME] then return overview.refresh(player) end
  local frame = player.gui.screen.add({ type = "frame", name = overview.NAME, direction = "vertical" })
  parts.title(frame, { "waybill.title" }, frame)
  local list = frame.add({ type = "scroll-pane", name = "list", horizontal_scroll_policy = "never", style = "naked_scroll_pane" })
  list.style.width = WIDTH
  list.style.maximal_height = math.min(HEIGHT, player.display_resolution.height / player.display_scale - 100)
  for _, name in ipairs({ "problems", "trips", "networks" }) do
    local content = parts.section(list, name, name == "networks" and { "waybill.networks" } or "")
    parts.text(content, "nothing", WIDTH - 40)
    content.add({ type = "flow", name = "rows", direction = "vertical" })
    content.add({ type = "button", name = "more", tags = { waybill = "more", part = name } })
  end
  frame.auto_center = true
  player.set_shortcut_toggled(overview.SHORTCUT, true)
  overview.refresh(player)
  return frame
end

function overview.more(player, part)
  local open = storage.panels[player.index]
  open.most = open.most or {}
  open.most[part] = (open.most[part] or MOST) + MOST
  overview.refresh(player)
end

-- Shows a stop or a train on the map.
function overview.show(player, tag)
  local stop, record = tag.stop and storage.stops[tag.stop], tag.train and storage.trains[tag.train]
  local entity = stop and stop.entity or record and record.train.valid and record.train.front_stock
  if not (entity and entity.valid and entity.force == player.force) then return end
  player.opened = nil
  player.centered_on = entity
end

return overview
