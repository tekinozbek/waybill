# Waybill

A Factorio mod for train logistics on normal train stops.

The rules, Factorio notes and release steps shared by all mods are in `../AGENTS.md`. Read that file too.

## Design rules

These were decided with the owner. Don't change them without asking.

- No special combinator. Everything is set on the normal train stop.
- Stock comes only from a wire. The mod never looks for chests.
- A negative number on a wire never means "request".
- Loading and unloading are the player's job. The mod says what to load, and blocks the wagon slots
  that the load doesn't need. It also reserves each open slot for its item with a filter, until the load is
  complete. The player's own filters and bar come back then. It doesn't control or check inserters, and doesn't correct amounts.
- Every place of every stop has a wire point, without a setting. It is a connector in the style of the game, in the
  middle of the track and of that place, without a number. Trains hide it, and it never shows on top of them. The
  game draws its wires, and they run above the train. It belongs to the stop, not to the wagon.
- A wire point sends the kind of car as a virtual signal (L, C or F), so nothing takes it for an item. With that, it
  sends what its own wagon still needs while a train loads, and what is in the car while a train unloads and at depots,
  fuel stops and cleanup stops. What a car wants is above zero and what it has is below zero, at every
  kind of stop. So inserters with filters and requester chests only load, and "Anything < 0" means that a train unloads.
  It never sends both, because they would add up. Without a train it sends nothing. It never sends a
  hand size or anything else that controls the loading.
- A depot has only a length. A train there gets no trip until nothing went in or out for 5 seconds.
- At a fuel stop, every locomotive needs a locomotive place. Wagons can stand anywhere.
- Idle trains wait only at depots. A station has no setting for that. If no depot is free, a train stays where it unloaded,
  and no other train is sent there until it leaves. It goes first if it can do the trip itself.
- The priority of a depot counts first. After that, idle trains wait near the providers that were used most in the last
  10 minutes or so, shared out by how many trains wait for each of them. A train that waits at a depot isn't moved.
- Waybill never moves a train in manual mode, with a schedule of its own, or without wagons. Trains with other wagons,
  such as artillery wagons, get no trips either.
- A train goes to the exact stop of its trip, also if others have the same name. It waits at the rail before the stop, and
  the stop has the highest priority and no limit only for the moment when the game chooses (`trains.enter`).
- A stop that is turned off by a circuit gets no new trains. One on its way still comes
  and waits at the platform, where inserters can already work on it.
- A train with less than a quarter of its fuel gets no trip, even without a fuel stop. The distance doesn't count.
- An idle train with less than half of its fuel goes to a free fuel stop, if it can go on to a depot from there. It still gets
  trips on its way there. Trains that are low on fuel come first at the fuel stops that they can use. It keeps the depot
  until it goes there, or else two trains could wait for each other.
- The items that one stop requests take turns. Of equally urgent loads, the one with the item that has waited longest goes
  first, before the priority of the provider and the size of the load. Within a train, that item is loaded first too. A
  load is only an item's turn if it brings at least half of what the best load could bring of it now. It is always the
  turn of at least one: the one with the highest share of what the best load could bring, among the urgent ones if there are
  any. Or else a provider with a high priority and little stock
  could send small loads of one item forever, and the others would never come.
- A load waits for a train that is nearly free only if that one should be at the provider earlier than the idle one. A map
  setting says how long at most, with 25 seconds as its default, and 0 turns it off. Urgent loads never wait.
- A wire point with a wire is never removed because a setting changed.
- A fluid always fills all fluid wagons of a train, because a pump doesn't stop before a wagon is full. A train
  carries one fluid at most.
- A * place takes a cargo or a fluid wagon, but all wagons of a train on such places must be the same kind. Or else a
  pump could fill a train that came for items. Artillery wagons stay out: such trains get no trips.
- Wagons can always be mixed. There is no setting for it.
- A train that can't load or unload waits, and never gives up. The player gets an alert after 30 seconds,
  and no other train goes to that stop until the train moves on. The player can send it away.
  On its way, it also gets one after 30 seconds without a way, without fuel or at a stop
  that is turned off, and after 2 minutes without moving.
