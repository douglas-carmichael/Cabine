//
//  Line.swift
//  Cabine
//
//  A line: its alignment, stations and speed limits. Either the invented "Ligne 21", eleven stations between
//  Porte du Levant and Porte du Couchant on gentle humps (trains roll downhill out of a platform and climb
//  into the next one, as on many classic metro lines), or a real line of the Paris Métro, whose stations,
//  curves and levels come from a data file (see LineCatalog).
//

import Foundation
import simd

enum VaultStyle: Sendable {
    case tiled          // white bevelled tile over the whole vault
    case painted        // tiled walls, painted vault
}

struct StationTheme: Sendable {
    var accent: Vec3            // seats, poster frames, plinth
    var tileTint: Vec3
    var vault: VaultStyle
    var lightTemperature: Float // Kelvin
    var accentHex: UInt32
}

struct Station: Sendable, Identifiable {
    static let boxLength = 82.0         // length of the station vault / platforms
    static let throat = 30.0            // straight, level approach on both sides
    /// The way out of a platform opens this far from the end a train comes in by: the same on both sides.
    static let wayOut = 27.6

    let id: Int
    let name: String
    let center: Double
    let theme: StationTheme

    var start: Double { center - Station.boxLength / 2 }
    var end: Double { center + Station.boxLength / 2 }
}

/// Permanent speed restriction on a stretch of the centre line (applies to both directions).
struct SpeedZone: Sendable {
    let start: Double
    let end: Double
    let limit: Double       // m/s
}

final class Line: Sendable {
    static let trackOffset = 1.5                    // metres from the tunnel centre line to each track
    /// The MP 89 CC's top speed in service, and so the line speed wherever it runs.
    static let trainSpeed = 70.0 / 3.6
    /// Tail tracks beyond the platforms of each terminus.
    static let tail = 170.0
    /// How far before the end of its platform the nose of a train comes to rest.
    static let stopSetback = 2.5

    let id: String
    /// The figure on the line's roundel.
    let designation: String
    /// The roundel's colour, and the colour of the figure on it.
    let colour: UInt32
    let textColour: UInt32
    /// False for the invented Ligne 21.
    let isReal: Bool
    /// Years the MP 89 CC has worked the line; empty if it never has.
    let service: String
    /// Metres of the real line in the open air, which the game draws in tunnel like the rest.
    let openAir: Double
    let lineSpeed: Double
    let alignment: Alignment
    let stations: [Station]
    let speedZones: [SpeedZone]
    /// Chainages at which the line is fed. Nobody publishes where the real substations are: these are an
    /// estimate, about as far apart as the RATP's.
    let substations: [Double]

    var length: Double { alignment.length }
    var firstTerminus: Station { stations[0] }
    var lastTerminus: Station { stations[stations.count - 1] }

    var summary: LineSummary {
        LineSummary(id: id, designation: designation, colour: colour, textColour: textColour,
                    firstTerminus: firstTerminus.name, lastTerminus: lastTerminus.name, stationCount: stations.count,
                    length: lastTerminus.center - firstTerminus.center, isReal: isReal, service: service, openAir: openAir)
    }

    /// - Parameters:
    ///   - comfort: the sideways acceleration (m/s²) a curve may give at its speed limit.
    ///   - limits: speed limits known from elsewhere, which apply as well as those of the curves.
    init(id: String, designation: String, colour: UInt32, textColour: UInt32, isReal: Bool, service: String = "",
         openAir: Double = 0, lineSpeed: Double = Line.trainSpeed, comfort: Double = 0.9, limits: [SpeedZone] = [],
         alignment: Alignment, stations: [Station]) {
        self.id = id
        self.designation = designation
        self.colour = colour
        self.textColour = textColour
        self.isReal = isReal
        self.service = service
        self.openAir = openAir
        self.lineSpeed = lineSpeed
        self.alignment = alignment
        self.stations = stations
        let curves = Line.computeSpeedZones(alignment, lineSpeed: lineSpeed, comfort: comfort)
        self.speedZones = limits.isEmpty ? curves : Line.merge(curves + limits, lineSpeed: lineSpeed, length: alignment.length)
        self.substations = isReal ? Line.spreadSubstations(stations) : stations.enumerated().filter { $0.offset % 3 == 0 }.map(\.element.center)
    }

    /// A substation at the first station, then at each station 1.5 km or more beyond the last one, with more
    /// between stations wherever that would still leave over 2.5 km unfed.
    private static func spreadSubstations(_ stations: [Station]) -> [Double] {
        var feeds: [Double] = []
        for (i, station) in stations.enumerated() {
            guard let last = feeds.last else { feeds.append(station.center); continue }
            let gap = station.center - last
            if gap >= 1_500 || i == stations.count - 1 && gap >= 900 {
                let extra = Int(gap / 2_500)
                for k in 0..<extra { feeds.append(last + gap * Double(k + 1) / Double(extra + 1)) }
                feeds.append(station.center)
            }
        }
        return feeds
    }

