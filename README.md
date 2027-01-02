# Waybill

Tell each train stop what it needs and what it provides. Waybill sends the trains.
You handle loading and unloading. You don't need a special combinator.

Waybill is still in development.

## Your first trip

You want to keep 50 small electric poles at your wall. You already have 20.
Here's how to ask for the other 30.

1. At the stop that provides poles, connect your chests to the stop with a red wire.
   Open the stop, click **Waybill** and set **Mode** to **Station**.
   Add a **Provide** line, pick small electric poles and select **R** for **In stock**.
2. At the wall, connect the chest with the 20 poles to the stop with a red wire.
   Set a constant combinator to 50 small electric poles. Connect it to the stop
   with a green wire.
3. Open **Waybill** at the wall and choose **Station**. Add a **Request by wire**
   line. Select **G** for **Wanted** and **R** for **In stock**.
   Leave **Smallest load** blank.
4. Check **Configuration** at both stops. Count from the stop along the track.
   Make sure the cargo wagons line up with your inserters. Set up the inserters
   to load poles at the first stop and unload them at the wall.
5. Open an empty train with a cargo wagon. Remove any regular stops from its
   schedule and click **Switch to automatic** if it's in manual mode.
   Leave **Networks** on **All**.

Waybill requests 30 poles. If the first stop can provide all 30 and the train
has enough space, it waits for at least 30 before leaving. Your inserters can
load extra poles. At the wall, the train waits until it's empty.

## Requests and provides

- **Request** — Pick an item and type the total you want under **Wanted**.
  Waybill counts what's in stock and what's already on the way.
- **Provide** — Pick an item trains can take. Set **Always keep here** to
  leave some behind.
- **Request by wire** — Set the total you want for each item on one wire.
  Use the other wire for **In stock**.
- **Provide by wire** — Trains can take the items on the **In stock** wire.

A stop can have one **Request by wire** line and one **Provide by wire** line.
Each wire can carry many items. Select both **R** and **G** for stock to add
the two counts. A negative number never means a request.

### Buffers

A station can't request and provide the same item on the same network, because trains
could carry it in circles. Set **Mode** to **Buffer** for a stop that should store items for
other stations, such as a central warehouse. It has the same lines and settings as a station.

- A buffer gets its trains after all other stations, whatever its priority is. It also
  leaves the items alone that another station is still waiting for, even if no train can get to
  that station because another one is in the way.
- Buffers never send anything to each other. If you send a train away that has loaded at a buffer,
  its cargo doesn't go to another buffer either.

One stop is enough for a warehouse. Add a **Request** and a **Provide** line for the item,
and connect all inserters to the wire points:

- The inserters that load need **Set filters**.
- The inserters that unload need **Enable/disable**, with the condition **Anything < 0**.

Without that, the inserters that unload would take the items back while a train loads.

For more traffic, build two stops and connect both to the same chests. One requests the items,
the other provides them. Set **Mode** to **Buffer** at both.

## How much does a train bring?

For amounts you type, trains bring full stacks. Leave **Smallest load** blank
to get only full trains. A train comes when its load fits at your stop and the provider has it.

For example, you want 256 stacks of iron and your train carries 240. With a blank
**Smallest load**, the next train comes when 16 stacks are left. With `120 * s`, it comes at 136.
The line shows when the next full train comes. If you want less than a full train brings, always enter a
smallest load.

With a blank **Smallest load**, a wire request can send a train for even one item.
A stop gets one small load like that at a time, and what's still missing comes later.

Items for the same stop can share a train. If one of them is worth a trip,
smaller amounts of the others can come along. An item with its own
**Smallest load** always has to meet it, even on a shared train.

You can type math in the number boxes. For example, `10 * s` means 10 stacks.
On a wire line, Waybill uses each item's own stack size.

Several items can share a wagon. From when a train is sent until it's loaded,
Waybill blocks the slots it doesn't need and sets a filter on the others,
so each item keeps its space. A slot with a crossed-out circle is blocked.
Your own filters and red bar come back afterwards.

## Fluids and quality

Click the item button of a line to pick an item or a fluid. For better items,
pick the quality there too. Each quality counts as an item of its own, so a
request for normal iron plates never brings rare ones.

A fluid always fills all fluid wagons of a train. Two fluid wagons carry 100,000,
so **Wanted** has to be at least that much, also in a wire request. A train brings one fluid at a time.
Connect your tanks to the stop with a wire, just like chests.
Fluids have no stacks, so `s` doesn't work for them.

Give fluids their own stops and trains. Waybill can't stop a pump, so a train with
both kinds of wagons may get a fluid that nobody asked for.

## What goes in which wagon?

Every place of a stop has a **wire point**. It's a small connector in the middle of
the track, below the locomotive or wagon that stands there. Connect a red or green wire
to it, and it sends:

