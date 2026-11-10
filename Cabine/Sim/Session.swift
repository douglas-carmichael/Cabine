//
//  Session.swift
//  Cabine
//
//  One service run: the player's train, the rules it operates under (door interlocks, speed supervision,
//  signals, vigilance), the timetable, passengers and scoring.
//

import Foundation

enum Difficulty: Int, CaseIterable, Identifiable, Sendable {
    /// No automatic brake applications, and unsafe door openings are blocked; mistakes still cost points.
    case relaxed
    /// Speed supervision and signal protection apply the emergency brake.
    case standard
    /// Standard plus the driver vigilance device and a tighter timetable.
    case expert

    var id: Int { rawValue }
}

enum DoorSide: Sendable { case left, right }

enum DoorPhase: Sendable { case closed, opening, open, warning, closing }

struct DoorState: Sendable {
    var phase: DoorPhase = .closed
    var side: DoorSide = .right
    /// 0 closed … 1 fully open
    var progress: Double = 0
    var timer: Double = 0

    var isClosed: Bool { phase == .closed }
}

enum SoundCue: Sendable, Equatable {
    case doorBuzzer, doorOpen, doorClose, doorLocked
    case alarm, alarmStop, warningBeep, emergencyVent, brakeRelease
    case chime, departureBell
    case announce(String)
}

enum MessageStyle: Sendable { case info, success, warning, failure }

enum GameEvent: Sendable {
    case message(String, MessageStyle)
    case sound(SoundCue)
}

struct StopReport: Identifiable, Sendable {
    let id: Int
    let station: String
    /// Metres past (+) or short of (-) the mark.
    let stopError: Double
    /// Seconds late (+) or early (-) on arrival.
    let arrivalDelay: Double
    let accuracyPoints: Int
    let punctualityPoints: Int
    let comfortPoints: Int

    var total: Int { accuracyPoints + punctualityPoints + comfortPoints }
}

struct Penalty: Identifiable, Sendable {
    let id: Int
    let reason: String
    let points: Int
}

struct ScoreSheet: Sendable {
    var stops: [StopReport] = []
    var penalties: [Penalty] = []

    var total: Int { stops.reduce(0) { $0 + $1.total } - penalties.reduce(0) { $0 + $1.points } }
    var maximum: Int { stops.count * 300 }
}

/// Position of the CONDUITE selector on the desk.
enum DrivingMode: Int, Sendable, CaseIterable {
    /// CM, conduite manuelle: the driver drives.
    case manual
    /// PA, pilotage automatique: the train runs itself from one station to the next. The driver works the
    /// doors and gives each departure, as on lines that keep a driver in the cab.
    case semiAutomatic
    /// CA, conduite automatique: the train also works its own doors and departs on time, as on driverless lines.
    case automatic

    /// Legend engraved beside the selector and shown on the desk display.
    var code: String {
        switch self {
        case .manual: "CM"
        case .semiAutomatic: "PA"
        case .automatic: "CA"
        }
    }
}

/// What the driver is doing with the controls this step.
struct DriverInput: Sendable {
    var notch = 0
    /// -1 reverse, 0 neutral, +1 forward
    var reverser = 1
    var mode = DrivingMode.manual
    var emergency = false
    var horn = false
    var headlights = true
    var cabLight = false
    // Edges (true only on the step the button goes down)
    var vigilance = false
    var depart = false
    var openLeft = false
    var openRight = false
    var closeDoors = false
    /// Any deliberate control movement, used by the vigilance device.
    var activity = false
    /// The driver moved the traction and brake controller (true only on that step). While the automatic
    /// driver has the train it works the controller itself, so `notch` alone cannot say that the driver has
    /// taken hold of it.
    var controllerMoved = false
}

struct EmergencyCause: OptionSet, Sendable {
    let rawValue: Int
    static let driver = EmergencyCause(rawValue: 1)
    static let signal = EmergencyCause(rawValue: 2)
    static let overspeed = EmergencyCause(rawValue: 4)
    static let vigilance = EmergencyCause(rawValue: 8)
}

struct Session: Sendable {
    static let startClock = 8.0 * 3600 + 42 * 60        // 08:42:00
    static let scheduledDwell = 25.0
    static let platformTolerance = 3.5
    /// The selector must rest on CA this long before the train takes over, so turning it through CA does nothing.
    static let selectorSettle = 0.8
    /// Pause under CA between coming to rest at a platform and the doors opening.
    static let automaticDoorDelay = 0.8