- A train in manual mode keeps its trip, without a time limit or an alert.
- A train that still has cargo after its trip goes to another station that has room for all of it, or else to a
  cleanup stop, or else to a depot. It gets no trips until it's empty. If it's low on fuel, it goes to a fuel stop, a
  cleanup stop or a depot, in this order, and to another station only after it has refueled.
- An automatic train with cargo that nobody ordered goes to a cleanup stop. Without one, Waybill leaves it where it is,
  unless it's low on fuel: then it goes to a fuel stop, a cleanup stop or a depot, in this order. It
  never goes to a station, because the player may have loaded it for something else.
- A cleanup stop takes any cargo. It has a Configuration like a station, and no lines.
- Requests from a wire go at once, for any amount. A stop gets one small load for its wire at a time.
- Amounts that the player types bring full trains, or at least the smallest load that the player types. There are no exceptions
  for a stop that is nearly out: that only changes who goes first. Several items can fill a train together.
- A station that requests and provides the same item on the same network is a mistake, unless it is a buffer. That is a
  mode of its own, with the lines and settings of a station. Buffers choose their trains last, leave what another station waits for, and never supply
  each other. That counts for all that a station still wants, also if a train is in its way, and once for a stock that
  several stops provide. Items that fill a train only together are kept too. Cargo that comes from a buffer never goes to
  another one, also after its trip has ended early.
- Settings that are copied from a train or wagon never have what Waybill added for a trip: no temporary stops, no blocked
  slots. What the other one does goes on.
- A stop that is upgraded is still the same stop, with its settings, wire points, trips and errands.
- A player's own stop in the schedule ends any errand, also at a fuel stop or a cleanup stop.
- The mod follows the priority and the train limit in the game's own train stop window.
- Everything is on all networks until the player limits it. No network means all, never none.
- Trains in a train group share their networks. The lines of a stop follow the networks of the stop,
  unless a line has its own.
- The Waybill window of a stop has the size and place of the game's own window, with the same two tabs on
  top. The tabs have no other text next to them.
- A wire problem is shown in the box of its line. If all lines have the same one, it is shown once above them.
- Each line says which wires it reads. The signal is always the item itself. A stop has no wire settings of
  its own, and at most one request and one provide by wire.
- Changing the mode of a stop never deletes settings, also not "Not used".
- All settings of a line are always visible, each on its own row. A box that would only give a warning is
  turned off.
- Two stops share the stock of an item only if their lines for that item read the same wire.
- The networks of a line replace those of its stop. They are never added to them.
- Number boxes accept math, with `s` for the stack size of the item, or of each item in a line by wire.
- Names of networks change only when the player presses Done.
- Every line says in one sentence what is happening, or why no train comes. The code that decides also
  gives the reason, so the two can't disagree.

## Code

- `scripts/networks.lua`: the networks of each team.
- `scripts/stops.lua`: the settings of each stop.
- `scripts/check.lua`: finds mistakes in the lines of a stop.
- `scripts/wires.lua`: reads the wires of a stop, and finds broken ones.
- `scripts/rounds.lua`: looks at all stops and trains, a few on each tick.
- `scripts/trains.lua`: which networks a train serves, where it fits, and how much it can carry.
- `scripts/dispatch.lua`: decides if a line gets a train, and says why.
- `scripts/trips.lua`: sends a train on a trip, and follows it.
- `scripts/points.lua`: the wire points in the track.
- `scripts/away.lua`: finds another station for trains that still have cargo.
- `scripts/alerts.lua`: shows and clears alerts.
- `scripts/errands.lua`: sends trains to fuel stops, cleanup stops and depots.
- `scripts/goods.lua`: what trains carry: items, items of better quality and fluids.
- `scripts/amounts.lua`: works out the math in the number boxes.
- `scripts/kinds.lua`: the modes of a stop.
- `scripts/history.lua`: remembers the last 1,000 events, for bug reports.
- `scripts/debug_file.lua`: the command `/waybill-debug`, which writes all that Waybill knows to a file.
- `settings.lua`: the map setting for the longest wait.
- `data.lua`: the look of the two tabs, the picture of a `*` place, and the wire point.
- `scripts/panel.lua`: the window for a train stop, and the tabs on the game's window.
- `scripts/parts.lua`: headers, tabs and texts that the windows share.
- `scripts/train_panel.lua`: the panel next to the train window.
- `scripts/wagon_panel.lua`: the panel next to the window of a cargo wagon.
- `scripts/cargo.lua`: what each wagon has, should pick up and should give away, for both panels.
- `scripts/copies.lua`: the settings of stops in blueprints, with copy and paste, and for destroyed stops.
- `scripts/overview.lua`: the overview window.
- `scripts/network_row.lua`: the row of network buttons that both use, and the window to rename networks.