| Where the train is | What it sends |
| --- | --- |
| Loading at a station or a buffer | What this wagon still needs, above 0 |
| Unloading at a station, a buffer or a cleanup stop | What is in this wagon, below 0 |
| At a depot or a fuel stop | What is in it, below 0. For a locomotive, that's its fuel |

So 200 means that the wagon still wants 200, and -200 means that it has 200. This is the
same at every stop.

It also sends the signal **L** for a locomotive, **C** for a cargo wagon or **F** for a
fluid wagon. Without a train, it sends nothing.

To load a wagon, connect its wire point to one of these:

- **Inserters** — Turn on **Set filters**. Use one inserter for each item, because
  an inserter that still holds one item can't load another. A full hand can load
  a few extra items. For exact amounts, set **Override hand size** to 1.
- **Requester chests** — Turn on **Set requests** and turn off **Read contents**.
  Otherwise the chest counts its own items as part of the request.

If trains also load at the same stop, connect the inserters that unload to the wire point
too. Turn on **Enable/disable** and set the condition to **Anything < 0**. Then they work only while
a train unloads.

Don't join these wires with the ones you use for **In stock**, or the stock
at the stop will be wrong.

A wagon hides its wire point, but you can still click it there with a wire in your hand.
With an empty hand, that click opens the locomotive or cargo wagon.
Wire points with wires stay when you change the mode or the configuration.
Remove the wires and the ones you don't need go away.

## Where can a train go?

Leave **Networks** on **All** unless you want to keep routes separate.
A line uses its stop's networks unless you turn on **Custom networks**.
If you pick none, you use all networks. Trains in a group share their networks.

To rename or delete networks, click the pencil button next to **Networks**.
Nothing changes until you click **Done**. If you delete the only network that
a stop, line or train uses, it switches to **All**.

Set **Priority** and **Train limit** in the **Train stop** tab. A trip takes
a place at both stops from the start. Set the limit to 0 to stop new trips. Trains
already on their way still come in.

Several stops can have the same name. Waybill always sends a train to the exact stop
that you see in the line. If a circuit turns a stop off, it gets no new trains. One that
is already on its way still comes, and waits there until the stop is on again. Your
inserters can already load or unload it.

If one stop requests several items, small orders by wire and items that are nearly out go
first. An item is nearly out when less than a quarter of what you want is there or on its way.
Otherwise, the item that has waited longest goes first, so they take turns. A train
that is sent for an item starts its wait again. That counts for each item that it brings at least half
as much of as a train could bring now. A few pieces that only fill up a train don't count.

One item always counts, also if the train brings less than half of each: the one that comes closest to
what a train could bring now. For example, 100 of 300 is closer than 200 of 1,000. If a train brings
something that is nearly out, one of those items always counts.

If several stations can provide the same item, the one with the highest priority goes first.

A train that already stands at one of the two stops goes first, because it is in the way
there. After that, the train that can bring the most goes. If several can bring the same load,
the smallest of them goes, so your big trains stay free for big loads.
Of those that are still alike, the one with the shortest way goes. Waybill first picks up to three that
are close on the map. Then it compares their way on the track, from the train to the provider and on to your stop.

If every free train is far away and a closer one is still unloading, the load can wait for that
one. It can also wait for a train that has just ended its trip there. Waybill compares how soon each of
them can be at the provider. If the idle train would be there first, it goes at once. A load waits for 25 seconds at most. To change this, go to
**Settings > Mod settings > Map** and set **Longest wait for a closer train**. With 0, nothing waits.
Small orders by wire and items that are nearly out never wait. But if a train would bring less than one
wagon of an item that is nearly out, and you want more than that, it isn't urgent.

A station also takes shorter trains, if their wagons line up with its
**Configuration**. For example, a stop for 1L 4C also takes a 1L 2C train.
If a train has locomotives at both ends, its wagons have to line up both ways.

A place with a `*` takes any cargo or fluid wagon. With inserters on one side of the track and
pumps on the other, a station for `2L 6*` takes both 2L 6C and 2L 6F trains. All wagons of a
train on these places must be the same kind, so a 2L 3C 3F train doesn't come. If you want that
train, set 2L 3C 3F. If a station provides several fluids, connect each pump to the wire point of its
wagon and turn it on only when its own fluid is above 0.

### Depots

Idle trains wait at a depot. Each depot stop holds one train of any kind, up to its
**Longest train**. You can also refuel or empty trains there. A train at a depot gets
a trip when nothing has been loaded, unloaded or refueled for 5 seconds.

Of the free depots, a train goes to those with the highest priority first. Then it picks one
near a station where trains load often, so build depots near your busy providers. The trains
spread out, so they don't all wait for the same station.

If no depot is free, an idle train stays where it unloaded. No other train is sent to
that station until it leaves. The line and the overview tell you. Build another depot
to fix it. No train is sent to a station where one stands in manual mode or can't leave,
either. For example, it may have no fuel.

### Fuel stops

