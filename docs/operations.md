# Operations

How a service is run and judged: the `Session` that owns the player's train, the motion model it shares with
the other trains, signalling and traffic, speed supervision, signal protection and the vigilance device, doors
and passengers, the three driving modes and who has the train when, the timetable and the score. The controls
themselves are listed in the README ([Driving](../README.md#driving)); what happens under the floor is in
[train-systems.md](train-systems.md), and the line's geometry and lineside furniture in [world.md](world.md).

## Where it runs

A service is one `Session` ([`Sim/Session.swift`](../Cabine/Sim/Session.swift)), a `Sendable` value type owned by
`Game`. `Game.startRun(direction:difficulty:startStation:seed:)` creates it; normal play seeds it from the clock,
while offscreen captures and the self-test use seed 21. Behind the start screen an idle `Session` (forward,
Standard) runs with neutral controls, and its messages and sounds are dropped. A session runs on whichever
line the game has loaded ([lines.md](lines.md)); the figures on this page are Ligne 21's unless they say
otherwise.

`Game.stepSimulation` advances it at a fixed 120 Hz from an accumulator (a frame's `dt` is first clamped to
0.1 s). Every sub-step gets a `DriverInput` read from the cab; button edges and `activity` go to the first
sub-step of the frame only. Afterwards `Game` drains `Session.events`: a `.message` becomes a HUD toast (three at
most), a `.sound` joins `pendingSounds` for the [audio engine](audio.md), and the signal aspects of both
directions are pushed to the lineside lamps. The self-test calls `Session.step` directly at 1/60 s, and
`--simulate` at 1/30 s ([developer-tools.md](developer-tools.md)).

| `DriverInput` field | Comes from | Meaning |
| --- | --- | --- |
| `notch` | controller | −6 (FU) … −1 (F1), 0, +1 (T1) … +4 (T4) |
| `reverser` | INVERSEUR | −1 AR, 0 neutral, +1 AV (`cab.reverser − 1`) |
| `mode` | CONDUITE selector | `DrivingMode`: `.manual` (CM), `.semiAutomatic` (PA), `.automatic` (CA) |
| `emergency` | red mushroom | latched; `B` or `⌫` toggles it |
| `horn`, `headlights`, `cabLight` | AVERTISSEUR, ÉCLAIRAGE | passed on to the technical model |
| `vigilance`, `depart`, `openLeft`, `openRight`, `closeDoors` | push buttons | true only on the step the button goes down |
| `activity` | any deliberate control movement | resets the vigilance device; looking around and zooming do not count |

## One step

`Session.step(dt:input:line:)` does the following, in this order:

1. If the service has finished, the train brakes to rest (command −1, level track), the technical model is
   updated, and nothing else happens.
2. `elapsed` advances.
3. The traffic ahead steps (it sees the player's train), then the oncoming traffic, then `signalling.update`
   recomputes every aspect from the occupied track.
4. Under CA with the train driving itself, `workDoors` presses the door buttons in a copy of the input.
5. `updateDoors` runs the door sequence.
6. `updateSupervision`: hand-over between driver and train (`updateAutomaticDriving`), speed supervision,
   signals passed at danger, the vigilance device, and the release of automatic emergency applications.
7. The driving command: `TrainSpec.effort(forNotch:)`, replaced by `AutoDriver.command` while automatic driving
   has the train. The emergency brake applies if any `EmergencyCause` is set, at FU, or with the mushroom latched.
8. Traction interlock: power only with the doors proven closed, the reverser off neutral and no emergency.
9. Comfort bookkeeping (manual driving only, see [Scoring](#scoring)).
10. `TrainBody.step` moves the train.
11. Running into the train ahead (gap under 0.4 m) ends the service on the spot, with a 500-point penalty.
12. `updateSystems` hands the motion and its surroundings to `TrainSystems.step`, including what nearby trains
    draw from the line (each weighted by `exp(−distance / 2 500 m)`), which limits regeneration.
13. `updateStationLogic`: arrival, boarding, departure and platforms passed without stopping.

## The train's motion

`TrainBody` ([`Sim/TrainPhysics.swift`](../Cabine/Sim/TrainPhysics.swift)) is a longitudinal model shared by the
player's train, the traffic and the timetable's reference runs. Each step it adds up the forces at the rail
and divides them by the mass that has to be accelerated. Its figures are in `TrainSpec`. Those marked
published are the RATP's for the MP 89, as the French and English Wikipedia articles on it report them; the
others are estimates of the usual order, chosen to agree with them.

| Constant | Value |
| --- | --- |
| Formation | 5 cars × 15 m = 75 m, 2.40 m wide; 130 seats, 560 passengers |
| `tare` | 118.95 t empty, from the published 144.2 t of the six-car set |
| `nominalMass` | 158.15 t with every place taken, at 70 kg a passenger: the load the performance is quoted at |
| `typicalMass` | 132.0 t, a third full: what the other trains and the timetable's reference runs weigh |
| `Rame.rotatingMass` | 1.07: wheels, gears and rotors add 7 % to the mass that has to be accelerated (estimate) |
| `maxAcceleration` | 1.25 m/s² from rest, on the level, at the nominal load (published) |
| `startingEffort` | 223 kN at the rail, which is what that takes, up to `baseSpeed` 9.5 m/s (34 km/h, an estimate) |
| `tractivePower` | 2 120 kW at the rail above the base speed, where the effort falls as 1 / v |
| `maxSpeed` | 70 km/h (published); no traction above it |
| `serviceBrake` | 1.25 m/s² at F5 (estimate) |
| `emergencyBrake` | 1.78 m/s², published as 6.4 km/h a second; it also caps service and emergency braking together |
| `rollingResistance` | 0.075 N a kilogram: 7.5 kg a tonne, for tyres on steel roll ways (estimate) |
| `airResistance` | 34.8 N for every (m/s)², which is 13 kN at 70 km/h in a tunnel (estimate) |
| `curveResistance` | half the weight for every 1/m of curvature: 5 ‰ on a 100 m curve (estimate) |
| `cabSetback`, `markerSetback` | nose to driver's eye 1.92 m; nose to the middle of the side window, where the stop marker should appear, 1.33 m |

| Notch | T4 | T3 | T2 | T1 | 0 | F1 | F2 | F3 | F4 | F5 | FU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Effort | 1.0 | 0.80 | 0.55 | 0.30 | 0 | −0.20 | −0.40 | −0.60 | −0.80 | −1.0 | −1.0 + emergency |

- The realised `effort` follows the command at limited rates, which gives jerk limiting and brake build-up:
  power builds at 1.1 per second and is cut at 3.5; the brake applies at 1.7 and releases at 2.4. The emergency
  application builds at 4 per second and releases at 1.4.
- **The mass is the train's own.** `Session` sets `train.mass` at every step to the tare plus 70 kg for each
  passenger aboard, so a train that fills up along the line gets heavier.
- **The drive is matched to the load**, as the real one is by weighing the air springs:
  `availableEffort(speed:mass:)` is the effort that gives 1.25 m/s² to the train as it is loaded, up to the
  nominal load and to the power. So a notch gives the same acceleration from rest full or empty, on the
  level; over the base speed a fuller train has less of it. The brakes are matched to the load without limit:
  braking is `−effort × 1.25 + emergency × 1.78` m/s², capped at 1.78. A positive command is ignored during an
  emergency or while the interlock withholds traction.
- **The gradient is taken under each car.** A train 75 m long is rarely all on one gradient, so the slope
  and the curvature are read under the middle of each of the five cars and averaged. Gravity is
  `−9.81 × slope / 1.07` m/s²: 0.37 m/s² on a 40 ‰ gradient, the steepest there is, against 1.25 m/s² of
  traction from rest and about 0.75 m/s² at 60 km/h. Uphill at speed there is little to spare; downhill the
  train gathers speed with the controller at neutral and takes longer to stop.
- **Resistance** is the tyres' rolling resistance and the air's, `resistance(speed:mass:)`: 0.16 m/s² at
  70 km/h a third full. A curve adds `curveDrag(curvature:)` while the train moves: 0.05 m/s² on a 100 m
  curve.
- **At rest** the brakes and rolling resistance hold the train unless the net drive overcomes them, and with
  no power demanded a holding brake of 1.25 m/s² is added. The train starts only in the direction the
  reverser selects: it does not roll back down a gradient while the motors take up the load. Friction can
  stop the train but never reverse it.
- With the reverser on AR the traction acts backwards and is cut beyond 2.6 m/s.
- `isStopped` means below 0.02 m/s. Each step also records `tractionDemand`, `serviceBrakeDemand` and
  `emergencyBrakeDemand` in m/s², which the technical model turns into forces, currents and pressures, and
  what the track did: `gravity`, `resistance` and `curveDrag` in m/s², and the `gradient` and `curvature`
  under the train. The technical model makes the force balance of the MARCHE page from them
  ([train-systems.md](train-systems.md#the-two-displays)), and the self-test checks that the work the motors
  did is all accounted for ([developer-tools.md](developer-tools.md#1-automatic-services)).

## The line as operated

Positions in `Session` are distances travelled in the direction of the service; `Line.chainage(_:_:)` converts to
and from centre-line chainage. `.forward` runs from the line's first station to its last (Porte du Levant →
Porte du Couchant, increasing chainage), `.reverse` the other way, on the right-hand track. Ligne 21's
alignment is 7 617.5 m long ([`World/Line.swift`](../Cabine/World/Line.swift)).

- Every platform is 82 m long and on the right of the train. The stop marker is where the nose rests, 2.5 m
  before the end of the platform (`Line.stopPosition`).
- The line speed is 70 km/h. `Line.computeSpeedZones` adds a restriction wherever the eased curvature would give
  more than 0.9 m/s² of uncompensated lateral acceleration, that is on any curve tighter than 420 m: the limit is
  √(0.9 R), rounded down to 5 km/h, and the zone extends 5 m beyond the curve at each end. Zones apply to both
  directions. A real line's track is canted: its curves allow 1.7 m/s², so only those tighter than about 220 m
  are restricted, and the limits its data records apply as well ([lines.md](lines.md#from-data-to-a-line)).
- `speedLimit(head:direction:)` is the lowest limit anywhere under the 75 m train, so a limit applies until the
  tail has left the zone. `restrictions(ahead:direction:)` lists the lower limits starting within 400 m, for the
  automatic driver.

Derived from Ligne 21's route as it stands (forward order; in reverse the legs are the same, the other way
round):

| Leg | Stop to stop | Block signals | Curves (radius → limit) |
| --- | --- | --- | --- |
| Porte du Levant → Rue des Tanneurs | 598 m | 1 | 280 m → 55 km/h |
| Rue des Tanneurs → Place de l'Horloge | 782 m | 2 | 200 m → 45, 350 m → 60 |
| Place de l'Horloge → Jardin d'Hiver | 566 m | 1 | 160 m → 40 |
| Jardin d'Hiver → Pont aux Cygnes | 980 m | 3 | 600 m and 500 m: no restriction |
| Pont aux Cygnes → Halle aux Blés | 605 m | 2 | 120 m → 35, 140 m → 40 |
| Halle aux Blés → Carrefour Saint-Aubin | 695 m | 2 | 260 m → 55 |
| Carrefour Saint-Aubin → Passage des Lanternes | 841 m | 2 | 180 m → 45, 400 m → 65 |
| Passage des Lanternes → Cour des Messageries | 518 m | 1 | 220 m → 50 |
| Cour des Messageries → Les Trois Moulins | 883 m | 3 | 320 m → 60, 450 m: no restriction |
| Les Trois Moulins → Porte du Couchant | 668 m | 2 | 150 m → 40, 300 m → 55 |

## Signalling

Fixed-block, three-aspect signalling, one chain of signals per direction
([`Sim/Signalling.swift`](../Cabine/Sim/Signalling.swift)). `Line.makeSignals` places:

- an **entry** signal 14 m before each platform;
- an **exit** (starting) signal 6 m beyond each platform end;
- **block** signals spaced evenly between one station's exit signal and the next station's entry signal, as few
  as keep every block within 250 m (`ceil(gap / 250) − 1` of them).

That makes 41 signals per direction on Ligne 21, named in order of travel: `A 01`–`A 41` forward, `B 01`–`B 41`
in reverse.

`Signalling.update(occupied:)` recomputes every aspect from scratch: a signal is red when any occupied range
(tail to nose) overlaps the track from the signal to the next signal plus a 12 m `overlap`; the last signal
protects everything beyond it. A green signal immediately before a red one becomes yellow. `Session.signalling`
sees the traffic ahead and the player's own train. Each `Traffic` keeps its own `Signalling` for its direction:
the traffic ahead also sees the player's train, and the oncoming chain, which feeds the lamps on the other track,
sees only the oncoming trains. Automatic drivers stop 7 m before a red signal.

## Other trains

`Traffic` ([`Sim/Traffic.swift`](../Cabine/Sim/Traffic.swift)) runs trains driven by `AutoDriver`, from the same
seed as the session:

- **Ahead, same track**: one train standing at the next station unless that is the terminus (46 s left of its
  stop), and one four stations on (22 s) if there is one. No more are added.
- **Opposite track**: one train at every second station (indices 1, 3, 5, 7, 9) with `6 + (7k mod 18)` s left,
  and a new train every 150 s × 0.9–1.15 at the origin terminus (standing 20 s), as soon as every train's tail is
  more than 60 m beyond the origin stop.

Each train goes `running` → `dwelling` (doors open over 2.2 s; dwell 17–27 s, with a 14 % chance of being held a
further 15–32 s; 30 s at the last station) → `departing` (4.2 s, doors close over 2.4 s) → `running` to the next
station, or `leaving` after the last, when it runs to 28 m short of the end of the line and is removed. It stops
at its station, 7 m before a red signal, or 25 m behind any train ahead, the player's included, whatever the
signals say. Arrival counts within 1.5 m of the stop. The dwells and holds are what make the player meet yellow
and red aspects.

## Speed supervision and signal protection

Speed supervision compares the speed with `speedLimit(head:)`:

- more than 1.4 m/s (5 km/h) over: `overspeed`. The SURVITESSE lamp flashes, the alarm sounds and a warning gives
  the limit. It clears at 1.4 m/s over or less.
- more than 2.8 m/s (10 km/h) over, except on Relaxed: emergency brake (`.overspeed`), 80 points, once per
  application.

A signal counts as passed at danger when the nose has just gone past (within 40 m, above 0.2 m/s) the signal that
was first ahead on the previous step and showed red then; each signal is judged once. On Relaxed this costs
60 points and a message. On Standard and Expert it costs 150 points and applies the emergency brake (`.signal`).

## Vigilance device

Expert only, above 1.5 m/s and only while the driver is driving. Any `activity` or the VIGILANCE button resets
the timer. After 26 s the VIGILANCE lamp and button flash and the alarm sounds; at 31 s the emergency brake applies
(`.vigilance`, 60 points). Below 1.5 m/s the timer resets.

## Emergency braking

The driver applies the emergency brake with the controller at FU or with the mushroom (latched until pressed
again). Supervision applies it through `EmergencyCause`: `.signal`, `.overspeed` or `.vigilance`. (`.driver` is
declared but never set; the driver's applications act directly in `step`.) Either way traction is cut, the
emergency brake builds up to 2.1 m/s² within a quarter of a second, automatic driving lets go, and the next stop
loses 50 comfort points if the train was above 1 m/s. Automatic applications release themselves 2.5 s after the
train comes to rest, with the release sound and "Brakes released. Proceed with caution."; the driver's last as
long as the mushroom or FU does.

## Doors and passengers

The door sequence (`DoorPhase`) is `closed` → `opening` (2.2 s) → `open` → `warning` (1.9 s, buzzer) → `closing`
(2.5 s) → `closed` (locked sound). An opening request during the warning or while the doors are closing opens them
again. FERMETURE only acts on open doors.

- **Interlocks**: the doors stay locked while the train moves, on every level. An opening away from a correct
  berth or on the left (track) side is blocked with an explanation on Relaxed. On Standard and Expert the doors
  open and the mistake is charged: wrong side 150, partly off the platform 100, away from any platform 120.
- **Berthing**: arrival is recognised when the train comes to rest where the doors may safely be opened
  (`atPlatform`): within 3.5 m of the marker (`platformTolerance`), with the whole train alongside the
  platform (±0.5 m), which makes the window 3.5 m short to 3.0 m long. The chime sounds, OUVERTURE DROITE
  flashes, PA lets go, and the journal records it. Moving off the berth without opening the doors cancels the
  arrival.
- **Station stop**: the first correct opening scores the stop and exchanges passengers: 28 % alight (everyone at
  the terminus), waiting passengers board up to the 560 capacity, and boarding takes 7 s plus 1 s per
  9 passengers exchanged. Boarding only progresses while the doors are open. Every station but the terminus
  starts with 18–87 waiting; the run begins at the start platform with that station's passengers already boarding.
- **DÉPART lamp** (`departureReady`): the stop has begun, boarding is complete, it is not the terminus, and the
  scheduled departure is at most 4 s away. Completing boarding rings the departure bell; at the terminus it ends
  the service.
- **Closing early**: closing before boarding is complete costs 40 points, once per stop.
- **Departure**: with the doors closed and the train above 0.6 m/s the stop ends, a departure more than 10 s early
  costs 30 points, and the next station is announced.
- **Missed stations**: when the nose is 20 m past a platform that was not served, 200 points ("was not served" if
  the train had stopped there, "Did not stop at" otherwise), and the service moves on to the next station.

## Driving modes

The CONDUITE selector has three positions (`DrivingMode`). Automatic driving needs the controller at 0, the
reverser on AV and no emergency application (`automaticDrivingObstacle`); when one of these is missing, the
attempt is refused with a message saying which.

- **CM** (*conduite manuelle*, manual driving): the driver drives.
- **PA** (*pilotage automatique*): DÉPART with the doors closed hands the train to `AutoDriver`, which runs to the
  next stop and lets go on arrival. The driver works the doors and gives every departure; PA does not wait for
  the timetable, so leaving early is still charged.
- **CA** (*conduite automatique*): the train takes over by itself once the selector has rested on CA for 0.8 s
  (`selectorSettle`), so turning the selector through CA does nothing. It opens the right-hand doors 0.8 s after
  coming to rest at the marker, closes them once `departureReady` holds and the starting signal is not at danger,
  and holds the train with `standingBrake` until the doors are locked, the scheduled departure has come and the
  starting signal has cleared. While the starting signal holds it, the desk shows ATTENTE SIGNAL. Under CA the
  train presses the same door buttons as the driver, so every interlock, sound and score is unchanged.

**The controller follows the automatic driver.** While it has the train, under PA or CA, the lever on the desk
moves by itself to the notch nearest what `AutoDriver` asks for (`Session.automaticCommand`,
`TrainSpec.notch(nearest:from:)`): forward to T4 to pull away, back through the braking notches into a
station, F3 or F4 while CA holds the train at a platform. It moves a detent every 0.07 s, with its click, and
a command that lies between two notches leaves it where it is, so it does not rock. The SERVICE page shows
the notch the lever is in. Only the lever is moved: `DriverInput.notch`, the driver's own position, stays at
0, and the train does exactly what the automatic driver asks, not what the nearest notch would give. When the
automatic driver lets go the lever returns to the driver's position; when the driver takes the lever it is
theirs from the notch it stood in (`Cab.takeLever`, `Game.workLever`). This is the game's way of showing what
the automatic driver is doing: nothing we have read says the real controller moves by itself.

Hand-over rules (`updateAutomaticDriving`):

- Moving the controller, wherever that leaves it (`DriverInput.controllerMoved`), taking the reverser off AV or
  any emergency application releases the train. Under CA it then stays with the driver (`takenOver`) until
  DÉPART is pressed with the obstacle cleared; under PA the driver simply has control. Returning the
  controller to 0 and pressing DÉPART in the same instant hands the train over: it does not take it back.
- Selector to CM: released at once. PA up to CA on the move: the train keeps itself and carries on under CA. CA
  down to PA on the move: PA carries on to the next stop. CA down to PA while standing at a platform: released,
  because PA only has the train between a departure and the next platform.
- The DÉPART button flashes when the train is waiting for it (PA: doors closed at a stop; CA: after a take-over)
  and glows while automatic driving has the train, as does the PA lamp. Mode changes and engagements go into the
  journal.

## The automatic driver

`AutoDriver.command(speed:limit:restrictions:stopDistance:grade:)` returns an effort from −1 to +1 and drives PA,
CA, every traffic train and the timetable's reference runs. Under PA and CA its target is the next stop (the one
after the current station once that has been served), or 7 m before a red signal ahead if that comes first.

1. The allowed speed is the limit less 0.9 m/s (at least 1.5 m/s), lowered for each restriction ahead to
   `√(target² + 2 b d)` with the planning deceleration `b` = 0.80 m/s² and 6 m in hand, and for the stop to
   `√(2 b d) + 0.25`.
2. Within 0.12 m of the stop and below 0.5 m/s it returns `standingBrake` (−0.7). Below 0.7 m/s and more than
   0.6 m short it creeps (0.45, or 0.25 inside the last 3 m) rather than stopping short.
3. It brakes when above the allowed speed, or when the deceleration needed for a restriction or for the stop (looked
   at from 500 m) exceeds 0.6 m/s²: the service brake supplies what coasting (resistance and gradient) does not.
4. More than 1.4 m/s below the allowed speed it applies full power; otherwise just enough to balance resistance and
   gradient, trimmed by the remaining margin.

The self-test fails a PA or CA service whose stops are more than 0.6 m off the marker.

## Timetable

`Session.buildTimetable` makes a reference run for each leg from the start station: a fresh `TrainBody` driven by
`AutoDriver` on clear track, in 0.1 s steps, until it rests within 1 m of the next stop (at most 400 s). The
scheduled run is that time × 1.14 (× 1.06 on Expert) + 3 s. The clock starts at 08:42:00, the first departure is
28 s into the run, and each later stop has a 25 s dwell (`scheduledDwell`). Each leg also keeps its reference
average speed. Changing the line or `TrainSpec` therefore changes the timetable with it.

`scheduleDeviation` is measured against the scheduled departure while the train is at a platform, and while it is
running, against the scheduled arrival projected from the distance left at the leg's reference speed. The desk
display and HUD show it; the Line Inspector's Timetable tab lists the times.

## Scoring

Every station stop after the start station is scored once, at its first correct door opening (`StopReport`):

| Part | Points |
| --- | --- |
| Accuracy, from the distance to the marker | ≤ 0.5 m: 100 · ≤ 1 m: 85 · ≤ 2 m: 60 · beyond: 30 |
| Punctuality, from the arrival delay at door opening | up to 10 s late (or early): 100, then 1.25 fewer per second, 0 at 90 s late |
| Comfort | 100, less 20 per harsh event, less 50 if the emergency brake was used above 1 m/s |

Harsh events are only counted while the driver drives: braking at F3 or harder within 1 s of having power at above
3 m/s, and each application of F5 or FU above 6 m/s. They reset at every stop.

| Penalty | Points |
| --- | --- |
| Collision with the train ahead (ends the service) | 500 |
| Station not served, or run through | 200 |
| Signal passed at danger (Standard, Expert / Relaxed) | 150 / 60 |
| Doors opened on the wrong side | 150 |
| Doors opened away from a platform | 120 |
| Doors opened with part of the train off the platform | 100 |
| Speed supervision brake application | 80 |
| Vigilance device not acknowledged | 60 |
| Doors closed on boarding passengers | 40 |
| Left more than 10 s early | 30 |

`ScoreSheet.total` is the stops' points less the penalties; `maximum` is 300 per stop, so 3 000 for a run from one
terminus of Ligne 21 to the other, and 8 400 on ligne 4, the line with most stations. 2.2 s after the service
finishes, `AppModel` shows the summary.

## Difficulty

| | Relaxed | Standard | Expert |
| --- | --- | --- | --- |
| Unsafe door opening | blocked, with a reason | opens, penalty | opens, penalty |
| 5 km/h over the limit | warning and alarm | warning and alarm | warning and alarm |
| 10 km/h over the limit | nothing more | emergency brake, 80 | emergency brake, 80 |
| Signal passed at danger | 60, no brake | emergency brake, 150 | emergency brake, 150 |
| Vigilance device | off | off | alarm at 26 s, brake at 31 s |
| Timetable margin | × 1.14 | × 1.14 | × 1.06 |

The other penalties apply on every level.

## What the desk shows

`Game.syncCabFromSession` drives the lamps (flashing ones at 0.7 s): HT always lit; PORTES while the doors are not
closed; FREIN above 0.25 bar in the leading car's brake cylinders; FU during any emergency application; VIGILANCE
and SURVITESSE flashing during their alarms; PA while automatic driving has the train; DÉPART with
`departureReady`. OUVERTURE DROITE flashes when the doors may be opened at a stop, and FERMETURE when departure is
ready. The desk display's message line shows the first that applies of FREINAGE D'URGENCE, SURVITESSE, ATTENTE
SIGNAL, CONDUITE AUTO or PILOTAGE AUTO, INVERSEUR SUR AR or INVERSEUR AU NEUTRE (standing only), and DÉPART
AUTORISÉ. While control hints are on in Settings, `Game.coach` walks the driver through the first run of each
service in five prompts (none while automatic driving has the train).

The SERVICE page also says what lies before the train: the next signal with its aspect and distance, the
next lower limit and how far off it begins (within 1 250 m), the gradient under the train in thousandths, and
how full the train is. `CabDisplayData.describeRoute(_:line:)` fills those in, in steps coarse enough that
the page is not redrawn at every frame. The PROFIL and LIGNE pages draw the line itself from a `RouteView`
([`Cab/RouteView.swift`](../Cabine/Cab/RouteView.swift)), a picture of the session that `Game` takes about
six times a second while one of them is showing.

![Service display, SERVICE page: next stop and distance, departure, deviation, limit and load, then the signal ahead, the next limit and the gradient](images/display-service.png)

## Real-world basis

The `DrivingMode` comments state the model: PA works as on lines that keep a driver in the cab, and CA as on
driverless lines; the README notes that the split of duties follows RATP's own account of its GoA2 and GoA4 lines.
The header of `Line.swift` says stations sit on humps, as on many classic metro lines. The train's systems are
modelled on the MP 89 CC ([train-systems.md](train-systems.md)), and so is its motion: the starting
acceleration, the top speed, the emergency deceleration and the mass are the published ones, and the
resistances and the service braking rate are estimates ([above](#the-trains-motion)). The code claims no
real-world source for the other operating figures on this page (signal spacing, door timings, supervision
thresholds, scoring).

## Changing it

- **A new rule or penalty**: add it to `updateSupervision`, `updateDoors` or `updateStationLogic`. Charge with
  `penalise(_:_:)` and tell the driver with `say(_:_:)`; both take a `LocalizedStringResource`, so add the French
  to [`Localizable.xcstrings`](../Cabine/Localizable.xcstrings). Raise sounds with `events.append(.sound(...))`.
- **Times and margins**: `scheduledDwell`, the 1.14 and 1.06 margins in `buildTimetable`, `platformTolerance`,
  the door durations in `updateDoors` (and the matching slide lengths in `Synth`, see [audio.md](audio.md)).
- **Train performance**: `TrainSpec` moves the player's train, the traffic and the reference runs together, so
  the timetable follows. Check the technical model's ranges in the self-test too.
- **Signals**: the 14 m, 6 m and 250 m figures are in `Line.makeSignals`; `Signalling.overlap` is 12 m.
- **Route and stations**: change `Line.init`. Stops, platforms, signals, speed zones and the timetable are all
  derived from it.
- **Test**: run `--selftest` ([developer-tools.md](developer-tools.md)). It runs a PA and a CA service each way
  (failing on any penalty, a stop more than 0.6 m off or an unfinished service), the hand-over rules, and a careful
  manual drive (failing on any penalty, a stop more than 2 m off, or an arrival more than 25 s late).
  `Session.debugMove(to:)`, `debugSetSpeed(_:)` and `debugSetPassengers(_:)` place the train for captures and tests.

## File map

| File | What it holds |
| --- | --- |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | `Session`: the step, doors, hand-over, supervision, vigilance, station logic, timetable, scoring; `Difficulty`, `DrivingMode`, `DriverInput`, `EmergencyCause`, `SoundCue`, `StopReport`, `Penalty`, `ScoreSheet` |
| [`Sim/TrainPhysics.swift`](../Cabine/Sim/TrainPhysics.swift) | `TrainSpec`, `TrainBody` (longitudinal dynamics), `AutoDriver` |
| [`Sim/Signalling.swift`](../Cabine/Sim/Signalling.swift) | Signal placement, stop positions, gradients and limits along a direction, aspects from occupancy |
| [`Sim/Traffic.swift`](../Cabine/Sim/Traffic.swift) | The other trains: spawning, dwell, phases, keeping their distance |
| [`World/Line.swift`](../Cabine/World/Line.swift) | A line's stations, platforms, speed zones, substations and directions of travel; Ligne 21's route |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | Input to `DriverInput`, the fixed-rate stepping, events to toasts and sounds, lamps and desk display text, coaching |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | The self-test's PA, CA, hand-over and manual-drive checks |
| [`UI/Panels.swift`](../Cabine/UI/Panels.swift) | Line Inspector (timetable, score) and the end-of-service summary |
