# Operations

How a service is run and judged: the `Session` that owns the player's train, the motion model it shares with
the other trains, signalling and traffic, speed supervision, signal protection and the vigilance device, doors,
the passengers aboard and those waiting on the platforms, the three driving modes and who has the train when,
putting a stabled train into service, the timetable and the score. The controls themselves are listed in
the README ([Driving](../README.md#driving)); what happens under the floor is in
[train-systems.md](train-systems.md), the rame's link to the control centre and the driver's radio in
[pcc-link.md](pcc-link.md), and the line's geometry, its lineside furniture and the people seen on its
platforms in [world.md](world.md).

## Where it runs

A service is one `Session` ([`Sim/Session.swift`](../Cabine/Sim/Session.swift)), a `Sendable` value type owned by
`Game`. `Game.startRun(direction:difficulty:startStation:seed:prepare:)` creates it; normal play seeds it from
the clock, while offscreen captures and the self-test use seed 21 (seed 1 where the self-test drives the game
itself). The seed also says which set of the fleet works the service
([train-systems.md](train-systems.md#the-set-that-works-a-service)). `Session.init` also takes how often the
link to the control centre goes wrong (`incidents`, [pcc-link.md](pcc-link.md#faults)), whether the
service begins with the train stabled (`prepare`, [below](#putting-a-train-into-service)), and whether its
other trains and its movement authority are a real control centre's (`supervised`: PCC mode,
[pcc-link.md](pcc-link.md#pcc-mode-a-real-control-centre)). Behind the start
screen an idle `Session`
(forward, Standard) runs with neutral controls, and its messages and sounds are dropped. A session runs on
whichever line the game has loaded ([lines.md](lines.md)); the figures on this page are Ligne 21's unless they
say otherwise.

`Game.stepSimulation` advances it at a fixed 120 Hz from an accumulator (a frame's `dt` is first clamped to
0.1 s). Every sub-step gets a `DriverInput` read from the cab; button edges and `activity` go to the first
sub-step of the frame only. Afterwards `Game` drains `Session.events`: a `.message` becomes a HUD toast (three at
most), a `.sound` joins `pendingSounds` for the [audio engine](audio.md), and the state of the signals of both
directions, each showing its aspect or cancelled, is pushed to the lineside lamps. The self-test calls
`Session.step` directly at 1/60 s, and `--simulate` at 1/30 s ([developer-tools.md](developer-tools.md)).

| `DriverInput` field | Comes from | Meaning |
| --- | --- | --- |
| `notch` | controller | −6 (FU) … −1 (F1), 0, +1 (T1) … +4 (T4) |
| `reverser` | INVERSEUR | −1 AR, 0 neutral, +1 AV (`cab.reverser − 1`) |
| `mode` | CONDUITE selector | `DrivingMode`: `.manual` (CM), `.semiAutomatic` (PA), `.automatic` (CA) |
| `emergency` | red mushroom | latched; `B` or `⌫` toggles it |
| `horn`, `headlights`, `cabLight` | AVERTISSEUR, ÉCLAIRAGE | passed on to the technical model |
| `vigilance`, `depart`, `openLeft`, `openRight`, `closeDoors` | push buttons | true only on the step the button goes down |
| `activity` | any deliberate control movement | resets the vigilance device; looking around and zooming do not count |
| `controllerMoved` | controller | true only on the step the driver moves it: what takes the train back from the automatic driver |
| `radioCall`, `radioAcknowledge`, `radioEmergency` | APPEL, ACQUIT, URGENCE | true only on the step the button goes down ([pcc-link.md](pcc-link.md#the-radio-between-driver-and-centre)) |
| `report` | Radio menu | a coded report to send to the control centre, on that step only |
| `serviceSwitch` | MISE EN SERVICE | where the service switch stands: true on 1 |
| `breakers` | DISJONCTEURS | true only on the step the button goes down |
| `loadShedding` | DÉLESTAGE | where the load-shedding switch stands: true on 1, where the low-voltage load is shed ([below](#load-shedding)) |

## One step

`Session.step(dt:input:line:)` does the following, in this order:

1. If the service has finished, the train brakes to rest (command −1, level track), the technical model and
   the link to the control centre are updated, and nothing else happens.
2. `elapsed` advances, and `prepare` carries the step in hand of a train that is being put into service
   ([below](#putting-a-train-into-service)).
3. The traffic ahead steps (it sees the player's train, and whether it holds a movement authority), then the
   oncoming traffic, then `signalling.update` recomputes every aspect from the occupied track and which
   signals are cancelled ([Signalling](#signalling)), and `gather` brings people onto the platforms
   ([below](#passengers-and-platforms)). In PCC mode the two are not stepped: they take their trains from
   the control centre's picture (`Traffic.follow`).
4. Under CA with the train driving itself, `workDoors` presses the door buttons in a copy of the input.
5. `updateDoors` runs the door sequence.
6. `updateSupervision`: the loss of the movement authority, the braking curves to the end of it
   (`superviseAuthority`), hand-over between driver and train (`updateAutomaticDriving`), speed supervision,
   signals passed at danger, the vigilance device, and the release of automatic emergency applications.
7. The driving command: `TrainSpec.effort(forNotch:)`, replaced by `Line.automaticCommand` while automatic driving
   has the train. The emergency brake applies if any `EmergencyCause` is set, at FU, or with the mushroom latched.
8. Traction interlock: power only with the doors proven closed, the reverser off neutral, no emergency, and
   the train in service.
9. Comfort bookkeeping (manual driving only, see [Scoring](#scoring)).
10. `TrainBody.step` moves the train.
11. Running into the train ahead (gap under 0.4 m) ends the service on the spot, with a 500-point penalty.
12. `stroll` lets a passenger walk from a crowded car to the next; then `updateSystems` hands the motion and
    its surroundings to `TrainSystems.step`, including the passengers in each car and what nearby trains
    draw from the line (each weighted by `exp(−distance / 2 500 m)`), which limits regeneration.
13. `updateStationLogic`: arrival, boarding, departure and platforms passed without stopping.
14. `updateLink` tells the link to the control centre where the train is, what it is doing, what authority
    the zone controller has for it and what the driver does with the radio; it enters what has happened to
    the link in the train's journal and tells the driver of it ([pcc-link.md](pcc-link.md)). What the session
    takes back is the movement authority the train holds, which the next step runs on, and the centre's
    answer to a radio check, which passes that step of putting a train into service.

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
  before the end of the platform (`Line.stopSetback`, `Line.stopPosition`).
- The line speed is 70 km/h. `Line.computeSpeedZones` adds a restriction wherever the eased curvature would give
  more than 0.9 m/s² of uncompensated lateral acceleration, that is on any curve tighter than 420 m: the limit is
  √(0.9 R), rounded down to 5 km/h, and the zone extends 5 m beyond the curve at each end. Zones apply to both
  directions. A real line's track is canted: its curves allow 1.7 m/s², so only those tighter than about 220 m
  are restricted, and the limits its data records apply as well ([lines.md](lines.md#from-data-to-a-line)).
- `speedLimit(head:direction:)` is the lowest limit anywhere under the 75 m train, so a limit applies until the
  tail has left the zone. `restrictions(ahead:direction:range:)` lists the lower limits that begin within a
  range ahead of the nose, and `released(behind:direction:)` those that the tail has run clear of within the
  last 250 m; `automaticCommand(speed:at:direction:stopAt:)` puts them to the automatic driver
  ([below](#the-automatic-driver)).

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

The trains are kept apart by CBTC, communications-based train control, in moving block
([`Sim/CBTC.swift`](../Cabine/Sim/CBTC.swift)). Every train reports where it is by radio several times a
second ([pcc-link.md](pcc-link.md)). From those reports a zone controller gives each train a movement
authority: leave to run as far as a point it names, and no further. That point moves forward as the train
ahead does, so a train follows the one ahead at the distance it needs to stop in, where fixed blocks would
hold it a whole block back. What the driver may do is shown in the cab, not at the trackside
([What the desk shows](#what-the-desk-shows)). The lineside signals stay where they are, dark: they are what
a train falls back on when it has no authority ([below](#the-lineside-signals)).

### The movement authority

`Session.zoneAuthority` is the authority the zone controller has for the driver's train at that moment, a
`MovementAuthority`: the travel distance at which it ends (`end`) and what ends it (`limit`). It ends at the
nearest of:

- the rear of the train ahead, less what that train's report of its position may be out by, less
  `CBTC.safetyMargin`, 25 m (`.train`, with the number of its set);
- the end of the track (`.endOfLine`): `Session.endOfTrack`, 20 m beyond the last platform or 15 m short of
  the end of the line, whichever is further;
- `CBTC.horizon`, 1 500 m ahead of the nose, beyond which the way is simply clear (`.horizon`).

A train sets its position right at the beacons it passes, which lie where the signals stand, and counts its
wheels between them. `CBTC.uncertainty(sinceBeacon:)` is what its report may be out by: 1.5 m at a beacon
and 2 m more for every hundred run since, 8 m at most.

The authority reaches the train by radio. The session hands it to the link at every step
(`PCCLink.Input.authority`); the train holds the last one that got through, for as long as it is being
renewed (`PCCLink.authority`, [pcc-link.md](pcc-link.md#the-movement-authority)). `Session.underControl` is
true while a train in service holds one: it then runs on its authority, and the signals ahead of it are
cancelled. Only the driver's train has a link that is modelled; the other trains are taken to hold an
authority always.

In PCC mode the zone controller is a real control centre's. `Session.centreAuthority` then stands in for
`zoneAuthority`: the authority that control centre last sent for the train's track, while it is still
fresh, ending no further than the terminus of the service. What ends it may then also be an order of the
control centre's (`MovementAuthority.Limit.order`, ORDRE DU PCC): it is holding the train, or its line is
stopped. Everything downstream is unchanged: the authority still comes by the link, and the braking curves
are still drawn to the end of it ([pcc-link.md](pcc-link.md#what-changes-in-the-game)).

### The braking curves

The train's own equipment works out, at every step, how fast the train may be going and still stop short of
the end of its authority (`superviseAuthority`). `CBTC.stoppingSpeed(distance:rate:delay:)` is the speed
from which a train stops in a distance, braking at a rate after running on for a delay at that speed:
`−rate × delay + √(rate² × delay² + 2 × rate × distance)`. Three curves are drawn from it, each to a point
short of the end of the authority:

| Curve | Braking | Delay | Short of the end by | What it is for |
| --- | --- | --- | --- | --- |
| `CBTC.interventionSpeed(distance:)` | `guaranteedBrake`, 1.2 m/s² | `brakeDelay`, 1.0 s | `cushion`, 3 m | Above it the equipment brakes the train itself |
| `CBTC.warningSpeed(distance:)` | `warningBrake`, 0.9 m/s² | `warningDelay`, 2.5 s | `cushion`, 3 m | Above it a driver is warned |
| The automatic driver's own | 0.60 m/s², its `approachDeceleration` | | `stoppingShort`, 6 m | Where it stops |

The guaranteed rate is two thirds of the emergency brake's 1.78 m/s², what the equipment can count on in
any conditions. With 100 m of authority left the intervention curve stands at 51 km/h and the warning curve
at 40 km/h.

- `authorityRoom` is the distance from the nose to the end of the authority and `permittedSpeed` the
  intervention speed there; the cab shows both.
- **Warning.** A driver above 0.5 m/s and more than 0.2 m/s over the warning curve is told "Brake: the end
  of your movement authority is close", with the warning beep (`curveWarning`). The automatic driver is
  not warned.
- **Intervention.** A train above 0.5 m/s and more than 0.2 m/s over the intervention curve is braked in
  emergency (`EmergencyCause.endOfAuthority`), and stops short of the end whatever the driver does. A driver
  who let it come to that is charged 100 points. Under Relaxed rules nothing brakes the train: the driver
  is only warned.
- **The automatic driver** stops 6 m short of the end, which is 31 m and the uncertainty behind the train
  ahead. It follows the end of the authority smoothly as that moves away (`followedEnd`), and takes it at
  once when it comes nearer.
- **At a platform** the train that drives itself under CA does not leave with less than
  `CBTC.departureRoom`, 40 m, of authority ahead of its nose (`departureBarred`, `heldAtPlatform`): the
  train ahead is still close. For a train on the signals `departureBarred` is the starting signal at danger;
  the automatic driver never has such a train, and it only tells the control centre that the train is held.

### Losing the authority

A train that was under CBTC and has lost its authority, above 0.5 m/s, is braked in emergency by its own
equipment, whoever is driving (`EmergencyCause.communication`): it does not know how far it may go, and
the signals it has been passing were dark. Nobody is charged for it. The signals ahead are then lit for it,
and the driver carries on by hand on them, in fixed blocks, until the train has an authority again. Under
Relaxed rules the equipment brakes nothing, and a driver is only told. A train that the automatic driver has
is stopped all the same, by the automatic driver itself: it does not let go of a moving train, which nobody
would then be driving, but brings it to a stand with the full service brake and lets go there
(`haltingForAuthority`; [Driving modes](#driving-modes)). What makes a train lose its authority is in
[pcc-link.md](pcc-link.md#faults).

### The lineside signals

Fixed-block, three-aspect signalling, one chain of signals per direction
([`Sim/Signalling.swift`](../Cabine/Sim/Signalling.swift)). `Line.makeSignals` places:

- an **entry** signal 14 m before each platform;
- an **exit** (starting) signal 6 m beyond each platform end;
- **block** signals spaced evenly between one station's exit signal and the next station's entry signal, as few
  as keep every block within 250 m (`ceil(gap / 250) − 1` of them).

That makes 41 signals per direction on Ligne 21, named in order of travel: `A 01`–`A 41` forward, `B 01`–`B 41`
in reverse.

`Signalling.update(occupied:controlled:)` recomputes every aspect from scratch: a signal is red when any
occupied range (tail to nose) overlaps the track from the signal to the next signal plus a 12 m `overlap`;
the last signal protects everything beyond it. A green signal immediately before a red one becomes yellow.
It also works out which signals are cancelled (`cancelled`). A signal is for the train that will reach it
next, the one whose nose is nearest behind it, and it is cancelled when that train holds a movement
authority: it shows no aspect, and a cross is lit below it ([world.md](world.md#lineside-equipment)). The
other trains always hold one, so in ordinary running every signal ahead of the driver's train is dark with
its cross, and the signals light for it only when it has lost its authority.

`Session.signalling` sees the traffic ahead and the player's own train. Each `Traffic` keeps its own
`Signalling` for its direction: the traffic ahead also sees the player's train, and the oncoming chain,
which feeds the lamps on the other track, sees only the oncoming trains. A train that is running on the
signals is held to them by signal protection
([below](#speed-supervision-and-signal-protection)); the automatic driver does not take a train that has no
authority.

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
station, or `leaving` after the last, when it runs to 28 m short of the end of the line and is removed. The
other trains run in moving block too. Each stops at its station, or 31 m behind any train ahead, the
player's included (`CBTC.safetyMargin` and `CBTC.stoppingShort`), whatever the lineside signals would show:
so the player may come up close behind one of them. Arrival counts within 1.5 m of the stop. The dwells and
holds are what bring the player up behind a train. `Traffic.hold(after:for:)` keeps the train ahead at its
platform for longer, for the self-test (`Session.debugHoldAhead(for:)`).

In PCC mode none of this is the game's doing. The two `Traffic`s begin empty and are told their trains five
times a second by the control centre (`Traffic.follow`), which drives its automatic rames by these same
figures, which it holds with the line ([lines.md](lines.md#a-line-in-a-control-centres-library)); another
Cabine's train is among them, where it really is.

## Speed supervision and signal protection

Speed supervision compares the speed with `speedLimit(head:)`:

- more than 1.4 m/s (5 km/h) over: `overspeed`. The SURVITESSE lamp flashes, the alarm sounds and a warning gives
  the limit. It clears at 1.4 m/s over or less.
- more than 2.8 m/s (10 km/h) over, except on Relaxed: emergency brake (`.overspeed`), 80 points, once per
  application.

Signal protection is for a train that is running on the lineside signals. A signal counts as passed at danger
when the nose has just gone past (within 40 m, above 0.2 m/s) the signal that was first ahead on the previous
step, which showed red then and was lit for the train; each signal is judged once. On Relaxed this costs
60 points and a message. On Standard and Expert it costs 150 points and applies the emergency brake (`.signal`).
A train under CBTC passes its signals cancelled, and is held instead to the braking curves of its movement
authority ([above](#the-braking-curves)).

## Vigilance device

Expert only, above 1.5 m/s and only while the driver is driving. Any `activity` or the VIGILANCE button resets
the timer. After 26 s the VIGILANCE lamp and button flash and the alarm sounds; at 31 s the emergency brake applies
(`.vigilance`, 60 points). Below 1.5 m/s the timer resets.

## Emergency braking

The driver applies the emergency brake with the controller at FU or with the mushroom (latched until pressed
again). Supervision applies it through `EmergencyCause`: `.signal`, `.overspeed`, `.vigilance`,
`.endOfAuthority` when the train gets above the braking curve to the end of its movement authority,
`.communication` when it loses that authority on the move ([Signalling](#signalling)), or `.centre` when
the operator of a real control centre applies it, in PCC mode. (`.driver` is
declared but never set; the driver's applications act directly in `step`.) Either way traction is cut, the
emergency brake builds up to 1.78 m/s² within a quarter of a second, automatic driving lets go, and the next
stop loses 50 comfort points if the train was above 1 m/s. One application is charged to nobody: the train's
own answer to a lost movement authority costs no penalty, and no comfort points either as long as nothing
else has applied the emergency brake with it (`byLinkAlone`). Automatic applications release themselves
2.5 s after the train comes to rest, with the release sound and "Brakes released. Proceed with caution."; the
driver's last as long as the mushroom or FU does, and a control centre's until its operator lets it off,
which costs the driver nothing either.

What moves the train again after a control centre's application depends on who had the train
(`Session.receive`). Under CA, when the operator's is the only application and nobody in the cab has braked
or taken hold of the controls (`stoppedByCentreAlone`), the stop is not a take-over: the automatic driver
lets go for as long as the brake is on, and takes the train again when it comes off, with nothing asked of
the driver ("Fully automatic driving engaged"). A driver who had taken the train back under CA, and one whom
PA was carrying between two stations, are told with the release to press DÉPART; under CM the driver is told
that the train is theirs. [Real-world basis](#real-world-basis) says where that comes from.

## Doors and station stops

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
- **Station stop**: the first correct opening scores the stop and settles who is to get out of each car and
  who is to get in ([below](#passengers-and-platforms)). The stop takes 7 s plus 1 s per 9 passengers it
  moves (`boardingDuration`), and `boarding`, its progress from 0 to 1, only advances while the doors are
  open. The run begins at the start platform with the doors open and that station's passengers already
  boarding, unless the driver is to put the train into service
  ([below](#putting-a-train-into-service)): the doors are then shut, and stay shut until the last step.
- **DÉPART lamp** (`departureReady`): the stop has begun, boarding is complete, it is not the terminus, and the
  scheduled departure is at most 4 s away. Completing boarding rings the departure bell; at the terminus it ends
  the service.
- **Closing early**: closing before boarding is complete costs 40 points, once per stop. Whoever had not yet
  moved stays where they were: aboard, or on the platform.
- **Departure**: with the doors closed and the train above 0.6 m/s the stop ends, a departure more than 10 s early
  costs 30 points, and the next station is announced.
- **Missed stations**: when the nose is 20 m past a platform that was not served, 200 points ("was not served" if
  the train had stopped there, "Did not stop at" otherwise), and the service moves on to the next station.

## Passengers and platforms

Passengers are whole people, counted car by car, and the platforms fill between trains. All of it is in
`Session`. The numbers are the game's own estimates: as the comment on `usualGap` says, they are chosen
together to leave a train that keeps its place about a third full.

**Aboard.** `carPassengers` holds the number in each car, leading car first, and `passengers` is their sum.
`TrainSystems` is given the same counts (`Input.carPassengers`), so the saloons, the masses and the loads on
the displays are these people ([train-systems.md](train-systems.md#saloons-and-passengers)), and `train.mass`
follows their total.

**On the platforms.** `waiting` holds those on the platform of each station of the run.

- Every station but the terminus has its usual number, 18 to 87, drawn from the seed; nobody waits at the
  terminus. People come onto each platform all the time, at the rate that brings its usual number in
  `usualGap`, 105 s: about what a train of the service runs behind the one ahead by. `gather(dt:)` adds
  them a whole person at a time, and no platform holds more than `platformCrowd`, 180.
- The driver's train is one of a service, and the trains ahead take whoever is waiting. Those that are run
  as trains ([Other trains](#other-trains)) take 6 people a second (`doorwayFlow`, through the fifteen
  doorways of a train) while they stand at a platform with their doors open. The rest of the service ahead
  is not run as trains: it is a time for each platform, `clearedAt`, at which the platform is emptied, every
  105 s until 105 s before the driver's train is due there. So a train that keeps time finds about the usual
  number, one close behind another finds few, and a late one finds a crowd.
- When a run begins, the start platform holds its usual number, who are boarding, or who wait for the doors
  of a train that the driver is to put into service; the next, where a train stands with its doors open, a
  quarter of its own; and each one further on what has gathered since the service ahead last cleared it.

**At a stop.** The first correct door opening (`beginStationStop`) makes a `PassengerExchange`: for each car,
those who are to get out and those who are to get in, and how many of each have done so.

- 28 % of those aboard get out, everyone at the terminus, shared between the cars in proportion to who is in
  each.
- Those waiting get in, up to the train's 560 places (`TrainSpec.capacity`). `boardingShares(station:)` says
  how they share themselves between the cars: most of them near the way in, which opens beside the fourth
  car at every platform, the fewest at the head of the train, with a draw of 0.8 to 1.2 for each car that
  changes from station to station. No car takes more than 1.2 times its places (`room(in:)`); what one
  cannot take goes to the others.
- `share(_:weights:room:)` does both sharings in whole people, settling the fractions by largest remainder.
- `exchangePassengers` moves them as the stop goes on: those getting out during the first 45 % of it, those
  getting in from 30 % to 90 %, so that the doorways clear first and nobody is still stepping in as the
  doors close. With nobody to get out, boarding runs from the start to 90 %. Each one who gets in leaves
  `waiting`.
- People who come onto the platform while the train stands there with its doors open reach the doors 6 s
  later (`latecomerWalk`) and get in if there is room, by the car that most people board by
  (`boardLatecomers`). There are none at the terminus.

**Between stations.** Every 3 s, with the doors closed and the train above 2 m/s, `stroll` lets one passenger
walk through to the next car if the loads of the two differ by more than 12 % of their places: the gangways
are open from end to end.

`debugSetPassengers(_:)` puts a number aboard for a capture (`--pax`), shared between the cars by their
places. The figures seen on the platforms are drawn from these counts by `Crowd`, which decides none of them
([world.md](world.md#people)).

## Driving modes

The CONDUITE selector has three positions (`DrivingMode`). Automatic driving needs the train in service, the
controller at 0, the reverser on AV, no emergency application, and a train that has signed in to the
network and holds a movement authority from its zone controller
([pcc-link.md](pcc-link.md#the-movement-authority)). `automaticDrivingObstacle` checks them in that order;
when one is missing, the attempt is refused with a message saying which.

- **CM** (*conduite manuelle*, manual driving): the driver drives.
- **PA** (*pilotage automatique*): DÉPART with the doors closed hands the train to `AutoDriver`, which runs to the
  next stop and lets go on arrival. The driver works the doors and gives every departure; PA does not wait for
  the timetable, so leaving early is still charged.
- **CA** (*conduite automatique*): the train takes over by itself once the selector has rested on CA for 0.8 s
  (`selectorSettle`), so turning the selector through CA does nothing. It opens the right-hand doors 0.8 s after
  coming to rest at the marker, closes them once `departureReady` holds and the way ahead is open to it, and
  holds the train with `standingBrake` until the doors are locked, the scheduled departure has come and the
  way is open. The way is shut (`departureBarred`) while the movement authority leaves less than 40 m ahead
  of the nose, and the desk then shows RETENUE À QUAI. Under CA the train presses the same door buttons as
  the driver, so every interlock, sound and score is unchanged.

**The controller follows the automatic driver.** While it has the train, under PA or CA, the lever on the desk
moves by itself to the notch nearest what `AutoDriver` asks for (`Session.automaticCommand`,
`TrainSpec.notch(nearest:from:)`): forward to pull away, to T4 where the line lets the train take full
power, back through the braking notches into a station, F3 or F4 while CA holds the train at a platform.
`Game.workLever` follows the command a fifth of a second behind (`leverCommand`), so that the lever settles
into a notch while the command finds its level, and moves it one detent at a time, 0.07 s apart at the
least. The lever leaves the notch it is in only for one that is nearer the command by more than
`TrainSpec.detentHold`, 0.10: holding a speed on a gradient that changes, what is asked drifts a little
either side of the middle of two notches, and a hand would leave the lever alone. It moves in silence: the
click of a detent is the sound of a hand on the lever, and no hand is on it
([audio.md](audio.md#from-the-simulation-to-the-synthesiser)). The SERVICE
page and the instrument display show the notch the lever is in. Only the lever is moved: `DriverInput.notch`,
the driver's own position, stays at 0, and the train does exactly what the automatic driver asks, not what
the nearest notch would give. When the automatic driver lets go the lever returns to the driver's position;
when the driver takes the lever it is theirs from the notch it stood in (`Cab.takeLever`). This is the game's
way of showing what the automatic driver is doing: nothing we have read says the real controller moves by
itself.

Hand-over rules (`updateAutomaticDriving`):

- Moving the controller, wherever that leaves it (`DriverInput.controllerMoved`), taking the reverser off AV
  or any emergency application releases the train at once. Under CA it then stays with the driver
  (`takenOver`) until DÉPART is pressed with the obstacle cleared; under PA the driver simply has control.
  Returning the controller to 0 and pressing DÉPART in the same instant hands the train over: it does not
  take it back.
- One emergency application is not a take-over: the one a real control centre's operator orders, in PCC
  mode, while it is the only one and the driver has touched nothing. Under CA the automatic driver lets go
  while it lasts and takes the train again when the operator lets it off
  ([Emergency braking](#emergency-braking)).
- A train that loses its movement authority on the move is braked to a stand, whoever is driving
  ([Losing the authority](#losing-the-authority)), and the automatic driver lets go of it. Under Standard
  and Expert rules that is the emergency brake of the train's own equipment, and the automatic driver lets
  go at once, as at any emergency application. Where nothing else is braking the train (Relaxed rules, or
  a train below 0.5 m/s) the automatic driver stops it itself: it says "No movement authority: the
  automatic driver is stopping the train", asks for a stop where the train is, which is the full service
  brake, and the desk display reads ARRÊT · AUTORISATION PERDUE (`haltingForAuthority`). It lets go once
  the train is at a stand, even if the authority has come back by then, so that it never leaves a moving
  train with nobody driving it. Either way the driver carries on by hand on the lineside signals, which
  light again, and hands the train back with DÉPART when the authority has returned.
- Selector to CM: released at once. PA up to CA on the move: the train keeps itself and carries on under CA. CA
  down to PA on the move: PA carries on to the next stop. CA down to PA while standing at a platform: released,
  because PA only has the train between a departure and the next platform.
- The DÉPART button flashes when the train is waiting for it (PA: doors closed at a stop; CA: after a take-over)
  and glows while automatic driving has the train, as does the PA lamp. Mode changes and engagements go into the
  journal.

## The automatic driver

`AutoDriver.command(speed:limit:restrictions:released:stopDistance:grade:)` returns an effort from −1 to +1.
Everything that drives a train by it asks through `Line.automaticCommand(speed:at:direction:stopAt:)`: PA
and CA, every traffic train, the timetable's reference runs and the self-test. That function tells the
driver what it needs to know of the line where the nose is:

- the limit the whole train is under;
- the lower limits that begin within 600 m (`restrictions(ahead:direction:range:)`): far enough to see one
  before the train would have to hold its speed for it;
- the limits the tail has run clear of within the last 250 m, each with the distance run since
  (`released(behind:direction:)`);
- the gradient averaged over the five cars, as `TrainBody.step` has it: a change of gradient comes on a
  train 75 m long over that length, and what the driver does about it comes on as gradually.

Under PA and CA the train is to come to rest (`stopAt`) at the next stop (the one after the current station
once that has been served), or 6 m short of the end of its movement authority if that comes first
([The braking curves](#the-braking-curves)).

It works out one thing, the acceleration it wants, and asks the drive or the brake for it. That acceleration
is a continuous function of where the train is and how fast it is going, so the command never leaps between
power and brake: the effort, and the controller that shows it, move as a driver's hand would.

| Constant | Value | Meaning |
| --- | --- | --- |
| `gain` | 0.5 m/s² for every m/s | How hard it corrects a speed that is not the one it wants |
| `margin` | 1.3 m/s (4.7 km/h) | How far under a limit it settles |
| `approachDeceleration` | 0.60 m/s² | The deceleration it comes down to a lower limit or to a stop with |
| `pickUp` | 1.0 m/s² | How fast the speed it aims for rises once the tail has run clear of a limit |
| `foresight` | 12 s | It gathers no speed that it would have to shed again within this time |
| `arrivalSpeed` | 0.3 m/s | The speed it still has on reaching a stopping point, where the final hold takes over |
| `standingBrake` | −0.7 | The brake effort that holds the train once it has come to rest where it should |

1. The speed it aims for is the limit less the margin, and never under 1.5 m/s. When the tail runs clear of
   a lower limit that speed does not leap to the new one: it rises from the old one as the train runs on,
   `√(old² + 2 × pickUp × distance run)`, as a driver picks speed up, easing the controller forward. It
   wants `gain × (aim − v)`.
2. Each lower limit ahead, met 6 m early, and the stop have a braking curve: the speed `√(target² + 2 b d)`
   at `d` metres from the place, where `b` is the approach deceleration and `target` the speed to be down to
   (the limit less the margin, or the arrival speed for a stop). Each asks twice.
   - By its lead (`lead`). The curve will allow the train a certain speed 12 s on, if it keeps the speed it
     has. Below that speed the train may still gather some, `gain × (that speed − v)`; above it the train is
     within those seconds of having to brake, and holds what it has. It does not put on speed only to take
     it off again, and it is not made to shed speed early either: a train that did would crawl in behind
     the curve.
   - By the curve (`approach`): `gain × (curve − v) − b v / curve × share`. On the curve that is the curve's
     own deceleration; a train still well under the curve is left to gather speed. `share` is how much of
     that deceleration the train takes up: as much as it has speed to shed,
     `(v − target) / (curve − target)`, so a train that is already down to a limit is not braked on reaching
     it. Coming down to a limit the brake is let go over the last second of the curve, as a driver eases it
     off, because the curve itself ends in a corner; into a stop it is held to the end.
3. The acceleration it wants is the lowest of these.
4. Within 0.12 m of the stop and below 0.5 m/s it returns `standingBrake`.
5. Coasting already supplies part of it: the resistance and the gradient under the train
   (`TrainSpec.resistance(speed:)`, `TrainSpec.gravity(grade:)`). The rest is asked of the drive, as a share
   of 1.25 m/s² that grows above the base speed, where the motors give less, or of the brake, as a share of
   the 1.25 m/s² of F5. Neither is asked for more than it has.

The rise of the aim and the lead are what keep the command steady where a limit ends on a descent just
before a station, as it does on the way into George V on ligne 1, Châtelet on ligne 4 and Passy on ligne 6:
the train does not take power as its tail runs clear, only to brake again for the stop.

The self-test fails a PA or CA service whose stops are more than 0.6 m off the marker, or in which the
automatic driver ever has the train over a limit, by however little. It also runs the automatic driver
alone from each station to the next, both ways, on every line, and holds what it asks to four rules,
where +1 is full power and −1 full braking: the command moves through no more than 5, and 2.5 more for each
limit on the way; it never changes by more than 0.2 in one step while the train is under way; the lever
that shows it changes its way three times at most over the last 200 m; and the train stops within 0.6 m of
the mark ([developer-tools.md](developer-tools.md#3-the-automatic-driver)). On Ligne 21 the command moves
through 5.0 at most.

## Putting a train into service

A service ordinarily begins with the train in service at its first platform, its doors open. With "Put the
train into service myself" chosen on the start panel (`AppModel.prepareTrain`, kept as
`SettingsKey.prepareTrain`), `Session.init(… prepare: true)` begins it with the train stabled at that
platform: asleep on its batteries, its doors shut, its air leaked down and its radios off. The driver takes
it through nine steps (`Session.Preparation`), each of them done by something the driver does or by
waiting. `prepare(dt:input:)` carries the step in hand (`preparation`; `preparationClock` is how long it has
taken), and `finish` enters each one done in the journal (`TrainSystems.EventKind.prepared`), sounds the
chime and begins the next.

| `Preparation` | Done when | Until then |
| --- | --- | --- |
| `asleep` | The driver turns the service switch to 1 (`DriverInput.serviceSwitch`) | Nothing runs but what the batteries keep alive: no lamp on the desk, the displays dark, the headlights and the cab light out |
| `starting` | 8 s have passed (`startingTime`) | Every lamp is lit for 2.5 s, as a test, and the displays start. Turning the switch back puts the train to sleep again. At the end the radios come on (`PCCLink.asleep`), and the train looks for the network |
| `breakers` | The driver presses DISJONCTEURS (`DriverInput.breakers`) | The train is on its batteries and takes nothing from the line: the HT lamp is out, and the instrument display says DISJ. OUVERTS beside the line's voltage, which is read at the shoes |
| `loadShedding` | The DÉLESTAGE switch stands on 0 (`DriverInput.loadShedding`), and the step has lasted 2 s (`sheddingCheck`) | The breakers are closed: the converters start, and the compressors begin to fill the main pipe. The step is a check of where the switch stands. A train is found with it on 0, and the step then passes by itself after its 2 s, the check-list reading SUR 0. With the switch on 1 the check-list waits, reads SUR 1 · REMETTRE SUR 0, and passes as soon as the driver has turned it back ([Load shedding](#load-shedding)) |
| `charging` | The main pipe holds 7 bar (`workingPressure`) | The compressors go on filling the pipe from the 5.1 bar or so that the train was left with |
| `brakeTest` | The driver pulls the controller back to F5 and holds it there until the brake cylinders of the leading car hold 2.45 bar or more (`appliedPressure`), then returns it to 0 and they empty (under 0.3 bar, `releasedPressure`) | A train that is not in service stands on its parking brake, so its cylinders hold nothing but what the driver asks for ([train-systems.md](train-systems.md#a-train-off-the-line)): CF reads 0 before the test, rises with the brake and falls to nothing when it is let off, the FREIN lamp with it. The cylinders take about a second and a half at F5 to fill that far, so a brake that is put on and let off at once has not been seen to come on, and the test stays to be taken. F4 does not pass for F5, nor does the emergency brake button, which fills the cylinders without the controller; the controller's own emergency position does. The check-list says what the test is waiting for (`Session.brakeTestStage(notch:)`, worded by `Game.brakeTestNote`): SERRER À F5 with the pressure against the 2,5 bar to reach, MAINTENIR while the controller is there and the cylinders fill, DESSERRER À 0 once they have, for as long as the controller is anywhere but at 0, and DESSERRAGE while they empty. A brake test taken before the pipe has its pressure does not count |
| `vigilanceTest` | The driver presses VIGILANCE | |
| `radioCheck` | The control centre answers a radio check: a call with nothing else to report, or the link-test report ([pcc-link.md](pcc-link.md#the-radio-between-driver-and-centre)) | |
| `departure` | The driver opens the right-hand doors to the platform | The driver is also told to set the reverser to AV, which the train needs to move |

Until the last step is done traction is locked out, the doors stay shut ("The doors stay shut until the
train has been put into service") and the automatic driver will not take the train. What the train's
systems do meanwhile is in [train-systems.md](train-systems.md#a-train-off-the-line): the session tells
them how far the train has come (`TrainSystems.Power`: `asleep` in the first step, `battery` in the next
two, `live` from `charging` on).

Opening the doors puts the train in service (`enterService`). The timetable is moved on by the time the
preparation took, and so are the times at which the service ahead clears each platform (`clearedAt`), so
the service starts from that moment: boarding begins as it does at the start of any other service, and the
first departure is due 28 s later. The run that follows is an ordinary one.

`Game.coach` tells the driver what to do at each step (`Session.Preparation.instruction`), whatever the
hints setting, and again every 24 s while nothing has come of it. At the check of the load shedding, with
the switch found on 0, there is nothing to do, and it says only that the check is being made. The technical display keeps the check-list
([train-systems.md](train-systems.md#the-two-displays)). The service switch does nothing to a train in
service. The session reads it only while a train is being prepared, and `Game.turnServiceSwitch(to:quiet:)`,
through which its key, a click on it and the scroll wheel all go, leaves the knob on 1; by the key or a
click it says so.

The procedure is the game's own. As the comment on `Preparation` says, its order is that of any train of
this kind (wake it, give it the line, see that nothing of its load is shed, wait for its air, prove its
brakes and its vigilance device, raise the control centre); the RATP's own procedure for the MP 89 is not
published, and this is not it.

### Load shedding

DÉLESTAGE is a switch of two positions on the plate that holds the service switch and DISJONCTEURS
(`CabControlID.loadShedding`; the `X` key, a click on it or the scroll wheel turns it, and Drive ▸ Load
Shedding). On 1 it sheds the train's low-voltage load, so that the batteries last when they are all the
train has: the saloons go down to their emergency lighting, and their ventilation and the cab's air
conditioning stop ([train-systems.md](train-systems.md#load-shedding)). It is for an emergency, and stands
on 0 in ordinary service, which is what the check-list has the driver see to. `Game.startRun` leaves it on
0 for every service.

It works from the moment the train is awake, in service or not; a train that is asleep has nothing to shed.
`Game.stepSimulation` reads it into `DriverInput.loadShedding` at every step, and `updateSystems` passes it
to the technical model, which says in `TrainSystems.shedding` whether the load is shed. When that changes
the driver is told: "Load shedding on: the saloons are on emergency lighting, with their ventilation and
the cab's air conditioning stopped", as a warning, and "Load shedding off: the train carries its full load
again". The journal has DÉLESTAGE EN SERVICE and DÉLESTAGE HORS SERVICE.

For as long as the load is shed it shows in the cab (`Game.syncCabFromSession` sets `Cab.shed` and the
lamp from `TrainSystems.shedding`, so a train that is asleep shows nothing of it):

- the amber DÉLESTAGE lamp is lit, beside HT on the strip of lamps over the instruments
  (`CabLamp.shedding`);
- the cab's own lighting is down to its emergency level, as the saloons' is. The ceiling lamp, if it is
  on, burns at a third (`Cab.ceilingLampLevel`, `Cab.emergencyLighting`); the instrument lighting burns no
  brighter than dim, wherever PUPITRE stands (`Cab.deskLighting`); and the three displays are at their
  lowest backlight (`Cab.screenLevel`). Back on 0 everything burns again as its switch has it;
- the RAME and ÉLEC pages say DÉLESTAGE in their title bands, and the service display's message line says
  DÉLESTAGE EN SERVICE when it has nothing else to say.

Nothing is scored for it, and nothing in the game takes the line voltage from a train in service: what it
spares the batteries shows only in a train that is being put into service, between waking it and closing
its line breakers. A control centre is not told of it ([pcc-link.md](pcc-link.md#pcc-mode-a-real-control-centre)).

## Timetable

`Session.buildTimetable` makes a reference run for each leg from the start station: a fresh `TrainBody` driven by
`AutoDriver` on clear track, in 0.1 s steps, until it rests within 1 m of the next stop (at most 400 s). The
scheduled run is that time × 1.14 (× 1.06 on Expert) + 3 s. The clock starts at 08:42:00, the first departure is
28 s into the run, and each later stop has a 25 s dwell (`scheduledDwell`). Each leg also keeps its reference
average speed. Changing the line or `TrainSpec` therefore changes the timetable with it. When the driver puts
the train into service, every time in it is moved on by however long that took
([above](#putting-a-train-into-service)).

`scheduleDeviation` is measured against the scheduled departure while the train is at a platform, and while it is
running, against the scheduled arrival projected from the distance left at the leg's reference speed. The desk
display and HUD show it; the Line Inspector's Timetable tab lists the times.

## Scoring

Every station stop after the start station is scored once, at its first correct door opening (`StopReport`):

| Part | Points |
| --- | --- |
| Accuracy, from the distance to the marker | ≤ 0.5 m: 100 · ≤ 1 m: 85 · ≤ 2 m: 60 · beyond: 30 |
| Punctuality, from the arrival delay at door opening | up to 10 s late (or early): 100, then 1.25 fewer per second, 0 at 90 s late |
| Comfort | 100, less 20 per harsh event, less 50 if the emergency brake was used above 1 m/s (the train's own answer to a lost movement authority is not counted) |

Harsh events are only counted while the driver drives: braking at F3 or harder within 1 s of having power at above
3 m/s, and each application of F5 or FU above 6 m/s. They reset at every stop.

| Penalty | Points |
| --- | --- |
| Collision with the train ahead (ends the service) | 500 |
| Station not served, or run through | 200 |
| Signal passed at danger (Standard, Expert / Relaxed) | 150 / 60 |
| Stopped by the train's equipment short of the end of its movement authority (Standard, Expert) | 100 |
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
| Over the warning curve to the end of the authority | warning | warning | warning |
| Over the intervention curve | nothing more | emergency brake, 100 | emergency brake, 100 |
| Movement authority lost on the move, driving by hand | told, no brake | emergency brake, no charge | emergency brake, no charge |
| Movement authority lost on the move, under PA or CA | the automatic driver stops the train with the service brake, then lets go | emergency brake, no charge | emergency brake, no charge |
| Signal passed at danger, running on the signals | 60, no brake | emergency brake, 150 | emergency brake, 150 |
| Vigilance device | off | off | alarm at 26 s, brake at 31 s |
| Timetable margin | × 1.14 | × 1.14 | × 1.06 |

The other penalties apply on every level.

## What the desk shows

`Game.syncCabFromSession` drives the lamps (flashing ones at 0.7 s): HT lit; DÉLESTAGE while the low-voltage
load is shed ([Load shedding](#load-shedding)); PORTES while the doors are not
closed; FREIN above 0.25 bar in the leading car's brake cylinders; FU during any emergency application; VIGILANCE
and SURVITESSE flashing during their alarms, SURVITESSE also while the driver is over the warning curve to
the end of the movement authority; PA while automatic driving has the train; DÉPART with `departureReady`.
OUVERTURE DROITE flashes when the doors may be opened at a stop, and FERMETURE when departure is ready. On
the RADIO PCC plate, APPEL flashes while the control centre rings and stays lit through a call, and ACQUIT
flashes while a written instruction waits to be acknowledged. A train being put into service shows where it
has got to: every lamp and button dark while it sleeps, every lamp lit for the first 2.5 s after the service
switch is turned, HT out until the line breakers are closed, and DISJONCTEURS flashing while it waits to be
pressed and lit from then on.

The desk display's message line shows the first that applies of FREINAGE D'URGENCE, SURVITESSE, FREINEZ ·
FIN D'AUTORISATION (over the warning curve), RETENUE À QUAI (a train under CA kept at a platform,
`heldAtPlatform`), ARRÊT · AUTORISATION PERDUE (the automatic driver stopping a train that has lost its
movement authority, `haltingForAuthority`), CONDUITE AUTO or PILOTAGE AUTO, INVERSEUR SUR AR or INVERSEUR
AU NEUTRE (standing only), DÉPART AUTORISÉ, and DÉLESTAGE EN SERVICE (the low-voltage load is shed,
[above](#load-shedding)). Beside it the driving mode is the selector's position, and
it is lit (blue for PA, green for CA) only while the automatic driver has the train
(`CabDisplayData.automatic`): a selector left on PA after the driver has taken the controller, or before
DÉPART, does not read as a train that is driving itself. The same function fills the instrument display in
the middle of the desk: the speed and the limit the train is under, the two brake pressures, the traction
current, the line voltage, the driving mode, lit in the same way, and the notch
([train-systems.md](train-systems.md#desk-instruments-and-lamps)).

While control hints are on in Settings, `Game.coach` walks the driver through the first run of each service
in up to five prompts (none while automatic driving has the train); the steps of putting a train into
service it tells whatever that setting. The prompts follow the CONDUITE selector. With the doors locked, a
driver on CM is told to push the controller forward, and one on PA to press DÉPART, since a driver who
pushed the controller there would be driving by hand with nothing keeping the train to its limits; a
driver who turns the selector to PA after the first of those is given the second. On the way, a driver
driving by hand is told to coast above 40 km/h and to brake 230 m before the stop. At the platform, however
the train came there (by hand, or under PA, which lets go there), the driver is told to open the doors.

**Cab signalling.** Under CBTC the driver is shown the movement authority in four places, and no signal:

- the instrument display is marked CBTC, with the distance to the end of the authority to the 10 m below
  (FIN 250 m; amber under 150 m) or VOIE LIBRE when the way is clear as far as an authority reaches, and,
  once `permittedSpeed` is under the limit, a blue pointer at it outside the speed scale, which comes down
  as the end nears (`CabDash.Data.controlled`, `room` and `permitted`);
- the SERVICE page has AUTORISATION · CBTC where a train on the signals has its SIGNAL: what ends the
  authority (RAME 03, FIN DE LIGNE or VOIE LIBRE) and how far off, amber under 150 m
  (`CabDisplayData.cabSignalling`, `authorityCause`, `authorityDistance` and `authorityShort`);
- the PROFIL page draws each cancelled signal as a cross and marks the end of the authority FIN where it
  falls within the page (`RouteView.Signal.cancelled`, `RouteView.authority`);
- the driving aids of the HUD give the distance to the end of the authority, or Clear, in place of the next
  signal (`HUDModel.authority`).

A train on the signals is marked SIGNAUX on the instrument display, and the other three show its signals
with their aspects.

The SERVICE page also says what else lies before the train: the next lower limit and how far off it begins
(within 1 250 m), the gradient under the train in thousandths, and how full the train is.
`CabDisplayData.describeRoute(_:line:)` fills those in, in steps coarse enough that the page is not redrawn
at every frame. The PROFIL and LIGNE pages draw the line itself from a `RouteView`
([`Cab/RouteView.swift`](../Cabine/Cab/RouteView.swift)), a picture of the session that `Game` takes about
six times a second while one of them is showing.

![Service display, SERVICE page: next stop and distance, departure, deviation, limit and load, then the end of the movement authority, the next limit and the gradient](images/display-service.png)

## Real-world basis

The `DrivingMode` comments state the model: PA works as on lines that keep a driver in the cab, and CA as on
driverless lines; the README notes that the split of duties follows RATP's own account of its GoA2 and GoA4 lines.
That account is in the groupe RATP's booklet on the automatic metro (*Les cahiers d'expertise : vous faciliter
la ville avec le métro automatique*, April 2026, on ratpgroup.com), which sets out the four grades of
automation. Of GoA2, *conduite semi-automatique*: « Le train est en pilotage automatique. Le conducteur est
chargé de l’ouverture et de la fermeture des portes ; il autorise la mise en mouvement du train, surveille
la voie et gère les imprévus. » Of GoA4, *conduite entièrement automatique*: « Pas de personnel à bord. Le
système gère toutes les opérations, supervisées à distance par un centre de commandement. » Two things here
rest on it. After an emergency stop it is the driver who sets a train under PA moving again, with DÉPART;
and in PCC mode a train under CA that the control centre's operator has stopped moves off again when the
operator lets it go, with nobody in the cab asked to do anything
([Emergency braking](#emergency-braking)). The booklet does not describe how a control centre restarts a
train it has stopped: that the release is all it takes is this game's reading of "supervised from a
distance".

The CONDUITE selector is the driver's, and nothing a control centre does moves it: a service begins on CM
whether the game is in PCC mode or not. On the lines that keep a driver, the French Wikipedia article
"Pilotage automatique du métro de Paris" has it so: « Le pilotage automatique est désactivable par le
conducteur, qui peut choisir de contrôler lui-même la vitesse de la rame. Il a d'ailleurs obligation de le
faire pendant au moins un aller-retour par jour depuis l'accident de Notre-Dame-de-Lorette, pour ne pas
perdre la main. » The train modelled is of that kind: the same encyclopedia's article "MP 89" gives the
« MP 89 CC, pour conduite conducteur (manuelle) » beside the « MP 89 CA, pour conduite automatique », which
has no cab at all. A train in touch with its PCC is not thereby an automatic one: every train of a line is.
The header of `Line.swift` says stations sit on humps, as on many classic metro lines. The train's systems are
modelled on the MP 89 CC ([train-systems.md](train-systems.md)), and so is its motion: the starting
acceleration, the top speed, the emergency deceleration and the mass are the published ones, and the
resistances and the service braking rate are estimates ([above](#the-trains-motion)). The code claims no
real-world source for the other operating figures on this page (signal spacing, door timings, supervision
thresholds, scoring, the automatic driver's constants), and calls the numbers of passengers and the interval
between trains estimates where it sets them.

The signalling follows published descriptions of CBTC. In moving block, as the English Wikipedia article
"Communications-based train control" has it, "the protected section for each train is a 'block' that moves
with and trails behind it", and the occupancy counted for a train "must include a safety margin for
location uncertainty". The braking curve, drawn from a deceleration the equipment can count on and the time
the brake takes to bite, is the safe braking model, which the CBTC standard, IEEE 1474.1, defines.

Keeping the lineside signals in place and cancelling them for a train that the system has is borrowed from
SACEM on RER A. The French Wikipedia article "Système d'aide à la conduite, à l'exploitation et à la
maintenance" says, under "Fonctionnement": « L'activation du SACEM entraîne l'annulation automatique du
système de signalisation lumineuse classique », whose indications give way to « une simple croix de saint
André (X) »; and when the system lets go of a train, « Les signaux annulés se rallument et doivent être
respectés ». Two things differ. SACEM leaves a few kinds of signal lit, the carré among those the article
names, where the game cancels every signal. And what the métro lines under OCTYS do with their signals is
not published in anything read for this: SACEM's way stands in for it. Every figure of `CBTC` (the margins,
the rates and delays of the curves) is the game's own: no operator publishes them.

The radio link to the control centre follows a published description of CBTC radio, and braking a train
whose movement authority is not renewed follows a published account of what such systems do; the 3 s it
waits, the faults, the network the train signs in to and everything the driver and the centre say to each
other are the game's own ([pcc-link.md](pcc-link.md#what-is-published-and-what-is-the-games-own) has the
sources). So are the steps of putting a train into service ([above](#putting-a-train-into-service)).

## Changing it

- **A new rule or penalty**: add it to `updateSupervision`, `updateDoors` or `updateStationLogic`. Charge with
  `penalise(_:_:)` and tell the driver with `say(_:_:)`; both take a `LocalizedStringResource`, so add the French
  to [`Localizable.xcstrings`](../Cabine/Localizable.xcstrings). Raise sounds with `events.append(.sound(...))`.
- **Times and margins**: `scheduledDwell`, the 1.14 and 1.06 margins in `buildTimetable`, `platformTolerance`,
  the door durations in `updateDoors` (and the matching slide lengths in `Synth`, see [audio.md](audio.md)).
- **Train performance**: `TrainSpec` moves the player's train, the traffic and the reference runs together, so
  the timetable follows. Check the technical model's ranges in the self-test too.
- **The automatic driver**: its seven constants are statics of `AutoDriver`, and what it is told of the line
  is put together in `Line.automaticCommand`. It makes the reference runs, so the timetable follows it, and
  the self-test holds it to its stops and to a steady command on every line.
- **Passengers**: `usualGap`, `latecomerWalk`, `doorwayFlow` and `platformCrowd` are statics of `Session`; the
  usual numbers are drawn in its `init`, the 28 % who get out is in `beginStationStop`, the 1.2 in `room(in:)`,
  and how the cars share those boarding in `boardingShares(station:)`.
- **Putting into service**: the steps are the cases of `Session.Preparation`, in order. What does each is in
  `prepare(dt:input:)`, except the last two: the radio check is passed in `hear` and the doors in
  `openDoors`. A step's instruction and its journal line are in the extension at the foot of `Session.swift`,
  its French legends in [`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift). `workingPressure` and
  `startingTime` are statics of `Session`; what a stabled train is left with is in `TrainSystems.stable()`.
- **Moving block**: the margins and the rates and delays of the braking curves are statics of `CBTC`. The
  other trains keep the same margin (`Traffic.step`), and the self-test's `cbtcCheck` measures what comes of
  them. What ends an authority is decided in `Session.zoneAuthority`; a new kind of end is a case of
  `MovementAuthority.Limit`, with its words in `cause`.
- **Signals**: the 14 m, 6 m and 250 m figures are in `Line.makeSignals`; `Signalling.overlap` is 12 m.
- **Route and stations**: change `Line.ligne21()`, or a real line's data file ([lines.md](lines.md)). Stops,
  platforms, signals, speed zones and the timetable are all derived from the line.
- **Test**: run `--selftest` ([developer-tools.md](developer-tools.md)). It runs a PA and a CA service each way
  (failing on any penalty, a stop more than 0.6 m off, a train over a limit while the automatic driver has
  it, an unfinished service, a wrong count of passengers or a link that does not stay up), the hand-over
  rules, the automatic driver's steadiness, a train following another in moving block, what the faults of
  the link do, a train put into service step by step, the radio, and a careful manual drive (failing on any
  penalty, a stop more than 2 m off, or an arrival more than 25 s late). `Session.debugMove(to:)`,
  `debugSetSpeed(_:)`, `debugSetPassengers(_:)`, `debugFault(_:for:)` and `debugHoldAhead(for:)` set a scene
  for captures and tests.

## File map

| File | What it holds |
| --- | --- |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | `Session`: the step, doors, hand-over, supervision, the movement authority (`zoneAuthority`, `superviseAuthority`), vigilance, station logic, passengers and platforms, putting into service (`Preparation`), timetable, scoring, `updateLink` and what the driver is told of the link and the radio; `Difficulty`, `DrivingMode`, `DriverInput`, `EmergencyCause`, `PassengerExchange`, `SoundCue`, `StopReport`, `Penalty`, `ScoreSheet` |
| [`Sim/TrainPhysics.swift`](../Cabine/Sim/TrainPhysics.swift) | `TrainSpec`, `TrainBody` (longitudinal dynamics), `AutoDriver` |
| [`Sim/CBTC.swift`](../Cabine/Sim/CBTC.swift) | `CBTC`: the margins and braking curves of moving block; `MovementAuthority` |
| [`Sim/PCCLink.swift`](../Cabine/Sim/PCCLink.swift) | The rame's link to the control centre, which carries its movement authority, and the driver's radio, stepped by the session ([pcc-link.md](pcc-link.md)) |
| [`Sim/Centre.swift`](../Cabine/Sim/Centre.swift) | PCC mode: what a real control centre has told the cab, which a `supervised` session runs on, and its operator's orders ([pcc-link.md](pcc-link.md#pcc-mode-a-real-control-centre)) |
| [`Sim/Signalling.swift`](../Cabine/Sim/Signalling.swift) | The lineside signals: placement, stop positions, gradients and limits along a direction, aspects from occupancy, and which signals are cancelled |
| [`Sim/Traffic.swift`](../Cabine/Sim/Traffic.swift) | The other trains: spawning, dwell, phases, keeping their distance in moving block; or, in PCC mode, taking them from the control centre's picture (`follow`) |
| [`World/Line.swift`](../Cabine/World/Line.swift) | A line's stations, platforms, speed zones, substations and directions of travel; Ligne 21's route |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | Input to `DriverInput`, the fixed-rate stepping, events to toasts and sounds, the lever under the automatic driver (`workLever`), lamps, the instrument display and desk display text, coaching, the service switch (`turnServiceSwitch`) |
| [`World/Crowd.swift`](../Cabine/World/Crowd.swift) | The people seen on the platforms, drawn from the session's counts ([world.md](world.md#people)) |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | The self-test's PA, CA, hand-over, steadiness, moving-block, incidents, preparation, radio, berthing, manual-drive, controller, prompts, desk and crowd checks |
| [`UI/Panels.swift`](../Cabine/UI/Panels.swift) | Line Inspector (timetable, score) and the end-of-service summary |
