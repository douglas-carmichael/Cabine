//
//  Traffic.swift
//  Cabine
//
//  The other trains on the line. Each one is driven by the automatic driver, stops at every station and
//  occasionally dawdles. They run under CBTC, in moving block (CBTC.swift): each is given leave to run as
//  far as a margin short of the train ahead, whatever the lineside signals would show, so that the player
//  may come up close behind one of them.
//

import Foundation

struct TrafficTrain: Sendable, Identifiable {
    enum Phase: Sendable { case running, dwelling, departing, leaving }

    let id: Int
    var body: TrainBody
    var phase: Phase = .running
    /// Index (in travel order) of the next station to serve.
    var stationIndex: Int
    var timer: Double = 0
    /// 0 closed … 1 open
    var doors: Double = 0
}

struct Traffic: Sendable {
    let direction: Direction
    let stations: [Station]
    let stops: [Double]
    private(set) var signalling: Signalling
    private(set) var trains: [TrafficTrain] = []
    private var nextID = 1
    private var random: SeededRandom
    private var spawnTimer: Double
    /// Seconds between departures from the origin terminus (nil = no new trains).
    var headway: Double?

    init(line: Line, direction: Direction, seed: UInt64, headway: Double? = nil) {
        self.direction = direction
        stations = line.stations(in: direction)
        stops = stations.map { line.stopPosition($0, direction) }
        signalling = Signalling(line: line, direction: direction)
        random = SeededRandom(seed)
        self.headway = headway
        spawnTimer = headway ?? 0
    }

    /// Places a train standing at a platform, part-way through its station stop.
    mutating func addTrain(atStation index: Int, dwell: Double) {
        guard stops.indices.contains(index) else { return }
        var train = TrafficTrain(id: nextID, body: TrainBody(position: stops[index]), stationIndex: index)
        train.phase = .dwelling
        train.timer = dwell
        train.doors = 1
        trains.append(train)
        nextID += 1
    }

    var occupied: [ClosedRange<Double>] {
        trains.map { $0.body.tail...$0.body.position }
    }

    /// Keeps the train nearest ahead of `u` at the platform it stands at for `seconds` longer (for tests).
    mutating func hold(after u: Double, for seconds: Double) {
        guard let i = trains.indices.filter({ trains[$0].body.tail > u }).min(by: { trains[$0].body.tail < trains[$1].body.tail }),
              trains[i].phase == .dwelling else { return }
        trains[i].timer += seconds
    }

    /// - Parameters:
    ///   - others: track occupied by trains that are not this traffic's own: the driver's.
    ///   - controlled: whether each of those holds a movement authority.
    mutating func step(dt: Double, line: Line, others: [ClosedRange<Double>] = [], controlled: [Bool] = []) {
        signalling.update(occupied: occupied + others, controlled: [Bool](repeating: true, count: trains.count) + controlled)

        if let headway {
            spawnTimer -= dt
            // A new train appears at the origin platform when it is free.
            if spawnTimer <= 0 {
                let clear = !trains.contains { $0.body.tail < stops[0] + 60 }
                if clear {
                    addTrain(atStation: 0, dwell: 20)
                    spawnTimer = headway * Double(random.range(0.9, 1.15))
                }
            }
        }

        let endOfLine = line.length - 28
        for i in trains.indices {
            var train = trains[i]
            switch train.phase {
            case .dwelling:
                train.doors = min(1, train.doors + dt / 2.2)
                train.timer -= dt
                if train.timer <= 0 {
                    train.phase = .departing
                    train.timer = 4.2
                }
            case .departing:
                train.doors = max(0, train.doors - dt / 2.4)
                train.timer -= dt
                if train.timer <= 0 && train.doors <= 0 {
                    train.stationIndex += 1
                    train.phase = train.stationIndex >= stops.count ? .leaving : .running
                }
            case .running, .leaving:
                let u = train.body.position
                var stopAt = train.phase == .leaving ? endOfLine : stops[train.stationIndex]
                // The movement authority: as far as a margin short of the rear of the train ahead, where the
                // automatic driver stops a little short of its end.
                for other in others where other.lowerBound > u { stopAt = min(stopAt, other.lowerBound - CBTC.safetyMargin - CBTC.stoppingShort) }
                for (j, other) in trains.enumerated() where j != i && other.body.tail > u {
                    stopAt = min(stopAt, other.body.tail - CBTC.safetyMargin - CBTC.stoppingShort)
                }

                let command = line.automaticCommand(speed: train.body.speed, at: u, direction: direction, stopAt: stopAt)
                let dir = direction
                train.body.step(dt: dt, command: command, emergencyBrake: false, grade: { line.grade(u: $0, direction: dir) },
                                curvature: { line.curvature(u: $0, direction: dir) })

                if train.body.isStopped {
                    if train.phase == .running && abs(train.body.position - stops[train.stationIndex]) < 1.5 {
                        train.phase = .dwelling
                        let last = train.stationIndex == stops.count - 1
                        var dwell = Double(random.range(17, 27))
                        if random.chance(0.14) { dwell += Double(random.range(15, 32)) }     // held at the platform
                        train.timer = last ? 30 : dwell
                    } else if train.phase == .leaving && train.body.position > endOfLine - 2 {
                        train.timer = -1        // marks the train for removal
                    }
                }
            }
            trains[i] = train
        }
        trains.removeAll { $0.phase == .leaving && $0.timer < 0 }
    }
}
