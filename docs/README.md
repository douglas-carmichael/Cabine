# Cabine documentation

How Cabine is built, for anyone reading or changing the code. The [README](../README.md) says what the game is
and how to drive it; these pages go underneath.

| Page | What it covers |
| --- | --- |
| [Architecture](architecture.md) | Modules and how they depend on each other, launch, the frame loop, who owns which state, input, windows, concurrency, settings, localisation |
| [Rendering](rendering.md) | The Metal pipeline pass by pass, lighting, post-processing, MetalFX, procedurally baked textures, text and dial art, the mesh builder |
| [The world](world.md) | Ligne 21 as data, the alignment, chunking, tunnels, stations, lineside equipment, signage, passengers, rolling stock and the cab model |
| [Train systems](train-systems.md) | The technical model of the MP 89 CC rame: published figures and estimates, each subsystem, the desk instruments, the displays and the Train Systems window |
| [Operations](operations.md) | Running a service: train dynamics, signalling, traffic, supervision, doors, the CM/PA/CA driving modes, the timetable and scoring |
| [Sound](audio.md) | The real-time synthesiser, its voices, how the simulation drives them, station announcements |
| [Developer tools](developer-tools.md) | The command-line modes: self-test, offscreen capture, page dumps, UI snapshots, icon generation |

## Screenshots

Every image here was made by the app itself, with the commands under
[Regenerating the screenshots](#regenerating-the-screenshots).

### In the cab

Running into Jardin d'Hiver, 60 m from the stopping point, with another train standing on the other track.

![Running into Jardin d'Hiver](images/cab-station.jpg)

In the tunnel, 210 m from Halle aux Blés.

![In the tunnel](images/tunnel.jpg)

The desk at 45 km/h in a 40 km/h section, so the service display shows SURVITESSE (overspeed). Along the top,
the annunciator lamps; below them the CP/CF brake gauge, the speedometer and the ammeter; the technical
display on the left is on its doors page.

![The desk](images/desk.jpg)

The line ahead with the cab hidden (`--no-cab`): rubber-tyre track, cable runs, signal A 24 at green and the
next station.

![The track ahead of a station](images/station-approach.jpg)

### The windows

The main window: choosing a direction, a starting station and a rule set, then a station stop with the HUD
(station and departure countdown, speed, limit, next signal) and a hint.

Start | Driving
:---:|:---:
![Start panel](images/window-start.jpg) | ![Main window during a station stop](images/window-driving.jpg)

The Train Systems window (`⌘T`), at rest on its Traction pane, and its Synopsis pane while the train brakes
into a station: per-car load, passengers, effort, brake cylinders and saloon temperature, then one card per
system.

![Train Systems window, Traction](images/systems-window.png)

![Train Systems window, Synopsis](images/systems-synopsis.png)

### The displays

The two screens on the desk, drawn as they are in the cab. The technical display's RAME page (the train at a
glance) and TRACTION page (per motor car, here in electric braking), and the service display's SERVICE page.

RAME | TRACTION
:---:|:---:
![Technical display, RAME page](images/display-rame.png) | ![Technical display, TRACTION page](images/display-traction.png)

![Service display, SERVICE page](images/display-service.png)

## Regenerating the screenshots

Build the Release configuration first (see [Run it](../README.md#run-it)), then from the repository root:

```sh
APP=build/DerivedData/Build/Products/Release/Cabine.app/Contents/MacOS/Cabine
OUT=$(mktemp -d)
mkdir -p $OUT/pages    # --pages does not create its directory

# Offscreen renders (no window opens)
$APP --capture $OUT/cab-station.png --station 3 --offset -60 --size 1920x1080
$APP --capture $OUT/tunnel.png --station 4 --offset 320 --speed 62 --notch 2 --simulate 20 --size 1920x1080
$APP --capture $OUT/desk.png --station 2 --offset 250 --speed 45 --notch 1 --pitch -22 --fov 46 --panel 2 \
     --size 1920x1080
$APP --capture $OUT/station-approach.png --no-cab --station 6 --offset -95 --yaw 12 --pitch -4 --fov 62 \
     --simulate 10 --size 1920x1080
$APP --pages $OUT/pages --at 300

# The real windows (each opens the app for a few seconds, then quits)
$APP --ui-snapshot $OUT/window-start.png --ui-phase title --ui-delay 3 --ui-screen
$APP --ui-snapshot $OUT/window-driving.png --ui-phase driving --ui-delay 4 --ui-screen
$APP --ui-snapshot $OUT/systems-window.png --ui-phase systems --ui-section traction --ui-delay 3 --ui-screen

# Into docs/images: 3D views as 1600-pixel JPEGs, flat UI as PNG
for name in cab-station tunnel desk station-approach window-start window-driving; do
  sips -s format jpeg -s formatOptions 80 --resampleWidth 1600 $OUT/$name.png --out docs/images/$name.jpg
done
sips --resampleWidth 1080 $OUT/systems-window.png --out docs/images/systems-window.png
cp $OUT/pages/pane-overview.png docs/images/systems-synopsis.png
cp $OUT/pages/technical-1-rame.png docs/images/display-rame.png
cp $OUT/pages/technical-2-traction.png docs/images/display-traction.png
cp $OUT/pages/service-0-service.png docs/images/display-service.png
```

`--ui-screen` has `screencapture` take the picture, so the app you run it from needs the Screen Recording
permission (System Settings ▸ Privacy & Security). Without the flag, or if that capture fails, the app draws
the window's view hierarchy itself, which leaves out the Metal view and the glass: fine for checking layout,
not for screenshots. See [Developer tools](developer-tools.md) for every option.
