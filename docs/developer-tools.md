# Developer tools

The app binary is also a command-line tool: a self-test that drives whole services, an offscreen renderer, a
dump of every display page and Train Systems pane, a description of every line, a sheet of every poster, the
start panel drawn for each line, a service run against a real control centre, scripted snapshots of the real
windows, and the app-icon generator. This
page lists every option as the code reads it. How the app itself is put together is in
[architecture](architecture.md).

Build the Release configuration first, from the repository root (see [Run it](../README.md#run-it)):

```sh
xcodebuild -project Cabine.xcodeproj -scheme Cabine -configuration Release -derivedDataPath build/DerivedData build
APP=build/DerivedData/Build/Products/Release/Cabine.app/Contents/MacOS/Cabine
```

The examples below use `$APP`.

## How a mode is chosen

`Launcher.main()` in [`App/CabineApp.swift`](../Cabine/App/CabineApp.swift) looks at the arguments before
SwiftUI starts, and line-buffers standard output so that a report reads well through a pipe. If any of
`--capture`, `--selftest`, `--pages`, `--panels`, `--lines`, `--adverts`, `--pcc-test` or `--make-icon` is
present it calls `Headless.run` and exits with the status that returns: no window on the screen, no menu bar
and no sound engine. A flag that is not in that list starts the app itself. `Headless.run` then picks one:

1. `--make-icon <directory>` draws the app icon.
2. `--pages <directory>` dumps the display pages and Train Systems panes.
3. `--lines` describes the lines, or with `--export <directory>` writes each out as a control centre is
   told of it.
4. `--pcc-test` runs a service against a control centre.
5. `--adverts <directory>` draws the posters. None of these five needs the GPU.
6. Otherwise it creates a Metal device, the `Renderer` and the `Game`, then runs `--capture` if it is
   present, `--panels` if that is, and the self-test if neither.

`--line <id>` says which line a tool works on: `21`, `1`, `4`, `6`, `11` or `14` ([lines.md](lines.md)).
Without it the line is Ligne 21, whatever the app's own start panel was last left on; an id that is not in
the catalogue gives Ligne 21 too, except for `--lines`, which says so.

`--seed <number>` says what the posters in the stations are drawn from ([world.md](world.md#posters)), and
in a capture the people on the platforms ([world.md](world.md#people)). The tools use 1 unless told
otherwise, so that the same command always gives the same picture; the app itself draws the posters afresh
each time a line is loaded, and the people with each service.

An option may appear anywhere, and its value is the argument after it. `--make-icon`, `--pages`, `--panels`,
`--adverts`, `--export` or `--capture` with nothing after it, or followed by another option, says what it
needs on standard error and exits with status 64 before anything is built.

`--ui-snapshot` is not one of these: the app starts as usual, and `RootView` hands over to `UISnapshot` once
the game has loaded.

| Exit status | Meaning |
| --- | --- |
| 0 | Success |
| 1 | The self-test failed, the page dump, the posters or the panels were incomplete, a line or the icon could not be written, or the service against a control centre failed |
| 2 | No Metal device |
| 3 | The renderer could not be set up (the error is printed on standard error) |
| 4 | `--capture`: the offscreen render target could not be created |
| 5 | `--capture`: the PNG could not be written |
| 64 | `--capture` without a file name; `--pages`, `--panels`, `--adverts`, `--export` or `--make-icon` without a directory; `--lines --line` with a line that does not exist |

`--ui-snapshot` always quits normally; look at the image it wrote.

## Self-test

```sh
$APP --selftest              # a report, then SELFTEST PASSED or SELFTEST FAILED (n)
$APP --selftest --verbose    # also every message the services raise, and every stop
$APP --selftest --line 4     # the whole of it on ligne 4 instead of Ligne 21
```

`Headless.selfTest` runs eighteen groups of checks in order and counts failed checks. The last line is
`SELFTEST PASSED` with exit status 0, or `SELFTEST FAILED (n)` with exit status 1. Groups 1 to 9, 11 to 13
and 17 run on one line: Ligne 21, or the one `--line` names. Services start from the first station under
Standard rules with `Session`'s default seed, 21, and with a link to the control centre that never goes
wrong unless the check makes it; they are stepped at 1/60 s (the game steps at 1/120 s), for at most an hour
of simulated time each. The self-test needs a Metal device for the controller, desk, crowd and world checks,
which drive the game itself (from seed 1); the start-panel check builds the panel without showing it; the
others use only the line, or nothing but the code under test. It takes about 35 s on Ligne 21 and 40 to 50 s
on a real line, which is longer, and passes on each of the six lines. About ten of those seconds are
group 17, whose exchanges over a socket run in real time.

### 1. Automatic services

Four whole services: forward under PA, forward under CA, in reverse under PA, in reverse under CA. Under PA
the test does the driver's share of the work: it opens the right-hand doors when the train has arrived, closes
them when departure is ready, and presses DÉPART. Under CA it touches nothing. Each service prints a summary
line (finished or not, elapsed time, top speed, score, and the yellow and red aspects that the signal ahead
of it came to: what the lineside signals would have shown it, since under CBTC they are cancelled for it)
and a line per stop (stop error, arrival delay, and accuracy, punctuality and comfort points). Each of these
is a failure:

- a stop more than 0.6 m from its marker;
- each penalty, printed as `PENALTY <reason> -<points>`;
- a service that does not finish, or does not call at every station;
- a train over its limit, by however little, at any step on which the automatic driver has it, printed as
  `OVER THE LIMIT <service>: …` (speed supervision only sounds at 5 km/h over and only brakes at 10, so
  neither would show a train a little over);
- passengers miscounted, printed as `PASSENGERS <service>: …`: at any step a car holding fewer than nobody
  or more than 1.2 times its places, or, between stations, the technical model counting other people in a
  car than the session does; anyone who was to board at a stop not aboard when the train left it; anyone
  still aboard at the terminus; or a train that carried nobody all the way
  ([operations](operations.md#passengers-and-platforms));
- a link to the control centre that does not hold, printed as `LINK <service>: …` ([the link](pcc-link.md)):
  - the train takes more than 9 s to sign in, or its journal does not show the steps of signing in, in
    their order;
  - the link is up for less than 97 % of the service after its first 10 s;
  - a periodic flow never sent, or the location reports are more than an eighth off the number due at one
    every 0.2 s;
  - fewer access points, cells or zones are met than the length of the line and the number of its stations
    call for;
  - an answer took more than 400 ms;
  - the messages counted do not add up to the messages exchanged, or fewer than 99 % of them got through;
  - at the end the train is not admitted, its tunnel is not open, or a piece of wayside equipment does not
    answer.

A message the session raises as a failure is printed with the train's position, speed and station index, the
signals within 400 m with their aspects, and the trains ahead. Under its summary line the forward PA service
prints what the link did, and all four do with `--verbose`:

```
Direction forward PA: finished=true elapsed=1126 s  vmax=65.5 km/h  score 3000/3000  restrictive aspects seen: 16 yellow, 8 red
  link forward PA: signed in after 6.2 s, up 100.0 % of the time, 5604 location reports for 5603 due, 28 access points, 6 cells, 3 zones, answers within 182 ms, 20 of 16273 messages dropped (99.88 % through)
```

Then `systemsCheck` looks at the technical model at the end of each service. Every value must be finite and in
range, or it prints `SYSTEMS <direction> <mode>: <quantity> = <value>, expected <min>…<max>`:

| Quantity | Accepted |
| --- | --- |
| Net consumption | 4–20 kWh/km |
| Lowest line voltage | 560–750 V |
| Highest line voltage | 750–901 V |
| Main reservoir pressure | 6.4–9.3 bar |
| Hottest winding | 40–165 °C |
| Hottest rheostat | 25–420 °C |
| Hottest disc | 25–260 °C |
| Peak power at the shoes | 1.0–3.2 MW |
| Pressure of each load tyre | 8.3–11.2 bar |
| Losses in the traction chains | 5–30 % of the energy handled at the rail |
| Power at the shoes, summed over the service | The energy drawn less the energy returned, to within 0.1 % of the energy drawn |
| Work at the rail unaccounted for | Within 1.5 % of the traction work |

The losses are the energy that went through the inverters (drawn from the line, less what was returned, burnt
in the rheostats or used by the auxiliaries) less the net work at the rail (traction less electric braking),
as a share of traction plus electric braking. The power at the shoes is `supply.power`, summed at every step,
which is what the displays show: agreeing with the energy account shows that it never counts what the
rheostats burnt. The work unaccounted for is what the motors delivered at the rail less everything it can
have turned into: the electric brake, the discs, the rolling, air and curve resistance, the climb, and the
speed the train still has. The technical model works that out from what `TrainBody` tells it of the mass,
the gradient and the resistances, so the account only closes if the two agree: it comes to +0.15 % on Ligne 21
and +0.1 % on lignes 11 and 14. The energy account, the time spent powering, coasting, braking and standing,
the counters and the temperatures are printed for the forward PA service, and for all four with `--verbose`:

```
  systems forward PA: 7.14 km  drawn 62.2 kWh  returned 19.5  rheostats 1.3  auxiliaries 8.8  discs 0.3  →  5.99 kWh/km net, 31 % returned
    at the wheel: traction 48.2 kWh, electric brake 30.2 kWh;  line 719…900 V, peak 2423 kW / 3369 A;  3 chains
    where it went: resistance 30.9 kWh, the climb -13.2 kWh, discs 0.3 kWh, electric brake 30.2 kWh;  unaccounted for +0.15 %
    time powering 283 s, coasting 78 s, braking 368 s, standing 398 s;  brakings 20 (+0 emergency), door cycles 10, compressor starts 1
    windings 63…67 °C (max 71), inverters 45 °C, rheostats max 109 °C, discs max 41 °C, load tyres 40…47 °C, saloons 23.9…24.8 °C, CP 8.31 bar
```

What these quantities mean is in [train systems](train-systems.md).

### 2. Hand-over rules

One forward session checks who has the train, in this order:

1. Turning the selector to CA for 0.4 s (half of `Session.selectorSettle`) and back engages nothing, and the
   doors stay open.
2. Under PA, with the doors closed but the reverser at neutral, DÉPART is refused with exactly one warning.
3. With the reverser forward, DÉPART starts PA.
4. Turning the selector up to CA on the move leaves the train driving itself.
5. Moving the controller under CA hands the train to the driver, and the automatic driver then asks
   nothing of the train.
6. DÉPART hands it back.
7. Taking the controller and leaving it at 0 hands the train to the driver all the same, and DÉPART hands
   it back again.
8. The train stops at the next station within 0.6 m of the marker and opens its doors,
9. then closes them and leaves on its own,
10. and none of this costs a penalty.

It also checks what the controller would show of a command (`TrainSpec.notch(nearest:from:)`): T4 for full
power, F5 for full braking and never the emergency position, 0 for coasting, F4 for the standing brake, no
change for a command that lies between two notches, and never more than 0.20 from the command (half the
widest step between two detents, and half of `TrainSpec.detentHold`).

A broken rule prints `HAND-OVER FAILED: <rule>`; otherwise the group prints `hand-over rules ok`. The rules
themselves are in [operations](operations.md).

### 3. The automatic driver

`steadiness` runs the automatic driver alone (`Line.automaticCommand`), on clear track, from each station to
the next and both ways, in steps of 1/120 s, and watches what it asks of the train: the command, where +1 is
full power and −1 full braking, and the notch the lever would show for it
(`TrainSpec.notch(nearest:from:)`). A driver who pulls away, eases off, brakes for a curve or two and then
for the station moves the controller through a few times its travel, and a little more for every limit on
the way; one that flickers between power and brake moves it through hundreds. A leg fails, and prints
`AUTOMATIC DRIVER FAILED: from <station> to <station> …`, if:

- the command moves through more than 5, and 2.5 more for each speed limit on the leg (the sum of every
  change of the command);
- the command changes by more than 0.2 in one step while the train is above 1 m/s and more than 1 m from
  the mark: the brake is eased off and the power brought on, as a hand moves a controller, and only the hold
  that keeps the train at the mark is sudden. Each such leap is printed, with where it came, the speed, the
  limit before and after, the gradient and the limits ahead;
- over the last 200 m the lever changes its way more than three times (into the brake, eased where the
  gradient or a limit lets it, and into the hold); its moves are then printed;
- the train comes to rest more than 0.6 m from the stopping point.

Otherwise the group prints one line:

```
  automatic driver ok: steady from every station to the next, both ways (the command moves through 5.0 at most and never leaps; on the way in the lever changes its way 2 times at most)
```

Without `--line` the same check runs over each real line as well, after their services
([group 10](#10-real-lines)).

### 4. Moving block

`cbtcCheck` keeps the train ahead at the next platform (`Session.debugHoldAhead(for:)`) and sends the
driver's train after it ([operations](operations.md#signalling)). First under CA, with the train ahead held
for 150 s. It prints `CBTC FAILED: <rule>` if:

- the train does not come to a stand in the tunnel behind the one ahead, or stands nearer its rear than the
  margin (`CBTC.safetyMargin`, 25 m) or 43 m or more from it;
- it is ever more than half a metre inside that margin;
- it needs the emergency brake to stop there, or is charged anything;
- a signal it comes to while it holds a movement authority is lit, beyond the one step on which it takes
  that authority;
- it does not move off within 6 s of the train ahead leaving;
- it does not then berth at the platform within 0.6 m of the marker.

Then by hand, with the train ahead held for 600 s and a driver who keeps the limits as the automatic driver
does (the notch nearest what `Line.automaticCommand` asks with no stop to make) and never brakes for the
train ahead. Under Standard rules the driver must be warned, then braked by the train's own equipment,
stopped short of the end of the authority and no nearer the train ahead than the margin, and charged once.
Under Relaxed rules the same driver must be warned and not braked. Otherwise the group prints what it
measured:

```
  cbtc ok: the automatic driver stands 34.4 m behind the train ahead and follows it 3.2 s after it leaves, never nearer than 34.4 m; a driver who does not brake is stopped 59.9 m short of the end of the authority
```

### 5. Faults of the link

`incidentsCheck` makes the link go wrong on purpose (`Session.debugFault(_:for:)`) under a train that is
well on its way between two stations (the automatic driver has it, at more than 6 m/s, more than 220 m from
the next stop), and checks what follows ([the link](pcc-link.md#faults)). It prints
`INCIDENTS FAILED: <rule>` if:

- a train under CA between stations has no movement authority to begin with;
- a cell silent for 10 s does not brake it, or leaves the automatic driver in charge; there is no alarm in
  the cab; or the fault and the loss of the authority are not both in the journal;
- once the cell is heard again the train has not come to a stand with its authority back and the alarm
  cleared; the brake application has been charged to the driver; or DÉPART does not hand the train back to
  the automatic driver;
- under Relaxed rules, where the train's equipment brakes nothing, the automatic driver does not stop the
  train itself: under CA with a cell silent for 10 s, and under PA (come down to on the move) with a zone
  controller 4.5 s changing over, so that the authority is back before the train has stopped. It fails if
  the fault does not cost the train its authority; if the automatic driver lets go of the train while it
  is moving; if the train gathers 0.5 m/s or more, or runs over a limit, once the authority is lost; if it
  is not at a stand, with the automatic driver let go, within 45 s; if the emergency brake applies or
  anything is charged; if under CA the train does not then wait for DÉPART; or if DÉPART does not hand it
  back once the authority has returned;
- under a train driven by hand, the signals ahead are not cancelled to begin with; or the same fault does
  not brake it too, raises no alarm, does not light the signals ahead of it once it has stopped, or does not
  leave it free to run on them without a penalty;
- the supervision not answering for 12 s stops the train or costs it its authority, raises anything but a
  caution, or lets an order through;
- a tunnel that has to be opened again costs the train its authority, releases the automatic driver or
  brakes the train: six of them, each of the longest a tunnel fault lasts, begun at six different moments
  of the authority's period;
- a zone controller that changes over in 2 s stops the train, or one that takes 6.5 s does not.

Otherwise it prints:

```
  incidents ok: a lost movement authority stops the train, whoever drives, and leaves it to run on the signals (under Relaxed rules the automatic driver stops its own); lesser faults only raise a caution
```

### 6. Putting into service

`preparationCheck` begins a service with the train stabled (`Session.init(… prepare: true)`) and takes it
through the nine steps as a driver would ([operations](operations.md#putting-a-train-into-service)). It
prints `PREPARATION FAILED: <rule>` if:

- the stabled train is not asleep with its doors shut and its radios off, draws anything from the line or
  runs a compressor, moves at T4, opens its doors, or is woken by anything but the service switch;
- the service switch does not start the computers, they are not up after 8 s, or the radios have not then
  signed in to the network;
- before the breakers are closed a compressor runs, or the batteries are not giving current; DISJONCTEURS
  does not close the breakers and bring the check of the load shedding; or the converters and the
  compressors do not then start;
- with DÉLESTAGE on 1 the check-list does not wait at that check with the load shed, or does not pass it
  when the switch is turned back; or, with the switch found on 0, the check passes in less than its 2 s or
  does not pass by itself;
- the brake test can be passed before the main pipe has its 7 bar, the pipe does not reach it within 120 s,
  the test is passed before the brake is let off, or is not passed by F5 and back to 0; or the brake
  cylinders are not empty before the test, do not fill at F5, do not empty when the brake is let off, or do
  not stay empty until the train is in service, when they must hold the 2.2 bar that keeps it at its
  platform;
- the check-list does not say what the brake test is waiting for (`Session.brakeTestStage(notch:)`, worded
  by `Game.brakeTestNote`): SERRER À F5 · CF 0,0 / 2,5 bar to begin with, the brake to be held while the
  cylinders fill, DESSERRER À 0 · CF 2,6 bar once they have and for as long as the controller is away from
  0, in a power notch as in a brake notch, and that the cylinders are emptying once it is there; or a brake
  let off after 0.6 s, F4, or the emergency brake button passes for the full service brake held until the
  cylinders have filled, or any of them keeps the test from being passed afterwards;
- VIGILANCE does not pass the vigilance test, or the control centre's answer to a call the radio check;
- opening the doors does not put the train in service, or the nine steps are not in the journal in order;
- the run to the next station under PA, on a timetable that starts when the train enters service, is not an
  ordinary one: an arrival delay more than 12 s from that of the same run in a service begun at the
  platform, or a penalty.

Otherwise it prints how long the preparation took:

```
  preparation ok: in service 57 s after the service switch, by its nine steps in order; the run that follows is on time
```

`sheddingCheck` then turns DÉLESTAGE on and off, first in a train in service, then in one that is off the
line ([train-systems.md](train-systems.md#load-shedding)). It prints `LOAD SHEDDING FAILED: <rule>` if:

- a train in service with the switch on 0 does not carry its full load, with every saloon ventilated;
- with the switch on 1 the load is not shed, the journal does not say so once, or the driver is not told;
  the ventilation of any saloon or the cab's air conditioning still runs; the 72 V load has not fallen by
  the two thirds of the lighting, to within 60 W; or the train does not take less from the line by more
  than that;
- a train with 450 aboard, standing five minutes at its platform with the load shed, is not 0.3 °C warmer
  than the same train with its fans;
- back on 0 the full load does not come back, with the ventilation, a second journal entry and a word to
  the driver;
- a train that is asleep sheds anything with its switch on 1: `shedding` must stay false, the journal
  empty of it, and each battery at its 3 A;
- awake with its breakers open, a train does not spare each battery what the two thirds of the lighting
  take when the load is shed, or the batteries then give anything but 38 A and the 4.4 A of the headlights;
- the cab's lamp, lit, does not take a third of its 0.8 A from each battery while the load is shed, and the
  whole of it once the load is carried again.

Otherwise it prints what was shed:

```
  load shedding ok: 4.3 kW less at 72 V and 17.8 kW less from the line in service, the saloons unventilated and 0.7 °C warmer after five minutes full; 42 A a battery off the line, where the full lighting takes 72 A; the cab's lamp at a third
```

### 7. The radio

`radioCheck` works the radio between the driver and the control centre through one service
([the link](pcc-link.md#the-radio-between-driver-and-centre)). It prints `RADIO FAILED: <rule>` if:

- the call key does not call the centre, or a call with nothing to report is not answered as a radio check;
- a report of a passenger taken ill does not bring a written answer to acknowledge, the instruction does not
  wait for the driver, or the acknowledge key does not acknowledge it;
- an emergency brake application on the move does not bring a call from the centre, or, the call taken, the
  driver does not report the brake application and the centre answer it;
- with a cell silent for 30 s the centre does not call by radio and tell the driver to carry on by hand on
  the signals, or does not write, to be acknowledged, when the link is back.

Otherwise it prints:

```
  radio ok: calls both ways, coded reports answered, instructions acknowledged, and the radio works without the signalling link
```

### 8. Berthing

Six short forward sessions check that an arrival is recognised exactly where the doors may safely be opened.
Each moves the train 6 m back down the start platform with its doors closed, rolls it forward at 0.15 m/s and
brakes it to a stand:

| Comes to rest | Then | A berth |
| --- | --- | --- |
| 3.3 m short of the marker | | Yes |
| On the marker | | Yes |
| 2.8 m past it | | Yes |
| 3.25 m past it | | No |
| 4.2 m short of it | | No |
| 2.8 m past it | Creeps on to 3.25 m past | No |

At a berth the arrival must be recognised with one chime, and opening the right-hand doors must begin the
station stop at no cost. Anywhere else there must be no arrival and no chime, and the opening is charged. A
broken rule prints `BERTHING FAILED: <where the train stands>: <rule>`; otherwise the group prints
`berthing ok`.

### 9. Manual drive

A scripted careful driver takes a forward service by hand: whole notches only, a decision every 0.35 s,
braking for the stop marker, for the end of the movement authority that the cab shows (12 m short of it; on
the signals, 10 m short of a red one on the way to the marker) and for lower limits ahead. The group fails
if the service does not finish or misses a station, if a stop is more than 2 m from its marker, if any
arrival is more than 25 s late, or if there is a penalty. It checks that the controller, the brakes and the
timetable are fair for manual play. A stop more than 2 m out is printed; `--verbose` prints them all.

### 10. Real lines

Without `--line`, one service each way under PA on each of the five real lines: ten services, run side by
side because each is a simulation of its own (`DispatchQueue.concurrentPerform`), and printed in order. Each
prints one line, `Ligne 4 forward PA: …`, and is held to the same rules as group 1, the passengers, the link
and the technical model's ranges included; a stop, a penalty or a figure is printed only if it is wrong.

Then the automatic driver alone over each of those lines, both ways, held to the rules of
[group 3](#3-the-automatic-driver): what it asks of the train must be as steady there as on Ligne 21,
whatever their gradients and limits. Each line prints one:

```
  Ligne 1 automatic driver ok: steady from every station to the next, both ways (the command moves through 7.3 at most and never leaps; on the way in the lever changes its way 3 times at most)
  Ligne 4 automatic driver ok: steady from every station to the next, both ways (the command moves through 6.2 at most and never leaps; on the way in the lever changes its way 2 times at most)
  Ligne 6 automatic driver ok: steady from every station to the next, both ways (the command moves through 4.7 at most and never leaps; on the way in the lever changes its way 2 times at most)
  Ligne 11 automatic driver ok: steady from every station to the next, both ways (the command moves through 8.2 at most and never leaps; on the way in the lever changes its way 2 times at most)
  Ligne 14 automatic driver ok: steady from every station to the next, both ways (the command moves through 8.2 at most and never leaps; on the way in the lever changes its way 2 times at most)
```

### 11. The controller

`controllerCheck` drives the game itself, with no window, as a player would. Under CA: once the train has
signed in and the automatic driver has it, the lever is held at F3 or F4 while the train stands at the
platform, with the driver's own position still 0; as the train pulls away it is in the traction notch
nearest what the automatic driver asks (T4 where the line lets the train take full power, a lower notch out
of a slow curve); pulling it back one notch gives the driver the train at the notch below; returning it to 0
and pressing DÉPART gives the train back, and the lever then comes into the braking notches on the way into
the next station. On that run to the next station it must get there as a hand would take it: it may change
the way it is moving eight times at most, and it must make no click (`Game.pendingClicks` stays 0), because
the automatic driver moves the lever in silence ([audio](audio.md#from-the-simulation-to-the-synthesiser)).
Under PA: the lever stays at 0 until DÉPART, is in the traction notch nearest what is asked as the train
pulls away, and comes back to the driver's 0 when PA lets go at the platform. A broken rule prints
`CONTROLLER FAILED: <rule>`; otherwise the group prints
`controller ok: it follows the automatic driver under CA and PA`.

The group then checks the prompts that walk a driver through the first run (`coachingCheck`, with
`Game.coaching` on), driving the game in the same way. With the selector on PA and the doors locked, the
driver must be told to press DÉPART and never to push the controller forward, which would be driving by
hand with the selector on PA; and when PA lets go at the next platform the driver must be told to open the
doors. With the selector on CM the driver must be told to push the controller forward, and to press DÉPART
if the selector is then turned to PA with the train still at the platform. A broken rule prints
`PROMPTS FAILED: <rule>`; otherwise it prints `prompts ok: they follow the CONDUITE selector`
([operations](operations.md#what-the-desk-shows)).

### 12. The desk

`deskCheck` drives the game itself through a service that begins with the train stabled, and then works its
radio buttons. It prints `DESK FAILED: <rule>` if:

- the desk of the stabled train is not dark: the service switch on 1, a display or the instrument display
  lit, or any lamp;
- DISJONCTEURS or a door button wakes the train, which only the service switch may;
- the service switch does not start the displays and light every lamp as a test;
- once the computers are up the technical display does not show the check-list at its third step, or the HT
  lamp is lit before the breakers are closed;
- the train is not found with DÉLESTAGE on 0; its key does not turn it to 1 and shed the load, or the
  DÉLESTAGE lamp is not lit then; with it on 1 the check-list does not wait at its fourth step and say
  SUR 1 · REMETTRE SUR 0; or the key does not turn it back and pass the check;
- worked through its steps from the desk (by the game itself, `Game.demonstratesPreparation`), the train is
  not in service within 150 s with its displays as usual and HT lit;
- the service switch of the train in service can be turned off, by its key, by a click on the knob or by
  the scroll wheel over it;
- in service, a click on DÉLESTAGE does not turn it to 1 and shed the load, or a second click does not turn
  it back;
- with the load shed the DÉLESTAGE lamp is not lit, or the cab's own lighting (here its lamp on and PUPITRE
  on 2) is not down to its emergency level: the lamp at a third, the instrument lighting no brighter than
  dim, the displays at their lowest; or with DÉLESTAGE back on 0 the lamp is not out and the lighting not
  as it was ([operations.md](operations.md#load-shedding));
- APPEL does not call the control centre and light, a written instruction does not flash ACQUIT, or ACQUIT
  does not acknowledge it.

Otherwise it prints:

```
  desk ok: dark when stabled, started by the service switch, in service by its check-list; DÉLESTAGE sheds the load, lights its lamp, dims the cab and holds the check-list; APPEL and ACQUIT answer
```

### 13. The crowd

`crowdCheck` follows a train under CA from the first station into the second and through its stop there,
with no window, and watches the people on that platform through `Crowd.census(station:side:)`
([the world](world.md#people)). It prints `CROWD FAILED: <rule>` if:

- with the train within 260 m of the platform, the people waiting on it are not those the service counts
  there, to within three, or there is nobody where the service counts somebody;
- while the train runs in, from 170 m out until its doors open, someone is seen walking for six tenths of
  the time or less, or never three people at once: they are to go to where the doors will stop each in their
  own time, not all together;
- during that run-in someone waiting stands within 0.88 m of the platform edge: the tactile strip ends
  0.82 m from it, and a person stands on more than a point;
- during the stop nobody is seen getting out and making for the way out, or those who are stand still for
  4 s or more in all;
- once the doors have closed, two people who are waiting stand within 0.3 m of each other;
- the train does not leave under CA, or, when it is 100 m past the start of the platform, the people left
  waiting are not those the service still counts there, to within two;
- at any step, on either platform of that station, someone is beyond the platform edge while no train
  stands there with its doors open (`Census.overEdge`).

Otherwise it prints what it saw:

```
  crowd ok: 6 waiting, walking for 30 s of the 30 s the train takes to run in (11 at once), none nearer the edge than 0.95 m, 14 seen leaving
```

### 14. The riders

`ridersCheck` runs the people inside one other train through a stop, with no game and no line: a `Riders`
of its own, stepped at 1/60 s, with a train that runs for 2 s, stands with its doors open for 22 s and then
shut for 12 s, and leaves ([the world](world.md#in-the-other-trains)). It prints `RIDERS FAILED: <rule>` if:

- the train does not have more than twenty people in it, more than half of them sitting;
- anyone gets out while it is running, or once the doors are shut;
- fewer than three get out at the stop, or everybody does;
- anyone gets out other than within a leaf's width of the middle of a doorway;
- at any step someone is beyond a side wall of a car other than in a doorway of the platform side
  (`Riders.census(_:)`, `strays`);
- with four people let in at a doorway (`Riders.admit`), those aboard at the end are not those who were,
  less those who got out, plus the four.

Otherwise it prints:

```
  riders ok: 52 aboard, 47 sitting; 10 got out at the stop, each by a doorway of the platform side; 4 got in
```

### 15. The world

`worldCheck` runs the length of every line a window at a time, as the game does while driving
(`World.prepare(from:to:)` every 40 m), so that every chunk of every line is built once: 132 km in all. On
each line it then runs the first 1.6 km out and back twice, and after the last line it loads the first
again. It prints `WORLD FAILED: <what>` if:

- a frame drawn just after a line is loaded has 20 draws or fewer;
- more than 70 chunks, 80 MB of geometry or 400 lights were ever built at once;
- the second run of the same stretch left more textures or materials than the first, which would mean
  something is made again each time a chunk is rebuilt and never let go;
- the chunks do not reach the end of the line;
- back on the first line, the textures and materials held are not what they were at the start, which would
  mean a line leaves something behind when another is loaded;
- a newly loaded line has fewer than five posters at its first station, or any of them still to be drawn,
  or more than sixteen posters were ever waiting to be drawn;
- a station does not carry fourteen posters from five to seven campaigns, carries the same one in two bays
  running, or is given different posters when asked twice;
- fewer than three stations in four have a set of posters of their own, or another seed gives the first
  station the same ones.

Otherwise it prints `world ok`, with the time taken per kilometre built, the slowest single step, which is
the longest a frame could be held up while driving (7 to 10 ms in the test, which moves 40 m at a step and
so builds something every time; the game draws a poster only in a frame that builds nothing), and the most
posters held at once (21 of the 40).

### 16. The start panel

The start panel is put up once, as in the app, and each line is chosen in turn while it shows, the first of
them again at the end so that every line is come to from another. After each choice the direction picker
must offer that line's two termini. It is the one control whose choices stay the same from line to line
while their names change, and a segmented control keeps the titles it was made with unless it is made anew.
A panel that offers another line's termini prints `PANEL FAILED: …`.

### 17. PCC mode

`centreCheck` ([`App/HeadlessCentre.swift`](../Cabine/App/HeadlessCentre.swift)) checks the mode in which
the line, the other trains and the movement authority come from a real control centre
([the link](pcc-link.md#pcc-mode-a-real-control-centre)). It needs none: the test plays it.

First with no socket. A `supervised` session is told, as `Session.centre`, what a control centre would
tell it: a picture of the traffic five times a second and a movement authority every 0.6 s. It prints
`PCC MODE FAILED: <rule>` if:

- the train does not sign in and hold the authority it is sent; the other trains are not the control
  centre's (the one ahead and the one on the other track, by its numbers, and not the one it says is in the
  tail); or a train that is said to stand is more than half a metre from where it is said to be;
- a train that is said to be running jumps by 0.6 m or more between two steps, or is ever 2.5 m from where
  it is said to be;
- behind a train that the control centre says is held at the next platform, the automatic driver does not
  bring its own to a stand in the tunnel, 25 m or more from that train's rear and less than 45 m, without an
  emergency brake application or a penalty;
- a control centre that falls silent while the train is on the move does not cost it its movement authority
  and brake it, its trains do not go from the picture, or the cab does not say PCC INJOIGNABLE; or the
  authority and the picture do not come back with it;
- the operator's emergency brake does not apply, does not stay on while the train stands, or cannot be let
  off; the control centre is not told of it going on, by whose order, and coming off, once each; the
  operator's words are not on the MSG page to be acknowledged; or a coded report and an acknowledgement
  are not told to the control centre;
- a train on the move under CA that the operator brakes does not stand, or the stop counts as the driver
  taking it back (`takenOver`, and the word that DÉPART hands it over); or, the brake let off, the automatic
  driver has not taken the train again and got it above 1 m/s within 4 s, saying "Fully automatic driving
  engaged";
- a train that the driver had taken back under CA does not stay the driver's through the operator's brake
  and its release, the driver is not told with the release that DÉPART hands it over, or DÉPART does not;
- a train can sign in to a control centre that is running another line: it must wait at the track data,
  and say which line that is;
- a train not yet in service with the control centre takes the automatic rame that its picture still shows
  at the train's own platform for a train to run into: the control centre withdraws that rame when the
  train takes its place;
- a train that the driver puts into service under a control centre (`prepare` and `supervised` together:
  the control centre has it from the moment the service is asked for, while it is still asleep at its
  platform) does not come to its brake test with its brakes off, does not pass it by F5 held and let off,
  is not answered at the radio check, or is not in service on the control centre's authority once its
  doors are open.

Then over a socket of this Mac, with a control centre that the test plays (`CentreStub`: it says hello,
names the line it is on and hands it over when asked, sends a picture, an authority, the line information
and the health request, and gives orders; there is no simulation behind it) and the game's own
`CentreClient`. It fails if:

- the cab does not reach it and find itself on its line, or asks for a line it already holds;
- it does not take the picture and the line information; its train does not enter service where it stands,
  run on the authority sent and see the trains sent;
- it does not report its position and its state and answer the health request;
- an operator's message and emergency brake do not reach the train and get their answers, the brake
  cannot be let off over the wire, or the train, which is under CA, has not taken itself again when it is;
- a control centre that says nothing more is not taken to be gone, with the movement authority; or, when it
  speaks again, the cab does not dial it again and put its train back in service by itself; or the driver
  is not told of either;
- the train is not taken out of service at the end;
- a train that the control centre refuses is not asked into service again 0.4 s later (2 s in the game), or
  is asked again before that;
- a cab told that its train is no longer in service, as a control centre says after a long silence, does
  not ask to be put back in service;
- when the control centre changes to another line that the game holds, the cab does not load it and come
  to be on it, or asks for it, or dials again to do so;
- a line the game does not have (the test makes one of ligne 6, under another name and with a station
  renamed) is not asked for once, built, and loaded station for station; or is not kept on disk, to be
  found there another time without the control centre;
- that same line under another revision, as another version of the game would have made it, is taken for
  the control centre's, or is asked for more than once;
- a line the control centre will not hand over is not told as such; or a control centre on no line does
  not leave the cab connected and waiting;
- the cab does not measure the round trip of its own health request;
- a client that is let go of without being stopped leaves its connection open to the control centre
  (`CentreClient`'s `deinit`): the test starts a second one, sees it reach the control centre, lets go of it
  and counts the connections.

Last, the app itself (`followCheck`): an `AppModel` with the game attached, as when the start panel is up,
connected to a control centre the test plays. It prints `PCC MODE FAILED: <rule>` if:

- the game does not load the control centre's line and come to be on it, or the line can still be chosen
  by the player (`AppModel.selectLine` must do nothing);
- a line the control centre hands over is not the one the game then runs and the start panel offers, or
  is asked for more than once; or a service started on it is not put in service with the control centre;
- out of PCC mode the game is not back on the line the player last chose, with the line that was handed
  over given up.

What these tests keep on disk they keep in folders of their own in the temporary directory, which they
remove: the app's own folder of lines is not touched. Nor is the player's control centre: a command-line
tool never dials the one named in Settings (`AppModel.applySettings`), only the one it is given.

This is the one group that takes the time it takes on the clock, about ten seconds: the sockets are real,
and the control centre is given 1.2 s of silence before it is taken to be gone (3 s in the game). The
service runs four times as fast as the clock meanwhile. Otherwise it prints:

```
  pcc mode ok: the trains and the movement authority are the control centre's, its silence brakes the train, its operator is obeyed; over a socket the cab signs in, reports, takes up again after a silence, and follows the control centre's line
  pcc mode in the app ok: with the start panel up the game loads the control centre's line, one it holds and one it is handed, and goes back to the player's own out of the mode
```

`--pcc-test --scripted` runs this group alone, without the check of the app, which needs the game.

### 18. Sound

`Synth` is rendered offline at 48 kHz in eight situations; each settles for 0.6 s and is then measured for
1.5 s. A situation passes when its peak is finite and below 0.98 and its RMS level is in range, and prints `ok`
or `OUT OF RANGE`:

| Situation | Parameters | RMS |
| --- | --- | --- |
| Standing in station | station 1 | 0.0005–0.05 |
| Pulling away | speed 4 m/s, effort 1 | 0.01–0.25 |
| Cruising 70 km/h | speed 19.4 m/s | 0.05–0.45 |
| Braking into station | speed 2 m/s, effort −0.6, brake 2.2 bar, station 1 | 0.002–0.2 |
| Horn | horn on | 0.05–0.5 |
| Alarm | alarm on | 0.01–0.3 |
| Door buzzer | buzzer on | 0.02–0.3 |
| Tight curve | speed 10 m/s, curvature 0.008 per metre | 0.02–0.4 |

The parameters are described in [audio](audio.md).

## Offscreen capture

```sh
$APP --capture shot.png --station 3 --offset -60 --size 1920x1080
```

`--capture <file.png>` sets the game up from the options below (`Game.configureForCapture(_:)`), renders a
number of frames at 1/60 s each into an offscreen 8-bit BGRA texture, waiting for each to finish, and writes
the last as an sRGB PNG. It then prints one line: the image size, the time taken to build the renderer and the
game, the average time per frame, the draw calls and triangles of the last frame, how many of the line's
chunks are built and how much geometry that is, the number of lights, and the train's position `u` along
its direction of travel.

A capture does not read the app's settings. It always runs Standard rules with seed 21, which makes the set
rame 21, with the instrument display on the desk unless `--dials` is given, with a link to the control
centre that does not go wrong unless `--fault` is given, and with the default post-processing (motion blur,
ambient occlusion, bloom and MetalFX upscaling), so a command gives the same scene whoever runs it.

A picture is of a train in its ordinary state. A service begins with the train signing in to the network,
which takes it some six seconds, and until then it is on the lineside signals; so, unless `--prepare` is
given, a capture first steps the session 8 s at its platform (1/30 s a step, the controls at rest). The
train is then put where `--offset`, `--u` and `--speed` say and given the movement authority for that place
at once (`Session.debugRenewAuthority`). So a capture shows a train under CBTC: the signals ahead of it
dark with their crosses, and CBTC with the movement authority on its displays
([operations](operations.md#signalling)). The picture is taken 24 frames, 0.4 s, later.

| Option | Value | Default | Effect |
| --- | --- | --- | --- |
| `--size` | `<width>x<height>` | `1600x900` | Image size in pixels |
| `--frames` | count | 24 | Frames rendered before the image is kept (at least 1); the simulation, the cab's springs and eye adaptation run through them |
| `--line` | line id | `21` | The line ([lines.md](lines.md)) |
| `--dir` | `reverse` | forward | Direction of the service: forward is from the line's first station to its last; any other value means forward |
| `--station` | index | 0 | Station to start from, counted in the order of travel: the train stands at its platform, doors open, boarding, 8 s into its service |
| `--offset` | metres | | Moves the train from that station's stopping point (negative is before it), out on the line with its doors closed |
| `--u` | metres | | Puts the train at that distance along its direction of travel (applied after `--offset`) |
| `--speed` | km/h | 0 | Speed of the train. A train given a speed has its brakes off (`TrainSystems.debugReleaseBrakes`): it would otherwise still show the brake that held it at its platform |
| `--simulate` | seconds | | Runs the session on, in steps of 1/30 s with the controls at rest, so that traffic and signals move on; it runs after the position and speed are set, so a moving train coasts on, and is braked by its own equipment if it comes up to the end of its movement authority |
| `--yaw` | degrees | 0 | Look right (positive) or left |
| `--pitch` | degrees | −10 | Look up (positive) or down |
| `--fov` | degrees | 64 | Vertical field of view |
| `--no-cab` | | | Hides the cab and shows the world alone |
| `--frozen` | | | Pauses the simulation while the frames are rendered |
| `--no-blur` | | | No motion blur |
| `--scale` | fraction | 1 | Internal rendering resolution; the renderer keeps it between 0.25 and 1 |
| `--no-fx` | | | Below full resolution, the composite pass scales the image itself instead of MetalFX |
| `--notch` | −6 to 4 | 0 | Controller position (−6 is FU, the emergency position) |
| `--mode` | 0, 1, 2 | 0 | CONDUITE selector: CM, PA, CA |
| `--tech` | 0 to 8 | 0 | Technical display page: PORTES, RAME, MARCHE, TRACTION, FREIN, AIR, ÉLEC, PNEUS, CONFORT |
| `--svc` | 0 to 8 | 0 | Service display page: SERVICE, PROFIL, LIGNE, ÉNERGIE, BILAN, JOURNAL, RÉSEAU, DIAG, MSG |
| `--fault` | `accessPoint`, `interference`, `zoneController`, `supervision`, `tunnel` or `cell` | | Makes that go wrong with the link to the control centre, for 120 s ([the link](pcc-link.md#faults)). It is applied once the train is in place, after `--simulate` if that is given. Any other name does nothing |
| `--prepare` | | | The service begins with the train stabled, for the driver to put into service ([operations](operations.md#putting-a-train-into-service)): the desk is dark, and the session is not stepped before the picture |
| `--wake` | | | With `--prepare`: the service switch is on 1 from the start, so the frames rendered take the train through the 8 s its computers need to start (480 frames) and on to the check-list |
| `--demonstrate` | | | With `--prepare`: the game works the desk through every step by itself, a second and a half after each is asked for (`Game.demonstratesPreparation`) |
| `--dials` | | | The three dials with needles in the middle of the desk, in place of the instrument display |
| `--look` | `technicalDisplay`, `instrumentDisplay` or `serviceDisplay` | | Turns the driver's view to that display, close enough to read it, as a click on it does; it is applied after `--yaw`, `--pitch` and `--fov`, and replaces them. Any other name does nothing |
| `--figures` | 1 or 2 | | A study of the figures in place of the people on the platforms: ten of them in a row across the track, 9 m ahead of the cab whichever way the train runs, and no other trains. 1 is one stride in ten steps, seen from the side; 2 is the stride seen from the front, the four ways of standing, one sitting and one running |
| `--seed` | number | 1 | What the posters in the stations are drawn from, and the people on the platforms |
| `--pax` | count | | Passengers aboard, 0 to 560, shared between the cars by their places |
| `--panel` | 0, 1, 2 | 1 | Instrument lighting: off, dim, bright |
| `--cab-light` | | | Ceiling lamp on |
| `--shed` | | | DÉLESTAGE on 1: the low-voltage load is shed from the first frame rendered ([train-systems.md](train-systems.md#load-shedding)), with its lamp lit and the cab's lighting at its emergency level ([operations.md](operations.md#load-shedding)) |
| `--no-headlights` | | | Headlights off |

## Page dump

```sh
OUT=$(mktemp -d)
$APP --pages "$OUT" --at 300
$APP --pages "$OUT" --at 120 --centre nominal     # the same service in PCC mode, under a control centre the tool plays
```

`--pages <directory>` creates no renderer and no world. It runs a `Session` from the first station of Ligne 21
or of the `--line` given, forward unless `--dir reverse` is given, under Standard rules with the selector on
CA, in steps of 1/60 s until `--at` seconds of service have passed (75 by default) or the service ends. On
the way the driver uses the radio a little, so that the MSG page has something on it: a call to the control
centre at 12 s, a link test at 40 s, a passenger taken ill reported at 70 s and the answer acknowledged at
80 s.

`--centre <how>` makes it a service in PCC mode, so that the pages show what they show then, the RÉSEAU
page above all. The control centre is one the tool plays (`PlayedCentre` in
[`App/HeadlessCentre.swift`](../Cabine/App/HeadlessCentre.swift)): it has the train in service, keeps a train
620 m ahead of it and another on the other track, and renews the picture and the movement authority at the
wire's periods, with no socket and no simulation behind it. `nominal` leaves it at that; `silent` has it
stop answering eight seconds before the end, so that the page shows a control centre gone and the
authority expired; `emergency` has its operator give the general emergency stop and brake the train six
seconds before the end.

It then writes into the directory, which must already exist:

| Files | Content |
| --- | --- |
| `technical-0-portes.png`, `technical-1-rame.png`, `technical-2-marche.png`, `technical-3-traction.png`, `technical-4-frein.png`, `technical-5-air.png`, `technical-6-élec.png`, `technical-7-pneus.png`, `technical-8-confort.png` | The nine pages of the technical display, 1296 × 792 pixels (the 648 × 396 page at twice the scale) |
| `service-0-service.png`, `service-1-profil.png`, `service-2-ligne.png`, `service-3-énergie.png`, `service-4-bilan.png`, `service-5-journal.png`, `service-6-réseau.png`, `service-7-diag.png`, `service-8-msg.png` | The nine pages of the service display, at the same size |
| `pane-overview.png`, `pane-supply.png`, `pane-traction.png`, `pane-braking.png`, `pane-air.png`, `pane-doors.png`, `pane-auxiliaries.png`, `pane-running.png`, `pane-passengers.png`, `pane-energy.png`, `pane-network.png`, `pane-journal.png` | The twelve panes of the Train Systems window, drawn by `SystemsView.writePanes(for:link:to:width:)` 940 points wide at 2× in the dark appearance |

The page names are the page's number and its tab legend in lower case, which is why three of them carry
accents. Everything measured comes from the session at that moment, the link to the control centre
included, and the set is rame 21, from the session's default seed. A few display fields that the game fills
every frame keep their defaults here (the controller position, the late and terminus flags, the left-hand
doors), and the message line reads CONDUITE AUTO. The instrument display is not among the pages: it is seen
in a capture. The tool prints the number of files written, the time reached, the speed, the gradient under
the train, the motors' effort, the electric and disc braking forces and the door phase, which is enough to
find the moment a page is wanted at, and exits with 0 only if all 18 pages and 12 panes were written:

```
wrote 18 pages and 12 panes to <directory> at 300 s: 27 km/h, gradient +0 ‰, traction 0 kN, electric brake 65 kN, discs 0 kN, doors closed
```

## Posters

```sh
OUT=$(mktemp -d) && $APP --adverts "$OUT" --line 4 && open "$OUT"
```

`--adverts <directory>` draws every poster of [`World/Adverts.swift`](../Cabine/World/Adverts.swift) without
a GPU: `poster-00.png` to `poster-39.png` at 1024 × 640, and `sheet-1.png` onwards with twelve of them to a
sheet at half size. It prints how long one takes to draw (about 2 ms) and, for the first four stations of
the line and the seed given, the campaigns each would carry. The directory must exist. It is the way to
look at a new campaign before it is seen on a wall ([world.md](world.md#posters)).

## Lines

```sh
$APP --lines                      # every line
$APP --lines --line 11 --verbose  # one line, with its speed limits
$APP --lines --export "$OUT"      # each line as a package for a control centre's library
$APP --lines --export "$OUT" --source ligne-7.json    # the package of a line that is not the game's own
```

`--lines` prints what the game makes of each line in the catalogue, without a GPU: its termini, the number
of stations, the distance between the end stops and the length of track; whether it is real, when the MP 89 CC
worked it and how much of it is really in the open air; its tightest curve, steepest gradient and range of
rail levels; how many speed limits it has, over what length, and the lowest; and its substations. Then a row
for each station: its number, the chainage of its centre, the distance from the one before, the rail level
there and its name. `--verbose` adds every speed limit with where it begins and ends. It is the quickest way
to see what a change to the importer or to `RealLine.swift` has done ([lines.md](lines.md)).

`--lines --export <directory>` writes each line, or the one `--line` names, as a control centre keeps it
in its library: `ligne-<id>.line.json`, the package of the wire
([lines.md](lines.md#a-line-in-a-control-centres-library)), which is the line's description and, for a
real line, its data file. It prints a line for each with its revision, its counts and its size. The
directory must exist. cabinePCC's `Lines/` folder is filled with it. `--source <file>` writes instead the
package of the line in that data file, which need not be one of the game's own: it is built as the game's
real lines are, and refused if no line can be made of it.

## A service against a control centre

```sh
$APP --pcc-test --station 8 --verbose             # the last two legs of Ligne 21 under CA, against 127.0.0.1:5289
$APP --pcc-test --pcc pcc.local --line 4 --mode 1 --stops 3    # fails unless that control centre is on ligne 4
$APP --pcc-test --scripted                        # the self-test's group alone: no control centre needed
```

`--pcc-test` runs one service in PCC mode ([the link](pcc-link.md#pcc-mode-a-real-control-centre)) against a
real control centre: cabinePCC, the app or one of its windowless forms. It opens no window and needs no GPU.
It dials the control centre, loads the line it is on, asking for it if the game does not hold it, and waits
up to 12 s to be on that line with a picture of the traffic and the count of its trains. Then it puts its
train in service at the station given and runs the service as the self-test's first group does: under CA it
leaves the train to drive itself, under PA it does the driver's share of the work. It runs at the pace of
the clock, because that is the pace the control centre runs at: a leg of Ligne 21 takes a minute or two, the
whole line nineteen.

| Option | Value | Default | Effect |
| --- | --- | --- | --- |
| `--pcc` | `host` or `host:port` | `127.0.0.1:5289` | Where the control centre is |
| `--line` | line id | | The line the control centre is expected to be on: the tool fails if it is on another. The line itself is the control centre's, and the tool loads the one it is on, fetching it when the game does not hold it |
| `--line-cache` | directory | | Keeps the lines the control centre hands over there, as the app does in its Application Support folder; without it they are kept nowhere |
| `--dir` | `reverse` | forward | Direction of the service |
| `--station` | index | 0 | Station to start from, counted in the order of travel |
| `--mode` | 1 or 2 | 2 | CONDUITE selector: PA or CA |
| `--stops` | count | | Ends the service after that many station stops, in place of running to the terminus |
| `--limit` | seconds | 3600 | Gives up after that long |
| `--seed` | number | from the clock | What the service is drawn from, and so the number of its set |
| `--verbose` | | | Prints every message the session raises, and every five seconds where the train is, its speed, how the cab stands with the control centre, what its movement authority reaches and what ends it, and how many trains it is told of |
| `--scripted` | | | Runs the self-test's [PCC mode group](#17-pcc-mode) alone, against the control centre the test plays |

Under CA the driver still has one thing to do, which the tool does for it: to press DÉPART and hand the
train back to the automatic driver after an emergency stop of the train's own equipment, as when the
control centre has fallen silent. (After a stop that the control centre's operator ordered there is nothing
to press: the train takes itself again when the operator lets the brake off.) Several can
run at once against one control centre, on the same line; give each a `--seed` of its own, since the
cab's identity is made from it as well as the number of its set.

The control centre to run it against is cabinePCC, from [its own repository](https://github.com/douglas-carmichael/cabinePCC): the app, or one of its two
windowless forms. With the engine's daemon, which keeps the lines of the repository's `Lines/` folder and
is put on one of them:

```sh
cd Engine && swift run cabine-pccd --library ../Lines --line 21 --loopback --name "PCC LIGNE 21"    # in cabinePCC's repository
$APP --pcc-test --station 8 --verbose                                                              # here
```

```
PCC LIGNE 21 at 127.0.0.1:5289 is running Ligne 21: 16 rames, 0 of them cabs
     0.8 s  Automatic driving will be available once the train has signed in to the network
     5.0 s  u  5863.6 m   0.0 km/h  inService  authority none (—)  8 + 8 trains  station 8
     6.3 s  Fully automatic driving engaged
    10.0 s  u  5863.6 m   0.0 km/h  inService  authority 780 m (RAME 17)  8 + 8 trains  station 8
…
   106.0 s  Perfect stop, on the mark · +300 points
…
   220.9 s  Perfect stop, on the mark · +300 points
…
   241.1 s  Terminus. Service complete.
Ligne 21 forward CA from station 8: 241 s, 2 stops, score 600/600, under CBTC 100.0 % of the time from 6.2 s on, 16 trains seen at most, nearest 593.1 m behind the train ahead
PCC TEST PASSED
```

The daemon says what it sees of it, and takes its operator's orders on standard input: `status`, `lines`,
`line 4` to change line, `hold 7`, `release 7`, `brake 7`, `unbrake 7`, `msg 7 <text>`, `call 7`. The cab's
messages then show the driver being told.

```
08:42:00  line taken up: Ligne 21, id 21, rev 25030a0dde1f0c8b, 16 automatic rames
08:42:01  cab Cabine --pcc-test connected, holding Ligne 21 (21, 25030a0dde1f0c8b)
08:42:01  cab Cabine --pcc-test is on the line
08:42:01  cab Cabine --pcc-test joined as rame 07 on track 1 at 5863.6 m
08:46:02  cab Cabine --pcc-test left service (finished), rame 07
08:46:02  rame 07 of cab Cabine --pcc-test handed back to automation as rame 07
08:46:03  cab Cabine --pcc-test disconnected
```

The tool begins holding Ligne 21, like the game on its first launch, and loads whichever line the control
centre is on. Put the daemon on ligne 4 (`line 4`) and the same command runs on ligne 4, which the game
holds. Put it on a line the game does not have, a package made with `--lines --export --source`, and the
tool fetches it, builds it and runs on it; the first line it prints then says so:

```
PCC ESSAI at 127.0.0.1:5391 is running Ligne 6B, which it handed over: 34 rames, 0 of them cabs
```

With `--line-cache <directory>` the line is kept there, and a second run finds it without asking. Against
a control centre that is on no line, the tool fails with `it is on no line`.

The same against the app, or against its windowless tool, which serves the same control centre with its
DCL shell over telnet, so that the orders can be given as its operator gives them:

```sh
cabinepcc-headless --serve --loopback --line 21 --name "PCC LIGNE 21"    # built by cabinePCC's Xcode project
$APP --pcc-test --station 9 --verbose                                    # here
telnet localhost 2324                                                    # its DCL
```

```
$ SHOW CABS
  Cabs in service on Ligne 21: 1
    No  Cab                 Link           RT  Mode  Autopilot   Trk    Position      Speed  Authority
    --  ------------------  --------  -------  ----  ---------  ----  ----------  ---------  ----------------------------------
    07  Cabine --pcc-test   LIVE         0 ms  CA    ENGAGED       1    6746.8 m    0.0 m/s  ends 565 m ahead: train 08 ahead, its rear 593 m away
$ SET RAME 7 /HOLD
%PCC-S-HOLD, train 07 is held at its platform, or at the next it reaches
$ SET RAME 7 /RELEASE
%PCC-S-RELEASE, train 07 is released
$ SET LINE /LOAD=6B
%PCC-W-REFUSED, A cab is in service on the present line: the PCC changes line only when none is.
```

and in the cab, at the same moments:

```
    24.6 s  Control centre: your train is held at this platform
    24.8 s  Control centre: held at the platform by order of its operator
    27.0 s  Control centre: the hold on your train is lifted
```

It prints the control centre's name with the trains it has on the line, then a summary of the service, and
`PCC TEST PASSED` with exit status 0 or `PCC TEST FAILED (n)` with exit status 1. It fails at once, saying
why, if no control centre takes the line within those 12 s: none answers, or the one that answers is
running another line. It then fails if:

- the control centre never takes the train in service, or the cab is out of service with it at any moment
  of the run;
- the train is under CBTC, on the control centre's authority, for less than 97 % of the time from its first
  authority on;
- the control centre sends no other train;
- the train comes nearer the rear of the train ahead than the margin of the moving block, less a metre, or
  runs into it;
- a stop is more than 0.6 m from its marker, or anything is charged;
- fewer stops are made than `--stops` asks for.

## Start panels

```sh
OUT=$(mktemp -d) && $APP --panels "$OUT" && open "$OUT"
```

`--panels <directory>` draws the start panel as it stands for each line to `start-<id>.png`, 640 × 600 points
at the screen's scale, in a window that is never put on the screen. It works where `--ui-snapshot` cannot:
with the Mac locked, or with no display. The scene behind the panel and its glass are not drawn, so the
panel stands on plain grey with dark lettering; it is for checking the layout and the wording. It puts one
panel up and chooses each line in turn, as a player would, so that what is left over from the line before
shows; it makes the same check as the self-test's sixteenth group, and exits with 1 if a line is offered another
line's termini. It uses the rules and direction the app was last left on, goes through the lines without
saving any, and takes the language from the system or from `-AppleLanguages "(fr)"` after the options. The
directory must exist.

## UI snapshots

```sh
$APP --ui-snapshot out.png --ui-phase driving --ui-script "26;key:c;5;key:w;click:doorClose" --ui-screen
```

`--ui-snapshot <file.png>` starts the real app, sound included, waits until the game has loaded, puts the app
in the requested state, plays a script if one is given, waits, saves an image of one window and quits. It is
an ordinary launch, so it uses the defaults of whoever runs it: the line, rules and direction last chosen and
the Settings. `-line 4` after the options sets the line for that launch alone, and `-masterVolume 0` keeps
the launch silent. The Mac must be unlocked: with the screen locked the window never opens, and the tool
waits for ever. The same happens from some shells even with the Mac unlocked;
[`Tools/window_shot.sh`](#from-a-background-shell) is for those.

| Option | Value | Default | Effect |
| --- | --- | --- | --- |
| `--ui-phase` | see below | `title` | State to show |
| `--ui-section` | `overview`, `supply`, `traction`, `braking`, `air`, `doors`, `auxiliaries`, `running`, `passengers`, `energy`, `network`, `journal` | `overview` | Pane shown by the `systems` phase (a `SystemsSection` raw value) |
| `--ui-script` | script | | Input to play before the image is taken (below) |
| `--ui-delay` | seconds | 1.5 | Wait after the script, before the image |
| `--ui-screen` | | | Take the image with `screencapture` |

| Phase | What it does | Window captured |
| --- | --- | --- |
| `title` | Nothing: the start panel | Cabine |
| `driving` | Starts a service | Cabine |
| `paused` | Starts a service and pauses it | Cabine |
| `inspector` | Starts a service and opens the timetable inspector | Cabine |
| `summary` | Starts a service and shows the summary with made-up figures (`AppModel.debugShowSummary()`) | Cabine |
| `help` | Opens Help | Cabine Help |
| `systems` | Starts a service, selects `--ui-section`, opens Train Systems | The first visible window that is neither of the above |
| `settings` | Opens Settings | The first visible window that is neither of the above |

Any other phase behaves like `title`. Without `--ui-screen`, the window's view hierarchy draws itself into a
bitmap (`cacheDisplay`). The Metal view and live Liquid Glass are composited by the window server and are
missing from that image, so it is only good for checking layout. With `--ui-screen`,
`/usr/sbin/screencapture -x -o -l <window number>` takes the window as it appears on screen; the app it is run
from needs the Screen Recording permission (System Settings ▸ Privacy & Security). If `screencapture` fails or
writes nothing, the view-hierarchy image is written instead.

### From a background shell

```sh
Tools/window_shot.sh out.png 4 largest --ui-phase driving --ui-delay 9 -line 21
Tools/window_shot.sh out.png 3 smallest --ui-phase systems --ui-section traction --ui-delay 8
```

Started straight from some shells the app opens no window at all, so the snapshot never comes and the app
never quits. It has been seen with an agent working in the background while the Mac was unlocked; from a
terminal on the Mac itself the command above works.
[`Tools/window_shot.sh`](../Tools/window_shot.sh) `<output.png> <seconds> <largest|smallest> <options>` gets
the same picture another way:

1. It opens the Release build with `open -n -a`, passing the `--ui-snapshot` options given, so that the app
   comes to the front as it would from the Finder.
2. It waits for the app's window, then `<seconds>` more, and has `screencapture -x -o -l` photograph the
   largest of the app's windows (the main one) or the smallest (Train Systems). Opened this way the app would
   need the Screen Recording permission itself to do it with `--ui-screen`; the script does it from outside,
   under the permission of the shell it runs in.
3. It waits for the app to quit, which it does when its own `--ui-delay` is up: give a delay a few seconds
   longer than `<seconds>`, so that the state is still showing when the picture is taken.

The app pauses a service when it stops being the active application, so the picture is kept only if the app
was still in front when it was taken; otherwise the script starts again, up to three times, and exits with 1
if none succeeds. It finds the window with CoreGraphics from a few lines of Python rather than with
`osascript`, which could take the focus itself.

### Scripts

A script is a list of steps separated by `;`, played on the main window:

| Step | Effect |
| --- | --- |
| `<seconds>` | Wait that long in simulated time (`Game.time`), so a script behaves the same at any frame rate; it gives up after four times as long, plus 5 s, of real time |
| `key:<key>` | Press and release a key through the window's responder chain, 90 ms apart |
| `hold:<key>`, `release:<key>` | Press a key and leave it down, or release it |
| `menu:<key>` | Offer a key to the menu bar as a key equivalent, and print whether a menu took it |
| `hover:<control>` | Move the pointer onto a control on the desk |
| `click:<control>` | Move onto a control, then press and release the mouse button, 120 ms apart |
| `drag:<control>:<points>` | Press on a control and drag vertically by that many points (positive is up) in 12 steps, then release |

Keys are the letters `a` to `z`, the figures `1`, `2` and `3` (which turn the view to a display), `[`, `]`,
`space`, `esc`, `delete`, `left`, `right`, `up` and `down`. They are sent without modifiers, so ⇧T, ⇧Y and
the ⌘ shortcuts cannot be scripted; click `technicalPrevious` or `servicePrevious` to turn a display back.
An unknown key name sends nothing.

Controls are named after the cases of `CabControlID`: `manipulator` (the traction and brake controller),
`reverser`, `horn`, `vigilance`, `depart`, `modeSelector`, `doorOpenLeft`, `doorClose`, `doorOpenRight`,
`headlights`, `cabLight`, `panelLight`, `emergency`, `technicalPrevious`, `technicalNext`, `servicePrevious`,
`serviceNext`, the three displays, `technicalDisplay`, `instrumentDisplay` and `serviceDisplay`, a click
on which turns the view to them, the radio buttons `radioCall`, `radioAcknowledge` and `radioEmergency`,
and `serviceSwitch`, `breakers` and `loadShedding`. The pointer goes to where the control's pick centre appears in the view
(`Game.viewPosition(of:aspect:)`); for an unknown name, or a control behind the viewer, the tool prints
`control <name> is not on screen` and skips the step.

After each step it carries out, other than a wait, the tool prints the controller notch, door phase, speed,
app phase and the control under the pointer. A step with an unknown verb does nothing; one that is neither a
number nor has a `:` is skipped. While a script runs the app holds a user-initiated, latency-critical
activity, so that timers and rendering keep their pace if the window ends up behind others.

In the example above, `26;key:c;5;key:w;click:doorClose` waits 26 s while the passengers board, closes the
doors, waits 5 s, moves the controller forward one notch, then clicks the close-doors button.

## App icon

```sh
$APP --make-icon Cabine/Assets.xcassets/AppIcon.appiconset
```

`IconMaker` draws the icon with Core Graphics on a 1024-point square: the view down a tunnel, with vault
rings, lamps, a lit station far ahead, the track, a signal at clear and the desk's cowl. It writes it at ten
sizes (16, 32, 128, 256 and 512 points at 1× and 2×) as `icon_<n>x<n>.png` and `icon_<n>x<n>@2x.png`, rewrites
`Contents.json` to list them, and prints `Wrote 10 icon images to <directory>`. The directory must exist.

## Recipes

Run the self-test after changing the simulation, the automatic driver, the technical model, the world or
the synthesiser:

```sh
$APP --selftest; echo "exit status $?"
```

After changing a line's data, or how the game reads it, see what each line has become, then run the whole
self-test on the one that changed:

```sh
$APP --lines && $APP --selftest --line 4
```

After changing a display page or a Train Systems pane, look at all of them at once:

```sh
OUT=$(mktemp -d) && $APP --pages "$OUT" --at 300 && open "$OUT"
```

Read one display as the driver does after turning to it, here the instrument display at 45 km/h, or see the
desk with the dials in its place:

```sh
OUT=$(mktemp -d) && $APP --capture "$OUT/instruments.png" --station 2 --offset 250 --speed 45 --notch 1 \
  --look instrumentDisplay && open "$OUT/instruments.png"
OUT=$(mktemp -d) && $APP --capture "$OUT/dials.png" --station 2 --offset 250 --speed 45 --notch 1 --pitch -22 \
  --fov 46 --panel 2 --dials && open "$OUT/dials.png"
```

See what a fault of the link looks like in the cab, here a silent cell with the service display on its
RÉSEAU page, or a train as the driver finds it when it is to be put into service, and its check-list ten
seconds after the service switch:

```sh
OUT=$(mktemp -d) && $APP --capture "$OUT/fault.png" --station 2 --offset 250 --speed 45 --fault cell --svc 6 \
  --look serviceDisplay && open "$OUT/fault.png"
OUT=$(mktemp -d) && $APP --capture "$OUT/stabled.png" --prepare && open "$OUT/stabled.png"
OUT=$(mktemp -d) && $APP --capture "$OUT/checklist.png" --prepare --wake --frames 620 --pitch -22 \
  && open "$OUT/checklist.png"
```

Look at a piece of line without the cab, with traffic and signals moved on:

```sh
OUT=$(mktemp -d) && $APP --capture "$OUT/line.png" --no-cab --station 6 --offset -95 --simulate 10 && open "$OUT/line.png"
```

Look at a place on a real line: 190 m before Bastille on ligne 1, where the line turns hard right.

```sh
OUT=$(mktemp -d) && $APP --capture "$OUT/bastille.png" --line 1 --station 17 --offset -190 --speed 25 --no-cab \
  && open "$OUT/bastille.png"
```

The screenshots in `docs/images/` are made with the commands in
[Regenerating the screenshots](README.md#regenerating-the-screenshots).

## Changing it

- **A capture option.** Read it in `Game.configureForCapture(_:)` in
  [`Sim/Game.swift`](../Cabine/Sim/Game.swift). Options that set up the cab go after its `guard let cab`;
  `--frozen` is applied last.
- **A headless mode.** Add its flag to `Headless.isRequested`, dispatch it in `Headless.run` (before the Metal
  device is created if it needs no GPU, as `--pages` does), and return an exit status. If it takes a value,
  add it to the check at the top of `Headless.run`, so that it cannot run without one.
- **A self-test check.** Write a function that prints a line for each problem and returns the number of
  failures, and add it to `selfTest`; the final line and the exit status follow from the total.
- **A script step or snapshot phase.** Add a case to the switch in `UISnapshot.run(script:model:)` or in
  `runIfRequested`. A new key needs an entry in `keyCodes`; control names come from `CabControlID` by
  themselves.

## File map

| File | What it holds |
| --- | --- |
| [`App/CabineApp.swift`](../Cabine/App/CabineApp.swift) | `Launcher`: chooses between the headless tools and the app |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | Dispatch, `--selftest`, `--capture`, `--pages`, `--lines`, `--adverts`, `--panels`, PNG writing |
| [`App/HeadlessCentre.swift`](../Cabine/App/HeadlessCentre.swift) | PCC mode: the self-test's group, with the control centre it plays (`CentreStub`), and `--pcc-test` |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `Game.configureForCapture(_:)`: the capture options; `demonstratesPreparation` |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | The test hooks that captures and checks use: `debugMove(to:)`, `debugMove(by:)`, `debugSetSpeed(_:)`, `debugSetPassengers(_:)`, `debugRenewAuthority()`, `debugFault(_:for:)`, `debugHoldAhead(for:)` |
| [`World/Crowd.swift`](../Cabine/World/Crowd.swift) | `Crowd.study`, the row of figures `--figures` asks for, and `Crowd.census(station:side:)`, used by the crowd check |
| [`World/Riders.swift`](../Cabine/World/Riders.swift) | `Riders.census(_:)`, used by the riders check |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | `SystemsView.writePanes(for:link:to:width:)`, used by `--pages` |
| [`Audio/Synth.swift`](../Cabine/Audio/Synth.swift) | `Synth.measure(seconds:)`, used by the sound check |
| [`App/UISnapshot.swift`](../Cabine/App/UISnapshot.swift) | `--ui-snapshot`, scripts, `AppModel.debugShowSummary()` |
| [`UI/RootView.swift`](../Cabine/UI/RootView.swift) | Starts `UISnapshot` from the main window's `.task` |
| [`App/IconMaker.swift`](../Cabine/App/IconMaker.swift) | `--make-icon` |
| [`Tools/window_shot.sh`](../Tools/window_shot.sh) | Photographs a real window from outside the app, for shells it cannot open a window from |
