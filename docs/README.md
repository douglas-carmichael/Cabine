# Cabine documentation

How Cabine is built, for anyone reading or changing the code. The [README](../README.md) says what the game is
and how to drive it; these pages go underneath.

| Page | What it covers |
| --- | --- |
| [Architecture](architecture.md) | Modules and how they depend on each other, launch, the frame loop, who owns which state, input, windows, concurrency, settings, localisation |
| [Rendering](rendering.md) | The Metal pipeline pass by pass, lighting, post-processing, MetalFX, procedurally baked textures, text and dial art, the mesh builder |
| [Lines](lines.md) | The invented Ligne 21 and the five real lines: what is real and what is estimated, sources and licences, the importer, the data files, how a line is chosen |
| [The world](world.md) | A line as data, the alignment, chunks built round the train, tunnels, stations, posters, lineside equipment, fittings, signage, the people on the platforms, rolling stock and the cab model |
| [Train systems](train-systems.md) | The technical model of the MP 89 CC rame: published figures and estimates, the set that works a service, each subsystem, the desk instruments, the displays and the Train Systems window |
| [The link to the control centre](pcc-link.md) | The radio link to the PCC, which carries the train's movement authority: the network the train signs in to, what is exchanged, the faults, the radio between driver and centre, the pages that show them, and what is modelled on published fact and what is the game's own |
| [Operations](operations.md) | Running a service: train dynamics, CBTC in moving block and the lineside signals it falls back on, traffic, supervision, doors, passengers and platforms, the CM/PA/CA driving modes, the automatic driver, putting a train into service, the timetable and scoring |
| [Sound](audio.md) | The real-time synthesiser, its voices, how the simulation drives them, station announcements |
| [Developer tools](developer-tools.md) | The command-line modes: self-test, offscreen capture, page dumps, line descriptions, posters, start panels, UI snapshots, icon generation |

## Screenshots

