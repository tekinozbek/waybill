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

The train waits for at least 30 poles before it leaves. Your inserters can load a few
extra. At the wall, it waits until it's empty. For more trips, build a depot too, so
that the train doesn't stay in the way.

## Modes

| Mode | What it's for |
| --- | --- |
| **Station** | Requests and provides items and fluids |
| **Buffer** | Stores items for other stations |
| **Depot** | Trains wait here between trips |
| **Fuel stop** | Trains refuel here |
| **Cleanup stop** | Trains unload cargo here that no station takes |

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

You can type math in the number boxes. For example, `10 * s` means 10 stacks.

Each quality is an item of its own. A request for normal iron plates never brings rare ones.

### How much does a train bring?

- **Request**: With a blank **Smallest load**, only full trains come. For example, you want 256
  stacks of iron and your train carries 240. The next train comes when 16 stacks are left.
  With a smallest load of `120 * s`, it comes at 136. If you want less than a full train
  brings, always enter a smallest load.
- **Request by wire**: With a blank **Smallest load**, a train can come for even one item.
- **Fluids**: A train always fills all its fluid wagons, and brings one fluid at a time. Two
  fluid wagons carry 100,000, so **Wanted** has to be at least that much, also by wire.

Items for the same stop can share a train. An item with its own **Smallest load** always
has to meet it.

From when a train is sent until it's loaded, Waybill blocks the slots it doesn't need and sets
filters on the others. Your own filters and red bar come back afterwards.

### Buffers

A station can't request and provide the same item on the same network. A buffer can. Use it
for a central warehouse, for example.

- A buffer gets its trains after all stations, and leaves the items alone that a station
  is still waiting for.
- Buffers never send anything to each other.

Add a **Request** and a **Provide** line for the item, and connect all inserters to the
[wire points](#wire-points). For more traffic, build two buffers at the same chests. One requests the
items, and the other provides them.

## Wire points

Every place of a stop has a **wire point**, a small connector in the middle of the track.
Connect a red or green wire to it, and it tells you about the locomotive or wagon that stands there:

| Where the train is | What it sends |
| --- | --- |
| Loading | What this wagon still needs, above 0 |
| Unloading | What is in this wagon, below 0 |
| At a depot or a fuel stop | What is in it, below 0. For a locomotive, that's its fuel |

It also sends **L** for a locomotive, **C** for a cargo wagon or **F** for a fluid wagon.

- **Inserters that load** — Turn on **Set filters**. Use one inserter for each item, because
  an inserter that still holds one item can't load another. For exact amounts, set
  **Override hand size** to 1.
- **Inserters that unload** — If trains also load at this stop, turn on **Enable/disable** and
  set the condition to **Anything < 0**. Otherwise they take the items back out while a train loads.
- **Requester chests** — Turn on **Set requests** and turn off **Read contents**.
- **Pumps that load** — If trains can load anything else at this stop, turn on
  **Enable/disable** and set the condition to the pump's own fluid above 0. Otherwise the
  pump may fill a train that came for something else.

Don't join these wires with the ones you use for **In stock**, or the stock will be wrong.

A wagon hides its wire point, but you can still click it there with a wire in your hand.

## Which trains can come?

A train fits if its wagons line up with the **Configuration** of the stop. Shorter trains can come
too. For example, a stop for 1L 4C also takes a 1L 2C train. If a train has locomotives at both
ends, its wagons have to line up both ways. Trains with an artillery wagon get no trips.

A place with a `*` takes a cargo or a fluid wagon. All wagons of a train on these places must be
the same kind. So `2L 6*` takes 2L 6C and 2L 6F trains, but not 2L 3C 3F.

Leave **Networks** on **All** unless you want to keep routes separate. The lines of a stop use its
networks, unless you turn on **Custom networks**. Trains in a group share their networks.
To rename or delete networks, click the pencil button next to **Networks**.

Set **Priority** and **Train limit** in the **Train stop** tab. A trip takes a place at both
stops from the start. A stop that a circuit turns off gets no new trains.

## Who goes first?

- **Items at one stop** take turns. The one that has waited longest goes first. Small orders by wire
  go before that, and so do items with less than a quarter of what you want in stock or on the way.
- **Providers**: the one with the highest priority goes first.
- **Trains**: one that already stands at one of the two stops goes first. After that, it's the
  one that can bring the most, then the smallest one, then the one with the shortest way.

If a train that is still unloading should get there before an idle one, the load can wait for it, for
25 seconds at most. To change this, go to **Settings > Mod settings > Map** and set
**Longest wait for a closer train**. With 0, nothing waits.

## Depots, fuel and cleanup

### Depots

Each depot holds one train, up to its **Longest train**. Trains go to the free depots with the
highest priority first, and then to one near a busy provider. You can also refuel or empty trains there. A train
gets a trip when nothing has been loaded, unloaded or refueled for 5 seconds.

If no depot is free, an idle train stays where it unloaded, and no other train can go there.
Build another depot to fix it.

### Fuel stops

A train goes to a fuel stop when a locomotive has less than a quarter of its fuel left, and gets no
trips until it has refueled. An idle train goes there when less than half is left.
Without a fuel stop, refuel your trains at a depot or by hand.

Put fuel and inserters there. Every locomotive needs a locomotive place in the **Configuration**.
Wagons can stand anywhere.

### Cleanup stops

A train goes to a cleanup stop when it has cargo that no station takes, or that Waybill didn't
order. Without a cleanup stop, it gets no trips until you unload it.

Put inserters and chests there that can take anything. For fluids, add places for fluid wagons, pumps
and tanks.

If you load a train by hand, switch it to manual mode first. Otherwise it may go to a cleanup stop.

## Blueprints and copying

Blueprints keep the Waybill settings of a stop, its wire points and their wires. Networks are
copied by name, and Waybill makes the ones you don't have. In a blueprint with parameters, the items in
Waybill's lines stay as they are.

The game's own copy and paste works for stops, and for the networks of locomotives.

A stop keeps its settings when you upgrade it, undo its removal, or when your robots build
it again after it was destroyed. Undo doesn't bring back the wires on its wire points.

## When something goes wrong

Open a stop to see which train is coming or why a line is waiting. Open a locomotive or a cargo wagon
to see its trip and its load. The **Waybill overview** button in the shortcut bar
lists everything that needs a look, all trips and your networks.

You get an alert when:

- a train can't load, unload or refuel for 30 seconds
- a train on its way has no fuel, finds no way or waits at a stop that is turned off for 30 seconds
- a train on its way doesn't move for 2 minutes
- a locomotive or wagon on a trip is destroyed
- a wire that worked is unplugged or broken. The lines that read it get no new trains.

To end a trip, open the locomotive and click **Send it away**. A train with cargo goes to another
station that has room for all of it, or else to a cleanup stop or a depot.

If you set a stop to **Not used**, trains already on their way finish their trip.

### Report a bug

1. Save the game as soon as you see the problem, before you fix anything by hand.
2. Type `/waybill-debug` in the chat. Waybill writes a file to the `script-output` folder of your
   game. In multiplayer, only an admin can do this.
3. Open a [new issue](https://github.com/tekinozbek/waybill/issues/new). Say which stop or train it
   is about, what you expected and what happened. Attach the file, and the save if you can.
   If the game stopped with an error, attach `factorio-current.log` too.

Issues are public. The file contains the names and positions of your stops and trains, your networks
and your list of mods. In multiplayer, it has the stops, trains and circuit signals of all teams. The log can
show your Factorio user name.
