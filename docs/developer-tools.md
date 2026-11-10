# Developer tools

The app binary is also a command-line tool: a self-test that drives whole services, an offscreen renderer, a
dump of every display page and Train Systems pane, a description of every line, a sheet of every poster, the
start panel drawn for each line, scripted snapshots of the real windows, and the app-icon generator. This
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
`--capture`, `--selftest`, `--pages`, `--panels`, `--lines`, `--adverts` or `--make-icon` is present it
calls `Headless.run` and exits with the status that returns: no window on the screen, no menu bar and no
sound engine. A flag that is not in that list starts the app itself. `Headless.run` then picks one:

1. `--make-icon <directory>` draws the app icon.
2. `--pages <directory>` dumps the display pages and Train Systems panes.
3. `--lines` describes the lines.
4. `--adverts <directory>` draws the posters. None of these four needs the GPU.
5. Otherwise it creates a Metal device, the `Renderer` and the `Game`, then runs `--capture` if it is
   present, `--panels` if that is, and the self-test if neither.

`--line <id>` says which line a tool works on: `21`, `1`, `4`, `6`, `11` or `14` ([lines.md](lines.md)).
Without it the line is Ligne 21, whatever the app's own start panel was last left on; an id that is not in
the catalogue gives Ligne 21 too, except for `--lines`, which says so.

