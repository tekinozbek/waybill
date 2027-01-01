-- The panel next to the window of a train. storage.panels[player index] = { train = a locomotive, new, manage,
--   shown = what was drawn, see parts_of }
local networks = require("scripts.networks")
local network_row = require("scripts.network_row")
local parts = require("scripts.parts")
local stops = require("scripts.stops")
local trains = require("scripts.trains")
local trips = require("scripts.trips")
local errands = require("scripts.errands")
local away = require("scripts.away")
local cargo = require("scripts.cargo")

local train_panel = {}

train_panel.NAME = "waybill-train"
local WIDTH = 340
-- The window of a train is a map with its settings at the left. A panel that is attached to it covers the
-- train in the middle, so this one is a window of its own, right of the settings.
local PLACE = { x = 460, y = 48 }

local function tags(action, value) return { waybill = action, value = value } end

-- What the train does now, or why it gets no trips.
function train_panel.status(record)
  local trip = storage.trips[record.train.id]
  if trip then return trips.state(trip) == "coming" and trips.describe(trip) or { "waybill.is-" .. trips.state(trip), trips.describe(trip) } end
  local errand = errands.describe(record.train.id)
  if errand then return errand end
  local why = trains.not_free(record)
  if why == "away" and record.thirsty then why = "low-fuel" end
  if why then return { "waybill.train-" .. why, record.train.id } end
  return { record.stuck and "waybill.train-stuck" or "waybill.train-free" }
end

local STEPS = { done = "[color=150,150,150]", now = "[font=default-bold]", next = "" }
local ENDS = { done = "[/color]", now = "[/font]", next = "" }

-- The trip, the load of each wagon and the fuel.
local function fill(body, record)
  local train = record.train
  body.now.status.caption = train_panel.status(record)
  body.now.automatic.visible = train.manual_mode
  body.now["send-away"].visible = train_panel.may_send_away(record)
  local trip, text = storage.trips[train.id], { "" }
  for i, step in ipairs(trip and trips.steps(trip) or {}) do
    text[#text + 1] = (i > 1 and "\n" or "") .. STEPS[step.state] .. i .. ". "
    text[#text + 1] = step.text
    text[#text + 1] = ENDS[step.state]
  end
  body.now.steps.caption, body.now.steps.visible = text, trip ~= nil
  -- The steps say enough while the trip goes on.
  body.now.status.visible = trip == nil or trips.state(trip) ~= "coming"
  local fuel = errands.fuel(train)
  body.now.fuel.caption, body.now.fuel.visible = { "waybill.fuel", math.floor((fuel or 0) * 100) }, fuel ~= nil
  for i, wagon in ipairs(cargo.wagons(train)) do
    local row = body.load.rows["wagon-" .. i]
    if row then row.caption = cargo.text(wagon) end
  end
end

local function record_of(open)
  return open.train.valid and open.train.train and trains.sync(open.train.train) or nil
end

-- The player can end any trip.
function train_panel.may_send_away(record) return storage.trips[record.train.id] ~= nil end

-- Everything in the panel that only changes when it is drawn again, as text: the train, its group and its networks.
local function parts_of(record)
  local ids = {}
  for id in pairs(trains.settings(record).networks) do ids[#ids + 1] = id end
  table.sort(ids)
  return table.concat({ record.train.id, trains.size(record.train), trains.group_size(record), table.concat(ids, " "), record.group or "" }, "|")
end

function train_panel.refresh(player)
  local frame, open = player.gui.screen[train_panel.NAME], storage.panels[player.index]
  local record = frame and record_of(open)
  if record and open.shown ~= parts_of(record) then
    train_panel.draw(player)
  elseif record then
    fill(frame.body, record)
  end
end

function train_panel.draw(player)
  local old = player.gui.screen[train_panel.NAME]
  local place = old and old.location -- the player may have moved it
  if old then old.destroy() end
  local open = storage.panels[player.index]
  local record = open and open.train and record_of(open)
  if not record then return end
  open.shown = parts_of(record)
  local frame = player.gui.screen.add({ type = "frame", name = train_panel.NAME, caption = { "waybill.title" }, direction = "vertical" })
  frame.location = place or { PLACE.x * player.display_scale, PLACE.y * player.display_scale }
  local body = frame.add({ type = "frame", name = "body", style = "inside_shallow_frame", direction = "vertical" })
  local now = parts.section(body, "now", { "waybill.train", record.train.id, stops.size_text(trains.size(record.train)) })
  parts.text(now, "status", WIDTH)
  parts.text(now, "steps", WIDTH)
  now.add({ type = "label", name = "fuel", tooltip = { "waybill.fuel-tip" } })
  -- The game puts a train without stops in manual mode, so this is easy to miss.
  now.add({ type = "button", name = "automatic", caption = { "waybill.automatic" }, tags = tags("automatic") })
  now.add({ type = "button", name = "send-away", caption = { "waybill.send-away" }, tooltip = { "waybill.send-away-tip" }, tags = tags("send-away") })
  local wagons = cargo.wagons(record.train)
  if #wagons > 0 then
    local rows = parts.section(body, "load", { "waybill.load" }, { "waybill.load-tip" }).add({ type = "table", name = "rows", column_count = 2 })
    rows.style.horizontal_spacing = 12
    for i = 1, #wagons do
      rows.add({ type = "label", caption = { "waybill.wagon-number", i } })
      parts.text(rows, "wagon-" .. i, WIDTH - 80)
    end
  end
  fill(body, record)
  local force, ids = open.train.force, trains.settings(record).networks
  local nets, header = parts.section(body, "nets", { "waybill.networks" })
  network_row.add(nets, force, ids, "train", open, tags, WIDTH, header)
  parts.text(nets, "serves", WIDTH, { next(ids) and "waybill.serves" or "waybill.serves-all", networks.names(force, ids) })
  if record.group then
    parts.text(nets, "group", WIDTH, { "waybill.train-group", trains.group_size(record), record.group })
  else
    parts.text(nets, "group", WIDTH, { "waybill.train-no-group" })
  end
end

-- Does what the player asked for.
function train_panel.act(open, element, tag)
  local action, record = network_row.actions[tag.waybill], record_of(open)
  if tag.waybill == "automatic" and record then record.train.manual_mode = false end
  if tag.waybill == "send-away" and record then away.send(record.train.id) end
  if action and record then return action(open.train.force, trains.settings(record), element, open, tag.value) end
end

return train_panel