    let direction: Direction
    let difficulty: Difficulty
    let stations: [Station]
    let stops: [Double]
    let platforms: [ClosedRange<Double>]

    private(set) var train: TrainBody
    private(set) var doors = DoorState()
    private(set) var traffic: Traffic
    private(set) var oncoming: Traffic
    private(set) var signalling: Signalling

    private(set) var elapsed = 0.0
    /// Index of the station the train is at, or will call at next.
    private(set) var stationIndex: Int
    /// True from the first door opening at a station until the train pulls away.
    private(set) var servingStation = false
    private(set) var arrived = false
    private var stoppedAtStation = false
    private(set) var timetable: [(arrival: Double, departure: Double)] = []
    private(set) var referenceSpeed: [Double] = []

    private(set) var passengers = 0
    private(set) var waiting: [Int] = []
    private(set) var boarding = 0.0
    private var boardingDuration = 12.0
    private var leftBehindCharged = false

    /// True while the automatic driver has the train (PA between stations, CA throughout).
    private(set) var autopilot = false
    /// What the automatic driver asks of the train while it has it, +1 full power … -1 full service brake:
    /// the controller on the desk follows it.
    private(set) var automaticCommand: Double?
    /// Under CA: the driver has taken control back, and DÉPART hands it to the train again.
    private(set) var takenOver = false
    private var selectedMode = DrivingMode.manual
    /// Seconds the CONDUITE selector has rested in its present position.
    private var selectorTime = 0.0
    /// Under CA: the reason the train cannot take over yet has been shown to the driver.
    private var obstacleAnnounced = false
    /// Seconds the train has stood at a platform under CA with its doors still closed.
    private var standingTime = 0.0
    private(set) var emergencyCauses: EmergencyCause = []
    private(set) var overspeed = false
    private(set) var vigilanceAlarm = false
    private var vigilanceTimer = 0.0
    private var tripResetTimer = 0.0
    private var alarmTimer = 0.0
    private var passedSignalIndex: Int?
    private var lastPowerTime = -10.0
    private var fullBrakeNoted = false

    /// Everything under the floor: traction chains, brakes, air, doors, auxiliaries, tyres, energy.
    private(set) var systems: TrainSystems

    // Comfort tracking for the current run between stations
    private var harshEvents = 0
    private var emergencyUsed = false

    private(set) var score = ScoreSheet()
    private(set) var finished = false
    private(set) var collided = false
    private var penaltyCounter = 0
    var events: [GameEvent] = []

    init(line: Line, direction: Direction, difficulty: Difficulty, startStation: Int = 0, seed: UInt64 = 21) {
        self.direction = direction
        self.difficulty = difficulty
        stations = line.stations(in: direction)
        stops = stations.map { line.stopPosition($0, direction) }
        platforms = stations.map { line.platform($0, direction) }
        let start = min(max(startStation, 0), stations.count - 2)
        stationIndex = start
        train = TrainBody(position: stops[start])
        signalling = Signalling(line: line, direction: direction)
        systems = TrainSystems(substations: line.substations, clock: Session.startClock, seed: seed)

        // Trains ahead on the same track, and a steady flow coming the other way.
        var ahead = Traffic(line: line, direction: direction, seed: seed)
        if start + 1 < stations.count - 1 { ahead.addTrain(atStation: start + 1, dwell: 46) }
        if start + 4 < stations.count { ahead.addTrain(atStation: start + 4, dwell: 22) }
        traffic = ahead
        var other = Traffic(line: line, direction: direction.opposite, seed: seed &+ 99, headway: 150)
        for k in stride(from: 1, to: stations.count - 1, by: 2) { other.addTrain(atStation: k, dwell: Double(6 + (k * 7) % 18)) }
        oncoming = other

        // Waiting passengers
        var random = SeededRandom(seed &+ 7)
        waiting = stations.indices.map { $0 == stations.count - 1 ? 0 : 18 + random.int(70) }
        // The run begins part-way through a station stop: whoever was waiting there is already boarding.
        passengers = waiting[start]
        waiting[start] = 0

        buildTimetable(line: line, start: start)

        // The run begins at a platform with the doors open and boarding under way.
        doors.phase = .open
        doors.progress = 1
        doors.side = .right
        servingStation = true
        arrived = true
        boarding = 0.2
        boardingDuration = 14
        elapsed = 0
        signalling.update(occupied: traffic.occupied + [train.tail...train.position])
    }