Every image here was made by the app itself, with the commands under
[Regenerating the screenshots](#regenerating-the-screenshots).

### In the cab

Running into Jardin d'Hiver, 60 m from the stopping point, with another train standing on the other track
and people waiting on the platform.

![Running into Jardin d'Hiver](images/cab-station.jpg)

In the tunnel at 63 km/h, 670 m from Pont aux Cygnes, under CBTC: the movement authority reaches 560 m
ahead, to behind rame 03, as the service display says.

![In the tunnel](images/tunnel.jpg)

The desk at 45 km/h in a 40 km/h section, so the service display shows SURVITESSE (overspeed). Along the top,
the annunciator lamps; below them the instrument display, with the two brake pressures CP and CF, the speed
against the limit marked on its scale, the traction current and the line voltage, and CBTC with the distance
to the end of the movement authority; the technical display on the left is on its doors page. Nearest the
driver, the service switch, the button that closes the line breakers and the load-shedding switch, on 0, and
the three buttons of the radio.

![The desk](images/desk.jpg)

Ligne 6 running into Boissière under CA. The entry signal on the right is cancelled, dark with its cross
lit, and the cab shows the movement authority instead: CBTC and the distance to its end on the instrument
display, and on the service display what ends it, rame 03, 450 m ahead.

![A cancelled signal on ligne 6, with the cab signalling on the displays](images/signal-cancelled.jpg)

The line ahead with the cab hidden (`--no-cab`): rubber-tyre track, cable runs, signal A 24 cancelled, with
its cross lit over its relay cabinet, and the next station.

![The track ahead of a station](images/station-approach.jpg)

The head of a platform, where the cab comes to rest: the stop marker, the mirror in which the driver watches
the doors, the barrier that closes the platform, and an alarm point on the wall; in the tunnel beyond, the
starting signal, cancelled, with its cross lit.

![The head of a platform](images/platform-head.jpg)

### Putting the train into service

A train that the driver is to put into service, as it is found: stabled at Porte du Levant, its desk dark.
A train that is not in service is not under CBTC, so the signal ahead of it is lit.

![The cab of a stabled train](images/cab-stabled.jpg)

Ten seconds after the service switch is turned: the displays have started, the technical display keeps the
check-list, which is at its third step, the closing of the line breakers; the HT lamp is still out, and
the instrument display says DISJ. OUVERTS beside the line voltage and STATIONNEMENT beside the brake
cylinders, which are empty: the train stands on its parking brake.

![The desk with the check-list on the technical display](images/cab-checklist.jpg)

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

The main window: choosing a line, a direction, a starting station and a rule set, and whether to put the
train into service yourself; then a station stop with the HUD (station and departure countdown, speed,
limit, next signal) and a hint. The service is a few seconds old there and the train is still signing in to
the network, so it is on the lineside signals: the starting signal ahead is lit, and the HUD gives the next
signal where it gives the reach of the movement authority once the train has one.

Start | Driving
:---:|:---:
![Start panel](images/window-start.jpg) | ![Main window during a station stop](images/window-driving.jpg)

The Train Systems window (`⌘T`), at rest on its Traction pane, and its Synopsis pane while the train brakes
into a station: each car with its number, load, passengers, effort, brake cylinders and saloon temperature,
then one card per system. Its Network pane has the link to the control centre: the radios, what the network
has granted the train, every step of its signing in with the time it was done and what it settled, the
wayside equipment and the count of messages.

![Train Systems window, Traction](images/systems-window.png)

![Train Systems window, Synopsis](images/systems-synopsis.png)

![Train Systems window, Network](images/systems-network.png)

### The displays

The two screens on the desk, drawn as they are in the cab. The technical display's RAME page (the train at a
glance) and TRACTION page (per motor car, here in electric braking), and its MARCHE page: every force on the
train, here climbing a 15.5 ‰ gradient on ligne 11 at 44.5 km/h.

RAME | TRACTION
:---:|:---:
![Technical display, RAME page](images/display-rame.png) | ![Technical display, TRACTION page](images/display-traction.png)

![Technical display, MARCHE page](images/display-marche.png)

The service display's SERVICE page, with the movement authority where a train on the signals has its
signal; PROFIL, the line for 1 250 m ahead with its limits, gradients, curves, signals (cancelled, so
crosses) and platforms, and the end of the movement authority (FIN), here on ligne 4 at Château Rouge with a
train standing at Barbès – Rochechouart; LIGNE, the whole line with its trains and timetable; and BILAN,
the figures of the service.

SERVICE | PROFIL
:---:|:---:
![Service display, SERVICE page](images/display-service.png) | ![Service display, PROFIL page](images/display-profil.png)

LIGNE | BILAN
:---:|:---:
![Service display, LIGNE page](images/display-ligne.png) | ![Service display, BILAN page](images/display-bilan.png)

Its three pages on the link to the control centre ([pcc-link.md](pcc-link.md)): RÉSEAU, the link at a
glance; DIAG, how the train stands with the network and what has become of every message; and MSG, what the
driver and the centre have said, here a radio check by voice, a link test, and a passenger taken ill
reported and the answer acknowledged.

RÉSEAU | DIAG
:---:|:---:
![Service display, RÉSEAU page](images/display-reseau.png) | ![Service display, DIAG page](images/display-diag.png)

![Service display, MSG page](images/display-msg.png)

While the train signs in to the network, and for four seconds after, RÉSEAU is the list of the thirteen
steps that take it there, each with what it settled and how long after the radios began to listen it was
done; the first movement authority, which puts the train under CBTC, is the fourteenth line. Here four
seconds into a service, at the ninth step.

![Service display, RÉSEAU page while the train signs in](images/display-mise-en-reseau.png)

In PCC mode the lower half of RÉSEAU is the connection to the real control centre, cabinePCC: which one it
is and where, how far the train has got with it, the line it is running and what it has on it, how long an
answer takes; and beside it, what is wrong at that moment. Here two minutes into a service under a control
centre that all is well with, and under one that stopped answering eight seconds before.

Connected | Gone
:---:|:---:
![Service display, RÉSEAU page in PCC mode](images/display-reseau-pcc.png) | ![Service display, RÉSEAU page in PCC mode, the control centre gone](images/display-reseau-pcc-alarmes.png)

## Regenerating the screenshots

Build the Release configuration first (see [Run it](../README.md#run-it)), then from the repository root:

```sh
APP=build/DerivedData/Build/Products/Release/Cabine.app/Contents/MacOS/Cabine
OUT=$(mktemp -d)
mkdir -p $OUT/pages $OUT/pages4 $OUT/pages11 $OUT/start $OUT/pcc $OUT/pcc-silent $OUT/adverts    # the tools do not create their directories

# Offscreen renders (no window opens)
$APP --capture $OUT/cab-station.png --station 3 --offset -60 --size 1920x1080
$APP --capture $OUT/tunnel.png --station 3 --offset 300 --speed 62 --notch 2 --size 1920x1080
$APP --capture $OUT/desk.png --station 2 --offset 250 --speed 45 --notch 1 --pitch -22 --fov 46 --panel 2 \
     --size 1920x1080
$APP --capture $OUT/station-approach.png --no-cab --station 6 --offset -95 --yaw 12 --pitch -4 --fov 62 \
     --simulate 10 --size 1920x1080
$APP --capture $OUT/ligne-4-chatelet.png --line 4 --station 12 --offset -55 --size 1920x1080
$APP --capture $OUT/ligne-11-arts-et-metiers.png --line 11 --station 3 --offset -95 --speed 25 --size 1920x1080
$APP --capture $OUT/ligne-1-bastille.png --line 1 --station 17 --offset -190 --speed 25 --no-cab --size 1920x1080
$APP --capture $OUT/platform-head.png --no-cab --station 2 --offset -4 --yaw 40 --size 1920x1080
$APP --capture $OUT/signal-cancelled.png --line 6 --station 2 --offset -260 --speed 45 --mode 2 --simulate 9 \
     --frames 240 --fov 40 --size 1920x1080
$APP --capture $OUT/cab-stabled.png --prepare --size 1920x1080
$APP --capture $OUT/cab-checklist.png --prepare --wake --frames 620 --pitch -22 --size 1920x1080
$APP --pages $OUT/pages --at 300
$APP --pages $OUT/pages4 --line 4 --at 275
$APP --pages $OUT/pages11 --line 11 --dir reverse --at 444
$APP --pages $OUT/start --at 4
$APP --pages $OUT/pcc --at 120 --centre nominal
$APP --pages $OUT/pcc-silent --at 120 --centre silent
$APP --adverts $OUT/adverts

# The real windows on Ligne 21 (each opens the app for a few seconds, then quits; the Mac must be unlocked)
$APP --ui-snapshot $OUT/window-start.png --ui-phase title --ui-delay 3 --ui-screen -line 21 -masterVolume 0
$APP --ui-snapshot $OUT/window-driving.png --ui-phase driving --ui-delay 4 --ui-screen -line 21 -masterVolume 0
$APP --ui-snapshot $OUT/systems-window.png --ui-phase systems --ui-section traction --ui-delay 3 --ui-screen \
     -line 21 -masterVolume 0

# Into docs/images: 3D views as 1600-pixel JPEGs, flat UI as PNG
for name in cab-station tunnel desk station-approach ligne-4-chatelet ligne-11-arts-et-metiers ligne-1-bastille \
            platform-head signal-cancelled cab-stabled cab-checklist window-start window-driving; do
  sips -s format jpeg -s formatOptions 80 --resampleWidth 1600 $OUT/$name.png --out docs/images/$name.jpg
done
sips -s format jpeg -s formatOptions 82 $OUT/adverts/sheet-1.png --out docs/images/adverts.jpg
sips --resampleWidth 1080 $OUT/systems-window.png --out docs/images/systems-window.png
cp $OUT/pages/pane-overview.png docs/images/systems-synopsis.png
cp $OUT/pages/pane-network.png docs/images/systems-network.png
cp $OUT/pages/technical-1-rame.png docs/images/display-rame.png
cp $OUT/pages/technical-3-traction.png docs/images/display-traction.png
cp $OUT/pages/service-0-service.png docs/images/display-service.png
cp $OUT/pages/service-6-réseau.png docs/images/display-reseau.png
cp $OUT/pages/service-7-diag.png docs/images/display-diag.png
cp $OUT/pages/service-8-msg.png docs/images/display-msg.png
cp $OUT/start/service-6-réseau.png docs/images/display-mise-en-reseau.png
cp $OUT/pcc/service-6-réseau.png docs/images/display-reseau-pcc.png
cp $OUT/pcc-silent/service-6-réseau.png docs/images/display-reseau-pcc-alarmes.png
cp $OUT/pages11/technical-2-marche.png docs/images/display-marche.png
cp $OUT/pages4/service-1-profil.png docs/images/display-profil.png
cp $OUT/pages11/service-2-ligne.png docs/images/display-ligne.png
cp $OUT/pages11/service-4-bilan.png docs/images/display-bilan.png
```

The offscreen pictures are the same every time: the tools draw the stations' posters and the people on the
platforms from seed 1 unless `--seed` says otherwise, and the service from seed 21, so the set is always
rame 21. A capture gives the train eight seconds at its platform before it places it, so that it has signed
in to the network: every picture but those of a train being put into service shows a train under CBTC, the
signals ahead of it cancelled ([developer-tools.md](developer-tools.md#offscreen-capture)).

The three pictures of the real windows are not: they are of an ordinary launch. `-line 21` and
`-masterVolume 0` after the options give that launch Ligne 21 and keep it silent, and change nothing that
is saved; the rules and the direction are the ones last chosen in the app, and the service is seeded from
the clock, so the set is whichever the clock gives. Here that is Relaxed rules towards Porte du Levant, and
rame 28 in the Train Systems window, where the offscreen pictures have rame 21.

`--ui-screen` has `screencapture` take the picture, so the app you run it from needs the Screen Recording
permission (System Settings ▸ Privacy & Security). Without the flag, or if that capture fails, the app draws
the window's view hierarchy itself, which leaves out the Metal view and the glass: fine for checking layout,
not for screenshots. See [Developer tools](developer-tools.md) for every option.

Started straight from some shells the app opens no window, and those three commands wait for ever: it happens
to an agent working in the background. [`Tools/window_shot.sh`](../Tools/window_shot.sh) is for that case. It
opens the app through LaunchServices and photographs the window from outside, and is how the three pictures
here were last taken:

```sh
Tools/window_shot.sh $OUT/window-start.png 4 largest --ui-phase title --ui-delay 9 -line 21 -masterVolume 0 -controlCentre NO
Tools/window_shot.sh $OUT/window-driving.png 4 largest --ui-phase driving --ui-delay 9 -line 21 -masterVolume 0 -controlCentre NO
Tools/window_shot.sh $OUT/systems-window.png 3 smallest --ui-phase systems --ui-section traction --ui-delay 8 \
     -line 21 -masterVolume 0 -controlCentre NO
```

`-controlCentre NO` keeps PCC mode off for that launch alone, as the other two hold theirs: without it, a
Mac whose Cabine is in PCC mode would put the picture's train on its control centre's line as its own cab.
The PNGs are made JPEGs 1600 pixels wide (`sips -s format jpeg -s formatOptions 85 --resampleWidth 1600`).
