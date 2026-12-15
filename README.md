# Cabine

A metro driving simulator for macOS, seen from the driver's seat. You work a fully modelled 3D desk —
traction/brake controller, door buttons, selector switches, instruments and displays — and take a five-car
rubber-tyred train along **Ligne 21**, eleven invented stations between Porte du Levant and Porte du
Couchant, or along a real line of the Paris Métro: **lignes 1, 4, 6, 11 and 14**, with their stations where
they really are and their real curves between them.

![Running into Jardin d'Hiver](docs/images/cab-station.jpg)

Cabine is an original game. It is inspired by the genre of browser metro simulators such as Paris Metro
Driver, but shares no name, data, artwork, sounds or code with any of them. Ligne 21, the livery, the posters
and the signage are invented. The real lines are built from open data (OpenStreetMap, Île-de-France Mobilités
and IGN: see [The lines](#the-lines)), and the train's systems are modelled on a real one, the RATP's MP 89 CC
(see [The train](#the-train)). Cabine is not an RATP product, and the RATP has not approved it. As it stands
it has no agreement with the RATP and uses nothing of its but the names and numbers of its lines and
stations. The source is public; a built release of the app is to come only with the RATP's authorisation,
which has still to be obtained ([Lines](docs/lines.md#before-a-release)). The data's credits and licences
are in [CREDITS.md](CREDITS.md).

- Swift 6 · SwiftUI app shell · Metal renderer · macOS 27
- No art, model or sound assets: geometry, textures, signage, dial faces and audio are all generated in code.
  The only data files hold the real lines' stations, curves and ground levels
- English and French
- How it works, module by module: [docs/](docs/README.md)
- The data of the real lines and its licences: [CREDITS.md](CREDITS.md)
- Its control centre, for PCC mode, is a separate app with its own repository: [cabinePCC](https://github.com/douglas-carmichael/cabinePCC)

## Run it

```sh
git clone https://github.com/douglas-carmichael/Cabine
```

Open `Cabine.xcodeproj` in Xcode 27 and press **Run** (the scheme runs the optimised Release build).

From Terminal:

```sh
xcodebuild -project Cabine.xcodeproj -scheme Cabine -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/Cabine.app
```

Requires macOS 27 on Apple silicon.

## Driving

| Action | Keys | On the desk |
| --- | --- | --- |
| Controller forward / back | `W` `S` or `↑` `↓` | Drag or scroll the lever |
| Neutral | `N` | |
| Emergency brake | `B` or `⌫` | Red mushroom button |
| Open right / left doors | `E` / `Q` (or `→` / `←`) | OUVERTURE DROITE / GAUCHE |
| Close doors | `C` | FERMETURE |
| Depart (PA) · hand back to the train (CA) | `D` | DÉPART |
| Driving mode | `P` | CONDUITE CM · PA · CA |
| Horn | `H` | AVERTISSEUR |
| Acknowledge vigilance | `Space` | VIGILANCE |
| Reverser | `[` `]` | INVERSEUR |
| Headlights, cab light, instrument lighting | `L` `K` `I` | ÉCLAIRAGE |
| Technical display: next / previous page | `T` / `⇧T` | Keys beside the left display |
| Service display: next / previous page | `Y` / `⇧Y` | Keys beside the right display |
| Look closely at the technical display, the instruments, the service display; again to look back | `1` `2` `3` | Click the display |
| Radio: call the control centre or take its call · acknowledge a message · emergency call | `G` · `A` · `U` | APPEL · ACQUIT · URGENCE |
| Putting the train into service: service switch · line breakers | `M` · `J` | MISE EN SERVICE · DISJONCTEURS |
| Load shedding: emergency lighting only and no ventilation, so that the batteries last | `X` | DÉLESTAGE 0 · 1 |
| Train Systems window | `⌘T` | |
| Look around / zoom | Drag outside a control · scroll or pinch | |
| Face forward | `R` | |
| Pause | `esc` | |

A typical station stop: brake for the platform, stop with the yellow marker beside your right-hand window,
open the right-hand doors, wait for the DÉPART lamp, close the doors, take power. Every stop is scored for
accuracy, punctuality and comfort; breaking the rules costs points. **Help ▸ Cabine Help** has the full manual,
every driving action is also in the **Drive** menu, the radio and its coded reports are in the **Radio**
menu, and the views are in the **View** menu. Game controllers are supported.

Three rule sets: *Relaxed* (nothing brakes the train for you and unsafe door openings are blocked, though
mistakes still cost points), *Standard* (the train's own equipment applies the emergency brake: speed
supervision, the braking curve to the end of the movement authority, the loss of that authority, and signal
protection when the train is running on the signals) and *Expert* (adds the vigilance device and a tighter
timetable).

Three driving modes on the CONDUITE selector:

- **CM** (conduite manuelle): you drive.
- **PA** (pilotage automatique): press DÉPART and the train runs to the next station and stops at the marker.
  You still open and close the doors and give every departure — the way it works on lines that keep a driver
  in the cab.
- **CA** (conduite automatique): the train runs the whole service by itself, as driverless lines do. It opens
  the doors at the marker, closes them when departure is due, and leaves once the way ahead is open to it.

In PA and CA, moving the controller or an emergency brake application hands the train back to you; under CA,
return the controller to 0 and press DÉPART to hand it back. One stop is not yours to undo: in PCC mode, a
train under CA that the control centre's operator has braked takes itself again when the operator lets the
brake off, as a train with nobody aboard has to.

The trains are kept apart by CBTC in moving block. Your train reports where it is by radio and is given a
movement authority: leave to run as far as a margin short of the train ahead, which moves on as that train
does, so you may come up close behind it. What you may do is shown in the cab, not at the trackside: how
far the authority reaches, and a pointer at the speed above which the train's own equipment will brake it.
The lineside signals stay dark, each with a lit cross. If the train loses its authority it is braked to a
stand (under Relaxed rules only while it is driving itself: a driver is just told), the signals light, and
you carry on by hand on them until the link is back. How often the link goes wrong is a setting
(Settings ▸ General ▸ Network incidents).

You and the control centre talk by radio. APPEL calls it, or takes its call when the button flashes; the
Radio menu sends coded reports, which the centre answers in writing; ACQUIT acknowledges an instruction.
What is said is on the MSG page of the service display.

With **Put the train into service myself** chosen on the start panel, the service begins with the train
stabled at the platform, dark. You wake it with the service switch, close its line breakers, see that
nothing of its load is shed, wait for its air, test its brakes and its vigilance device, call the control
centre and open the doors, each step told as you come to it.

As it comes, the game is its own control centre. In **PCC mode** (Settings ▸ General) it takes its line, the
other trains of that line and its movement authority from a real one on the network: [cabinePCC](https://github.com/douglas-carmichael/cabinePCC), a control
room of its own for Cabine cabs, with a windowless form for a machine without a screen. Start it, give
Cabine its address (`127.0.0.1` when it is on the same Mac), and start a service. It keeps the lines and
hands the game the one it is running, so the line is no longer yours to choose. It drives the automatic
trains, so a driver alone on the line still has trains ahead and coming the other way; another Cabine's
train is among them, where its driver has taken it. It keeps every train apart in moving block, and its
operator can hold your train, brake it, write to you and ring you. The RÉSEAU page shows the connection to
it and what is wrong with it, if anything is. If it stops answering, your train loses its movement
authority, as it does when the radio fails ([The link to the control
centre](docs/pcc-link.md#pcc-mode-a-real-control-centre)).

## The lines

Choose the line in the start panel, then the direction, the station to start from and the rules.

| Line | | Stations | Length | The MP 89 CC there |
| --- | --- | ---: | ---: | --- |
| 21 | Porte du Levant – Porte du Couchant | 11 | 7.1 km | An invented line |
| 1 | La Défense (Grande Arche) – Château de Vincennes | 25 | 16.4 km | 1997–2012 |
| 4 | Porte de Clignancourt – Bagneux – Lucie Aubrac | 29 | 13.2 km | 2011–2023 |
| 6 | Charles de Gaulle – Étoile – Nation | 28 | 13.6 km | Since 2023 |
| 11 | Châtelet – Rosny-Bois-Perrier | 19 | 12.2 km | Never |
| 14 | Saint-Denis – Pleyel – Aéroport d'Orly | 21 | 27.8 km | Never |

![Ligne 4 running into Châtelet](docs/images/ligne-4-chatelet.jpg)

On the real lines the stations are in order under their own names, each at its real distance along the track
from the last, and the line turns where it turns in Paris: hard round Bastille on ligne 1, through a right
angle between Gare du Nord and Gare de l'Est on ligne 4. Ligne 11 keeps the speed limits it really has. The
stations and their distances come from OpenStreetMap (© OpenStreetMap contributors), the curves from
OpenStreetMap or from Île-de-France Mobilités' open data, whichever draws the line more finely.

Three things are not the real line's. Gradients are an estimate made from the ground level above (IGN),
because nobody publishes the real ones. Every station is drawn straight, with a platform on each side. And
the stretches that are really in the open air run in tunnel like the rest: 6.1 km of ligne 6's 13.6, the
bridges at Neuilly and Bastille on ligne 1, the viaduct at Coteaux Beauclair on ligne 11.
[Lines](docs/lines.md) has the detail, the sources and their licences, and the importer that builds the data.

## The train

The rame is an **MP 89 CC in the five-car formation of Ligne 6**: two driving trailers (S) carrying the
compressors, static converters and batteries, and three motor cars (N), each with a GTO inverter and one
asynchronous motor on each bogie, fed at 750 V from the guide bars. A technical model works out, from the
train's motion and what the driver asks of it, what every part is doing:

- **Supply**: voltage at the shoes sagging with the load and the distance to the substations, and rising in
  braking; how much of the braking energy the line can take back depends on what the trains nearby are drawing.
- **Traction**: three chains, six motors: torque, speed, phase current, voltage, frequency and slip, the
  inverter's modulation pattern, and the temperatures of windings, bearings, inverters and gear oil.
- **Braking**: the motors brake first, returning energy to the line or burning it in the rheostats; the discs
  take over as the train comes to rest, hold it there, and do all the work in an emergency application.
- **Air**: main reservoir pipe, two compressors taking turns, brake cylinders by car, and the air springs
  whose pressure weighs each car's load.
- **Doors, auxiliaries, saloons**: thirty doors with their operators and cycle counts; converters and
  batteries; the passengers in each car, counted in and out at every stop, with its mass, temperature and
  ventilation.
- **Running gear**: forty nitrogen-filled load tyres and forty guide tyres, with pressure, temperature and
  tread; bearings and shoes.
- **Energy and statistics**: energy drawn, returned, burnt and used by the auxiliaries, consumption per
  kilometre, times powering, coasting and braking, peaks, counters, two minutes of history and a journal.

The motion itself comes from the forces on the train, not from a table of accelerations: the motors' effort
(223 kN from rest, then 2 120 kW), the brakes, the rolling resistance of the tyres, the air in the tunnel, the
drag of the curves and the gradient under each of the five cars, all acting on a mass that goes from 119 t
empty to 158 t with every place taken. The published performance is met at that full load on the level: 1.25
m/s² from rest, 70 km/h, 1.78 m/s² in an emergency stop. Gradients reach 40 ‰, which is nearly a third of the
starting acceleration, so the same notch does not do the same thing twice running; the PROFIL page shows what
is coming and the MARCHE page what each force is doing ([Operations](docs/operations.md#the-trains-motion)).

The model only observes: `TrainBody` remains the single source of the train's motion, so the timetable,
scoring and automatic driving are unaffected by it. It feeds the instruments on the desk (the two brake
pressures, the traction current and the line voltage), the pages of the two displays, and the **Train
Systems** window (`⌘T`), where every system can be opened in detail.

Each service is worked by a set of its own, one of the fleet's fifty-two: its number, the numbers painted on
its five cars and the distance it has run go with it, and a plate in the cab carries the number of the
leading car.

Published figures come from the French and English Wikipedia articles on the MP 89 and from Métropolitor:
formation S-N-N-N-S, 75.4 m, 2 000 kW for eight Alstom 4 ELA 2848 C motors (so 250 kW each), GTO inverters,
9.113 reduction, 750 V, regenerative and disc braking, 144.2 t for six cars, 1.65 m doors with electric
operators, 1.25 m/s² of acceleration, 70 km/h and 1.78 m/s² of emergency braking, and the numbering of the
fleet's 52 sets and of their cars. Everything finer than that (efficiencies, thermal constants, pressures,
ratings of the auxiliaries, substation spacing, the distance a set has run) is not published and is an
engineering estimate, chosen to be consistent with those figures; `Cabine/Sim/Rame.swift` says which is
which. How automatic driving is shared between the train and its driver follows RATP's own account of its
GoA2 and GoA4 lines. [Train systems](docs/train-systems.md) goes through the model in detail.

The rame keeps a radio link to the line's control centre, the PCC, and its movement authority comes by it.
Three pages of the service display show the link: RÉSEAU, with its two radios and the access points they are
on, the addresses at each end and every flow of messages with what the last one said; DIAG, with how the
train signed in to the network and how many messages got through; MSG, with what the driver and the centre
have said. While the train signs in, RÉSEAU lists the thirteen steps of it, from the radios' scan of the
band to the zone controller placing the train on the line, each with what it settled; in PCC mode it
shows the connection to the real control centre and its alarms. The radio is modelled
on a published report, ETSI TR 103 580 (2019), which describes the 5.9 GHz radio of the CBTC systems
installed on RATP lines, and the moving block on published descriptions of CBTC; keeping the lineside
signals and cancelling them, each behind a lit cross, is borrowed from how signals are cancelled under SACEM
on RER A. Where the access points stand, the addresses, the steps of signing in, the faults, the margins and
braking rates, and everything said on the radio are made up: none of it is the RATP's. The control centre is
simulated inside the game, unless PCC mode is on ([The link to the control centre](docs/pcc-link.md),
[Operations](docs/operations.md#signalling)).

## What is in the box

- **Cab**: shell, glazing and wrap-around desk; an 11-position controller, illuminated push buttons, selector
  switches, emergency stop; an instrument display with the speed and the limit on its scale, the two brake
  pressures, the traction current and the line voltage, or in its place (Settings ▸ General) a speedometer,
  duplex brake gauge and ammeter with sprung needles; nine annunciator lamps; two live displays with page
  keys: nine technical pages (doors, the rame at a glance, the forces on it, traction, braking, air, supply,
  tyres, passengers) and nine service pages (next stop and what lies before it, the profile of the line
  ahead, the whole line with its trains and timetable, energy, the figures of the service, journal, the link
  to the control centre, its diagnostics, the messages exchanged with the centre); cab signalling on the
  instrument display and the service display; a radio plate with call, acknowledge and emergency buttons; a
  service switch and a line-breaker button for a train that starts stabled, and beside them a switch that
  sheds the low-voltage load (DÉLESTAGE) when the batteries have to last; a plate with the number of the
  leading car. Every control can be operated with the pointer and shows its name when hovered, and a click
  on a display turns the driver's view to read it.
- **World**: double-track tunnel with easement curves and gradients, refuge niches, cable runs and lamps,
  7.6 km of it on Ligne 21 and up to 28 km on a real line, with an alarm point and a distance plate every
  hundred metres and a relay cabinet by each signal; vaulted, tiled stations with name plates, seats, way-out
  passages, strip lighting and litter bins, a barrier and an alarm point at each end of the platforms and a
  mirror at their head for the driver; people on the platforms who wait, stroll and sit, walk to where the
  doors will stop as a train runs in, let those getting out pass, get in, and leave by the way out; other
  trains with doors that slide open at the platforms and windows that show the saloon and the people in it,
  some of whom get out at each stop; forty posters for invented shows, shops and services, of which each
  station carries five to seven, drawn by lot each time a line is loaded; rubber-tyre track with roll ways
  and guide bars. Only the stretch round the train is built at any moment, so a long line costs no more than
  a short one.
- **Operation**: CBTC in moving block, with a movement authority that comes by radio, braking curves to the
  end of it and fixed-block three-aspect lineside signals to fall back on; a radio link to the control
  centre that the train signs in to step by step and that can go wrong, with the control centre played by
  the game or, in PCC mode, a real one on the network that runs the other trains; a voice radio with calls,
  coded reports and written instructions; other trains ahead and on the opposite track; permanent speed
  restrictions with lineside boards, door interlocks, passengers counted car by car and platforms that fill
  between trains, a timetable built from reference runs, speed supervision, signal protection on the
  signals, vigilance device, a train that can be put into service step by step, and two levels of automatic
  driving (PA and CA), under which the controller moves by itself, in silence, to the notch the train is
  asking for.
- **Rendering**: forward HDR pipeline with 4× MSAA, GGX shading, analytic tube and spot lights, light entering
  the cab only through its windows, a shadow-mapped cab lamp, screen-space ambient occlusion in the cab,
  camera motion blur, bloom, eye adaptation and ACES tone mapping. MetalFX upscales when rendering below the
  display resolution.
- **Sound**: a real-time synthesiser (motors and inverter, tyres, tunnel rumble, joints, curve squeal, brakes,
  doors and buzzer, horn, alarms, chimes, compressor) plus French station announcements.

## macOS integration

Start | Driving
:---:|:---:
![Start panel](docs/images/window-start.jpg) | ![Main window during a station stop](docs/images/window-driving.jpg)

- SwiftUI `App` with a main `Window`, a Train Systems window, a Help window and a `Settings` scene; menus for
  every action.
- Liquid Glass throughout: toolbar, HUD (`glassEffect`, `GlassEffectContainer`), panels and glass buttons.
- macOS 27 APIs: toolbar visibility priorities (`ToolbarItemVisibilityPriority(higherThan:)`), the `.tabs`
  picker style, `systemPrefersReducedResourceUsage`, typed `NotificationCenter` messages for window occlusion
  and app deactivation, and the throwing `AVAudioEngine.connectNode`.
- Respects Reduce Motion (no cab sway or motion blur, and no sweep of the view when turning to a display),
  pauses when hidden or in the background, supports Game Mode, full screen and game controllers, and labels
  its HUD for VoiceOver.

## Documentation

The [docs](docs/README.md) folder explains how Cabine works and how to change it:

- [Architecture](docs/architecture.md): modules, launch, the frame loop, state, input, windows, concurrency
- [Lines](docs/lines.md): the real lines, what is real and what is estimated, sources and licences, the importer
- [Rendering](docs/rendering.md): the Metal pipeline, lighting, post-processing, procedural textures and meshes
- [The world](docs/world.md): a line as data, the alignment, tunnels, stations, lineside, the people on the platforms, rolling stock, the cab model
- [Train systems](docs/train-systems.md): the MP 89 CC model, its figures and sources, the instruments, displays and windows
- [The link to the control centre](docs/pcc-link.md): the radio link, how the train signs in and what goes wrong, the driver's radio, PCC mode with a real control centre, what is published and what is made up
- [Operations](docs/operations.md): dynamics, moving-block signalling, traffic, supervision, doors, passengers, driving modes, scoring
- [Sound](docs/audio.md): the synthesiser, its voices, station announcements
- [Developer tools](docs/developer-tools.md): the command-line modes in full

## Project layout

```
Cabine/
  App/      entry point, app model, menus, developer tools (headless capture, self-test, icon generator)
  UI/       SwiftUI: root window, HUD, panels, Train Systems window, Settings, Help, and the Metal host view
            with input handling
  Engine/   renderer, shaders, procedural surface textures, mesh builder, text/texture factory
  World/    lines (the invented one, and real ones read from Lines/), tunnel/station/lineside builders,
            rolling stock, signage, the people on the platforms and in the other trains
  Cab/      cab model, control behaviour and animation, faceplate and dial artwork, the instrument display,
            display pages
  Sim/      train physics, the technical model of the rame, moving-block signalling and the lineside signals,
            traffic, the service session (rules, passengers, timetable, scoring), the link to the control
            centre and the radio, the connection to a real control centre (PCC mode), game glue
  Audio/    synthesiser and audio engine
  Lines/    one data file for each real line
Tools/      import_lines.py, which builds those files from open data; window_shot.sh, for screenshots
```

## Developer tools

The app binary doubles as a command-line tool (none of these open the normal UI):

```sh
APP=build/DerivedData/Build/Products/Release/Cabine.app/Contents/MacOS/Cabine

# Simulation and sound self-test: runs both directions end to end under PA and under CA, checks the technical
# model's figures and energy account, the passengers counted in and out, the link to the control centre and
# that the automatic driver never has the train over a limit, who has the train when control changes hands,
# that the automatic driver's command is steady, a train following another in moving block, what the faults
# of the link do, a train put into service step by step, the radio, and where a stop counts as an arrival,
# drives a service by hand, runs a service each way and the automatic driver alone on every real line,
# watches the controller follow the automatic driver without a click and the prompts follow the CONDUITE
# selector, the desk of a stabled train, the people of a platform through a station stop and those inside
# another train, builds every line's world from end to end, puts the start panel through every line, and
# runs PCC mode against a control centre that the test plays itself.
# --line runs it all on one line instead of Ligne 21
$APP --selftest [--line 4]

# Describe every line: stations, distances, levels, curves, limits; or write each as a control centre keeps
# it in its library
$APP --lines [--line 4] [--verbose]
$APP --lines --export <directory> [--source <line file>]

# Run a service in PCC mode against a real control centre (cabinePCC), on the line it is on
$APP --pcc-test [--pcc 127.0.0.1:5289] [--line 4] [--dir reverse] [--station 8] [--mode 1|2] [--stops 2] [--verbose]

# Render a frame offscreen to a PNG
$APP --capture shot.png --station 3 --offset -60 --size 1920x1080 [--yaw 40 --pitch -10 --fov 50]
     [--line 4] [--u <metres>] [--dir reverse] [--speed 60] [--no-cab] [--frozen] [--simulate 20]
     [--scale 0.67] [--notch 3] [--pax 300] [--mode 0|1|2] [--tech 0…8] [--svc 0…8] [--seed 7]
     [--dials] [--shed] [--look technicalDisplay|instrumentDisplay|serviceDisplay] [--figures 1|2]
     [--fault accessPoint|interference|zoneController|supervision|tunnel|cell]
     [--prepare [--wake] [--demonstrate]]

# Let a service run itself for a while, then write every display page and every Train Systems pane to PNGs
$APP --pages <directory> [--line 4] [--at 300] [--dir reverse]

# Draw every poster, and say which ones the first stations of a line carry
$APP --adverts <directory> [--line 4] [--seed 7]

# Draw the start panel for each line, without a window on the screen
$APP --panels <directory>

# Rebuild the real lines' data files from OpenStreetMap, Île-de-France Mobilités and IGN (see docs/lines.md)
python3 Tools/import_lines.py

# Regenerate the app icon
$APP --make-icon Cabine/Assets.xcassets/AppIcon.appiconset
```

`--ui-snapshot out.png --ui-phase title|driving|paused|summary|inspector|help|settings|systems` launches the real app,
optionally plays a script of key presses and clicks (`--ui-script "26;key:c;5;key:w;click:doorClose"`), saves
an image of the window and quits. That image is of the view hierarchy, without the Metal view or glass; add
`--ui-screen` to have `screencapture` take the whole window instead. From a shell the app cannot open a
window from, `Tools/window_shot.sh` takes the same picture from outside.

`Debug` builds are compiled with optimisation as well: the world is generated at launch and unoptimised
Swift makes that slow.

[Developer tools](docs/developer-tools.md) lists every option, and [docs/README.md](docs/README.md#regenerating-the-screenshots)
has the commands that made the screenshots.
