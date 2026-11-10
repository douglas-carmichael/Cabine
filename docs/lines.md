# Lines

Cabine runs on six lines: the invented Ligne 21 it began with, and five real lines of the Paris Métro, the
ones that run on rubber tyres as the game's train and track do. This page says what is real about the real
lines and what is not, where their data comes from, how the importer builds it, and how the game turns it
into a line it can draw and run. How any line becomes tunnels and stations is in [world.md](world.md); how a
service runs on it is in [operations.md](operations.md).

![Ligne 4 running into Châtelet, towards Bagneux – Lucie Aubrac](images/ligne-4-chatelet.jpg)

## The lines

The start panel offers them in this order, and `LineCatalog.summaries` lists them. A line is known by its
`id`, which is also the figure on its roundel.

| Line | From (first station) | To (last station) | Stations | Between the end stops | In the open air | MP 89 CC in service |
| --- | --- | --- | ---: | ---: | ---: | --- |
| 21 | Porte du Levant | Porte du Couchant | 11 | 7.14 km | | invented line |
| 1 | La Défense (Grande Arche) | Château de Vincennes | 25 | 16.38 km | 0.56 km | 1997–2012 |
| 4 | Porte de Clignancourt | Bagneux – Lucie Aubrac | 29 | 13.22 km | none | 2011–2023 |
| 6 | Charles de Gaulle – Étoile | Nation | 28 | 13.62 km | 6.06 km | since 2023 |
| 11 | Châtelet | Rosny-Bois-Perrier | 19 | 12.18 km | 0.55 km | never |
| 14 | Saint-Denis – Pleyel | Aéroport d'Orly | 21 | 27.76 km | none | never |

The train is the MP 89 CC in the five-car formation it runs in on ligne 6 today
([train-systems.md](train-systems.md)). It worked lignes 1 and 4 as six cars, with a driver, before each was
automated; lignes 11 and 14 have never had it (ligne 14 had its driverless sister, the MP 89 CA, until 2023).
The start panel says which is which. The dates are from the French Wikipedia article "MP 89" and the RATP's
pages on ligne 6: in service on ligne 1 from 27 March 1997 to its automation on 21 December 2012, on ligne 4
from April 2011 to 15 December 2023, and on ligne 6 from January 2023, where it replaced the last MP 73 in
July 2026.

What the game makes of each line (`Cabine --lines`, see [developer-tools.md](developer-tools.md)):

| Line | Track | Tightest curve | Steepest gradient | Speed limits | Lowest limit | Substations | A service under PA |
| --- | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 21 | 7.62 km | 120 m | 3.8 % | 13 over 1.87 km | 35 km/h | 4 | 19 min |
| 1 | 16.87 km | 47 m | 4.0 % | 32 over 8.39 km | 30 km/h | 10 | 42 min |
| 4 | 13.71 km | 40 m | 4.0 % | 30 over 3.91 km | 25 km/h | 9 | 43 min |
| 6 | 14.11 km | 41 m | 4.0 % | 20 over 1.84 km | 25 km/h | 9 | 43 min |
| 11 | 12.66 km | 40 m | 4.0 % | 40 over 12.08 km | 25 km/h | 8 | 35 min |
| 14 | 28.25 km | 108 m | 4.0 % | 22 over 1.39 km | 45 km/h | 17 | 48 min |

## What is real, and what is not

Real, on lignes 1, 4, 6, 11 and 14:

- **The stations**, in order, with their names as the RATP writes them, and the distance along the track from
  each stopping point to the next.
- **The curves** between them: where the line turns, which way and how sharply. The tight ones are where they
  are in Paris: the curves either side of Bastille and into Gare de Lyon on ligne 1, the right angle between
  Gare du Nord and Gare de l'Est and the turn at Montparnasse on ligne 4, the loops at Étoile and Nation on
  ligne 6, the corners round Arts et Métiers on ligne 11.
- **The speed limits that OpenStreetMap records**: nearly all of ligne 11, half of ligne 1, a little of
  ligne 4.
- **The line's colour and number**, on the roundel, the service display and the trains.

Not real, and why:

- **Gradients and levels are an estimate.** Nobody publishes the level of the rails. The importer takes the
  ground level along the line and puts a tunnel a fixed depth below it, deeper under the Seine, and a viaduct
  a fixed height above it; the game then keeps every gradient to 4 %, the steepest on the network, by running
  deeper where the ground climbs faster. That is why ligne 11 comes out deep under the hill of Belleville
  and Télégraphe, as the real line is, though not at the real depths.
- **Every station is straight and level, with a platform on each side.** A curve or a gradient that really
  runs through a station is moved just outside it, and stations with an island platform, or a single track
  with a platform on each side as at Charles de Gaulle – Étoile on ligne 6, are drawn like the rest. So the
  doors always open on the right.