`--seed <number>` says what the posters in the stations are drawn from ([world.md](world.md#posters)). The
tools use 1 unless told otherwise, so that the same command always gives the same picture; the app itself
draws afresh each time a line is loaded.

An option may appear anywhere, and its value is the argument after it. `--make-icon`, `--pages`, `--panels`,
`--adverts` or `--capture` with nothing after it, or followed by another option, says what it needs on
standard error and exits with status 64 before anything is built.

`--ui-snapshot` is not one of these: the app starts as usual, and `RootView` hands over to `UISnapshot` once
the game has loaded.

| Exit status | Meaning |
| --- | --- |
| 0 | Success |
| 1 | The self-test failed, the page dump, the posters or the panels were incomplete, or the icon could not be written |
| 2 | No Metal device |
| 3 | The renderer could not be set up (the error is printed on standard error) |
| 4 | `--capture`: the offscreen render target could not be created |
| 5 | `--capture`: the PNG could not be written |
| 64 | `--capture` without a file name; `--pages`, `--panels`, `--adverts` or `--make-icon` without a directory; `--lines --line` with a line that does not exist |

`--ui-snapshot` always quits normally; look at the image it wrote.

## Self-test

```sh
$APP --selftest              # a report, then SELFTEST PASSED or SELFTEST FAILED (n)
$APP --selftest --verbose    # also every message the services raise, and every stop
$APP --selftest --line 4     # the whole of it on ligne 4 instead of Ligne 21
```

`Headless.selfTest` runs nine groups of checks in order and counts failed checks. The last line is
`SELFTEST PASSED` with exit status 0, or `SELFTEST FAILED (n)` with exit status 1. Groups 1 to 4 and 6 run on
one line: Ligne 21, or the one `--line` names. Services start from the first station under Standard rules with
`Session`'s default seed and are stepped at 1/60 s (the game steps at 1/120 s), for at most an hour of
simulated time each. The self-test needs a Metal device for the controller and world checks, which drive
the game itself; the start-panel check builds the panel without showing it; the others use only the line.
It takes about 8 s.

### 1. Automatic services

Four whole services: forward under PA, forward under CA, in reverse under PA, in reverse under CA. Under PA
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
the counters and the temperatures are printed for the forward PA service, and for all four with `--verbose`.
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
change for a command that lies between two notches, and never more than 0.17 from the command.

A broken rule prints `HAND-OVER FAILED: <rule>`; otherwise the group prints `hand-over rules ok`. The rules
themselves are in [operations](operations.md).

### 3. Berthing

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

### 4. Manual drive

A scripted careful driver takes a forward service by hand: whole notches only, a decision every 0.35 s,
braking for the stop marker, for a red signal on the way to it (10 m short) and for lower limits ahead. The
group fails if the service does not finish or misses a station, if a stop is more than 2 m from its marker,
if any arrival is more than 25 s late, or if there is a penalty. It checks that the controller, the brakes
and the timetable are fair for manual play. A stop more than 2 m out is printed; `--verbose` prints them all.

### 5. Real lines

Without `--line`, one service each way under PA on each of the five real lines: ten services, run side by
side because each is a simulation of its own (`DispatchQueue.concurrentPerform`), and printed in order. Each
prints one line, `Ligne 4 forward PA: …`, and is held to the same rules as group 1, the technical model's
ranges included; a stop, a penalty or a figure is printed only if it is wrong.

### 6. The controller

`controllerCheck` drives the game itself, with no window, as a player would. Under CA: the lever is held at
F3 or F4 while the train stands at the platform, with the driver's own position still 0; it is at T4 as the
train pulls away; pulling it back one notch gives the driver the train at T3; returning it to 0 and pressing
DÉPART gives the train back, and the lever then comes into the braking notches on the way into the next
station. Under PA: the lever stays at 0 until DÉPART, is at T4 as the train pulls away, and comes back to the
driver's 0 when PA lets go at the platform. A broken rule prints `CONTROLLER FAILED: <rule>`.

### 7. The world

`worldCheck` runs the length of every line a window at a time, as the game does while driving
(`World.prepare(from:to:)` every 40 m), so that every chunk of every line is built once: 132 km in all. On
each line it then runs the first 1.6 km out and back twice, and after the last line it loads the first
again. It prints `WORLD FAILED: <what>` if:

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

### 8. The start panel

The start panel is put up once, as in the app, and each line is chosen in turn while it shows, the first of
them again at the end so that every line is come to from another. After each choice the direction picker
must offer that line's two termini. It is the one control whose choices stay the same from line to line
while their names change, and a segmented control keeps the titles it was made with unless it is made anew.
A panel that offers another line's termini prints `PANEL FAILED: …`.

### 9. Sound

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

A capture does not read the app's settings. It always runs Standard rules with seed 21 and the default
post-processing (motion blur, ambient occlusion, bloom and MetalFX upscaling), so a command gives the same
scene whoever runs it.

| Option | Value | Default | Effect |
| --- | --- | --- | --- |
| `--size` | `<width>x<height>` | `1600x900` | Image size in pixels |
| `--frames` | count | 24 | Frames rendered before the image is kept (at least 1); the simulation, the cab's springs and eye adaptation run through them |
| `--line` | line id | `21` | The line ([lines.md](lines.md)) |
| `--dir` | `reverse` | forward | Direction of the service: forward is from the line's first station to its last; any other value means forward |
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
| `--tech` | 0 to 8 | 0 | Technical display page: PORTES, RAME, MARCHE, TRACTION, FREIN, AIR, ÉLEC, PNEUS, CONFORT |
| `--svc` | 0 to 5 | 0 | Service display page: SERVICE, PROFIL, LIGNE, ÉNERGIE, BILAN, JOURNAL |
| `--seed` | number | 1 | What the posters in the stations are drawn from |
| `--pax` | count | | Passengers aboard, 0 to 560 |
| `--panel` | 0, 1, 2 | 1 | Instrument lighting: off, dim, bright |
| `--cab-light` | | | Ceiling lamp on |
| `--no-headlights` | | | Headlights off |

## Page dump

```sh
OUT=$(mktemp -d)
$APP --pages "$OUT" --at 300
```

`--pages <directory>` creates no renderer and no world. It runs a `Session` from the first station of Ligne 21
or of the `--line` given, forward unless `--dir reverse` is given, under Standard rules with the selector on
CA, in steps of 1/60 s until `--at` seconds of service have passed (75 by default) or the service ends. It
then writes into the directory, which must already exist:

| Files | Content |
| --- | --- |
| `technical-0-portes.png`, `technical-1-rame.png`, `technical-2-marche.png`, `technical-3-traction.png`, `technical-4-frein.png`, `technical-5-air.png`, `technical-6-élec.png`, `technical-7-pneus.png`, `technical-8-confort.png` | The nine pages of the technical display, 1296 × 792 pixels (the 648 × 396 page at twice the scale) |
| `service-0-service.png`, `service-1-profil.png`, `service-2-ligne.png`, `service-3-énergie.png`, `service-4-bilan.png`, `service-5-journal.png` | The six pages of the service display, at the same size |
| `pane-overview.png`, `pane-supply.png`, `pane-traction.png`, `pane-braking.png`, `pane-air.png`, `pane-doors.png`, `pane-auxiliaries.png`, `pane-running.png`, `pane-passengers.png`, `pane-energy.png`, `pane-journal.png` | The eleven panes of the Train Systems window, drawn by `SystemsView.writePanes(for:to:width:)` 940 points wide at 2× in the dark appearance |

The page names are the page's number and its tab legend in lower case, which is why two of them carry
accents. Everything measured comes from the session at that moment. A few display fields that the game fills
every frame keep their defaults here (the controller position, the late and terminus flags, the left-hand
doors), and the message line reads CONDUITE AUTO. The tool prints the number of files written, the time
reached, the speed, the gradient under the train, the motors' effort, the electric and disc braking forces
and the door phase, which is enough to find the moment a page is wanted at, and exits with 0 only if all 15
pages and 11 panes were written.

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
```

`--lines` prints what the game makes of each line in the catalogue, without a GPU: its termini, the number
of stations, the distance between the end stops and the length of track; whether it is real, when the MP 89 CC
worked it and how much of it is really in the open air; its tightest curve, steepest gradient and range of
rail levels; how many speed limits it has, over what length, and the lowest; and its substations. Then a row
for each station: its number, the chainage of its centre, the distance from the one before, the rail level
there and its name. `--verbose` adds every speed limit with where it begins and ends. It is the quickest way
to see what a change to the importer or to `RealLine.swift` has done ([lines.md](lines.md)).

## Start panels

```sh
OUT=$(mktemp -d) && $APP --panels "$OUT" && open "$OUT"
```

`--panels <directory>` draws the start panel as it stands for each line to `start-<id>.png`, 640 × 600 points
at the screen's scale, in a window that is never put on the screen. It works where `--ui-snapshot` cannot:
with the Mac locked, or with no display. The scene behind the panel and its glass are not drawn, so the
panel stands on plain grey with dark lettering; it is for checking the layout and the wording. It puts one
panel up and chooses each line in turn, as a player would, so that what is left over from the line before
shows; it makes the same check as the self-test's eighth group, and exits with 1 if a line is offered another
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
the Settings. `-line 4` after the options sets the line for that launch alone. The Mac must be unlocked: with
the screen locked the window never opens, and the tool waits for ever. The same happens from some shells even
with the Mac unlocked; [`Tools/window_shot.sh`](#from-a-background-shell) is for those.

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
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `Game.configureForCapture(_:)`: the capture options |
| [`Sim/Session.swift`](../Cabine/Sim/Session.swift) | The test hooks captures use: `debugMove(to:)`, `debugMove(by:)`, `debugSetSpeed(_:)`, `debugSetPassengers(_:)` |
| [`UI/SystemsView.swift`](../Cabine/UI/SystemsView.swift) | `SystemsView.writePanes(for:to:width:)`, used by `--pages` |
| [`Audio/Synth.swift`](../Cabine/Audio/Synth.swift) | `Synth.measure(seconds:)`, used by the sound check |
| [`App/UISnapshot.swift`](../Cabine/App/UISnapshot.swift) | `--ui-snapshot`, scripts, `AppModel.debugShowSummary()` |
| [`UI/RootView.swift`](../Cabine/UI/RootView.swift) | Starts `UISnapshot` from the main window's `.task` |
| [`App/IconMaker.swift`](../Cabine/App/IconMaker.swift) | `--make-icon` |
| [`Tools/window_shot.sh`](../Tools/window_shot.sh) | Photographs a real window from outside the app, for shells it cannot open a window from |
