# Cabine documentation

How Cabine is built, for anyone reading or changing the code. The [README](../README.md) says what the game is
and how to drive it; these pages go underneath.

| Page | What it covers |
| --- | --- |
| [Architecture](architecture.md) | Modules and how they depend on each other, launch, the frame loop, who owns which state, input, windows, concurrency, settings, localisation |
| [Rendering](rendering.md) | The Metal pipeline pass by pass, lighting, post-processing, MetalFX, procedurally baked textures, text and dial art, the mesh builder |
| [Lines](lines.md) | The invented Ligne 21 and the five real lines: what is real and what is estimated, sources and licences, the importer, the data files, how a line is chosen |
| [The world](world.md) | A line as data, the alignment, chunks built round the train, tunnels, stations, posters, lineside equipment, fittings, signage, passengers, rolling stock and the cab model |
| [Train systems](train-systems.md) | The technical model of the MP 89 CC rame: published figures and estimates, each subsystem, the desk instruments, the displays and the Train Systems window |
| [Operations](operations.md) | Running a service: train dynamics, signalling, traffic, supervision, doors, the CM/PA/CA driving modes, the timetable and scoring |
| [Sound](audio.md) | The real-time synthesiser, its voices, how the simulation drives them, station announcements |
| [Developer tools](developer-tools.md) | The command-line modes: self-test, offscreen capture, page dumps, line descriptions, posters, start panels, UI snapshots, icon generation |

## Screenshots