    /// Scheduled times from reference runs made by the automatic driver under clear signals.
    private mutating func buildTimetable(line: Line, start: Int) {
        let margin = difficulty == .expert ? 1.06 : 1.14
        timetable = Array(repeating: (arrival: 0.0, departure: 0.0), count: stations.count)
        referenceSpeed = [Double](repeating: 8, count: stations.count)
        var t = 28.0
        timetable[start] = (arrival: 0, departure: t)
        let dir = direction
        for k in start..<(stations.count - 1) {
            var body = TrainBody(position: stops[k])
            var time = 0.0
            let dt = 0.1
            while time < 400 {
                let u = body.position
                let command = AutoDriver.command(speed: body.speed, limit: line.speedLimit(head: u, direction: dir),
                                                 restrictions: line.restrictions(ahead: u, direction: dir),
                                                 stopDistance: stops[k + 1] - u,
                                                 grade: line.grade(u: u - TrainSpec.length / 2, direction: dir))
                body.step(dt: dt, command: command, emergencyBrake: false, grade: { line.grade(u: $0, direction: dir) },
                          curvature: { line.curvature(u: $0, direction: dir) })
                time += dt
                if body.isStopped && stops[k + 1] - body.position < 1 && time > 5 { break }
            }
            let run = time * margin + 3
            referenceSpeed[k] = (stops[k + 1] - stops[k]) / run
            let arrival = t + run
            t = arrival + Session.scheduledDwell
            timetable[k + 1] = (arrival: arrival, departure: t)
        }
    }

    // MARK: Derived state

    var isLastStation: Bool { stationIndex >= stations.count - 1 }
    var currentStation: Station { stations[min(stationIndex, stations.count - 1)] }
    var distanceToStop: Double { stops[min(stationIndex, stops.count - 1)] - train.position }
    var clock: Double { Session.startClock + elapsed }
    var emergencyActive: Bool { !emergencyCauses.isEmpty }

    // What the cab's instruments read.
    /// Main reservoir pipe (CP on the duplex gauge), bar.
    var mainReservoir: Double { systems.air.mainReservoir }
    /// Brake cylinders of the leading car (CF), bar.
    var brakeCylinder: Double { systems.cabCylinder }
    /// Traction current of the leading motor car, A: negative while its motors brake.
    var current: Double { systems.cabCurrent }
    var compressorRunning: Bool { systems.compressorRunning }

    /// True when the whole train is alongside the platform of the station it is serving.
    var berthed: Bool {
        guard stationIndex < platforms.count else { return false }
        let p = platforms[stationIndex]
        return train.position <= p.upperBound + 0.5 && train.tail >= p.lowerBound - 0.5
    }

    /// True when the train is within tolerance of the stop marker of the station it is due to serve, with the whole
    /// train alongside the platform: where the doors may safely be opened.
    private var atPlatform: Bool {
        stationIndex < stops.count && abs(distanceToStop) <= Session.platformTolerance && berthed
    }

    var departureReady: Bool {
        servingStation && !isLastStation && boarding >= 1 && elapsed >= timetable[stationIndex].departure - 4
    }

    /// True when the signal at the end of the platform the train is standing at shows danger.
    private var startingSignalAtDanger: Bool {
        guard let next = signalling.next(after: train.position) else { return false }
        return next.spec.kind == .exit && next.aspect == .red
    }

    /// Under CA the train leaves a platform once its doors are locked, the timetable lets it go and the
    /// starting signal has cleared.
    private var automaticDepartureDue: Bool {
        doors.isClosed && !isLastStation && elapsed >= timetable[stationIndex].departure && !startingSignalAtDanger
    }

    /// True while the train, driving itself under CA, is kept at a platform by a red starting signal.
    var heldAtSignal: Bool {
        autopilot && selectedMode == .automatic && departureReady && startingSignalAtDanger
    }

