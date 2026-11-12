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
    /// For a train a control centre places: the metres still to make up to where it was last said to be,
    /// and how far open its doors were last said to be.
    var slip = 0.0
    var target = 0.0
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
    /// The last picture of a control centre's that the trains were taken from.
    private var followed = -1
    /// Seconds between departures from the origin terminus (nil = no new trains).
    var headway: Double?

    /// A station stop: how long the doors stay open, and at the terminus; the seconds they take to open and
    /// to close; and the pause, doors closing, before the train moves off.
    static let dwell = 17.0...27.0
    static let terminusDwell = 30.0
    static let doorsOpening = 2.2
    static let doorsClosing = 2.4
    static let departing = 4.2
    /// How far short of the end of the line a train that has finished its run comes to rest, m.
    static let endBuffer = 28.0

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

    /// In place of driving trains of its own: takes them from the picture a real control centre sends of
    /// this track (Centre.swift). The picture comes five times a second, so each train is carried on between
    /// two of them at the speed it was said to have, and what it turns out to be out by when the next picture
    /// comes is made up over a moment, so that it does not jump.
    /// - Parameters:
    ///   - picture: the trains of this track, as last told: nil when there is no picture worth acting on.
    ///   - serial: which picture that is: a new number each time one comes.
    ///   - age: seconds since it came.
    mutating func follow(_ picture: [PCCWire.Picture.Train]?, serial: Int, age: Double, dt: Double, line: Line,
                         others: [ClosedRange<Double>] = [], controlled: [Bool] = []) {
        if let picture, serial != followed {
            followed = serial
            var told: [TrafficTrain] = []
            for train in picture where train.phase != "tail" {
                let speed = max(train.speedMS ?? 0, 0)
                let place = train.uM + speed * age
                var mine = trains.first { $0.id == train.rame } ?? TrafficTrain(id: train.rame, body: TrainBody(position: place), stationIndex: 0)
                // A train that is suddenly somewhere else has come out of the tail, or is new: it is put there.
                let off = place - mine.body.position
                if abs(off) > 30 {
                    mine.body.position = place
                    mine.slip = 0
                } else {
                    mine.slip = off
                }
                mine.body.speed = speed
                mine.body.acceleration = train.accelerationMS2 ?? 0
                switch train.phase {
                case "dwelling", "held": mine.phase = .dwelling
                case "departing": mine.phase = .departing
                default: mine.phase = .running
                }
                mine.timer = mine.phase == .dwelling ? 10 : 0
                mine.stationIndex = train.station ?? stops.firstIndex { $0 > place - 3 } ?? max(stops.count - 1, 0)
                mine.target = min(max(train.doors ?? 0, 0), 1)
                told.append(mine)
            }
            trains = told
        } else if picture == nil {
            trains.removeAll()
            followed = -1
        }
        for i in trains.indices {
            var train = trains[i]
            if train.phase == .running {
                train.body.speed = max(0, train.body.speed + train.body.acceleration * dt)
                train.body.position += train.body.speed * dt
            } else {
                train.body.speed = 0
            }
            let made = train.slip * min(1, dt * 6)
            train.body.position += made
            train.slip -= made
            // The doors move at their own pace towards where they were said to be.
            train.doors += min(max(train.target - train.doors, -dt / Traffic.doorsClosing), dt / Traffic.doorsOpening)
            trains[i] = train
        }
        signalling.update(occupied: occupied + others, controlled: [Bool](repeating: true, count: trains.count) + controlled)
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

        let endOfLine = line.length - Traffic.endBuffer
        for i in trains.indices {
            var train = trains[i]
            switch train.phase {
            case .dwelling:
                train.doors = min(1, train.doors + dt / Traffic.doorsOpening)
                train.timer -= dt
                if train.timer <= 0 {
                    train.phase = .departing
                    train.timer = Traffic.departing
                }
            case .departing:
                train.doors = max(0, train.doors - dt / Traffic.doorsClosing)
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
                        var dwell = Double(random.range(Float(Traffic.dwell.lowerBound), Float(Traffic.dwell.upperBound)))
                        if random.chance(0.14) { dwell += Double(random.range(15, 32)) }     // held at the platform
                        train.timer = last ? Traffic.terminusDwell : dwell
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
