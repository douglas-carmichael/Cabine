//
//  Signalling.swift
//  Cabine
//
//  Fixed-block, three-aspect signalling. Each direction has its own chain of signals: one protecting
//  every platform, one starting signal at each platform end and intermediate block signals in between.
//

import Foundation

enum SignalAspect: Int, Sendable {
    case red, yellow, green
}

struct SignalSpec: Sendable {
    enum Kind: Sendable { case entry, exit, block }

    let index: Int
    let direction: Direction
    /// Distance along the direction of travel.
    let position: Double
    let kind: Kind
    let name: String
}

extension Line {
    /// Where the nose of a train rests when it is stopped correctly at a platform.
    func stopPosition(_ station: Station, _ direction: Direction) -> Double {
        platform(station, direction).upperBound - 2.5
    }

    /// Slope along the direction of travel (rise over run).
    func grade(u: Double, direction: Direction) -> Double {
        alignment.grade(at: chainage(u, direction)) * (direction == .forward ? 1 : -1)
    }

    /// Curvature of the track (1/m, either sign) at a distance travelled.
    func curvature(u: Double, direction: Direction) -> Double {
        alignment.curvature(at: chainage(u, direction))
    }

    /// Lowest permanent limit under a train whose nose is at `u`.
    func speedLimit(head u: Double, direction: Direction, length: Double = TrainSpec.length) -> Double {
        let a = chainage(u, direction), b = chainage(u - length, direction)
        let lo = min(a, b), hi = max(a, b)
        var limit = lineSpeed
        for zone in speedZones where zone.end >= lo && zone.start <= hi { limit = min(limit, zone.limit) }
        return limit
    }

    /// Speed zones expressed along a direction of travel: (entry, exit, limit).
    func zones(in direction: Direction) -> [(entry: Double, exit: Double, limit: Double)] {
        let mapped = speedZones.map { zone -> (entry: Double, exit: Double, limit: Double) in
            direction == .forward ? (zone.start, zone.end, zone.limit) : (length - zone.end, length - zone.start, zone.limit)
        }
        return mapped.sorted { $0.entry < $1.entry }
    }

    /// Lower limits that begin ahead of the nose within `range` metres.
    func restrictions(ahead u: Double, direction: Direction, range: Double = 400) -> [(distance: Double, limit: Double)] {
        zones(in: direction).compactMap { zone in
            zone.entry > u && zone.entry - u < range ? (zone.entry - u, zone.limit) : nil
        }
    }

    func makeSignals(_ direction: Direction) -> [SignalSpec] {
        let ordered = stations(in: direction)
        var positions: [(Double, SignalSpec.Kind)] = []
        for (k, station) in ordered.enumerated() {
            let p = platform(station, direction)
            positions.append((p.lowerBound - 14, .entry))
            positions.append((p.upperBound + 6, .exit))
            if k + 1 < ordered.count {
                let nextEntry = platform(ordered[k + 1], direction).lowerBound - 14
                let from = p.upperBound + 6
                let gap = nextEntry - from
                let count = max(0, Int((gap / 250).rounded(.up)) - 1)
                for i in 0..<count {
                    positions.append((from + gap * Double(i + 1) / Double(count + 1), .block))
                }
            }
        }
        positions.sort { $0.0 < $1.0 }
        let prefix = direction == .forward ? "A" : "B"
        return positions.enumerated().map { i, item in
            SignalSpec(index: i, direction: direction, position: item.0, kind: item.1, name: String(format: "%@ %02d", prefix, i + 1))
        }
    }
}

struct Signalling: Sendable {
    static let overlap = 12.0

    let specs: [SignalSpec]
    private(set) var aspects: [SignalAspect]

    init(line: Line, direction: Direction) {
        specs = line.makeSignals(direction)
        aspects = [SignalAspect](repeating: .green, count: specs.count)
    }

    /// Recomputes every aspect from the track occupied by trains (tail...head in travel distance).
    mutating func update(occupied: [ClosedRange<Double>]) {
        let n = specs.count
        for i in 0..<n {
            let start = specs[i].position
            let end = i + 1 < n ? specs[i + 1].position + Signalling.overlap : Double.infinity
            var red = false
            for train in occupied where train.upperBound > start && train.lowerBound < end {
                red = true
                break
            }
            aspects[i] = red ? .red : .green
        }
        for i in 0..<n where aspects[i] == .green && i + 1 < n && aspects[i + 1] == .red {
            aspects[i] = .yellow
        }
    }

    /// Index of the first signal beyond `u`.
    func index(after u: Double) -> Int? {
        var lo = 0, hi = specs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if specs[mid].position <= u { lo = mid + 1 } else { hi = mid }
        }
        return lo < specs.count ? lo : nil
    }

    func next(after u: Double) -> (spec: SignalSpec, aspect: SignalAspect)? {
        guard let i = index(after: u) else { return nil }
        return (specs[i], aspects[i])
    }
}
