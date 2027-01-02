-- The command /waybill-debug. It writes all that Waybill knows to a file, for a bug report. Like the history, the file isn't
-- translated.
local history = require("scripts.history")
local trains = require("scripts.trains")
local errands = require("scripts.errands")
local goods = require("scripts.goods")

local debug_file = {}

local DEEPEST = 8 -- tables in tables
-- Windows, what has a part of its own below, and lists that only repeat something else.
local LEFT_OUT = { panels = true, history = true, stops = true, trains = true, trips = true, errands = true, own_points = true, providers = true, wire_providers = true, trips_at = true, by_network = true }
local STATES = {}
for name, state in pairs(defines.train_state) do STATES[state] = name end

-- An object of the game as text.
local function object(value)
  if not value.valid then return "gone" end
  local kind = value.object_name
  if kind == "LuaEntity" then return value.name .. " #" .. (value.unit_number or "-") end
  if kind == "LuaTrain" then return "train " .. value.id end
  if kind == "LuaForce" or kind == "LuaSurface" then return value.name end
  return kind
end

-- A copy with texts in place of the game's objects. "above" has the tables that this one is in.
local function plain(value, above, depth)
  if type(value) == "userdata" then return object(value) end
  if type(value) ~= "table" then return value end
  if above[value] or depth > DEEPEST then return "..." end
  above[value] = true
  local copy = {}
  for key, one in pairs(value) do copy[type(key) == "userdata" and object(key) or key] = plain(one, above, depth + 1) end
  above[value] = nil
  return copy
end
local function text(value) return serpent.line(plain(value, {}, 0), { comment = false, sortkeys = true }) end

local function place(entity)
  return string.format("%s [gps=%.1f,%.1f,%s] %s", entity.name, entity.position.x, entity.position.y, entity.surface.name, entity.force.name)
end

local function quality_of(signal)
  local quality = signal.quality
  if not quality then return "" end
  return "/" .. (type(quality) == "string" and quality or quality.name)
end
local function wires_of(entity)
  local list = {}
  for name, color in pairs({ red = defines.wire_connector_id.circuit_red, green = defines.wire_connector_id.circuit_green }) do
    for _, signal in ipairs(entity.get_signals(color) or {}) do
      list[#list + 1] = name .. " " .. signal.signal.name .. quality_of(signal.signal) .. "=" .. signal.count
    end
  end
  return table.concat(list, ", ")
end

local function about_stop(unit, stop)
  local entity = stop.entity
  if not entity.valid then return { unit .. " gone", "  " .. text(stop) } end
  return {
    history.stop(entity) .. " " .. place(entity),
    string.format("  limit %s, coming %d, priority %d, rail %s, closed %s", entity.trains_limit, entity.trains_count, entity.train_stop_priority, tostring(entity.connected_rail ~= nil), tostring(trains.is_closed(entity))),
    "  wires: " .. wires_of(entity),
    "  " .. text(stop),
  }
end

local function about_train(id, record)
  local train = record.train
  if not train.valid then return { "train " .. id .. " gone", "  " .. text(record) } end
  local schedule = train.get_schedule()
  return {
    "train " .. id .. " " .. trains.size(train) .. " " .. place(train.front_stock),
    string.format("  state %s, manual %s, speed %.3f, at %s, fuel %s, not free: %s", STATES[train.state] or train.state, tostring(train.manual_mode), train.speed,
      train.station and history.stop(train.station) or "no stop", tostring((errands.fuel(train))), tostring((trains.not_free(record)))),
    "  cargo: " .. text(goods.contents(train)),
    "  schedule: now " .. tostring(schedule.current) .. " " .. text(schedule.get_records() or {}),
    "  " .. text(record),
  }
end

-- All of it, as one text.
function debug_file.text()
  local lines = {}
  local function add(line) lines[#lines + 1] = line end
  local function add_all(title, list, about)
    add("")
    add("== " .. title .. " (" .. table_size(list) .. ")")
    for key, one in pairs(list) do for _, line in ipairs(about(key, one)) do add(line) end end
  end
  local function simple(key, one) return { key .. " " .. text(one) } end
  add("Waybill " .. script.active_mods.waybill .. ", tick " .. game.tick .. ", players " .. #game.players)
  add("mods: " .. text(script.active_mods))
  local own = {}
  for name, setting in pairs(settings.global) do if name:find("^waybill") then own[name] = setting.value end end
  add("settings: " .. text(own))
  add_all("Stops", storage.stops, about_stop)
  add_all("Stops that aren't used", storage.unused, about_stop)
  add_all("Trains", storage.trains, about_train)
  add_all("Trips", storage.trips, simple)
  add_all("Errands", storage.errands, simple)
  local rest = {}
  for key, one in pairs(storage) do if not LEFT_OUT[key] then rest[key] = one end end
  add_all("Other data", rest, simple)
  add_all("History", history.lines(), function(_, line) return { line } end)
  return table.concat(lines, "\n") .. "\n"
end

function debug_file.run(command)
  local player = command.player_index and game.get_player(command.player_index)
  local function say(message) if player then player.print(message) else log(message) end end
  -- The file is about all teams.
  if player and game.is_multiplayer() and not player.admin then return say({ "waybill.debug-admin" }) end
  local name = "waybill-debug-" .. game.tick .. ".txt"
  helpers.write_file(name, debug_file.text(), false, command.player_index or 0)
  say({ "waybill.debug-written", name })
end

function debug_file.register() commands.add_command("waybill-debug", { "waybill.debug-help" }, debug_file.run) end

return debug_file