    /// Seconds late (+) or early (-) against the timetable, projected to the next arrival while running.
    var scheduleDeviation: Double {
        guard stationIndex < timetable.count else { return 0 }
        if servingStation || (arrived && train.isStopped) {
            return elapsed - timetable[stationIndex].departure
        }
        let previous = max(stationIndex - 1, 0)
        let remaining = max(distanceToStop, 0) / max(referenceSpeed[previous], 1)
        return elapsed + remaining - timetable[stationIndex].arrival
    }

    func speedLimit(line: Line) -> Double {
        line.speedLimit(head: train.position, direction: direction)
    }

    // MARK: Step

    private mutating func penalise(_ reason: LocalizedStringResource, _ points: Int) {
        penaltyCounter += 1
        score.penalties.append(Penalty(id: penaltyCounter, reason: String(localized: reason), points: points))
    }

    private mutating func say(_ text: LocalizedStringResource, _ style: MessageStyle = .info) {
        events.append(.message(String(localized: text), style))
    }

    mutating func step(dt: Double, input: DriverInput, line: Line) {
        guard !finished else {
            train.step(dt: dt, command: -1, emergencyBrake: false) { _ in 0 }
            updateSystems(dt: dt, input: input, line: line)
            return
        }
        elapsed += dt
        let dir = direction

        // Traffic and signals
        let own = train.tail...train.position
        traffic.step(dt: dt, line: line, others: [own])
        oncoming.step(dt: dt, line: line)
        signalling.update(occupied: traffic.occupied + [own])

        // Under CA the train works its own doors, through the same controls as the driver.
        var controls = input
        if autopilot && input.mode == .automatic {
            workDoors(dt: dt, controls: &controls)
        } else {
            standingTime = 0
        }
        updateDoors(dt: dt, input: controls, line: line)
        updateSupervision(dt: dt, input: input, line: line)

        // Driving command
        var command = TrainSpec.effort(forNotch: input.notch)
        var emergency = emergencyActive
        if input.notch <= -6 || input.emergency {
            emergency = true
        }
        if autopilot {
            let u = train.position
            // Once a station has been served the target is the next one down the line.
            let targetIndex = servingStation ? stationIndex + 1 : stationIndex
            var stopAt = stops[min(targetIndex, stops.count - 1)]
            if let next = signalling.next(after: u), next.aspect == .red { stopAt = min(stopAt, next.spec.position - 7) }
            command = AutoDriver.command(speed: train.speed, limit: line.speedLimit(head: u, direction: dir),
                                         restrictions: line.restrictions(ahead: u, direction: dir),
                                         stopDistance: stopAt - u,
                                         grade: line.grade(u: u - TrainSpec.length / 2, direction: dir))
            // Under CA nothing moves until the train is free to leave the platform.
            if input.mode == .automatic && servingStation && !automaticDepartureDue { command = AutoDriver.standingBrake }
        }
        automaticCommand = autopilot ? command : nil
        // Traction is locked out unless the doors are proven closed and a direction is selected.
        let tractionEnabled = doors.isClosed && input.reverser != 0 && !emergency
        if emergency && train.speed > 1 { emergencyUsed = true }

        // Comfort: passengers notice power thrown straight into heavy braking, and full service braking at speed.
        if !autopilot {
            if input.notch > 0 { lastPowerTime = elapsed }
            if input.notch <= -3 && elapsed - lastPowerTime < 1.0 && train.speed > 3 {
                harshEvents += 1
                lastPowerTime = -10
            }
            if input.notch <= -5 && train.speed > 6 {
                if !fullBrakeNoted { harshEvents += 1 }
                fullBrakeNoted = true
            } else if input.notch > -5 {
                fullBrakeNoted = false
            }
        }

        let wasMoving = !train.isStopped
        train.mass = TrainSpec.tare + Double(passengers) * Rame.passengerMass
        train.step(dt: dt, command: command, emergencyBrake: emergency, tractionEnabled: tractionEnabled,
                   reverse: input.reverser < 0, grade: { line.grade(u: $0, direction: dir) },
                   curvature: { line.curvature(u: $0, direction: dir) })

        // Running into the train ahead ends the service on the spot.
        for other in traffic.trains {
            let gap = other.body.tail - train.position
            if gap < 0.4 && gap > -TrainSpec.length {
                train.speed = 0
                collided = true
                finished = true
                penalise("Collision with the train ahead", 500)
                say("Collision! The service is terminated.", .failure)
                events.append(.sound(.emergencyVent))
                return
            }
        }

        updateSystems(dt: dt, input: input, line: line)
        updateStationLogic(dt: dt, wasMoving: wasMoving, input: input)
    }

