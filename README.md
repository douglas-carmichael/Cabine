# Cabine

A metro driving simulator for macOS, seen from the driver's seat. You work a fully modelled 3D desk —
traction/brake controller, door buttons, selector switches, gauges and displays — and take a five-car
rubber-tyred train along **Ligne 21**, eleven stations between Porte du Levant and Porte du Couchant.

![Running into Jardin d'Hiver](docs/images/cab-station.jpg)

Cabine is an original game. It is inspired by the genre of browser metro simulators such as Paris Metro
Driver, but shares no name, line data, artwork, sounds or code with any of them; the line, stations,
livery and signage are all invented. What is under the floor is not: the train's systems are modelled on a
real one, the RATP's MP 89 CC (see [The train](#the-train)).

- Swift 6 · SwiftUI app shell · Metal renderer · macOS 27
- No art, model or sound assets: geometry, textures, signage, dial faces and audio are all generated in code
- English and French
- How it works, module by module: [docs/](docs/README.md)

## Run it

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
| Train Systems window | `⌘T` | |
| Look around / zoom | Drag outside a control · scroll or pinch | |
| Face forward | `R` | |
| Pause | `esc` | |

A typical station stop: brake for the platform, stop with the yellow marker beside your right-hand window,
open the right-hand doors, wait for the DÉPART lamp, close the doors, take power. Every stop is scored for
accuracy, punctuality and comfort; breaking the rules costs points. **Help ▸ Cabine Help** has the full manual,
and every action is also in the **Drive** menu. Game controllers are supported.

Three rule sets: *Relaxed* (nothing brakes the train for you and unsafe door openings are blocked, though
mistakes still cost points), *Standard* (speed supervision and signal protection apply the emergency brake)
and *Expert* (adds the vigilance device and a tighter timetable).

Three driving modes on the CONDUITE selector:

- **CM** (conduite manuelle): you drive.
- **PA** (pilotage automatique): press DÉPART and the train runs to the next station and stops at the marker.
  You still open and close the doors and give every departure — the way it works on lines that keep a driver
  in the cab.
- **CA** (conduite automatique): the train runs the whole service by itself, as driverless lines do. It opens
  the doors at the marker, closes them when departure is due, and leaves once the starting signal allows.

In PA and CA, moving the controller or an emergency brake application hands the train back to you; under CA,
return the controller to 0 and press DÉPART to hand it back.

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
  batteries; passengers, mass, temperature and ventilation of each car.
- **Running gear**: forty nitrogen-filled load tyres and forty guide tyres, with pressure, temperature and
  tread; bearings and shoes.
- **Energy and statistics**: energy drawn, returned, burnt and used by the auxiliaries, consumption per
  kilometre, times powering, coasting and braking, peaks, counters, two minutes of history and a journal.

The model only observes: `TrainBody` remains the single source of the train's motion, so the timetable,
scoring and automatic driving are unaffected by it. It feeds the instruments on the desk (the ammeter and
the CP/CF duplex gauge), the pages of the two displays, and the **Train Systems** window (`⌘T`), where every
system can be opened in detail.

Published figures come from the French and English Wikipedia articles on the MP 89 and from Métropolitor:
formation S-N-N-N-S, 75.4 m, 2 000 kW for eight Alstom 4 ELA 2848 C motors (so 250 kW each), GTO inverters,
9.113 reduction, 750 V, regenerative and disc braking, 144.2 t for six cars, 1.65 m doors with electric
operators. Everything finer than that (efficiencies, thermal constants, pressures, ratings of the auxiliaries,
substation spacing) is not published and is an engineering estimate, chosen to be consistent with those
figures; `Cabine/Sim/Rame.swift` says which is which. How automatic driving is shared between the train and
its driver follows RATP's own account of its GoA2 and GoA4 lines. [Train systems](docs/train-systems.md) goes
through the model in detail.

## What is in the box

- **Cab**: shell, glazing and wrap-around desk; an 11-position controller, illuminated push buttons, selector
  switches, emergency stop; speedometer, duplex brake gauge and ammeter with sprung needles; eight annunciator
  lamps; two live displays with page keys: eight technical pages (doors, the rame at a glance, traction,
  braking, air, supply, tyres, passengers) and three service pages (next stop and timetable, energy, journal).
  Every control can be operated with the pointer and shows its name when hovered.
- **World**: 7.6 km of double-track tunnel with easement curves and gradients, refuge niches, cable runs and
  lamps; eleven vaulted, tiled stations with posters, name plates, seats, way-out passages, strip lighting and
  waiting passengers; rubber-tyre track with roll ways and guide bars.
- **Operation**: fixed-block three-aspect signalling, other trains ahead and on the opposite track, permanent
  speed restrictions with lineside boards, door interlocks, boarding, a timetable built from reference runs,
  speed supervision, signal protection, vigilance device, and two levels of automatic driving (PA and CA).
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
- Respects Reduce Motion (no cab sway or motion blur), pauses when hidden or in the background, supports
  Game Mode, full screen and game controllers, and labels its HUD for VoiceOver.

## Documentation

The [docs](docs/README.md) folder explains how Cabine works and how to change it:

- [Architecture](docs/architecture.md): modules, launch, the frame loop, state, input, windows, concurrency
- [Rendering](docs/rendering.md): the Metal pipeline, lighting, post-processing, procedural textures and meshes
- [The world](docs/world.md): Ligne 21, the alignment, tunnels, stations, lineside, rolling stock, the cab model
- [Train systems](docs/train-systems.md): the MP 89 CC model, its figures and sources, displays and windows
- [Operations](docs/operations.md): dynamics, signalling, traffic, supervision, doors, driving modes, scoring
- [Sound](docs/audio.md): the synthesiser, its voices, station announcements
- [Developer tools](docs/developer-tools.md): the command-line modes in full

## Project layout

```
Cabine/
  App/      entry point, app model, menus, developer tools (headless capture, self-test, icon generator)
  UI/       SwiftUI: root window, HUD, panels, Train Systems window, Settings, Help, and the Metal host view
            with input handling
  Engine/   renderer, shaders, procedural surface textures, mesh builder, text/texture factory
  World/    line definition, tunnel/station/lineside builders, rolling stock, signage, passengers
  Cab/      cab model, control behaviour and animation, faceplate and dial artwork, display pages
  Sim/      train physics, the technical model of the rame, signalling, traffic, the service session
            (rules, timetable, scoring), game glue
  Audio/    synthesiser and audio engine
```

## Developer tools

The app binary doubles as a command-line tool (none of these open the normal UI):

```sh
APP=build/DerivedData/Build/Products/Release/Cabine.app/Contents/MacOS/Cabine

# Simulation and sound self-test: runs both directions end to end under PA and under CA, checks the technical
# model's figures and energy account, who has the train when control changes hands and where a stop counts as
# an arrival, then drives a service by hand
$APP --selftest

# Render a frame offscreen to a PNG
$APP --capture shot.png --station 3 --offset -60 --size 1920x1080 [--yaw 40 --pitch -10 --fov 50]
     [--u <metres>] [--dir east] [--speed 60] [--no-cab] [--frozen] [--simulate 20] [--scale 0.67]
     [--notch 3] [--pax 300] [--mode 0|1|2] [--tech 0…7] [--svc 0…2]

# Let a service run itself for a while, then write every display page and every Train Systems pane to PNGs
$APP --pages <directory> [--at 300] [--dir east]

# Regenerate the app icon
$APP --make-icon Cabine/Assets.xcassets/AppIcon.appiconset
```

`--ui-snapshot out.png --ui-phase title|driving|paused|summary|inspector|help|settings|systems` launches the real app,
optionally plays a script of key presses and clicks (`--ui-script "26;key:c;5;key:w;click:doorClose"`), saves
an image of the window and quits. That image is of the view hierarchy, without the Metal view or glass; add
`--ui-screen` to have `screencapture` take the whole window instead.

`Debug` builds are compiled with optimisation as well: the world is generated at launch and unoptimised
Swift makes that slow.

[Developer tools](docs/developer-tools.md) lists every option, and [docs/README.md](docs/README.md#regenerating-the-screenshots)
has the commands that made the screenshots.