To save time in each tick, the storage has lists that repeat other data: the trips from and to each stop (`storage.trips_at`), and
the stops of each wire network (`storage.by_network`). Only `add_trip` and `remove_trip` in `scripts/trips.lua` may begin or end a
trip. A new wire may be missing from the networks for up to a round, so they are looked up again before a train is sent. All
test runs check both lists every 50 ticks.

If a change needs new data in the storage, add a migration that fills it. Test packages keep their version, so the game doesn't
call `on_configuration_changed` for them.

## Testing

`bash tests/run.sh` tests the mod in the real game, without a window and without touching your own
saves, mods or settings. Run it after every change to the code. Put `SPACE_AGE=1` in front of the
command to load Space Age too.

It makes several runs at the same time. One sets up stops in a new map, saves it, and checks them after
loading. One sends real trains on trips, on tracks that `tests/waybill-test/trips.lua` builds. One sends
a train to a depot and a fuel stop. One checks which train is sent with what
(`tests/waybill-test/rules.lua`): wires, mixed loads, priority and train limits. One checks what is left out
of a choice (`tests/waybill-test/choices.lua`): wagon filters, trains without a way, and stops that share wires. One checks the wire points
(`tests/waybill-test/points.lua`), with inserters that load what the points say. One brings fluids with real pumps, and items of better
quality (`tests/waybill-test/goods.lua`). One checks trains that wait too long, are sent away or are destroyed
(`tests/waybill-test/alerts.lua`). One removes, renames and rebuilds things in the middle of a trip
(`tests/waybill-test/changes.lua`). One ends trips in the middle, changes settings at a bad moment, and has a
player who gets in the way (`tests/waybill-test/mishaps.lua`). One checks small loads that hide bigger ones, stops with the
same stock, ways that are cut, and changes in the middle of a trip (`tests/waybill-test/twists.lua`). One checks idle trains
without a free depot, and trains that are served at a depot (`tests/waybill-test/waiting.lua`). One checks trains that belong to the player, and two
trains with one depot (`tests/waybill-test/parked.lua`). One checks stops with the same name and stops that are
turned off (`tests/waybill-test/exact.lua`), and one checks trains that have no fuel or are stuck
(`tests/waybill-test/stalled.lua`). One checks trains that a player sends somewhere
else or drives by hand (`tests/waybill-test/strays.lua`). One checks what goes wrong at a bad moment, such as a rail
that is gone, no fuel or an upgraded wagon (`tests/waybill-test/rescue.lua`). One checks how trains are used well: which
train goes, when idle trains refuel and where they wait. One checks cleanup stops and buffers. One checks stops and trains that share something, such as a
provider, a depot or a fuel stop. One checks buffers that leave things for stations, and loads that wait for a train that is
nearly free. One checks items that only fill a train together, cargo from buffers, and wires, teams and older saves that change what
Waybill remembers (all five in `tests/waybill-test/fleet.lua`). Two check copied trains, wagons and blueprints, and stops that are
upgraded or set to "Not used" (`tests/waybill-test/swaps.lua`). One checks blueprints, copy and paste, and stops that are destroyed and
built again (`tests/waybill-test/copies.lua`). One checks a player's own interrupts and trains, turns between stops, and unusual numbers
on wires (`tests/waybill-test/edges.lua`). One uses the panels as a player would, on `tests/player.zip`, an empty
map that has one. It also measures the overview with 300 rows. After the other tests, the speed test
(`tests/waybill-test/speed.lua`) runs with 500 stops and 300 trains. It checks manual trains, idle trains, trains on trips,
the open overview, and loads that could wait for any of 88 trains that unload, separately. Each part needs more than 20 samples and an average below 10 ms per tick to pass. `RUNS="panel changes"` in front of the
command makes only these runs.
