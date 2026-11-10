# Developer tools

The app binary is also a command-line tool: a self-test that drives whole services, an offscreen renderer, a
dump of every display page and Train Systems pane, scripted snapshots of the real windows, and the app-icon
generator. This page lists every option as the code reads it. How the app itself is put together is in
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
`--capture`, `--selftest`, `--pages` or `--make-icon` is present it calls `Headless.run` and exits with the
status that returns: no window, no menu bar and no sound engine. `Headless.run` then picks one:

1. `--make-icon <directory>` draws the app icon.
2. `--pages <directory>` dumps the display pages and Train Systems panes. Neither needs the GPU.
3. Otherwise it creates a Metal device, the `Renderer` and the whole `Game` (the world included), then runs
   `--capture` if it is present and the self-test if not.

An option may appear anywhere, and its value is the argument after it. `--make-icon`, `--pages` or `--capture`
with nothing after it, or followed by another option, says what it needs on standard error and exits with
status 64 before anything is built.

`--ui-snapshot` is not one of these: the app starts as usual, and `RootView` hands over to `UISnapshot` once
the game has loaded.

| Exit status | Meaning |
| --- | --- |
| 0 | Success |
| 1 | The self-test failed, the page dump was incomplete, or the icon could not be written |
| 2 | No Metal device |
| 3 | The renderer could not be set up (the error is printed on standard error) |
| 4 | `--capture`: the offscreen render target could not be created |
| 5 | `--capture`: the PNG could not be written |
| 64 | `--capture` without a file name, or `--pages` or `--make-icon` without a directory |

`--ui-snapshot` always quits normally; look at the image it wrote.

## Self-test

```sh
$APP --selftest              # a report, then SELFTEST PASSED or SELFTEST FAILED (n)
$APP --selftest --verbose    # also every message the services raise
```

`Headless.selfTest` runs five groups of checks in order and counts failed checks. The last line is
`SELFTEST PASSED` with exit status 0, or `SELFTEST FAILED (n)` with exit status 1. Services start from the
first station under Standard rules with `Session`'s default seed and are stepped at 1/60 s (the game steps at
1/120 s), for at most an hour of simulated time each. The self-test needs a Metal device, because
`Headless.run` creates the renderer and the world before it dispatches, although the checks use only the line.

### 1. Automatic services

Four whole services: westbound under PA, westbound under CA, eastbound under PA, eastbound under CA. Under PA
the test does the driver's share of the work: it opens the right-hand doors when the train has arrived, closes
them when departure is ready, and presses DÉPART. Under CA it touches nothing. Each service prints a summary
line (finished or not, elapsed time, top speed, score, and the yellow and red aspects it met) and a line per
stop (stop error, arrival delay, and accuracy, punctuality and comfort points). Each of these is a failure:

- a stop more than 0.6 m from its marker;
- each penalty, printed as `PENALTY <reason> -<points>`;
- a service that does not finish, or does not call at every station.

A message the session raises as a failure is printed with the train's position, speed and station index, the
signals within 400 m with their aspects, and the trains ahead.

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

The losses are the energy that went through the inverters (drawn from the line, less what was returned, burnt
in the rheostats or used by the auxiliaries) less the net work at the rail (traction less electric braking),
as a share of traction plus electric braking. The power at the shoes is `supply.power`, summed at every step,
which is what the displays show: agreeing with the energy account shows that it never counts what the
rheostats burnt. The energy account, the time spent powering, coasting, braking
and standing, the counters and the temperatures are printed for the westbound PA service, and for all four
with `--verbose`. What these quantities mean is in [train systems](train-systems.md).

### 2. Hand-over rules

One westbound session checks who has the train, in this order:

1. Turning the selector to CA for 0.4 s (half of `Session.selectorSettle`) and back engages nothing, and the
   doors stay open.