    // MARK: Doors

    /// Under CA the train presses its own door buttons: open once it has come to rest at the marker, close when
    /// departure is due and the starting signal allows it. Going through the driver's controls keeps every
    /// interlock, sound and score the same as when the driver does it.
    private mutating func workDoors(dt: Double, controls: inout DriverInput) {
        if doors.isClosed && train.isStopped && !servingStation && atPlatform {
            standingTime += dt
            if standingTime >= Session.automaticDoorDelay { controls.openRight = true }
        } else {
            standingTime = 0
        }
        if doors.phase == .open && departureReady && !startingSignalAtDanger { controls.closeDoors = true }
    }

    private mutating func updateDoors(dt: Double, input: DriverInput, line: Line) {
        let requested: DoorSide? = input.openRight ? .right : (input.openLeft ? .left : nil)
        if let side = requested, doors.phase == .closed || doors.phase == .warning || doors.phase == .closing {
            openDoors(side: side)
        }
        if input.closeDoors && doors.phase == .open {
            doors.phase = .warning
            doors.timer = 1.9
            events.append(.sound(.doorBuzzer))
            if servingStation && boarding < 1 && !leftBehindCharged && !isLastStation {
                leftBehindCharged = true
                penalise("Doors closed on boarding passengers", 40)
                say("Doors closed before boarding finished", .warning)
            }
        }
        switch doors.phase {
        case .opening:
            doors.progress = min(1, doors.progress + dt / 2.2)
            if doors.progress >= 1 { doors.phase = .open }
        case .warning:
            doors.timer -= dt
            if doors.timer <= 0 {
                doors.phase = .closing
                events.append(.sound(.doorClose))
            }
        case .closing:
            doors.progress = max(0, doors.progress - dt / 2.5)
            if doors.progress <= 0 {
                doors.phase = .closed
                events.append(.sound(.doorLocked))
            }
        case .open, .closed:
            break
        }
    }

    private mutating func openDoors(side: DoorSide) {
        guard train.isStopped else {
            say("Doors stay locked while the train is moving", .warning)
            return
        }
        let atPlatform = atPlatform
        let partly = stationIndex < platforms.count && train.position > platforms[stationIndex].lowerBound + 10
            && train.tail < platforms[stationIndex].upperBound - 10
        let unsafe = !atPlatform || side != .right
        if unsafe {
            if difficulty == .relaxed {
                say(!atPlatform ? (partly ? "Not berthed correctly: draw up to the stop marker" : "There is no platform here")
                                : "The platform is on the right", .warning)
                return
            }
            if side != .right && (atPlatform || partly) {
                penalise("Doors opened on the wrong side", 150)
                say("Doors opened on the track side!", .failure)
            } else if partly {
                penalise("Doors opened off the platform", 100)
                say("Doors opened with part of the train off the platform", .failure)
            } else {
                penalise("Doors opened away from a platform", 120)
                say("Doors opened in the tunnel!", .failure)
            }
        }
        doors.side = side
        doors.phase = .opening
        events.append(.sound(.doorOpen))

        if atPlatform && side == .right && !servingStation {
            beginStationStop()
        }
    }

    /// First correct door opening at a station: the stop is scored and boarding begins.
    private mutating func beginStationStop() {
        servingStation = true
        leftBehindCharged = false
        let error = train.position - stops[stationIndex]
        let delay = elapsed - timetable[stationIndex].arrival
        let a = abs(error)
        let accuracy = a <= 0.5 ? 100 : (a <= 1 ? 85 : (a <= 2 ? 60 : 30))
        let punctuality = delay <= 10 ? 100 : max(0, Int(100 - (delay - 10) * 1.25))
        let comfort = max(0, 100 - harshEvents * 20 - (emergencyUsed ? 50 : 0))
        let report = StopReport(id: stationIndex, station: stations[stationIndex].name, stopError: error, arrivalDelay: delay,
                                accuracyPoints: accuracy, punctualityPoints: punctuality, comfortPoints: comfort)
        score.stops.append(report)
        harshEvents = 0
        emergencyUsed = false

        let quality = String(localized: a <= 0.5 ? "Perfect stop" : (a <= 1 ? "Good stop" : (a <= 2 ? "Fair stop" : "Poor stop")))
        let metres = a.formatted(.number.precision(.fractionLength(1)))
        let position = a < 0.05 ? String(localized: "on the mark")
            : (error > 0 ? String(localized: "\(metres) m long") : String(localized: "\(metres) m short"))
        say("\(quality), \(position) · +\(report.total) points", a <= 1 ? .success : .info)

        // Passenger exchange
        let last = isLastStation
        let alighting = last ? passengers : Int(Double(passengers) * 0.28)
        let joining = last ? 0 : min(waiting[stationIndex], TrainSpec.capacity - (passengers - alighting))
        boardingDuration = 7 + Double(alighting + joining) / 9
        boarding = 0
        passengers = passengers - alighting + joining
        waiting[stationIndex] = max(0, waiting[stationIndex] - joining)
        if last { events.append(.sound(.announce("Terminus. Tous les voyageurs sont invités à descendre."))) }
    }