    /// The invented line.
    static func ligne21() -> Line {
        var route = RouteBuilder()
        route.straight(tail)                // eastern tail tracks
        route.station()                     // 0  Porte du Levant

        route.grade(-3.0); route.straight(40); route.right(280, 32); route.straight(110)
        route.grade(2.8); route.straight(130); route.grade(0); route.straight(20)
        route.station()                     // 1  Rue des Tanneurs

        route.grade(-2.0); route.straight(80); route.left(200, 48); route.straight(60); route.right(350, 20)
        route.grade(0); route.straight(100); route.grade(2.2); route.straight(90); route.grade(0); route.straight(20)
        route.station()                     // 2  Place de l'Horloge

        route.grade(-3.5); route.straight(70); route.grade(0); route.straight(110); route.left(160, 30)
        route.grade(3.5); route.straight(120); route.grade(0); route.straight(40)
        route.station()                     // 3  Jardin d'Hiver

        route.grade(-2.5); route.straight(150); route.right(600, 12); route.straight(200)
        route.grade(0); route.straight(100); route.left(500, 14); route.grade(2.5); route.straight(110)
        route.grade(0); route.straight(30)
        route.station()                     // 4  Pont aux Cygnes

        route.grade(-1.5); route.straight(50); route.right(120, 62); route.straight(40); route.left(140, 40)
        route.grade(1.5); route.straight(120); route.grade(0); route.straight(25)
        route.station()                     // 5  Halle aux Blés

        route.grade(-3.0); route.straight(120); route.grade(0); route.left(260, 36); route.straight(100)
        route.grade(3.0); route.straight(140); route.grade(0); route.straight(30)
        route.station()                     // 6  Carrefour Saint-Aubin

        route.grade(-2.0); route.straight(100); route.right(180, 55); route.straight(80)
        route.grade(1.0); route.right(400, 18); route.straight(120); route.grade(2.5); route.straight(70)
        route.grade(0); route.straight(30)
        route.station()                     // 7  Passage des Lanternes

        route.grade(-3.8); route.straight(90); route.grade(0); route.straight(40); route.left(220, 25)
        route.grade(3.8); route.straight(110); route.grade(0); route.straight(40)
        route.station()                     // 8  Cour des Messageries

        route.grade(-2.0); route.straight(140); route.left(320, 40); route.straight(100)
        route.grade(0); route.right(450, 15); route.grade(2.0); route.straight(120); route.grade(0); route.straight(40)
        route.station()                     // 9  Les Trois Moulins

        route.grade(-2.5); route.straight(80); route.right(150, 50); route.straight(60); route.left(300, 22)
        route.grade(2.5); route.straight(110); route.grade(0); route.straight(30)
        route.station()                     // 10 Porte du Couchant
        route.straight(tail)                // western tail tracks

        let alignment = Alignment(pieces: route.pieces)

        let names = ["Porte du Levant", "Rue des Tanneurs", "Place de l'Horloge", "Jardin d'Hiver", "Pont aux Cygnes",
                     "Halle aux Blés", "Carrefour Saint-Aubin", "Passage des Lanternes", "Cour des Messageries",
                     "Les Trois Moulins", "Porte du Couchant"]
        let accents: [UInt32] = [0xE4572E, 0xC98B3A, 0x1F4E9E, 0x2E8B57, 0x2A9DB5, 0xD9A404,
                                 0x7B4FA6, 0xE07B1A, 0xA63A2B, 0x7A8B2F, 0xC2417A]
        let temperatures: [Float] = [4300, 3400, 4800, 4200, 5200, 3300, 4500, 3000, 3600, 4300, 4300]
        var stations: [Station] = []
        for (i, center) in route.stationCenters.enumerated() {
            let warm = temperatures[i] < 3700
            let theme = StationTheme(accent: srgb(accents[i]),
                                     tileTint: warm ? Vec3(1.0, 0.97, 0.90) : Vec3(1, 1, 1),
                                     vault: i % 3 == 1 ? .painted : .tiled,
                                     lightTemperature: temperatures[i],
                                     accentHex: accents[i])
            stations.append(Station(id: i, name: names[i], center: center, theme: theme))
        }
        return Line(id: LineCatalog.fictional, designation: "21", colour: 0xE4572E, textColour: 0xFFFFFF, isReal: false,
                    alignment: alignment, stations: stations)
    }

    /// Curve speed restrictions from lateral comfort, rounded down to 5 km/h. Ligne 21's track is laid flat and
    /// allows about 0.9 m/s² sideways; the real lines are canted, and their own limits work out at about 1.7.
    private static func computeSpeedZones(_ alignment: Alignment, lineSpeed: Double, comfort: Double) -> [SpeedZone] {
        var zones: [SpeedZone] = []
        var zoneStart: Double? = nil
        var peak = 0.0
        let threshold = comfort / (lineSpeed * lineSpeed)      // curvature above which the line speed is too fast
        var s = 0.0
        while s <= alignment.length {
            let k = abs(alignment.curvature(at: s))
            if k > threshold {
                if zoneStart == nil { zoneStart = s; peak = 0 }
                peak = max(peak, k)
            } else if let start = zoneStart {
                let v = sqrt(comfort / peak)
                let kmh = floor(v * 3.6 / 5) * 5
                zones.append(SpeedZone(start: start - 5, end: s + 5, limit: kmh / 3.6))
                zoneStart = nil
            }
            s += 1
        }
        return zones
    }

