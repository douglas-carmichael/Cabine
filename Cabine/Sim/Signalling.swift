//
//  Signalling.swift
//  Cabine
//
//  Fixed-block, three-aspect signalling. Each direction has its own chain of signals: one protecting
//  every platform, one starting signal at each platform end and intermediate block signals in between.
//
//  It is what the trains fall back on. A train that holds a movement authority runs on that, in moving
//  block (CBTC.swift), and the signals it comes to are cancelled for it: dark, with a lit cross. A train
//  without one runs on the signals, which are lit for it.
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
        platform(station, direction).upperBound - Line.stopSetback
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

    /// Limits that the tail of a train whose nose is at `u` has run clear of within the last `range` metres,
    /// with how far it has run since.
    func released(behind u: Double, direction: Direction, length: Double = TrainSpec.length, range: Double = 250) -> [(distance: Double, limit: Double)] {
        let tail = u - length
        return zones(in: direction).compactMap { zone in
            zone.exit < tail && tail - zone.exit < range ? (tail - zone.exit, zone.limit) : nil
        }
    }

    /// What the automatic driver asks of a train whose nose is at `u`, running at `speed` m/s, which is to
    /// come to rest at `stopAt` (a distance travelled) if that is given: +1 full power … -1 full braking.
    func automaticCommand(speed: Double, at u: Double, direction: Direction, stopAt: Double?) -> Double {
        // The gradient that acts on the train is the one under the whole of it, car by car, as the train's
        // own motion has it: a change of gradient comes on a train 75 m long over that length, and what
        // the driver does about it comes on as gradually.
        var slope = 0.0
        for car in 0..<TrainSpec.carCount {
            slope += grade(u: u - (Double(car) + 0.5) * TrainSpec.carLength, direction: direction)
        }
        // It looks far enough ahead to see a lower limit before it would have to hold its speed for it.
        return AutoDriver.command(speed: speed, limit: speedLimit(head: u, direction: direction),
                                  restrictions: restrictions(ahead: u, direction: direction, range: 600),
                                  released: released(behind: u, direction: direction),
                                  stopDistance: stopAt.map { $0 - u },
                                  grade: slope / Double(TrainSpec.carCount))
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
    /// True for a signal that is cancelled: the train that will come to it next holds a movement authority,
    /// and does not need it.
    private(set) var cancelled: [Bool]

    init(line: Line, direction: Direction) {
        specs = line.makeSignals(direction)
        aspects = [SignalAspect](repeating: .green, count: specs.count)
        cancelled = [Bool](repeating: false, count: specs.count)
    }

    /// Recomputes every aspect from the track occupied by trains (tail...head in travel distance), and
    /// which signals are cancelled from which of those trains hold a movement authority (`controlled`, one
    /// for each of `occupied`; a train not spoken for holds none).
    mutating func update(occupied: [ClosedRange<Double>], controlled: [Bool] = []) {
        let n = specs.count
        // A signal is for the train that will reach it next: the one whose nose is nearest behind it.
        for i in 0..<n {
            var nearest = -Double.infinity
            var held = false
            for (k, train) in occupied.enumerated() where train.upperBound <= specs[i].position && train.upperBound > nearest {
                nearest = train.upperBound
                held = k < controlled.count && controlled[k]
            }
            cancelled[i] = held
        }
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