    // MARK: Automatic driving

    /// What stands in the way of the automatic driver taking the train, if anything: it only takes it with
    /// the controller at 0, a forward direction and no emergency brake application. Once it has the train it
    /// works the controller itself, and `input.notch`, the driver's own position, stays at 0 until the
    /// driver moves it.
    private func automaticDrivingObstacle(_ input: DriverInput) -> LocalizedStringResource? {
        if input.notch != 0 { return "Return the controller to 0 to engage automatic driving" }
        if input.reverser <= 0 { return "Set the reverser to AV to engage automatic driving" }
        if emergencyActive || input.emergency { return "Automatic driving is unavailable during an emergency brake application" }
        return nil
    }

    /// Hands the train to the automatic driver, and back, according to the CONDUITE selector.
    private mutating func updateAutomaticDriving(dt: Double, input: DriverInput) {
        let mode = input.mode
        let had = autopilot
        let obstacle = automaticDrivingObstacle(input)
        let ready = obstacle == nil
        if mode != selectedMode {
            // PA only has the train between a departure and the next platform, so the automatic driver lets
            // go if the selector comes down from CA while the train is standing at one.
            if autopilot && mode == .semiAutomatic && train.isStopped && (arrived || servingStation) { autopilot = false }
            selectedMode = mode
            selectorTime = 0
            takenOver = false
            systems.record(.mode(mode))
        } else {
            selectorTime += dt
        }

        switch mode {
        case .manual:
            break
        case .semiAutomatic:
            // The driver gives each departure with DÉPART.
            if input.depart && !autopilot {
                if !doors.isClosed {
                    say("Close the doors before departure", .warning)
                } else if let obstacle {
                    say(obstacle, .warning)
                } else {
                    autopilot = true
                    systems.record(.automaticDriving(engaged: true))
                    events.append(.sound(.departureBell))
                    say("Automatic driving engaged", .info)
                }
            }
        case .automatic:
            // The train takes over by itself, and again on DÉPART once the driver has had control.
            if !autopilot {
                if input.depart {
                    takenOver = false
                    if let obstacle {
                        say(obstacle, .warning)
                        obstacleAnnounced = true
                    }
                }
                if !takenOver && selectorTime >= Session.selectorSettle {
                    if ready {
                        autopilot = true
                        systems.record(.automaticDriving(engaged: true))
                        events.append(.sound(.departureBell))
                        say("Fully automatic driving engaged", .info)
                    } else if let obstacle, !obstacleAnnounced {
                        // Say once why nothing is happening after the selector was turned to CA.
                        say(obstacle, .warning)
                    }
                    obstacleAnnounced = !ready
                }
            }
        }
        if mode != .automatic || autopilot || takenOver { obstacleAnnounced = false }

        // The driver takes the train back by moving the controller, wherever that leaves it. Putting it to 0
        // and pressing DÉPART in one movement is handing the train over, not taking it back.
        if autopilot && (mode == .manual || !ready || (had && input.controllerMoved)) {
            autopilot = false
            systems.record(.automaticDriving(engaged: false))
            if mode == .automatic {
                takenOver = true
                say("Automatic driving released: press DÉPART (D) to hand control back", .info)
            } else if !arrived {
                say("Automatic driving released: you have control", .info)
            }
        }
    }

    // MARK: Supervision

