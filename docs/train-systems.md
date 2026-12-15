# The train's systems

Under the floor of Cabine's train is a technical model of the RATP's MP 89 CC in the five-car formation of
Ligne 6. At every simulation step `TrainSystems` works out what each part of the rame (trainset) is doing to
deliver the motion the dynamics ask for: the supply at the collector shoes, three traction chains and six
motors, the blend of electric and disc braking, the air system, thirty doors, the auxiliaries, five saloons
and the eighty tyres of ten bogies. It also keeps an energy account, service statistics, two minutes of
history and a journal. This page covers how the model is built, which of its figures are published and which
are estimates, and where each result is shown: the desk instruments, the two displays and the Train Systems
window. The README's [The train](../README.md#the-train) is the overview; [operations.md](operations.md)
covers the rules, timetable and automatic driving behind the motion, and how passengers get in and out. The
rame's radio link to the control centre and the driver's radio, which the RÉSEAU, DIAG and MSG pages of the
service display show, are not part of this model and have a page of their own, [pcc-link.md](pcc-link.md).

## The model observes

`TrainBody` ([`Sim/TrainPhysics.swift`](../Cabine/Sim/TrainPhysics.swift)) is the only thing that moves the
train. Its `step` turns the effort command into a realised effort and an acceleration, and records what it
asked of the drive and the brakes as accelerations in m/s²: `tractionDemand`, `serviceBrakeDemand` and
`emergencyBrakeDemand`. `TrainSystems` turns those demands into forces, currents, pressures and temperatures.
Nothing it computes is read by `TrainBody`, `AutoDriver`, the timetable or the scoring, so a service moves the
same with or without it. The one thing the session takes from it is the air: a train being put into service
waits for the main pipe to fill and proves its brake on the cab's cylinder pressure
([operations.md](operations.md#putting-a-train-into-service)).

`Game.stepSimulation` runs `Session.step` at a fixed 120 Hz. Each step updates traffic and signals, the doors
and the supervision, works out the driving command (the notch, or `AutoDriver`), steps `TrainBody`, checks for
a collision, then calls `Session.updateSystems(dt:input:line:)`, which fills a `TrainSystems.Input` and steps
the model with the same `dt`; the station logic runs last. Once a service has finished the train is held on
full brake and the model keeps running.

| `Input` field | Filled from |
| --- | --- |
| `dt`, `clock` | the step length; the time of day (`Session.startClock`, 08:42:00, plus the elapsed time) |
| `speed`, `acceleration`, the three demands, `gradient`, `gravity`, `resistance`, `curveDrag` | `TrainBody`, after its step |
| `passengers`, `carPassengers`, `doors` | the session's headcount, its count for each car with the leading car first, and its `DoorState` (phase, side, progress) |
| `chainage`, `curvature`, `inStation` | the middle of the train: its chainage, the alignment's curvature there, and 1 within 6 m of a station, otherwise 0 |
| `lineDemand` | the power the other trains are drawing, weighted by distance (see [Supply](#supply)) |
| `horn`, `headlights`, `cabLight` | the driver's controls; the two lights are off in a train that is asleep |
| `power` | how far the train has been put into service (`Power`): `live` for a train in service; `asleep`, then `battery`, then `live` as the driver puts a stabled one into service ([below](#a-train-off-the-line)) |
| `parked` | true until the train is in service: it stands on its parking brake ([below](#a-train-off-the-line)) |
| `shedding` | where the DÉLESTAGE switch stands: true on 1, where the low-voltage load is shed ([Load shedding](#load-shedding)) |

`TrainBody` reports its demands as accelerations. The model turns them into forces with the mass of the train
as it is loaded: `mass(ofCar:)` is the tare plus `Rame.passengerMass` (70 kg) for each passenger the session
counts in that car, and a force is the mass of the train times `Rame.rotatingMass` (1.07) times the demand.
The session gives `TrainBody` the same total, so the two agree. A full train draws more current and needs
more brake than an empty one for the same acceleration.

`Session` keeps the model as `systems` and reads back only the instrument values `mainReservoir`,
`brakeCylinder` (`cabCylinder`), `current` (`cabCurrent`) and `compressorRunning`, and the number of the set
for the address of its link to the control centre. It also records the journal events that only it can see:
the selector, automatic driving, arrivals and departures, what happens to the link to the control centre,
and the steps of putting the train into service.

## The rame and its figures

[`Sim/Rame.swift`](../Cabine/Sim/Rame.swift) holds the trainset. Its header lists the published figures (RATP
data as reported in the French and English Wikipedia articles "MP 89" and on Métropolitor) and calls
everything else an engineering estimate "of the usual order for a metro car of this generation", chosen to
stay consistent with the published figures and with `TrainSpec`. The tables below keep that split.

| Car | Kind | Tare | Capacity | Seats |
| --- | --- | --- | --- | --- |
| S1 | driving trailer: cab, compressor, static converter, battery | 21 600 kg | 104 | 23 |
| N1 | motor car: traction inverter, one motor on each bogie | 25 250 kg | 117 | 28 |
| N2 | motor car | 25 250 kg | 118 | 28 |
| N3 | motor car | 25 250 kg | 117 | 28 |
| S2 | driving trailer | 21 600 kg | 104 | 23 |

The S-N-N-N-S formation is published. The tares are derived from a published figure: 144.2 t for a six-car set
works out at about 21.6 t a trailer and 25.25 t a motor car, so these five weigh 118.95 t empty. Capacities
(four standing passengers per square metre, 560 in all) and seats are not among the published figures.

| Constant | Value | Status |
| --- | --- | --- |
| `designation` | MP 89 CC | published |
| `fleet` | 52 sets, numbered 01 to 52 | published |
| `doorsPerSide`, `doorWidth` | 3 double-leaf doors, 1.65 m | published |
| `motorsPerCar` | 2, one on each B' bogie | published |
| `motorPower` | 250 kW continuous | published: 2 000 kW for the eight motors of a six-car set |
| `motorVoltage` | 585 V between phases | published: Alstom 4 ELA 2848 C |
| `gearRatio` | 9.113 | published |
| `lineVoltage` | 750 V DC | published |
| `passengerMass` | 70 kg | estimate |
| `rotatingMass` | 1.07, on the mass to be accelerated | estimate |
| `maximumLineVoltage` | 900 V, held by the braking chopper | estimate |
| `gearEfficiency` | 0.975 | estimate |
| `wheelRadius` | 0.49 m, a loaded load tyre | estimate |
| `polePairs` | 2 | estimate |
| `brakingPeakPower`, `brakingPeakTorque` | 380 kW and 2 100 N·m a motor | estimate |
| `electricBrakeFade` | 1.0–2.3 m/s | estimate |
| `serviceCylinder` | 2.6 bar empty, 0.8 bar more for a full car | estimate |
| `emergencyCylinder` | 3.1 bar empty, 0.8 bar more for a full car | estimate |
| `holdingCylinder` | 2.2 bar | estimate |
| `compressorCutIn`, `compressorCutOut` | lead 7.6 bar, second 7.0 bar; both off at 9.0 bar | estimate |
| `compressorRate` | 0.0375 bar/s with one compressor | estimate |
| `batteryVoltage`, `batteryCapacity` | 72 V, 140 Ah | estimate |
| `converterEfficiency` | 0.92 | estimate |
| `loadTyrePressure`, `guideTyrePressure` | 9.0 and 10.0 bar at 20 °C | estimate |
| `newTread`, `newBrakePad`, `newShoe` | 16, 24 and 40 mm | estimate |

`motorBaseSpeed`, `motorBaseFrequency` and `motorRatedTorque` are derived from `TrainSpec.baseSpeed`
(9.5 m/s): about 176.7 rad/s (1 687 rpm), 56.2 Hz and 1 415 N·m. Published facts with no constant behind them:
75.4 m over five 15 m cars, 2.45 m wide, aluminium bodies with full gangways, GTO voltage-source inverters,
the return current through the running rails, discs backing the regenerative brake, door operators by Faiveley
(screw drive, about half the fleet) and Fersystem (belt drive), nitrogen-filled load tyres beside steel safety
wheels, and horizontal guide tyres.

`TrainSpec` ([`Sim/TrainPhysics.swift`](../Cabine/Sim/TrainPhysics.swift)) holds the dynamics, and says of
each figure which it is: five 15 m cars (75.0 m, where the published length is 75.4 m); published, 1.25 m/s²
from rest on the level at the nominal load, 70 km/h in service and 1.78 m/s² in an emergency application;
estimates, the base speed of 9.5 m/s above which the motors are limited by their power, 1.25 m/s² for a full
service application (F5), and the resistances, 0.075 N a kilogram for the rolling of the tyres, 34.8 N for
every (m/s)² in the air of the tunnel, and the drag of curves
([operations.md](operations.md#the-trains-motion) has the table). Notches T1–T4 ask for 0.30, 0.55, 0.80 and
1.0 of full power, F1–F5 for 0.2 to 1.0 of full service brake, and position −6 is the emergency brake. The
realised effort follows the command at 1.1 a second building power, 3.5 cutting it, 1.7 applying brake and
2.4 releasing it; the emergency brake applies at 4.0 a second and releases at 1.4.

The model's own constants are private statics of `TrainSystems` ("Constants of the model"), and none is a
published figure. A substation gives 780 V on no load behind 0.014 Ω, and the bars and rails add 0.021 Ω a
kilometre. A motor takes 105 A of magnetising and 290 A of torque-producing current at rated torque and full
flux, has 0.040 Ω of winding, 3.5 kW of iron loss and 0.9 kW of windage at base speed, and slips 0.9 Hz at
rated torque. An inverter loses 20 W for every ampere in a motor phase. An air spring reads 2.1 bar in an
empty car and 3.0 bar more in a full one.

### The set that works a service

Every service is worked by a set of its own from the fleet. `RameIdentity`, in
[`Sim/Rame.swift`](../Cabine/Sim/Rame.swift), is made from the seed of the service and its direction, and
`TrainSystems` keeps it as `rame`.

| Property | Holds |
| --- | --- |
| `number` | 1 to 52: `(seed − 1) mod 52 + 1`, so the same seed gives the same set. `label` writes it in two figures, as the desk does |
| `cars` | The numbers painted on the five cars, leading car first |
| `odometer` | The distance the set had run when the service began, km |

The numbering is the RATP's, as the French Wikipedia article "MP 89" gives it: sets 01 to 52, and for set n
in five cars the cars 89 S (2n − 1), 89 N1 (2n − 1), 89 N2 (2n), 89 N1 (2n) and 89 S (2n). Set 04 is
89 S 007, 89 N1 007, 89 N2 008, 89 N1 008, 89 S 008. A set keeps its place on the line, so its odd-numbered
driving trailer leads a forward service and its even-numbered one a service in reverse. The distance run is
an estimate, because nobody publishes a set's odometer: 2 300 000 km, 4 900 km more for each set numbered
after it (the first sets were delivered three years before the last, at about 85 000 km a year since), and
a draw of up to 70 000 km.

`Game.startRun` seeds a service from the clock, and draws again if that would give it the set that worked
the last one. The command-line tools give seed 21, which makes rame 21, cars 89 S 041 to 89 S 042.

The set is named in the title of the RAME page (RAME 21), in the status of the JOURNAL page and on the BILAN
page with its odometer, in the first entry of the journal, in the subtitle of the Train Systems window, on
the car cards of its Synopsis and in the Number column of its passengers pane, and in the rame's address on
the RÉSEAU page. In the cab, a plate over the windscreen carries the number of the leading car
(`CabArt.carNumberTexture`, lettered by `Cab.showCarNumber`).

## One step

`TrainSystems.step(_:)` runs in this order:

1. The air around the train moves towards 24.5 °C in tunnel or 21.0 °C in a station; `seat` puts in each
   saloon the passengers the session counts in that car.
2. The demands become forces at the rail. The electric brake takes as much of the service braking as the
   motors can, and none at all during an emergency application (`emergencyBrakeDemand` above 0.05 m/s²).
3. `driveUnit` works out each traction chain for the traction force less the electric brake force.
4. Each car's friction brake: its share of the braking not covered electrically, its cylinder pressure, disc
   heat and lining wear.
5. Whether the low-voltage load is shed (`shedding`), with a journal entry when that changes; then
   `updateAuxiliaries`: the 400 V and 72 V loads, the batteries and the converters.
6. The net power at the shoes is split between the line and the rheostats; `updateSupply` sets the voltage and
   the current; each chain gets its share of the rheostat power, its DC-link current and its `BrakeMode`.
7. `updateAir`, then `updateDoors`.
8. Once 0.2 s or more has gone by: `updateRunningGear` and `updateSaloons`, with that time as their step.
9. The cab's instruments, the energy account, the statistics, the journal, and a history sample every 0.5 s.

A lagging quantity moves towards its target by `1 − exp(−dt / τ)` of the gap each step (`damp` in
[`Engine/Math.swift`](../Cabine/Engine/Math.swift)):

| Lag | τ | Lag | τ |
| --- | --- | --- | --- |
| line voltage | 0.11 s | air around the train | 6.7 s |
| traction current in the cab | 0.25 s | compressor delivery temperature | 80 s running, 420 s stopped |
| brake cylinders | 0.35 s | converters and wheel hubs | 240 s |
| air springs | 2.2 s | motor bearings | 280 s |
| | | gear oil; battery temperature | 480 s; 900 s |

A heated part integrates `(heat in − G × (T − ambient)) / C`:

| Part | C | G |
| --- | --- | --- |
| motor windings | 240 kJ/K | 35 + 125 × min(ω/ω_base, 2) W/K: the fan is on the shaft |
| inverters | 60 kJ/K | 260 W/K while the fans run (working, or above 52 °C), 70 W/K otherwise |
| rheostats | 140 kJ/K | 220 W/K; 820 W/K above 120 °C, when a fan cuts in |
| discs, each bogie | 95 kJ/K | 45 + 14 v W/K |
| load tyres | 30 kJ/K | 18 + 5.5 v W/K |
| guide tyres | 7 kJ/K | 9 + 3 v W/K |
| saloons | 1.6 MJ/K | see [Saloons and passengers](#saloons-and-passengers) |

### A train off the line

`Input.power` says how far a train has been put into service (`TrainSystems.Power`). Two parts of the step
depend on it, the auxiliaries and the compressors:

| `Power` | When | The auxiliaries | The compressors |
| --- | --- | --- | --- |
| `asleep` | Stabled, until the service switch is turned | The converters carry nothing and draw nothing; each battery gives 3 A | Stopped |
| `battery` | Awake, with the line breakers open | The converters carry nothing and draw nothing; each battery gives 68 A, or 38 A with the load shed ([Load shedding](#load-shedding)), 4.4 A more with the headlights on and 0.8 A more with the cab light, or a third of that with the load shed | Stopped |
| `live` | The breakers closed; any train in service | As in [Auxiliaries](#auxiliaries) | As in [Air](#air) |

`Input.parked` is true until the train is in service. A stabled train stands on its parking brake, which
springs apply and which shows no pressure, so the holding pressure is not put in its brake cylinders: they
hold only what the driver asks for. That is what lets the brake test show the brake coming on and going off
([operations.md](operations.md#putting-a-train-into-service)). The parking brake is the game's own: nothing
read for this says how an MP 89 is held when it is stabled. When the train enters service the holding
pressure comes on as at any other stand.

Off the line a battery's charge falls by what it gives, against its 140 Ah, its voltage is 74.5 V +
3 V × charge − 0.03 V an ampere, and the converters and the batteries cool towards the air around them.
`stable()` leaves a train as one that has stood out of service: 5.1 bar in the main pipe, no compressor
running and the batteries at 86 %. The session calls it when a service begins with the train stabled, and
tells the model which state it is in as the driver wakes the train and closes its breakers
([operations.md](operations.md#putting-a-train-into-service)). These figures are estimates.

## Supply

`Session` gives the model the line's substations (`Line.substations`). On Ligne 21 there is one at the centre
of every third station: Porte du Levant, Jardin d'Hiver, Carrefour Saint-Aubin and Les Trois Moulins. On a
real line, where nobody publishes them, they are an estimate, 1.5 to 2.5 km apart
([lines.md](lines.md#from-data-to-a-line)). `updateSupply` feeds the train from the nearest substation behind
it and the nearest ahead in parallel, each through its own 0.014 Ω and 0.021 Ω a kilometre of bars and rails;
`substationDistance` is the nearer of the two.

The train's net demand is `net = drawn + auxiliaryPower − produced`, where `drawn` and `produced` are the
DC-link powers of the chains that are driving and braking, so the train's own auxiliaries are fed from its
braking first. When `net` is negative, the line takes back no more than the trains around can use,
`returned = min(−net, lineDemand)`, and the rest is burnt in the rheostats. `Session` builds `lineDemand` from
every train on the same track and on the other one: each draws 45 kW for its auxiliaries plus its traction
power (135 t × 1.07 × its traction demand × its speed / 0.87), weighted by exp(−distance / 2 500 m).
`receptivity` is 1 − rheostat / produced while the motors produce more than 2 kW, and 1 otherwise.

The voltage at the shoes moves towards 780 V less the drop, net / U × the source resistance, while the train
draws; towards 900 V, where the braking chopper holds the line, while more than 1 kW goes to the rheostats;
and towards 780 V + returned / U × 0.035, at most 900 V, while the line takes everything back. It never falls
below 500 V. `supply.power`, the power at the shoes, is net while drawing and −returned while returning: what
the rheostats burn never reaches the shoes. `supply.current` is `supply.power` / U. The displays, the Train
Systems window and the history all read the power at the shoes from `supply.power`.

## Traction

`traction` holds a `TractionUnit` for each motor car (N1, N2, N3), each with two `Motor`s, front bogie and
rear. The traction force less the electric brake force is shared equally between the three chains and between
the two motors of each. A motor asked for less than 60 N is idle: the inverter is `blocked` and the motor
turns unexcited, losing only windage. For an active motor, `driveUnit(_:force:shaftSpeed:dt:)` works out:

| Quantity | Model |
| --- | --- |
| shaft speed | v / 0.49 m × 9.113 |
| torque | F r / (G η) driving, F r η / G braking: the gear losses sit on the motor's side when driving and on the rail's when braking |
| flux | 1 up to base speed, then ω_base / ω (field weakening) |
| phase current | √(iq² + id²), with iq = 290 A × (T / T_rated) / flux and id = 105 A × flux |
| slip | 0.9 Hz × (T / T_rated) / flux², negative in braking; stator frequency = rotor frequency + slip |
| voltage | 585 V × f / f_base + 0.045 Ω × I, at most 585 V |
| losses | copper 3 × 0.040 Ω × I²; iron 3.5 kW × (f / f_base)^1.3 × flux²; windage 0.9 kW × (ω / ω_base)², ratio capped at 2.2 |
| DC-link power | shaft power plus losses for both motors, plus the inverter's 400 W + 20 W per phase ampere (150 W when blocked) |

Shaft power is negative in braking, so the losses come off what the chain gives back. `Modulation` follows the
stator frequency: asynchronous PWM (MLI ASYNC.) below 22 Hz, then synchronous with 9 pulses below 34 Hz,
5 below 45 Hz and 3 below the base frequency, and full wave (PLEINE ONDE, six-step) above it. Ignoring slip,
those thresholds fall at about 13, 21, 27 and 34 km/h.

Bearings run towards ambient + 9 + 22 × ω/ω_base °C (ratio capped at 2.2). The set starts warm, as if out
since the morning peak: windings 62–71 °C, bearings 38–44 °C, inverters 41–47 °C, rheostats 70–110 °C.
`breakerClosed` is always true: nothing in the model opens a line breaker.

## Braking

Per motor, the electric brake can give the lesser of 2 100 N·m and 380 kW / ω (constant torque up to about
35 km/h, constant power above), brought to the rail through the gears (F = T G / (r η)) and multiplied by a
smoothstep fade from 0 at 1.0 m/s to 1 at 2.3 m/s (3.6 to 8.3 km/h). For six motors that is about 240 kN
between 8 and 35 km/h, falling to about 120 kN at 70 km/h. It takes the lesser of that and the service brake
force.

Each car is asked for a share of the braking in proportion to its mass. The motor cars' electric brake covers
their own share first and relieves the trailers with whatever is left; the discs (`frictionForce`) do the
rest, and all of an emergency application. Each car's cylinder pressure moves towards

```
service demand / 1.25 × (1 − relief) × (2.6 + 0.8 × load)
    + emergency demand / 1.78 × (3.1 + 0.8 × load)
```

that is, the part of a full service or emergency application left to the discs, times the full-application
pressure for the car's load (passengers over capacity, at most 1.2). Standing, below 0.05 m/s with no traction
demand, a train in service is held by its service brake: the pressure is at least the 2.2 bar holding
pressure. One that is not in service is not ([A train off the line](#a-train-off-the-line)). The load term uses the car's actual load, the count of
its passengers over its places (`load(ofCar:)`); `weighedLoad(ofCar:)` is the same figure as the
load-weighing reads it back from the air springs, a little behind. The RAME and AIR pages and the Compressed
Air pane of the Train Systems window show the weighed load; the CONFORT page, the Synopsis and the passengers
pane show the count.

Each chain takes a share of the rheostat power in proportion to the power it produces. Its `BrakeMode` is
`none` below 1 kW produced, `regenerative` (RÉCUP.) when under 3 % of it is burnt, `rheostatic` (RHÉO.) above
97 %, and `mixed` (MIXTE) in between. Each bogie's discs take half their car's friction braking power as heat,
and the linings wear by 2.5 × 10⁻⁹ mm a joule, to no less than 1 mm.

## Air

The main reservoir pipe starts at 8.6 bar and is capped at 10. It loses 0.009 bar for every bar of rise in a
brake cylinder and 0.004 bar for every bar of rise in an air spring, 0.02 bar/s while the horn sounds, and
leaks 0.0006 × p / 9 bar/s. The lead compressor starts below 7.6 bar and the second below 7.0; both stop at
9.0 and the lead passes to the other, so they take turns. A running compressor adds 0.0375 bar/s and 15 kW on
its own car's converter, and counts its run time, hours and starts (seeded at 18 000–31 000 h and
210 000–370 000 starts). The compressors run off the converters, so none starts in a train whose line
breakers are open ([A train off the line](#a-train-off-the-line)).

Each car has an air spring per bogie, moving towards 2.1 + 3.0 × load bar (load at most 1.3) from a start at
2.3 bar; filling them is what uses air at a station. `weighedLoad(ofCar:)` reads the load back from the mean
of the two.

## Doors

`leftDoors` and `rightDoors` hold fifteen doors each, numbered car × 3 + n, where n = 0 is the door nearest
the front of the car. `updateDoors` follows the session's `DoorState`: on the working side each door's
position is (progress − lag) / (1 − lag), with a lag of 0 to 11 % of the travel drawn for every door, and the
other side stays shut. A door is locked when it is at 0 and the phase is closed, or when it is on the other
side. Its operator draws 4.6 A from the 72 V supply while the leaves move and 0.4 A holding them open. Each
door counts its own cycles (seeded at 300 000–390 000 on the left, 1.9–2.3 million on the right);
`statistics.doorCycles` counts openings of the train's doors, from closed to opening, and the journal logs
each opening and each return to closed and locked.

## Auxiliaries

`updateAuxiliaries` adds up the two supplies made by the static converter in each S car:

- 400 V three-phase: 2.2 kW for each traction chain whose inverter is working or above 52 °C (its fans),
  1.5 kW for each rheostat above 120 °C, 1.1 kW (low) or 2.4 kW (high) of ventilation a car, and 2.6 kW for
  the cab's air conditioning, shared between the converters, plus each converter's own compressor at 15 kW.
- 72 V DC: 2 kW a car, 1.3 kW of it for lighting (`lightingLoad`) and 0.7 kW for control electronics
  (`controlLoad`), the door operators' current, 320 W of headlights and 60 W of cab light, shared between the
  converters, plus what each battery takes.

A battery floats on its converter, charging at (0.995 − charge) × 320 A, kept between 0.6 and 28 A, against
140 Ah; its voltage is 80.6 V + 0.06 V an ampere. A converter takes its two loads / 0.92 from the line, and
`auxiliaryPower` is the sum of both converters' inputs. With the line breakers open the converters carry
nothing and the batteries feed what is awake ([A train off the line](#a-train-off-the-line)). The cab is the
one place on the train with refrigeration: its air conditioning cuts in above 22.8 °C and out below 21.8 °C,
against a drift towards ambient + 3.5 °C. It runs off the converters, so it is stopped in a train that is
off the line.

### Load shedding

`Input.shedding` is where the DÉLESTAGE switch on the desk stands
([operations.md](operations.md#load-shedding)). On 1 the low-voltage load is shed, so that the batteries
last when they are all the train has. `step` notes it in `shedding`, with a journal entry each time it
changes, and three things follow for as long as it lasts:

- the lighting of every saloon is down to its emergency third, 1.3 kW ÷ 3 a car (`emergencyLighting`), which
  takes 4.3 kW off the 72 V load of the five cars; the cab's ceiling lamp, when it is on, burns at a third
  too, 20 W for 60 ([what shows of it in the cab](operations.md#load-shedding));
- the ventilation of every saloon is stopped, and so is the cab's air conditioning: with the fans on low
  that is 5.5 kW less at 400 V, on high 12 kW, and 2.6 kW more when the cab was being cooled;
- a saloon without its fans exchanges heat with the tunnel at 450 W/K (`stillExchange`), through its vents,
  and gains 0.87 kW less from its lighting. Empty it is no warmer for it; full it warms up, by 0.7 °C more
  in five minutes at a platform than a train that keeps its fans.

On the line that relieves the converters: the self-test finds 17.8 kW less taken from the line by a full
train at a platform. Off the line it is the batteries that are spared. Awake with its breakers open a
train feeds its control electronics and its lighting from them, 68 A each; with the load shed that is 38 A
(`shedBatteryCurrent`), the lighting being down to a third, so that 140 Ah lasts 3.7 hours where it would
have lasted 2. A train that is asleep has nothing to shed, wherever its switch stands: `shedding` stays
false, and each battery gives its 3 A.

The switch, what it sheds and every figure here are the game's own. Nothing read for this says whether an
MP 89 has such a switch on its desk, what it would shed, or whether the train sheds load by itself after a
time without its line voltage.

## Saloons and passengers

Each saloon holds the passengers the session counts in that car (`Input.carPassengers`): whole people, who
got in by that car's doors at a stop, less those who have got out, give or take the few who have walked
through from the next car since ([operations.md](operations.md#passengers-and-platforms)). `seat` takes the
counts as they are at every step. Without a count for each car it would share the train's passengers out by
the places each car has; `Session` always gives one. `load(ofCar:)` is the count over the car's places at
four standing to the square metre. It can pass 100 %: a car near the way in takes up to 1.2 times its places
before people walk further along.

`updateSaloons` puts a car's fans on high (GV) above 25.6 °C or 45 % load, and back on low (PV) below 24.8 °C
and 35 %. A saloon gains 95 W a passenger plus 1.6 kW, and exchanges heat with the air outside at 900 W/K on
low or 2 300 W/K on high, plus 1 500 W/K times the doors' opening. The fans are stopped (0) while they have
nothing to run on or are shed: in a train that is off the line, and with the low-voltage load shed
([Load shedding](#load-shedding)). They start again on low.

## Running gear

`bogies` holds ten bogies, two a car from the front. Each has four load tyres and four guide tyres (front
left, front right, rear left, rear right), a hub temperature, gear oil (meaningful on motor bogies) and the
wear strip of its positive collector shoes. Every 0.2 s:

- A load tyre heats with its rolling resistance (0.0052 × its eighth of the car's weight × v) and, on a motor
  bogie, the slip of its tread (1.2 % of its quarter of the bogie's tractive or electric braking effort × v),
  scaled by how hard it works next to its neighbours (0.93–1.07).
- A guide tyre is pressed against its bar with 3 500 N, plus a quarter of the car's lateral force m v² κ on
  the outside of a curve, and heats at 0.011 × that force × v.
- Pressure follows temperature by the gas law from the inflation pressure at 20 °C,
  `p = (p₂₀ + 1.013) × (T + 273.15) / 293.15 − 1.013` bar.
- Treads wear by 6.4 × 10⁻⁸ mm a metre on load tyres, more under effort, and 4 × 10⁻⁸ mm a metre on guide
  tyres, more in curves, down to 1.5 mm; shoes by 2 × 10⁻⁶ mm a metre, down to 2 mm.
- Hubs move towards ambient + 8 + min(1.6 v, 36) °C; the gear oil of a motor bogie towards ambient + 14 °C
  plus 2.5 % of the power through its reduction gear over 95 W/K, a trailer's towards ambient + 4 °C.

Every tyre is seeded with its own inflation (−0.22 to +0.14 bar about nominal), share and tread (5.5–15.5 mm),
warm from service at 38 °C (load) or 29 °C (guide), ±2 °C.

## Energy and statistics

`energy` integrates, in joules since the service began:

| Field | Power integrated |
| --- | --- |
| `drawn` | the net power at the shoes, while positive |
| `returned` | what the line took back |
| `rheostat` | what the rheostats burnt |
| `auxiliaries` | `auxiliaryPower` |
| `friction` | friction brake force × v |
| `traction` | traction force at the rail × v |
| `electricBraking` | electric brake force × v |

`net` is drawn − returned, `consumption` is that in kWh per kilometre (0 until 50 m have been run), and
`regenerationRate` is returned / drawn. drawn − returned − rheostat − auxiliaries is what passed through the
inverters' DC links; `--selftest` checks that it exceeds the net work at the rail by 5 to 30 % of the work the
motors did in traction and braking.

`statistics` keeps the distance and top speed; the time standing (below 0.05 m/s), powering (traction demand
above 0.02 m/s²), braking (service demand above 0.05 m/s², or an emergency) and coasting; one brake
application per approach (a braking that begins more than 4 s after the last, above 1 m/s, emergencies
included); emergency applications, door cycles and compressor starts; the peaks of net power and line current,
the voltage range, and the hottest winding, disc and rheostat. `odometer` is the set's own, what it had run
when the service began ([above](#the-set-that-works-a-service)), plus the distance run since.

## History and journal

`history` takes a `Sample` every 0.5 s, keeping the remainder so that samples stay half a second apart
whatever the step length, and keeps the last 240: two minutes. A sample holds the time since the service
began, the speed (km/h), the line voltage, the power at the shoes (kW: net while drawing, −returned while
returning), the rheostat power (kW), the cab's cylinder pressure and the main reservoir.

`journal` keeps the last 80 `Event`s, each with its time of day and `EventKind`:

| Event | Recorded |
| --- | --- |
| `inService` | when the model is created, with the number of the set |
| `compressorStarted`, `compressorStopped` | by `updateAir`, with the car |
| `doorsOpened`, `doorsLocked` | by `updateDoors`, when a side starts opening and when the phase returns to closed |
| `emergencyBrake`, `emergencyReleased` | when the emergency demand crosses 0.05 m/s² |
| `rheostaticBraking` | the first time in a braking that more than 50 kW goes to the rheostats |
| `lowLineVoltage` | when the voltage falls below 650 V, again only after it has been back above 690 V |
| `mode` | by `Session`, when the CONDUITE selector moves |
| `automaticDriving` | by `Session`, when PA or CA takes the train or lets it go |
| `arrival`, `departure` | by `Session`'s station logic |
| `link` | by `Session`, with a `PCCLink.Event`: each step of the train's signing in to the network, and what happens to its link and its radio afterwards (a change of zone, a fault and its end, the loss and the return of the movement authority, a call or a written message from the control centre: [pcc-link.md](pcc-link.md#where-it-is-shown)) |
| `prepared` | by `Session`, with a `Session.Preparation`: a step of putting the train into service is done ([operations.md](operations.md#putting-a-train-into-service)) |
| `loadShedding` | by `step`, when the low-voltage load is shed and when it is taken up again ([Load shedding](#load-shedding)) |

Each kind has a French `legend` for the cab in [`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift), and a
localised `title` and a `tint` for the window in [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift).
The loss of the link or of the movement authority, a silent cell and a zone controller changing over are
red in both, like an emergency brake application; the other faults of the link are amber, and so is the
shedding of the load.

## Where it is shown

### Desk instruments and lamps

`Game.syncCabFromSession(snap:)` pushes the readings into the `Cab` every frame. The middle of the desk shows
them in one of two forms (`CabInstruments`, `Cab.instruments`). By default it is one instrument display,
which draws them in figures ([`Cab/CabDash.swift`](../Cabine/Cab/CabDash.swift)). With Settings ▸ General ▸
Digital instruments turned off (`SettingsKey.digitalInstruments`; `--dials` in a capture) it is the three
dials with needles. Both are built into the cab, and `Cab` draws the one in use.

| Reading | Comes from | On the instrument display | On the dials |
| --- | --- | --- | --- |
| Speed | `TrainBody`'s speed | The figure in km/h, in the middle of an arc from 0 to 90 km/h that fills with it: green, amber once over the limit, and red, like the figure, more than 5 km/h over. The limit the train is under is a red mark across the arc and a figure on a round board beside it; above the line's own speed the scale is red | Speedometer: 0–100 km/h over 270°, red from 70 km/h |
| CP | `air.mainReservoir`, the main reservoir pipe | CP, CONDUITE PRINCIPALE: the figure in bar over a bar from 0 to 10, with the band the compressors keep it in, 7.0 to 9.0 bar, marked beneath; amber under 7.0 bar | Duplex gauge, red needle: 0–10 bar, green band from 7 to 9 bar |
| CF | `cabCylinder`, the brake cylinders of S1 | CF, CYLINDRES DE FREIN: the figure in bar over a bar from 0 to 4; amber once the brake is on, above 0.25 bar, and red above 3.0 bar. Until the train is in service, STATIONNEMENT in amber beside the CF (`CabDash.Data.parked`): the train stands on its parking brake, which is why it reads nothing | Duplex gauge, white needle |
| Traction current | `cabCurrent`, the DC-link current of N1 smoothed over 0.25 s | I, INTENSITÉ: the figure in A with its sign, over a bar of ±1 000 A about its middle, orange to the right in TRACTION, blue to the left in FREIN (braking) | Ammeter: ±1 000 A, centre zero, FREIN left, TRACTION right |
| Line voltage | `supply.voltage`, at the collector shoes | U, TENSION LIGNE: the figure in V over a bar from 500 to 900 V with the nominal 750 V marked; amber outside 650 to 880 V. While the line breakers of a train being put into service are open, DISJ. OUVERTS in amber beside the U (`CabDash.Data.breakersOpen`): the voltage is the line's, read at the shoes, and is there before the train takes anything from it | Not shown |
| Mode and notch | The CONDUITE selector, `Session.autopilot`, and the notch the lever is in | Two boxes in the opening of the arc: CM, PA or CA, on blue (PA) or green (CA) while the automatic driver has the train, or FU on red in an emergency application; and the notch, T1–T4 green, F1–F5 yellow, FU red | Not shown |
| Cab signalling | `Session.underControl`, `authorityRoom` and `permittedSpeed` ([operations.md](operations.md#the-braking-curves)) | Beside the arc: CBTC, with the distance to the end of the movement authority to the 10 m below (FIN 250 m, amber under 150 m) or VOIE LIBRE; and, once the speed the braking curve allows is under the limit, a blue pointer at it outside the arc. For a train on the lineside signals, SIGNAUX | Not shown |

The instrument display is the game's own. As the header of `CabDash.swift` says, the cab of the real
MP 89 CC is not described anywhere we have read beyond a touch screen for the station announcements, so
nothing here claims to be the real desk's display. Its glass is 0.46 × 0.128 m; `CabDash.draw` works in a
920 × 256 space onto a texture at twice that, and a long figure is set smaller so that it keeps clear of the
name beside it. `Game` rounds each figure to the step the display shows (the speed to a quarter of a km/h,
the pressures to 0.05 bar, the current to 5 A, the voltage to 2 V), so that the display is drawn again only
when something on it would change, and then at most every 0.08 s. The needles of the dials are springs:
2.6 Hz for the speedometer, 3.4 Hz for the others, damping 0.85. Either form can be looked at closely: the
`2` key, or View ▸ Look at Instruments, turns the driver's view to the middle of the desk, and so does a
click on the instrument display; the dials are not a control, and a click on them does nothing
([architecture.md](architecture.md#looking-at-a-display)).

Of the eight annunciator lamps (`CabLamp`), HT is lit in a train in service, PORTES while the doors are not
closed, FREIN when CF is above 0.25 bar, FU during an emergency application (any cause, the mushroom, or the
controller at −6); VIGILANCE flashes for the vigilance alarm, and SURVITESSE for overspeed and while the
driver is over the warning curve to the end of the movement authority; PA is lit while PA or CA has the
train, and DÉPART when departure is authorised. FREIN is the one lamp that depends on the technical model.
The brake cylinder pressure and the compressor's state also reach the sound engine through `SoundState`
([audio.md](audio.md)).

A train that the driver is putting into service shows it on the desk
([operations.md](operations.md#putting-a-train-into-service)). Asleep, every lamp is out and the instrument
display is dark. When the service switch is turned every lamp is lit for 2.5 s, and the instrument display
shows INSTRUMENTS · INITIALISATION over a bar that fills while the computers start (`CabDash.Data.boot`:
0 dark, 1 to 100 how far it has got). HT then stays out until the line breakers are closed, and until then
the instrument display says DISJ. OUVERTS beside the line voltage. Until the train is in service it says
STATIONNEMENT beside CF, which reads nothing, and the FREIN lamp is out, except while the driver applies
the brake for the brake test. A train that is not yet in service is not under CBTC, so the instrument
display is marked SIGNAUX.

![The desk: the lamp strip over the instrument display, between the technical display and the service display](images/desk.jpg)

### The two displays

[`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift) draws both displays in a 648 × 396 space, onto textures
at twice that. The text is French, as on the real train. Every page has a title band with a status on the
right and a tab strip along the bottom, and draws the cars with the leading car on the right. `T`/`⇧T` and
`Y`/`⇧Y`, or the keys beside each display, turn the pages, going round at the ends. Live pages redraw about
3.3 times a second through `CabDisplayData.refresh`, and PROFIL, which moves with the train, six times a
second through `quickRefresh`; the others only when their part of `CabDisplayData` changes. `Cab` redraws
at most one display in a frame, the one that has waited longest with something new to show, and each of these
two at most every 0.1 s. A click on a display, or the `1` key for the technical display and `3` for the
service display, turns the driver's view to it, close enough to read
([architecture.md](architecture.md#looking-at-a-display)).

In a train that the driver is putting into service the displays follow the train
(`CabDisplayData.boot`, `preparation` and `preparationNote`, filled by `Game.syncCabFromSession`). Asleep,
both are dark. While the computers start, each shows the train's type, its own name over INITIALISATION,
five items that are marked OK one after another (ALIMENTATION 72 V, RÉSEAU DE LA RAME, CALCULATEUR DE
CONDUITE, CALCULATEURS DE VOITURE, ÉCRANS ET PUPITRE) and a bar that fills a tenth at a time
(`CabPages.starting`). From then until the train is in service the technical display shows the check-list in
place of its pages (`CabPages.preparation`): PRÉPARATION DE LA RAME and the number of the step in the title
band; the nine steps, each with a lamp, green with FAIT once done, amber while in hand with EN COURS or
what there is to read of it (where the DÉLESTAGE switch stands, SUR 0, or SUR 1 · REMETTRE SUR 0 while the
check-list waits for it; the pressure the main pipe has reached against the 7,0 bar it needs; during
the brake test what the driver is to do next, with the pressure in the brake cylinders: SERRER À F5 · CF
0,0 / 2,5 bar, then MAINTENIR while they fill to the 2,5 bar they have to reach, DESSERRER À 0 · CF 2,6 bar
once they have, and DESSERRAGE while they empty; APPEL EN COURS or EN COMMUNICATION during the radio check); and
along the foot LA RAME N'EST PAS EN SERVICE · TRACTION ET PORTES VERROUILLÉES. The service display shows
its pages as soon as it has started.

Technical display, left of the instruments:

| Tab | Title; status | Shows |
| --- | --- | --- |
| PORTES | PORTES; the door state | the five cars from above with both leaves of every door, left side on top: green closed, red moving, amber open; platform side, passengers, boarding progress. Not live |
| RAME | RAME and the number of the set (RAME 21); MP 89 CC · RAS (nothing to report), MP 89 CC · DÉLESTAGE in amber while the load is shed, or FREINAGE D'URGENCE | per car: passengers, weighed load, effort and DC-link current of the motor cars, CF, saloon temperature, a lamp for each door; line voltage and current, CP, battery voltage |
| MARCHE | MARCHE (running); TRACTION, FREINAGE, MARCHE SUR L'ERRE or À L'ARRÊT | speed, acceleration, the gradient under the train (RAMPE up, PENTE down, PALIER level, in ‰), the radius of the curve it is on, its mass; every force at the rail in kN on bars that grow right for what drives the train and left for what holds it back: motors, electric brake, friction brake, rolling, air, curve, gradient, and what is left (RÉSULTANTE); power at the rim, the grip asked of the driven tyres (ADHÉRENCE µ), and the distance needed to stop from the present speed in F5 and in FU, the gradient and the resistances counted |
| TRACTION | TRACTION; TRACTION, FREINAGE ÉLECTRIQUE, MARCHE SUR L'ERRE (coasting) or À L'ARRÊT | per motor car: breaker, filter voltage, effort, line current on the ammeter's scale, modulation, inverter temperature, both phase currents, frequency, slip and speed of the front motor, both stator temperatures |
| FREIN | FREINAGE; URGENCE, ÉLECTRIQUE + PNEUMATIQUE, ÉLECTRIQUE · RHÉOSTAT, ÉLECTRIQUE · RÉCUPÉRATION, PNEUMATIQUE, IMMOBILISATION (holding) or DESSERRÉ (released) | per car: CF with a bar, disc and electric force, brake mode, rheostat temperature, both bogies' disc temperatures and linings; a strip sharing the braking effort between motors and discs (full scale 260 kN); line receptivity |
| AIR | AIR COMPRIMÉ; COMPRESSION or PRESSION ÉTABLIE | the main reservoir pipe (CONDUITE PRINCIPALE) on a 5–10 bar scale marked at 7.0, 7.6 and 9.0; each compressor's state, lead (PILOTE), delivery temperature, hours and starts; per car the air springs, weighed load (PESAGE) and CF |
| ÉLEC | ALIMENTATION; 750 V PRÉSENT or ABSENCE HT, followed by · DÉLESTAGE, in amber, while the load is shed | voltage at the shoes (CAPTAGE 750 V), line current, power, receptivity, distance to the substation; the three line breakers; each S car's converter (input current, 400 V and 72 V loads, temperature) and battery (voltage, current, charge) |
| PNEUS | ROULEMENT; PNEUS RAS or PRESSION BASSE (a load tyre below 8 bar) | a line a bogie: the four load tyre pressures and the hottest, the four guide tyre pressures and the hottest, hub (MOYEU), gear oil (PONT) |
| CONFORT | VOYAGEURS · CONFORT; passengers aboard and the load of the train in per cent | per car: passengers (VOYAGEURS), its places at four standing to the square metre (PLACES), the one over the other with a bar (CHARGE %: the count, not a reading of the suspension; amber from 75 %, red from 100 %), saloon temperature, ventilation (GV high, PV low, ARRÊT stopped), mass, air springs; mass of the train, tunnel and cab temperatures, cab air conditioning |

RAME | TRACTION
:---:|:---:
![Technical display, RAME page](images/display-rame.png) | ![Technical display, TRACTION page in electric braking](images/display-traction.png)

The MARCHE page takes its figures from `TrainSystems.motion`, a `Motion`: the forces at the rail that the
model works out at each step from what `TrainBody` reports of the mass, the gradient and the resistances
([operations.md](operations.md#the-trains-motion)). Here the automatic driver is taking the train up a
15.5 ‰ climb on ligne 11 at 44.5 km/h: of the motors' 45 kN, 20 go into the gradient and 15 into rolling and
air resistance, and the 9 that are left over are still speeding the train up, by 0.07 m/s².

![Technical display, MARCHE page: the forces on the train while climbing](images/display-marche.png)

Service display, right of the instruments:

| Tab | Shows |
| --- | --- |
| SERVICE | line badge, destination and clock; next stop (or TERMINUS) and the distance to it (À QUAI once at the platform); departure time, deviation (red when more than 15 s late), speed limit, and the passengers aboard with the load in per cent; under AUTORISATION · CBTC what the movement authority ends at and how far off that is, or for a train on the signals the signal ahead with its aspect, name and distance; the next lower limit and where it begins, the gradient under the train; the notch (T1–T4, 0, F1–F5, FU), the driving mode, lit while the automatic driver has the train, and a message. Not live, and it does not use the technical model |
| PROFIL | the gradient under the train in the title band; the line from 150 m behind the nose to 1 250 m ahead, to one scale, in four bands: the speed limits as a ceiling (amber where restricted) with the train's speed against it (red when over); the rail level against the level the train is on, each climb (amber) and fall (blue) with its gradient in ‰; the plan of the track, bending up the page for a curve to the left and down for one to the right, with each curve's radius (R 164 G: 164 m to the left, *gauche*; D to the right, *droite*); the track, with this train, the platforms with their stopping points and names, every signal with its name, in its aspect or as a cross when it is cancelled, the end of the movement authority (FIN) where it falls within the page, and the trains ahead in red |
| LIGNE | the line's number and the destination in the title band; the whole line as a bar with every station, this train, the other trains on this track above it and those on the other track below; then a table of the stations from the one before: distance, scheduled arrival and departure, and the deviation recorded on arriving (the forecast one for the next stop) |
| ÉNERGIE | consumption in the title band; energy drawn, returned, burnt and used by the auxiliaries in kWh; two minutes of power at the shoes from −1.8 to +2.4 MW, drawn above the axis, returned below it and the rheostats' share under that, with the speed across it; distance, commercial speed, top speed and the share returned (RÉCUPÉRATION) |
| BILAN | distance and time in the title band; how the time divided between powering, coasting, braking and standing; commercial and top speed, brakings, door cycles, peak power and current, the range of the line voltage, compressor starts, the hottest windings, rheostats and discs, the set's odometer (COMPTEUR RAME 21); and where the motors' work at the rail went, in kWh: electric brake, friction brake, resistances, the climb (DÉNIVELÉ) and the speed the train still has |
| JOURNAL | the set and its odometer (RAME 21 · COMPTEUR) in the title band; the eleven newest journal entries with their times, alarms in red and cautions in amber |
| RÉSEAU | while the train signs in, and for four seconds after: the thirteen steps of signing in and the first movement authority, each with a lamp, what it settled and how many seconds after the radios began to listen it was done, with the newest line of the link's log beneath. Then: the state of the link to the control centre in the title band; the rame's two radios, each with the access point it is on, the level it receives and the cell's channel; the voice radio; the addresses of the rame, of its zone controller and of the PCC; the slot, the latency and the losses; every flow of messages with its period, its count and what the last one said (in PCC mode, in their place, the connection to the real control centre and what is wrong with it: [the link](pcc-link.md#where-it-is-shown)); the two newest lines of the link's log |
| DIAG | how the train stands with the network in the title band; what the network has granted it (authentication, admission, the router, the encrypted tunnel, the check on every message, the picture of the traffic), with the time each grant has left; each piece of wayside equipment with its address and how soon it answers; the account of the messages since the train signed in, and the changes of cell, of zone and of radio; the other trains it has been told of; the newest line of the link's log |
| MSG | the state of the voice radio, or how many instructions wait to be acknowledged, in the title band; what the driver and the control centre have said to each other, the eleven newest first: the time, who spoke, whether by voice (PHONIE) or in writing (ÉCRIT), the words, and for an instruction whether it has been acknowledged |

RÉSEAU, DIAG and MSG are drawn from the `PCCLink`, not from the technical model
([pcc-link.md](pcc-link.md#where-it-is-shown)). Whatever page of the service display is showing, a fault of
the link is told in a band across its foot (`alertBand`): red for one that costs the movement authority,
amber for one that does not.

PROFIL and LIGNE do not use the technical model either. They are drawn from a `RouteView`
([`Cab/RouteView.swift`](../Cabine/Cab/RouteView.swift)): the levels, curvature and limits sampled every
10 m round the train, the signals, platforms and trains within reach, and every station with its times. `Game`
takes a new one each time the page is about to be redrawn, and none while neither page is showing.

PROFIL | LIGNE
:---:|:---:
![Service display, PROFIL page on ligne 4 at Château Rouge](images/display-profil.png) | ![Service display, LIGNE page on ligne 11](images/display-ligne.png)

![Service display, BILAN page](images/display-bilan.png)

### Train Systems window

[`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) is the window opened with View ▸ Train Systems
(`⌘T`). Every 0.25 s `Game` copies the session's `TrainSystems` into `SystemsModel.snapshot` and its
`PCCLink` into `SystemsModel.link`; both are nil on the idle scene behind the start screen, and the window
shows "No Train in Service" unless a service is being driven or is paused. The sidebar lists the
`SystemsSection`s in order, and `AppModel.systemsSection` remembers the choice. The window's subtitle names
the set and its type: "Rame 28 · MP 89 CC" in the first picture below, which is of a service seeded from
the clock, where the tools' seed makes it rame 21. Unlike the cab's pages, the window is localised in
English and French. Panes are built from a handful of private views: `Panel`, `Tiles` of `Readout`s,
`Sheet` tables, `Meter` bars, `HistoryChart` (Swift Charts over the two-minute history) and `PressureRing`.

| Section | Shows |
| --- | --- |
| Synopsis | a card for each car (the number painted on it, load meter, passengers, effort, cylinders, saloon temperature) and one for every other section, with a status dot and two figures; clicking a card opens that section |
| 750 V Supply | voltage, current, power at the shoes, receptivity, nearest substation; two minutes of line voltage; the line breakers; each bogie's shoe wear strip |
| Traction | effort at the rail, power at the DC links, hottest winding; per inverter: breaker, filter voltage, line current, effort, modulation, inverter and rheostat temperatures; per motor: torque, speed, phase current, voltage, frequency, slip, shaft power, winding and bearing temperatures |
| Braking | electric and disc brake force, rheostat power, receptivity; per car: cylinders, disc and motor force, brake mode, rheostat and disc temperatures, linings; two minutes of the cab's cylinder pressure |
| Compressed Air | the main reservoir and the compressor thresholds; per compressor: state, lead or standby, delivery temperature, run time this service, hours, starts; two minutes of reservoir pressure; air springs, weighed load and cylinders per car |
| Doors | fifteen lamps a side; for the side picked, each door's state, opening, operator current and cycles |
| Auxiliaries | power taken from the line, cab temperature and air conditioning, and whether the low-voltage load is carried in full or shed; the converters; the batteries |
| Running Gear | per bogie: load and guide tyre pressures with the hottest of each, bearings, gear oil; for the bogie picked, every tyre as a ring filled to its pressure (red more than 1 bar under nominal) with its temperature and tread |
| Passengers and Comfort | passengers aboard, capacity, mass of the train, air around it; per car: the number painted on it (Number), passengers, its places at four standing to the square metre (Places), the load, which is the one over the other, mass, saloon temperature, ventilation |
| Energy and Statistics | the energy account in kWh with net consumption and the share returned; two minutes of power at the shoes (drawn and returned, without the rheostats) and of speed; eighteen figures for the service, from distance and commercial speed to the hottest parts and the odometer |
| Network | the link to the control centre, from `SystemsModel.link`: its state, the time an answer takes, the share of messages lost and the rate each way, and who the control centre is (the game, or in PCC mode a real one, by name); the two radios; signing in, a row for each of its thirteen steps with the time it was done and what it settled; access and security, a row for each thing the network grants; the wayside equipment with addresses and answer times; the messages since signing in; and each flow with its direction, period and count ([pcc-link.md](pcc-link.md#where-it-is-shown)) |
| Journal | the whole journal, newest first |

![Train Systems window, Traction pane, at rest](images/systems-window.png)

![Synopsis pane while braking into a station](images/systems-synopsis.png)

## Real-world counterparts

| In the model | On the MP 89 CC |
| --- | --- |
| `Rame.cars`: S1, N1, N2, N3, S2 | the five-car formation of Ligne 6, S-N-N-N-S: driving trailers at the ends, motor cars between |
| `RameIdentity` | one of the fleet's 52 sets, numbered 01 to 52, with the numbers painted on its cars: 89 S, 89 N1 and 89 N2 followed by twice the set's number, or one less |
| `TractionUnit` | a motor car's traction chain: line breaker (DISJONCTEUR), input filter, GTO voltage-source inverter (ONDULEUR), braking rheostat |
| `Motor` | an Alstom 4 ELA 2848 C self-ventilated three-phase asynchronous motor on each B' bogie, driving both axles through a 9.113 reduction |
| `Supply` | 750 V DC collected by shoes on the guide bars (CAPTAGE 750 V) and returned through the running rails |
| `CarBrake` | the disc brakes behind the electrodynamic regenerative brake |
| `Air`, `Compressor` | the main reservoir pipe (CP) and the compressor in each S car |
| `Air.suspension`, `weighedLoad(ofCar:)` | the air springs of the secondary suspension and the load-weighing (PESAGE) |
| `Door` | three double-leaf 1.65 m doors a side on every car, with electric operators |
| `Converter`, `Battery` | the static converter (CONVERTISSEUR STATIQUE) and the battery of each S car |
| `shedding` | nothing known: load shedding (DÉLESTAGE) is the game's own ([Load shedding](#load-shedding)) |
| `Bogie`, `Tyre` | nitrogen-filled load tyres beside steel safety wheels, horizontal guide tyres, collector shoes |

## Changing it

Keep the model an observer: it may read whatever `Session` can give it, but nothing in `Session` or
`TrainBody` should use its results except for display and sound, and for the air and the brake test of a
train being put into service.

**A new quantity.** Add a stored property, with its unit in a doc comment, to the part it belongs to (`Motor`,
`Bogie`, `Saloon`…), and work it out where that part is updated: in `step` or `driveUnit` if it changes
quickly, in `updateRunningGear` or `updateSaloons` if it is slow and thermal. If it needs something new from
the simulation, add a field to `TrainSystems.Input` and fill it in `Session.updateSystems(dt:input:line:)`. A
figure that describes the train goes in `Rame`, with its source added to the header's published list or left
with the estimates; a constant of the model goes with the private ones in `TrainSystems`. If it needs a seeded
starting value, draw it after the existing draws in `init(substations:clock:seed:rame:)`; otherwise every later
seeded value, and so the figures in every `--pages` image, change. To graph it, add it to `Sample` and to the
`history.append` in `step`. To log it, add an `EventKind` case: the exhaustive `legend` and `title` switches
will ask for its French and localised wording. Give it a plausible range in `Headless.systemsCheck` if it can
go wrong, and run `--selftest`.

**A display page.** Add a case to `TechnicalPage` or `ServicePage` with its `tab` legend; the tab strip, the
page keys and `--pages` all follow `allCases`. Write its drawing function in `CabPages` from `frame`,
`carHeader`, `label`, `value`, `bar` and `centredBar` in the 648 × 396 space (`Canvas.polyline` and
`fillPolygon` draw a curve in one stroke), and add it to the switch in `drawTechnical` or `drawService`.
Decide `isLive`: a page of measurements redraws on `refresh`, while a page of session data needs its fields
in `CabDisplayData`, filled in `Game.syncCabFromSession(snap:)` and copied in `technicalFace` or
`serviceFace`. A page that draws the line takes it from `RouteView`: add what it needs to
`RouteView.make(session:line:)`. A page that shows something else of the session is handed it as RÉSEAU is
handed the link: `Cab.link`, set in `syncCabFromSession`, and a parameter of `drawService`. The `--tech` and
`--svc` capture options take the page's raw value, and the README lists their range.

**The instrument display.** Add the reading to `CabDash.Data`, fill it in `Game.syncCabFromSession(snap:)`,
rounded to the step it is shown to, and draw it in `CabDash`. If the dials are to show it too it needs a
`CabNeedle`, a face in `CabArt` and a scale in `GaugeScale`.

**A Train Systems pane.** Add a case to `SystemsSection` with a `title` and an SF Symbol, write a private pane
view that takes `s: TrainSystems` from the building blocks above, add it to the switch in `SystemsPane`, and
give it a summary in `OverviewPane.summary(for:)`. Its strings are `LocalizedStringResource`s, so add their
French to [`Localizable.xcstrings`](../Cabine/Localizable.xcstrings).

`--pages <directory>` lets an automatic service run, then writes every display page and every pane to PNG,
which is the quickest way to check a layout against real figures; it fails if any page or pane is missing. See
[developer-tools.md](developer-tools.md).

## File map

| File | What it holds |
| --- | --- |
| [`Sim/Rame.swift`](../Cabine/Sim/Rame.swift) | the formation and the train's figures, with the published/estimate split in its header; `RameIdentity`, the set that works a service |
| [`Sim/TrainSystems.swift`](../Cabine/Sim/TrainSystems.swift) | the technical model: `Input`, `Power`, the parts, `step`, `stable()`, the energy account, statistics, history and journal |
| [`Sim/TrainPhysics.swift`](../Cabine/Sim/TrainPhysics.swift) | `TrainSpec`, `TrainBody` (the motion and the demands) and `AutoDriver` |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | the substations, the passengers in each car, `updateSystems`, the instrument readings, the session's journal entries, and how far a train has been put into service |
| [`Sim/PCCLink.swift`](../Cabine/Sim/PCCLink.swift) | the link to the control centre and the driver's radio, which the RÉSEAU, DIAG and MSG pages show ([pcc-link.md](pcc-link.md)) |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | the 120 Hz step, `syncCabFromSession` (instruments, lamps, display data), `SystemsModel`, `SoundState` |
| [`Cab/Cab.swift`](../Cabine/Cab/Cab.swift) | `CabDisplayData`, the form of the instruments, the needle springs, lamp and display updates, `showCarNumber` |
| [`Cab/CabModel.swift`](../Cabine/Cab/CabModel.swift) | `CabInstruments`, `CabNeedle`, `CabLamp` with its legends and colours, and where the instruments sit |
| [`Cab/CabDash.swift`](../Cabine/Cab/CabDash.swift) | the instrument display: `CabDash.Data` and its drawing |
| [`Cab/CabArt.swift`](../Cabine/Cab/CabArt.swift) | `GaugeScale`, the dial faces and the car-number plate |
| [`Cab/CabPages.swift`](../Cabine/Cab/CabPages.swift) | the nine technical and nine service pages, the alert band, and the starting screen and check-list of a train being put into service |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | `SystemsSection`, the Train Systems window and `writePanes` |
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | `--selftest` with `systemsCheck`, and `--pages` |