2. Under PA, with the doors closed but the reverser at neutral, DÉPART is refused with exactly one warning.
3. With the reverser forward, DÉPART starts PA.
4. Turning the selector up to CA on the move leaves the train driving itself.
5. Moving the controller under CA hands the train to the driver.
6. DÉPART hands it back.
7. The train stops at the next station within 0.6 m of the marker and opens its doors,
8. then closes them and leaves on its own,
9. and none of this costs a penalty.

A broken rule prints `HAND-OVER FAILED: <rule>`; otherwise the group prints `hand-over rules ok`. The rules
themselves are in [operations](operations.md).

### 3. Berthing

Six short westbound sessions check that an arrival is recognised exactly where the doors may safely be opened.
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

### 4. Manual drive

A scripted careful driver takes a westbound service by hand: whole notches only, a decision every 0.35 s,
braking for the stop marker, for red signals and for lower limits ahead. The group fails if the service does
not finish or misses a station, if a stop is more than 2 m from its marker, if any arrival is more than 25 s
late, or if there is a penalty. It checks that the controller, the brakes and the timetable are fair for
manual play.

### 5. Sound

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
world, the average time per frame, the draw calls and triangles of the last frame, the number of world chunks
and lights, and the train's position `u` along its direction of travel.

A capture does not read the app's settings. It always runs Standard rules with seed 21 and the default
post-processing (motion blur, ambient occlusion, bloom and MetalFX upscaling), so a command gives the same
scene whoever runs it.

| Option | Value | Default | Effect |
| --- | --- | --- | --- |
| `--size` | `<width>x<height>` | `1600x900` | Image size in pixels |
| `--frames` | count | 24 | Frames rendered before the image is kept (at least 1); the simulation, the cab's springs and eye adaptation run through them |
| `--dir` | `east` | west | Direction of the service; any other value means west |
| `--station` | index | 0 | Station to start from, counted in the order of travel: the train stands at its platform, doors open, boarding |
| `--offset` | metres | | Moves the train from that station's stopping point (negative is before it), out on the line with its doors closed |
| `--u` | metres | | Puts the train at that distance along its direction of travel (applied after `--offset`) |
| `--speed` | km/h | 0 | Speed of the train |
| `--simulate` | seconds | | Runs the session first, in steps of 1/30 s with the controls at rest, so that traffic and signals move on; it runs after the position and speed are set, so a moving train coasts on |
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
| `--tech` | 0 to 7 | 0 | Technical display page: PORTES, RAME, TRACTION, FREIN, AIR, ÉLEC, PNEUS, CONFORT |
| `--svc` | 0 to 2 | 0 | Service display page: SERVICE, ÉNERGIE, JOURNAL |
| `--pax` | count | | Passengers aboard, 0 to 560 |
| `--panel` | 0, 1, 2 | 1 | Instrument lighting: off, dim, bright |
| `--cab-light` | | | Ceiling lamp on |
| `--no-headlights` | | | Headlights off |

## Page dump

```sh
OUT=$(mktemp -d)
$APP --pages "$OUT" --at 300
```

`--pages <directory>` creates no renderer and no world. It runs a `Session` from the first station,
westbound unless `--dir east` is given, under Standard rules with the selector on CA, in steps of 1/60 s until
`--at` seconds of service have passed (75 by default) or the service ends. It then writes into the directory,
which must already exist:

| Files | Content |
| --- | --- |
| `technical-0-portes.png`, `technical-1-rame.png`, `technical-2-traction.png`, `technical-3-frein.png`, `technical-4-air.png`, `technical-5-élec.png`, `technical-6-pneus.png`, `technical-7-confort.png` | The eight pages of the technical display, 1296 × 792 pixels (the 648 × 396 page at twice the scale) |
| `service-0-service.png`, `service-1-énergie.png`, `service-2-journal.png` | The three pages of the service display, at the same size |
| `pane-overview.png`, `pane-supply.png`, `pane-traction.png`, `pane-braking.png`, `pane-air.png`, `pane-doors.png`, `pane-auxiliaries.png`, `pane-running.png`, `pane-passengers.png`, `pane-energy.png`, `pane-journal.png` | The eleven panes of the Train Systems window, drawn by `SystemsView.writePanes(for:to:width:)` 940 points wide at 2× in the dark appearance |