    /// Limits that overlap, as zones that do not: each with the lowest limit that applies along it. A sliver
    /// between two zones, with a limit between theirs, joins the slower of the two.
    private static func merge(_ zones: [SpeedZone], lineSpeed: Double, length: Double) -> [SpeedZone] {
        let count = Int(length.rounded(.up)) + 1
        var limit = [Double](repeating: lineSpeed, count: count)
        for zone in zones where zone.limit < lineSpeed {
            let lo = max(0, Int(zone.start.rounded())), hi = min(count, Int(zone.end.rounded()))
            if lo < hi { for i in lo..<hi { limit[i] = min(limit[i], zone.limit) } }
        }
        var runs: [(start: Int, end: Int, limit: Double)] = []
        var start = 0
        for i in 1...count where i == count || limit[i] != limit[start] {
            runs.append((start, i, limit[start]))
            start = i
        }
        for i in runs.indices where i > 0 && i + 1 < runs.count && runs[i].end - runs[i].start < 30 {
            let lower = min(runs[i - 1].limit, runs[i + 1].limit), higher = max(runs[i - 1].limit, runs[i + 1].limit)
            if runs[i].limit > lower && runs[i].limit <= higher { runs[i].limit = lower }
        }
        var merged: [SpeedZone] = []
        for run in runs where run.limit < lineSpeed {
            if let last = merged.last, last.limit == run.limit, last.end == Double(run.start) {
                merged[merged.count - 1] = SpeedZone(start: last.start, end: Double(run.end), limit: run.limit)
            } else {
                merged.append(SpeedZone(start: Double(run.start), end: Double(run.end), limit: run.limit))
            }
        }
        return merged
    }

    func station(containing s: Double, margin: Double = 0) -> Station? {
        stations.first { s >= $0.start - margin && s <= $0.end + margin }
    }

    /// Permanent speed limit at a centre-line chainage, ignoring train length.
    func speedLimit(at s: Double) -> Double {
        var limit = lineSpeed
        for zone in speedZones where s >= zone.start && s <= zone.end { limit = min(limit, zone.limit) }
        return limit
    }
}

private struct RouteBuilder {
    var pieces: [AlignmentPiece] = []
    var stationCenters: [Double] = []
    private var currentGrade = 0.0
    private var cursor = 0.0

    mutating func grade(_ percent: Double) { currentGrade = percent / 100 }

    mutating func straight(_ length: Double) {
        pieces.append(AlignmentPiece(length: length, curvature: 0, grade: currentGrade))
        cursor += length
    }

    mutating func right(_ radius: Double, _ degrees: Double) {
        let length = radius * degrees * .pi / 180
        pieces.append(AlignmentPiece(length: length, curvature: 1 / radius, grade: currentGrade))
        cursor += length
    }

    mutating func left(_ radius: Double, _ degrees: Double) {
        let length = radius * degrees * .pi / 180
        pieces.append(AlignmentPiece(length: length, curvature: -1 / radius, grade: currentGrade))
        cursor += length
    }

    /// Level, straight platform with a level throat on each side.
    mutating func station() {
        currentGrade = 0
        straight(Station.throat)
        stationCenters.append(cursor + Station.boxLength / 2)
        straight(Station.boxLength)
        straight(Station.throat)
    }
}

// MARK: - Directions of travel

/// Trains run on the right. `forward` is the direction of increasing chainage, from the line's first station
/// to its last (Levant → Couchant on Ligne 21); `reverse` is the way back.
enum Direction: Int, Sendable, CaseIterable, Identifiable {
    case forward = 0
    case reverse = 1

    var id: Int { rawValue }
    var opposite: Direction { self == .forward ? .reverse : .forward }
}

extension Line {
    /// Converts between centre-line chainage and distance travelled along a direction (the mapping is its own inverse).
    @inline(__always) func chainage(_ u: Double, _ direction: Direction) -> Double {
        direction == .forward ? u : length - u
    }

    /// Frame on the running track for a train heading in `direction`, `u` metres into its journey.
    /// The origin is on the track centre at rail level; `tangent` points in the direction of travel.
    func trackFrame(u: Double, direction: Direction) -> TrackFrame {
        var f = alignment.frame(at: chainage(u, direction))
        if direction == .reverse { f = f.reversed }
        f.position = f.point(x: Line.trackOffset, y: 0)
        return f
    }

    /// Stations in the order a train travelling in `direction` meets them.
    func stations(in direction: Direction) -> [Station] {
        direction == .forward ? stations : stations.reversed()
    }

    func terminus(for direction: Direction) -> Station {
        direction == .forward ? lastTerminus : firstTerminus
    }

    /// Travel-distance interval covered by a station's platform for the given direction.
    func platform(_ station: Station, _ direction: Direction) -> ClosedRange<Double> {
        direction == .forward ? station.start...station.end : (length - station.end)...(length - station.start)
    }
}