    private mutating func updateSupervision(dt: Double, input: DriverInput, line: Line) {
        updateAutomaticDriving(dt: dt, input: input)

        // Speed supervision
        let limit = line.speedLimit(head: train.position, direction: direction)
        let excess = train.speed - limit
        let wasOverspeed = overspeed
        overspeed = excess > 1.4
        if overspeed && !wasOverspeed {
            events.append(.sound(.alarm))
            say("Overspeed: the limit here is \(Int((limit * 3.6).rounded())) km/h", .warning)
        } else if !overspeed && wasOverspeed && !vigilanceAlarm {
            events.append(.sound(.alarmStop))
        }
        if excess > 2.8 && difficulty != .relaxed && !emergencyCauses.contains(.overspeed) {
            emergencyCauses.insert(.overspeed)
            penalise("Speed supervision brake application", 80)
            say("Speed supervision: emergency brake", .failure)
            events.append(.sound(.emergencyVent))
        }

        // Signals passed at danger
        if let index = signalling.index(after: train.position) {
            // `index` is the first signal still ahead; the one before it has just been passed.
            let passed = index - 1
            if passed >= 0, passed != passedSignalIndex, signalling.specs[passed].position > train.position - 40,
               train.speed > 0.2 {
                if lastAspectAhead == .red, lastSignalAhead == passed {
                    if difficulty == .relaxed {
                        penalise("Signal passed at danger", 60)
                        say("You passed signal \(signalling.specs[passed].name) at danger", .failure)
                    } else {
                        emergencyCauses.insert(.signal)
                        penalise("Signal passed at danger", 150)
                        say("Signal \(signalling.specs[passed].name) passed at danger: emergency brake", .failure)
                        events.append(.sound(.emergencyVent))
                    }
                }
                passedSignalIndex = passed
            }
            lastSignalAhead = index
            lastAspectAhead = signalling.aspects[index]
        }

        // Vigilance device (expert): any control movement or the acknowledge button resets it.
        if difficulty == .expert && train.speed > 1.5 && !autopilot {
            if input.activity || input.vigilance { vigilanceTimer = 0 } else { vigilanceTimer += dt }
            let alarm = vigilanceTimer > 26
            if alarm && !vigilanceAlarm { events.append(.sound(.alarm)) }
            if !alarm && vigilanceAlarm && !overspeed { events.append(.sound(.alarmStop)) }
            vigilanceAlarm = alarm
            if vigilanceTimer > 31 && !emergencyCauses.contains(.vigilance) {
                emergencyCauses.insert(.vigilance)
                penalise("Vigilance device not acknowledged", 60)
                say("Vigilance: emergency brake", .failure)
                events.append(.sound(.emergencyVent))
            }
        } else {
            if vigilanceAlarm && !overspeed { events.append(.sound(.alarmStop)) }
            vigilanceAlarm = false
            if train.speed <= 1.5 { vigilanceTimer = 0 }
        }

        // Automatic applications release a moment after the train has stopped.
        if !emergencyCauses.isEmpty {
            if train.isStopped {
                tripResetTimer += dt
                if tripResetTimer > 2.5 {
                    emergencyCauses = []
                    tripResetTimer = 0
                    vigilanceTimer = 0
                    events.append(.sound(.brakeRelease))
                    say("Brakes released. Proceed with caution.", .info)
                }
            } else {
                tripResetTimer = 0
            }
        }
        _ = alarmTimer
    }

    private var lastSignalAhead: Int?
    private var lastAspectAhead: SignalAspect = .green

    // MARK: Systems

    /// Hands the train's motion and the state of the line around it to the technical model.
    private mutating func updateSystems(dt: Double, input: DriverInput, line: Line) {
        let chainage = line.chainage(train.position - TrainSpec.length / 2, direction)
        var x = TrainSystems.Input()
        x.dt = dt
        x.clock = clock
        x.speed = train.speed
        x.acceleration = train.acceleration
        x.tractionDemand = train.tractionDemand
        x.serviceBrakeDemand = train.serviceBrakeDemand
        x.emergencyBrakeDemand = train.emergencyBrakeDemand
        x.gradient = train.gradient
        x.gravity = train.gravity
        x.resistance = train.resistance
        x.curveDrag = train.curveDrag
        x.passengers = passengers
        x.doors = doors
        x.curvature = line.alignment.curvature(at: chainage)
        x.chainage = chainage
        x.inStation = line.station(containing: chainage, margin: 6) != nil ? 1 : 0
        x.horn = input.horn
        x.headlights = input.headlights
        x.cabLight = input.cabLight
        // Whatever the trains nearby are drawing is what the line can take back from this one in braking.
        var demand = 0.0
        for other in traffic.trains {
            demand += Session.draw(of: other.body) * exp(-abs(other.body.position - train.position) / 2_500)
        }
        for other in oncoming.trains {
            let distance = abs(line.chainage(other.body.position, direction.opposite) - chainage)
            demand += Session.draw(of: other.body) * exp(-distance / 2_500)
        }
        x.lineDemand = demand
        systems.step(x)
    }