The page names are the page's number and its tab legend in lower case, which is why two of them carry
accents. Everything measured comes from the session at that moment. A few display fields that the game fills
every frame keep their defaults here (the controller position, the late and terminus flags, the left-hand
doors), and the message line reads CONDUITE AUTO. The tool prints the number of files written, the time
reached, the speed, the electric and disc braking forces and the door phase, and exits with 0 only if all 11
pages and 11 panes were written.

## UI snapshots

```sh
$APP --ui-snapshot out.png --ui-phase driving --ui-script "26;key:c;5;key:w;click:doorClose" --ui-screen
```

`--ui-snapshot <file.png>` starts the real app, sound included, waits until the game has loaded, puts the app
in the requested state, plays a script if one is given, waits, saves an image of one window and quits. It is
an ordinary launch, so it uses the defaults of whoever runs it: the rules and direction last chosen and the
Settings.

| Option | Value | Default | Effect |
| --- | --- | --- | --- |
| `--ui-phase` | see below | `title` | State to show |
| `--ui-section` | `overview`, `supply`, `traction`, `braking`, `air`, `doors`, `auxiliaries`, `running`, `passengers`, `energy`, `journal` | `overview` | Pane shown by the `systems` phase (a `SystemsSection` raw value) |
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

Keys are the letters `a` to `z`, `[`, `]`, `space`, `esc`, `delete`, `left`, `right`, `up` and `down`. They are
sent without modifiers, so ⇧T, ⇧Y and the ⌘ shortcuts cannot be scripted; click `technicalPrevious` or
`servicePrevious` to turn a display back. An unknown key name sends nothing.

Controls are named after the cases of `CabControlID`: `manipulator` (the traction and brake controller),
`reverser`, `horn`, `vigilance`, `depart`, `modeSelector`, `doorOpenLeft`, `doorClose`, `doorOpenRight`,
`headlights`, `cabLight`, `panelLight`, `emergency`, `technicalPrevious`, `technicalNext`, `servicePrevious`
and `serviceNext`. The pointer goes to where the control's pick centre appears in the view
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

Run the self-test after changing the simulation, the automatic driver, the technical model or the synthesiser:

```sh
$APP --selftest; echo "exit status $?"
```

After changing a display page or a Train Systems pane, look at all of them at once:

```sh
OUT=$(mktemp -d) && $APP --pages "$OUT" --at 300 && open "$OUT"
```

Look at a piece of line without the cab, with traffic and signals moved on:

```sh
OUT=$(mktemp -d) && $APP --capture "$OUT/line.png" --no-cab --station 6 --offset -95 --simulate 10 && open "$OUT/line.png"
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
| [`App/Headless.swift`](../Cabine/App/Headless.swift) | Dispatch, `--selftest`, `--capture`, `--pages`, PNG writing |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `Game.configureForCapture(_:)`: the capture options |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | The test hooks captures use: `debugMove(to:)`, `debugMove(by:)`, `debugSetSpeed(_:)`, `debugSetPassengers(_:)` |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | `SystemsView.writePanes(for:to:width:)`, used by `--pages` |
| [`Audio/Synth.swift`](../Cabine/Audio/Synth.swift) | `Synth.measure(seconds:)`, used by the sound check |
| [`App/UISnapshot.swift`](../Cabine/App/UISnapshot.swift) | `--ui-snapshot`, scripts, `AppModel.debugShowSummary()` |
| [`UI/RootView.swift`](../Cabine/UI/RootView.swift) | Starts `UISnapshot` from the main window's `.task` |
| [`App/IconMaker.swift`](../Cabine/App/IconMaker.swift) | `--make-icon` |