A train goes to a fuel stop when a locomotive has less than a quarter of its fuel
left. It gets no new trips until it has refueled. If no fuel stop is free, it waits at a depot.
An idle train goes there earlier, when less than half is left and a depot is free for it after
that. It can still take a trip on its way there. Without a fuel stop, refuel your trains at a depot or by hand.

Put fuel and inserters at your fuel stops. A train leaves when all its fuel slots are
full, or when nothing has been added for 5 seconds and it has enough. If it doesn't get
enough fuel for 30 seconds, you get an alert. You can also keep your own interrupts for
refueling.

Every locomotive needs a locomotive place in the **Configuration** of the fuel stop.
Wagons can stand anywhere. For example, a stop for 2L also takes a 1L 1C train.

### Cleanup stops

A train unloads at a cleanup stop when it has cargo that no station takes. That can be
leftover cargo from a trip that ended early, or cargo that Waybill didn't order. Without a
cleanup stop, such a train gets no trips until you unload it. A train that is low on fuel too goes
to a fuel stop first. If none is free, it goes to a cleanup stop or a depot.

Put inserters and chests there that can take anything. For fluids, build a cleanup stop
with fluid wagons in its **Configuration**, and put pumps and tanks there. With `*` places, one
cleanup stop can take both. The train leaves
when it's empty. If nothing moves for 30 seconds, you get an alert.

If you load a train by hand, switch it to manual mode first. Otherwise it may go to a
cleanup stop.

## Blueprints and copying

Blueprints keep the Waybill settings of a stop, its wire points and the wires on
them. Networks are copied by name. If you don't have a network with that name,
Waybill makes it.

You can also copy settings from one stop to another, or networks from one
locomotive to another, with the game's own copy and paste. The other train doesn't get the trip, and
it goes on with its own. A wagon gets your own filters and red bar, also while
its train loads.

In a blueprint with parameters, the items in Waybill's lines stay as they are. Change
them after you build it.

If you remove a stop and use undo, its settings come back too. The wires on its wire
points don't.

If a stop is destroyed and your robots build it again, its settings and wires
come back. This also works for a stop that is set to **Not used**. If you upgrade a stop, it keeps
all of them, and trains on their way still come.

## When something goes wrong

A train waits until its load is complete, and at the other end until it's empty.
If nothing moves for 30 seconds, you get an alert. No other train goes to that stop
until the train moves on. You also get an alert if a train finds no way, waits at a
stop that is turned off or has run out of fuel for 30 seconds, or if it doesn't move for
2 minutes on its way, for example at a red signal.
A train in manual mode keeps its trip and waits for you, without an alert.

To end a trip, open the locomotive and click **Send it away**. A train with cargo
goes to another station that has room for all of it. If it's low on fuel, it refuels first. If no fuel
stop is free, it goes to a cleanup stop or a depot.
It can go back to the last stop of its trip after a minute, but cargo from a buffer never goes to a buffer. If no station can take it, the train goes to
a cleanup stop. Without one, it waits at a depot and gets no trips.

A train with cargo also looks for a station if you remove its stop, clear its schedule
or change its wagons during a trip. Then it may go straight back to the same stop.

If a wire is unplugged or broken, the lines that read it get no new trains, and you
get an alert. For a new wire that doesn't reach anything yet, you only get a warning
on the line.

If a locomotive or wagon on a trip is destroyed, an alert tells you what the train
carried, and the stop asks for it again.

If a train without a trip has cargo that Waybill didn't order, it goes to a cleanup stop.
Without one, it gets no trips until you unload it. The overview lists such trains. Trains with an artillery wagon get no trips.

If you set a stop to **Not used**, trains already on their way finish their trip. Its wire points work
until then.

### Report a bug

Save the game as soon as you see the problem, before you fix anything by hand. Then type
`/waybill-debug` in the chat. Waybill writes a file to the `script-output` folder of your game,
with what your stops and trains do now and what happened lately. In multiplayer, only an
admin can do this.

Open a [new issue](https://github.com/tekinozbek/waybill/issues/new). Say which stop or train it
is about, what you expected and what happened. Attach the file, and the save if you can. If
the game stopped with an error, attach `factorio-current.log` too. Issues are public. The
file contains the names and positions of your stops and trains, your networks and your list
of mods. In multiplayer, it has the stops, trains and circuit signals of all teams, so read it before you post it.
The log can show your Factorio user name.

## See what's happening

Open a stop to see which train is coming or why a line is waiting.

Open a locomotive to see its trip, its fuel and the load of each wagon.
Open a cargo wagon to see what's in it, what to load and what to unload.
The game has no window for fluid wagons, so check those at the locomotive.

The **Waybill overview** button in the shortcut bar lists everything that needs
a look, all trips, also those that wait or are paused, and your networks. Long lists start with 60 rows, and a button
shows more. Click the magnifying glass to see the train or stop on the map.
If you don't see the overview button, turn it on in the menu at the right end
of the shortcut bar.
