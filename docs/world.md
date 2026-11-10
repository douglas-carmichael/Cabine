# The world

Everything Cabine builds for the driver to look at: a line as data, the alignment, the chunked tunnels and
stations, the lineside signals, boards and markers, the lettering and posters, the waiting passengers, the
exterior of the other trains and the 3D model of the cab. No model or image is loaded from disk: every mesh
is built with `MeshBuilder` and every texture is drawn with Core Graphics. The posters and the livery are
invented, and so is Ligne 21, which this page uses as its example; the real lines, whose stations and curves
come from data files, are in [lines.md](lines.md). How the meshes are shaded is in
[rendering.md](rendering.md); how the simulation uses the line (signal aspects, timetable, stopping,
scoring) is in [operations.md](operations.md).

## What is built, and when

`Game.init` ([`Sim/Game.swift`](../Cabine/Sim/Game.swift)) builds the line it is asked for
(`LineCatalog.line(_:)`), then `Cab` (which runs `CabBuilder`), `RollingStock`, `World` and the `Session`.
All of them add their materials to the game's one `MaterialLibrary`, so one material table serves every
draw; the world's come last, so that they can be dropped when another line is loaded
([lines.md](lines.md#choosing-a-line)). `Line` and `Alignment` are immutable `Sendable` classes with no GPU
dependency, and the simulation (`Session`, `Signalling`, `Traffic`) works from them without touching
`World`; `World`, `Signage`, `RollingStock` and `CabBuilder` are `@MainActor` and need the `Renderer`.

`World.init` makes the shared palette and the passengers' palette, draws the way-out sign, works out where
every signal and speed board of the line stands, and cuts the line into chunks. It builds
none of them. Each frame `Game.buildScene` asks `World.prepare(from:to:)` for the stretch it is about to
draw, from 130 m behind the train to 720 m ahead, and 60 m more at each end so that the lights of what lies
just beyond reach the last chunks in view. The world builds the chunks that are missing (tunnel or station
geometry, then the lineside equipment that falls in each) and lets go of those more than 150 m outside, so
about forty chunks and 32 MB of geometry exist at a time whatever the length of the line. A chunk takes a
millisecond or two to build; the slowest is a station's first chunk, which also draws its name plate and
indicators. The station's posters are not drawn with it but one a frame afterwards ([below](#posters)), so
that no frame carries both. Debug builds are still compiled with optimisation, because
unoptimised Swift makes this slow (see the [README](../README.md#developer-tools)).

## Chainage, directions and frames

- **Chainage** `s` is metres along the centre line, from the buffer stops beyond the line's first station
  (`s = 0`) to those beyond its last (`s = line.length`, 7 617.5 m on Ligne 21).
- `Direction.forward` is the direction of increasing chainage, from the first station to the last (Porte du
  Levant → Porte du Couchant), `.reverse` the way back. The raw value (0, 1) indexes per-direction arrays
  such as `World.signalHeads`.
- The simulation works in **travel distance** `u`, metres into the journey. `line.chainage(u, direction)`
  converts either way (`u` forward, `length − u` in reverse; the mapping is its own inverse).
- `TrackFrame` is a double-precision position with unit `tangent`, `right` and `up` vectors; `point(x:y:)`
  offsets from it, `reversed` turns it round, and `rotation` maps local axes (x right, y up, z back) to the
  world. The cab uses the same convention, forward being −z.
- Trains run on the right: `line.trackFrame(u:direction:)` reverses the centre-line frame for trains in
  reverse and moves it `Line.trackOffset` (1.5 m) to the right, giving the running track's centre at rail
  level.

World positions are `DVec3` (Double). A chunk's vertices are `Float`s relative to the chunk's origin, and
`Game.buildScene` draws each chunk translated by `chunk.origin − eye`, so precision holds at the far end.

## Ligne 21

[`World/Line.swift`](../Cabine/World/Line.swift): `Line.ligne21()` writes the route as calls on a private
`RouteBuilder`, opening and closing with 170 m of tail tracks (`Line.tail`). A real line is built from its
data file by `Line.real(_:)` instead ([lines.md](lines.md#from-data-to-a-line)); everything from "The
alignment" on is the same for both.

| Call | Effect |
| --- | --- |
| `grade(_ percent:)` | Gradient (rise over run along increasing chainage) for the pieces that follow |
| `straight(_ length:)` | Straight piece |
| `right(_ radius:, _ degrees:)`, `left(…)` | Circular curve; curvature is positive to the right |
| `station()` | Resets the gradient to 0 and adds a 30 m throat, the 82 m platform and another 30 m throat, all straight and level; records the platform's centre |

A line also carries its `id`, its `designation` (the figure on its roundel, "21"), the roundel's `colour`
and `textColour`, and its `lineSpeed` (`Line.trainSpeed`, 70 km/h, the train's top speed in service). Other
constants: `Line.trackOffset` (1.5 m), `Station.boxLength` (82 m) and `Station.throat` (30 m). A platform
runs from its centre − 41 m to centre + 41 m.

Stations come from three arrays in `Line.ligne21()`, `names`, `accents` and `temperatures`, in route order. A
station's `id` is its index; `firstTerminus` is the first and `lastTerminus` the last. Its `StationTheme`
holds the accent colour (seats, poster frames, plinth), the colour temperature of its lights, a warm tile
tint below 3 700 K, and the vault style: `.painted` (tiled walls under a painted vault) when the index is 1
modulo 3, `.tiled` otherwise. Every station has two side platforms, one per track, so the platform is always
on the driver's right, and `Session` treats the right as the only correct door side.

| # | Station | Centre (m) | From previous (m) | Accent | Lighting | Vault | Tiles |
| ---: | --- | ---: | ---: | --- | ---: | --- | --- |
| 0 | Porte du Levant | 241.0 | | `#E4572E` | 4 300 K | tiled | white |
| 1 | Rue des Tanneurs | 839.4 | 598.4 | `#C98B3A` | 3 400 K | painted | warm |
| 2 | Place de l'Horloge | 1 621.1 | 781.7 | `#1F4E9E` | 4 800 K | tiled | white |
| 3 | Jardin d'Hiver | 2 186.9 | 565.8 | `#2E8B57` | 4 200 K | tiled | white |
| 4 | Pont aux Cygnes | 3 166.7 | 979.8 | `#2A9DB5` | 5 200 K | painted | white |
| 5 | Halle aux Blés | 3 771.3 | 604.6 | `#D9A404` | 3 300 K | tiled | warm |
| 6 | Carrefour Saint-Aubin | 4 466.7 | 695.4 | `#7B4FA6` | 4 500 K | tiled | white |
| 7 | Passage des Lanternes | 5 307.1 | 840.5 | `#E07B1A` | 3 000 K | painted | warm |
| 8 | Cour des Messageries | 5 825.1 | 518.0 | `#A63A2B` | 3 600 K | tiled | warm |
| 9 | Les Trois Moulins | 6 708.3 | 883.2 | `#7A8B2F` | 4 300 K | tiled | white |
| 10 | Porte du Couchant | 7 376.4 | 668.1 | `#C2417A` | 4 300 K | painted | white |

Between the stations, in the forward sense (in reverse, the gradients change sign and the curves change
hand), with the limits `Line.computeSpeedZones` derives from them. Each station sits on a hump: trains leave
a platform downhill and climb into the next, in both directions.

| Section | Gradients | Curves (limit) |
| --- | --- | --- |
| 0 → 1 | −3.0 %, +2.8 % | right 280 m × 32° (55 km/h) |
| 1 → 2 | −2.0 %, level, +2.2 % | left 200 m × 48° (45), right 350 m × 20° (60) |
| 2 → 3 | −3.5 %, level, +3.5 % | left 160 m × 30° (40) |
| 3 → 4 | −2.5 %, level, +2.5 % | right 600 m × 12°, left 500 m × 14° (no limit) |
| 4 → 5 | −1.5 %, +1.5 % | right 120 m × 62° (35), left 140 m × 40° (40) |
| 5 → 6 | −3.0 %, level, +3.0 % | left 260 m × 36° (55) |
| 6 → 7 | −2.0 %, +1.0 %, +2.5 % | right 180 m × 55° (45), right 400 m × 18° (65) |
| 7 → 8 | −3.8 %, level, +3.8 % | left 220 m × 25° (50) |
| 8 → 9 | −2.0 %, level, +2.0 % | left 320 m × 40° (60), right 450 m × 15° (no limit) |
| 9 → 10 | −2.5 %, +2.5 % | right 150 m × 50° (40), left 300 m × 22° (55) |

`computeSpeedZones` walks the smoothed curvature in 1 m steps. Wherever the line speed would give more than
the line's `comfort` of uncompensated lateral acceleration (0.9 m/s² on Ligne 21, whose track is laid flat:
curvature above 0.9 / v², a radius under about 420 m) it opens a `SpeedZone`, extends it 5 m at each end and
limits it to √(0.9 R) for its tightest radius, rounded down to a multiple of 5 km/h. A real line allows
1.7 m/s² and adds the limits its data records ([lines.md](lines.md#from-data-to-a-line)). Zones apply to both directions; `Line.speedLimit(at:)` reads them at one
chainage. The simulation's other queries on `Line` live in
[`Sim/Signalling.swift`](../Cabine/Sim/Signalling.swift): `stopPosition` (the nose rests 2.5 m short of the
platform end), `grade(u:direction:)`, `speedLimit(head:direction:length:)` (the lowest limit under the whole
train), `zones(in:)`, `restrictions(ahead:direction:range:)` and `makeSignals(_:)`.

## The alignment

[`World/Alignment.swift`](../Cabine/World/Alignment.swift) turns the `AlignmentPiece`s (length, curvature,
grade) into a sampled 3D path:

1. Every 0.5 m (`Alignment.step`) a sample takes the curvature and grade of the piece it falls in.
2. Box filters smooth those steps: a 26 m window for curvature turns each step into a linear ramp (a
   clothoid-like easement), and a 36 m then a 12 m window for gradient give a parabolic vertical curve with
   rounded ends. A box filter keeps the integral, so each curve still turns through the angle it was given.
   The ramps straddle the piece boundaries; the 30 m throats are longer than their half-widths (13 m for
   curvature, 24 m for gradient), so platforms stay straight and level.
3. Integration starts at the world origin heading −z and steps 0.5 m along the tangent given by the mid-step
   yaw and the mean grade, so chainage is true 3D distance.

`frame(at:)`, `curvature(at:)`, `grade(at:)` and `position(at:)` interpolate between samples and clamp to
the ends. `right` is always horizontal: the track has no cant, and the lean felt in curves is camera motion
in `Game`.

## Chunks

[`World/World.swift`](../Cabine/World/World.swift): `layOutChunks` alternates tunnel zones and station zones
(the platforms). A station zone becomes four chunks of 20.5 m, a tunnel zone `round(length / 25)` chunks (at
least one): 312 in all on Ligne 21, 1 144 on ligne 14. A `WorldChunk` knows its range, its origin and the
zone it is cut from; its `mesh` is nil until `prepare(from:to:)` builds it and again once it is let go.
What is built is always one unbroken run of chunks (`World.built`); after a jump along the line, as when a
service starts at another station, everything is let go and the new stretch built at once. `ChunkContext`
is the working state while one chunk is built (its range `s0..<s1`, its `origin` on the centre line at
`s0`, a fresh `MeshBuilder`) and has the helpers builders use:

| Helper | Use |
| --- | --- |
| `local(_:)` | World position → chunk-local `Float` |
| `v(_:)` | Texture v for a chainage, measured from `vBase`, a multiple of 12 m, so each surface layer's repeat (all divide 12 m) lines up across chunks |
| `sweepFrame(_:x:y:)` | Frame for sweeping a profile offset from the centre line |
| `placement(_:x:y:)` | Transform with x right, y up and z back along the track at a chainage |
| `ringStations(spacing:)` | Evenly spaced chainages covering the chunk (1.25 m by default) |

Each object is emitted by the chunk whose range contains its chainage, and swept geometry (vault rings,
rails, cables) is cut at the chunk ends. Things that must line up across chunks (sleepers, brackets,
guide-bar posts) are spaced on a global pitch, not from `s0`. `WorldPalette` holds the shared materials of
the tunnels, track, platforms and lineside equipment, many of them on a procedural `SurfaceLayer` (tunnel,
tile, ballast, rust, …). The vertex colour carries a grey shade and, in its alpha, baked ambient occlusion
(`packShade(_:ao:)`).

Builders register `WorldLight`s with `addLight` as they go, each with the chainage interval `sMin...sMax` it
can reach: tunnel lamps, station strips and passage lamps, one per signal and the buffer-stop lamps. A light
belongs to the chunk that was being built, and its place in `World.lights` goes dark and is used again once
that chunk is let go; a station's strips and passage lamps belong to the station, and last while any of its
four chunks is built. About sixty lights exist at a time. Whenever the built run changes, `assignLights`
gives each built chunk the lights that overlap it, ranked by power against distance (tube lights count four
times), keeping at most `MAX_DRAW_LIGHTS` (16, in [`Engine/ShaderTypes.h`](../Cabine/Engine/ShaderTypes.h)).
`ambient(at:)` is the bounce light at a chainage over a dim base: full strength under a station vault,
0.22·e^(−d/9) at `d` metres beyond the platform end, and nothing past 70 m; each chunk keeps its own. The
queries are `chunkIndex(at:)`, `chunkRange(from:to:)`, `lightIndices(near:)` (empty where nothing is built)
and `ambient(at:)`; `Game.buildScene` uses them for the world, the cab and each car of the other trains.

Textures follow the same rule. A signal's number plate and a distance plate go with their chunk; a station's
name plate and indicators go when the last of its chunks does, and a poster when the last station that
carries it does; the way-out sign, the speed boards, the stop marker and the two notices of the fittings
last as long as the world. `Renderer.releaseTexture(_:)` frees a texture's number for the next one
registered. Materials are kept: a station's and a signal's are made the first time and found again when
their chunk is rebuilt. `World.dispose()` lets go of everything when another line is loaded.

## Running tunnels

[`World/TunnelBuilder.swift`](../Cabine/World/TunnelBuilder.swift) sweeps a cross-section along the line. A
`RingBuilder` collects `RingSegment`s round the section in drawing order (clockwise seen from behind, so
faces point inwards); `emitRing` writes a ring of vertices at a chainage and `stitchRings` joins two rings
of the same section. A niche is the same list of segments with one wall pushed back (its floor and roof
segments have zero length elsewhere), and `stitchTransition` closes the step at each end of it with flat
faces. Rings fall every 1.25 m and at each niche edge.

| Section (rail level = 0) | Value |
| --- | --- |
| Walls | 3.55 m either side of the centre line |
| Track bed | 0.22 m below rail level |
| Cable ducts | Inner face 3.20 m from the centre line, top 0.05 m above rail level |
| Elliptical vault | Springing at 2.40 m, rise 2.30 m (crown at 4.70 m) |
| Refuge niches | 1.4 m long, 0.55 m deep, 2.05 m high; from 18 m into a tunnel zone every 28 m, alternating sides (left first), none in the last 14 m |

`buildTrack` lays both tracks, `Line.trackOffset` either side of the centre line, in tunnels and stations
alike:

| Part | From the track centre | Notes |
| --- | --- | --- |
| Rails | ±0.7525 m | 150 mm high, the head in a polished material |
| Roll ways | ±1.02 m | 0.30 m wide, top 20 mm above rail level, darker top surface |
| Guide bars | ±1.30 m | Angle section 0.22–0.36 m up; the inner face, polished by the guide tyres, has its own material |
| Guide-bar posts | ±1.375 m | Every 2.5 m, each with an insulator |
| Sleepers | — | 2.42 m long, every 0.75 m |

`buildCables` hangs cable runs between 1.28 and 2.14 m up, six on the +x wall (one of them red) and five on
the other, sagging 22 mm between brackets every 1.25 m. `buildTunnelLamps` puts a lamp every 20 m from 12 m
into the zone, alternating walls, 2.66 m up on a 0.30 m bracket, each with a point light (5 200 K, range
18 m). `buildLineEnd` closes both ends of the line with a wall 0.3 m from the end and buffer stops on both
tracks 7 m in, each with a red lamp.

![The track ahead of a station, cab hidden: rails, roll ways, guide bars, sleepers, cable runs and signal A 24](images/station-approach.jpg)

## Stations

[`World/StationBuilder.swift`](../Cabine/World/StationBuilder.swift): `stationKit(for:)` makes and caches
each station's `StationKit`, the materials from its theme (tiles, plinth, vault, accents, the emissive
diffuser of the light strips, housings, passage ceilings) and three textures: its name plate and a
next-train indicator for each platform. The textures are drawn when the first of the station's chunks is
built and let go with the last.

`stationSegments` builds the section over the same track bed: an ellipse of half-width 6.9 m and half-height
4.3 m centred 1.6 m above rail level. The platforms are 1.05 m above rail level, the edge 2.78 m from the
centre line over a recess to 3.13 m; the wall meets them about 6.84 m out, so they are about 4.1 m wide.
From the edge: 0.12 m edge stones, 0.30 m paving, a 0.40 m tactile strip, then paving. Up the wall: a plinth
in the accent colour to 1.33 m, tiles to 3.75 m, then the vault (tiled, or painted on `.painted` stations).
Stations are straight, so rings fall every 5.2 m, plus at each passage edge.

Each wall has 11 bays of 6.7 m from 4.15 m after the platform's start. `World.baysRight` (the +x wall,
beside the forward track) and `World.baysLeft` give every station the same layout:

| Bay | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Right wall | poster | sign | poster | exit | poster | sign | poster | poster | sign | poster | poster |
| Left wall | poster | poster | sign | poster | poster | sign | poster | exit | poster | sign | poster |

- **Poster**: a frame in the accent colour (4.06 m wide, 1.80–4.14 m up) round a poster, both curved to the
  wall by `wallPanel`; which poster is drawn by lot for the station ([below](#posters)).
- **Sign**: the name plate (2.95 × 0.60 m, centred 2.52 m up, on a white border), tangent to the wall, over
  a row of four seats.
- **Exit**: a way-out passage 2.5 m wide and 2.8 m deep under a 3.20 m ceiling, with a lit SORTIE (way out)
  sign hanging over the platform. Where a passage opens, `stationSegments` re-routes the wall's nine plinth
  and lower-wall segments into the passage's floor, end wall and ceiling (three each), so the rings still
  stitch.

`buildHeadwall` closes the vault at each end with a tiled wall round the tunnel mouth, darkened with soot near
the opening, and gives the platform ends a face towards the tunnel. `buildLuminaires` runs a light strip along
each side, 3.55 m from the centre line and 3.92 m up, on chrome hangers every 4.1 m; `addStationLights`, which
`World` calls once for the station, gives each strip one tube light (`WorldLight.Kind.line`, range 34 m) at
the station's colour temperature, and each passage a warm point lamp. A next-train indicator hangs near the
middle of each platform; its destination and two waiting times (minutes made up from the station's index) are
drawn once and do not count down.

![Jardin d'Hiver: tiled vault, light strip, posters, the way-out sign and waiting passengers](images/cab-station.jpg)

[`World/People.swift`](../Cabine/World/People.swift): `buildPeople` stands waiting passengers on both
platforms, as part of the station's static mesh. Each platform has a `SeededRandom` seeded from the station's
id and side, which draws 7 to 17 spots over the whole platform (5 m clear of each end, 1.05–3.5 m back from
the edge) before the chunk's range is tested, so they do not depend on the chunking; spots too close to
another, against the wall in front of a seat or a passage, or beside a litter bin, are dropped. Each figure is
bevelled boxes, a cylinder and two squashed spheres, 1.52–1.86 m tall, dressed from `PeoplePalette` (4 skin
tones, 10 coats, 4 trousers, 5 hair colours) and facing the track give or take 0.7 rad. They are scenery: how
many passengers board is simulated by `Session`.

## Posters

[`World/Adverts.swift`](../Cabine/World/Adverts.swift) holds forty posters, 1024 × 640, for shows, shops and
services that do not exist. Eight are drawn by hand, each by its own routine (`drawBespoke`). The other
thirty-two are campaigns in a table, `Adverts.campaigns`: a name, sometimes over two lines, a tagline, a foot
line, three colours (paper, ink and an accent), a typeface, one of six layouts and one of twenty-nine
motifs.

| Layout | What it is |
| --- | --- |
| `artLeft`, `artRight` | The picture down one side on the accent colour, the words down the other |
| `band` | A band of the accent colour across the middle with the name on it, over a faint pattern |
| `panel` | A panel of paper with the name on it, on a patterned ground of the accent colour |
| `footer` | The picture over the top two thirds, the words along the bottom |
| `type` | Words only, large, beside a rule of the accent colour, with the picture small in a corner |

The motifs are drawn from circles, lines and polygons into whatever rectangle the layout gives them: a
crescent moon and stars, a bicycle, a shelf of books, a sun over the sea, peaks, a skyline, a steaming cup,
a pair of spectacles, a clock, an umbrella in the rain, a drop, gears, fish, speech bubbles and so on. Of the
paper and the ink, a motif takes for its main colour the one that stands out more against the accent
(`tones`), and the words are set as large as fits their column (`fitted`). The scattered parts of a motif
(stars, bubbles, windows) come from a `SeededRandom` seeded with the name, so a campaign always looks the
same.

![The first twelve posters](images/adverts.jpg)

**Which station carries which.** `Adverts.plan(station:seed:)` draws by lot five to seven of the forty for a
station, then deals them over its fourteen poster bays, shuffling again each time the hand is empty, so that
each appears two or three times, as a bill-poster's round leaves them, and never in two bays running on one
wall. The lot depends on the station and on the world's `seed`. The app gives each world a seed of its own
(`Game.init(renderer:line:seed:)` with no seed), so the posters change each time a line is loaded and from
one launch to the next; the command-line tools give 1 unless `--seed` says otherwise, so that their pictures
can be repeated. A `StationKit` keeps its station's plan for as long as the world lasts: the posters do not
change when a station is rebuilt behind the train.

**Their textures.** A poster's texture is made when the first station that carries it is built
(`World.retainAdvert`), counted for each further one, and let go with the last (`releaseAdvert`), so stations
that share a campaign share its texture: about twenty of the forty exist at once, 3.5 MB each with their
mipmaps. A new texture is blank at first. Drawing one takes about 2 ms, and a station may need six, so
`World.prepare` draws them one a frame, in frames that built no chunk; a station comes into existence some
780 m ahead of the train, and its posters are done long before they can be told apart. When the scene is
new, at launch or after a jump along the line, every poster is drawn before the first frame.

To add a campaign, append it to the table and look at it with `--adverts`
([developer-tools.md](developer-tools.md#posters)); a new motif is a case of `Advert.Motif` and of the
switch in `motif(_:_:in:_:_:behind:_:)`.

## Lineside equipment

[`World/Lineside.swift`](../Cabine/World/Lineside.swift): `buildLineside` runs for every chunk as it is built,
for both directions; where the signals and boards stand is worked out once, in `World.init`. Equipment for a
direction stands on that direction's right; `facingFrame` returns a placement whose +z faces an approaching
driver and whose +x is that driver's right.

- **Signals.** `Line.makeSignals(_:)` puts an entry signal 14 m before each platform, a starting signal 6 m
  past its end and block signals evenly between, at most 250 m apart: 41 a direction on Ligne 21, named
  `A 01`… forward and `B 01`… in reverse. All stand outside the platforms, so in tunnel chunks, the only ones that
  build signals. Each head is 3.25 m from the centre line and 2.78 m up: backplate, housing, three hooded
  lenses (red at the bottom, yellow, green at the top) and a number plate. Each lens has its own material,
  so an aspect change is a change of emissive colour, and each head has a point light (range 9 m) whose
  glare is only seen from in front.
- **Speed boards** (`planSpeedBoards`). At the entry of each speed zone, in the direction of travel, a
  0.46 m board with the limit in km/h; one train length (75 m) past its exit, an end-of-restriction board.
  Where one zone follows straight on from another, as the recorded limits of a real line do, there is no
  end board between them, and a higher limit is posted a train's length into its zone, where the last car
  is clear of the lower one. No board hangs along a platform: one due there stands 3 m before the platform
  if it lowers the speed, and 3 m after it otherwise. They are 3.28 m up and 2.89 m from the centre line,
  with textures cached per limit in `speedBoardTextures`.
- **Stop markers.** In station chunks, at the stop position less `TrainSpec.markerSetback` (1.33 m, the
  middle of the cab's side window), so the marker is beside that window when the train has stopped
  correctly. A post 0.46 m back from the platform edge carries the board on two faces, one to the
  approaching cab and one to the side window, and a painted bar crosses the platform edge.

At the end of every `Game.stepSimulation`, and whenever `prepare` has built something,
`world.applySignals(_:direction:)` takes the aspects from `Signalling` for the player's direction and for the
opposite track ([operations.md](operations.md)), for the signals that are built. The lit
lens's emissive becomes its colour × 42 and the others go dark; the head's light takes the aspect's colour
and moves to the lit lens. Materials and lights go to the renderer with every scene, so no geometry changes.

## Fittings

[`World/Fittings.swift`](../Cabine/World/Fittings.swift): the small things a driver passes every day. Where
the first two stand is as on the Paris Métro; what they look like, and the rest, are estimates.

- **Alarm points** (avertisseurs d'alarme, by which anyone on the line can have the traction current cut).
  The Métro has one on every platform and every hundred metres of line, in tunnel or on viaduct. In the
  tunnels `buildTunnelFittings` puts a red box on each wall at every round hundred metres of chainage, on a
  plate that stands off the wall in front of the cables, 1.6 m above the rails, with its label towards the
  track. One that would stand across a refuge niche is moved just past it. In the stations
  `buildPlatformFittings` puts one on the wall 2.5 m from each end of each platform.
- **Distance plates.** Over each alarm point in the tunnels, on the masonry above the cables, a white plate
  with the hectometre: 12 at chainage 1 200 m. The chainage is the game's own, from the buffer stops of the
  tail track; the real lines' own kilometre points are not published.
- **Relay cabinets.** A grey cabinet stands on the cable duct at the foot of the wall 0.9 m beyond each
  signal, clear of the niches (`signalCabinetChainage`, `buildSignalCabinet`).
- **Platform ends.** A railing with three rails closes each platform 1 m from its end, from 0.34 m back from
  the edge to the wall, with a notice on both faces: PASSAGE INTERDIT AU PUBLIC, DANGER (no way through for
  the public).
- **The mirror at the head of the platform.** On the real lines that keep a driver, the driver looks along
  the train in a mirror at the head of the platform before closing the doors. The game stands one on a post
  1.2 m from the departure end of each platform, half a metre back from the edge and turned towards the cab,
  where it is seen through the right of the windscreen once the train is at its mark. It is polished metal:
  the renderer has no reflections to put in it.
- **Litter bins.** Two to a platform, against the wall between bays, each a hoop on a post with its bag.

What falls in a chunk is decided from the fitting's final place, after any move past a niche, so that a
fitting is built exactly once whatever the chunking.

![The head of a platform: stop marker, mirror, barrier and alarm point](images/platform-head.jpg)

## Signage

[`World/Signage.swift`](../Cabine/World/Signage.swift): every texture with lettering but the posters, drawn on
a `TextureFactory` `Canvas` (Core Graphics and Core Text, with fonts that ship with macOS: Gill Sans, Avenir
Next, DIN Condensed, Futura, Didot) and registered with the renderer.

| Function | Pixels | What it draws | Used for |
| --- | --- | --- | --- |
| `stationName(_:)` | 1024 × 208 | Enamel-style plate: white capitals on deep blue with a white keyline | Sign bays |
| `exitSign()` | 512 × 160 | SORTIE and an arrow, white on blue | Exit bays |
| `nextTrainIndicator(destination:first:second:)` | 768 × 192 | Destination, PROCHAINS TRAINS (next trains) and two waiting times in amber | One per platform |
| `drawLineBadge(_:line:)` | 256 × 256 | The line's roundel, in its colour, with its figure | Front of the other trains |
| `speedBoard(limit:)` | 256 × 256 | White figures on black; `nil` draws the end-of-restriction board, a black bar on white | Speed boards |
| `signalPlate(_:)` | 256 × 96 | The signal's name | Signal heads |
| `stopMarker()` | 256 × 256 | Yellow board, black bar and "5 V" (the train length: five *voitures*, cars) | Stop markers |
| `distancePlate(_:)` | 128 × 128 | The hectometre, black on white | Over each alarm point in the tunnels |
| `alarmPlate()` | 320 × 200 | AVERTISSEUR D'ALARME, red on white | Alarm points |
| `noEntrySign()` | 640 × 470 | A walker struck out in a red ring over PASSAGE INTERDIT AU PUBLIC, DANGER | The barriers at the platform ends |

## Other trains

[`World/RollingStock.swift`](../Cabine/World/RollingStock.swift): the exterior of the five-car train, used
for the other services (the player's own train is only seen from inside). `RollingStock.init` builds three
meshes once, `middleCar`, `cabCar` (with a driving end) and `lamps`; `Game.addTraffic` places them for every
car of each train whose nose is within 900 m of the player's.

- The body is a 14.6 m shell (`bodyLength`; cars are pitched at `TrainSpec.carLength`, 15 m) swept from one
  profile, 2.40 m wide and 3.47 m above rail level, with three pairs of doors a side, lit windows showing a
  drawn saloon interior, roof and underframe equipment, gangway bellows, and two rubber-tyred bogies (2.4 m
  and 12.2 m from the car's front) with load tyres and horizontal guide wheels.
- The invented livery: light grey body, dark skirt, grey roof, navy doors and a stripe in the colour of the
  line's roundel (orange-red, `#E4572E`, on Ligne 21). The driving end adds a windscreen, a bumper and a lit
  line badge. `RollingStock.show(_:)` repaints the stripe and the badge when another line is loaded.
- The lamps are a separate mesh so that `Game` can tint them white at the head and red at the tail; the last
  car is the cab car turned round.
- `carPose(line:head:direction:index:)` samples the track frame under both bogies of car `index` and returns
  an origin at the car's nose on the track centre at rail level, with a rotation (x right, y up, z back).
  `Game.carPose()` uses it for the player's leading car, which places the cab and the camera.

## The cab model

[`Cab/CabModel.swift`](../Cabine/Cab/CabModel.swift): `CabBuilder.build()` models the cab in cab space (x
right, y up from rail level, z back from the nose; forward is −z). It runs `makeMaterials`, `buildShell`,
`buildDesk`, `buildBinnacle` (gauges, annunciator, displays), `buildDeskControls` and `buildDetails`, and
returns a `CabModel`:

- `staticMesh`: everything that does not move, in one mesh.
- `nodes`: one `CabNode` per moving part (lever, knobs, button caps, needles), with its own mesh, a pivot
  frame `base`, a `CabNodeMotion` (`rotateX` for the lever, `rotateZ` for knobs and needles, `translateZ`
  for buttons) and a `value` that `Cab` animates with springs.
- `controls`: one `CabControl` per control, with its node, its `Kind` (`lever`, `momentary`,
  `rotary(angles:)` with an angle per position, `mushroom`), a pick sphere in the node's space and its
  legend.
- `needles` (the node of each `CabNeedle`), `materials` (`CabMaterials`, with a material per annunciator
  lamp and per button cap, so lighting one changes a material rather than geometry) and the two display
  textures, which `CabPages` draws into ([train-systems.md](train-systems.md)).

| `CabFrame` | z back from the nose, y above rail level (metres) |
| --- | --- |
| `eye` | x 0, y 2.44, z 1.92 |
| Shell | Floor 1.15, ceiling 3.28, 1.14 either side of the centre, from z 0.36 to the rear wall (door to the saloon) at 2.75 |
| Windscreen | Raked from (z 0.40, y 2.00) to (z 0.70, y 3.08), 1.92 wide |
| Side windows | z 0.84–1.82, y 2.00–3.02 |
| `desk` | Control surface rising from (z 1.30, y 1.93) to (z 0.86, y 2.03); local x right, y up the slope, z out of it |
| `face(_:)`, `pod(_:)` | Binnacle face from (z 0.88, y 2.03) to (z 0.81, y 2.24): a centre pod and two side pods turned 20° to the driver |
| `lampPosition`, `lampTarget` | Ceiling lamp at (0, 3.20, 1.45) aimed at (0, 1.95, 0.95) |

The centre pod holds the speedometer between the duplex brake gauge (left) and the ammeter (right), below a
strip of eight lamps: HT (*haute tension*, line voltage), PORTES (doors), FREIN (brake), FU (*freinage
d'urgence*, emergency brake), VIGILANCE, SURVITESSE (overspeed), PA and DÉPART. The left pod holds the
technical display and the right pod the service display, each 0.27 × 0.165 m with PAGE − and PAGE + keys on
the side nearer the driver's line of sight. Needle angles come from `GaugeScale` in
[`Cab/CabArt.swift`](../Cabine/Cab/CabArt.swift), which also draws the dials, faceplates, lamp legends and
the emergency ring.

| `CabNeedle` | Gauge | Scale |
| --- | --- | --- |
| `.speed` (red) | Speedometer | 0–100 km/h over 270° |
| `.brakeCylinder` (white), `.mainReservoir` (red) | Duplex pressure gauge | 0–10 bar over 270° |
| `.current` (white) | Ammeter | −1 000 to +1 000 A over ±120° |

The controls, with positions in `CabFrame.desk` coordinates (x across, y up the slope, metres):

| `CabControlID` | Kind | Legend | At |
| --- | --- | --- | --- |
| `manipulator` | Lever: T4…T1, 0, F1…F5, FU | MANIPULATEUR | (−0.50, 0.225) |
| `reverser` | Rotary, key handle: AR, N, AV (−42°, 0°, 42°) | INVERSEUR | (−0.75, 0.275) |
| `horn` | Momentary | AVERTISSEUR | (−0.75, 0.13) |
| `vigilance`, `depart` | Momentary, lit | VIGILANCE, DÉPART | (−0.15, 0.32), (0, 0.32) |
| `modeSelector` | Rotary: CM, PA, CA | CONDUITE | (0.15, 0.315) |
| `doorOpenLeft`, `doorClose`, `doorOpenRight` | Momentary, lit | OUVERTURE GAUCHE, FERMETURE, OUVERTURE DROITE | x 0.415, 0.53, 0.645; y 0.315 |
| `headlights`, `cabLight` | Rotary, 2 positions (±35°) | PHARES, CABINE | x 0.415, 0.53; y 0.135 |
| `panelLight` | Rotary, 3 positions: off, dim, bright | PUPITRE | (0.645, 0.135) |
| `emergency` | Mushroom | ARRÊT D'URGENCE | (0.81, 0.21) |
| `technicalPrevious`, `technicalNext`, `servicePrevious`, `serviceNext` | Momentary keys | PAGE −, PAGE + | Beside the displays |

`CabGeometry.leverAngle(forNotch:)` (7.5° per power notch, 6° per brake notch down to F5 at −30°, FU at
−38°) and `CabGeometry.notchRange` (−6…4) are shared by the engraved scale on the controller's housing and
`Cab`'s animation. The rest is detail: grab handles, side consoles, the door to the saloon, a wiper, a
roller-blind housing, the ceiling lamp, the driver's seat, a gooseneck microphone, a radio handset and the
cab number plate M 2107 above the windscreen. The walls are built for one side and mirrored.

Picking: `Game.pointerRay` turns the pointer (normalised device coordinates, field of view, look direction)
into a ray from `CabFrame.eye` in cab space, and `Cab.pick(origin:direction:)` intersects it with each
control's pick sphere, placed by its node's current transform, returning the nearest hit in front of the
eye; the spheres are not occluded by the rest of the cab. `Game.pointerDown` then acts by kind: the lever
starts a drag, a momentary control is held while the mouse button is, a rotary control steps clockwise when
clicked right of its centre and anticlockwise when clicked left, and the mushroom applies the emergency
brake.

## Determinism

The world uses system randomness for one thing: the seed from which the app draws each station's posters
when it loads a line. Everything else comes from `SeededRandom`
([`Engine/Math.swift`](../Cabine/Engine/Math.swift), SplitMix64) with fixed seeds (the passengers, by
station and platform; the stars, bubbles and windows on the posters; the saloon interior seen through the
other trains' windows) and sleeper shading from a fixed arithmetic pattern. The
[developer tools](developer-tools.md) fix the posters' seed too, so the same code and the same command
always build the same line, and captures stay comparable from run to run.

## Changing it

**Add or move a station** on Ligne 21. (A real line's stations are where its data file puts them: see
[lines.md](lines.md#changing-it).) Add or move a `route.station()` call in `Line.ligne21()`: the throats and
platform go wherever the builder's cursor is. Put the station's name, accent and colour temperature in `names`,
`accents` and `temperatures` at the same position; the arrays are read in route order, one entry per
`station()`. Ids, chunks, signals, speed zones, stop markers, passengers and indicators follow from the
route, and `Session` builds its timetable from `line.stations`. Captures pick stations by index
(`--station`).

**Change the alignment** of Ligne 21. Edit the `grade`, `straight`, `right` and `left` calls. Easements and
vertical curves come from the smoothing, spreading 13 m and 24 m either side of the nominal change, so keep
`Station.throat` above 24 m and the platforms stay straight and level. Speed zones and their boards are worked
out when the line is built: any radius under about 420 m gets a limit. Anything moved ahead of a station moves
that station's chainage.

**Add a lineside object.** Write a builder in an `extension World`, as `Lineside.swift` does, and call it
from `buildLineside(_:station:)` for chainages inside `c.s0..<c.s1`. It runs every time the chunk is built,
so it must make the same thing each time: pass a texture made for the chunk through `passing(_:)` and one
that should last through `lasting(_:)`, and keep any material of its own from one building to the next, as
`buildSignal` keeps `signalLenses`. Place it with `c.placement(_:x:y:)`, or
`facingFrame` for something facing one direction's drivers. Take materials from `palette` (a new one needs a
field in `WorldPalette` and a line in `makePalette`), draw any lettering with a new `Signage` function and
cache the texture on `World` as the speed boards do, and register lights with `addLight` with the chainage
interval they reach, so that `assignLights` bins them. For something that changes while driving, give it its
own material and change it with `materials.setEmissive`, or edit `lights[i]`, as `applySignals` does.
`Signage.distancePlate(_:)` already draws a plate for hectometre posts.

**Add a cab control.** Add a case to `CabControlID`, place it in `CabBuilder.buildDeskControls` with
`pushButton`, `roundButton` or `rotarySwitch` (or a new builder that calls `addNode` and appends a
`CabControl`), and add its legend to a faceplate's `PlateItem`s. The compiler then asks for its
`CabControlID.info` in [`UI/HUDViews.swift`](../Cabine/UI/HUDViews.swift) (hover name, description and keys,
which Help lists too). Give it behaviour in [`Cab/Cab.swift`](../Cabine/Cab/Cab.swift) (`stepRotary` and
`rotaryPosition` for a selector) or in `Game.setButton`; a key and a menu item need a `GameAction`, a case
in `KeyBindings` ([`UI/GameSurface.swift`](../Cabine/UI/GameSurface.swift)), an item in
[`App/Commands.swift`](../Cabine/App/Commands.swift) and handling in `Game.perform`. If you move the eye or
the side window, keep `TrainSpec.markerSetback` at the middle of `CabFrame.sideWindowZ` (now 1.33 m), or the
stop marker will no longer sit beside the window.

## File map

| File | What it holds |
| --- | --- |
| [`World/Line.swift`](../Cabine/World/Line.swift) | `Line`; Ligne 21's `RouteBuilder`, stations and themes; speed zones, substations, `Direction`, travel distance ↔ chainage, track frames, platforms |
| [`World/RealLine.swift`](../Cabine/World/RealLine.swift), [`World/LineCatalog.swift`](../Cabine/World/LineCatalog.swift) | The real lines: see [lines.md](lines.md) |
| [`World/Alignment.swift`](../Cabine/World/Alignment.swift) | `AlignmentPiece`, smoothing into easements and vertical curves, the sampled path, `TrackFrame` |
| [`World/World.swift`](../Cabine/World/World.swift) | `World`, `WorldChunk`, `ChunkContext`, `WorldPalette`, building and letting go of chunks, lights and ambient light, chunk queries |
| [`World/TunnelBuilder.swift`](../Cabine/World/TunnelBuilder.swift) | `RingBuilder`, the tunnel section and niches, track, cables, tunnel lamps, the ends of the line |
| [`World/StationBuilder.swift`](../Cabine/World/StationBuilder.swift) | `StationKit`, the station section and passages, bays, headwalls, light strips, poster frames, name plates, seats, signs, indicators |
| [`World/Adverts.swift`](../Cabine/World/Adverts.swift) | `Advert`, the forty posters and their layouts and motifs, `Adverts.plan(station:seed:)` |
| [`World/Fittings.swift`](../Cabine/World/Fittings.swift) | Alarm points, distance plates, relay cabinets, platform-end barriers, mirrors and bins |
| [`World/Lineside.swift`](../Cabine/World/Lineside.swift) | Signal heads, where the speed boards stand, speed boards, stop markers, `applySignals` |
| [`World/Signage.swift`](../Cabine/World/Signage.swift) | Name plates, signs, indicators, boards, plates and notices |
| [`World/People.swift`](../Cabine/World/People.swift) | `PeoplePalette` and the waiting passengers |
| [`World/RollingStock.swift`](../Cabine/World/RollingStock.swift) | Car meshes, lamps and `carPose` |
| [`Cab/CabModel.swift`](../Cabine/Cab/CabModel.swift) | `CabControlID`, `CabNode`, `CabControl`, needles, lamps, `CabFrame`, `CabMaterials`, `CabBuilder`, `CabGeometry` |
| [`Cab/CabArt.swift`](../Cabine/Cab/CabArt.swift) | Dial faces, `GaugeScale`, faceplates, the annunciator strip, the emergency ring, display textures |
| [`Cab/Cab.swift`](../Cabine/Cab/Cab.swift) | The cab at run time: control state, animation, draw items, `pick` |
| [`Sim/Signalling.swift`](../Cabine/Sim/Signalling.swift) | The simulation's queries on `Line`, including `makeSignals` and `stopPosition` |