Every image here was made by the app itself, with the commands under
[Regenerating the screenshots](#regenerating-the-screenshots).

### In the cab

Running into Jardin d'Hiver, 60 m from the stopping point, with another train standing on the other track.

![Running into Jardin d'Hiver](images/cab-station.jpg)

In the tunnel, 200 m from Halle aux Blés.

![In the tunnel](images/tunnel.jpg)

The desk at 45 km/h in a 40 km/h section, so the service display shows SURVITESSE (overspeed). Along the top,
the annunciator lamps; below them the CP/CF brake gauge, the speedometer and the ammeter; the technical
display on the left is on its doors page.

![The desk](images/desk.jpg)

The line ahead with the cab hidden (`--no-cab`): rubber-tyre track, cable runs, signal A 24 at green with
its relay cabinet, and the next station.

![The track ahead of a station](images/station-approach.jpg)

The head of a platform, where the cab comes to rest: the stop marker, the mirror in which the driver watches
the doors, the barrier that closes the platform, and an alarm point on the wall.

![The head of a platform](images/platform-head.jpg)

### Posters

Twelve of the forty posters. Each station carries five to seven of them, drawn by lot when the line is
loaded.

![Twelve posters for invented shows, shops and services](images/adverts.jpg)

### Real lines

Ligne 4 running into Châtelet, towards Bagneux – Lucie Aubrac: the name plates, the indicators and the
roundel on the service display are the line's own.

![Ligne 4 at Châtelet](images/ligne-4-chatelet.jpg)

Ligne 11 coming into Arts et Métiers under its real 30 km/h limit, with a train for Châtelet at the other
platform.

![Ligne 11 at Arts et Métiers](images/ligne-11-arts-et-metiers.jpg)

Ligne 1, 190 m before Bastille, where the line turns hard right on one of the tightest curves of the network.

![Ligne 1 before Bastille](images/ligne-1-bastille.jpg)

### The windows

The main window: choosing a line, a direction, a starting station and a rule set, then a station stop with
the HUD (station and departure countdown, speed, limit, next signal) and a hint.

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
glance) and TRACTION page (per motor car, here in electric braking), and its MARCHE page: every force on the
train, here climbing at 15 ‰ on ligne 11.

RAME | TRACTION
:---:|:---:
![Technical display, RAME page](images/display-rame.png) | ![Technical display, TRACTION page](images/display-traction.png)

![Technical display, MARCHE page](images/display-marche.png)

The service display's SERVICE page; PROFIL, the line for 1 250 m ahead with its limits, gradients, curves,
signals and platforms, here on ligne 4 at Château Rouge; LIGNE, the whole line with its trains and
timetable; and BILAN, the figures of the service.

SERVICE | PROFIL
:---:|:---:
![Service display, SERVICE page](images/display-service.png) | ![Service display, PROFIL page](images/display-profil.png)

LIGNE | BILAN
:---:|:---:
![Service display, LIGNE page](images/display-ligne.png) | ![Service display, BILAN page](images/display-bilan.png)

## Regenerating the screenshots

Build the Release configuration first (see [Run it](../README.md#run-it)), then from the repository root:

```sh
APP=build/DerivedData/Build/Products/Release/Cabine.app/Contents/MacOS/Cabine
OUT=$(mktemp -d)
mkdir -p $OUT/pages $OUT/pages4 $OUT/pages11 $OUT/adverts    # the tools do not create their directories

# Offscreen renders (no window opens)
$APP --capture $OUT/cab-station.png --station 3 --offset -60 --size 1920x1080
$APP --capture $OUT/tunnel.png --station 4 --offset 320 --speed 62 --notch 2 --simulate 20 --size 1920x1080
$APP --capture $OUT/desk.png --station 2 --offset 250 --speed 45 --notch 1 --pitch -22 --fov 46 --panel 2 \
     --size 1920x1080
$APP --capture $OUT/station-approach.png --no-cab --station 6 --offset -95 --yaw 12 --pitch -4 --fov 62 \
     --simulate 10 --size 1920x1080
$APP --capture $OUT/ligne-4-chatelet.png --line 4 --station 12 --offset -55 --size 1920x1080
$APP --capture $OUT/ligne-11-arts-et-metiers.png --line 11 --station 3 --offset -95 --speed 25 --size 1920x1080
$APP --capture $OUT/ligne-1-bastille.png --line 1 --station 17 --offset -190 --speed 25 --no-cab --size 1920x1080
$APP --capture $OUT/platform-head.png --no-cab --station 2 --offset -4 --yaw 40 --size 1920x1080
$APP --pages $OUT/pages --at 300
$APP --pages $OUT/pages4 --line 4 --at 275
$APP --pages $OUT/pages11 --line 11 --dir reverse --at 444
$APP --adverts $OUT/adverts

# The real windows on Ligne 21 (each opens the app for a few seconds, then quits; the Mac must be unlocked)
$APP --ui-snapshot $OUT/window-start.png --ui-phase title --ui-delay 3 --ui-screen -line 21
$APP --ui-snapshot $OUT/window-driving.png --ui-phase driving --ui-delay 4 --ui-screen -line 21
$APP --ui-snapshot $OUT/systems-window.png --ui-phase systems --ui-section traction --ui-delay 3 --ui-screen \
     -line 21

# Into docs/images: 3D views as 1600-pixel JPEGs, flat UI as PNG
for name in cab-station tunnel desk station-approach ligne-4-chatelet ligne-11-arts-et-metiers ligne-1-bastille \
            platform-head window-start window-driving; do
  sips -s format jpeg -s formatOptions 80 --resampleWidth 1600 $OUT/$name.png --out docs/images/$name.jpg
done
sips -s format jpeg -s formatOptions 82 $OUT/adverts/sheet-1.png --out docs/images/adverts.jpg
sips --resampleWidth 1080 $OUT/systems-window.png --out docs/images/systems-window.png
cp $OUT/pages/pane-overview.png docs/images/systems-synopsis.png
cp $OUT/pages/technical-1-rame.png docs/images/display-rame.png
cp $OUT/pages/technical-3-traction.png docs/images/display-traction.png
cp $OUT/pages/service-0-service.png docs/images/display-service.png
cp $OUT/pages11/technical-2-marche.png docs/images/display-marche.png
cp $OUT/pages4/service-1-profil.png docs/images/display-profil.png
cp $OUT/pages11/service-2-ligne.png docs/images/display-ligne.png
cp $OUT/pages11/service-4-bilan.png docs/images/display-bilan.png
```

The offscreen pictures are the same every time: the tools draw the stations' posters from seed 1 unless
`--seed` says otherwise.

`--ui-screen` has `screencapture` take the picture, so the app you run it from needs the Screen Recording
permission (System Settings ▸ Privacy & Security). Without the flag, or if that capture fails, the app draws
the window's view hierarchy itself, which leaves out the Metal view and the glass: fine for checking layout,
not for screenshots. See [Developer tools](developer-tools.md) for every option.

Started straight from some shells the app opens no window, and those three commands wait for ever: it happens
to an agent working in the background. [`Tools/window_shot.sh`](../Tools/window_shot.sh) is for that case. It
opens the app through LaunchServices and photographs the window from outside, and is how the three pictures
here were last taken:

```sh
Tools/window_shot.sh $OUT/window-start.png 4 largest --ui-phase title --ui-delay 9 -line 21
Tools/window_shot.sh $OUT/window-driving.png 4 largest --ui-phase driving --ui-delay 9 -line 21
Tools/window_shot.sh $OUT/systems-window.png 3 smallest --ui-phase systems --ui-section traction --ui-delay 8 \
     -line 21
```
