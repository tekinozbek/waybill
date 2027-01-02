local networks = require("scripts.networks")
local stops = require("scripts.stops")
local panel = require("scripts.panel")
local rounds = require("scripts.rounds")
local trains = require("scripts.trains")
local trips = require("scripts.trips")
local errands = require("scripts.errands")
local dispatch = require("scripts.dispatch")
local points = require("scripts.points")
local copies = require("scripts.copies")
local history = require("scripts.history")
local debug_file = require("scripts.debug_file")

local function init()
  history.init()
  networks.init()
  stops.init()
  copies.init()
  points.init()
  trips.init()
  errands.init()
  trains.init()
  dispatch.init()
  rounds.init()
  panel.init()
end

script.on_init(init)

local function mods_changed()
  init()
  history.add("the mods or their settings changed, Waybill is %s", script.active_mods.waybill)
  trains.forget_facts()
  stops.forget_missing_items()
  trips.forget_missing_items()
  panel.close_all()
end
script.on_configuration_changed(mods_changed)

script.on_event(defines.events.on_object_destroyed, function(event)
  if event.type ~= defines.target_type.entity then return end
  stops.remove(event.useful_id)
  trips.stop_gone()
end)

script.on_event(defines.events.on_train_created, function(event)
  local old = {}
  if event.old_train_id_1 then old[#old + 1] = event.old_train_id_1 end
  if event.old_train_id_2 then old[#old + 1] = event.old_train_id_2 end
  trips.upgraded(event.train)
  trains.created(event.train, old)
  trips.changed(event.train, old)
  errands.changed(event.train, old)
end)
script.on_event(defines.events.on_train_schedule_changed, function(event)
  trains.sync(event.train)
  trains.changed(event.train.id)
end)
script.on_event(defines.events.on_train_changed_state, function(event)
  rounds.train_changed(event.train)
end)

local DIES = { { filter = "type", type = "train-stop" }, { filter = "type", type = "locomotive" }, { filter = "type", type = "cargo-wagon" }, { filter = "type", type = "fluid-wagon" }, { filter = "type", type = "artillery-wagon" } }
script.on_event(defines.events.on_entity_died, function(event)
  if event.entity.type == "train-stop" then copies.died(event.entity) else trips.died(event.entity) end
end, DIES)
script.on_event(defines.events.on_post_entity_died, function(event)
  copies.left(event.unit_number, event.ghost)
  trips.left(event.unit_number, event.corpses[1] or event.ghost)
end, DIES)

-- Runs what may give a stop new settings, and shows them.
local function update(entity, run, ...)
  local before = #networks.all(entity.force)
  if run(...) and entity.valid then panel.draw_stop(entity, #networks.all(entity.force) ~= before) end
end

for _, name in pairs({ "on_pre_player_mined_item", "on_marked_for_deconstruction" }) do
  script.on_event(defines.events[name], function(event) copies.removed(event.entity, event.player_index) end, { { filter = "type", type = "train-stop" } })
end
script.on_event(defines.events.on_undo_applied, function(event)
  for _, entity in pairs(copies.undone(event.actions)) do panel.draw_stop(entity, true) end
end)

-- Blueprints, and copy and paste.
script.on_event(defines.events.on_player_setup_blueprint, copies.setup_blueprint)
local BUILT = {
  { filter = "type", type = "train-stop" }, { filter = "name", name = "waybill-wire-point" }, { filter = "ghost_name", name = "waybill-wire-point" },
}
for _, name in pairs({ "on_built_entity", "on_robot_built_entity", "script_raised_built", "script_raised_revive" }) do
  script.on_event(defines.events[name], function(event)
    update(event.entity, copies.built, event.entity, event.tags)
  end, BUILT)
end
script.on_event(defines.events.on_blueprint_settings_pasted, function(event)
  if event.tags then update(event.entity, copies.unpack, event.entity, event.tags.waybill) end
end)
script.on_event(defines.events.on_pre_entity_settings_pasted, function(event) copies.before_paste(event.source, event.destination) end)
script.on_event(defines.events.on_entity_settings_pasted, function(event)
  if event.destination.type == "locomotive" then
    if copies.pasted(event.source, event.destination) then panel.draw_all() end
  else
    update(event.destination, copies.pasted, event.source, event.destination)
  end
end)
script.on_event(defines.events.on_entity_cloned, function(event)
  if points.is_point(event.destination) then points.add_loose(event.destination, points.pack(event.source) ~= nil) else copies.pasted(event.source, event.destination, true) end
end, BUILT)

script.on_event(defines.events.on_entity_renamed, function(event)
  if event.entity.type ~= "train-stop" then return end
  trips.renamed(event.entity)
  errands.renamed(event.entity)
end)

script.on_event(defines.events.on_forces_merging, function(event) networks.merge(event.source, event.destination) end)
script.on_event(defines.events.on_forces_merged, function()
  trains.forget_homes()
  panel.close_all()
end)

script.on_event("waybill-open", function(event) points.open(game.get_player(event.player_index)) end)

script.on_event(defines.events.on_tick, rounds.on_tick)
panel.register()
debug_file.register()