    /// Rough electrical draw of another train, W: its auxiliaries, and its motors while it accelerates.
    private static func draw(of body: TrainBody) -> Double {
        let mass = 135_000.0 * Rame.rotatingMass
        return 45_000 + mass * body.tractionDemand * abs(body.speed) / 0.87
    }

    // MARK: Stations

    private mutating func updateStationLogic(dt: Double, wasMoving: Bool, input: DriverInput) {
        guard stationIndex < stops.count else { return }

        // Arrival at the platform. Only a stop at which the doors may safely be opened counts, so that the chime
        // and the flashing OUVERTURE DROITE never invite a door opening that would be charged.
        if !arrived && train.isStopped && wasMoving && abs(distanceToStop) <= Session.platformTolerance {
            stoppedAtStation = true
            if atPlatform {
                arrived = true
                systems.record(.arrival(station: stations[stationIndex].name))
                // PA hands the station stop to the driver; CA carries on and works it.
                if autopilot && input.mode != .automatic { autopilot = false }
                events.append(.sound(.chime))
            }
        }
        if arrived && !servingStation && !atPlatform {
            arrived = false         // moved off the berth again without opening the doors
        }

        // Boarding
        if servingStation && doors.phase == .open {
            let before = boarding
            boarding = min(1, boarding + dt / boardingDuration)
            if boarding >= 1 && before < 1 {
                if isLastStation {
                    finished = true
                    say("Terminus. Service complete.", .success)
                } else {
                    events.append(.sound(.departureBell))
                }
            }
        }

        // Departure
        if servingStation && doors.isClosed && train.speed > 0.6 {
            let early = timetable[stationIndex].departure - elapsed
            if early > 10 {
                penalise("Left \(stations[stationIndex].name) early", 30)
                say("Departed \(Int(early)) seconds early", .warning)
            }
            systems.record(.departure(station: stations[stationIndex].name))
            servingStation = false
            arrived = false
            stoppedAtStation = false
            leftBehindCharged = false
            boarding = 0
            stationIndex += 1
            if stationIndex < stations.count {
                events.append(.sound(.announce(stations[stationIndex].name)))
            }
        }

        // A platform passed without stopping
        if !servingStation && stationIndex < stops.count && train.position > platforms[stationIndex].upperBound + 20 {
            if stoppedAtStation {
                penalise("\(stations[stationIndex].name) was not served", 200)
                say("You left \(stations[stationIndex].name) without opening the doors", .failure)
            } else {
                penalise("Did not stop at \(stations[stationIndex].name)", 200)
                say("You ran through \(stations[stationIndex].name)", .failure)
            }
            stoppedAtStation = false
            arrived = false
            stationIndex += 1
            if stationIndex >= stations.count {
                finished = true
            }
        }
    }
}

// MARK: - Test hooks

extension Session {
    /// Places the train out on the line with the doors closed (offscreen captures and tests).
    mutating func debugMove(to u: Double) {
        train.position = u
        train.speed = 0
        doors = DoorState()
        servingStation = false
        arrived = false
        boarding = 0
        stationIndex = stops.firstIndex { $0 > u - 3 } ?? (stops.count - 1)
        lastSignalAhead = nil
        passedSignalIndex = nil
    }

    mutating func debugMove(by distance: Double) {
        debugMove(to: train.position + distance)
    }

    mutating func debugSetSpeed(_ v: Double) {
        train.speed = v
    }

    mutating func debugSetPassengers(_ count: Int) {
        passengers = min(max(count, 0), TrainSpec.capacity)
    }
}
