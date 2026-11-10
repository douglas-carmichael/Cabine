#!/usr/bin/env python3
"""Builds the data files for Cabine's real lines.

For each line this puts three public sources together and writes Cabine/Lines/ligne-<id>.json:

  - OpenStreetMap's route relation for one direction of the line gives the stations in order with the point
    where trains stop at each, and the tags that say where the track is in tunnel, on a bridge or
    speed-restricted;
  - the track itself, for its curves, comes from OpenStreetMap or from Île-de-France Mobilités' "Tracés du
    réseau ferré", whichever draws that line more finely;
  - IGN's altimetry service gives the ground level along it, from which the rail level is *estimated*
    (nobody publishes the real one).

The file holds the stations with their distances along the track, the heading of the track every few
metres, the ground and rail levels, the stretches in the open air and the speed limits OpenStreetMap
records. Nothing here is copied from another simulator.

    python3 Tools/import_lines.py            # every line, using the cache where there is one
    python3 Tools/import_lines.py 4 6        # only these lines
    python3 Tools/import_lines.py --refresh  # download everything again
    python3 Tools/import_lines.py --report   # print what was found without writing anything

Downloads are kept in Tools/cache/ so that a second run asks the servers for nothing.

Sources and licences: © OpenStreetMap contributors (ODbL); Île-de-France Mobilités (Licence Ouverte 2.0);
IGN RGE ALTI (Licence Ouverte 2.0).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import subprocess
import sys
import time
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = Path(__file__).resolve().parent / "cache"
OUTPUT = ROOT / "Cabine" / "Lines"

OVERPASS = "https://overpass-api.de/api/interpreter"
TRACES = "https://data.iledefrance-mobilites.fr/api/explore/v2.1/catalog/datasets/traces-du-reseau-ferre-idf/exports/geojson"
ALTIMETRY = "https://data.geopf.fr/altimetrie/1.0/calcul/alti/rest/elevation.json"
USER_AGENT = "metro-line-import/1.0"

# One direction of each line: `relation` is OpenStreetMap's route from the first terminus to the second.
# `track` says whose drawing of the track is used for the curves: "osm" or "idfm", whichever puts more points
# round them on that line. `text` is the colour of the figure on the roundel. `service` says when the MP 89 CC
# has worked the line. `depth` and `smoothing` shape the estimate of the rail level: ligne 14 is a deep bored
# tunnel that takes little notice of the streets above it, the older lines were dug just under them.
LINES = {
    "1": dict(relation=3328692, track="osm", colour="FFCD00", text="000000", service="1997-2012"),
    "4": dict(relation=123767, track="idfm", colour="C04191", text="FFFFFF", service="2011-2023"),
    "6": dict(relation=123912, track="osm", colour="6ECA97", text="000000", service="2023-"),
    "11": dict(relation=123792, track="idfm", colour="8D5E2A", text="FFFFFF", service=""),
    "14": dict(relation=123737, track="idfm", colour="62259D", text="FFFFFF", service="", depth=22.0, smoothing=400.0),
}

# Station names as the RATP writes them, where OpenStreetMap's stopping points differ. Two places joined
# in one name are otherwise written with a spaced dash ("Barbès – Rochechouart").
NAMES = {
    "Gare de L'Est": "Gare de l'Est",
    "La Défense - Grande Arche": "La Défense (Grande Arche)",
    "Montparnasse-Bienvenüe": "Montparnasse – Bienvenüe",
    "Sèvres-Lecourbe": "Sèvres – Lecourbe",
    "Bagneux-Lucie Aubrac": "Bagneux – Lucie Aubrac",
    "Saint-Denis Pleyel": "Saint-Denis – Pleyel",
    "Rosny - Bois-Perrier": "Rosny-Bois-Perrier",
}

HEADING_STEP = 5.0        # metres between heading samples
LEVEL_STEP = 25.0         # metres between level samples
MIN_RADIUS = 40.0         # the tightest curve on the network (Bastille, ligne 1)
# A change of direction at a mapped point is spread over at least this much track (see `curvature_profile`):
# more for the coarser drawing.
CURVE_BASE = {"osm": 80.0, "idfm": 60.0}

# Rail level, estimated from the ground: how far below the street a tunnel runs, how far above it a viaduct,
# and how deep a tunnel passes under water (ground at or below `RIVER_LEVEL` in Paris is the Seine).
TUNNEL_DEPTH = 9.0
VIADUCT_HEIGHT = 7.0
RIVER_LEVEL = 28.5
RIVER_DEPTH = 16.0
MAX_GRADIENT = 0.04


# ---------------------------------------------------------------------------------------------------------
# Downloads

def cached(name: str, refresh: bool, fetch):
    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / name
    if path.exists() and not refresh:
        return json.loads(path.read_text(encoding="utf-8"))
    data = fetch()
    path.write_text(json.dumps(data), encoding="utf-8")
    return data


def http(url: str, data: str | None = None, tries: int = 4):
    """Fetches JSON with curl, which every Mac has (the system Python's TLS is too old for these servers)."""
    command = ["curl", "-sS", "--fail", "-m", "180", "-A", USER_AGENT, url]
    if data is not None:
        command += ["--data", data]
    for attempt in range(tries):
        result = subprocess.run(command, capture_output=True)
        if result.returncode == 0:
            try:
                return json.loads(result.stdout.decode("utf-8"))
            except ValueError:
                error = "the answer was not JSON"
        else:
            error = result.stderr.decode("utf-8", "replace").strip()
        if attempt == tries - 1:
            raise SystemExit(f"{url.split('?')[0]}: {error}")
        # The public servers are sometimes busy: wait and try again.
        print(f"    {error}; trying again", file=sys.stderr)
        time.sleep(8 * (attempt + 1))


def fetch_route(relation: int, refresh: bool):
    query = f"[out:json][timeout:120];relation({relation})->.r;.r out body;way(r.r);out geom;node(r.r);out body;"
    return cached(f"osm-{relation}.json", refresh,
                  lambda: http(OVERPASS, urllib.parse.urlencode({"data": query})))


def fetch_traces(line: str, refresh: bool):
    where = urllib.parse.urlencode({"where": f'mode="METRO" and indice_lig="{line}"', "limit": "-1"})
    return cached(f"idfm-{line}.json", refresh, lambda: http(f"{TRACES}?{where}"))


def fetch_ground(line: str, points: list[tuple[float, float]], refresh: bool) -> list[float]:
    """Ground level (m above sea level) at each (lat, lon), from IGN's RGE ALTI."""
    def fetch():
        levels: list[float] = []
        for start in range(0, len(points), 120):
            batch = points[start:start + 120]
            query = urllib.parse.urlencode({
                "lon": "|".join(f"{lon:.6f}" for _, lon in batch),
                "lat": "|".join(f"{lat:.6f}" for lat, _ in batch),
                "resource": "ign_rge_alti_wld", "delimiter": "|", "indent": "false",
                "measures": "false", "zonly": "true"})
            levels += http(f"{ALTIMETRY}?{query}")["elevations"]
            time.sleep(0.4)
        return levels
    digest = hashlib.sha1(";".join(f"{lat:.6f},{lon:.6f}" for lat, lon in points).encode()).hexdigest()[:10]
    levels = cached(f"ground-{line}-{digest}.json", refresh, fetch)
    if len(levels) != len(points):
        raise SystemExit(f"ligne {line}: {len(levels)} ground levels for {len(points)} points")
    # The service answers -99999 where it has no data: take the nearest level that it does have.
    good = [i for i, z in enumerate(levels) if z > -1000]
    if not good:
        raise SystemExit(f"ligne {line}: no ground levels")
    return [levels[min(good, key=lambda j: abs(j - i))] if z <= -1000 else z for i, z in enumerate(levels)]


# ---------------------------------------------------------------------------------------------------------
# Geometry

A = 6378137.0                 # WGS 84
E2 = 0.00669437999014


def metres(a: tuple[float, float], b: tuple[float, float]) -> tuple[float, float]:
    """East and north offsets in metres from a to b, both (lat, lon) in degrees."""
    phi = math.radians((a[0] + b[0]) / 2)
    w = math.sqrt(1 - E2 * math.sin(phi) ** 2)
    east = A / w * math.cos(phi) * math.radians(b[1] - a[1])
    north = A * (1 - E2) / w ** 3 * math.radians(b[0] - a[0])
    return east, north


def distance(a: tuple[float, float], b: tuple[float, float]) -> float:
    return math.hypot(*metres(a, b))


def unwrap(angle: float) -> float:
    """An angle difference brought into (-pi, pi]."""
    while angle > math.pi:
        angle -= 2 * math.pi
    while angle <= -math.pi:
        angle += 2 * math.pi
    return angle


def tidy(points: list[tuple[float, float]], tags: list[dict] | None = None):
    """Takes out the points at which a drawn track doubles back on itself: a slip of the hand a metre or two
    long, or the step sideways where two separately drawn sections meet. No real track turns through more
    than `sharpest` between two mapped points."""
    sharpest = math.radians(75)
    points = list(points)
    tags = list(tags) if tags is not None else None
    while len(points) > 3:
        headings = [math.atan2(*metres(a, b)) for a, b in zip(points, points[1:])]
        turns = [abs(unwrap(b - a)) for a, b in zip(headings, headings[1:])]
        worst = max(range(len(turns)), key=turns.__getitem__)
        if turns[worst] <= sharpest:
            break
        # The turn is at point `worst + 1`. Of it and its neighbour across the shorter of its two segments,
        # drop the one whose going leaves the straighter track; the ends of the track stay.
        before = distance(points[worst], points[worst + 1])
        after = distance(points[worst + 1], points[worst + 2])
        candidates = [i for i in (worst + 1, worst if before < after else worst + 2) if 0 < i < len(points) - 1]

        def roughness(drop: int) -> float:
            rest = points[max(0, drop - 3):drop] + points[drop + 1:drop + 4]
            hs = [math.atan2(*metres(a, b)) for a, b in zip(rest, rest[1:])]
            return max((abs(unwrap(b - a)) for a, b in zip(hs, hs[1:])), default=0.0)
        drop = min(candidates, key=roughness)
        del points[drop]
        if tags is not None:
            del tags[min(drop, len(tags) - 1)]
    return points, tags


class Track:
    """A track as a polyline, with the chainage of every vertex."""

    def __init__(self, points: list[tuple[float, float]], tags: list[dict] | None = None):
        # `tags[i]` belongs to the segment from point i to point i + 1.
        points, tags = tidy(points, tags)
        self.points = points
        self.tags = tags if tags is not None else [{}] * (len(points) - 1)
        self.chainage = [0.0]
        self.heading: list[float] = []       # radians clockwise from north, one per segment
        for a, b in zip(points, points[1:]):
            east, north = metres(a, b)
            self.chainage.append(self.chainage[-1] + math.hypot(east, north))
            self.heading.append(math.atan2(east, north))
        self.length = self.chainage[-1]

    def locate(self, p: tuple[float, float], after: float = 0.0) -> tuple[float, float]:
        """Chainage of the point of the track nearest to p at or beyond `after`, and how far from it p is."""
        best = (math.inf, after)
        for i, (a, b) in enumerate(zip(self.points, self.points[1:])):
            if self.chainage[i + 1] < after:
                continue
            ex, ny = metres(a, b)
            px, py = metres(a, p)
            span = ex * ex + ny * ny
            length = math.sqrt(span)
            t = 0.0 if span == 0 else max(0.0, min(1.0, (px * ex + py * ny) / span))
            if self.chainage[i] + t * length < after:
                t = (after - self.chainage[i]) / length
            d = math.hypot(px - t * ex, py - t * ny)
            if d < best[0]:
                best = (d, self.chainage[i] + t * length)
        return best[1], best[0]

    def segment(self, s: float) -> int:
        lo, hi = 0, len(self.chainage) - 1
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if self.chainage[mid] <= s:
                lo = mid
            else:
                hi = mid
        return lo

    def position(self, s: float) -> tuple[float, float]:
        """(lat, lon) at chainage s."""
        s = max(0.0, min(self.length, s))
        lo = self.segment(s)
        span = self.chainage[lo + 1] - self.chainage[lo]
        t = 0.0 if span == 0 else (s - self.chainage[lo]) / span
        a, b = self.points[lo], self.points[lo + 1]
        return a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t


def stitch(route: dict) -> tuple[Track, list[dict]]:
    """Joins the relation's track ways end to end, in the direction of travel; returns the stops too."""
    elements = route["elements"]
    relation = next(e for e in elements if e["type"] == "relation")
    ways = {e["id"]: e for e in elements if e["type"] == "way"}
    nodes = {e["id"]: e for e in elements if e["type"] == "node"}

    track_ways = [ways[m["ref"]] for m in relation["members"]
                  if m["type"] == "way" and m["role"] == "" and m["ref"] in ways
                  and ways[m["ref"]].get("tags", {}).get("railway") in ("subway", "rail", "light_rail")]
    if not track_ways:
        raise SystemExit("no track in the relation")

    # Orient the first way by the second, then each way by the one before it.
    ordered: list[tuple[list[int], list[dict], dict]] = []
    for i, way in enumerate(track_ways):
        ids, geometry = list(way["nodes"]), list(way["geometry"])
        if i == 0 and len(track_ways) > 1:
            following = track_ways[1]["nodes"]
            if ids[0] in (following[0], following[-1]) and ids[-1] not in (following[0], following[-1]):
                ids.reverse(); geometry.reverse()
        elif i > 0:
            previous_end = ordered[-1][0][-1]
            if ids[-1] == previous_end and ids[0] != previous_end:
                ids.reverse(); geometry.reverse()
            elif ids[0] != previous_end:
                end = (ordered[-1][1][-1]["lat"], ordered[-1][1][-1]["lon"])
                gap = distance(end, (geometry[0]["lat"], geometry[0]["lon"]))
                back = distance(end, (geometry[-1]["lat"], geometry[-1]["lon"]))
                if back < gap:
                    ids.reverse(); geometry.reverse(); gap = back
                print(f"    gap of {gap:.1f} m before way {way['id']}", file=sys.stderr)
        ordered.append((ids, geometry, way.get("tags", {})))

    points: list[tuple[float, float]] = []
    tags: list[dict] = []
    for _, geometry, way_tags in ordered:
        for g in geometry:
            p = (g["lat"], g["lon"])
            if points and p == points[-1]:
                continue
            if points:
                tags.append(way_tags)
            points.append(p)
    stops = []
    for m in relation["members"]:
        if m["type"] == "node" and m["role"].startswith("stop") and m["ref"] in nodes:
            n = nodes[m["ref"]]
            stops.append({"name": n.get("tags", {}).get("name", "?"), "lat": n["lat"], "lon": n["lon"]})
    return Track(points, tags), stops


def chain(traces: dict, start: tuple[float, float]) -> Track:
    """Joins Île-de-France Mobilités' sections, which run from station to station in no particular order,
    into one track beginning at the end nearest to `start`."""
    sections: list[list[tuple[float, float]]] = []
    for feature in traces["features"]:
        geometry = feature["geometry"]
        parts = geometry["coordinates"] if geometry["type"] == "MultiLineString" else [geometry["coordinates"]]
        sections += [[(lat, lon) for lon, lat in part] for part in parts]
    points: list[tuple[float, float]] = []
    here = start
    while sections:
        gap, index, backwards = min((distance(here, s[-1 if back else 0]), i, back)
                                    for i, s in enumerate(sections) for back in (False, True))
        if points and gap > 150:
            raise SystemExit(f"the traces do not join: the nearest section is {gap:.0f} m away")
        section = sections.pop(index)
        if backwards:
            section.reverse()
        if points and gap > 8:
            print(f"    gap of {gap:.1f} m between two sections", file=sys.stderr)
        points += [p for p in section if not points or p != points[-1]]
        here = points[-1]
    return Track(points)


def curvature_profile(track: Track, s0: float, s1: float, base: float) -> list[float]:
    """Curvature (1/m, positive turning right) of each metre of track from s0 to s1.

    A mapped track is a chain of straight segments, and a point a few metres out of place makes a kink in it.
    Each change of direction is therefore spread along the track, as a triangle with its peak at the point.
    The triangle reaches the middle of the shorter segment either side, as a polygon drawn round a circle
    wants, but is never narrower than `base`, so that a kink is shared with its neighbours. The total turning
    is kept exactly.
    """
    count = int(math.ceil(s1 - s0))
    profile = [0.0] * count
    lengths = [b - a for a, b in zip(track.chainage, track.chainage[1:])]
    for i in range(1, len(track.heading)):
        turn = unwrap(track.heading[i] - track.heading[i - 1])
        if turn == 0:
            continue
        half = max(base, min(lengths[i - 1], lengths[i])) / 2
        centre = track.chainage[i] - s0
        lo, hi = int(math.floor(centre - half)), int(math.ceil(centre + half))
        weights = [max(0.0, 1 - abs(cell + 0.5 - centre) / half) for cell in range(lo, hi)]
        total = sum(weights)
        for cell, weight in zip(range(lo, hi), weights):
            # What falls beyond either end of the line is folded back, so no turning is lost.
            profile[min(max(cell, 0), count - 1)] += turn * weight / total
    return profile


def ease(profile: list[float]) -> list[float]:
    """No curve on the network is tighter than MIN_RADIUS: a sharper one is spread over as much track as it
    takes, turning through the same angle."""
    profile = list(profile)
    count = len(profile)
    limit = 1 / MIN_RADIUS
    for _ in range(200):
        worst = max(range(count), key=lambda i: abs(profile[i]))
        if abs(profile[worst]) <= limit * 1.0001:
            break
        lo = hi = worst
        total = profile[worst]
        while abs(total) / (hi - lo + 1) > limit and (lo > 0 or hi < count - 1):
            if lo > 0:
                lo -= 1; total += profile[lo]
            if hi < count - 1:
                hi += 1; total += profile[hi]
        for i in range(lo, hi + 1):
            profile[i] = total / (hi - lo + 1)
    return profile


def kind_of(tags: dict) -> str:
    """Where a piece of track runs: 'tunnel', 'viaduct' or 'surface'."""
    if tags.get("bridge", "no") != "no":
        return "viaduct"
    if tags.get("tunnel", "no") != "no" or tags.get("covered") == "yes" or tags.get("location") == "underground":
        return "tunnel"
    return "surface"


def limit_of(tags: dict):
    try:
        return int(tags["maxspeed"])
    except (KeyError, ValueError):
        return None


def runs(track: Track, value) -> list[tuple[float, float, object]]:
    """Stretches of a tagged track over which `value(tags)` stays the same, as (from, to, value)."""
    out: list[list] = []
    for i, tags in enumerate(track.tags):
        a, b = track.chainage[i], track.chainage[i + 1]
        v = value(tags)
        if out and out[-1][2] == v:
            out[-1][1] = b
        else:
            out.append([a, b, v])
    return [(a, b, v) for a, b, v in out]


def box(values: list[float], window: int) -> list[float]:
    """Moving average over `window` samples, shorter at the ends."""
    half = max(1, window // 2)
    out = []
    for i in range(len(values)):
        part = values[max(0, i - half):i + half + 1]
        out.append(sum(part) / len(part))
    return out


def rail_level(ground: list[float], kinds: list[str], depth: float, smoothing: float) -> list[float]:
    """An estimate of the rail level from the ground level, every LEVEL_STEP metres.

    A tunnel runs `depth` below the street, deeper under the river; a viaduct VIADUCT_HEIGHT above it,
    staying level over a dip such as a river; track in the open is on the ground. The line then keeps to
    MAX_GRADIENT by running deeper where the ground rises faster than that, and is smoothed over `smoothing`.
    """
    n = len(ground)
    target = []
    for g, kind in zip(ground, kinds):
        if kind == "viaduct":
            target.append(g + VIADUCT_HEIGHT)
        elif kind == "surface":
            target.append(g)
        else:
            target.append(g - (RIVER_DEPTH if g <= RIVER_LEVEL else depth))
    # Viaducts do not follow dips in the ground beneath them.
    rise = 0.01 * LEVEL_STEP
    for i in range(1, n):
        if kinds[i] == "viaduct" and kinds[i - 1] == "viaduct":
            target[i] = max(target[i], target[i - 1] - rise)
    for i in range(n - 2, -1, -1):
        if kinds[i] == "viaduct" and kinds[i + 1] == "viaduct":
            target[i] = max(target[i], target[i + 1] - rise)
    # Never climb or fall faster than MAX_GRADIENT, staying at or below the target.
    rise = MAX_GRADIENT * LEVEL_STEP
    level = list(target)
    for i in range(1, n):
        level[i] = min(level[i], level[i - 1] + rise)
    for i in range(n - 2, -1, -1):
        level[i] = min(level[i], level[i + 1] + rise)
    window = max(3, int(smoothing / LEVEL_STEP))
    return box(box(level, window), window)


# ---------------------------------------------------------------------------------------------------------
# One line

def build(line: str, refresh: bool) -> dict:
    spec = LINES[line]
    route = fetch_route(spec["relation"], refresh)
    mapped, stops = stitch(route)

    # Where trains stop, along OpenStreetMap's track. Every distance in the file is measured along it, from
    # the first stop.
    anchors: list[float] = []
    for stop in stops:
        s, off = mapped.locate((stop["lat"], stop["lon"]), after=anchors[-1] + 100 if anchors else 0.0)
        if off > 15:
            raise SystemExit(f"ligne {line}: {stop['name']} is {off:.0f} m from OpenStreetMap's track")
        anchors.append(s)
    s0, s1 = anchors[0], anchors[-1]
    length = s1 - s0

    def stretches(value) -> list[tuple[float, float, object]]:
        out = []
        for a, b, v in runs(mapped, value):
            a, b = max(a, s0) - s0, min(b, s1) - s0
            if b - a > 0.05:
                out.append((a, b, v))
        return out

    # Curves. With OpenStreetMap's own track they are read straight off it. With Île-de-France Mobilités'
    # trace, which may be a little longer or shorter between two stations, the curves between each pair of
    # stops are fitted to the distance OpenStreetMap gives, turning through the same angle.
    if spec["track"] == "idfm":
        trace = chain(fetch_traces(line, refresh), (stops[0]["lat"], stops[0]["lon"]))
        marks: list[float] = []
        for stop in stops:
            s, off = trace.locate((stop["lat"], stop["lon"]), after=marks[-1] + 100 if marks else 0.0)
            if off > 60:
                print(f"    {stop['name']} is {off:.0f} m from the trace", file=sys.stderr)
            marks.append(s)
        drawn = curvature_profile(trace, marks[0], marks[-1], CURVE_BASE["idfm"])
        curvature = []
        for k in range(len(anchors) - 1):
            scale = (marks[k + 1] - marks[k]) / (anchors[k + 1] - anchors[k])
            for metre in range(int(round(anchors[k] - s0)), int(round(anchors[k + 1] - s0))):
                at = marks[k] - marks[0] + (metre + 0.5 - (anchors[k] - s0)) * scale
                curvature.append(drawn[min(max(int(at), 0), len(drawn) - 1)] * scale)
        first = trace.heading[trace.segment(marks[0])]
        source = "Île-de-France Mobilités, Tracés du réseau ferré (Licence Ouverte 2.0)"
    else:
        curvature = curvature_profile(mapped, s0, s1, CURVE_BASE["osm"])
        first = mapped.heading[mapped.segment(s0)]
        source = f"OpenStreetMap relation {spec['relation']}, © OpenStreetMap contributors (ODbL)"
    total = first
    heading = [total]
    for i, k in enumerate(ease(curvature)):
        total += k * min(1.0, length - i)
        if (i + 1) % int(HEADING_STEP) == 0:
            heading.append(total)

    # Levels
    kinds = stretches(kind_of)

    def kind_at(s: float) -> str:
        return next((v for a, b, v in kinds if a <= s <= b), "tunnel")
    count = int(length // LEVEL_STEP) + 1
    ground = fetch_ground(line, [mapped.position(s0 + i * LEVEL_STEP) for i in range(count)], refresh)
    rail = rail_level(ground, [kind_at(i * LEVEL_STEP) for i in range(count)],
                      spec.get("depth", TUNNEL_DEPTH), spec.get("smoothing", 150.0))

    def name(raw: str) -> str:
        return NAMES.get(raw, raw).replace(" - ", " – ").replace("’", "'")

    return {
        "format": 1,
        "id": line,
        "name": f"Ligne {line}",
        "colour": spec["colour"],
        "textColour": spec["text"],
        "service": spec["service"],
        "source": {
            "track": source,
            "stations": f"OpenStreetMap relation {spec['relation']}, © OpenStreetMap contributors (ODbL)",
            "ground": "IGN RGE ALTI (Licence Ouverte 2.0)",
            "date": route.get("osm3s", {}).get("timestamp_osm_base", "")[:10],
        },
        "length": round(length, 1),
        "stations": [{"name": name(stop["name"]), "at": round(s - s0, 1)} for stop, s in zip(stops, anchors)],
        "headingStep": HEADING_STEP,
        "heading": [round(math.degrees(h), 2) for h in heading],
        "levelStep": LEVEL_STEP,
        "ground": [round(z, 1) for z in ground],
        "rail": [round(z, 2) for z in rail],
        "openAir": [{"from": round(a, 1), "to": round(b, 1), "kind": v} for a, b, v in kinds if v != "tunnel"],
        "speedLimits": [{"from": round(a, 1), "to": round(b, 1), "kmh": v} for a, b, v in stretches(limit_of) if v is not None],
    }


def report(data: dict) -> None:
    stations = data["stations"]
    gaps = [b["at"] - a["at"] for a, b in zip(stations, stations[1:])]
    step = data["headingStep"]
    turns = [abs(math.radians(b - a)) / step for a, b in zip(data["heading"], data["heading"][1:])]
    tightest = 1 / max(turns) if max(turns) > 0 else math.inf
    rail = data["rail"]
    grades = [(b - a) / data["levelStep"] for a, b in zip(rail, rail[1:])]
    depth = [g - r for g, r in zip(data["ground"], rail)]
    print(f"{data['name']}: {len(stations)} stations over {data['length'] / 1000:.2f} km "
          f"({stations[0]['name']} → {stations[-1]['name']}), OpenStreetMap as of {data['source']['date']}")
    print(f"    track: {data['source']['track']}")
    print(f"    between stations: {min(gaps):.0f}–{max(gaps):.0f} m, mean {sum(gaps) / len(gaps):.0f} m")
    print(f"    curves: tightest radius {tightest:.0f} m; " + ", ".join(
        f"{sum(step for k in turns if k > 1 / r) / 1000:.2f} km under {r} m" for r in (100, 200, 400)))
    print(f"    rail level (estimate): {min(rail):.0f}–{max(rail):.0f} m, steepest {max(abs(g) for g in grades) * 100:.1f} %, "
          f"{min(depth):.0f}–{max(depth):.0f} m below the ground")
    for kind in ("viaduct", "surface"):
        parts = [p for p in data["openAir"] if p["kind"] == kind]
        if parts:
            total = sum(p["to"] - p["from"] for p in parts)
            where = ", ".join(f"{p['from']:.0f}–{p['to']:.0f}" for p in parts)
            print(f"    {kind}: {total / 1000:.2f} km ({where})")
    if data["speedLimits"]:
        covered = sum(p["to"] - p["from"] for p in data["speedLimits"])
        print(f"    limits in OpenStreetMap over {covered / 1000:.2f} km, {min(p['kmh'] for p in data['speedLimits'])}–"
              f"{max(p['kmh'] for p in data['speedLimits'])} km/h")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("lines", nargs="*", help="lines to import (default: all)")
    parser.add_argument("--refresh", action="store_true", help="download again instead of using the cache")
    parser.add_argument("--report", action="store_true", help="print what was found and write nothing")
    args = parser.parse_args()

    for line in args.lines or list(LINES):
        if line not in LINES:
            raise SystemExit(f"unknown line {line}: choose from {', '.join(LINES)}")
        data = build(line, args.refresh)
        report(data)
        if not args.report:
            OUTPUT.mkdir(parents=True, exist_ok=True)
            path = OUTPUT / f"ligne-{line}.json"
            path.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
            print(f"    wrote {path.relative_to(ROOT)} ({path.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
