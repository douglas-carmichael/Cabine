//
//  Line.swift
//  Cabine
//
//  The fictional "Ligne 21": eleven stations between Porte du Levant and Porte du Couchant.
//  Stations sit on gentle humps (trains roll downhill out of a platform and climb into the next one),
//  as on many classic metro lines.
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
    static let lineSpeed = 70.0 / 3.6
    static let designation = "21"

    let alignment: Alignment
    let stations: [Station]
    let speedZones: [SpeedZone]

    var length: Double { alignment.length }
    var eastTerminus: Station { stations[0] }
    var westTerminus: Station { stations[stations.count - 1] }

    init() {
        var route = RouteBuilder()
        route.straight(170)                 // eastern tail tracks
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
        route.straight(170)                 // western tail tracks

        let alignment = Alignment(pieces: route.pieces)
        self.alignment = alignment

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
        self.stations = stations
        self.speedZones = Line.computeSpeedZones(alignment)
    }

    /// Curve speed restrictions from lateral comfort (about 0.9 m/s² uncompensated), rounded down to 5 km/h.
    private static func computeSpeedZones(_ alignment: Alignment) -> [SpeedZone] {
        let comfort = 0.9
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

    func station(containing s: Double, margin: Double = 0) -> Station? {
        stations.first { s >= $0.start - margin && s <= $0.end + margin }
    }

    /// Permanent speed limit at a centre-line chainage, ignoring train length.
    func speedLimit(at s: Double) -> Double {
        var limit = Line.lineSpeed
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

/// Trains run on the right. "West" is the direction of increasing chainage (Levant → Couchant).
enum Direction: Int, Sendable, CaseIterable, Identifiable {
    case west = 0
    case east = 1

    var id: Int { rawValue }
    var opposite: Direction { self == .west ? .east : .west }
}

extension Line {
    /// Converts between centre-line chainage and distance travelled along a direction (the mapping is its own inverse).
    @inline(__always) func chainage(_ u: Double, _ direction: Direction) -> Double {
        direction == .west ? u : length - u
    }

    /// Frame on the running track for a train heading in `direction`, `u` metres into its journey.
    /// The origin is on the track centre at rail level; `tangent` points in the direction of travel.
    func trackFrame(u: Double, direction: Direction) -> TrackFrame {
        var f = alignment.frame(at: chainage(u, direction))
        if direction == .east { f = f.reversed }
        f.position = f.point(x: Line.trackOffset, y: 0)
        return f
    }

    /// Stations in the order a train travelling in `direction` meets them.
    func stations(in direction: Direction) -> [Station] {
        direction == .west ? stations : stations.reversed()
    }

    func terminus(for direction: Direction) -> Station {
        direction == .west ? westTerminus : eastTerminus
    }

    /// Travel-distance interval covered by a station's platform for the given direction.
    func platform(_ station: Station, _ direction: Direction) -> ClosedRange<Double> {
        direction == .west ? station.start...station.end : (length - station.end)...(length - station.start)
    }
}