- **The open air is in tunnel.** The viaducts of ligne 6, the bridge at Neuilly and the canal bridge at
  Bastille on ligne 1, and the viaduct at Coteaux Beauclair on ligne 11 are drawn as tunnel. The data file
  records where they are, for the day the game can draw them.
- **Platforms are 82 m long and the train five cars** on every line. Ligne 6's platforms really are 75 m;
  those of lignes 1 and 4 are 90 m and ligne 14's 120 m.
- **Signalling, substations and station decoration are the game's own.** Every line is worked the same
  way: CBTC in moving block as the game models it, with lineside signals to fall back on, which stand where
  the rules in [operations.md](operations.md#signalling) put them. Substations are about as far apart as
  the RATP's, and each station takes its colours from its name ([below](#from-data-to-a-line)). The posters
  are for invented shows and shops, drawn by lot for each station ([world.md](world.md#posters)).
- **Every line has the same radio link to its control centre, laid out by rule.** An access point every
  270 m, a radio cell to every two inter-stations and a zone controller to every five
  ([pcc-link.md](pcc-link.md)). Alstom's announcement of 23 April 2018 says that 47 MP 89 trains and
  28 stations of ligne 6 are to be equipped with its CBTC, to the RATP's OCTYS standard, radio included; the
  other lines are given the same link here. Where the real equipment stands, how it is addressed and what
  it says are not published, and nothing the game shows of it is the RATP's.
- **The small fittings are in the right places, to a likeness that is ours.** The Métro has an alarm point
  (avertisseur d'alarme) on every platform and every hundred metres of line, and a mirror at the head of a
  platform in which the driver watches the doors; the game puts them there. What they look like, the
  distance plates over the alarm points (counted from the game's own zero, at the end of the tail track)
  and the barriers at the platform ends are estimates ([world.md](world.md#fittings)).
- **Lignes 1, 4 and 14 have no driver today.** The game gives every line a cab; under CA
  ([operations.md](operations.md#driving-modes)) the train drives itself as theirs do.

## Sources and licences

| What | Source | Licence |
| --- | --- | --- |
| Stations in order, the point where trains stop at each, distances, tunnel and bridge tags, speed limits | [OpenStreetMap](https://www.openstreetmap.org/copyright): one direction's route relation for each line (`relation` in the importer) | © OpenStreetMap contributors, ODbL 1.0 |
| The track's curves on lignes 1 and 6 | OpenStreetMap, the same relation | ODbL 1.0 |
| The track's curves on lignes 4, 11 and 14 | Île-de-France Mobilités, [Tracés du réseau de transport ferré d'Île-de-France](https://data.iledefrance-mobilites.fr/explore/dataset/traces-du-reseau-ferre-idf/) | Licence Ouverte 2.0 (Etalab) |
| Ground level | IGN, RGE ALTI, through the Géoplateforme's altimetry service | Licence Ouverte 2.0 |

Each data file names its sources and the date of the OpenStreetMap extract in `source`. Nothing comes from
another simulator, and nothing of the RATP's is used but the names and numbers of its lines and stations: no
logo, no typeface, no recorded announcement.

### Before a release

Cabine is to be released with the RATP's authorisation. That has still to be asked for and obtained: until
it is, the paragraph above is the rule, and nothing in the game or its pages should say or suggest that the
RATP has approved it. What a release needs, as far as this page can tell:

- **The RATP's agreement** to what the game takes from it: the names and numbers of the lines, their
  colours, the names of the stations, and a train that is recognisably the MP 89. If the agreement extends
  to the logo, the typeface or the announcements, they can come in then.
- **The credits the data asks for, where a player can read them.** OpenStreetMap's data is under the ODbL:
  the game must say "© OpenStreetMap contributors", and the data files derived from it stay under that
  licence. Île-de-France Mobilités and the IGN publish under the Licence Ouverte 2.0, which asks for the
  source and the date. Today these credits are in this page and in the data files, not in the app.
- **A look at the invented names.** The businesses on the posters and the stations of Ligne 21 are made up,
  but nobody has checked them against registered trade marks; the table in
  [`World/Adverts.swift`](../Cabine/World/Adverts.swift) is the place to change one.

Whose drawing of the track is used on a line is the one that puts more points round its curves. Measured as
the share of all the line's turning that happens at points where the track turns more than 8°:
OpenStreetMap 38 % against 41 % on ligne 1 and 29 % against 31 % on ligne 6, but 48 % against 18 % on
ligne 4, 37 % against 13 % on ligne 11 and 53 % against 6 % on ligne 14.

## The importer

[`Tools/import_lines.py`](../Tools/import_lines.py) writes one `Cabine/Lines/ligne-<id>.json` for each real
line. It needs only Python 3 and `curl`, and is run by hand when the data should be refreshed; the files it
writes are part of the repository, and the app reads nothing else.

```sh
python3 Tools/import_lines.py            # every line, using the cache where there is one
python3 Tools/import_lines.py 4 6        # only these lines
python3 Tools/import_lines.py --refresh  # download everything again
python3 Tools/import_lines.py --report   # print what was found and write nothing
```

Downloads are kept in `Tools/cache/` (not in the repository), so a second run asks the servers for nothing.
For each line it:

1. **Reads the route.** `stitch` joins the relation's track ways end to end in the direction of travel and
   lists the stops. `tidy` takes out any point at which the drawn track doubles back (a turn of more than
   75° between two points): a slip a metre or two long, or the step sideways where two sections meet.
2. **Places the stops.** Each stop is found on the track, in order, and must lie within 15 m of it. Every
   distance in the file is measured along OpenStreetMap's track from the first stop.
3. **Reads the curves** (`curvature_profile`). A mapped track is a chain of straight segments, and a point
   a few metres out of place makes a kink in it. Each change of direction is spread along the track as a
   triangle with its peak at the point: wide enough to reach the middle of the shorter segment either side,
   as a polygon drawn round a circle wants, but at least 80 m wide on OpenStreetMap's track and 60 m on the
   finer trace, so that a kink is shared with its neighbours. The total turning is kept exactly. `ease` then
   spreads anything sharper than a 40 m radius, the tightest on the network.
4. **Fits the trace**, on lignes 4, 11 and 14. `chain` joins Île-de-France Mobilités' sections, which run
   from station to station in no order, into one track. The stops are found on it, and the curves between
   each pair of stops are fitted to the distance OpenStreetMap gives between them, turning through the same
   angle. The two sources mostly agree on those distances to within 3 %; they differ most, by 7 %, between
   Bercy and Cour Saint-Émilion on ligne 14, and wherever the trace stops short of a terminus.
5. **Reads the tags.** Track with `bridge` is a viaduct; track with `tunnel`, `covered=yes` or
   `location=underground` is in tunnel; the rest is on the surface. `maxspeed` gives the speed limits.
6. **Estimates the levels** (`rail_level`), every 25 m. The ground level comes from IGN. A tunnel runs 9 m
   below it (22 m on ligne 14, a deep bored tunnel), and 16 m below it where the ground is at or under
   28.5 m, which in Paris is the Seine; a viaduct runs 7 m above it and does not follow a dip beneath it;
   track on the surface is on the ground. The level is then held to a 4 % gradient by running deeper, never
   shallower, and averaged twice over 150 m (400 m on ligne 14).

## The data file

`RealLineData` in [`World/LineCatalog.swift`](../Cabine/World/LineCatalog.swift) decodes it. Distances are
metres from the first station's stopping point.

| Field | Holds |
| --- | --- |
| `format` | 1 |
| `id`, `name` | "4", "Ligne 4" |
| `colour`, `textColour` | The roundel's colour and the colour of its figure, as RRGGBB |
| `service` | Years the MP 89 CC has worked the line: "1997-2012", "2023-", or empty |
| `source` | Where the track, the stations and the ground levels came from, and the date of the extract |
| `length` | Metres from the first stopping point to the last |
| `stations` | Each station's `name` and `at`, its distance from the first |
| `headingStep`, `heading` | The track's heading in degrees clockwise from north, every 5 m; it is not wrapped, so a loop adds 360° |
| `levelStep`, `ground`, `rail` | Metres above the sea, every 25 m: the ground, and the estimate of the rail level |
| `openAir` | Stretches not in tunnel: `from`, `to` and `kind`, "viaduct" or "surface" |
| `speedLimits` | Limits recorded in OpenStreetMap: `from`, `to` and `kmh` |

`LineCatalog` reads the files once, from the app's bundle, and leaves out a line whose file is missing or
does not decode. `LineSummary` is what the start panel shows of a line before it is built; `blurb` is the
sentence or two under the line picker.

## From data to a line

`Line.real(_:)` in [`World/RealLine.swift`](../Cabine/World/RealLine.swift) builds the same `Line` that
`Line.ligne21()` builds from its route, so nothing downstream knows the difference:

1. **Stations.** Each station's centre is its real distance from the first, behind 170 m of tail track and
   the first station's own 71 m (half a platform and a throat), as on Ligne 21.
2. **Curvature**, for each 5 m piece, from the heading. Each station is then straightened over its platform
   and both throats. The turning taken out of each half goes to the track just beyond that end, over up to
   71 m; turns one way and then the other inside a station cancel first, since those are a step sideways in
   the drawing. Anything sharper than 40 m is spread along the track.
3. **Levels.** Each station is level, no higher than the estimate anywhere along it, and within reach of its
   neighbours at 4 %. Between two stations the rail follows the estimate, held down so that it meets both.
4. **The alignment** ([world.md](world.md#the-alignment)) from those pieces. It starts at the first
   station's level and heading, so the line lies as it does on the map: north is −z and heights are above
   the sea.
5. **Station colours.** Real stations are not modelled one by one. `theme(named:)` takes an accent, a colour
   temperature and a vault style from a hash of the station's name, so a station looks the same on every
   visit, and on every line that calls there.
6. **Speed limits.** Curves give limits as on Ligne 21, but at 1.7 m/s² of sideways acceleration instead of
   0.9: real track is canted, and 1.7 is what the limits OpenStreetMap records on lignes 1 and 11 work out
   at against the radii of their curves (a 75 m curve gives 40 km/h). The recorded limits apply as well.
   `Line.merge` turns the two sets into zones that do not overlap, each with the lowest limit that applies;
   a sliver under 30 m long whose limit lies between its neighbours' joins the slower one.
7. **Substations** (`Line.spreadSubstations`): one at the first station, then at each station 1.5 km or
   more beyond the last, and at the terminus if it is 900 m beyond; where that would leave over 2.5 km
   unfed, more are put between stations. Ligne 21 keeps one at every third station.

The line speed is 70 km/h everywhere, the MP 89 CC's top speed in service, though ligne 14 itself allows
80 km/h.

## Choosing a line

`AppModel.lineID` is the line of the next service, saved in `UserDefaults` as `line`. The start panel's Line
picker calls `AppModel.selectLine(_:)`, which only acts while no service is running: it saves the choice and
calls `Game.load(line:)`. That lets go of the old line's world (`World.dispose()`), forgets its materials
(`MaterialLibrary.truncate(to:)`), builds the new `Line` and `World`, repaints the trains
(`RollingStock.show(_:)`) and returns to the idle scene at the new line's first station. Because the world
builds only the stretch round the train ([world.md](world.md#chunks)), this takes a few hundredths of a
second whatever the length of the line.

The command-line tools take `--line <id>` ([developer-tools.md](developer-tools.md)).

## Changing it

**Refresh the data.** Run the importer with `--refresh`, then `Cabine --lines` and `Cabine --selftest`: the
self-test runs a service each way on every real line and builds every chunk of each.

**Add a line.** Give it an entry in `LINES` in the importer: the OpenStreetMap relation for one direction,
whose drawing of the track to use, its colours and the years the MP 89 CC worked it. Add any station name
that OpenStreetMap writes differently from the RATP to `NAMES`. Run the importer, add the line's id to
`LineCatalog.real`, and run `Cabine --selftest --line <id>`. Three things to know before adding one that
does not run on tyres: the track is drawn with roll ways and guide bars on every line, a line with branches
or a one-way loop (7, 7 bis, 10, 13) has more than one route relation each way and the importer reads one,
and the MP 89 CC has never run on steel rails.

**Change what the game makes of a line.** The constants are in two places. In the importer: `CURVE_BASE`,
`MIN_RADIUS`, `TUNNEL_DEPTH` (and `depth` for one line), `VIADUCT_HEIGHT`, `RIVER_LEVEL`, `RIVER_DEPTH`,
`MAX_GRADIENT`. In `RealLine.swift`: `steepestGradient`, `tightestRadius` and `cantedComfort`. Whatever
changes, a station must stay straight and level over its platform and throats, or the world's stations no
longer fit ([world.md](world.md#changing-it)).

## File map

| File | What it holds |
| --- | --- |
| [`Tools/import_lines.py`](../Tools/import_lines.py) | The importer: downloads, stitching, curves, levels, the data files |
| `Cabine/Lines/ligne-<id>.json` | One data file for each real line |
| [`World/LineCatalog.swift`](../Cabine/World/LineCatalog.swift) | `RealLineData`, `LineSummary` and its `blurb`, `LineCatalog` |
| [`World/RealLine.swift`](../Cabine/World/RealLine.swift) | `Line.real(_:)`: stations, curvature, levels, station colours, limits |
| [`World/Line.swift`](../Cabine/World/Line.swift) | `Line`, `Line.ligne21()`, speed zones and their merging, substations, `Direction` |
| [`App/AppModel.swift`](../Cabine/App/AppModel.swift) | `lineID`, `lineSummary`, `selectLine(_:)` |
| [`Sim/Game.swift`](../Cabine/Sim/Game.swift) | `Game.load(line:)` |
| [`UI/Panels.swift`](../Cabine/UI/Panels.swift) | The Line picker in the start panel |
