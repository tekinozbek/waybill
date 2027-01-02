#!/usr/bin/env bash
# In-game test: runs a separate copy of Factorio without a window, with its own config and write-data
# folder, so it doesn't touch your saves or a running game. It makes these runs at the same time:
#   save   sets up stops in a new map, saves it, loads it and checks them
#   trips  sends real trains on trips
#   depots sends a train to a depot and a fuel stop
#   rules  checks which train is sent with what
#   choices checks wagons with filters, trains without a way, and stops that share wires
#   points checks the wire points, with inserters that load what they say
#   goods  brings fluids with real pumps, and items of better quality
#   alerts trains that wait too long, are sent away, or are destroyed
#   copies blueprints, copy and paste, planets and teams
#   edges  a player's interrupts and trains, turns between stops, and unusual numbers on wires
#   mishaps trips that end in the middle, a player who gets in the way, and settings that change at a bad moment
#   twists small loads that hide bigger ones, stops with the same stock, ways that are cut, and changes in the middle of a trip
#   waiting idle trains at stations, and what fits at depots and fuel stops
#   parked two idle trains with one place, trains that belong to the player, and stops at both ends of a platform
#   exact  stops with the same name, and stops that are closed or turned off
#   stalled trains without fuel or stuck on the way, cargo that nobody ordered, and items in the hands of inserters
#   strays trains that a player sends somewhere else, drives by hand or leaves with cargo at a fuel stop
#   rescue what goes wrong at a bad moment: a rail that is gone, no fuel, manual mode, and upgraded wagons
#   fleet  which train gets a trip, when idle trains refuel, and where they wait
#   stores cleanup stops and buffers
#   fair   stops and trains that share something: all of them get their turn
#   waits  buffers that leave things for stations, and loads that wait for a train that is nearly free
#   shares items that fill a train together, stocks on two wires, and cargo from buffers
#   swaps  copies the settings of trains and wagons, also in the middle of a trip
#   upgrades upgraded stops, stops that are set to "Not used", and trains that get a schedule of their own
#   changes removes, renames and rebuilds things in the middle of a trip
#   speed  measures the mod with 500 stops and 300 trains
#   panel  uses the panel as a player would, on player.zip, an empty map that has a player
#   bash tests/run.sh [path/to/factorio.exe]      (SPACE_AGE=1 to also load Space Age)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(dirname "$here")"
exe="${1:-/c/Program Files/Factorio/bin/x64/factorio.exe}"
# Headless Factorio has no sound, and doesn't know this option.
audio=--disable-audio; [[ "$exe" == *.exe ]] || audio=
# Each start has a folder of its own, so two can run at the same time. It is only kept if something fails.
work="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/waybill-test-XXXXXX")" && pwd)"
case "$work/" in "$repo"/*) rmdir "$work"; echo "TMPDIR is inside the mod's folder. Use another one."; exit 1;; esac
win() { cygpath -m "$1" 2>/dev/null || echo "$1"; }
sa=false; [ "${SPACE_AGE:-0}" = 1 ] && sa=true

prepare() { # name of the run
  local dir="$work/$1"
  mkdir -p "$dir/mods/waybill" "$dir/data"
  cat > "$dir/config.ini" <<INI
[path]
read-data=__PATH__executable__/../../data
write-data=$(win "$dir/data")
INI
  (cd "$repo" && cp -r changelog.txt control.lua data.lua graphics info.json locale migrations scripts settings.lua "$dir/mods/waybill/")
  sed -i 's/"title": "Waybill (unstable)"/"title": "Waybill (unstable) (experimental)"/' "$dir/mods/waybill/info.json"
  sed -i '/^\[mod-name\]/,/^\[mod-desc/s/^waybill=Waybill (unstable)$/waybill=Waybill (unstable) (experimental)/' "$dir/mods/waybill/locale/en/locale.cfg"
  # No script can click in a window, so the test copy lets the harness reach the mod's own handlers.
  cat >> "$dir/mods/waybill/control.lua" <<'LUA'
local files = { trips = trips, panel = panel, trains = trains, networks = networks, stops = stops, check = require("scripts.check"), wires = require("scripts.wires"), points = points, away = require("scripts.away"), copies = copies, overview = require("scripts.overview"), cargo = require("scripts.cargo"), wagon_panel = require("scripts.wagon_panel"), amounts = require("scripts.amounts"), errands = errands, history = history, debug_file = debug_file, train_panel = require("scripts.train_panel") }
function files.away.forget(id) local record = storage.trains[id] record.away.avoid, record.no_way = nil, nil end
function files.away.look_at(id) files.away.look(storage.trains[id]) end
remote.add_interface("waybill-test-hook", {
  event = function(name, data)
    data.name = defines.events[name]
    script.get_event_handler(data.name)(data)
  end,
  call = function(file, name, ...) return files[file][name](...) end,
  -- Counts how often this function is called in one tick from now on. Without a name, it gives the most in any tick.
  calls = function(file, name)
    if not file then return storage.most_calls end
    local run, tick, count = files[file][name], 0, 0
    storage.most_calls = 0
    files[file][name] = function(...)
      if game.tick ~= tick then tick, count = game.tick, 0 end
      count = count + 1
      storage.most_calls = math.max(storage.most_calls, count)
      return run(...)
    end
  end,
  stop = function(entity) return stops.get(entity) end,
  dispatch = function(entity)
    storage.round.tick = game.tick
    return dispatch.look(stops.get(entity))
  end,
  points = function(entity) points.check(stops.get(entity)) end,
  unused = function(unit) return storage.unused[unit] ~= nil end,
  count = function() return table_size(storage.stops) end,
  check = function(entity, id)
    local stop = stops.get(entity)
    return files.check.line(stop, (stops.line(stop, id)))
  end,
  -- Changes a stop's settings without the panel.
  set = function(entity, values)
    local stop = stops.get(entity)
    for key, value in pairs(values) do stop[key] = value end
  end,
  typed = function(line, field, text) files.amounts.set(line, field, text) return { line[field] or "none", line.bad[field] or false } end,
  each = function(field, text, items)
    local line, list = { whole = true }, {}
    files.amounts.set(line, field, text)
    for i, item in ipairs(items) do
      local value, mistake = files.amounts.of(line, field, item)
      list[i] = mistake and "mistake" or value or "none"
    end
    return list
  end,
  connected = function(a, colors, b, others) return files.wires.connected(a, colors, b, others) end,
  look = function(entity) files.wires.check(stops.get(entity)) return stops.get(entity).trouble end,
  toggle = function(entity, id, use, color) local stop = stops.get(entity) files.wires.toggle(stop, (stops.line(stop, id)), use, color) end,
  stock = function(entity) local stop = stops.get(entity) return files.wires.amount(stop, stop.lines[1]) end,
  trip = function(train) return storage.trips[train.id] end,
  errand = function(train) return storage.errands[train.id] end,
  check_fuel = function(train) errands.check_fuel(storage.trains[train.id]) end,
  kept = function(train) return storage.kept_depots[train.id] end,
  -- As if the train had stood at its last stop for 30 seconds.
  stand = function(train)
    local trip = storage.trips[train.id]
    trip.stage = "unloading"
    trips.watch(train.id)
    trip.since = trip.since - 1800
    trips.watch(train.id)
  end,
  -- As if the player had chosen these entities for the blueprint in the hand.
  choose = function(stack, map)
    copies.setup_blueprint({ player_index = 1, stack = stack, mapping = { get = function() return map end } })
  end,
  loose = function() return #storage.loose end,
  lost = function() return table_size(storage.lost) end,
  trips = function() return table_size(storage.trips) end,
  record = function(train) return trains.sync(train) end,
  settings = function(train) local s = trains.settings(trains.sync(train)) return { networks = s.networks } end,
  share = function(a, b) return trains.settings(trains.sync(a)).networks == trains.settings(trains.sync(b)).networks end,
  setting = function(name, value) settings.global[name] = { value = value } end,
  join = function(train, ids) trains.settings(trains.sync(train)).networks = ids end,
  status = function(entity, id) return stops.line(stops.get(entity), id).status end,
  forget = function() stops.forget_missing_items() end,
  -- As when the mod that made its item was removed.
  lose_item = function(train) storage.trips[train.id].load[1].item = "waybill-no-such-item" trips.forget_missing_items() end,
  -- As when a mod with this quality was removed, just after the wagons were looked at.
  lose_quality = function(train)
    storage.trains[train.id].facts = { size = "LCCL", front = true, back = true, tank = 0, key = "gone", wagons = { { any = 0, only = { { kind = "iron-plate|=waybill-no-such-quality", count = 40 } } } } }
    mods_changed()
  end,
  groups = function() return storage.groups[game.forces.player.index] or {} end,
  queued = function(entity)
    for _, unit in pairs(storage.round.queue) do if unit == entity.unit_number then return true end end
    return false
  end,
  trips_to = function(entity)
    local count = 0
    for _, trip in pairs(storage.trips) do if trip.to == entity then count = count + 1 end end
    return count
  end,
  queue = function() return #storage.round.queue end,
  -- What is wrong with the lists of trips by stop and of stops by wire network, or nil.
  lists = function()
    local count = 0
    for way, all in pairs(storage.trips_at) do
      for unit, list in pairs(all) do
        if #list == 0 then return "an empty list" end
        for _, trip in ipairs(list) do
          count = count + 1
          if storage.trips[trip.train.valid and trip.train.id or 0] ~= trip and trip.train.valid then return "a trip that is over" end
          if trip[way .. "_unit"] ~= unit then return "a trip at the wrong stop" end
          if trip[way].valid and trip[way].unit_number ~= unit then return "another stop" end
        end
      end
    end
    if count ~= 2 * table_size(storage.trips) then return "not as many as there are trips" end
    count = 0
    for id, units in pairs(storage.by_network) do
      for unit in pairs(units) do
        local stop = storage.stops[unit] or storage.unused[unit]
        if not stop then return "a stop that is gone" end
        if id == 0 or stop.wires.red ~= id and stop.wires.green ~= id then return "a wrong network" end
        count = count + 1
      end
    end
    for _, all in pairs({ storage.stops, storage.unused }) do
      for _, stop in pairs(all) do
        local wires = stop.wires or { red = 0, green = 0 }
        count = count - (wires.red ~= 0 and 1 or 0) - (wires.green ~= 0 and wires.green ~= wires.red and 1 or 0)
      end
    end
    if count ~= 0 then return "not as many networks as the stops have" end
  end,
  -- As if the save came from a version without these lists.
  migrate = function()
    storage.trips_at, storage.by_network = nil, nil
    for _, trip in pairs(storage.trips) do trip.from_unit, trip.to_unit = nil, nil end
    for _, all in pairs({ storage.stops, storage.unused }) do for _, stop in pairs(all) do stop.wires = nil end end
    test_migration()
  end,
  home = function(train) return trains.home(storage.trains[train.id]) end,
  round_tick = function() rounds.on_tick({ tick = storage.round.tick + 61 }) end,
})
LUA
  { echo "function test_migration()"; cat "$repo/migrations/waybill-trips-by-stop.lua"; echo "end"; } >> "$dir/mods/waybill/control.lua"
  cp -r "$here/waybill-test" "$dir/mods/waybill-test"
  echo "return \"$1\"" > "$dir/mods/waybill-test/run.lua"
  cat > "$dir/mods/mod-list.json" <<JSON
{"mods":[{"name":"base","enabled":true},{"name":"quality","enabled":$sa},{"name":"recycler","enabled":$sa},
{"name":"elevated-rails","enabled":$sa},{"name":"space-age","enabled":$sa},
{"name":"waybill","enabled":true},{"name":"waybill-test","enabled":true}]}
JSON
}
factorio() { # name of the run, options
  local dir="$work/$1"; shift
  "$exe" --config "$(win "$dir/config.ini")" --mod-directory "$(win "$dir/mods")" "$@" $audio >> "$dir/log.txt" 2>&1
}
run_save() {
  prepare save
  factorio save --create "$(win "$work/save/map.zip")" &&
    factorio save --benchmark "$(win "$work/save/map.zip")" --benchmark-ticks 400
}
run_trips() {
  prepare trips
  factorio trips --create "$(win "$work/trips/map.zip")" &&
    factorio trips --benchmark "$(win "$work/trips/map.zip")" --benchmark-ticks 9000
}
run_depots() {
  prepare depots
  factorio depots --create "$(win "$work/depots/map.zip")" &&
    factorio depots --benchmark "$(win "$work/depots/map.zip")" --benchmark-ticks 8000
}
run_panel() {
  prepare panel
  factorio panel --benchmark "$(win "$here/player.zip")" --benchmark-ticks 400
}
run_changes() {
  prepare changes
  factorio changes --create "$(win "$work/changes/map.zip")" &&
    factorio changes --benchmark "$(win "$work/changes/map.zip")" --benchmark-ticks 6000
}
run_rules() {
  prepare rules
  factorio rules --create "$(win "$work/rules/map.zip")" &&
    factorio rules --benchmark "$(win "$work/rules/map.zip")" --benchmark-ticks 5100
}
run_choices() {
  prepare choices
  factorio choices --create "$(win "$work/choices/map.zip")" &&
    factorio choices --benchmark "$(win "$work/choices/map.zip")" --benchmark-ticks 4100
}
run_points() {
  prepare points
  factorio points --create "$(win "$work/points/map.zip")" &&
    factorio points --benchmark "$(win "$work/points/map.zip")" --benchmark-ticks 6600
}
run_goods() {
  prepare goods
  factorio goods --create "$(win "$work/goods/map.zip")" &&
    factorio goods --benchmark "$(win "$work/goods/map.zip")" --benchmark-ticks 8000
}
run_edges() {
  prepare edges
  factorio edges --create "$(win "$work/edges/map.zip")" &&
    factorio edges --benchmark "$(win "$work/edges/map.zip")" --benchmark-ticks 9000
}
run_copies() {
  prepare copies
  factorio copies --create "$(win "$work/copies/map.zip")" &&
    factorio copies --benchmark "$(win "$work/copies/map.zip")" --benchmark-ticks 1050
}
run_alerts() {
  prepare alerts
  factorio alerts --create "$(win "$work/alerts/map.zip")" &&
    factorio alerts --benchmark "$(win "$work/alerts/map.zip")" --benchmark-ticks 6000
}
run_mishaps() {
  prepare mishaps
  factorio mishaps --create "$(win "$work/mishaps/map.zip")" &&
    factorio mishaps --benchmark "$(win "$work/mishaps/map.zip")" --benchmark-ticks 7000
}
run_twists() {
  prepare twists
  factorio twists --create "$(win "$work/twists/map.zip")" &&
    factorio twists --benchmark "$(win "$work/twists/map.zip")" --benchmark-ticks 6000
}
run_waiting() {
  prepare waiting
  factorio waiting --create "$(win "$work/waiting/map.zip")" &&
    factorio waiting --benchmark "$(win "$work/waiting/map.zip")" --benchmark-ticks 5000
}
run_parked() {
  prepare parked
  factorio parked --create "$(win "$work/parked/map.zip")" &&
    factorio parked --benchmark "$(win "$work/parked/map.zip")" --benchmark-ticks 3000
}
run_exact() {
  prepare exact
  factorio exact --create "$(win "$work/exact/map.zip")" &&
    factorio exact --benchmark "$(win "$work/exact/map.zip")" --benchmark-ticks 6100
}
run_stalled() {
  prepare stalled
  factorio stalled --create "$(win "$work/stalled/map.zip")" &&
    factorio stalled --benchmark "$(win "$work/stalled/map.zip")" --benchmark-ticks 10000
}
run_strays() {
  prepare strays
  factorio strays --create "$(win "$work/strays/map.zip")" &&
    factorio strays --benchmark "$(win "$work/strays/map.zip")" --benchmark-ticks 6100
}
run_rescue() {
  prepare rescue
  factorio rescue --create "$(win "$work/rescue/map.zip")" &&
    factorio rescue --benchmark "$(win "$work/rescue/map.zip")" --benchmark-ticks 6100
}
run_fleet() {
  prepare fleet
  factorio fleet --create "$(win "$work/fleet/map.zip")" &&
    factorio fleet --benchmark "$(win "$work/fleet/map.zip")" --benchmark-ticks 6100
}
run_stores() {
  prepare stores
  factorio stores --create "$(win "$work/stores/map.zip")" &&
    factorio stores --benchmark "$(win "$work/stores/map.zip")" --benchmark-ticks 6100
}
run_fair() {
  prepare fair
  factorio fair --create "$(win "$work/fair/map.zip")" &&
    factorio fair --benchmark "$(win "$work/fair/map.zip")" --benchmark-ticks 6100
}
run_waits() {
  prepare waits
  factorio waits --create "$(win "$work/waits/map.zip")" &&
    factorio waits --benchmark "$(win "$work/waits/map.zip")" --benchmark-ticks 6100
}
run_shares() {
  prepare shares
  factorio shares --create "$(win "$work/shares/map.zip")" &&
    factorio shares --benchmark "$(win "$work/shares/map.zip")" --benchmark-ticks 6100
}
run_swaps() {
  prepare swaps
  factorio swaps --create "$(win "$work/swaps/map.zip")" &&
    factorio swaps --benchmark "$(win "$work/swaps/map.zip")" --benchmark-ticks 6100
}
run_upgrades() {
  prepare upgrades
  factorio upgrades --create "$(win "$work/upgrades/map.zip")" &&
    factorio upgrades --benchmark "$(win "$work/upgrades/map.zip")" --benchmark-ticks 6100
}
run_speed() {
  prepare speed
  factorio speed --create "$(win "$work/speed/map.zip")" &&
    factorio speed --benchmark "$(win "$work/speed/map.zip")" --benchmark-ticks 2800
}

all=${RUNS:-save trips depots panel changes rules choices points goods alerts copies edges mishaps twists waiting parked exact stalled strays rescue fleet stores fair waits shares swaps upgrades}
# The game can also crash after the last check.
# At most four at once, or the computer runs out of memory.
for run in $all; do
  while [ "$(jobs -rp | wc -l)" -ge 4 ]; do sleep 0.1; done
  { "run_$run" || touch "$work/$run/crashed"; } &
done
wait
# Alone, because the other runs would slow it down.
if [ -z "${RUNS:-}" ]; then
  all="$all speed"
  run_speed || touch "$work/speed/crashed"
fi

failed=0
for run in $all; do
  echo "== $run"
  out="$work/$run/data/script-output/waybill-test.txt"
  if [ -f "$out" ]; then cat "$out"; else echo "no results; see $work/$run/log.txt"; tail -40 "$work/$run/log.txt"; fi
  if [ -f "$work/$run/crashed" ]; then echo "FAIL  the game stopped with an error"; grep -A12 "Error " "$work/$run/log.txt" || true; failed=1; fi
  grep -qs "RESULT PASS $run" "$out" || failed=1
done
# A tick has 16 ms for the whole game. Only the average counts here, so single ticks can take longer.
times() { # name of the run, parts
  local run="$1" part; shift
  for part in "$@"; do
    sed -nE "s/.*SPEED $part .*[^0-9.]([0-9.]+)ms.*/\1/p" "$work/$run/log.txt" | sort -g | awk -v part=$part '
      { sum += $1; last = $1 } END {
        ok = NR > 20 && sum / NR < 10
        printf "%s  %s: %.1f ms for a tick, %.1f ms at most, in %d ticks\n", ok ? "ok  " : "FAIL", part, NR ? sum / NR : 0, last, NR
        exit !ok }' || failed=1
  done
}
if [[ " $all " == *" speed "* ]]; then times speed manual idle busy overview unload; fi
if [[ " $all " == *" panel "* ]]; then times panel window undo; fi
if [ $failed = 0 ] && [ -z "${KEEP:-}" ]; then rm -rf "$work"; else echo "The files of this test are in $work"; fi
exit $failed
